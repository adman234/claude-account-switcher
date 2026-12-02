# Fork additions to the DESKTOP switcher (adman234/claude-account-switcher).
#
# Everything this fork adds to desktop-common.ps1 lives here, so syncing with
# upstream (karthiknl0/claude-account-switcher) only ever touches a few hook
# lines in upstream's files. desktop-common.ps1 dot-sources this file at its
# end; see FORK.md for the list of hooks.

# -- Sharing Code-tab sessions: take the newer entry ---------------------------
# Upstream's Sync-CodeSessions is add-only. When the same session is listed in
# both accounts and another account carried on with it more recently, this
# takes that newer entry, so it points at the transcript holding the latest
# messages. Entries archived in the target are left alone.
function Get-SessionActivity($file) {
    try {
        $j = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
        if ($j.lastActivityAt) { return [double]$j.lastActivityAt }
    } catch {}
    return [double]0
}

function Test-SessionArchived($file) {
    try { return [bool]((Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).isArchived) } catch { return $false }
}

# -> 1 if $destFile was replaced by the newer $srcFile, else 0.
function Update-NewerSessionEntry($srcFile, $destFile) {
    if ((Get-SessionActivity $srcFile) -le (Get-SessionActivity $destFile)) { return 0 }
    if (Test-SessionArchived $destFile) { return 0 }
    try {
        Copy-Item -LiteralPath $srcFile -Destination $destFile -Force -ErrorAction Stop
        return 1
    } catch { return 0 }
}

# -- Sharing MCP servers and preferences between accounts ----------------------
# claude_desktop_config.json holds the MCP servers and many preferences, and it
# is saved per account, so a server added on one account vanished on switching.
# Before the chosen profile is loaded this ADDS to it (never replaces, never
# removes):
#   * MCP servers it lacks (first source that has one wins)
#   * origin / folder allow-lists (union of the space-separated values)
#   * starred Code sessions / routines / spaces (union)
#   * a few plain preferences it has not set at all
# Account-specific values (anything keyed by account id) are left alone.
# Create ~/.claude-accounts/.no-pref-share to turn this off.
$DtUnionPrefs  = @('launchPreviewAllowedOrigins', 'launchPreviewPrivateNetworkReadOrigins',
                   'launchPreviewPrivateNetworkTrustedOrigins', 'remoteFolderConsentMemory')
$DtFillPrefs   = @('coworkPreferredBrowser', 'coworkBrowserToolsEnabled', 'sidebarMode',
                   'coworkWebSearchEnabled', 'remoteToolsDeviceName',
                   'ccRemoteControlDefaultEnabled')   # "Connect new sessions to Remote Control"
$DtUnionArrays = @('starred-local-code-sessions', 'starred-local-routines', 'starred-cowork-spaces')

function Read-DesktopConfig($profileRoot) {
    $p = Join-Path $profileRoot 'claude_desktop_config.json'
    if (-not (Test-Path $p)) { return $null }
    try { return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } catch { return $null }
}

# -> number of items added to $targetProfile's claude_desktop_config.json.
function Sync-DesktopConfig($sourceProfiles, $targetProfile) {
    if (Test-Path (Join-Path $DtStore '.no-pref-share')) { return 0 }
    $added = 0
    try {
        $tPath = Join-Path $targetProfile 'claude_desktop_config.json'
        $t = Read-DesktopConfig $targetProfile
        if (-not $t) { return 0 }
        if (-not $t.mcpServers)  { $t | Add-Member -NotePropertyName mcpServers  -NotePropertyValue ([pscustomobject]@{}) }
        if (-not $t.preferences) { $t | Add-Member -NotePropertyName preferences -NotePropertyValue ([pscustomobject]@{}) }

        foreach ($sp in @($sourceProfiles)) {
            if (-not $sp -or ($sp -eq $targetProfile)) { continue }
            $s = Read-DesktopConfig $sp
            if (-not $s) { continue }

            if ($s.mcpServers) {
                foreach ($prop in @($s.mcpServers.PSObject.Properties)) {
                    if (-not $t.mcpServers.PSObject.Properties[$prop.Name]) {
                        $t.mcpServers | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value
                        $added++
                    }
                }
            }
            if ($s.preferences) {
                foreach ($name in $DtUnionPrefs) {
                    # These are JSON arrays of strings: merge as arrays (the app
                    # refuses to load a config where one turns into a string).
                    $sa = @($s.preferences.$name | Where-Object { $null -ne $_ -and $_ -is [string] -and $_ })
                    if ($sa.Count -eq 0) { continue }
                    $have = @($t.preferences.$name | Where-Object { $null -ne $_ -and $_ -is [string] -and $_ })
                    $new  = @($sa | Where-Object { $have -notcontains $_ } | Select-Object -Unique)
                    if ($new.Count -gt 0) {
                        $merged = [string[]](@($have) + $new)
                        if ($t.preferences.PSObject.Properties[$name]) { $t.preferences.$name = $merged }
                        else { $t.preferences | Add-Member -NotePropertyName $name -NotePropertyValue $merged }
                        $added += $new.Count
                    }
                }
                foreach ($name in $DtFillPrefs) {
                    if ($null -ne $s.preferences.$name -and -not $t.preferences.PSObject.Properties[$name]) {
                        $t.preferences | Add-Member -NotePropertyName $name -NotePropertyValue $s.preferences.$name
                        $added++
                    }
                }
                if ($s.preferences.epitaxyPrefs) {
                    if (-not $t.preferences.epitaxyPrefs) {
                        $t.preferences | Add-Member -NotePropertyName epitaxyPrefs -NotePropertyValue ([pscustomobject]@{})
                    }
                    foreach ($name in $DtUnionArrays) {
                        $sa = @($s.preferences.epitaxyPrefs.$name)
                        if ($sa.Count -eq 0 -or $null -eq $sa[0]) { continue }
                        $ta = @($t.preferences.epitaxyPrefs.$name | Where-Object { $null -ne $_ })
                        $new = @($sa | Where-Object { $ta -notcontains $_ })
                        if ($new.Count -gt 0) {
                            $merged = @($ta) + $new
                            if ($t.preferences.epitaxyPrefs.PSObject.Properties[$name]) { $t.preferences.epitaxyPrefs.$name = $merged }
                            else { $t.preferences.epitaxyPrefs | Add-Member -NotePropertyName $name -NotePropertyValue $merged }
                            $added += $new.Count
                        }
                    }
                }
            }
        }
        if ($added -gt 0) {
            $json = $t | ConvertTo-Json -Depth 30
            $null = $json | ConvertFrom-Json                    # must still be valid JSON
            Copy-Item -LiteralPath $tPath -Destination ($tPath + '.pre-share') -Force -ErrorAction SilentlyContinue
            [System.IO.File]::WriteAllText($tPath, $json, $DtUtf8)
        }
    } catch { return 0 }
    return $added
}

# -- Bringing Remote Control back after a switch -------------------------------
# The switch force-closes the app, so the Code sessions that were open lose
# their Remote Control link. The app has its own "restore at launch" pass, but
# it only restores sessions it marked at a clean quit, for the SAME account,
# within the last hour - so after a switch nothing comes back.
# These two functions do that marking by hand:
#   Get-LiveCodeSessionIds   - conversations whose Claude Code process is
#                              running right now (from the --resume /
#                              --session-id argument of each process the app
#                              started from its own bundled CLI)
#   Set-RemoteControlRestore - once the new profile is in place, marks those
#                              sessions in it "Remote Control on" and "live at
#                              quit" for the new account, so the app reopens
#                              them and reconnects Remote Control at launch.
# Notes:
#   * the app restores only the most recently active few (4 by default - a
#     limit it gets from Anthropic's servers); the rest reconnect when opened
#   * a session whose Remote Control was switched off by hand stays off
#   * nothing happens on an account whose organization blocks Remote Control
# Create ~/.claude-accounts/.no-rc-restore to turn this off.
function Get-LiveCodeSessionIds($root) {
    # -> session keys: "local_<id>" (the app's id) and/or the CLI conversation id
    $ids = @{}
    try {
        $cliDir  = Join-Path $root 'claude-code'
        $cfgDir  = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
        $perPid  = Join-Path $cfgDir 'sessions'
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" -ErrorAction Stop)) {
            $c = [string]$p.CommandLine
            if (-not $c -or $c -notmatch 'stream-json') { continue }
            if ($c.IndexOf($cliDir, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            # Each CLI records what it is running in <config>\sessions\<pid>.json
            # (this also covers new sessions, which have no --resume argument).
            $pf = Join-Path $perPid "$($p.ProcessId).json"
            if (Test-Path -LiteralPath $pf) {
                try {
                    $s = Get-Content -LiteralPath $pf -Raw | ConvertFrom-Json
                    if ($s.hostSessionId) { $ids[([string]$s.hostSessionId).ToLower()] = $true }
                    if ($s.sessionId)     { $ids[([string]$s.sessionId).ToLower()] = $true }
                } catch {}
            }
            foreach ($m in [regex]::Matches($c, '--(?:resume|session-id)[= ]"?([0-9a-fA-F-]{36})')) {
                $ids[$m.Groups[1].Value.ToLower()] = $true
            }
        }
    } catch {}
    return @($ids.Keys)
}

# Sets one top-level key of a session file's JSON TEXT, leaving every other
# byte as it was (a ConvertFrom-Json/ConvertTo-Json round trip in Windows
# PowerShell 5.1 alters nested values). -> new text, or $null if unsure.
function Set-TopLevelJsonValue($text, $obj, $name, $jsonValue) {
    $key = '"' + $name + '"'
    if ($obj.PSObject.Properties[$name]) {
        # Replace the existing value: only a scalar or a flat {...} is handled,
        # and only when the key occurs exactly once in the file.
        $rx = [regex]('"' + [regex]::Escape($name) + '"\s*:\s*(\{[^{}]*\}|true|false|null|-?[0-9.eE+-]+|"(?:[^"\\]|\\.)*")')
        $ms = $rx.Matches($text)
        if ($ms.Count -ne 1 -or ([regex]::Matches($text, [regex]::Escape($key))).Count -ne 1) { return $null }
        return $rx.Replace($text, ($key + ':' + $jsonValue), 1)
    }
    if ($text.IndexOf($key) -ge 0) { return $null }       # key nested somewhere: leave it
    $i = $text.IndexOf('{')
    if ($i -lt 0) { return $null }
    return $text.Substring(0, $i + 1) + $key + ':' + $jsonValue + ',' + $text.Substring($i + 1)
}

# -> number of sessions marked in $root (the live profile, already swapped in).
function Set-RemoteControlRestore($root, $liveIds) {
    if (Test-Path (Join-Path $DtStore '.no-rc-restore')) { return 0 }
    $want = @{}
    foreach ($i in @($liveIds)) { if ($i) { $want[([string]$i).ToLower()] = $true } }
    if ($want.Count -eq 0) { return 0 }
    $marked = 0
    $now = [long][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    try {
        $dirs = @(Get-SessionDirs $root)
        # Only the account this profile belongs to: its folder is the one the
        # app lists, and its id is what the restore pass checks.
        try {
            $acctId = [string]((Get-Content (Join-Path $root 'config.json') -Raw -ErrorAction Stop | ConvertFrom-Json).lastKnownAccountUuid)
        } catch { $acctId = '' }
        if ($acctId) {
            $dirs = @($dirs | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq $acctId })
        }
        foreach ($dir in $dirs) {
            $acct = Split-Path (Split-Path $dir -Parent) -Leaf
            foreach ($f in @(Get-ChildItem $dir -File -Force -Filter 'local_*.json' -ErrorAction SilentlyContinue)) {
                try {
                    $text = [System.IO.File]::ReadAllText($f.FullName)
                    $j    = $text | ConvertFrom-Json
                    $cli  = ([string]$j.cliSessionId).ToLower()
                    if (-not $want.ContainsKey($f.BaseName.ToLower()) -and -not ($cli -and $want.ContainsKey($cli))) { continue }
                    if ($j.isArchived -or $j.remoteControlUserEnabled -eq $false) { continue }
                    $mark = '{"at":' + $now + ',"accountId":"' + $acct + '"}'
                    $new  = $text
                    if ($j.remoteControlUserEnabled -ne $true) { $new = Set-TopLevelJsonValue $new $j 'remoteControlUserEnabled' 'true' }
                    if ($null -ne $new) { $new = Set-TopLevelJsonValue $new ($new | ConvertFrom-Json) 'remoteControlLiveAtUpdateQuit' $mark }
                    if ($null -eq $new) { continue }
                    $chk = $new | ConvertFrom-Json                    # must still be valid JSON
                    if ($chk.remoteControlUserEnabled -ne $true -or $chk.remoteControlLiveAtUpdateQuit.accountId -ne $acct) { continue }
                    [System.IO.File]::WriteAllText($f.FullName, $new, $DtUtf8)
                    $marked++
                } catch {}
            }
        }
    } catch {}
    return $marked
}


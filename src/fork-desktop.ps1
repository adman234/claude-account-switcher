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
#   Get-LiveCodeSessionIds   - conversations whose Claude Code process is
#                              running right now (from <config>\sessions\<pid>.json
#                              and the --resume / --session-id arguments of the
#                              processes the app started from its bundled CLI)
#   Set-RemoteControlRestore - once the new profile is in place:
#       * every open session and every PINNED session gets Remote Control on
#       * the first few of them, pinned first, then the most recently active,
#         are also marked "live at quit" for the new account, so the app
#         reopens them and reconnects Remote Control at launch. The rest
#         connect as soon as they are opened.
# Pinned = the app's starred-local-code-sessions list, which Sync-DesktopConfig
# shares between accounts - so a pinned "dispatcher" session comes back on
# every account and can wake the others from a phone (see FORK.md).
# Notes:
#   * the app restores at most a few sessions at launch (4 by default, a limit
#     it gets from Anthropic's servers), so only that many are marked; put a
#     different number in ~/.claude-accounts/.rc-restore-limit to change it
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
# Sessions pinned in the profile at $root (the app's sidebar pins).
function Get-PinnedCodeSessionIds($root) {
    try {
        $c = Read-DesktopConfig $root
        return @($c.preferences.epitaxyPrefs.'starred-local-code-sessions' | Where-Object { $_ -is [string] -and $_ } |
                 ForEach-Object { $_.ToLower() })
    } catch { return @() }
}

function Get-RcRestoreLimit {
    $f = Join-Path $DtStore '.rc-restore-limit'
    try {
        if (Test-Path $f) {
            $n = [int]((Get-Content $f -Raw).Trim())
            if ($n -ge 0) { return $n }
        }
    } catch {}
    return 4
}

# The account a profile is signed in to ('' if unknown).
function Get-ProfileAccountId($root) {
    try {
        return [string]((Get-Content (Join-Path $root 'config.json') -Raw -ErrorAction Stop | ConvertFrom-Json).lastKnownAccountUuid)
    } catch { return '' }
}

# Removes one top-level key (scalar or flat {...} value) from a session file's
# JSON TEXT, leaving every other byte as it was. -> new text, or $null if unsure.
function Remove-TopLevelJsonKey($text, $name) {
    $key = '"' + $name + '"'
    if (([regex]::Matches($text, [regex]::Escape($key))).Count -ne 1) { return $null }
    $val = '\s*:\s*(\{[^{}]*\}|true|false|null|-?[0-9.eE+-]+|"(?:[^"\\]|\\.)*")'
    foreach ($rx in @([regex](',\s*' + [regex]::Escape($key) + $val), [regex]([regex]::Escape($key) + $val + '\s*,?'))) {
        if ($rx.Matches($text).Count -eq 1) { return $rx.Replace($text, '', 1) }
    }
    return $null
}

# A Code session started from a phone or claude.ai ("remoteControlSpawn") is
# tied to the Remote Control link of the account that started it. After a
# switch the app tries to reattach that link under the new account, which
# fails for good ("Previous session is unavailable") and leaves the session's
# Remote Control switch locked off. Dropping the record makes it an ordinary
# session, so the app opens a fresh link for the new account instead.
# Only done when the account really changed. -> number of sessions changed.
function Clear-ForeignRemoteControlSpawn($root, $fromAcctId) {
    $acctId = Get-ProfileAccountId $root
    if (-not $fromAcctId -or -not $acctId -or $fromAcctId -eq $acctId) { return 0 }
    $n = 0
    try {
        foreach ($dir in @(Get-SessionDirs $root | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq $acctId })) {
            foreach ($f in @(Get-ChildItem $dir -File -Force -Filter 'local_*.json' -ErrorAction SilentlyContinue)) {
                try {
                    $text = [System.IO.File]::ReadAllText($f.FullName)
                    if ($text.IndexOf('"remoteControlSpawn"') -lt 0) { continue }
                    $new = Remove-TopLevelJsonKey $text 'remoteControlSpawn'
                    if ($null -eq $new) { continue }
                    $chk = $new | ConvertFrom-Json                  # must still be valid JSON
                    if ($chk.PSObject.Properties['remoteControlSpawn']) { continue }
                    [System.IO.File]::WriteAllText($f.FullName, $new, $DtUtf8)
                    $n++
                } catch {}
            }
        }
    } catch {}
    return $n
}

# -> number of sessions marked to reopen with Remote Control at launch.
# $fromAcctId: the account that was live before the switch (see
# Clear-ForeignRemoteControlSpawn); leave it out when the account didn't change.
function Set-RemoteControlRestore($root, $liveIds, $fromAcctId = '') {
    [void](Clear-ForeignRemoteControlSpawn $root $fromAcctId)
    if (Test-Path (Join-Path $DtStore '.no-rc-restore')) { return 0 }
    $now = [long][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $restored = 0
    try {
        # Pinned first, then the most recently active; the first $limit are
        # marked to reopen at launch, all get Remote Control on.
        $limit = Get-RcRestoreLimit
        $order = @(Get-RcRestoreCandidates $root $liveIds)
        for ($k = 0; $k -lt $order.Count; $k++) {
            $c = $order[$k]
            try {
                $new = $c.Text
                if ($c.Obj.remoteControlUserEnabled -ne $true) { $new = Set-TopLevelJsonValue $new $c.Obj 'remoteControlUserEnabled' 'true' }
                $reopen = $k -lt $limit
                if ($reopen -and $null -ne $new) {
                    $mark = '{"at":' + $now + ',"accountId":"' + $c.Acct + '"}'
                    $new  = Set-TopLevelJsonValue $new ($new | ConvertFrom-Json) 'remoteControlLiveAtUpdateQuit' $mark
                }
                if ($null -eq $new) { continue }
                $chk = $new | ConvertFrom-Json                    # must still be valid JSON
                if ($chk.remoteControlUserEnabled -ne $true) { continue }
                if ($reopen -and $chk.remoteControlLiveAtUpdateQuit.accountId -ne $c.Acct) { continue }
                if ($new -ne $c.Text) { [System.IO.File]::WriteAllText($c.Path, $new, $DtUtf8) }
                if ($reopen) { $restored++ }
            } catch {}
        }
    } catch {}
    return $restored
}

# -> the sessions of the account $root is signed in to that should have Remote
#    Control after a switch: the ones that were open ($liveIds: local_<id> or
#    CLI ids) and the pinned ones; not archived, Remote Control not switched off
#    by hand. Pinned first, then the most recently active. Each item has
#    Id (local_<id>), Path, Text, Obj, Acct, Pinned, Activity.
function Get-RcRestoreCandidates($root, $liveIds) {
    $want = @{}
    foreach ($i in @($liveIds)) { if ($i) { $want[([string]$i).ToLower()] = $true } }
    $pins = @{}
    foreach ($i in @(Get-PinnedCodeSessionIds $root)) { $pins[$i] = $true }
    if ($want.Count -eq 0 -and $pins.Count -eq 0) { return @() }
    $cands = @()
    try {
        $dirs = @(Get-SessionDirs $root)
        # Only the account this profile belongs to: its folder is the one the
        # app lists, and its id is what the restore pass checks.
        $acctId = Get-ProfileAccountId $root
        if ($acctId) {
            $dirs = @($dirs | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq $acctId })
        }

        foreach ($dir in $dirs) {
            $acct = Split-Path (Split-Path $dir -Parent) -Leaf
            foreach ($f in @(Get-ChildItem $dir -File -Force -Filter 'local_*.json' -ErrorAction SilentlyContinue)) {
                try {
                    $id     = $f.BaseName.ToLower()
                    $pinned = $pins.ContainsKey($id)
                    $text   = [System.IO.File]::ReadAllText($f.FullName)
                    $j      = $text | ConvertFrom-Json
                    $cli    = ([string]$j.cliSessionId).ToLower()
                    $open   = $want.ContainsKey($id) -or ($cli -and $want.ContainsKey($cli))
                    if (-not ($open -or $pinned)) { continue }
                    if ($j.isArchived -or $j.remoteControlUserEnabled -eq $false) { continue }
                    if ($j.scheduledTaskId) { continue }        # a task's own run: unattended, no Remote Control
                    $act = 0.0; if ($j.lastActivityAt) { $act = [double]$j.lastActivityAt }
                    $cands += [pscustomobject]@{ Id = $f.BaseName; Path = $f.FullName; Text = $text; Obj = $j; Acct = $acct; Pinned = $pinned; Activity = $act }
                } catch {}
            }
        }
    } catch {}
    return @($cands | Sort-Object -Property @{ Expression = 'Pinned'; Descending = $true }, @{ Expression = 'Activity'; Descending = $true })
}

# -- Remote Control back on after a switch -------------------------------------
# The app's own reconnect at launch is switched off server-side (its log says
# "outcome":"gate_off"), and a session only reconnects when it is sent a
# message. The app's Remote Control switch, though, can be turned on for any
# session that is running, with no message. So after a switch:
#   1. the switcher writes the sessions to bring back (Get-RcRestoreCandidates,
#      at most Get-RcRestoreLimit) to ~/.claude-accounts/.rc-restore-ids and
#      sets the one-time scheduled task "restore-remote-control" to come due
#      $DtRcTaskDelaySec after the switch;
#   2. once the app is up it opens those sessions, which starts them;
#   3. the task (a short run in the app) turns their Remote Control switch on.
# The task must exist in the account being loaded; Get-ShareTaskIds always
# shares it. Create ~/.claude-accounts/.no-rc-reconnect to turn this off.
$DtRcTaskId       = 'restore-remote-control'
$DtRcIdsFile      = Join-Path $DtStore '.rc-restore-ids'
$DtRcTaskDelaySec = 45

function Test-RcReconnectOn { return -not (Test-Path (Join-Path $DtStore '.no-rc-reconnect')) }

# -> local_<id>s written to .rc-restore-ids (also when the task is missing:
#    the sessions are still opened, one message away from Remote Control).
function Set-RcReconnectAfterSwitch($root, $liveIds) {
    Remove-Item -LiteralPath $DtRcIdsFile -Force -ErrorAction SilentlyContinue
    if (-not (Test-RcReconnectOn)) { return @() }
    $ids = @(Get-RcRestoreCandidates $root $liveIds | Select-Object -First (Get-RcRestoreLimit) | ForEach-Object { $_.Id })
    if ($ids.Count -eq 0) { return @() }
    try { [System.IO.File]::WriteAllText($DtRcIdsFile, (($ids -join "`r`n") + "`r`n"), $DtUtf8) } catch { return @() }
    [void](Set-TasksDue $root @($DtRcTaskId) ($DtRcTaskDelaySec * 1000))
    return $ids
}

# -- Open chosen sessions after a switch ----------------------------------------
# Remote Control connects when a session is sent a message, not when it is
# opened, and where the app's own restore at launch is off nothing reconnects
# by itself. So after a switch the switcher opens the sessions listed in
# ~/.claude-accounts/.open-after-switch (one local_<id> per line, e.g. a
# phone "dispatcher"): each is then one message away from Remote Control.
# No file, no change.
function Get-OpenAfterSwitchIds {
    $f = Join-Path $DtStore '.open-after-switch'
    if (-not (Test-Path $f)) { return @() }
    return @(Get-Content $f -ErrorAction SilentlyContinue | ForEach-Object { $_.Trim() } |
             Where-Object { $_ -match '^local_[0-9A-Za-z_-]+$' } | Select-Object -Unique)
}

# Waits until the app's Code tab is up: the log shows the session restore pass
# (or another late startup line) after the last "Starting app".
function Wait-ClaudeCodeReady($log = (Join-Path $env:LOCALAPPDATA 'Claude\logs\main.log'), $timeoutSec = 60) {
    $end = (Get-Date).AddSeconds($timeoutSec)
    do {
        try {
            $lines = @(Get-Content -LiteralPath $log -Tail 3000 -ErrorAction Stop)
            $start = -1
            for ($i = $lines.Count - 1; $i -ge 0; $i--) { if ($lines[$i] -match '\] Starting app') { $start = $i; break } }
            if ($start -ge 0) {
                for ($i = $start + 1; $i -lt $lines.Count; $i++) {
                    if ($lines[$i] -match 'Remote Control restore after update|\[CCDScheduledTasks\] Renderer listener ready') { return $true }
                }
            }
        } catch {}
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $end)
    return $false
}

# -> number of sessions opened. $rcIds: sessions that get Remote Control back
# (Set-RcReconnectAfterSwitch); they are opened last-first, so the most
# important one ends up in front.
function Open-SessionsAfterSwitch($rcIds = @()) {
    $rcIds = @($rcIds)
    $ids = @(@(Get-OpenAfterSwitchIds) + @($rcIds[($rcIds.Count - 1)..0] | Where-Object { $_ }) | Select-Object -Unique)
    if ($rcIds.Count -eq 0) { $ids = @(Get-OpenAfterSwitchIds) }
    if ($ids.Count -eq 0) { return 0 }
    [void](Wait-ClaudeCodeReady)
    Start-Sleep -Seconds 2
    $n = 0
    foreach ($id in $ids) {
        try { Start-Process "claude://claude.ai/epitaxy/$id" -ErrorAction Stop; $n++; Start-Sleep -Seconds 2 } catch {}
    }
    if ($rcIds.Count -gt 0) {
        Write-Host "Opened $($rcIds.Count) session(s); Remote Control comes back on for them in about a minute." -ForegroundColor DarkGray
    } elseif ($n -gt 0) {
        Write-Host "Opened $n session(s) from .open-after-switch: send one a message to connect it to Remote Control." -ForegroundColor DarkGray
    }
    return $n
}

# -- Scheduled tasks that follow you between accounts --------------------------
# The app keeps each account's list of scheduled tasks in
# claude-code-sessions\<account>\<org>\scheduled-tasks.json (the prompts
# themselves are shared, in ~/.claude/scheduled-tasks). Tasks named in
# ~/.claude-accounts/.share-tasks (one task id per line) are copied into the
# account being loaded; for a task it already has, the settings (schedule,
# on/off, model, permission mode, approvals) follow the most recently saved
# copy. Run history is never copied. No file, no change.
$DtTaskSettings = @('displayName', 'cronExpression', 'fireAt', 'enabled', 'filePath', 'cwd', 'useWorktree',
                    'model', 'permissionMode', 'approvedPermissions')
$DtTaskRuntime  = @('lastRunAt', 'lastScheduledFor', 'missedRunScanFloor')

function Get-ShareTaskIds {
    $ids = @()
    if (Test-RcReconnectOn) { $ids += $DtRcTaskId }       # Remote Control back on after a switch
    $f = Join-Path $DtStore '.share-tasks'
    if (Test-Path $f) {
        $ids += @(Get-Content $f -ErrorAction SilentlyContinue | ForEach-Object { $_.Trim() } |
                  Where-Object { $_ -match '^[A-Za-z0-9][A-Za-z0-9_.-]*$' })
    }
    return @($ids | Select-Object -Unique)
}

# -> number of task entries added or updated in $targetProfile.
function Sync-ScheduledTasks($sourceProfiles, $targetProfile) {
    $ids = @(Get-ShareTaskIds)
    if ($ids.Count -eq 0) { return 0 }
    $changed = 0
    try {
        $acct = Get-ProfileAccountId $targetProfile
        if (-not $acct) { return 0 }
        $tDirs = @(Get-SessionDirs $targetProfile | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq $acct })
        if ($tDirs.Count -eq 0) { return 0 }

        # Newest saved copy of each shared task, from every other profile.
        $best = @{}
        foreach ($sp in @($sourceProfiles)) {
            if (-not $sp -or ($sp -eq $targetProfile)) { continue }
            foreach ($d in @(Get-SessionDirs $sp)) {
                $f = Join-Path $d 'scheduled-tasks.json'
                if (-not (Test-Path -LiteralPath $f)) { continue }
                try {
                    $when = (Get-Item -LiteralPath $f).LastWriteTimeUtc
                    $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
                    foreach ($e in @($j.scheduledTasks)) {
                        if ($null -eq $e -or $ids -notcontains [string]$e.id) { continue }
                        if (-not $best.ContainsKey([string]$e.id) -or $best[[string]$e.id].When -lt $when) {
                            $best[[string]$e.id] = [pscustomobject]@{ Entry = $e; When = $when }
                        }
                    }
                } catch {}
            }
        }
        if ($best.Count -eq 0) { return 0 }

        foreach ($d in $tDirs) {
            $f = Join-Path $d 'scheduled-tasks.json'
            try {
                if (Test-Path -LiteralPath $f) {
                    $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
                    $when = (Get-Item -LiteralPath $f).LastWriteTimeUtc
                } else {
                    $j = [pscustomobject]@{ scheduledTasks = @(); recordedSkips = [pscustomobject]@{} }
                    $when = [datetime]::MinValue
                }
                $list = @($j.scheduledTasks | Where-Object { $null -ne $_ })
                $n = 0
                foreach ($id in $best.Keys) {
                    $src  = $best[$id]
                    $have = $list | Where-Object { [string]$_.id -eq $id } | Select-Object -First 1
                    if (-not $have) {
                        $copy = $src.Entry | ConvertTo-Json -Depth 20 | ConvertFrom-Json
                        foreach ($k in $DtTaskRuntime) { if ($copy.PSObject.Properties[$k]) { $copy.PSObject.Properties.Remove($k) } }
                        $list += $copy; $n++
                    } elseif ($src.When -gt $when) {
                        $diff = $false
                        foreach ($k in $DtTaskSettings) {
                            $sv = $src.Entry.PSObject.Properties[$k]
                            $tv = $have.PSObject.Properties[$k]
                            $sj = if ($sv) { $sv.Value | ConvertTo-Json -Depth 20 -Compress } else { $null }
                            $tj = if ($tv) { $tv.Value | ConvertTo-Json -Depth 20 -Compress } else { $null }
                            if ($sj -eq $tj) { continue }
                            if ($sv) {
                                $val = $sv.Value | ConvertTo-Json -Depth 20 | ConvertFrom-Json
                                if ($sv.Value -is [array]) { $val = @($val) }
                                if ($tv) { $have.$k = $val } else { $have | Add-Member -NotePropertyName $k -NotePropertyValue $val }
                            } else { $have.PSObject.Properties.Remove($k) }
                            $diff = $true
                        }
                        if ($diff) { $n++ }
                    }
                }
                if ($n -gt 0) {
                    $j.scheduledTasks = [object[]]$list
                    $json = ConvertTo-Json -InputObject $j -Depth 30
                    $chk = $json | ConvertFrom-Json                  # must still be valid JSON
                    if (@($chk.scheduledTasks).Count -ne $list.Count) { continue }
                    if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination ($f + '.pre-share') -Force -ErrorAction SilentlyContinue }
                    [System.IO.File]::WriteAllText($f, $json, $DtUtf8)
                    $changed += $n
                }
            } catch {}
        }
    } catch {}
    return $changed
}

# -- One-time tasks that run after each switch ---------------------------------
# A one-time scheduled task listed in ~/.claude-accounts/.run-after-switch (one
# task id per line) is set to come due right now in the account just loaded,
# while Claude is still closed; the app runs a task that came due while it was
# closed when it starts. Used to wake a phone dispatcher once per switch
# instead of on a timer. Recurring (cron) tasks are left alone.
function Get-RunAfterSwitchIds {
    $f = Join-Path $DtStore '.run-after-switch'
    if (-not (Test-Path $f)) { return @() }
    return @(Get-Content $f -ErrorAction SilentlyContinue | ForEach-Object { $_.Trim() } |
             Where-Object { $_ -match '^[A-Za-z0-9][A-Za-z0-9_.-]*$' } | Select-Object -Unique)
}

# -> number of tasks set to run.
function Set-TasksDueAfterSwitch($root) {
    return (Set-TasksDue $root @(Get-RunAfterSwitchIds) 0)
}

# Sets the one-time tasks $ids of the account $root is signed in to to come due
# $delayMs from now. -> number of tasks set to run.
function Set-TasksDue($root, $ids, $delayMs) {
    $ids = @($ids)
    if ($ids.Count -eq 0) { return 0 }
    $armed = 0
    try {
        $acct = Get-ProfileAccountId $root
        if (-not $acct) { return 0 }
        $now = [long][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + [long]$delayMs
        foreach ($d in @(Get-SessionDirs $root | Where-Object { (Split-Path (Split-Path $_ -Parent) -Leaf) -eq $acct })) {
            $f = Join-Path $d 'scheduled-tasks.json'
            if (-not (Test-Path -LiteralPath $f)) { continue }
            try {
                $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
                $n = 0
                foreach ($e in @($j.scheduledTasks)) {
                    if ($null -eq $e -or $ids -notcontains [string]$e.id) { continue }
                    if ($e.PSObject.Properties['cronExpression'] -and $e.cronExpression) { continue }
                    if ($e.PSObject.Properties['fireAt']) { $e.fireAt = $now } else { $e | Add-Member -NotePropertyName fireAt -NotePropertyValue $now }
                    if ($e.PSObject.Properties['enabled']) { $e.enabled = $true } else { $e | Add-Member -NotePropertyName enabled -NotePropertyValue $true }
                    # The app skips a one-time task that already has a run recorded,
                    # so drop the last run before arming it again.
                    foreach ($p in $DtTaskRuntime) { $e.PSObject.Properties.Remove($p) }
                    $n++
                }
                if ($n -gt 0) {
                    $json = ConvertTo-Json -InputObject $j -Depth 30
                    $chk = $json | ConvertFrom-Json                  # must still be valid JSON
                    if (@($chk.scheduledTasks).Count -ne @($j.scheduledTasks).Count) { continue }
                    [System.IO.File]::WriteAllText($f, $json, $DtUtf8)
                    $armed += $n
                }
            } catch {}
        }
    } catch {}
    return $armed
}

# -- Closing Claude cleanly ------------------------------------------------------
# Upstream's Stop-Claude kills the app outright (Stop-Process -Force), so its
# Code sessions, their Remote Control links and its MCP servers never get to
# shut down. The app does quit cleanly when Windows asks it to close for an
# update ("Windows session ending (close-app) - quitting the app" in its log,
# after it has stopped its sessions and MCP servers), and that request is what
# the Restart Manager's RmShutdown sends. So Stop-Claude first asks the app's
# main process to close that way and waits for it; whatever is still running
# afterwards is killed as before.
# Create ~/.claude-accounts/.no-graceful-close to turn this off.
$DtRmSource = @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class CasRestartManager {
    [StructLayout(LayoutKind.Sequential)]
    public struct RM_UNIQUE_PROCESS { public int dwProcessId; public uint StartLow; public uint StartHigh; }
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    static extern int RmStartSession(out uint handle, int flags, StringBuilder key);
    [DllImport("rstrtmgr.dll")]
    static extern int RmEndSession(uint handle);
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    static extern int RmRegisterResources(uint handle, uint nFiles, string[] files, uint nApps,
                                          RM_UNIQUE_PROCESS[] apps, uint nServices, string[] services);
    [DllImport("rstrtmgr.dll")]
    static extern int RmShutdown(uint handle, uint flags, IntPtr progress);
    // Asks one process to close the way Windows does before an update.
    // -> 0 when it closed; a Win32 error code otherwise (351: it refused).
    public static int Close(int pid, DateTime startTime) {
        uint h;
        int r = RmStartSession(out h, 0, new StringBuilder(64));
        if (r != 0) return r;
        try {
            long ft = startTime.ToFileTime();
            RM_UNIQUE_PROCESS p = new RM_UNIQUE_PROCESS();
            p.dwProcessId = pid;
            p.StartLow = (uint)(ft & 0xFFFFFFFF);
            p.StartHigh = (uint)((ulong)ft >> 32);
            r = RmRegisterResources(h, 0, null, 1, new RM_UNIQUE_PROCESS[] { p }, 0, null);
            if (r != 0) return r;
            return RmShutdown(h, 0, IntPtr.Zero);
        } finally { RmEndSession(h); }
    }
}
'@

# The app's main (browser) process among $procs: named Claude, not the CLI
# bundled in the profile, and not one of Electron's helpers (--type=...).
# $cmdLines: process id -> command line.
function Select-ClaudeMainProcess($procs, $cmdLines, $root) {
    return @(@($procs) | Where-Object {
        $p = $null
        try { $p = [string]$_.Path } catch {}
        $c = [string]$cmdLines[[int]$_.Id]
        ($_.ProcessName -eq 'Claude') -and
        -not ($root -and $p -and $p.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) -and
        ($c -notmatch '--type=')
    })
}

# -> $true if the app's main process quit cleanly within $timeoutSec.
function Close-ClaudeGracefully($root, $timeoutSec = 15) {
    if (Test-Path (Join-Path $DtStore '.no-graceful-close')) { return $false }
    try {
        $procs = @(Get-DesktopProcesses $root)
        if ($procs.Count -eq 0) { return $false }
        $cmd = @{}
        foreach ($c in @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" -ErrorAction Stop)) {
            $cmd[[int]$c.ProcessId] = [string]$c.CommandLine
        }
        $main = @(Select-ClaudeMainProcess $procs $cmd $root)
        if ($main.Count -eq 0) { return $false }
        if (-not ('CasRestartManager' -as [type])) { Add-Type -TypeDefinition $DtRmSource -ErrorAction Stop }
        Write-Host "Asking Claude to close..." -ForegroundColor DarkGray
        $closed = $true
        foreach ($m in $main) {
            # A refusal (non-zero result) is fine: whatever is still running
            # after the wait is killed by Stop-Claude as before.
            [void][CasRestartManager]::Close([int]$m.Id, $m.StartTime)
            if (-not $m.WaitForExit($timeoutSec * 1000)) { $closed = $false }
        }
        return $closed
    } catch { return $false }
}

# -- A failed load puts the previous profile back --------------------------------
# If the chosen account's profile can't be copied in, upstream stops there with
# Claude closed and the live profile partly replaced. After a switch started
# from a phone (claude-switch-to.ps1) nobody is at the PC to fix that, so this
# copies back the backup taken a moment earlier and reopens Claude.
# -> $true if the previous profile was put back. Claude is reopened either way:
#    a running app is the only way back in from a phone.
function Restore-AfterFailedLoad($root, $backupDir) {
    $bp = Join-Path $backupDir 'profile'
    $ok = $false
    if (Test-Path -LiteralPath $bp) { $ok = [bool](Copy-ClaudeProfile $bp $root) }
    if ($ok) { Write-Host "Put the previous profile back." -ForegroundColor Yellow }
    else { Write-Host "Could not put the previous profile back either; the backup is still at $bp" -ForegroundColor Red }
    if (Start-Claude) { Write-Host "Reopened Claude." -ForegroundColor Yellow }
    else { Write-Host "The Claude app wasn't found to reopen - open it manually." -ForegroundColor Yellow }
    return $ok
}

# -- Hands-free switch (claude-switch-to.ps1) ---------------------------------
# The saved account named by $name: an exact email, or a part of one that
# matches only one account. $null when none or several match.
function Resolve-SwitchAccount([object[]]$list, [string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return $null }
    $n = $name.Trim()
    $exact = @($list | Where-Object { $_.Email -ieq $n })
    if ($exact.Count -eq 1) { return $exact[0] }
    $part = @($list | Where-Object { $_.Email.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
    if ($part.Count -eq 1) { return $part[0] }
    return $null
}

# The answer to one of claude-switch.ps1's questions. Any other question gets
# '' (which cancels), so a new upstream prompt is never answered "yes" by accident.
function Get-SwitchAnswer([string]$prompt, [int]$pick) {
    if ($prompt -match '^Pick an account number') { return [string]$pick }
    if ($prompt -match '^Go back to .* now\? \[Y/n\]') { return 'y' }
    return ''
}

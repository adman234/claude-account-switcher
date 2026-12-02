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


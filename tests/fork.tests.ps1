# Tests for this fork's additions (src/fork-desktop.ps1, src/fork-cli.ps1).
# Plain checks in the style of the upstream tests; no real Claude app or
# account is touched - everything runs in a throw-away folder.
#
#   pwsh       tests/fork.tests.ps1
#   powershell tests/fork.tests.ps1      (Windows PowerShell 5.1)
param([string]$Work = (Join-Path ([System.IO.Path]::GetTempPath()) ('cas-fork-' + [guid]::NewGuid().ToString('N'))))

$ErrorActionPreference = 'Stop'
$repo  = Split-Path $PSScriptRoot -Parent
$fails = 0
$utf8  = New-Object System.Text.UTF8Encoding($false)

function Check($name, $cond) {
    if ($cond) { Write-Host "  ok    $name" -ForegroundColor Green }
    else { Write-Host "  FAIL  $name" -ForegroundColor Red; $script:fails++ }
}
function Put($path, $text) {
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    [System.IO.File]::WriteAllText($path, $text, $utf8)
}
function Text($path) { return [System.IO.File]::ReadAllText($path) }

New-Item -ItemType Directory -Force -Path $Work | Out-Null
$env:USERPROFILE = Join-Path $Work 'user'
. (Join-Path $repo 'src\desktop-common.ps1')
. (Join-Path $repo 'src\cc-common.ps1')
New-Item -ItemType Directory -Force -Path $DtStore | Out-Null

$acct  = '11111111-1111-1111-1111-111111111111'
$other = '22222222-2222-2222-2222-222222222222'
$org   = '33333333-3333-3333-3333-333333333333'

Write-Host "Fork tests (PowerShell $($PSVersionTable.PSVersion))"

# -- Hooks are loaded -----------------------------------------------------------
foreach ($fn in 'Update-NewerSessionEntry', 'Sync-DesktopConfig', 'Get-LiveCodeSessionIds', 'Set-RemoteControlRestore', 'Sync-SharedFiles', 'Close-ClaudeGracefully', 'Restore-AfterFailedLoad') {
    Check "$fn is loaded through the upstream scripts" ([bool](Get-Command $fn -ErrorAction SilentlyContinue))
}

# -- Update-NewerSessionEntry -----------------------------------------------------
$src = Join-Path $Work 'newer\src.json'; $dst = Join-Path $Work 'newer\dst.json'
Put $src '{"title":"from other account","lastActivityAt":200}'
Put $dst '{"title":"here","lastActivityAt":100}'
Check 'a newer entry from another account replaces the older one' ((Update-NewerSessionEntry $src $dst) -eq 1 -and (Text $dst) -match 'from other account')
Put $dst '{"title":"here","lastActivityAt":300}'
Check 'an older entry does not replace a newer one' ((Update-NewerSessionEntry $src $dst) -eq 0 -and (Text $dst) -match '"here"')
Put $dst '{"title":"archived here","lastActivityAt":100,"isArchived":true}'
Check 'an entry archived here is left alone' ((Update-NewerSessionEntry $src $dst) -eq 0 -and (Text $dst) -match 'archived here')

# -- Sync-CodeSessions uses it ------------------------------------------------------
$pA = Join-Path $Work 'sync\A'; $pB = Join-Path $Work 'sync\B'
Put (Join-Path $pA 'config.json') ('{"lastKnownAccountUuid":"' + $acct + '"}')
Put (Join-Path $pA "claude-code-sessions\$acct\$org\local_s1.json") '{"cliSessionId":"c1","lastActivityAt":100,"title":"old"}'
Put (Join-Path $pB "claude-code-sessions\$other\$org\local_s1.json") '{"cliSessionId":"c1","lastActivityAt":500,"title":"new"}'
[void](Sync-CodeSessions @($pB) $pA)
Check 'Sync-CodeSessions takes the newer copy of a shared session' ((Text (Join-Path $pA "claude-code-sessions\$acct\$org\local_s1.json")) -match '"new"')

# -- Sync-DesktopConfig ------------------------------------------------------------
$cS = Join-Path $Work 'cfg\src'; $cT = Join-Path $Work 'cfg\dst'
Put (Join-Path $cS 'claude_desktop_config.json') '{"mcpServers":{"one":{"command":"a"}},"preferences":{"ccRemoteControlDefaultEnabled":true,"launchPreviewAllowedOrigins":["https://a.test"],"sidebarMode":"x"}}'
Put (Join-Path $cT 'claude_desktop_config.json') '{"mcpServers":{"two":{"command":"b"}},"preferences":{"launchPreviewAllowedOrigins":["https://b.test"],"sidebarMode":"keep"}}'
$n = Sync-DesktopConfig @($cS) $cT
$t = Get-Content (Join-Path $cT 'claude_desktop_config.json') -Raw | ConvertFrom-Json
Check 'MCP servers are added, existing ones kept' ($t.mcpServers.one -and $t.mcpServers.two)
Check 'the Remote Control default follows to an account that never set it' ($t.preferences.ccRemoteControlDefaultEnabled -eq $true)
Check 'allow-lists are merged as arrays' (@($t.preferences.launchPreviewAllowedOrigins).Count -eq 2)
Check 'a preference the account already set is not overwritten' ($t.preferences.sidebarMode -eq 'keep' -and $n -ge 3)

# -- Set-TopLevelJsonValue -----------------------------------------------------------
$o = '{"a":1,"m":{"at":1,"accountId":"x"},"s":"v"}'
Check 'a new top-level key is inserted first' ((Set-TopLevelJsonValue $o ($o | ConvertFrom-Json) 'k' 'true') -eq ('{"k":true,' + $o.Substring(1)))
Check 'an existing flat object is replaced in place' ((Set-TopLevelJsonValue $o ($o | ConvertFrom-Json) 'm' '{"at":2}') -eq '{"a":1,"m":{"at":2},"s":"v"}')
$nested = '{"a":{"k":1}}'
Check 'a key that only exists nested is not touched' ($null -eq (Set-TopLevelJsonValue $nested ($nested | ConvertFrom-Json) 'k' 'true'))

# -- Set-RemoteControlRestore ----------------------------------------------------------
$root = Join-Path $Work 'rc'
Put (Join-Path $root 'config.json') ('{"lastKnownAccountUuid":"' + $acct + '"}')
$dir  = Join-Path $root "claude-code-sessions\$acct\$org"
# Deeply nested values, unicode escapes and odd spacing must survive byte for byte.
$uEsc   = [string][char]92 + 'u00e9'          # a JSON unicode escape, built so this file stays ASCII
$byHost = '{"sessionId":"local_aaa","cliSessionId":"cli-a","title":"T ' + $uEsc + '","nested":{"list":[[1],[]],"empty":{}},"x":   1}'
$byCli  = '{"sessionId":"local_bbb","cliSessionId":"cli-b","remoteControlLiveAtUpdateQuit":{"at":1,"accountId":"old"}}'
Put (Join-Path $dir 'local_aaa.json') $byHost
Put (Join-Path $dir 'local_bbb.json') $byCli
Put (Join-Path $dir 'local_ccc.json') '{"sessionId":"local_ccc","cliSessionId":"cli-c","remoteControlUserEnabled":false}'
Put (Join-Path $dir 'local_ddd.json') '{"sessionId":"local_ddd","cliSessionId":"cli-d","isArchived":true}'
Put (Join-Path $dir 'local_eee.json') '{"sessionId":"local_eee","cliSessionId":"cli-e"}'
$otherFile = Join-Path $root "claude-code-sessions\$other\$org\local_aaa.json"
Put $otherFile $byHost

$m = Set-RemoteControlRestore $root @('local_AAA', 'cli-b', 'cli-c', 'cli-d')
$a = Text (Join-Path $dir 'local_aaa.json'); $aj = $a | ConvertFrom-Json
$b = (Text (Join-Path $dir 'local_bbb.json')) | ConvertFrom-Json
Check 'open sessions are marked (matched by app id and by CLI id)' ($m -eq 2)
Check 'marked sessions get Remote Control on' ($aj.remoteControlUserEnabled -eq $true -and $b.remoteControlUserEnabled -eq $true)
Check 'the restore mark names the account folder' ($aj.remoteControlLiveAtUpdateQuit.accountId -eq $acct -and $b.remoteControlLiveAtUpdateQuit.accountId -eq $acct)
Check 'an older restore mark is replaced, not duplicated' (([regex]::Matches((Text (Join-Path $dir 'local_bbb.json')), 'remoteControlLiveAtUpdateQuit')).Count -eq 1)
$stripped = $a -replace '^\{"remoteControlLiveAtUpdateQuit":\{[^{}]*\},', '{' -replace '^\{"remoteControlUserEnabled":true,', '{'
Check 'every other byte of the session file is unchanged' ($stripped -eq $byHost)
Check 'Remote Control switched off by hand stays off' ((Text (Join-Path $dir 'local_ccc.json')) -notmatch 'LiveAtUpdateQuit')
Check 'archived sessions are not marked' ((Text (Join-Path $dir 'local_ddd.json')) -notmatch 'LiveAtUpdateQuit')
Check 'sessions that were not open are not marked' ((Text (Join-Path $dir 'local_eee.json')) -notmatch 'LiveAtUpdateQuit')
Check "another account's folder is never touched" ((Text $otherFile) -eq $byHost)
Put (Join-Path $DtStore '.no-rc-restore') ''
Check '.no-rc-restore turns it off' ((Set-RemoteControlRestore $root @('cli-e')) -eq 0)
Remove-Item (Join-Path $DtStore '.no-rc-restore') -Force
Check 'no open sessions means nothing to do' ((Set-RemoteControlRestore $root @()) -eq 0)

# Pinned sessions come first and are restored even when they were not open.
$pr  = Join-Path $Work 'rcpin'
$pd  = Join-Path $pr "claude-code-sessions\$acct\$org"
Put (Join-Path $pr 'config.json') ('{"lastKnownAccountUuid":"' + $acct + '"}')
Put (Join-Path $pr 'claude_desktop_config.json') '{"preferences":{"epitaxyPrefs":{"starred-local-code-sessions":["local_pin"]}}}'
Put (Join-Path $pd 'local_pin.json')   '{"sessionId":"local_pin","cliSessionId":"cli-pin","lastActivityAt":100}'
Put (Join-Path $pd 'local_new.json')   '{"sessionId":"local_new","cliSessionId":"cli-new","lastActivityAt":900}'
Put (Join-Path $pd 'local_mid.json')   '{"sessionId":"local_mid","cliSessionId":"cli-mid","lastActivityAt":500}'
Put (Join-Path $pd 'local_idle.json')  '{"sessionId":"local_idle","cliSessionId":"cli-idle","lastActivityAt":999}'
Put (Join-Path $DtStore '.rc-restore-limit') '2'
$r = Set-RemoteControlRestore $pr @('cli-new', 'cli-mid')
$pin = (Text (Join-Path $pd 'local_pin.json')) | ConvertFrom-Json
$new = (Text (Join-Path $pd 'local_new.json')) | ConvertFrom-Json
$mid = (Text (Join-Path $pd 'local_mid.json')) | ConvertFrom-Json
Check 'the restore limit is honoured' ($r -eq 2)
Check 'a pinned session is restored first, even if it was not open' ($pin.remoteControlUserEnabled -eq $true -and $pin.remoteControlLiveAtUpdateQuit.accountId -eq $acct)
Check 'then the most recently active open session' ($new.remoteControlLiveAtUpdateQuit.accountId -eq $acct)
Check 'open sessions past the limit get Remote Control on but are not reopened' ($mid.remoteControlUserEnabled -eq $true -and $null -eq $mid.remoteControlLiveAtUpdateQuit)
Check 'sessions neither open nor pinned are untouched' ((Text (Join-Path $pd 'local_idle.json')) -notmatch 'remoteControl')
Remove-Item (Join-Path $DtStore '.rc-restore-limit') -Force
Check 'pinned sessions alone are enough to act on' ((Set-RemoteControlRestore $pr @()) -ge 1)
Check 'Get-LiveCodeSessionIds runs without a Claude app' ($null -ne @(Get-LiveCodeSessionIds $root))

# Sessions started from a phone keep their old account's link: dropped only when the account changed.
$o = '{"a":1,"remoteControlSpawn":{"ccrSessionId":"cse_x","rcChild":false},"s":"v"}'
Check 'a flat object key is removed with its comma' ((Remove-TopLevelJsonKey $o 'remoteControlSpawn') -eq '{"a":1,"s":"v"}')
Check 'a first key is removed with its comma' ((Remove-TopLevelJsonKey '{"k":true,"a":1}' 'k') -eq '{"a":1}')
$spawn = '{"sessionId":"local_sp","cliSessionId":"cli-sp","bridgeSessionIds":["cse_x"],"remoteControlSpawn":{"ccrSessionId":"cse_x","folder":"C:\\w","rcChild":false},"lastActivityAt":5}'
Put (Join-Path $pd 'local_sp.json') $spawn
[void](Set-RemoteControlRestore $pr @('cli-sp'))
Check 'without a previous account the phone-start record is kept' ((Text (Join-Path $pd 'local_sp.json')) -match 'remoteControlSpawn')
[void](Set-RemoteControlRestore $pr @('cli-sp') $acct)
Check 'switching back to the same account keeps it' ((Text (Join-Path $pd 'local_sp.json')) -match 'remoteControlSpawn')
[void](Set-RemoteControlRestore $pr @('cli-sp') 'other-account')
$sp = (Text (Join-Path $pd 'local_sp.json')) | ConvertFrom-Json
# Scheduled tasks listed in .share-tasks follow you between accounts.
$stS = Join-Path $Work 'stS'; $stT = Join-Path $Work 'stT'
Put (Join-Path $stS 'config.json') '{"lastKnownAccountUuid":"acct-s"}'
Put (Join-Path $stT 'config.json') '{"lastKnownAccountUuid":"acct-t"}'
$stSrcFile = Join-Path $stS 'claude-code-sessions\acct-s\org-1\scheduled-tasks.json'
$stDstFile = Join-Path $stT 'claude-code-sessions\acct-t\org-1\scheduled-tasks.json'
Put $stSrcFile '{"scheduledTasks":[{"id":"wake","cronExpression":"*/15 * * * *","enabled":true,"permissionMode":"auto","approvedPermissions":[{"toolName":"X"}],"lastRunAt":"2026-01-01T00:00:00Z"},{"id":"private","enabled":true}],"recordedSkips":{}}'
Put $stDstFile '{"scheduledTasks":[],"recordedSkips":{},"sundayAliasBoundaryStamped":true}'
(Get-Item $stDstFile).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddHours(-1)
Check 'no .share-tasks file means no tasks are shared' ((Sync-ScheduledTasks @($stS) $stT) -eq 0)
Put (Join-Path $DtStore '.share-tasks') "wake`r`n"
(Get-Item $stDstFile).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddHours(-1)
$stn = Sync-ScheduledTasks @($stS) $stT
$st = (Text $stDstFile) | ConvertFrom-Json
$w = @($st.scheduledTasks)
Check 'a listed task is copied, without its run history' ($stn -eq 1 -and $w.Count -eq 1 -and $w[0].id -eq 'wake' -and $w[0].permissionMode -eq 'auto' -and $null -eq $w[0].lastRunAt)
Check 'its approvals stay a list and other keys are kept' ((Text $stDstFile) -match '"approvedPermissions":\s*\[' -and $st.sundayAliasBoundaryStamped -eq $true)
Check 'tasks not listed in .share-tasks are not copied' (-not ($w | Where-Object { $_.id -eq 'private' }))
Check 'a second sync changes nothing' ((Sync-ScheduledTasks @($stS) $stT) -eq 0)
(Get-Item $stDstFile).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddHours(-1)
Put $stSrcFile '{"scheduledTasks":[{"id":"wake","cronExpression":"0 * * * *","enabled":false,"approvedPermissions":[{"toolName":"X"}]}]}'
[void](Sync-ScheduledTasks @($stS) $stT)
$w2 = @(((Text $stDstFile) | ConvertFrom-Json).scheduledTasks)[0]
Check 'settings follow a newer copy (schedule, on/off, mode)' ($w2.cronExpression -eq '0 * * * *' -and $w2.enabled -eq $false -and $null -eq $w2.permissionMode)
Remove-Item (Join-Path $DtStore '.share-tasks') -Force

# One-time tasks listed in .run-after-switch come due at the switch.
Put $stDstFile '{"scheduledTasks":[{"id":"wake","fireAt":1000,"enabled":false,"permissionMode":"auto","lastRunAt":"2026-01-01T00:00:00.000Z","lastScheduledFor":"2026-01-01T00:00:00.000Z"},{"id":"cron","cronExpression":"0 * * * *","enabled":false},{"id":"other","fireAt":5,"enabled":false}],"recordedSkips":{}}'
Check 'no .run-after-switch file means nothing is set to run' ((Set-TasksDueAfterSwitch $stT) -eq 0)
Put (Join-Path $DtStore '.run-after-switch') "wake`r`ncron`r`n"
$t0 = [long][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
$dn = Set-TasksDueAfterSwitch $stT
$ts = @(((Text $stDstFile) | ConvertFrom-Json).scheduledTasks)
Check 'a listed one-time task is set to run now and switched on' ($dn -eq 1 -and $ts[0].fireAt -ge $t0 -and $ts[0].enabled -eq $true -and $ts[0].permissionMode -eq 'auto')
Check 'its last run is cleared so the app runs it again' (-not $ts[0].PSObject.Properties['lastRunAt'] -and -not $ts[0].PSObject.Properties['lastScheduledFor'])
Check 'recurring and unlisted tasks are left alone' ($ts[1].enabled -eq $false -and $ts[2].fireAt -eq 5 -and $ts[2].enabled -eq $false)
Remove-Item (Join-Path $DtStore '.run-after-switch') -Force

# Remote Control back on after a switch: open sessions are listed for the
# restore task, which is shared to every account and set to come due shortly.
Check 'the restore task is always shared' (@(Get-ShareTaskIds) -contains $DtRcTaskId)
$rcDir = Join-Path $stT 'claude-code-sessions\acct-t\org-1'
Put (Join-Path $rcDir 'local_old.json')  '{"cliSessionId":"c-old","title":"old","lastActivityAt":100}'
Put (Join-Path $rcDir 'local_new.json')  '{"cliSessionId":"c-new","title":"new","lastActivityAt":200}'
Put (Join-Path $rcDir 'local_off.json')  '{"cliSessionId":"c-off","title":"off","lastActivityAt":300,"remoteControlUserEnabled":false}'
Put (Join-Path $rcDir 'local_task.json') '{"cliSessionId":"c-task","title":"task","lastActivityAt":400,"scheduledTaskId":"x"}'
Put (Join-Path $rcDir 'local_shut.json') '{"cliSessionId":"c-shut","title":"closed","lastActivityAt":500}'
Put $stDstFile ('{"scheduledTasks":[{"id":"' + $DtRcTaskId + '","fireAt":1,"enabled":false,"lastRunAt":"2026-01-01T00:00:00.000Z"}],"recordedSkips":{}}')
$t0 = [long][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
$rc = @(Set-RcReconnectAfterSwitch $stT @('c-old', 'local_new', 'c-off', 'c-task'))
Check 'open sessions are listed, newest first; closed, switched-off and task runs are not' (($rc -join ',') -eq 'local_new,local_old')
Check 'the list is written for the task' (((Text $DtRcIdsFile) -split "`r`n" | Where-Object { $_ }) -join ',' -eq 'local_new,local_old')
$rt = @(((Text $stDstFile) | ConvertFrom-Json).scheduledTasks)[0]
Check 'the restore task comes due after a delay, on, with its last run cleared' ($rt.fireAt -ge ($t0 + $DtRcTaskDelaySec * 1000) -and $rt.enabled -eq $true -and -not $rt.PSObject.Properties['lastRunAt'])
Put (Join-Path $DtStore '.no-rc-reconnect') ''
Check '.no-rc-reconnect turns it off and clears the list' ((@(Set-RcReconnectAfterSwitch $stT @('c-old')).Count -eq 0) -and -not (Test-Path $DtRcIdsFile) -and -not (@(Get-ShareTaskIds) -contains $DtRcTaskId))
Remove-Item (Join-Path $DtStore '.no-rc-reconnect') -Force
Get-ChildItem $rcDir -Filter 'local_*.json' | Remove-Item -Force

Check 'no .open-after-switch file means nothing is opened' ((Open-SessionsAfterSwitch) -eq 0)
Put (Join-Path $DtStore '.open-after-switch') "local_abc-1`r`n  local_abc-1 `r`nnot a session`r`nlocal_def`r`n"
$oa = @(Get-OpenAfterSwitchIds)
Check '.open-after-switch lists session ids once, skipping other lines' ($oa.Count -eq 2 -and $oa[0] -eq 'local_abc-1' -and $oa[1] -eq 'local_def')
Remove-Item (Join-Path $DtStore '.open-after-switch') -Force
$lg = Join-Path $Work 'main.log'
Put $lg "x [info] Starting app {`n x [info] [CCD] Remote Control restore after update: {}`n x [info] Starting app {`n"
Check 'not ready while the latest start has no startup line yet' (-not (Wait-ClaudeCodeReady $lg 1))
Put $lg "x [info] Starting app {`n x [info] [CCD] Remote Control restore after update: {}`n"
Check 'ready once the latest start logged its restore pass' (Wait-ClaudeCodeReady $lg 5)
Check 'after a switch from another account it is dropped' ($null -eq $sp.remoteControlSpawn -and $sp.bridgeSessionIds[0] -eq 'cse_x' -and $sp.remoteControlUserEnabled -eq $true)

# -- Sync-SharedFiles -------------------------------------------------------------------
$main = Join-Path $Work 'cli\main'; $d2 = Join-Path $Work 'cli\acct2'
Put (Join-Path $main 'CLAUDE.md') 'old'
Put (Join-Path $d2 'CLAUDE.md') 'new'
(Get-Item (Join-Path $main 'CLAUDE.md')).LastWriteTime = (Get-Date).AddHours(-1)
Put (Join-Path $d2 'settings.json') '{}'
$c = Sync-SharedFiles $main @([pscustomobject]@{ dir = $d2 })
Check 'the most recently edited shared file wins' ((Text (Join-Path $main 'CLAUDE.md')) -eq 'new')
Check 'the replaced copy is kept as .pre-sync' ((Text (Join-Path $main 'CLAUDE.md.pre-sync')) -eq 'old')
Check 'a folder missing a shared file gets it' ((Test-Path (Join-Path $main 'settings.json')) -and $c -eq 2)

# Hands-free switch (claude-switch-to.ps1).
$sw = @([pscustomobject]@{ Email = 'me@gmail.com' }, [pscustomobject]@{ Email = 'adam@work.org' }, [pscustomobject]@{ Email = 'claude@work.org' })
Check 'an exact email picks that account' ((Resolve-SwitchAccount $sw 'ADAM@work.org').Email -eq 'adam@work.org')
Check 'a unique part of an email picks that account' ((Resolve-SwitchAccount $sw 'gmail').Email -eq 'me@gmail.com' -and (Resolve-SwitchAccount $sw 'claude@').Email -eq 'claude@work.org')
Check 'a part that matches several accounts, or none, picks nothing' ($null -eq (Resolve-SwitchAccount $sw 'work.org') -and $null -eq (Resolve-SwitchAccount $sw 'nobody') -and $null -eq (Resolve-SwitchAccount $sw ' '))
Check 'the account question gets the chosen number' ((Get-SwitchAnswer 'Pick an account number (or Enter to cancel)' 3) -eq '3')
Check 'a failed switch goes back' ((Get-SwitchAnswer 'Go back to me@gmail.com now? [Y/n]' 1) -eq 'y')
Check 'every other question is answered no' ((Get-SwitchAnswer 'Switch anyway? [y/N]' 1) -eq '' -and (Get-SwitchAnswer 'Or type RESTORE to try this snapshot anyway (Enter to cancel)' 1) -eq '' -and (Get-SwitchAnswer 'Restore its saved snapshot over the live session anyway? [y/N]' 1) -eq '')
$ask = Join-Path $Work 'ask.ps1'
Put $ask '$r = Read-Host "Pick an account number (or Enter to cancel)"; "got $r"'
function Read-Host { param([Parameter(Position = 0)][object]$Prompt) Get-SwitchAnswer ([string]$Prompt) 2 }
$got = & $ask
Remove-Item Function:\Read-Host
Check 'a Read-Host function answers the prompts of a script it calls' ($got -eq 'got 2')
foreach ($e in 'one@gmail.com', 'two@work.org') {
    $ad = Join-Path $DtStore ($e -replace '@', '_')
    New-Item -ItemType Directory -Force (Join-Path $ad 'profile') | Out-Null
    Put (Join-Path $ad 'meta.json') ('{"email":"' + $e + '"}')
}
$swTo = Join-Path $PSScriptRoot '..\src\claude-switch-to.ps1'
$dry = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $swTo -Account work -DryRun
Check 'a dry run names the account and changes nothing' ($LASTEXITCODE -eq 0 -and "$dry" -match 'Would switch to two@work\.org')
$bad = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $swTo -Account nobody -DryRun
Check 'an unknown account is refused' ($LASTEXITCODE -eq 2 -and "$bad" -match 'No single saved account')

# -- Closing Claude cleanly (never touches a real app: only fakes and the flag) ----
$gr = Join-Path $Work 'gc\root'
$fake = @(
    [pscustomobject]@{ Id = 1; ProcessName = 'Claude'; Path = 'C:\Program Files\WindowsApps\Claude_1_x64__x\app\Claude.exe' },
    [pscustomobject]@{ Id = 2; ProcessName = 'Claude'; Path = 'C:\Program Files\WindowsApps\Claude_1_x64__x\app\Claude.exe' },
    [pscustomobject]@{ Id = 3; ProcessName = 'claude'; Path = (Join-Path $gr 'claude-code\2.1\claude.exe') }
)
$lines = @{ 1 = '"Claude.exe"'; 2 = '"Claude.exe" --type=renderer'; 3 = '"claude.exe" --output-format stream-json' }
$picked = @(Select-ClaudeMainProcess $fake $lines $gr)
Check 'Stop-Claude asks the app to close before killing it' ((Get-Command Stop-Claude).Definition -match 'Close-ClaudeGracefully')
Check 'a failed load in claude-switch.ps1 restores the backup' ((Text (Join-Path $repo 'src\claude-switch.ps1')) -match 'Restore-AfterFailedLoad \$root \$backup')
Check 'only the main app process is asked to close (not helpers or the bundled CLI)' ($picked.Count -eq 1 -and $picked[0].Id -eq 1)
Add-Type -TypeDefinition $DtRmSource
Check 'the Restart Manager helper compiles' ([bool]('CasRestartManager' -as [type]))
Put (Join-Path $DtStore '.no-graceful-close') ''
Check '.no-graceful-close turns it off' ((Close-ClaudeGracefully $gr) -eq $false)
Remove-Item (Join-Path $DtStore '.no-graceful-close') -Force

# -- Restore-AfterFailedLoad ----------------------------------------------------------
$fr = Join-Path $Work 'fail\root'; $fb = Join-Path $Work 'fail\backup'
Put (Join-Path $fb 'profile\config.json') '{"who":"before"}'
Put (Join-Path $fr 'config.json') '{"who":"half-loaded"}'
Put (Join-Path $fr 'stray.txt') 'from the failed load'
$script:started = 0
function Start-Claude { $script:started++; return $true }
$ok = Restore-AfterFailedLoad $fr $fb
Check 'a failed load puts the previous profile back' ($ok -and (Text (Join-Path $fr 'config.json')) -match 'before' -and -not (Test-Path (Join-Path $fr 'stray.txt')))
Check 'and reopens Claude' ($script:started -eq 1)
$ok = Restore-AfterFailedLoad $fr (Join-Path $Work 'fail\no-backup')
Check 'with no backup it still reopens Claude' (-not $ok -and $script:started -eq 2)
Remove-Item Function:\Start-Claude

Remove-Item $Work -Recurse -Force -ErrorAction SilentlyContinue
if ($fails) { Write-Host "$fails check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'all fork checks passed' -ForegroundColor Green
exit 0

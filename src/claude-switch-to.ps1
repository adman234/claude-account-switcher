# fork: switch the Claude desktop account without any prompts, so a session
# (such as a phone dispatcher reached over Remote Control) can ask for a switch.
#
#   claude-switch-to.ps1 -Account <email, or a part of it that names one account>
#
# The switch closes Claude, and with it the session that asked for it, so this
# starts a detached copy of itself (outside the app's process tree) and returns
# at once. That copy waits -DelaySeconds (so the caller can still reply), then
# runs claude-switch.ps1 with its questions answered:
#   - the account number          -> the account named by -Account
#   - "type RESTORE" / "[y/N]"     -> no (anything unusual cancels the switch)
#   - "Go back to ... now? [Y/n]"  -> yes (a failed switch goes back)
# The run is written to ~/.claude-accounts/switch-to.log (replaced each run).
param(
    [string]$Account,
    [int]$DelaySeconds = 15,
    [switch]$Run,       # internal: the detached copy
    [switch]$DryRun     # resolve the account and print the plan; change nothing
)

. (Join-Path $PSScriptRoot 'desktop-common.ps1')

# Resolve-SwitchAccount and Get-SwitchAnswer are in fork-desktop.ps1.
$list = @(Get-SavedAccounts)
$acct = Resolve-SwitchAccount $list $Account
if (-not $acct) {
    $names = ($list | ForEach-Object { $_.Email }) -join ', '
    Write-Output "No single saved account matches '$Account'. Saved accounts: $names"
    exit 2
}
$pick = [array]::IndexOf($list, $acct) + 1

if ($DryRun) {
    Write-Output "Would switch to $($acct.Email) (choice $pick of $($list.Count)) after $DelaySeconds s."
    exit 0
}

if (-not $Run) {
    if ($Account -notmatch '^[A-Za-z0-9@._+-]+$') { Write-Output "Account names may only use letters, digits and @._+-"; exit 2 }
    $delay = [Math]::Max(0, [Math]::Min(300, $DelaySeconds))
    $cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Account `"$($acct.Email)`" -DelaySeconds $delay -Run"
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; CurrentDirectory = $PSScriptRoot }
    if ($r.ReturnValue -ne 0) { Write-Output "Could not start the switch (Win32_Process.Create returned $($r.ReturnValue))."; exit 1 }
    Write-Output "Switching to $($acct.Email) in $delay s. Claude will close and reopen; log: $(Join-Path $DtStore 'switch-to.log')"
    exit 0
}

# -- Detached copy ---------------------------------------------------------------
$log = Join-Path $DtStore 'switch-to.log'
try { Start-Transcript -Path $log -Force | Out-Null } catch {}
Write-Host "switch-to $($acct.Email) at $(Get-Date -Format o)"
Start-Sleep -Seconds $DelaySeconds

# A function named Read-Host wins over the cmdlet inside claude-switch.ps1.
$script:SwitchPick = $pick
function Read-Host {
    param([Parameter(Position = 0)][object]$Prompt, [switch]$AsSecureString)
    $a = Get-SwitchAnswer ([string]$Prompt) $script:SwitchPick
    Write-Host "$Prompt -> '$a'"
    return $a
}
try { & (Join-Path $PSScriptRoot 'claude-switch.ps1') } catch { Write-Host "Switch failed: $($_.Exception.Message)" }
Write-Host "finished at $(Get-Date -Format o)"
try { Stop-Transcript | Out-Null } catch {}

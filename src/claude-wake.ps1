# fork: find Claude Code sessions (awake or asleep) and wake one for Remote
# Control, without the desktop app.
#
#   claude-wake.ps1 <words>              list sessions whose title or folder has all the words
#   claude-wake.ps1 <words> -Content     also search inside the conversations
#   claude-wake.ps1 -Id <id> -Wake       wake that session (local_<id>, its CLI id, or a unique prefix)
#   claude-wake.ps1 <words> -Wake        wake the single match
#
# Waking runs `claude --resume <id> --remote-control "<title>"` in the
# session's folder, in a hidden console started outside the caller's process
# tree (so it outlives the session that asked). It shows up in the Claude app
# on the phone under the account the `claude` command is signed in to, whatever
# account the desktop app is on. A session the desktop app (or another claude)
# has open is never woken a second time: two writers on one transcript corrupt it.
# Log: ~/.claude-accounts/wake.log
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)][string[]]$Words,
    [string]$Id,
    [switch]$Wake,
    [switch]$Content,
    [switch]$IncludeArchived,
    [int]$Top = 15,
    # Claude Code config folder whose sign-in the woken session uses, so it
    # shows up on the phone under that account. ~/.claude itself is unsuitable:
    # the desktop app writes its current account's login there on every switch.
    # The folder's "projects" must be a junction to ~/.claude/projects.
    [string]$ConfigDir = (Join-Path $HOME '.claude-rc-gmail')
)

. (Join-Path $PSScriptRoot 'desktop-common.ps1')

$log = Join-Path $DtStore 'wake.log'
function Write-WakeLog($m) { try { "$(Get-Date -Format s) $m" | Add-Content -Path $log -Encoding utf8 } catch {} }

# -- Every session entry the PC knows, from the live profile and every saved one
$roots = @()
$live = Get-SessionRoot
if ($live) { $roots += $live }
foreach ($d in @(Get-ChildItem $DtStore -Directory -ErrorAction SilentlyContinue)) {
    $p = Join-Path $d.FullName 'profile'
    if ((Test-Path (Join-Path $d.FullName 'meta.json')) -and (Test-Path $p)) { $roots += $p }
}

$byCli = @{}
foreach ($r in $roots) {
    foreach ($dir in @(Get-SessionDirs $r)) {
        foreach ($f in @(Get-ChildItem $dir -File -Force -Filter 'local_*.json' -ErrorAction SilentlyContinue)) {
            try { $j = [System.IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json } catch { continue }
            $cli = ([string]$j.cliSessionId).ToLower()
            if (-not $cli) { continue }
            $act = 0.0; if ($j.lastActivityAt) { $act = [double]$j.lastActivityAt }
            $old = $byCli[$cli]
            if ($old -and $old.Activity -ge $act) { continue }
            $byCli[$cli] = [pscustomobject]@{
                LocalId  = $f.BaseName
                Cli      = $cli
                Title    = [string]$j.title
                Cwd      = [string]$j.cwd
                Archived = [bool]$j.isArchived
                Activity = $act
            }
        }
    }
}
$all = @($byCli.Values)

# -- Which conversations are running right now
$running = @{}
foreach ($i in @(Get-LiveCodeSessionIds $live)) { $running[$i] = $true }
try {
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" -ErrorAction Stop)) {
        foreach ($m in [regex]::Matches([string]$p.CommandLine, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')) {
            $running[$m.Value.ToLower()] = $true
        }
    }
} catch {}
function Test-Running($s) { return $running.ContainsKey($s.Cli) -or $running.ContainsKey($s.LocalId.ToLower()) }

# -- Pick
$hits = @()
if ($Id) {
    $k = $Id.ToLower() -replace '^local_', ''
    $hits = @($all | Where-Object { $_.Cli.StartsWith($k) -or $_.LocalId.ToLower().Substring(6).StartsWith($k) })
} else {
    $ws = @($Words | Where-Object { $_ } | ForEach-Object { $_.ToLower() })
    if ($ws.Count -eq 0) { Write-Output 'Give search words, or -Id <id>.'; exit 2 }
    $transcripts = @{}
    if ($Content) {
        foreach ($t in @(Get-ChildItem (Join-Path $HOME '.claude\projects') -Recurse -File -Filter '*.jsonl' -ErrorAction SilentlyContinue)) {
            $transcripts[$t.BaseName.ToLower()] = $t.FullName
        }
    }
    foreach ($s in $all) {
        if ($s.Archived -and -not $IncludeArchived) { continue }
        $hay = ($s.Title + ' ' + $s.Cwd).ToLower()
        $ok = $true
        foreach ($w in $ws) { if (-not $hay.Contains($w)) { $ok = $false; break } }
        if (-not $ok -and $Content) {
            $t = $transcripts[$s.Cli]
            if ($t) {
                $ok = $true
                foreach ($w in $ws) {
                    if (-not (Select-String -LiteralPath $t -SimpleMatch -Pattern $w -List -Quiet)) { $ok = $false; break }
                }
            }
        }
        if ($ok) { $hits += $s }
    }
}
$hits = @($hits | Sort-Object Activity -Descending)

if (-not $Wake) {
    if ($hits.Count -eq 0) { Write-Output 'No matching sessions.'; exit 1 }
    foreach ($s in ($hits | Select-Object -First $Top)) {
        $when = if ($s.Activity) { [DateTimeOffset]::FromUnixTimeMilliseconds([long]$s.Activity).LocalDateTime.ToString('yyyy-MM-dd HH:mm') } else { '?' }
        $state = if (Test-Running $s) { 'AWAKE ' } elseif ($s.Archived) { 'archiv' } else { 'asleep' }
        Write-Output ("{0}  {1}  {2}  {3}`n    {4}" -f $state, $when, $s.Cli.Substring(0, 8), $s.Title, $s.Cwd)
    }
    if ($hits.Count -gt $Top) { Write-Output "... $($hits.Count - $Top) more" }
    exit 0
}

# -- Wake one
if ($hits.Count -ne 1) {
    Write-Output "Need exactly one session to wake; $($hits.Count) match. List them without -Wake and pass -Id."
    exit 2
}
$s = $hits[0]
if (Test-Running $s) { Write-Output "Already awake (open in the desktop app or another claude): $($s.Title)"; exit 3 }
if (-not (Test-Path -LiteralPath $s.Cwd)) { Write-Output "Its folder is gone: $($s.Cwd)"; exit 4 }

$claude = Join-Path $HOME '.local\bin\claude.exe'
if (-not (Test-Path $claude)) { $claude = (Get-Command claude.exe -ErrorAction SilentlyContinue).Source }
if (-not $claude) { Write-Output 'claude.exe not found.'; exit 5 }

$name = ($s.Title -replace '["\r\n]', "'").Trim()
if (-not $name) { $name = 'woken ' + $s.Cli.Substring(0, 8) }
if ($name.Length -gt 60) { $name = $name.Substring(0, 60) }
$proj = Get-Item (Join-Path $ConfigDir 'projects') -ErrorAction SilentlyContinue
if (-not $proj -or $proj.LinkType -ne 'Junction') {
    Write-Output "$ConfigDir\projects must be a junction to ~/.claude/projects, or --resume can't find the conversation."
    exit 5
}
$name = '[PC] ' + $name
# Win32_Process.Create doesn't take an environment, so cmd sets the config folder.
$cmd = "cmd.exe /d /c set `"CLAUDE_CONFIG_DIR=$ConfigDir`"&& conhost.exe --headless `"$claude`" --resume $($s.Cli) --remote-control `"$name`""
# Win32_Process.Create starts it outside the caller's process tree.
$r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; CurrentDirectory = $s.Cwd }
if ($r.ReturnValue -ne 0) { Write-WakeLog "FAILED ($($r.ReturnValue)) $cmd"; Write-Output "Could not start it (code $($r.ReturnValue))."; exit 6 }
Write-WakeLog "woke $($s.Cli) pid=$($r.ProcessId) '$name' in $($s.Cwd)"
Write-Output "Waking '$name' (pid $($r.ProcessId)) in $($s.Cwd)."
Write-Output "It appears as '$name' in the Claude app on your phone in about 10 s, under the account signed in to $ConfigDir."
Write-Output "It is a separate copy: the desktop app's Remote Control icon for this session stays off, and the session must not be opened on the desktop until this copy ends."
Write-Output "End it from the phone, or: taskkill /T /F /PID $($r.ProcessId)"

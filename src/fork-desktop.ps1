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


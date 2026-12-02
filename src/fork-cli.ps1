# Fork additions to the CLI switcher (adman234/claude-account-switcher).
#
# Everything this fork adds to cc-common.ps1 lives here, so syncing with
# upstream (karthiknl0/claude-account-switcher) only ever touches a few hook
# lines in upstream's files. cc-common.ps1 dot-sources this file at its end;
# see FORK.md for the list of hooks.

# The shared files (CLAUDE.md, settings.json, keybindings.json) are real links
# only where Windows allows file symlinks; otherwise each account folder holds a
# plain copy that silently drifts. This brings the copies back in line: the most
# recently edited version wins and replaces older differing ones (the replaced
# file is kept next to it as <name>.pre-sync). Real links are skipped.
# -> number of files updated.
function Sync-SharedFiles($mainDir, $accounts) {
    $dirs = @($mainDir)
    foreach ($a in @($accounts)) { if ($a.dir -and ($a.dir -ne $mainDir) -and (Test-Path $a.dir)) { $dirs += $a.dir } }
    $n = 0
    foreach ($name in $CcSharedFiles) {
        $files = @()
        foreach ($d in $dirs) {
            $p = Join-Path $d $name
            if (-not (Test-Path $p)) { continue }
            $i = Get-Item $p -Force
            if ($i.LinkType) { continue }                   # a real link already follows the target
            $files += [pscustomobject]@{ Path = $p; Time = $i.LastWriteTime; Hash = (Get-FileHash $p).Hash }
        }
        if ($files.Count -eq 0) { continue }            # one copy is enough to fill the folders that lack it
        $newest = $files | Sort-Object Time -Descending | Select-Object -First 1
        foreach ($f in $files) {
            if ($f.Hash -eq $newest.Hash) { continue }
            try {
                Copy-Item $f.Path ($f.Path + '.pre-sync') -Force -ErrorAction Stop
                Copy-Item $newest.Path $f.Path -Force -ErrorAction Stop
                $n++
            } catch {}
        }
        # Dirs that lack the file entirely get it too.
        foreach ($d in $dirs) {
            $p = Join-Path $d $name
            if (-not (Test-Path $p)) { try { Copy-Item $newest.Path $p -ErrorAction Stop; $n++ } catch {} }
        }
    }
    return $n
}


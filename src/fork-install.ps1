# fork: installer helpers (dot-sourced by install.ps1 after it downloads them).
# Must stay compatible with Windows PowerShell 5.1 - ASCII only.

# -> IconLocation for the Desktop shortcuts. The app's own folder
#    (WindowsApps\Claude_<version>_...) is renamed by every app update, so an
#    icon taken from it goes blank. Keep a copy, claude.ico, next to the scripts
#    and point at that. $fallback is what upstream would have used.
function Get-ForkShortcutIcon($toolsDir, $fallback) {
    $ico = Join-Path $toolsDir 'claude.ico'
    if (-not (Test-Path $ico) -and $fallback) {
        try {
            Add-Type -AssemblyName System.Drawing
            $exe = ($fallback -replace ',\d+$', '')
            $i = [System.Drawing.Icon]::ExtractAssociatedIcon($exe)
            if ($i) {
                $fs = [System.IO.File]::Create($ico)
                try { $i.Save($fs) } finally { $fs.Close() }
            }
        } catch {
            Remove-Item $ico -Force -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path $ico) { return "$ico,0" }
    return $fallback
}

# Notes that the shortcuts have been made (so later installs don't add back
# the ones you deleted), and gives every remaining switcher shortcut on the
# Desktop - including ones you renamed - the stable icon.
function Update-ForkShortcuts($desktop, $toolsDir, $icon) {
    try { Set-Content -Path (Join-Path $toolsDir '.shortcuts-made') -Value (Get-Date -Format s) -Encoding ASCII } catch {}
    if (-not $icon -or $icon -notlike "$toolsDir*") { return }
    try {
        $ws = New-Object -ComObject WScript.Shell
        foreach ($f in @(Get-ChildItem $desktop -Filter '*.lnk' -File -ErrorAction SilentlyContinue)) {
            $sc = $ws.CreateShortcut($f.FullName)
            $ours = ([string]$sc.Arguments).IndexOf($toolsDir, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                    ([string]$sc.Arguments) -match '^-NoExit -Command "claude( --resume| --continue)?"$'
            if (-not $ours) { continue }
            if ($sc.IconLocation -ne $icon) { $sc.IconLocation = $icon; $sc.Save() }
        }
    } catch {}
}

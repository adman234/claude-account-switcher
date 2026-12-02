# claude-account-switcher (fork)

Fork of karthiknl0/claude-account-switcher. Read FORK.md first: it lists every fork change and every hook.

## Rules

- **Keep upstream merges easy.** New code goes in `src/fork-desktop.ps1` (desktop) or `src/fork-cli.ps1`
  (CLI). Upstream files get only small hook lines marked with a `# fork` comment. Every new hook gets a
  row in FORK.md's hook table.
- **Leave `.github/workflows/ci.yml` alone.** It is upstream's. Fork checks go in `fork.yml`.
- **Scripts are ASCII-only** (Windows PowerShell 5.1 misreads anything else); `tests/parse.ps1` enforces
  it. They must run on PowerShell 5.1 and 7.
- **Do not round-trip the desktop app's session JSON** through `ConvertFrom-Json`/`ConvertTo-Json` in
  5.1, because it changes nested values. Edit the text in place (see `Set-TopLevelJsonValue`).
- **Test before pushing:** `powershell -File tests/parse.ps1`, then `tests/fork.tests.ps1` under
  `powershell` and `pwsh`. Add a check in `tests/fork.tests.ps1` for every fork behaviour.
- **Never commit account data,** emails or account/org ids. Tests use fake ids.
- **Version:** `VERSION` is the upstream version plus a fourth number for the fork. Bump the fourth number
  for a fork release.

The installed copy lives in `~/.claude-tools`. Install from this repo with the `install.ps1` one-liner in
FORK.md, not by copying files by hand.

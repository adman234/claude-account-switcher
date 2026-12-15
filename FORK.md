# About this fork

This is [adman234/claude-account-switcher](https://github.com/adman234/claude-account-switcher), a fork of
[karthiknl0/claude-account-switcher](https://github.com/karthiknl0/claude-account-switcher).
It follows upstream and adds a few things on top. Installs and the daily update check come from this fork:

```powershell
irm https://raw.githubusercontent.com/adman234/claude-account-switcher/main/install.ps1 | iex
```

## What the fork adds

| Feature | Where | Turn it off |
| --- | --- | --- |
| **Remote Control comes back on after a switch, in the app itself.** The app's own reconnect at launch is switched off server-side (`gate_off` in its log), and a session only reconnects when sent a message, but its Remote Control switch can be turned on for any running session without one. So the switcher lists the sessions that were open, plus pinned ones (pinned first, then the most recently active, up to `.rc-restore-limit`, default 4; task runs and sessions switched off by hand are left out), in `~/.claude-accounts/.rc-restore-ids`. Once the app is up it opens them, and the one-time scheduled task `restore-remote-control`, shared to every account and set to come due 45 s after the switch, turns their switch on. The task sends nothing to the sessions. | `src/fork-desktop.ps1`, task prompt in `~/.claude/scheduled-tasks/restore-remote-control` | `~/.claude-accounts/.no-rc-reconnect` |
| **The installer leaves your Desktop alone.** Shortcuts are made on the first install only; later installs update the ones still there and never bring back ones you deleted. Their icon is `claude.ico` next to the scripts (copied from the app if missing), not the app's own folder, which every app update renames, blanking the icon. Renamed switcher shortcuts get the icon too. | `install.ps1` hooks, `src/fork-install.ps1` | delete `~/.claude-tools/.shortcuts-made` to get them all back on the next install |
| **Find and wake sessions from anywhere.** `claude-wake.ps1 <words>` lists every Code session the PC knows (all accounts), awake or asleep; `-Content` searches the conversations too. `-Id <id> -Wake` reopens one with `claude --resume <id> --remote-control "[PC] <title>"` in a hidden console, signed in through `-ConfigDir` (default `~/.claude-rc-gmail`, whose `projects` must be a junction to `~/.claude/projects`), so it reaches the phone whatever account the desktop is on. Sessions already open anywhere are refused. Log: `~/.claude-accounts/wake.log`. | `src/claude-wake.ps1` | don't call it |
| **Remote Control comes back after a desktop switch.** The switch force-closes Claude, so the Code sessions that were open lose Remote Control, and the app's own restore pass only covers a clean quit on the *same* account. The switcher notes the open sessions (from `~/.claude/sessions/<pid>.json`) and turns Remote Control on for them and for every **pinned** session. The first few, pinned first and then the most recently active, are marked so the app reopens them at launch. Pinned sessions are included even if they weren't open. The app reopens about 4 (set another number in `~/.claude-accounts/.rc-restore-limit`); the rest connect when opened. Sessions where Remote Control was switched off by hand stay off. Sessions started from a phone or claude.ai are tied to the Remote Control link of the account that started them; after a switch to another account the app can't reattach that link and locks their switch off, so the switcher drops that record and the app opens a fresh link. | `src/fork-desktop.ps1` | `~/.claude-accounts/.no-rc-restore` |
| **Chosen sessions open after a switch.** Remote Control connects when a session is sent a message, not when it is opened, and on accounts where the app's own restore at launch is off nothing reconnects by itself. Once the switch is verified, the switcher opens each session listed in `~/.claude-accounts/.open-after-switch` (one `local_<id>` per line, such as the dispatcher below), so it is one message away from Remote Control. | `src/fork-desktop.ps1` | delete the file |
| **Chosen scheduled tasks follow you between desktop accounts.** The app keeps each account's list of scheduled tasks separately (the prompts in `~/.claude/scheduled-tasks` are already shared). Tasks named in `~/.claude-accounts/.share-tasks` (one task id per line) are copied into the account being loaded; for a task it already has, the schedule, on/off, model, permission mode and tool approvals follow the most recently saved copy. Run history is never copied. | `src/fork-desktop.ps1` | delete the file |
| **One-time scheduled tasks run after each switch.** A one-time task listed in `~/.claude-accounts/.run-after-switch` (one task id per line) is set to come due at the switch, while Claude is closed, so the app runs it once when it starts. Recurring tasks are left alone. | `src/fork-desktop.ps1` | delete the file |
| **Claude is closed cleanly before a switch.** Upstream kills the app outright, so its Code sessions, their Remote Control links and its MCP servers never shut down. The switcher first asks the app's main process to close the way Windows does before an update (Restart Manager), waits up to 15 s, and only then kills whatever is left. | `src/fork-desktop.ps1` | `~/.claude-accounts/.no-graceful-close` |
| **A failed profile load puts the old profile back.** If the chosen account's profile can't be copied in, upstream stops with Claude closed and the live profile partly replaced. The switcher copies back the backup it took a moment earlier and reopens Claude, so a switch started from a phone can't leave the PC with no app running. | `src/fork-desktop.ps1` | (none) |
| **Hands-free switch.** `claude-switch-to.ps1 -Account <email or a unique part>` starts a detached copy of itself and returns at once; after `-DelaySeconds` (default 15) that copy runs the normal switcher with its questions answered: the chosen account, "no" to anything unusual (which cancels), and "yes" to going back after a failed switch. Lets a session (the dispatcher below) switch the PC from a phone. `-DryRun` only names the account. Log: `~/.claude-accounts/switch-to.log`. | `src/claude-switch-to.ps1`, `src/fork-desktop.ps1` | don't call it |
| **MCP servers and preferences follow you between desktop accounts.** Adds missing MCP servers, merges allow-lists and starred sessions, and fills a few unset preferences, including "Connect new sessions to Remote Control". It never replaces or removes anything. | `src/fork-desktop.ps1` | `~/.claude-accounts/.no-pref-share` |
| **The newest copy of a shared Code session wins.** If another account carried on with a session more recently, its entry replaces the older one, so the session opens at its latest messages. Upstream only adds entries. | `src/fork-desktop.ps1` | `~/.claude-accounts/.no-session-share` (all session sharing) |
| **CLI shared files stay identical.** Where `CLAUDE.md`, `settings.json` and `keybindings.json` are plain copies instead of links, the most recently edited one is copied to the other account folders. The replaced file is kept as `<name>.pre-sync`. | `src/fork-cli.ps1` | (none) |

## Waking stopped sessions from a phone: the dispatcher

Remote Control only reaches desktop sessions whose process is running. The app can keep a wake-up link
for idle sessions, but only for ones it puts to sleep itself, and Anthropic turns that on server-side. So a
session that was stopped, or not among the few reopened after a switch, can't be reached from a phone.

The workaround is a **dispatcher**: one small session (Haiku is plenty), **pinned**, whose only job is to
wake other sessions. Because it is pinned, the switcher always reopens it with Remote Control on every
account. Sidebar pins are shared between accounts by `Sync-DesktopConfig`. From the phone:

> wake up the ha-grilla session

The dispatcher finds the session with `list_sessions`, sends it a message (which starts it) and turns its
Remote Control on. The app may ask you to approve that step, and you can do it from the phone. The
session then appears in the phone's session list.

To set one up: start a Code session with instructions for that role, set its model to Haiku, pin it,
and leave Remote Control on. Put its `local_<id>` in `~/.claude-accounts/.open-after-switch` so it is opened after every switch;
send it a message there ("hi" is enough) and it connects.

To have it reconnect without you, add a **one-time** scheduled task (Haiku, permission mode Auto) whose prompt checks
the dispatcher with `get_session` and, only when its `remoteControlState` is `off`, sends it a short message: a message
is what makes the app reconnect Remote Control. Put the task's id in both `~/.claude-accounts/.share-tasks` (so every
account has it) and `~/.claude-accounts/.run-after-switch` (so it runs once after each switch and costs nothing in
between). A run started by the app has nobody to approve the message, so the task needs Auto mode.

The dispatcher can also switch the PC's account ("switch the PC to claude@"): it runs
`~/.claude-tools/claude-switch-to.ps1 -Account <name>`, replies, and is closed with the app about 15 seconds later. The
wake task brings it back on the new account; open it on the phone under that account.

## How the fork is laid out (so upstream merges stay easy)

All fork code is in **`src/fork-desktop.ps1`** and **`src/fork-cli.ps1`**. Upstream's files only get small
hooks, each marked with a `fork` comment:

| Upstream file | Hook |
| --- | --- |
| `src/desktop-common.ps1` | dot-sources `fork-desktop.ps1` at the end, just before upstream's macOS block (which must stay last); one line in `Sync-CodeSessions` calls `Update-NewerSessionEntry`; one line in `Stop-Claude` calls `Close-ClaudeGracefully`; `$DtRawBase` points here |
| `src/cc-common.ps1` | dot-sources `fork-cli.ps1` at the end; `$CcRawBase` points here |
| `src/claude-switch.ps1` | records open sessions before closing Claude; calls `Sync-DesktopConfig` and `Sync-ScheduledTasks`; calls `Set-RemoteControlRestore` and `Set-TasksDueAfterSwitch` after loading the profile (`Set-RemoteControlRestore` also on "go back"); calls `Open-SessionsAfterSwitch` once the switch is verified; calls `Restore-AfterFailedLoad` when loading the chosen profile fails |
| `src/claude-code-switch.ps1` | calls `Sync-SharedFiles` after switching |
| `install.ps1` | download URLs point here; one `# fork` line after upstream's download block fetches `fork-*.ps1`, `claude-switch-to.ps1` and `claude-wake.ps1` (with upstream's `Get-CasFile`) and loads `fork-install.ps1`; the shortcut hooks |
| `uninstall.ps1`, `README.md` | URLs point here; README has a banner |
| `VERSION` | upstream version plus a fourth number for the fork (`4.4.0.1`) |

The fork's own tests are in `tests/fork.tests.ps1` (run by `.github/workflows/fork.yml`). Upstream's
`ci.yml` is left exactly as upstream has it, and Renovate ignores it.

## Syncing with upstream

`.github/workflows/upstream-sync.yml` runs every Monday (or from the Actions tab):

- **Clean merge:** it runs the tests and opens or updates a **"Sync upstream"** PR from `sync/upstream`.
  Merge it with a *merge commit*, not a squash.
- **Only `VERSION` conflicts:** it sets `VERSION` to `<upstream version>.1` and carries on.
- **Any other conflict:** it opens one **"Upstream sync conflict"** issue (label `upstream-drift`)
  that lists the files.

To merge by hand:

```bash
git fetch upstream
git switch main && git pull
git merge upstream/main           # fix conflicts: keep upstream's change, re-add the "fork" hook lines
pwsh tests/parse.ps1 && pwsh tests/fork.tests.ps1 && powershell -File tests/fork.tests.ps1
git push
```

After a merge, bump the fork number in `VERSION` (`4.4.0.1` -> `4.4.0.2`) when installed copies should be
offered the update.

## What never goes in this repo

- Account stores and sign-ins: `~/.claude-accounts`, `~/.claude-cc-accounts`, `~/.claude*` and profile
  snapshots.
- Personal helpers that live next to the installed scripts, such as a Remote Control server script.
  `uninstall.ps1` deletes all of `~/.claude-tools`, so keep those somewhere else.

Gitleaks scans every push and PR (`fork.yml`).

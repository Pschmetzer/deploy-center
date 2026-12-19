# Scheduled runs (all OFF)

[Deutsch](README.de.md)

Templates for a nightly check, a weekly cleanup proposal and a day report on your own Mac. **Nothing here is on until
you switch it on**, and none of it deletes, ends or deploys anything: the scripts look, write a text file under
`~/.config/deploys/reports/` and send a notice ([`deploys notify`](../../docs/CLI.md)).

| What | Script | launchd file (Disabled) | Claude scheduled task (prompt) |
|---|---|---|---|
| Nightly check, 03:10: `sys-watch`, `stuck-checks` (list only), `notify check` | [nightly-check.sh](nightly-check.sh) | [app.deploycenter.example.nightly-check.plist](app.deploycenter.example.nightly-check.plist) | [claude-tasks/dc-nightly-check.md](claude-tasks/dc-nightly-check.md) |
| Cleanup proposal, Sunday 18:20: the suggestions of `sys-watch` as a file and one notice | [cleanup-proposal.sh](cleanup-proposal.sh) | [app.deploycenter.example.cleanup-proposal.plist](app.deploycenter.example.cleanup-proposal.plist) | [claude-tasks/dc-cleanup-proposal.md](claude-tasks/dc-cleanup-proposal.md) |
| Waiting sessions, every minute: `approvals --notify`, a push when a Claude Code session waits 2 min or more for your approval or answer, once per wait | [approvals-watch.sh](approvals-watch.sh) | [app.deploycenter.example.approvals-watch.plist](app.deploycenter.example.approvals-watch.plist) | – |
| Day report, 18:40: `evening` and `sys-watch` in one file | [daily-report.sh](daily-report.sh) | [app.deploycenter.example.daily-report.plist](app.deploycenter.example.daily-report.plist) | [claude-tasks/dc-daily-report.md](claude-tasks/dc-daily-report.md) |
| Double work, every 30 min: `overlap --notify`, each new pair of pull requests, session branches and local sessions with the same files or a similar title once | [overlap-watch.sh](overlap-watch.sh) | [app.deploycenter.example.overlap-watch.plist](app.deploycenter.example.overlap-watch.plist) | – |

## Switch one on with launchd

1. Copy `examples/scheduled/` to a folder of yours (the scripts need `lib.sh` next to them) and put that folder's path into `ProgramArguments` of the plist.
2. In the plist change `<key>Disabled</key><true/>` to `<false/>`. Pick another time under `StartCalendarInterval` if you like.
3. Install and start it:

```bash
cp app.deploycenter.example.nightly-check.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/app.deploycenter.example.nightly-check.plist
```

Try the script once by hand before you rely on it: `bash nightly-check.sh`, then read the file it names.
Switch it off again with `launchctl bootout gui/$(id -u)/app.deploycenter.example.nightly-check` and delete the file from `~/Library/LaunchAgents/`.

## Or as a Claude scheduled task

The three `.md` files are prompts for a scheduled task of the Claude app: read-only, with the rule not to run what a
suggestion says. Create the task in the app (a name, the prompt, a time) and paste the prompt; or, where your version keeps
scheduled tasks as `SKILL.md` files in a folder under `~/.claude/scheduled-tasks/<name>/`, copy the file there as
`SKILL.md`. The templates are not registered by being in this repo, so none of them runs until you create the task.
The app's own scheduling may differ between versions; check it before you rely on it.

## Notices on your phone

The scripts call `deploys notify`. Without a webhook it is only the Mac notification; for a push, see `deploys notify status`.
The webhook URL goes into `~/.config/deploys/notify-webhook` (`chmod 600`) and is never on a command line or in a log.

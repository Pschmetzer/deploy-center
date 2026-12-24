# The audit log of the iPhone app

[Deutsch](AUDIT.de.md)

The iPhone app writes down what was done on the phone: one JSON line per action, in the format of the Mac's journal
(`deploys journal`), so the same tools read it. This page says what is recorded, where, for how long and how to check it.

## What a line holds

`at` (UTC, to the second), `event` (from the table below), `result` (the journal's word: `other`, `rollback`,
`cancelled`, `skipped`, `forced` or `note`), `platform`, `name` (the project), `by` (the host's login, when known, else `device`),
`detail`, the change class and ticket of a deploy, `device` (a hash of this install, never its name), `prevHash` and
`seq`, a count that goes up by one with each line, next to the time that the phone's clock can move, and `v`, the
format of the line (1), and `tz`, the phone's offset from UTC when the line was written (`+01:00`). `v` changes only when a field changes its meaning; a reader keeps the fields it does not know.
Every detail passes through the app's masking first; a detail it cannot mask is not stored. A key or token never goes in.

The commit of a deploy or rollback goes in as its SHA (`sha`). Its title goes in (`commitTitle`) only when the setting
"Log commit titles" is on; it is off by default, because a commit title can name a customer or a plan. While the setting
is off, a detail that quotes the title has it replaced with `[commit title not logged]`.
A deploy can also carry `teamFile`, the commit of the team file whose rules applied to it, and `team.loaded` names that
file when it is read.

## Where and how long

One file per month (`audit-2026-12.jsonl`, UTC; a second part `audit-2026-12.2.jsonl` past 5 MB) in the app's own
folder on the phone, not in the folder it shares with the widgets. It is not in a backup and not in the settings file.
The chain goes on across files: the first line of a month carries the hash of the last line of the month before, so
the files read one after the other verify as one. A month goes whole once it ended longer ago than the retention period:
90 or 365 days when the person picks one (without a period nothing goes), and a managed configuration can set or
lengthen it (`auditRetentionDays`) and stop the person from clearing the log (`auditLogLocked`), see [MDM.md](MDM.md). The newest file never goes. An older single file
`audit.jsonl` stays the first part and keeps its last 5,000 lines.

## Checking it

Each line carries the SHA-256 of the line before it (`prevHash`), so a changed or removed line breaks the chain at that
place. This version of the app has no screen yet that shows the log or exports it. A file that reaches a Mac is checked
with:

```bash
cat audit.jsonl audit-2026-11.jsonl audit-2026-12.jsonl audit-2026-12.2.jsonl > phone-audit.jsonl   # oldest first: audit.jsonl, then by month, each month before its .2 part
deploys audit verify phone-audit.jsonl
```

The app's own check also names a line whose time is earlier than the line before: the phone's clock was set back, so
those times are not certain, even though the chain holds. It also names a line whose `seq` is not the one before plus one:
a line before it is missing or two lines were swapped.

When the app finds its own chain broken, it writes a `chain.restarted` line that names the broken lines in `brokenAt` (and by their `seq` in `brokenSeq`, which stays right when the log is shortened)
and links on from the last line, so the log goes on and the break stays visible. Its check then says that the break was
noted, but it still counts as broken: only the lines before the break and those after the note can be relied on.

For an export the app builds a small JSON manifest to go beside the lines (`AuditLog.manifest`; the export screen
itself is still to come). Its `kind` is `deploy-center-audit-export`; it holds the device hash, the app version, the first and last time, the number of lines, the hash and `seq` of the first and last line, and whether
the chain held. The lines themselves stay exactly as written, so their chain still verifies.

An export of one project holds that project's lines exactly as written, with a manifest of kind
`deploy-center-audit-export-project` that names their line numbers in the full log and the SHA-256 of each. Their chain
does not hold on its own, because the lines between them are missing: check the full log once, then find each line of
the part in it by its hash.

The app checks its log when you open it, and the result is the first line of the audit log screen (`AuditLog.summary`).

To bring several Macs together, each one runs `deploys audit export --logs --out <file>`: one file with its journal and
its team journal, lines as written. `deploys audit import` checks both chains before it keeps either, and the imported
approvals and deploys count in `audit gaps`, `audit approvals` and `deploys compliance`.

`deploys audit import <file>` keeps a checked log on the Mac, and `deploys audit list` shows it together with the journal
and the team journal (`--csv` for a spreadsheet; a cell that starts with `=`, `+`, `-` or `@` is quoted so no formula
runs).

## Deploys outside the rule

`deploys audit gaps` lists the production deploys of projects that need approvals (`"approvals"` in deploy-center.json)
with no approval near them in the team journal: from 15 minutes before the deploy to 5 minutes after it, the same rule as
`deploys compliance`. The deploys come from the journals (this Mac's and imported ones) and from the host of each such
project, as `deploys history <project> 100` reads it, so one started in the host's dashboard or on another Mac counts
too. A deploy with `--force` is listed apart, with its reason. The command ends with exit 1 when there is a gap, and with
exit 3 when there is none but a host could not be read or its last 100 deploys do not reach back to the start of the
period: it says which, and there only the journals were checked (`--exit-zero` for a report only). `deploys compliance`
asks no host and checks the journals only. The app has the same approval rule (`ApprovalGaps`); its screen is still to come.

```bash
deploys audit gaps --days 90
```

## Approval figures

`deploys audit approvals` reads the team journal: per project how many deploys were approved and how long a commit
waited, from its first "Waiting for approval" in the journal to the approval (an approval nobody waited for has no wait),
and how many approvals each person gave. People are numbered unless `--names` is given, so the figures can be shared
without turning into a ranking of colleagues. `--csv` lists each approval for an auditor. The app has the same rule
(`ApprovalStats`) for Insights.

## Events

The names are stable: filters, exports and reports use them. `scripts/check-audit-events.py` checks that this table,
the German one, the app (`ios/App/AuditLog.swift`) and `deploys audit` (`lib/x-audit.sh`) name the same events, and
that "Written now" says which ones this version of the app records (`AuditTrail.record`). The others are known to the
log, its checks and `deploys audit`, and the app builds their lines, but its screens do not write them yet.

| Event | `deploys audit` action | Written now | When |
| --- | --- | --- | --- |
| `deploy.started` | `deploy` | yes | A deploy to production or preview was started from the phone, after the tap and Face ID. |
| `rollback.started` | `rollback` | yes | A rollback was started from the phone. |
| `deploy.cancelled` | `cancel` | yes | A running build was cancelled from the phone. |
| `deploy.verified` | `verify` | not yet | The check after going live was confirmed (`requireVerify`). |
| `policy.refused` | `refused` | yes | A deploy or rollback was refused: an approval missing, a freeze, a closed window, the role. With the reason. |
| `deploy.breakglass` | `force` | not yet | A production deploy through a freeze or a closed window, with the written reason (break glass). |
| `deploy.followup` | `followup` | not yet | The follow-up note of a break-glass deploy (as `deploys change ack`). |
| `key.added` | `key` | yes | A key was added: the host and the key's fingerprint, never the key. |
| `key.removed` | `key` | yes | A key was removed. |
| `key.checked` | `key` | not yet | A key was checked against its host (works, rights, expiry). |
| `key.replaced` | `key` | yes | A rotation: the old fingerprint replaced by the new one. |
| `key.rewritten` | `key` | yes | Strict protection was switched: every key written again. |
| `key.suspected` | `key` | not yet | "This key might be known": the key was deleted and the host's page to revoke it opened. |
| `access.reviewed` | `review` | not yet | The list of keys was looked at and confirmed (access review). |
| `identity.changed` | `key` | not yet | A host names another login than last time. |
| `access.lost` | `key` | not yet | A host refused a key that worked before; its cache was cleared. |
| `settings.imported` | `settings` | not yet | A settings file was imported. |
| `settings.exported` | `settings` | not yet | The settings were exported (without keys). |
| `managed.changed` | `settings` | not yet | The managed configuration (MDM) changed. |
| `lock.changed` | `settings` | not yet | The app lock or strict protection was switched on or off. |
| `unlock.failed` | `unlock` | not yet | Face ID or the passcode failed before an action (a count, never biometric data). |
| `role.changed` | `settings` | yes | The role on this phone changed. |
| `incident.started` | `incident` | yes | An incident was started from the phone. |
| `incident.ended` | `incident` | yes | An incident was ended. |
| `audit.exported` | `export` | yes | This audit log was exported (JSON Lines or CSV). |
| `data.deleted` | `delete` | not yet | Data the app deleted by its retention periods or on request: what and how many. |
| `deploy.unclear` | `deploy` | yes | The connection broke while a deploy was asked for: it may or may not have started. With an attempt id. |
| `deploy.clarified` | `deploy` | not yet | What became of an unclear start, with the same attempt id. |
| `account.relabeled` | `settings` | not yet | An account's label changed: old and new label. |
| `chain.restarted` | `chain` | not yet | The app found its log's chain broken: this line names the broken lines and the log goes on from there. |
| `app.updated` | `update` | not yet | The app was updated: the version before and now. |
| `team.loaded` | `settings` | not yet | The team file was read: its repository and the commit of the file, so it is clear which rules applied. |
| `observer.changed` | `settings` | not yet | Observer mode was switched on or off, and from where. |
| `autodeploy.on` | `settings` | yes | A project's auto-deploy was switched on again outside the app. |
| `approval.seen` | `approval` | yes | The approvals a production deploy was checked with: each approver, how (review or label) and when, and the commit. |
| `mac.paired` | `settings` | not yet | This phone was paired with a Mac (iCloud or QR code); the Mac's hash, never its name. |
| `diagnostics.exported` | `export` | not yet | The diagnostics were shared: how many lines, never their text. |
| `note` | `note` | not yet | Any other note. |

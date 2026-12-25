# Change management with Deploy Center

How a team runs changes to production with Deploy Center, the way an auditor reads a change process (ITIL, SOC 2 CC8,
ISO 27001 A.8.32): every change is classed, approved when it must be, shipped in an agreed time, has a way back, is
checked after it went live, and leaves a record. There is no server: the rules live in `deploy-center.json` in the repo
([Team mode](TEAM.md)), every Mac and the iPhone app read the same file, and the record is the journal on each Mac.
Nothing here starts a deploy on its own.

## 1. Class the change

`deploys cab` sorts what is merged but not live into three classes, as a Change Advisory Board reads them:

| Class | When |
|---|---|
| Emergency | a waiting title says hotfix, emergency, urgent, incident, SEV-1/2 or P0 |
| Normal | the risk is not known, the diff touches more than dependencies (migrations, config, environment files, workflows, a revert), or a large diff (more than 30 files or 500 lines) |
| Standard | everything else: low risk, or only dependencies with their manifest |

`deploys cab --markdown` is the list to paste into the weekly CAB meeting, with the approvals each project needs. The
iPhone app uses the same rules (`ios/App/ChangeClass.swift`, tested against the same cases).

Your team can set its own size limits in `deploy-center.json`, at the top or per project:
`"changeClasses": {"maxFiles": 80, "maxLines": 2000}` (see [Team mode](TEAM.md)). Migrations and configuration stay
normal changes, whatever the limits say.

## 2. Approve it

`approvals` in `deploy-center.json` is the two-person rule: a production deploy needs that many approvals from people
other than the one who deploys (a review on the pull request, or a label). `approvalsValidHours`, `dismissStale` and
`blockOnChangesRequested` make it stricter. See [Two-person rule](TEAM.md#3-two-person-rule).

## 3. Ship it in an agreed time

- `window`: deploys only inside these hours (for example Tuesday and Thursday 10:00–12:00).
- `freeze`: no deploys for a span of days (year end, a launch). `freezeExempt: true` under one project lifts the freeze
  at the top of the file for it (a docs page). `deploys holidays --region BY --upcoming --dates` lists public holidays
  computed offline, to put into a freeze or `deploys schedule skip`.
- `releaseTrain`: fixed days and a time the team ships together; `deploys release-train` shows the next departures.
- `deploys calendar --out deploys.ics` writes the closed times and planned runs as a calendar to share; the iPhone app
  makes one from the team file (its windows and freezes) and says when the next window opens, in its own time with the
  team's time beside it when the two differ.

Outside the window or inside a freeze every Mac and the iPhone app refuse with the reason; `--force "why"` is the break
glass and is journaled. `deploys freeze-breaches` lists production deploys that went live inside a freeze without one
(from a host's dashboard or a Mac that did not read the file).

## A change note

The iPhone app has no screen for the change note yet, so you cannot share it from the phone today. The note holds: the project and commit, the commits that go live, the change
class and risk, who approved it and the ticket. `changeNoteTemplate` in `deploy-center.json` sets the team's own format
(at most 4096 bytes) with placeholders in braces: `{project}`, `{sha}`, `{commits}`, `{count}`, `{class}`, `{risk}`,
`{approvers}`, `{ticket}`, `{when}`, `{by}`. They are replaced once; nothing is run, and an unknown placeholder stays as
written. A deploy window also gives the text for a status page ("Maintenance Tue, Thu 10:00–12:00 (Europe/Berlin): …").

```json
"changeNoteTemplate": "[{class}] {project} {sha} — {ticket}\napproved by {approvers}\n{commits}"
```

## 4. Have a way back

`requireRollbackPlan: true` refuses a production deploy when neither the journal nor the host (what is live now) has a
successful production deploy of the project to roll back to; `requireRollbackPlan: 30` also asks it to be at most 30 days old. The first deploy of a project
needs `--force "first deploy"`. `deploys rollback <project>` (with `--yes`) is the way back itself.

## 5. Check it after it went live

`deploys verify <project>` asks the health paths of the project (`health`, `checks`) after a deploy and rolls back when
they fail (unless `--no-rollback`). A failed check and its rollback are written to the journal; a passed check prints
its result and writes nothing. On the iPhone, the confirmation that a deploy was checked goes to the app's audit log
(`deploy.verified`); a production deploy that went live more than 30 minutes ago without one is listed for a reminder
(`ChangeLog.unverified`).

## 6. Keep the record

- The journal (`deploys journal`, `deploys journal verify`) has every deploy, rollback and `--force` with who and why, in
  a hash chain that shows a changed or removed line.
- The team journal has every approval asked for, given and forced.
- `deploys compliance` checks the controls (approvals set, a freeze or window, observers) and collects the evidence for
  an audit into one folder.
- The iPhone app keeps its own audit log in the same format, with the change class of a deploy (`changeClass`);
  `deploys audit import` joins it with the journals.
- `deploys change-log [<project>] [--days 30] [--json]` lists the changes to production from the journal, newest first:
  deploys that went live or failed, rollbacks and every `--force`, with who, why and the change class. The iPhone app
  (`ios/App/ChangeLog.swift`) adds changes to production environment variables (names only), domains and the auto-deploy
  switch, and counts each month's share of emergency changes (aim: under 10 %) and the change failure rate per class.

## On the iPhone

The iPhone app reads the same `deploy-center.json` (`ios/App/TeamRules.swift`): observers, freeze (with
`freezeExempt`), window and approvals refuse a production deploy from the phone as they do on the Mac, `requireRollbackPlan`
holds back a deploy with no successful one to roll back to in the history the host keeps (there is no `--force` on the phone: the first deploy goes from a Mac), and `iphone` limits what the phone may do at all. It never deploys on its own: every deploy is a tap and Face
ID.

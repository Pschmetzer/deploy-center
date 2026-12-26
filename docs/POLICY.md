# Policy: why a deploy goes ahead or not

One decision, the same on the iPhone and on the Mac: may this deploy, preview, rollback, cancel or deploy of many
projects go ahead now, and if not, every reason why. The iPhone app makes it in `ios/App/Policy.swift`;
`deploys policy` (lib/x-policy.sh) answers the same decision table with the same reason codes, so a support question
can be answered with one code, whichever device refused.

Nothing here starts a deploy. `deploys policy explain` only says what would happen.

## The order of the checks

The checks always run in this order, and all of them run: a refusal lists every reason, not only the first.

    device → mdm → role → projects → freeze → window → approval → ticket

| Stage | What it checks | Comes from |
| --- | --- | --- |
| device | a passcode on the iPhone | the device |
| mdm | deploys or rollbacks switched off, blocked projects, at most N projects at once | the company's device management ([MDM](IPHONE.md)) |
| role | the viewer role, observers, a GitHub login, observer mode on the Mac | MDM, `deploy-center.json` and the Mac link |
| projects | errors in the team file, team rules older than an hour, `iphone.allowDeploy`, `iphone.allowRollback`, `rollbackPolicy`, `bulkPolicy` | `deploy-center.json` |
| freeze | a shared freeze | `deploy-center.json` |
| window | the shared window, the iPhone hours | `deploy-center.json` |
| approval | the two-person rule ([TEAM.md](TEAM.md)) | GitHub reviews and labels |
| ticket | a ticket number in the change (`requireTicket`) | the commit or pull request |

**Fail closed.** A check that cannot be made (a file that cannot be read, a time zone that does not exist, GitHub not
answering) refuses with `check.failed` or `approval.unreadable`. Team rules the Mac passed on count for an hour; after
that the phone reads the team file itself or refuses with `team.stale`. They stand in only for a file the app has read
since it started and that has no `roles`, `phoneUsers` or `requireSignedCommits`.

**Cancel is always allowed.** A freeze, a window, approvals, a ticket or deploys being switched off never hold back a
cancel: it only stops something. A viewer and an observer still cannot cancel (they look only), and a device without a
passcode cannot either.

**Previews** need no approval and keep no window unless `previewPolicy` says so. **Rollbacks** are allowed in a freeze
and outside the window (they undo a bad deploy); `rollbackPolicy` can turn them off on the iPhone or ask for approvals.

## The policy parts of deploy-center.json

```json
{
  "requireTicket": true,
  "previewPolicy": { "approvals": 0, "window": false },
  "rollbackPolicy": { "allow": true, "approvals": 0 },
  "bulkPolicy": { "max": 5, "approvals": 2 },
  "exceptions": [
    { "project": "shop-web", "rule": "window", "until": "2026-12-20", "reason": "Launch week, agreed in the change board" }
  ]
}
```

Each of `requireTicket`, `previewPolicy`, `rollbackPolicy` and `bulkPolicy` may also stand in a project's entry; there it
replaces the top one. `deploys team validate` and [the schema](deploy-center.schema.json) know them. The iPhone app
applies `previewPolicy`, `rollbackPolicy` and `bulkPolicy`; on the Mac, `deploys policy explain` shows what they say and
notes that the real command does not apply them yet. A window exception counts on both.

**Exceptions** lift the window (`window`), the iPhone hours (`hours`) or the ticket rule (`ticket`) for one project, or
`*` for all, until the end of a day (UTC) or an ISO time. A freeze and approvals cannot be lifted: that is what
`--force "reason"` on the Mac is for, written to the team journal. An exception without a reason does not count.
`deploys policy exceptions` lists them and marks those that end within 7 days.

## Reason codes

The codes are stable: the audit log, support and scripts use them. `deploys policy codes` prints this table;
`scripts/check-policy-codes.py` holds the app, the CLI and this page together.

| Code | Stage | Source | Meaning | What to do |
| --- | --- | --- | --- | --- |
| `device.passcode` | device | device | This iPhone has no passcode. | Set a passcode in Settings › Face ID & Passcode. |
| `device.audit` | device | device | The audit log cannot be written on this iPhone. | Free some storage, then try again; cancelling a build still works. |
| `mdm.deploy.off` | mdm | mdm | Your organization does not allow deploys from this iPhone. | Deploy from a Mac, or ask your IT. |
| `mdm.rollback.off` | mdm | mdm | Your organization does not allow rollbacks from this iPhone. | Roll back from a Mac, or ask your IT. |
| `mdm.project.blocked` | mdm | mdm | Your organization blocks this project on an iPhone. | Use a Mac for this project. |
| `mdm.bulk.max` | mdm | mdm | More projects at once than your organization allows. | Pick fewer projects. |
| `role.viewer` | role | mdm | This iPhone is set to look only. | Ask your IT for the deployer role. |
| `mac.observer` | role | app | Your Mac is in observer mode. | Turn it off where it was set (deploys readonly off, DEPLOYS_READONLY or the team observer list), then pull to refresh. |
| `role.observer` | role | team | You are an observer in deploy-center.json. | Ask a team admin to take you off the observers. |
| `login.unknown` | role | team | The team lists observers, and this iPhone does not know your GitHub login. | Add a GitHub token. |
| `role.team` | role | team | deploy-center.json does not let your GitHub login do this from the iPhone (roles, phoneUsers). | Add a GitHub token, or ask a team admin for a role. |
| `team.file` | projects | team | deploy-center.json has errors. | Fix the file (deploys team validate). |
| `team.stale` | projects | team | The team rules from the Mac are older than an hour. | Pull to refresh, so the phone reads them itself. |
| `phone.off` | projects | team | deploy-center.json does not allow production deploys from the iPhone. | Deploy from a Mac. |
| `commit.unsigned` | projects | team | GitHub does not show this commit as verified (requireSignedCommits). | Sign the commit and push it again. |
| `rollback.plan` | projects | team | No successful production deploy in the history to roll back to (requireRollbackPlan). | Deploy from a Mac with --force and a reason. |
| `rollback.off` | projects | team | deploy-center.json does not allow rollbacks from the iPhone (rollbackPolicy, iphone.allowRollback). | Roll back from a Mac. |
| `bulk.max` | projects | team | More projects at once than the team allows (bulkPolicy). | Pick fewer projects. |
| `freeze.active` | freeze | team | Deploys are frozen. | Wait until the freeze ends, or ask a team admin. |
| `window.closed` | window | team | Outside the shared deploy window. | Wait for the window, or ask for an exception. |
| `hours.outside` | window | team | Outside the hours for deploys from the iPhone. | Wait for the hours, or deploy from a Mac. |
| `approval.unreadable` | approval | team | The approvals could not be checked. | Check the connection and the GitHub token, then try again. |
| `approval.blocked` | approval | team | Changes were requested. | Resolve the review first. |
| `approval.missing` | approval | team | Not enough approvals. | Ask a teammate to approve. |
| `approval.groups` | approval | team | The approvals do not come from enough groups. | Ask someone from another group of approverGroups to approve. |
| `ticket.missing` | ticket | team | No ticket named in the change. | Name the ticket (like OPS-123) in the commit or pull request. |
| `check.failed` | (any) | app | A check could not be made, so nothing goes ahead. | Try again; if it stays, send the diagnostics to your admin. |

Every refusal on the iPhone goes into the audit log (`policy.refused`) with its codes and the policy version: the first
12 hex digits of the SHA-256 of the facts the decision rested on.

When the audit log cannot be written (a full disk, a broken file), changes stop with `device.audit`: a deploy without
its record could not be shown later, so the app fails closed. Cancelling a build still works, since stopping is always
safe. Device management cannot lift this, because a managed value only tightens.

## Profiles (templates)

`deploys policy template <name>` prints a `deploy-center.json` to start from; it writes nothing. Edit it for your team.

| Profile | For | What it sets |
| --- | --- | --- |
| `small` | one person or a tiny team | no approvals, weekdays 08:00 to 18:00, rollback allowed |
| `agency` | a studio with several clients | one approval valid 72 hours, weekdays 09:00 to 17:00, per-project overrides, a limit for bulk deploys, groups |
| `regulated` | a team that has to show who approved what | one approval valid 24 hours, changes-requested blocks, stale approvals dismissed, a ticket required, Monday to Thursday 09:00 to 16:00, a year-end freeze, restricted iPhone hours |

The points of each profile are listed in [policy-profiles.json](policy-profiles.json). On the iPhone, Settings › Policy in force shows how many of them a project's team file meets and shares a monthly report; MDM can pick one profile with `complianceProfile` ([MDM.md](MDM.md)).

`deploys team init --strict` prints `regulated`. The values are examples: check the dates of the freeze and the time zone
before you use one.

Profiles are recommendations, not a certification. Using one does not make a team compliant with any standard, and
Deploy Center does not certify anyone (see [COMPLIANCE.md](COMPLIANCE.md)).

## On the iPhone

Settings › **Policy in force** shows, per project, the rules of the device management and of `deploy-center.json` with their
sources, and where the iPhone is stricter than the file. **What if I deploy … now?** runs the same checks as a deploy.
It only reads: no build, no Face ID question, no audit entry.

## On the Mac

```bash
deploys policy explain shop-web                    # would a production deploy go ahead now? every reason
deploys policy explain shop-web --phone --json     # as the iPhone app would decide (allowDeploy, hours)
deploys policy explain shop-web --action rollback  # deploy, preview, rollback, cancel or bulk
deploys policy diff old.json deploy-center.json    # what a change of the team file changes for which project
deploys policy export                              # the team rules each project gets here, as JSON
deploys policy exceptions --days 7                 # the exceptions, and which end soon
deploys policy template regulated                  # a strict deploy-center.json to start from (also: small, agency)
deploys policy decide tests/fixtures/shared/policy-table.json   # the decision table, case by case
```

`deploys team init --strict` prints the `regulated` template; `deploys team doctor [--json]` also checks that the
default branch the file is read from is protected and that CODEOWNERS covers the file ([TEAM.md](TEAM.md)).

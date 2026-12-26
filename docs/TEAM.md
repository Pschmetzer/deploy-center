# Team mode

The same deploy rules on every teammate's Mac, with no server. Deploy Center still has no backend:
the shared settings are a file in your repo, approvals are GitHub reviews or labels, and each Mac
reads both with its own `gh` login.

A shorter walk-through with examples: [The same deploy rules for the whole team](https://deploycenter.app/guides/same-deploy-rules-for-the-whole-team/).

Three parts:

1. **Shared config**: `deploy-center.json` at the root of a repo.
2. **Observer mode**: a Mac (or a CI job) that can look but never deploy.
3. **Two-person rule**: optional, per project. A production deploy needs someone else's approval.

> Team mode keeps a team consistent. It does not enforce anything. Anyone with a Vercel or Render
> login can still deploy from the dashboard. To enforce rules, use the platforms' roles and
> GitHub branch protection. Deploy Center makes the agreed way the easy way, and writes down
> every exception.

## 1. Shared config: `deploy-center.json`

Put it at the root of the repo, on the default branch. `.deploy-center.json` works too.
The schema is [`deploy-center.schema.json`](deploy-center.schema.json), also served at `https://deploycenter.app/schema/deploy-center.schema.json` (a stable address with the right content type). Point `$schema` at it and
your editor checks the file as you type.

In a monorepo the iPhone app first looks in the project's folder (Vercel's root directory, Render's `rootDir`). A file
there is used **instead of** the root file on the phone, not on top of it. The CLI and the Mac app read the root file
only. A central `teamFileRepo` (MDM) is read at its root only.

**One file for every project (CLI).** Set `DEPLOYS_TEAM_FILE_REPO=owner/name`, or write just `owner/name` (the value alone) into the file
`team-file-repo` in the config folder (the Mac app and scheduled jobs do not inherit your shell's variables; the variable
wins over the file). Then only the root file of that repo counts, for every project, and no project repo's file is read:
the same as the iPhone's managed `teamFileRepo`. Its entries under `projects` apply by name. If that repo cannot be read
and there is no earlier good copy, or it has no file, or the value is not `owner/name`, a production deploy is refused
(`--force "why"` goes past it, journaled).

```json
{
  "$schema": "https://deploycenter.app/schema/deploy-center.schema.json",
  "version": 1,
  "approvals": 1,
  "health": "/api/health",
  "window": { "days": ["mon", "tue", "wed", "thu"], "from": "09:00", "to": "16:00", "tz": "Europe/Berlin" },
  "projects": {
    "shop-web": { "platform": "vercel", "branch": "main", "health": "/healthz" },
    "shop-api": { "platform": "render", "approvals": 2 },
    "shop-docs": { "platform": "vercel", "approvals": 0 }
  },
  "ignored": ["shop-playground"],
  "groups": { "shop": ["shop-api", "shop-web"] },
  "observers": ["a-github-login"]
}
```

| Key | What it does |
|---|---|
| `$schema`, `version` | Where the editor finds the schema; `version` is always 1 |
| `approvals`, `health`, `window`, `freeze` at the top | Defaults for every project that deploys from this repo |
| `projects.<name>` | One Vercel project or Render service: `platform`, `repo` (default: this repo), `branch`, `health`, `window`, `freeze`, `approvals`, `ignored` |
| `ignored` | Left out of `deploys changed` and `deploy-changed` |
| `groups.<name>` | Projects deployed together, in order. `deploys deploy shop` starts `shop-web` once `shop-api` is live |
| `observers` | GitHub logins that may look but not deploy |
| `iphone` | What the iPhone app may do: `allowDeploy`, `hours`, `allowRollback`, `biometricsOnly`, `maxBulk`, `breakGlassPerDay` (below); deploys on a Mac do not read it |
| `releaseTrain` | Fixed days and a time the team ships together; `deploys release-train` shows the next ones (below) |
| `requireRollbackPlan` | `true` or a number of days: a production deploy needs a successful one before it to roll back to (below) |
| `changeNoteTemplate` | The team's format of a change note in the iPhone app; no screen shows it yet ([Change management](CHANGE-MANAGEMENT.md#a-change-note)) |
| `projects.<name>.freezeExempt` | `true`: the freeze at the top of this file does not hold for that project (below) |
| `approvalsValidHours`, `approvalsFromGroups`, `approverGroups`, `blockOnChangesRequested`, `dismissStale` | How long an approval counts, and what a request for changes does (part 3) |
| `projects.<name>.checks` | Paths asked after a deploy (`deploys verify`) |
| `changeClasses` | Your own size limits for a standard change: `{"maxFiles": 80, "maxLines": 2000}`, at the top or per project. A larger change is a normal one. `maxFiles` is 30 and `maxLines` 500 when left out; lockfiles and generated files do not count as lines. Read by `deploys cab` and the iPhone's approvals; nothing is stopped, and `overrides.json` does not count here |
| `cooldownMinutes` | A production deploy waits until the newest commit is that many minutes old; `--force` with a reason goes past it (`deploys change`) |
| `requireTicket`, `previewPolicy`, `rollbackPolicy`, `bulkPolicy`, `exceptions` | What previews, rollbacks and many projects at once need, a ticket in the change, and exceptions with an end ([POLICY.md](POLICY.md)) |

`health` and `window` are stored and shown here. The safe-deploy checks use them (health check
after a deploy, deploy windows). This file only says what they are.

### A shared freeze

`freeze` closes deploys for a span of days on every Mac that reads the file, whatever the window says:

```json
"freeze": [
  { "from": "2026-12-20", "to": "2027-01-06", "reason": "Holidays", "tz": "Europe/Berlin" },
  { "from": "2026-11-27 15:00", "to": "2026-11-27 23:00", "reason": "Launch" }
]
```

Public holidays need no dates: `{ "holidays": "DE-BY" }` closes every public holiday there, the whole day, from last
year's to next year's (`deploys holidays` lists them). The value is `DE` (nationwide), `DE-<Land>`, `AT`, `CH` or `US`;
The list is the one of `deploys holidays`: it leaves out local holidays (Augsburg's 8 August) and US
observed days (Monday 5 July 2027), so add those as dated freezes. `reason` replaces the holiday's name and `tz` sets the zone of the day. A value that cannot be read closes all deploys on
a Mac and is a problem of the file on the iPhone (so does a Deploy Center older than this key).

`from` and `to` are both included: a date means the whole day, a date with `HH:MM` that minute, in `tz` (default UTC).
At the top it holds for every project of the repo, under `projects.<name>` for one. Freezes add up: one in
`overrides.json` on your Mac closes more, and nothing lifts one from the shared file. Inside a freeze, `deploys
deploy`, `deploy-changed`, scheduled deploys and the app refuse with the reason and the end; `--force "why"` goes
through and is journaled, like a closed window. `deploys freeze-breaches` (in the repo, or with
`--file`) lists production deploys and rollbacks the journal shows inside a freeze of that file. One with a `--force` in
the 6 hours before counts as break-glass and is listed apart; the others came from the host's dashboard, a git push or a
Mac that did not read the file.

`"freezeExempt": true` under `projects.<name>` lifts the freeze at the top of the same file for that project, for a page
of docs that may go live in a freeze. A freeze in its own entry, in another file or in `overrides.json` still holds; on
your Mac `freezeExempt` is ignored, so it cannot lift a freeze.

### A way back before every production deploy

`"requireRollbackPlan": true` (at the top, or under `projects.<name>`) refuses a production deploy when neither the
history (journal) nor the host (what is live now) has a successful production deploy of that project to roll back to; a number (`30`) also asks it to be at
most that many days old. The first deploy of a project goes through with `--force "first deploy"`, journaled. A project
may set `false` to lower the default of its file; `overrides.json` on your Mac can only turn it on or ask for fewer days.
See [Change management](CHANGE-MANAGEMENT.md) for the whole process.

### A release train

`releaseTrain` names fixed days and one time when the team ships together:

```json
"releaseTrain": { "days": ["wed"], "at": "14:00", "tz": "Europe/Berlin", "projects": ["shop-web", "shop-api"] }
```

`deploys release-train` (in the repo, or with `--file`) lists the next departures; one inside a top-level `freeze` of
the same file is shown as skipped, with the reason. Without `projects` every project of the file that is not ignored
rides along. It only shows: nothing deploys on its own, a train leaves when someone runs `deploys deploy`. The iPhone
app's code has the same rules (`ios/App/ReleaseTrain.swift`, tested against the same cases), but no screen of the
app shows the train yet.

### What the iPhone app may do

`iphone` (at the top, or under `projects.<name>` for one project) limits production deploys from the iPhone app:

```json
"iphone": { "allowDeploy": true, "hours": { "days": ["mon", "tue", "wed", "thu", "fri"], "from": "09:00", "to": "17:00", "tz": "Europe/Berlin" } }
```

`allowDeploy: false` refuses them; `hours` (a window, or a list of them) allows them only inside it. A rollback from the
phone stays allowed, because it is how a bad deploy is undone, unless `allowRollback` is `false`. `biometricsOnly: true`
asks for Face ID or Touch ID, not the device passcode. `maxBulk` caps a bulk deploy from the phone (1 to 100 projects), and
`breakGlassPerDay` (0 to 10, not set: never) lets the phone deploy through a freeze or a closed window that many times a
day, each time with a written reason that goes into its audit log as `deploy.breakglass` (`deploys audit list --action
force` lists them with the Mac's `--force` deploys). Break glass never passes an observer, a broken file, `allowDeploy:
false` or missing approvals. The iPhone app has no screen for break glass yet: the rule is read, but there is no button for an
emergency deploy today. A project's keys replace the top's one by one. A team with an on-call phone might write
(made-up names):

```json
{
  "approvals": 1,
  "observers": ["intern-one"],
  "iphone": { "allowDeploy": false, "allowRollback": true, "biometricsOnly": true },
  "projects": {
    "shop-web": { "iphone": { "allowDeploy": true, "maxBulk": 3, "breakGlassPerDay": 1,
                              "hours": { "days": ["mon", "tue", "wed", "thu", "fri"], "from": "08:00", "to": "18:00", "tz": "Europe/Berlin" } } }
  }
}
```

The iPhone app decides with these rules (`ios/App/TeamRules.swift`, the same test cases as the CLI): it reads the file from
GitHub before every production deploy, bulk deploy and rollback (`ios/App/DeployGate.swift`); its role and the MDM's limits apply too.
Deploys on a Mac do not read the key; `deploys team validate` and the schema check it, and `deploys team ask` shows it.
In `overrides.json` this Mac can only tighten it: turn phone deploys or rollbacks off and ask for biometrics, never the
reverse, and it cannot change the hours, `maxBulk` or `breakGlassPerDay`.

### Links: runbook, monitoring, incident tool, contact

Five optional addresses (`runbookUrl`, `monitoringUrl`, `dashboardUrl`, `incidentUrl`, `contactUrl`), at the top (for every project of the repo) or under `projects.<name>` (that project's own win):

```json
"runbookUrl": "https://wiki.example.com/runbooks/shop",
"monitoringUrl": "https://app.datadoghq.com/dashboard/abc",
"dashboardUrl": "https://grafana.example.com/d/shop",
"incidentUrl": "https://example.pagerduty.com/services/P123",
"contactUrl": "https://crm.example.com/customers/nord"
```

Each is `https://`, without a user or password, at most 500 characters (`deploys team validate` and the schema check it).
The iPhone app shows them in a project's details, the runbook first when the project failed; `deploys open <project>
runbook` (or `monitoring`, `dashboard`, `incident`, `contact`) opens the same address on the Mac. Links only open a page:
nothing signs in, nothing is sent. A company's MDM can allow only some hosts (`allowedLinkHosts`); a link to any other
host is not shown.

### Severities

`severities` gives SEV1 to SEV4 the team's own words, shown when an incident gets a severity on the iPhone:

```json
"severities": { "sev1": "Down for every customer", "sev2": "Checkout or sign-in broken", "sev3": "Slow, or a workaround exists", "sev4": "Cosmetic" }
```

### Which repos are read

`deploys` reads the file in each project's repo:

- every repo in `~/.config/deploys/vercel-repos.json` (remembered when auto-deploy was turned off),
- the repo of a Render service, when it is deployed,
- every repo you add: `deploys team add owner/repo`. A new teammate starts here. The file maps
  the team's projects to their repos, so they can deploy without disconnecting anything first,
- every repo named in `overrides.json` under `projects.<name>.repo`.

Each file is read with `gh api repos/<repo>/contents/deploy-center.json` and kept for ten minutes
in `~/.config/deploys/team-cache/`. If GitHub cannot be reached, the saved copy is used and
marked as stale. A file that turns out broken (not a JSON object) never replaces a good copy: the copy keeps counting,
and `config`, `team doctor` and the app name the error. Without any good copy (broken, rate limit, no access) a production
deploy is refused when the file is in the project's repo or in a repo named on this Mac (`team add`, `overrides.json`);
`--force "reason"` goes past it, written to the team journal. A `gh` that was never signed in does not count. Read again now with `deploys team refresh` or `deploys config --refresh` (or `DEPLOYS_TEAM_REFRESH=1` in any command); the cache age is `DEPLOYS_TEAM_TTL` seconds (default 600). Asking again about an unchanged file costs no GitHub budget (ETag). The folder is yours only (mode 700), because what is in it sets approvals and observers. `deploys team refresh` also names a remembered repo that is not a GitHub `owner/name` (a GitLab path), with the reason.

The deploy gates (`breakGlassTeams`, `requireSignedCommits`, `requireTicket`, `cooldownMinutes`) read only these shared files, never a `deploy-center.json` in the folder you run `deploys` from: a checkout of the code to deploy could otherwise switch its own rules off. `deploys team whoami` and the other identity commands still accept a file in the current folder. With several shared files one cannot switch off what another asks for: any file can require signed commits or a ticket, the longest cooldown counts, and `--force` uses `breakGlassTeams` of the deployed repo's own file, or else you must pass every file that has the list.

`deploys team explain <key>` says what a key means and what it takes (`iphone.allowDeploy` for a nested one; without a key, all of them), from the descriptions in the schema. `deploys team validate deploy-center.json` checks a file before you commit it (unknown keys, wrong types; no network). `deploys team doctor` reads every shared repo anew and says who you are, which files cannot be read and what is wrong in them. Both exit 1 when something is wrong. On a computer that knows two projects of one name (Vercel and Render, or two Render workspaces), `validate` also notes that the file's entry applies to both.

`deploys team invite` prints the three lines to send a new teammate (install the CLI, `deploys team add` for each shared repo, `deploys team doctor`). It installs nothing and names no one.

**Pinning the file.** `deploys team pin owner/repo` reads that repo's `deploy-center.json` from one commit (the newest one
on the default branch at that moment, or the hash you give) instead of from the head of the branch. A later push then changes
no rule on this Mac until you run `team pin` again; `team pin owner/repo --remove` goes back to the branch. Stricter rules
in newer commits do not count either while the pin is there. `team list` and `team refresh` show the pin. It is a setting of
this Mac (`team-pins` in the config folder); the iPhone app reads the default branch. A pinned commit that cannot be read
(a rewritten history) is an error, never "no file".

### Merge order

Lowest first. A later layer wins:

1. what the platform says (a Render service's repo and branch)
2. the repo file's top-level defaults
3. the repo file's entry for the project (`projects.<name>`, `ignored`)
4. this Mac: `vercel-repos.json` (repo, branch), `ignored.json`, `window.json`, then
   `overrides.json` (same shape as the repo file, for this Mac only)

The exceptions: these can only be **tightened** on this Mac, never loosened.

- `approvals`, `approvalsByDay`, `approvalsFromGroups`: a local number counts only if it is higher. To get past a
  missing approval, use `--force "reason"`, which is journaled.
- `approvalsValidHours`: only shorter. `requireRollbackPlan`: only on, or fewer days.
- `dismissStale`, `membersOnly`, `approvalComment`, `blockOnChangesRequested` and the `true`/`false` rules under
  [More rules](#more-rules): only on.
- `iphone`: only turn phone deploys or rollbacks off, ask for biometrics, or set `approvals`.
- `sensitivePaths`: only more paths. `maxDeploysPerDay`: only fewer. `bakeMinutes`, `minMinutesBetweenDeploys`,
  `noDeployAfterFailureMinutes`: only longer. `revertsNeedApproval`: only stricter (`true`, then `"incident"`, then `false`).
  An environment the team names (`requireStaging`, `lockWhileBuilding`) stays.
- `observers`, `freeze`, `quietDays`: they add up. A Mac can add to them but not remove.
- Closed times in `window.json` (`deny`, what `deploys freeze` writes) apply on top of the shared `window`; they never
  replace it.

`freezeExempt`, `hotfixApprovals`, `production` and `approverGroups` in this Mac's files are ignored.

`deploys ignore <p> --undo` on a project the team file ignores writes `"ignored": false` to
`overrides.json`, so this Mac counts it again.

### Seeing the result

```bash
deploys config
```

```bash
deploys config --json
```

Every value is shown as `{"value": …, "from": …}`. `from` is `owner/repo:deploy-center.json`,
`vercel-repos.json`, `ignored.json`, `window.json`, `overrides.json`, `platform` or `default`.
The JSON also lists the files found (`sources`, with `stale` and `error`), the groups, the
observers, who you are on GitHub (`me`) and whether this Mac is an observer (`readonly`).

```bash
deploys config --report
```

The report names the shared files that were read and when, and every setting where this Mac differs from
the team, with the file it comes from (`overrides.json`, `window.json`, `ignored.json`, `vercel-repos.json`).
A looser value this Mac sets for a rule it can only tighten does not count and is not listed. Settings →
Team in the app shows the same.

### Protect the file: CODEOWNERS

Whoever can change `deploy-center.json` can change the rules. Protect the default branch (the file is read from there,
never from another branch) and let the team admins own the file:

```text
# .github/CODEOWNERS
/deploy-center.json   @your-org/deploy-admins
# a monorepo: the iPhone app also reads a file in a project's folder
deploy-center.json    @your-org/deploy-admins
.deploy-center.json   @your-org/deploy-admins
```

With "Require review from Code Owners" in the branch protection, no rule changes without an admin. `deploys team doctor`
also notes risky settings: a project that goes to production without an approval while others need one, and a file with
freezes of which none covers the coming year end (24 December to 1 January). It also says when the default branch is not protected or no CODEOWNERS line covers the file (`--json` for scripts). A pull request that changes the file can be checked with `deploys team validate` in CI
([integrations/action/examples/team-lint.yml](../integrations/action/examples/team-lint.yml)); `deploys policy diff`
shows what the change does for which project.

Each Mac also says, once, when a newer version of the file asks less than the one it read before (fewer approvals, an
observer or the deploy window gone or changed, a project newly ignored, the file removed); `deploys team doctor` keeps
the last ten of these. It is only a notice, so nobody is surprised: the rules of the new file count.

### iPhone and Mac: who reads what

| Rule | Mac (`deploys`, app) | iPhone app |
| --- | --- | --- |
| `approvals`, `approvalsValidHours`, `blockOnChangesRequested`, `approvalsFromGroups`, `dismissStale`, `membersOnly` | yes | yes |
| `freeze`, `window`, `quietDays` | yes | yes |
| `version`, `blockOnCriticalAlerts`, `requireGreenMain`, `requireNoOpenIncident`, `lockWhileBuilding`, `requireStaging` (with its `bakeMinutes`), `maxDeploysPerDay`, `minMinutesBetweenDeploys`, `noDeployAfterFailureMinutes`, `sensitivePaths`, `requireLabel`, `requirePreviewWhenRed`, `requireRollbackPlan`, `requireSignedCommits`, `cooldownMinutes`, `approvalComment` | yes | not checked: with one of them in the file (or a newer `version`) the iPhone refuses a production deploy, deploy from a Mac. An older iPhone app does not know a rule that is newer than itself: update it before you add the rule, or set `iphone.allowDeploy: false` until then |
| `observers` | yes | yes (needs a GitHub token to know the login) |
| `iphone.allowDeploy`, `iphone.hours` | no | yes |
| `requireTicket`, `cooldownMinutes` | yes, for a production deploy (`--ticket OPS-123`; `deploys change`) | `requireTicket`: yes; `cooldownMinutes`: not checked (above) |
| `previewPolicy`, `rollbackPolicy`, `bulkPolicy` | only `deploys policy explain`, not the command itself yet | yes ([POLICY.md](POLICY.md)) |
| `exceptions` | window exceptions yes, on deploy and in `deploys policy explain` | yes |
| `--force "reason"` past a missing approval or the window | yes, in the team journal | no: the iPhone never overrides |
| `health`, `checks`, `groups` | yes | shown, where the app shows them |
| `releaseTrain` | yes | not yet |
| `hotfixApprovals`, `requireCodeOwner`, `production` | `hotfixApprovals`, `requireCodeOwner`: yes | not yet; with `requireCodeOwner` the iPhone refuses a production deploy |
| The company's MDM settings | no | yes, and they only tighten |

### Approving from the iPhone

The iPhone app's GitHub key only reads, and the app never writes a review. Approving is a review on GitHub, in GitHub's
own app or page. `deploys team ask` gives the text to ask with (never with a key in it); the app has no button for it
yet. `deploys deploy` checks the approvals, and so does the iPhone app before Face ID: the reviews and labels of the
commit that would go live, and only that commit is deployed (see [COMPLIANCE.md](COMPLIANCE.md)). Cancelling a running build never needs an approval: it is how a wrong deploy is
stopped. A rollback needs one only when `rollbackPolicy` asks for it.

## 2. Observer mode

Any one of these makes a Mac (or a CI job) an observer:

- the environment variable `DEPLOYS_READONLY=1`,
- the file `~/.config/deploys/readonly` (`deploys readonly on` / `off`; the app's switch in
  **Settings → Team** does the same),
- your GitHub login, or a team you are in (`@org/team`), is in `observers` in a shared file.

Team members are read from GitHub (`gh` needs `read:org`) and kept for one hour. When a team in `observers` cannot be
read, nobody can tell who is in it: this Mac is then an observer.

An observer can use every command that only reads. Commands that change something on Vercel,
Render or GitHub stop before they call anything:

`deploy`, `deploy-changed --yes`, the verbs of every provider that start, stop or switch something
(`deploy`, `deploy-json`, `rollback`, `cancel`, `map`, `autodeploy-off`, `autodeploy-on`, e.g.
`vercel deploy` or `netlify rollback`), `hook deploy`, and `autofix` and `guard` (both also with
`--only`; each is allowed with `--dry-run`).

```
Error: Observer mode (DEPLOYS_READONLY is set): "deploys vercel deploy" changes something and is refused. Observers can look, not deploy. To deploy from here: unset DEPLOYS_READONLY.
```

This Mac's own settings stay allowed: `ignore`, `team add`, `readonly`, keys and logins.
Observer mode protects the platforms, not your view of them. In the app, the deploy buttons are
hidden and the footer shows **Observer**.

## 3. Two-person rule

Set `"approvals": 1` (or more) for a project or a whole repo. A production deploy of that project
then needs that many approvals of the exact commit being deployed, from people other than the
deployer. The commit checked is pinned in the deploy, so a push that lands during the check does
not go live unapproved.

Each of these counts once per person:

- **An approving PR review** on a pull request the commit belongs to. Only that person's newest
  review counts. An approval later changed to "changes requested" does not count.
- **The label `deploy-approved-by:<login>`** on that pull request, or on an open issue whose title
  or body names the commit (at least its first 12 characters). It counts only if `<login>` added the label
  themself; this is read from the issue's events. Anyone can create a label with someone else's
  name in it, so that alone proves nothing. Use this for commits that came without a PR.

Your own reviews and labels never count. Previews need no approval.

```bash
deploys deploy shop-web
```

```
Approvals for shop-web at 3f2a9c1 (acme/shop:deploy-center.json):
  Found none. Your own reviews and labels do not count.
  Any of these counts:
    - an approving review on PR #42 (https://github.com/acme/shop/pull/42)
    - the label deploy-approved-by:<their login> on that PR, or an open issue in acme/shop that names 3f2a9c1d84b7, added by that person
  Or, deliberately: deploys deploy shop-web --force "reason" (written to the team journal)
Error: shop-web needs 1 approval(s) from someone other than you (a-login) before 3f2a9c1 goes live.
```

The same check runs wherever production deploys start: `deploys deploy`, `deploy-changed --yes`,
`vercel deploy`, `render deploy` and the app's buttons. The app shows the end of the message;
the whole message is in its log (Settings → Help → Open the error log).

It holds on every host, also Netlify, Cloudflare Pages, a deploy hook and the others. Some of them cannot be told
which commit to build: there the head of the branch is what is checked, and a push that lands between the check
and the build is built too.

In `deploy-changed --yes` a project that lacks approvals is not a failed start: it is listed as skipped, the others
start, and the run ends with 0 (2 with `--strict`).

### From approval to deploy, step by step

What `deploys deploy <project>` checks before a production deploy, in this order (`team_gate` in `lib/team.sh`). The
first step that says no stops it; nothing has been started by then.

```text
1. Observer?                    you may look, not deploy                         stop
2. breakGlassTeams, signed commits, requireTicket, cooldownMinutes               stop (--force where it says so)
3. Freeze or deploy window      closed now                                       stop, or --force "reason"
4. requireRollbackPlan          no earlier production deploy to go back to       stop, or --force "reason"
5. Stricter rules (POLICY.md)   may hold it back, or change what it needs
6. How many approvals           approvals, approvalsByDay                        0: deploy, nothing more to check
7. Read GitHub                  reviews and deploy-approved-by labels            unreadable: stop (never "no approvals")
8. Count                        not yours, not a bot, may push; approvalsValidHours,
                                dismissStale, membersOnly, approvalComment
9. Changes requested?           blockOnChangesRequested                          stop, or --force "reason"
10. Enough?                     yes: the approved commit goes live, journaled
                                no: refused, "Waiting for approval: n of m" in the journal, or --force "reason"
```

The commit that was approved is the commit that goes live: the deploy is pinned to it. A preview deploy follows
`previewPolicy`, a rollback `rollbackPolicy`. Both, like `bulkPolicy`, are applied by the iPhone app; on the Mac only
`deploys policy explain` knows them so far.

### Approvals that expire

`"approvalsValidHours": 24` (at the top or per project) makes an approval count for 24 hours after it was given:
the review's time, or when its person added the label. An older one is named in the refusal ("Expired (approvals
count for 24 h): dev-two (review on PR #12, 30 h ago). Ask again.") and does not count. `overrides.json` on your Mac
can shorten the hours, never lengthen them. The team journal keeps when each approval was given, how long they
counted, and which had expired. An approval whose time GitHub does not say does not count then either.

### Approvals from different groups

`"approverGroups"` (at the top of the file) names groups of people by their GitHub logins, and
`"approvalsFromGroups": 2` (at the top or per project) asks for approvals from that many different groups. Each group
needs one approval, so it also needs at least that many approvals:

```json
{
  "version": 1,
  "approvals": 1,
  "approverGroups": { "dev": ["dev-one", "dev-two"], "ops": ["ops-one"] },
  "projects": { "shop-api": { "approvalsFromGroups": 2 } }
}
```

Four approvals from `dev` are still refused: "Groups (approvalsFromGroups): approvals from 2 different groups of
approverGroups count; found 1 (dev). Still open: ops." An approval from someone in no group counts towards
`approvals`, not towards a group. A person belongs to one group only: a login in two groups (which would cover both
alone) is an error in the file. Logins match in any case. A group may also name a GitHub team (`@org/team`): its
members are read from GitHub and kept for one hour. Someone whom teams put in two groups covers only one of them. When a
team cannot be read, the deploy stays shut (`--force` then counts the team as empty). For a GitLab repo a GitHub team
counts nobody: name the GitLab usernames.
`overrides.json` on your Mac can raise `approvalsFromGroups`, never lower it, and cannot bring its own groups. A file
that asks for more groups than it names can never be met: the deploy stays shut until the file is fixed, and
`--force` does not get past a broken file. Otherwise `--force "reason"` goes past a missing group; the team journal names the groups that approved. `deploys team ask --json` has
`groups` (`need`, `have`, `missing`), and the iPhone app refuses the same deploy (`approval.groups`, [POLICY.md](POLICY.md)).

### Changes requested hold a deploy back

`"blockOnChangesRequested": true` (at the top or per project) refuses a production deploy while someone who may push
has asked for changes on one of the commit's pull requests, however many approvals there are: "Changes were requested
on shop-web by dev-two (changes requested on PR #13)". Their newest review counts: an approval or a dismissal later
lifts it, a comment does not. Your own request does not hold you back. `overrides.json` on your Mac can turn it on,
never off. `--force "reason"` goes past it; the team journal names who asked for changes. The iPhone app refuses the
same way.

### Approvals only for the newest commit

`"dismissStale": true` (at the top or per project) counts an approval only for the newest commit of its pull request.
A review counts only when GitHub names the commit it saw and that is the head (without the switch, a review that names
no commit still counts). A `deploy-approved-by:` label on a pull request counts only when it was added after the head
commit was made, so pushing after an approval needs a new one. A label on an issue that names the commit stays, as it
names that commit. `overrides.json` on your Mac can turn it on, never off. The iPhone app counts it the same way.

### Approvals from people, and only from your organization

A bot never approves: a review or a `deploy-approved-by:` label from an account whose login ends in `[bot]` does not count,
whatever it may push. `"membersOnly": true` (at the top or per project) counts only members of the repository's
organization: a review when GitHub names its author `OWNER` or `MEMBER`, a label when its person is a member (Deploy Center
asks `orgs/<owner>/members/<login>`; an answer it cannot read counts as no). An outside collaborator with write access then
no longer approves. In a repository of a person, not an organization, no label counts with it. `overrides.json` on your Mac
can turn it on, never off. The iPhone app counts it the same way (`ios/App/TeamRules.swift`).

### More approvals on some days, and from the phone

`"approvalsByDay": {"fri": 2, "sat": 3, "tz": "Europe/Berlin"}` (at the top or per project) asks for more approvals on
those weekdays: a deploy then needs the higher of this and `approvals`. The day is read in `tz` (default UTC); a zone
Deploy Center does not know keeps the deploy shut until the file is fixed. A day with 0 or without a number keeps
`approvals`, it never lowers it. `overrides.json` on your Mac can raise a day, never lower one or change the zone.
`"iphone": {"approvals": 2}` asks the same of a deploy from the iPhone app: it then needs at least that many. The Mac does
not read it. `deploys team ask` shows the count of today; the iPhone app works it out the same way (`ios/App/TeamRules.swift`).

### Approvals with a reason

`"approvalComment": true` (at the top or per project) counts an approval only with a written reason, for the audit. A
review needs a text (an empty "Approve" does not count). A `deploy-approved-by:` label needs a comment by the same person
on that issue or pull request. Approvals without a reason are named ("Without a reason") in the refusal and in
`deploys team ask`, and `unexplained` in its JSON lists them; they do not count. `overrides.json` on your Mac can turn
it on, never off. The iPhone app does not read it yet.

### Asking for an approval from the chat

`deploys team ask shop-web` says what a production deploy of `shop-web` still needs: the commit at its branch head,
how many approvals it has and needs (expired ones named), and the pull request to approve. It starts nothing; the
ask is written to the team journal (`asked`). `--json` gives the same as JSON. With `blockOnChangesRequested`, it also
names who asked for changes (`changesRequested` in the JSON), and the commit is not `ready` until that is resolved;
`integrations/notify/notify.sh --ask` adds that line to the chat message. `phone` in the JSON says whether the iPhone
app may deploy it to production (`allowDeploy`, `hours` and where they come from, from `iphone`), and the text names it when
the phone is limited.

`integrations/notify/notify.sh --ask shop-web` posts it to the team chat (Slack, Teams, Discord, Telegram, ntfy or
e-mail) with the pull request as the button. Whoever opens it approves there with a review, as GitHub knows them;
the next `deploys deploy shop-web` counts it (within `approvalsValidHours`, if set). Without a pull request the
button opens the commit, and the message names the label route. When the approvals are there, nothing is posted.

`deploys approval-wait` lists what was asked for and still waits after some hours (`--hours 4`), and with `--remind --yes` posts
it to the chat once more. When it is live, `deploys thanks shop-web --yes` leaves a heart on the approved pull requests.

A refused deploy asks by itself: it is written to the journal (as skipped, with the approvals it has and needs and
the pull request), and `integrations/notify/watch.sh` posts it to the chat as event `approval`, once a day per commit.

### `--force`

```bash
deploys deploy shop-web --force "hotfix for the checkout outage"
```

The reason is required. It goes into `~/.config/deploys/team-journal.jsonl` together with the
commit, who deployed and which approvals there were. Approved deploys are journaled too. See
the journal with `deploys team journal` (`--json` for the raw lines). The journal is on this
Mac. To tell the team, paste the line into the PR or your channel.

### Who may force: `breakGlassTeams`

```json
{ "breakGlassTeams": ["@acme/oncall"] }
```

With this list, `--force` (and the iPhone's break glass) works only for an admin (see roles below) or a member of
one of these GitHub teams. Anyone else gets a refusal and nothing starts. Without the list it is as before.

## People, roles and the directory

Deploy Center has no accounts of its own. Who someone is comes from the hosts: the GitHub login of `gh` (on a Mac)
or of the GitHub token (on the iPhone). Which teams they are in comes from GitHub, and a company's directory sync
(SCIM, from Entra ID, Okta or Google) keeps those teams up to date. Deploy Center only reads them; to take someone's
rights away, remove them from the team in your directory.

```json
{
  "identities": { "dev-one": { "vercel": "devone", "renderDomain": "example.com", "displayName": "Dev One" } },
  "roles": { "@acme/release": "deployer", "@acme/all": "viewer", "dev-two": "admin" },
  "phoneUsers": ["dev-one", "dev-two"],
  "requireSignedCommits": true,
  "allowedWebhookHosts": ["hooks.example.com"]
}
```

- `identities`: who is who across the hosts, by GitHub login: the Vercel user name (so a deploy Vercel shows as
  started by `devone` is dev-one's), the e-mail domain at Render, and a name to show. `deploys identity of devone`
  answers `dev-one`; `deploys identity map` adds `byGithub` to journal lines.
- `roles`: a role per GitHub team (`@org/team`) or login: `viewer`, `deployer` or `admin`. The highest that matches
  counts. With a `roles` map, whoever matches nothing is a viewer; without one, everyone is a deployer, as before.
  When the teams cannot be read (a token without `read:org`), only the login's own role counts: fail closed. The
  iPhone app's device management (`role`) can lower the role, never raise it.
- `phoneUsers`: only these logins deploy from the iPhone app; everyone else can look (no rollback, cancel or restart
  either). The app refuses when it cannot read the team file, or cannot read the login while the file has `roles` or
  `phoneUsers`. Only cancelling a build still goes ahead when the file cannot be read and the app has not read one
  with such rules since it started.
- `requireSignedCommits` (top level): a production deploy is refused when GitHub does not show the commit to be deployed
  as verified.
- `allowedWebhookHosts`: the hosts the repos' webhooks may send to; `deploys repo-access` names the others.

`deploys team whoami` (or `deploys identity`) shows your login, your teams, the role they give, and whether you may
deploy from a phone or force past a rule. Teams are kept an hour.

### Who may do what

| Action | Viewer | Deployer | Admin |
| --- | --- | --- | --- |
| See projects, builds and logs | yes | yes | yes |
| Deploy a preview | no | yes | yes |
| Deploy to production | no | yes | yes |
| Roll back | no | yes | yes |
| Cancel a build | no | yes | yes |
| Deploy in a freeze or without approvals (break glass) | no | no | yes |
| Change the team file | no | no | yes |

A member of a `breakGlassTeams` team may break glass too. Observers are viewers whatever their role.
`scripts/check-roles.py` checks that this table and the iPhone app's (`ios/App/Roles.swift`) agree.

The iPhone app and the Mac (`deploys`) both apply these roles. On the Mac a viewer is in observer mode: everything that
changes something is refused, also with `--force`, and written to the journal. With more than one team file that has
`roles`, a viewer in every one of them is an observer; a viewer in the file of one project cannot deploy, cancel or roll back that project.
Without `breakGlassTeams`, whoever may deploy may also `--force`.

### Why each point of `deploys org-hygiene`

| Point | Why |
| --- | --- |
| Two-factor sign-in required | A stolen password alone then opens nothing; without the requirement one member without 2FA is enough. |
| Every member uses 2FA | Counts the members the requirement does not cover yet (an owner can see them). |
| Base permission read or none | Otherwise every member can push to every repository, including the ones that deploy. |
| At most three owners | Owners can delete the organization, change its settings and remove protection. |
| No public repositories by members | A repository made public by mistake publishes code and sometimes secrets. |
| No outside collaborators | People outside the organization are not covered by its directory, SSO or offboarding. |

## More rules

Each of these is off until `deploy-center.json` names it, at the top or per project (`docs/deploy-center.schema.json`
has them all). Each only holds a production deploy back, and each is checked by `deploys deploy` before anything starts
(`lib/teampolicy.sh`). `--force "why"` goes past every one of them and writes the rule and the reason to the team journal;
a refusal is in the journal as `skipped`. What a rule cannot read (GitHub down, no access to the alerts) counts as not
met: it fails closed. This Mac's `overrides.json` can turn the `true`/`false` ones on, never off
(`production` is ignored there).

| Key | Holds a production deploy back when |
|---|---|
| `blockOnCriticalAlerts: true` | the repo has an open critical Dependabot alert (`deploys vulns` lists them) |
| `requireGreenMain: true` | the checks of the newest commit of the production branch failed, or are still running |
| `requireNoOpenIncident: true` | an issue labelled `incident` is open in the repo (a `sev1`/`SEV-1`/`P1` label says how bad) |
| `lockWhileBuilding: true` | a GitHub deployment of `Production` (or the environment you name instead of `true`) is still queued or building |
| `requireStaging: true` | the same commit has no successful GitHub deployment of `Staging` (or the name you give) yet |
| `bakeMinutes: 30` | with `requireStaging`: the commit has been on staging for less than that |
| `maxDeploysPerDay: 4` | there were that many deploys of the project today (UTC), counted in this Mac's journal |
| `minMinutesBetweenDeploys: 15` | the last deploy started less than that ago |
| `noDeployAfterFailureMinutes: 15` | a deploy failed less than that ago (a rollback is never held back) |
| `requireLabel: "client-approved"` | a pull request between the live commit and this one does not carry that label (the client's or the product owner's yes to its preview); a commit without a pull request has none; the live commit cannot be read (it can be on Vercel and Render) |
| `requirePreviewWhenRed: true` | the risk of what waits is red (`deploys risk`: migrations) and the same commit has no finished preview yet |
| `quietDays: ["2026-12-24"]` | today is one of these days: a short form of a freeze of the whole day |

Vercel and Render write GitHub deployments for a connected repo (Production, Preview, and your own environments such
as Staging); that is what `requireStaging` and `lockWhileBuilding` read, so they work for both.

These keys change the approvals instead:

- `sensitivePaths: ["migrations/**", "/infra/", ".github/workflows/"]`: a change to one of these paths (CODEOWNERS
  style: `/x` from the repo root, `dir/` everything below, `**` across folders) needs one approval more. The paths are
  those of the pull requests the commit belongs to, else of the commit itself.
- `revertsNeedApproval: false`: a revert commit (`Revert "…"`, `This reverts commit …`) needs no approval, the fast way
  back. `"incident"`: only while an incident labelled `sev1` is open. A rollback on the platform never needs one. The
  message alone does not count: the commit must take back exactly the commit before it (the same files as before that
  one), and the host must serve one of those two. Otherwise the approvals count.
- `hotfixApprovals: 1`: a commit whose pull request carries the label `hotfix` or `emergency` needs that many
  approvals instead (only ever fewer; `approvalsByDay` still holds). Journaled as kind `hotfix`. Whoever may set labels
  may use it, so keep it to people you trust with an emergency.
- `requireCodeOwner: true`: only approvals of an owner of a changed path count (`CODEOWNERS`, the last matching line
  wins, by name or as an active member of an `@org/team`). Without a `CODEOWNERS` file, or when the changed files
  cannot be read, no approval counts. The refusal names who approved without owning a changed path.
- `production: true` (per project): this service is production. Render has no such flag; the iPhone app asks for
  approvals only for production.
- `version`: the format of the file. A file with a higher version than this `deploys` knows is refused, also with
  `--force`, until you update (it may hold rules this script cannot check). The iPhone app does the same.

Two are only for people: `escalation: ["team-web", "platform"]` (who to call, in order) and `sbomUrl` (where the
software bill of materials is). `deploys changes <project>` shows the escalation chain with the history.

`budget: {"monthlyUsd": 50}` (at the top only) is the team's monthly amount of Vercel build charges: `deploys budget` and the
plan compare with it and `deploy-changed` warns over it. It stops nothing. A Mac with a budget of its own (`deploys budget set`)
uses that one, which does stop `deploy-changed --yes`. With several files the lowest counts.

Before you commit the file: `deploys team validate deploy-center.json`. An unknown key is a problem there; the app and
`deploys` ignore it, so a newer file does not lock an older copy out, while `version` is the switch for a rule that must
not be ignored.

## Version of the rules

`"version": 1` at the top of `deploy-center.json` says which rules the file uses. A Mac or iPhone that knows a lower
version refuses deploys of the file's projects (also with `--force`) and asks for an update: the file may hold a rule it
cannot check. Raise it only when you use a rule that needs it; the release notes say which version a rule came with.

| Version | What changed | What to do |
| --- | --- | --- |
| 1 | The first version (all rules on this page). | Nothing; a file without `version` is version 1. |

## Approvals: five typical cases

1. **A normal change.** `"approvals": 1`: one teammate approves the pull request (or labels it), then anyone may deploy.
2. **A migration.** `"sensitivePaths": ["migrations/"]`: a commit that touches them needs one approval more.
3. **A revert during an outage.** `"revertsNeedApproval": "incident"`: while a SEV1 is open, a commit that is git's
   revert needs no approval. With `false` it never does.
4. **A rollback.** A platform rollback puts the previous build back; it needs `rollbackPolicy.approvals` (none by
   default), and during a SEV1 none on the iPhone.
5. **A freeze.** Nothing goes out; only `--force` with a reason (break-glass), which is written to the team journal.

A *rollback* changes no code: the host serves an earlier build again. A *revert* is a new commit; it is built and goes
through every rule like any other, except the approval when the file allows it.

## A day with Deploy Center

- **Morning:** `deploys morning` sums up the night: deployed, failed, merged and what waits to go live.
- **Deploying:** approvals, freeze and window are checked before anything starts (see
  [From approval to deploy](#from-approval-to-deploy-step-by-step)).
- **Freeze:** `deploys freeze ics` puts the freezes and quiet days into everyone's calendar.
- **Handover:** `deploys handover` lists failures, notes, counts and the next deploy window; the iPhone's hand-over note
  (in Insights) lists what failed, waits or is building, and the open incidents.
- **Evening:** `deploys evening` gives the day's figures; `deploys team ack` adds a note to a forced deploy in this Mac's
  team journal.

## Groups

```bash
deploys deploy shop
```

This starts the members of `groups.shop` in order. Each one waits until the one before is live
(`deploys watch`). A failure stops the rest. Every member goes through the observer and approval
checks on its own.

## Who deployed what

Every line `deploys` writes to the journal names who ran it, in `by`: `DEPLOYS_BY` when it is set (a CI job sets
the GitHub actor there), else your GitHub login as `gh` gave it last (from the cache, no network), else the account
on this Mac. `deploys timeline` shows it ("– by dev-one"), and `integrations/notify/watch.sh` puts it into the
message as "Started by".

When no plain name can be told, it says `unknown`: every line says who, even when that is not known. When team rules
apply to a project, each line has the first 16 characters of the SHA-256 of those rules in `policy`, so you can show
later which rules held for a deploy (`deploys policy export` prints them). `DEPLOYS_CHANGE_CLASS` (`emergency`, `normal`
or `standard`, as `deploys cab` sorts them) goes into `class`, `DEPLOYS_TICKET` (letters, digits and `# . _ / -`, such
as `CHG-1234`) into `ticket`.

Where a start came from is in `source`: `DEPLOYS_SOURCE` when it is set, one short word in lower case. The MCP
server sets `mcp`, the VS Code extension `vscode`, Raycast `raycast`, the GitHub Action `action` and the `gh` extension `gh`; a script of
yours can set its own (`DEPLOYS_SOURCE=nightly deploys deploy-changed --yes`). Without it, no `source`.

`deploys history <project>` has a BY column where the platform says who started a deploy: Vercel (the user, or the
commit author GitHub names for a push) and Netlify (the committer).

## Incidents

On the Mac, `deploys incident start "<what is wrong>" [--rollback <project>] [--project <project>] --yes` closes
deploys, can roll one project back and writes a postmortem template, and a journal line when a project is named;
`deploys incident end --yes` opens deploys again.

On the iPhone, a failed project offers **Start an incident** in its details. The incident keeps a timeline on the phone:
when the failure was noticed, the start (with the last good deploy), rollbacks and deploys started from the app, notes,
the severity (SEV1–SEV4, in the team's words from `severities`), a host outage and when it is live again. From it the app
shares an escalation text ("shop has been failing for 25 min (SEV1), rollback is running."), a status page draft for
customers (investigating, identified, monitoring, resolved), the summary and a blameless postmortem template with the same
headings as the Mac's. A SEV1 suggests closing deploys; the phone closes nothing itself. Ending asks for the impact and the
likely cause. Start and end go into the app's audit log; Insights shows MTTA (from the failure note to the start) and MTTR
(from the failure to the end) of the last 30 days; the hand-over note lists open incidents; an incident open for a day
reminds once a day; the "Outages" widget marks a project with an open incident. **Roll back …** on a failure note opens
the rollback question in the app, which still asks for Face ID.

Who is on call (`deploys oncall`) reaches the phone with the Mac's feed, with the day the next person takes over. **I am
on call** in the iPhone's settings lets production failures through a muted project, "mute for today", the quiet hours
and a Focus (as a time-sensitive notification), until the rota hands over. The Mac's health scores (`deploys health
--no-ci`) come with the feed too.

## Agencies and clients

An agency keeps several clients apart with what is already there, and the iPhone groups by client:

- **Accounts.** One Vercel team or Render workspace per client, each with its own key and label ("Client North"). To
  stop reading a former client, remove its accounts. The app's code already has rules for an ended client
  (`ios/App/TenantAccounts.swift`), but no screen marks a client ended yet.
- **Which client a project belongs to.** The cost center of `deploys cost-centers set <project> <client>` on the Mac is
  the client; it comes to the iPhone with the feed. On the iPhone, **Client …** in a project's menu sets a label that
  wins over it, for an account that holds several clients. The label stays on that iPhone.
- **The list.** From two clients on, a row above the list counts each client's projects, failures and waiting changes,
  with "Clients with failures" first. A tap shows that client only (`client:north`, German `kunde:nord`; `-client:north`
  leaves it out). That is also the screen for a meeting with a client: nothing of another client shows. A client can
  ask for Face ID before its projects show (hold its row). The row warns when the same project name is under two
  clients. While names are hidden, the row is hidden too.
- **Costs and reports.** `deploys cost-centers` splits Vercel's build charges by client (or, for Render, the deploys);
  [`deploys clients`](SAVINGS.md#clients-of-an-agency) adds your markup, agreed deploys and a monthly report.
  The app's code can build a report of one client's deploys alone (`ios/App/Tenants.swift`), but no screen offers it yet.
- **Freeze and approvals per client.** Each client's repo has its own `deploy-center.json`: its `freeze`, `window` and
  `approvals` hold for its projects only, and approvals are reviews by people with access to that client's repo. The
  client's contact goes into `contactUrl`.

## Checking the controls for an audit

`deploys compliance` says how the deploy controls stand over the last 90 days (`--days`), one line each, with the SOC 2
and ISO 27001:2022 controls it helps with. It is a help for an audit, not a certification.

| Control | ok when |
|---|---|
| Production deploys need an approval | every project has `"approvals": 1` or more |
| Approvals expire | every project that needs approvals has `approvalsValidHours` |
| A freeze or a deploy window is set | at least one project has one (otherwise only noted) |
| The journal hash chain holds | `deploys journal verify` finds no broken link and no cut end |
| A recent copy of the journal | the newest `deploys journal backup` is at most 14 days old |
| Every journal line names who ran it | each line of the period has `by` (the app's own lines have none) |
| Deploys past a missing approval | no `--force` in the period (each is listed with its reason) |
| Production deploys with a recorded approval | every production deploy of a project that needs approvals has an approval or a `--force` in the team journal near it (15 minutes before to 5 after) |

The last one finds deploys in the journals (this Mac's and imported ones) that went around the rule: from a Mac without
the team config, or from an iPhone app older than the one that checks approvals. It asks no host, so a deploy from the
host's dashboard is found by `deploys audit gaps`, not here. It exits `1` when a control fails, so a CI job can hold on
it; `--exit-zero` reports only. Nothing is asked of GitHub: the team config is read from its cache.

`deploys compliance evidence --dir <new folder>` writes what an auditor asks for into a new folder (0700, files 0600):
the journal of the period as CSV, the chain check, the team journal (reasons masked), the rules that applied and the file
and commit they came from, the check as JSON, and a sample of production deploys with their approvals. `--seed` picks the
same sample again; `README.txt` lists every file with its SHA-256.

## Files

| File | Where | What |
|---|---|---|
| `deploy-center.json` | repo root | shared config |
| `overrides.json` | `~/.config/deploys/` | this Mac's overrides, same shape |
| `team-repos` | `~/.config/deploys/` | repos added with `deploys team add` |
| `readonly` | `~/.config/deploys/` | present: observer mode |
| `team-cache/` | `~/.config/deploys/` | the shared files, ten minutes; your GitHub login, an hour |
| `team-journal.jsonl` | `~/.config/deploys/` | approved and forced deploys, asks and follow-up notes |

`lib/team.sh` sits next to the `deploys` script and is bundled with the app. A copy of the
script without it still deploys, without the shared config and the two-person rule. Observer
mode by `DEPLOYS_READONLY` or the `readonly` file still holds.

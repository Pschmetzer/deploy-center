# Extra commands

Small commands that sit next to the big ones. Each lives in its own file, `lib/x-<name>.sh`, so `deploys` itself stays
small. `deploys more` lists them with one line each, `deploys more <command>` shows the usage of one. None of them starts a
build, a deploy or a rollback; the ones that write something (a backup file, a calendar file) say so and only write where
you point them.

German: [EXTRAS.de.md](EXTRAS.de.md)

```bash
deploys more                # every extra command, one line each
deploys more heatmap        # the usage of one
deploys more domain         # not a name: search name, summary and usage
deploys more --json         # for scripts
```

## heatmap: the journal as a calendar

```bash
deploys heatmap                      # 12 weeks, Monday on top: · none, ░ few, ▒ some, ▓ many, █ most, ! a failure that day
deploys heatmap --weeks 26 --project web --json
```

Counted as [`deploys digest`](CLI.md) counts, in UTC. Only the journal is read.
## trend: a sparkline per project

```bash
deploys trend                        # one sparkline per project: deploys a day for 30 days, failures marked below
deploys trend web --days 14 --json
```

Counted as [`deploys digest`](CLI.md) counts, in UTC. Only the journal is read; at most 20 projects, the busiest first.
## merges: pull requests merged a day, and how many went live

```bash
deploys merges                       # the last 14 days: merged per owner, and live (in a deploy that started)
deploys merges --days 1 --json       # today only, for the app's header
deploys merges --owner my-org        # count an owner that no project names
```

GitHub's search counts (`is:pr is:merged user:<owner> merged:<YYYY-MM-DD>`, asked as one GraphQL call a day with its `issueCount`: exact even past the 1000 items the search lists). Days are UTC. The owners and repos come from `vercel-repos.json`, `merges-repos.txt` (every repo a deploy came from), the local checkouts of `deploys repos`, `merges.json` (`{"owners":[…], "repos":["owner/repo"]}`) and `--owner`. A day is cached in `merges-cache.json`; a past day is final, today is asked again after 15 minutes. The search allows 30 calls a minute: calls are spaced two seconds apart, and on its limit the run stops and keeps what it counted.

## shipped: which pull requests each deploy took live

```bash
deploys shipped                      # the deploys of the last 7 days with their pull requests
deploys shipped web --days 30 --json
```

A start by `deploy` or `deploy-changed` writes the pull requests between the live commit and the commit it builds into its journal line (`repo`, `fromSha`, `sha`, `prs: [{n, title}]`). They come from GitHub's compare of the two commits: a squash merge names its PR as "Title (#12)", a merge commit as "Merge pull request #12" with the title below; a rebase merge names none. `changed --json` lists the waiting ones as `pendingList` (at most 100). The app shows both in a project's details, folded, and "today N PRs merged · M live" in the header. `DEPLOYS_NO_SHIP=1` leaves the list out.

## handover: for the next person on duty

```bash
deploys handover                     # failing now, notes, counts, the deploy window and its next change
deploys handover --hours 48 --json
```

`handover` asks no platform and no GitHub: it reads the journal and `window.json`. "Failing now" means the project's newest
start or failure is a failure. Write a note with `deploys note <project> "text"` and it shows up in the handover. The next
change of the window is looked for in the next 8 days, in the window's own clock (a change of summer time is not counted);
the shared window of `deploy-center.json` and `deploys lock` are not part of it. With a rota (`deploys oncall`) it names who is
on call now and who is next from which day (a swap counted), and it lists the open claims (`deploys claim`) with their notes.
## flaky: a retry helped

```bash
deploys flaky                        # projects with 2 or more failures that passed again within 30 minutes (last 30 days)
deploys flaky --within 2h --min 1 --json
```

A failure followed by a start of the same project within `--within` counts as a quick retry. When both journal lines name
their commit and the commits differ, a fix went out, and that is no retry; a retry at the same commit is counted apart. A hint
that a retry helped, not a verdict.
## besttime: when deploys went best

```bash
deploys besttime                     # the slots (weekday and hour, UTC) that went best, the ones that failed most, the next good one
deploys besttime --next              # only that: "Wed 11:00 (2026-12-16T11:00:00Z)"
```

A slot needs `--min` (5) starts and failures to count. The next good slot is looked for in the next 15 days and skips the ones
the deploy window (`window.json`, read in its own clock) closes; `deploys lock` and the shared window of `deploy-center.json`
are not read. A hint from your own history, not a rule.
## slo: a goal for how many deploys work

```bash
deploys slo set 95                   # a goal: 95 % of the deploys of each project work (slo.json in the config folder)
deploys slo --days 30                # each project against it; exit 1 when one is below (a cron or CI gate)
deploys slo --goal 99.5 --project web   # a goal of its own for this run, nothing written
deploys slo --by-month --months 12  # per calendar month, side by side; * = below the goal
deploys slo off
```

`slo` counts like `deploys digest`: starts against starts plus failures. A project with neither in the period is not rated.
`set` and `off` are refused in observer mode. `--by-month` exits 1 when a project is below the goal in the running month.
## overdue: off its own pace

```bash
deploys overdue                      # each project against its own pace: overdue after 3x its usual gap
deploys overdue --factor 5 --min 6 --json
```

The usual gap is the median time between a project's deploys in the last `--days` (180). A project needs `--min` (4) deploys
to have a pace. `deploys idle` asks the other way round: no deploy for a fixed number of days. Exit 1 when one is overdue.
## buildtimes: how long builds take

```bash
deploys buildtimes                   # per project: builds, p50, p90, longest (last 30 days)
deploys buildtimes --days 90 --project web --json
```

From the `seconds` of the journal's "live" lines, which the app writes. Percentiles are nearest-rank. `deploys slowbuilds` warns
when the newest builds got slower; this is the plain table.

## sim: the fixed iPhone simulator

```bash
deploys sim status            # Xcode and SDK version, the iOS runtimes that fit, the device "Deploy Center iPhone"
deploys sim ensure --yes      # download a runtime if none fits (several GB), create the device on the newest one
deploys sim test              # ios/test.sh, ios/build.sh, ios/smoke.sh on that device; only when `deploys perf status` is GREEN
```

A new Xcode with an older iOS runtime has no simulator that fits, and the iOS app cannot be looked at. `status` says so; `ensure`
fixes it. Without `--yes` nothing is downloaded and no device is replaced. Screenshots of `test` go to the cache folder of
this Mac (`DEPLOYS_SIM_OUT`), never into a repository. Nothing here starts a build or deploy of a project.

## after-hours: deploys outside working hours

```bash
deploys after-hours                  # weekdays 08:00-18:00 count as working hours, the rest and weekends do not
deploys after-hours --hours 09-17 --tz Europe/Berlin --json
```

The clock is this machine's, or `--tz`. When deploys after hours fail more often than the others, the hint says so: a closed
time in the deploy window (`deploys freeze add`) can keep those hours free.

## by-platform: which host fails more

```bash
deploys by-platform                  # per platform: projects, deploys, failures, failure rate, median build time
deploys by-platform --days 90 --json
```

Counted as [`deploys digest`](CLI.md) counts. The CLI's own lines (notes, refusals) are left out.

## bursts: deploy storms

```bash
deploys bursts                       # days with 3x the usual number of deploys or more (and at least 5)
deploys bursts --days 30 --factor 4 --json
```

The usual day is the median of the days that had a deploy. [`deploys heatmap`](CLI.md) shows every day; this names the outliers.

## pairs: what goes out together

```bash
deploys pairs                        # pairs deployed in the same round 3 times or more (gaps of 10 minutes at most)
deploys pairs --within 1h --min 2 --json
```

"Together" is the share of the rounds of the rarer project that had the other one too. A pair that always goes out together
is a candidate for [`deploys group`](TEAM.md), which deploys in a fixed order and stops at the first failure.

## failing: what fails right now

```bash
deploys failing                      # the projects whose newest start or failure is a failure, and since when
deploys failing --json || echo "something fails"
```

No network and no key: only the journal is read, so it answers in milliseconds (a cron job, a shell prompt). `deploys status`
asks the platforms instead. Each failing project names its owner ([`deploys owners`](CLI.md)) and the list ends with who is
on call today (`deploys oncall`), where those are set. A project someone has claimed (`deploys claim`) shows the note and
until when, so nobody starts on the same work twice.

## ack: someone looks at it

```bash
deploys ack web "looking at the lockfile"   # only for a project that fails now
deploys failing --unacked                   # what fails and nobody has taken yet (exit 1)
```

One line in the journal (result `ack`), like `deploys note`; a text that looks like a secret is refused. The next start or
failure of the project ends the ack: a new failure needs a new one. Nothing is started.

## journal-check: is the journal sound?

```bash
deploys journal-check                # every problem with its line number; exit 1 when there is one
deploys journal-check --limit 200 --json
```

`deploys journal verify` checks the hash chain; this checks what the other commands read. Out of order means more than
5 minutes older than the line before (the app and the CLI write at the same time). Nothing is changed.

## checklist and lint: your own points, your own files

```bash
deploys checklist add web "run the migration dry run"
deploys checklist add '*' "tell support before a Friday deploy"    # * = every project
deploys checklist web                                              # the points for web, then the ones for all
deploys checklist remove web 1
deploys lint                                                       # window, budget, slo, checklists, limits and the rest: valid, and the right fields?
```

A checklist is a reminder: nothing waits for a tick and no deploy command reads it, so it cannot hold a deploy back or let one
through (use [rules and the deploy window](SAFE-DEPLOY.md) for that). `add` and `remove` change `checklists.json` and are refused
in observer mode; a point that looks like a secret is refused. `deploys lint` names the file, the rule and the problem
(`rule 2: "from" must be HH:MM`) and exits 1; `deploys doctor` checks tools and access, `lint` checks your files. The fields
are checked in window, budget, slo, checklists, limits (`max`, `per`), oncall (dates, names, swaps), snoozed, deploy-at and
owners; the other files only for valid JSON.

### Checklists by kind of task

```bash
deploys checklist kind "Add a column for the invoice number and backfill old orders" --file db/migrations/0042_invoice.sql
deploys checklist kind --git                  # the files this branch changes against origin's default branch
echo "Login: lock the account after five wrong passwords" | deploys checklist kind --stdin --json
deploys checklist kinds                       # every kind, its title, how many points, built in or your own
```

From the text of a task and the files it changes, `checklist kind` names its kind: `migration` (database), `auth` (login and
permissions), `build-fix`, `api`, `ui`, `docs`, or `small`. Words in the text count twice, each file once; a tie goes to the
kind named first. A small change ("typo", "rename", "bump") or a task with no sign of any kind is `small` and gets no list.
Each other kind has a short checklist of 5 to 8 points, a Markdown file in `lib/checklists/<kind>.md`. Your own
`~/.config/deploys/checklists/<kind>.md` replaces it (the first `# ` line is the title, every `- ` line a point); an empty file
switches that list off.

The list goes at the end of the briefs Deploy Center writes: the autofix prompt (`deploys autofix prompt`, always the
build-fix list) and the briefs of `deploys dispatch` (below). It is help for the session, never a gate: nothing checks
that a point was ticked, and nothing waits for it.

### dispatch plan: a list of tasks as session briefs

```bash
deploys dispatch plan tasks.md --repo acme/shop               # the bundles and their briefs
deploys dispatch plan tasks.md --out briefs                   # briefs/brief-1.md … one file per bundle
deploys dispatch plan --task "Add a column for the invoice number" --task "Fix a typo in the footer" --json
cat tasks.md | deploys dispatch plan - --bundles 2
```

A task is a `## ` section of the file, else a list item (`- `, `1. `, `- [ ] `; indented lines belong to it), else a
paragraph, else a line; done items (`- [x]`, ~~struck~~) are left out, 30 at most. Each task gets its kind (as
`checklist kind` names it) and an id, `[dc-task:<id>]`. Related kinds go into one bundle (migration, api and auth;
ui and docs; build fixes; small tasks), 1 to 3 bundles (`--bundles`, default 3): with more groups, the small tasks join the
smallest bundle, then the two smallest bundles merge. The model is a suggestion: `opus` when a task names architecture or a hard
bug (a race, a deadlock, a leak, data loss, an unclear cause), `haiku` when every task is small, else `sonnet`.

Each bundle also says where it would run: `local` when a task names something only the Mac has (as in `dispatch list`),
else `cloud`, with the `dispatch start` line that starts it. With `--repo`, the open pull requests of that repo are
compared: one that carries the task's marker, changes a file the task names or has a matching title is listed at the
bundle and in its brief, so the work is not done twice. When GitHub does not answer, `plan` says so.

Each brief has the tasks with their markers; the rules "start from the newest origin/main", "merge it again and run the full type
check before each push, push only when green", "push the branch and open a pull request with the markers", "never merge, deploy
or force-push"; and the checklist of each kind in the bundle. `dispatch plan` only writes text: nothing is started, sent or
saved. Give a brief to a session yourself (or a Claude session does it with the MCP tool `deploys_dispatch`). The pull requests
that come of it carry the markers: `deploys prs` and `deploys sessions` show them. Backlog files of your repos go out by
themselves with `dispatch tick --yes` instead.
## whatsnew: what an update brought

```bash
deploys whatsnew                       # the changelog section of the installed version
deploys whatsnew --since 0.15.0        # every section after 0.15.0 up to this version, newest first
deploys whatsnew 0.14.0 --json
```

Reads the CHANGELOG.md next to `deploys` (a checkout, or a release package, which holds it), and otherwise the one of this
version's tag on GitHub. `self-update --check` says whether a newer version is out; this says what is in one. Nothing is changed.
## changelog: release notes by kind

```bash
deploys changelog web                  # Markdown: Breaking changes, Features, Fixes, Performance, Documentation, ...
deploys changelog web --authors --format text
deploys changelog web --json
```

Reads the same commits as `deploys notes web --json` (what is merged but not live) and sorts them by the conventional-commit
prefix of the title (`feat:`, `fix(scope):`, `docs:` …). A `!` after the type, or "BREAKING CHANGE" in the title, puts a commit
under "Breaking changes". A title without a prefix goes under "Other"; dependency-bot commits are listed apart. Authors are left out
unless you ask. Nothing is written or deployed.
## calendar: the freezes and the planned runs in your calendar

```bash
deploys calendar                       # the closed times and planned runs of the next 30 days as an .ics file on the terminal
deploys calendar --days 90 --out freezes.ics
deploys calendar --freezes-only        # only the closed times
```

One event "Deploys closed" per closed period of the "deny" rules of `window.json` (the reason, or "closed by the deploy window",
is its text). Times are the window's own local times, with its `tz` as the calendar's time zone when it has one.
The runs of [`deploys agenda`](CLI.md) (the daily deploy, prepare, deploy-at, the nightly check; the next 31 days at most) are
events of 15 minutes, "Deploy Center: daily" and so on, in UTC; a day left out with `schedule skip-next` is not in it, and a run
the deploy window would refuse says so. [`deploys freeze import`](SAFE-DEPLOY.md) reads a calendar file the other way.

## sentry: finished deploys

```bash
pbpaste | deploys sentry set-token                              # or SENTRY_AUTH_TOKEN; scope project:releases or org:ci
deploys sentry set my-project --org my-org --project web        # --environment staging, --url https://de.sentry.io
deploys sentry report my-project [--yes]                        # what is live now; without --yes only what would be sent
deploys sentry list | off my-project | forget-token
```

Off until a project is set up. For such a project, `deploys watch` (and `deploy --wait`, `follow`) reports a production
build it sees become ready: a [release](https://docs.sentry.io/api/releases/) named after the live commit, then a deploy of
it. Each commit is reported once. A report that fails is printed and changes nothing about the deploy. A deploy nobody
watches is not reported by itself: run `deploys sentry report` afterwards. Observer mode sends nothing.

`deploys verify` also says how many issues Sentry first saw since the live deploy went live, in the set environment
(`sentry` in `--json`). That needs a token with the scope event:read; if the issues cannot be read it says so, never
"0". It only informs: the check, its exit code and a rollback are decided by the site alone.

## otel: deploys as OpenTelemetry spans

```bash
deploys otel                                                    # the last day as OTLP JSON; sends nothing
export OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318        # your collector (OTLP over HTTP)
deploys otel --send                                             # how many would go
deploys otel --send --yes                                       # send them; from cron, say every 10 minutes
```

One span per deploy that ended: start, end, project, platform, result and commit. A failed one has the status "error".
The journal's detail texts are not sent. Each deploy goes once per collector and project; `--again` sends the days asked
for once more, with the same ids. `OTEL_EXPORTER_OTLP_HEADERS` may hold one header (`Authorization=Bearer%20...`).
Plain http works for this machine only, unless `DEPLOYS_ALLOW_HTTP=1` is set. Observer mode sends nothing.

## vitals: before and after a deploy

```bash
deploys vitals my-project --save          # before the deploy (--runs 1..9, default 3: the median counts)
deploys vitals my-project [--json]        # after it: compare with what was kept
deploys vitals --before <url> --after <url>   # two addresses against each other
```

Needs the [lighthouse](https://github.com/GoogleChrome/lighthouse) CLI (`npm i -g lighthouse`) and Chrome. It compares the
performance score, LCP, FCP, total blocking time and layout shift. These are lab figures, not what visitors measured, and
INP needs a user, so blocking time stands for it. A figure counts as worse beyond: score -5, LCP or FCP +10 % and
200 ms, blocking time +10 % and 100 ms, layout shift +0.02. Exit 0 nothing worse, 1 worse, 3 not measured. It only loads
the page; nothing is deployed or changed at the host.

## ticket-status: Linear and Jira

```bash
pbpaste | deploys ticket-status set-token linear            # or LINEAR_API_KEY; jira: JIRA_API_TOKEN
deploys ticket-status set my-project --linear --status Done [--auto]
deploys ticket-status set my-project --jira https://acme.atlassian.net --email dev@acme.example --status Done
deploys ticket-status my-project                            # dry run: which tickets would change
deploys ticket-status my-project --yes                      # change them
deploys ticket-status list | off my-project | forget-token linear
```

Off until a project is set up. The tickets are the keys (`OPS-123`) in the titles and commit messages of the pull
requests the newest deploy took live (from the journal, confirmed with the host; commit messages need `gh`). With
`--auto`, `deploys watch` (and `deploy --wait`, `follow`) sets them once it sees a production build become ready;
without it only `--yes` does. A ticket set for a commit is not set for it again. Jira with `--email` is Jira Cloud
(account email and API token), without it a Data Center personal access token. A ticket that cannot be changed is named
and changes nothing about the deploy. Observer mode changes nothing.

## Adding one

Put `lib/x-<name>.sh` next to `deploys`. It defines `x_<name>_main` (dashes in the name become underscores) and says what it
is in one header line: `# x-command: <name> | <what it does> | <usage>`. Its tests go to `tests/x/<name>.sh`; `tests/x-tests.sh`
runs them all. It needs no line in the help at the top of `deploys` (which is near its size limit): `deploys help <name>`
and `deploys more` read the header line, and `scripts/check-cli-docs.py` counts it as a command.

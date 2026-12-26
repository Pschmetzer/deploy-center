# Safe deploys

When AI agents push 30–50 times a day, you don't want every push to go live. Deploy Center can
batch those pushes into one deploy, and four checks keep that deploy safe:

1. **Green CI**: with `deploy-changed --when-green`, only commits whose checks passed go live (commits with no checks at all also go; in the app, red CI does not hold a deploy back).
2. **Health check with rollback**: if the site is broken after the deploy, production goes back.
3. **Deploy window**: no deploys at times you choose (Friday afternoon, holidays), unless you give a reason.
4. **Risk light**: a red dot when the waiting diff has migrations; a very large diff is yellow.

All four work in the terminal (`deploys …`) and in the app.

**`deploy`, `rollback` and `cancel` ask first.** At a terminal you answer y. Without a terminal (a script, a cron job, CI, an agent) nothing starts unless the command says `--yes`. `--dry-run` never asks.

## 1. Deploy when CI is green

```bash
deploys deploy-changed --when-green --yes
```

For each project with changes, the CLI reads the head commit's combined status and check runs
through `gh api`:

| CI | What happens |
| --- | --- |
| green (everything passed, skipped or neutral) | deployed, at exactly that commit |
| no checks at all | deployed, since there is nothing to wait for |
| pending (anything still queued or running) | asked again after 10 s, 20 s, 40 s … (at most 2 minutes apart), up to `--wait` (default `30m`) |
| red (a failure, timeout, cancel, action required) | skipped, with the checks that failed |
| GitHub not reachable | treated like pending; skipped once `--wait` runs out |

Two settings tune the rule. `DEPLOYS_CI_GRACE` (default 90 seconds): a commit younger than that with no check yet counts as "CI has not started", i.e. pending, not as "no checks"; raise it for slow runners, which matters with `--when-green --strict` in CI. `DEPLOYS_CI_IGNORE`: a regex for check names that do not count, for an optional check that is always red (`DEPLOYS_CI_IGNORE='^(codecov|lint-optional)'`); without it one such check holds every deploy back.

All projects are checked in rounds, so one slow CI does not hold up the others. A project starts
as soon as its own commit is green. The checked commit is what deploys (`--sha`), so a push that
lands during the wait goes out in the next run, not unchecked in this one.

```bash
deploys deploy-changed --when-green --wait 45m --yes --json
```

This gives one record per project: `{"platform","name","action":"started|skipped|failed","reason","id","url"}`.
Without `--yes` it shows only what it would deploy.

For a single commit:

```bash
deploys ci owner/repo <sha-or-branch> [--wait 10m] [--json]
```

The exit code is 0 for green or no checks, 1 for red, and 2 when checks are still pending or
GitHub is not reachable. With `--json` the exit code is always 0 and the verdict is in the answer.

**In the app** a red CI never holds a deploy back: the row shows "CI is red" with the failed
checks, and Deploy starts it anyway. The switch "Only when checks are green" was removed.

## 2. Health check with auto-rollback

```bash
deploys verify <project> [--path /health] [--rollback-after 10] [--no-rollback] [--url https://…] [--json]
```

1. Waits until the newest production deploy is live (as `deploys watch` does). If the deploy failed, there is nothing to check.
2. Requests the site, plus `--path` if given, 3 times, 5 s apart.
3. The check fails only when **all three** answers are 5xx or nothing at all (a timeout or no
   connection). A fresh Render service can answer 502 for a few seconds. Redirects are followed.
   Without `--path` a 4xx is not a failure: it usually means a protected page, and rolling back
   would not fix that (a 404 is noted, since the address may be wrong). With `--path` the address must exist: a 4xx there (a missing `/health`)
   counts as a failure too.
4. On failure it counts down (`Rolling back web in 10 s – Ctrl-C to stop`), then runs
   `deploys <host> rollback` (the host of the project). Ctrl-C stops the rollback. `--no-rollback` only reports.

| Exit | Meaning |
| --- | --- |
| 0 | healthy |
| 1 | the check failed and production was rolled back |
| 2 | the check failed and nothing was rolled back (`--no-rollback`, Ctrl-C, or the rollback failed) |
| 3 | nothing was checked: unknown project, the newest deploy is not live, no address, a wrong option |

The rollback, or the stopped rollback, goes to the journal.

Example, after a deploy from a script:

```bash
deploys deploy web --yes && deploys verify web --path /api/health
```

### A page that answers and still is broken

```bash
deploys verify web --blank-check                  # title, text or HTML mostly gone since the last good run
deploys verify web --console                      # errors in the browser console the last good run did not have
deploys verify web --script ./click-path.cjs      # your own click path: sign in, cart, form
```

`--blank-check` and `--console` **only report**: they never change the exit code and never roll back. They compare with what
the last good run saw (kept in `page-checks.json` in the config folder), so the first run only records. Run `verify` once
before a deploy to have something to compare with. When a change is meant, `--accept-page` keeps the page as it is now.
`--console` opens the home page in Chrome without a window; `deploys site-walk setup` installs the browser driver. Requests
other than GET, HEAD and OPTIONS never leave that browser.

`--script` runs your file once the site answers, with `DEPLOYS_URL` and `DEPLOYS_PROJECT` set (a `.cjs` or `.js` file also
finds the browser driver of `site-walk setup`; see [examples/click-path.cjs](../examples/click-path.cjs)). Any exit but 0
is a **failed check**, with the countdown and rollback of step 4 (`--no-rollback` only says it). A script that could not
run at all (a module, the browser or the interpreter is missing) is exit 3: nothing is rolled back. It may run 5 minutes
(`DEPLOYS_SCRIPT_TIMEOUT`, in seconds). It acts on the live site, so use a test account. It is named on the command line
only: a shared `deploy-center.json` can never make your Mac run a file.

**In the app**, open a project's details and tick **Roll back if the check fails**. This is set
per project and kept on this Mac. The app already checks the site after going live, using the
"page to check after deploy" path. With this box ticked, a 5xx or no answer starts a 10-second
countdown, shown as a notification (even while the app is in front) and as a line in the window,
both with **Cancel**. When the countdown ends, production rolls back to the deploy before.
A 404 does not start a rollback, and neither does the check after a rollback.

**Settings → Deploy → Watch the site after going live** keeps asking for a few minutes (every
minute) instead of once. Two failed answers in a row warn, or roll back where the project rolls back
by itself. When the site answers slower than before the deploy, the app says so. The details show
the uptime from these checks (30 days, this Mac only), and once a day the app warns when the site's
certificate ends within two weeks. The paths to ask are in the row menu: **Pages to check after
deploy …**.

## 3. Deploy window / freeze

`~/.config/deploys/window.json` (or `$DEPLOYS_CONFIG/window.json`):

```json
{
  "deny": [
    { "days": ["fri"], "from": "15:00" },
    { "days": ["sat", "sun"] },
    { "from": "22:00", "to": "06:00", "reason": "nobody is awake to fix it" },
    { "dates": ["2026-12-24", "2026-12-31"] }
  ]
}
```

- `days`: `mon` … `sun`. Leave it out for every day.
- `dates`: `YYYY-MM-DD`.
- `from` / `to`: local time, `HH:MM`. They default to `00:00` and `24:00`. If `from` is later than `to`, the rule runs over midnight.
- `projects`: names of projects; the rule then closes only those (leave it out for all): `deploy-changed` skips them and starts the rest. The global check (`deploys window`) ignores such rules.
- `reason`: the text shown. Without it the rule is described, e.g. `fri 15:00–24:00`.

Inside a denied window, these commands refuse to start production deploys:

- `deploys deploy`
- `deploys deploy-changed --yes`
- `deploys vercel deploy`
- `deploys render deploy`
- `deploy-json`, which the app uses

To deploy anyway, give a reason:

```bash
deploys deploy-changed --yes --force "hotfix for the login page"
```

Every project started this way gets a `forced` entry in the deploy history (the app's journal),
with the window and the reason. These still go out inside a window:

- previews (`--preview`)
- rollbacks
- `verify` (a rollback is a fix)

Autofix deploys its merged fix while the build is still red (see [AUTOFIX.md](AUTOFIX.md)). That deploy goes through the window like any other; outside it, a later run tries again.

```bash
deploys window          # Open / Closed, and which rule
deploys window --json   # {"denied":true,"reason":"fri 15:00–24:00",…}
```

`deploys window` exits 1 while the window is closed. With `--json` it exits 0 (the verdict is in the answer) unless window.json cannot be read (2).

For a team in several time zones, `deploys zones --zones Europe/Berlin,America/New_York` lists the closed times of
the next 7 days in each zone side by side (the list can live in `zones.json` as `{"zones": [...]}`).

**In the app**, Deploy in the confirmation asks first if the window is closed: "The deploy window
is closed". Click **Deploy anyway…**, then give the reason, which goes to the deploy history.
**Settings → Deploy → Deploy window** edits the same `window.json`: add a time (days, from, to,
over midnight too), **Save**. Keys the editor does not know are kept.

### Calendar import

`deploys freeze import <calendar.ics> [--dry-run]` turns the closed dates of a calendar file into freeze days. All-day
events close their days (the end is exclusive); a timed event of one day closes those hours. An event in UTC or in
another zone (`TZID`) is moved into the window's zone first (New York 20:00 is Berlin 02:00 the next day); one whose
zone is unknown, or one longer than a day, closes whole days. Events that ended before today are
left out, and repeating events (RRULE) are left out too, with a count; add those days with `deploys freeze add`.
`--dry-run` shows the rules without saving them.

## 4. Risk light

```bash
deploys risk <project> [--json]
```

This scores the diff between what is live and the branch (from GitHub's comparison, at most 300
files):

| Found | Level |
| --- | --- |
| migrations: `migrations/`, `migrate/`, `prisma/`, `*.sql`, `schema.prisma`, `schema.rb` | red |
| lockfiles: `package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lock`, `poetry.lock`, `uv.lock`, `Pipfile.lock`, `Gemfile.lock`, `Cargo.lock`, `go.sum`, `composer.lock` | yellow |
| `.env` and `.env.*` | yellow |
| config: `vercel.json`, `render.yaml`, `Dockerfile`, `docker-compose.yml`, `Procfile`, `next/vite/nuxt/astro/svelte/remix.config.*`, `.github/workflows/` | yellow |
| more than 500 changed lines or 30 files | yellow |
| more than 3000 changed lines or at least 100 files | yellow |

The worst finding sets the level.

```json
{"project":"web","platform":"vercel","level":"red","files":2,"lines":20,
 "reasons":[{"kind":"migrations","level":"red","files":["prisma/migrations/2/migration.sql"],"text":"database migrations: …"},
            {"kind":"lockfile","level":"yellow","files":["package-lock.json"],"text":"dependencies changed: …"}]}
```

The same score is part of `deploys changed --json` and of the lists the app reads (`risk`). It is
computed from the comparison already read for the commit count, so it costs no extra GitHub call.
`deploy-changed` without `--yes` names a red risk next to the project.

**In the app**, a row shows a red dot only when the risk is red. Yellow stays quiet. The details
show the level and every reason.

## 4b. Secrets check

```bash
deploys secrets <project>
deploys secrets web && deploys deploy web --yes     # a gate in a script
git diff A..B | deploys secrets --stdin             # a diff you pipe in (GitLab, or any repo)
```

This looks only at the lines that were *added* in what waits to go live, with the same patterns that mask logs (keys, tokens, private keys). It prints file names and the masked line, never the secret, and exits `1` when it finds one. It needs `perl`. For a GitLab project, pipe a diff in. This is not a full scanner: [SCAN.md](SCAN.md) covers `deploys check` (gitleaks and more).

## 5. More brakes in the app

All opt-in, in **Settings → Deploy** unless the row menu is named:

- **Ask for a tick before database migrations go live:** when the waiting commits change migration
  files, every live deploy of them asks first.
- **Ask for Touch ID or the password before risky steps:** deploying several projects at once, a
  rollback by hand, and allowing auto-deploy. The automatic rollback after a failed check does not
  wait for it. With "… and before every single live deploy", every live deploy from the app asks,
  also from the menu bar, the palette, Shortcuts, a retry and a planned one. Links never deploy, and
  the MCP server asks you in the client before an agent's deploy.
- **Check before a live deploy (address):** a staging `/health`, say. It must answer 200 (GET, 8 s),
  else the app asks before it deploys. A project can have its own address (row menu → check after
  deploy). Planned deploys and the CLI do not ask it.
- **Critical projects** (row menu → **Critical: type the name to go live**): going live asks for the
  project's name.
- **A budget per project** (row menu → **Monthly budget …**): USD a month for its builds; a warning
  comes at 80 % of it, at the week's pace. The monthly budget for all projects is in Settings → Costs.
- **Rules** (Settings → Deploy → Rules): the editor for `rules.json`, "when … then deploy, hold or
  notify" (see [CLI.md](CLI.md#rules)). The app only edits the file; `deploys deploy-changed
  --by-rules` applies it.

## 6. Staged releases

Ship to staging first, let it rest, then promote the same commit to production. In `deploy-center.json`:

```json
{ "projects": { "shop-web": { "requireStaging": true, "bakeMinutes": 30 } } }
```

- `requireStaging`: production only for a commit whose deploy to `Staging` (or the environment you name instead of
  `true`) succeeded. Vercel and Render both report it to GitHub as a deployment, which is what is read.
- `bakeMinutes`: and only once it has been there that long. `deploys deploy` says when it is ready; the iPhone shows
  "On Staging for 2 h, without errors".
- Vercel rolling releases: the iPhone shows the stage ("Rolling out: 25 % (stage 2 of 4)"). Advancing or stopping one
  stays a click in Vercel.
- If something goes wrong: a platform rollback (`deploys rollback`) puts the previous build back without new code; a
  revert is a new commit that undoes one and goes through staging again. See [the team page](TEAM.md#approvals-five-typical-cases).

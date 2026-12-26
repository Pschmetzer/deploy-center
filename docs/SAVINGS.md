# Savings: simulate and ledger

German version: [SAVINGS.de.md](SAVINGS.de.md).

Two commands, two questions:

- `deploys simulate [--days 30]`: *What would auto-deploy cost me a month, next to deploying once a day?* Works before you turn anything off.
- `deploys ledger`: *What has turning auto-deploy off saved so far?* Counts from the day you turned it off.

Both need `gh` (logged in), because they count pushes on GitHub. Add `--json` for the machine answer. In the app: the Simulator (a banner before anything is turned off, and Settings → Costs → Savings) and the Ledger ("≈ $X saved since …", per project; with a goal of your own in USD and how far the saving has come).

Every number is an estimate and shows "≈". The JSON says how it was made (`method`).

## How it is estimated

**pushes to the deploy branch × the project's average build**

1. **Pushes.** From GitHub's activity list for the deploy branch (`repos/{repo}/activity`: `push`, `force_push`, `pr_merge`, `merge_queue_merge`). Where that cannot be read, commits on the branch stand in. One push can carry several commits, so that count is an upper bound. `basis` says which one was used.
2. **Average build.** The mean duration of the project's last 20 finished builds (Vercel: `READY`; Render: `live` or `deactivated`). Failed and canceled builds are not measured.
3. **Price per build**, the first one that is known:
   1. Vercel billing (`deploys costs`, last 7 days): billed build dollars / builds of that project (`vercel-billing`).
   2. The team's price per build minute (billed build dollars / billed build minutes over all Vercel projects with billing) × the average build (`vercel-team-rate`).
   3. A rate you set (`rate-setting`): `DEPLOYS_VERCEL_USD_PER_MIN` for one Vercel build minute, `DEPLOYS_RENDER_USD_PER_MIN` for one Render pipeline minute.

   Render has no billing API. Without `DEPLOYS_RENDER_USD_PER_MIN`, Render shows pipeline minutes only, and the dollars stay `null` ("?").

**simulate**: every push in the window counts as one build ("auto-deploy"). "Once a day" counts one build on each day that had a push. Both are scaled from the window (`--days`, 1 to 90) to 30 days.

**ledger**: from the day auto-deploy was turned off (per project), every push whose commit was never built counts as a skipped build. Projects whose auto-deploy was never turned off here are left out.

**What cannot be read** is named in the project's `problem`. Without the build history of a project none of its pushes counts as skipped. GitHub lists activity of the last year only, so a ledger older than that may miss pushes. When no project can be read at all, the command fails instead of answering zero.

**One project or platform**: `--project NAME` and `--platform vercel` (both commands) show only those; the pushes of the others are not read.

**Fresh or from the cache**: pushes and builds are kept for an hour, so a repeated run (the app asks often) costs GitHub nothing. `DEPLOYS_SAVINGS_TTL=0` reads everything again.

**GitLab projects**: pushes are the project's push events on the deploy branch (a merged merge request is one); the token needs `read_api`.

## Examples

```bash
deploys simulate
```

```
Estimate over the last 30 days, per month:
  web (vercel): 6 pushes; auto-deploy ≈ $1.2, 18 build minutes; once a day ≈ $0.4
  api (render): 4 pushes; auto-deploy ≈ ?, 20 pipeline minutes; once a day ≈ ?
Auto-deploy would cost ≈ $1.2 a month; deploying once a day ≈ $0.4.
```

```bash
DEPLOYS_RENDER_USD_PER_MIN=0.01 deploys simulate --days 14
deploys ledger
```

```
Since 2026-01-20: ≈ $0.8 saved, 6 builds skipped (12 Vercel build minutes, 10 Render pipeline minutes).
  web (vercel), off since 2026-01-20: 4 of 5 pushes not built, ≈ $0.8, 12 build minutes
  api (render), off since 2026-01-25: 2 of 3 pushes not built, ≈ ?, 10 pipeline minutes
```

```bash
deploys ledger --json | jq '.total.usd'
```

## JSON

Both: `estimate` (always `true`), `kind` (`simulate` or `ledger`), `currency` (`USD`), `generatedAt`, `method`, `projects`, `total`. Only when they apply: `costBasisDays` (the days of Vercel billing the price of a build comes from, 7, whatever `--days` says), `cachedAt` (the oldest answer reused from the cache) and `filter`.

Per project, both:

| Field | Meaning |
|---|---|
| `platform`, `name` | `vercel` or `render`, and the project |
| `unit` | `build minutes` (Vercel) or `pipeline minutes` (Render) |
| `basis` | `pushes` or `commits` (upper bound); `null` if GitHub could not be read |
| `problem` | why a number is missing, or `null` |
| `pushes` | pushes counted in the window |
| `avgBuildMinutes`, `buildsMeasured` | the average build and how many builds it is from (at most 20) |
| `usdPerBuild`, `priceSource` | the price of one build, and `vercel-billing`, `vercel-team-rate`, `rate-setting` or `null` |

simulate (`days`, `teamUsdPerBuildMinute` at the top):

| Field | Meaning |
|---|---|
| `auto` | auto-deploy is on now |
| `activeDays`, `pushesPerDay` | days with a push, pushes per day |
| `autoMonth`, `dailyMonth`, `savingMonth` | `{builds, minutes, usd}` per month: auto-deploy, once a day, the difference |
| `total.*Month` | `{usd, vercelMinutes, renderMinutes, builds}` over all projects |
| `total.usdComplete` | `false` if a project with pushes has no price, so `usd` is too low |

ledger (`since`, `days` since the first project was turned off, at the top):

| Field | Meaning |
|---|---|
| `offAt`, `offDay` | when auto-deploy was turned off |
| `builds`, `skipped` | builds since then, and pushes never built |
| `savedMinutes`, `savedUsd`, `builtUsd` | the skipped builds in minutes and dollars, and what the builds that did run cost |
| `skippedPushes` | the last 20 skipped pushes, `{day, sha}` |
| `total` | `skipped`, `pushes`, `builds`, `usd`, `builtUsd`, `vercelMinutes`, `renderMinutes`, `usdComplete` |

## Limits

- An estimate, not a bill. Your invoice from Vercel or Render is what counts.
- Vercel and Render only. The numbers come from each host's list of past deploys and a price per build minute, and only these two are wired up so far. The opt-in hosts (Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean, Coolify, deploy hooks) do not appear in `simulate` or `ledger`, not even as a count; there is no date for that yet. Until then, their own dashboards show the build minutes.
- Every build is priced at the average. Build caches, larger machines and included minutes are not in it.
- Vercel billing covers the last 7 days only. A project without billed builds there falls back to the team rate.
- The commit fallback overcounts when a push carries several commits.
- A deploy started by a hook or a workflow counts as built; the ledger then does not count that push as saved.
- Without `gh`, or without a known repo and branch, a project has no numbers (`problem` says why).

## Why does it say ≈ $0?

- **Nothing was skipped.** The ledger counts a push as saved only when its commit was never built after auto-deploy was turned off. If you deployed every push, or a hook or workflow built it, nothing is saved.
- **The commit was built as a preview.** On Vercel every deployment of the project counts, previews too. With a fast-forward merge the commit on the deploy branch is the same commit a preview already built, so that push counts as built.
- **No pushes in the window.** `simulate` counts the last `--days` (30 by default), `ledger` only from the day auto-deploy was turned off here. Projects whose auto-deploy was never turned off with Deploy Center are not in the ledger at all.
- **Cheap builds.** Dollars are rounded to cents. Vercel billing that shows $0 for the project's builds over the last 7 days gives a price of $0 per build.
- **"?" is not 0.** Without a known average build (no finished build among the last 100) or without a price (Render without `DEPLOYS_RENDER_USD_PER_MIN`), the number is unknown and shows "?". The total then has `usdComplete: false`.

The other way round: only the last 100 deployments of a project are read. On a busy project an older push that was built can look unbuilt, and then counts as saved.

## Cost centers, budgets and the iPhone

- `deploys cost-centers set 'shop-*' marketing` puts projects into a cost center (a team, a client). `deploys cost-centers`
  splits Vercel's build charges by center, with each center's share in percent (`--csv` for a spreadsheet; one center per
  client serves as an agency's per-client export). `--by deploys` splits by the deploys in the journal instead, for
  Render or anywhere without a price.
- `deploys budget`, `deploys project-budget` and `deploys team-budget` set monthly lines; `deploys forecast` projects the
  month's end. The iPhone app uses the same formula, checked against the same cases
  (`ios/Tests/fixtures/cost-forecast`).
- The iPhone gets the costs through the Mac's phone feed (`deploys phone-feed`): 7 and 30 days of build minutes and their
  price, a price per day for 14 days, the failed builds' share, the five dearest projects with their cost center, and the
  project and team lines near or over their budget. On the phone this becomes the week's cost with its trend against
  the week before, the dearest failure, `center:` in the search, a note at 50, 80 and 100 % of the budget (each once a
  month), a note on a day that costs three times the median of the days before, and yesterday's cost in the morning
  note. Admins get a reminder to check the bills on the last day of the month.
- Everything is an estimate from build minutes and the price per minute you set (`deploys price`). A sum over a platform
  without a price is unknown, never $0. A company can hide all of it on its phones with the MDM key `showCosts = false`.

## Clients of an agency

A client is a cost center. `deploys clients` adds what you agreed with each one and turns the journal and Vercel's charges
into what you hand over:

```bash
deploys cost-centers set 'shop-*' acme
deploys clients set acme --markup 20 --included 10 --contact it@acme.example --lang de
deploys clients invoice --month 2026-11 --csv        # last month without --month; --decimal comma for a German spreadsheet
deploys clients quota                                # deploys this month against the agreed number, exit 1 when one is over
deploys clients report acme --month 2026-11          # Markdown: deploys, failures, time to a fix, what changed
deploys clients report acme --pictures acme-nov      # the same as acme-nov/report.md, with before and after pictures
deploys clients time --format toggl                  # or harvest: builds and fixes as time entries to correct
deploys clients mail acme --open                     # a draft in your mail program; you read it and send it
deploys clients notes acme                           # release notes by Claude in the client's language (your API key)
```

- The cost is what Vercel charged for complete days: builds, and the runtime services it names a project for. Charges
  without a project (seats, for example) are listed apart and are in no client's amount. Render has no charges to read.
- A deploy counts once. A failure counts as fixed at the project's next deploy; a time entry for it is capped (`--fix-cap`,
  120 minutes). The report says how long no failed deploy was open; it does not measure whether the sites answered.
- The CSV has one position per client (client, description, month, quantity, unit price, currency), to import or copy
  into your invoicing program. It is not made for one program in particular.
- `--pictures <folder>` adds the two newest pictures [`deploys shot-diff <project>`](CLI.md) kept of each live page, when
  the newer one was taken in that month: run it before and after a deploy (it needs a Mac). Send the folder, not only the
  text, and look at the pictures first: they show whatever the page showed.
- The terms are in `clients.json` in the config folder. Nothing is sent and nothing is charged.

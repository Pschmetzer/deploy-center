# The deploy journal

Every deploy, rollback and cancel that Deploy Center starts is written to a journal on your Mac, one line each: time, platform, project, result and a detail. Error texts are masked before they are written. The journal never leaves the Mac.

Where it is: the app's journal file (on Linux, in the config folder); `DEPLOYS_JOURNAL` points the CLI at another file.

Lines written by `deploys` also say who ran the command (`by`, see [TEAM.md](TEAM.md#who-deployed-what)).

## Other events

The guard switching auto-deploy off (`guard`), allowances given and withdrawn (`allow`, `revoke`), failed builds handed to Claude (`handover`) and settings changed with `deploys` (`settings`: providers, the guard and autofix schedules, `config import`) are kept in `events.jsonl` next to the journal. Only `deploys timeline` reads it, and shows both as one stream (`--result guard` keeps one kind). The file is not part of the hash chain, is not exported, and keeps the newest 2000 to 4000 lines. Settings changed inside the Mac app without `deploys` are not in it.

## Check it

```bash
deploys journal verify          # is the chain intact?
deploys journal verify --json
```

Each line holds the SHA-256 of the line before it (`prevHash`). A changed or removed line shows as a broken link, and the command exits with `1`. The first line is not checked, because the app shortens the file from the front.

Someone who rewrites the whole file can write a new chain too. To notice that, keep the newest hash somewhere else and check it later:

```bash
deploys journal head                      # the hash of the newest line: put it in a note, a ticket or a mail
deploys journal verify --expect <hash>    # exits with 1 when the line with that hash is gone
```

It covers the lines up to that hash, together with the chain check. Lines added later are covered by the next hash you keep.

## Keep it short

The Mac app moves old lines into `journal-archive-YYYY-MM.jsonl` by itself. Where only the command line runs (Linux), do it by hand or from cron:

```bash
deploys journal prune --before 2026-01-01 --dry-run   # how many lines would move
deploys journal prune --before 2026-01-01
```

Nothing is deleted, `export`, `report` and `deploys audit` read the archives too, and the chain goes on from the last archived line.

## Export it

```bash
deploys journal export > journal.csv
deploys journal export --since 2026-11-01 --project my-shop > my-shop.csv
```

The CSV has the columns `time,platform,project,result,seconds,detail,note,sha,deploy_id,source,trigger,usd_estimate`; where the Mac writes decimals with a comma, the app separates the cells with `;` so that a spreadsheet opens it as it is. Text that a spreadsheet could read as a formula (starting with `=`, `+`, `-` or `@`) gets a `'` in front, so opening the file never runs anything. `trigger` says what in the Mac app started the deploy: `click`, `menubar`, `palette` or `shortcut`; entries the script writes use `source` instead.

## Back it up

```bash
deploys journal backup             # a copy in the config folder's backups/, the 30 newest are kept
deploys journal backup --keep 90 --dir /Volumes/Backup/deploys
```

The chain is checked first, as `journal verify` does. A broken chain is copied all the same (it is evidence), with `-broken` in the file name, and the command says so and exits with `1`. When the journal is the same as the newest copy, nothing is written.

`deploys doctor --text` says how old the newest copy is, and calls it a `FIX` after 14 days (`DEPLOYS_BACKUP_DAYS`).

To put a copy back:

```bash
deploys journal restore latest          # says what would change: the lines of the copy, of the journal now, and how many would be gone
deploys journal restore latest --yes    # backs up the journal now first, then puts the copy in its place
```

A name from `backups/` or a path works too. The copy must be one JSON object per line, and its chain must hold; `--allow-broken` restores a broken one all the same.

## A monthly report

```bash
deploys journal report                   # this month
deploys journal report --month 2026-10   # another month
```

The report is Markdown: how many entries, a table of results and a table of projects with their entry counts. Without entries it says "Nothing in this month."; without a journal, "No journal yet."

## The week or the month at a glance

```bash
deploys report                 # the last 7 days
deploys report --month         # the last 30 days
deploys report --json          # for scripts; --csv is one line per project
```

The report counts deploys and failures (with the rate), the build minutes (the measured seconds of builds that ran), the five slowest builds and the projects, each against the same span before. It adds what auto-deploy off saved: the estimate of `deploys ledger`, which asks GitHub and the hosts (`--no-savings` leaves it out).

In the Mac app the same report is **View → Report …** (⌃⌘B): a week or a month, exported as CSV (one line per project) or PDF. It reads this Mac's journal and the savings ledger the app already keeps; nothing is sent anywhere.

## Reports on the iPhone

The iPhone app's report logic (`ios/App/WeeklyReport.swift`, `ReportExtras.swift`) builds the same report from what the
app reads from the hosts (and the Mac's feed), in the team's time zone so everyone gets the same numbers. The screen to
share it comes in a later version; the logic is tested on its own:

- The week, the month or the quarter, or any number of days, against the same span before. The first sections are
  those of `deploys report`, in the same order (`scripts/check-report-sections.py` checks it): Deploys, Failures, Build
  minutes, Rolled back, Saved, Slowest builds, Projects.
- The four DORA numbers over all projects, with the bands of `deploys dora` (both checked against
  `ios/Tests/fixtures/dora-bands`): an estimate, not a survey.
- Three templates: *short* (deploys and failures), *management* (with DORA and what went live, in plain words without
  commit hashes), *technical* (build time p50/p90 by nearest rank, deploys outside working hours, break glass, error
  kinds). A sparkline of the days (▁▂▃▅▇) fits in a chat.
- Per owner, cost center or account; with names replaced by "Project A", "Project B" for sharing outside; as CSV.
- A hygiene report with a score, the same as `deploys project-hygiene` (the share of projects without a finding):
  no deploy for 90 days, no owner, production without approval, branch not protected, public previews older than 30
  days, and keys that run out within 14 days.
- The header names what the report covers; the footer says it was made on the iPhone, as of when, from which source.
  The MDM key `reportRecipients` fills in who it is addressed to, and the week also fits in one spoken sentence.

See also [CLI.md](CLI.md) and [TEAM.md](TEAM.md) (`deploys team journal`).

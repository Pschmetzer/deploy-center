# The deploy journal

Every deploy, rollback and cancel that Deploy Center starts is written to a journal on your Mac, one line each: time, platform, project, result and a detail. Error texts are masked before they are written. The journal never leaves the Mac.

Where it is: the app's journal file (on Linux, in the config folder); `DEPLOYS_JOURNAL` points the CLI at another file.

Lines written by `deploys` also say who ran the command (`by`, see [TEAM.md](TEAM.md#who-deployed-what)).

## Check it

```bash
deploys journal verify          # is the chain intact?
deploys journal verify --json
```

Each line holds the SHA-256 of the line before it (`prevHash`). A changed or removed line shows as a broken link, and the command exits with `1`. The first line is not checked, because the app shortens the file from the front.

## Export it

```bash
deploys journal export > journal.csv
deploys journal export --since 2026-11-01 --project my-shop > my-shop.csv
```

The CSV has the columns `at,platform,name,result,detail`. Text that a spreadsheet could read as a formula (starting with `=`, `+`, `-` or `@`) gets a `'` in front, so opening the file never runs anything.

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

In the Mac app the same report is **View → Report …** (⌥⌘R): a week or a month, exported as CSV (one line per project) or PDF. It reads this Mac's journal and the savings ledger the app already keeps; nothing is sent anywhere.

See also [CLI.md](CLI.md) and [TEAM.md](TEAM.md) (`deploys team journal`).

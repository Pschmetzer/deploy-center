# Tests

Every suite is a bash script that prints one `ok   <what>` or `FAIL <what>: expected [..], got [..]` line per check and
exits non-zero when one failed. No network, no real account, no real project: made-up names only.

## Run them

```bash
bash tests/all.sh                  # every suite (the list is tests/suites.txt), with a summary
bash tests/all.sh --quick          # without the app, iPhone and integration tests (no Swift build, no node)
bash tests/all.sh --fast           # without the suites flagged `slow`
bash tests/all.sh --changed --why  # the suites whose sources changed against origin/main, and the line that picked each
bash tests/all.sh --only team      # the suites whose path contains "team"
bash tests/all.sh --tag release    # the suites with that tag (cli, app, site, release, integrations, slow)
bash tests/all.sh --jobs auto      # several suites at once (a job list, the longest of the last runs first)
bash tests/all.sh --fail-fast      # stop after the first failed suite
bash tests/all.sh --junit out.xml  # also a JUnit file, one test suite per suite
bash tests/all.sh --slowest 10     # the ten slowest suites of this run
bash tests/<name>-tests.sh         # one suite on its own
```

`bash tests/all.sh --help` lists every option. The summary names the time, the `ok` lines and the skipped cases per suite.
A suite fails when it prints no `ok` line at all, when it prints fewer than its row in `tests/ok-baseline.txt` asks for (a test
skipped quietly), or when it runs longer than 600 seconds (`--timeout N`, 0 = off). `bash tests/all.sh --update-baseline` rewrites the
baseline after a run you trust. A flaky check: `scripts/flaky-check.sh --runs 3 --only <name>`.

## How it is built

| What | Where |
| --- | --- |
| One line per suite: path, then flags (`mac`, `full`, `slow`, `nook`) and tags (`tag:cli`, `tag:app`, ...) | `suites.txt` |
| Which sources a suite covers, for `--changed` (`<suite> <glob>`) | `suites-map.txt` |
| The least `ok` lines a suite must print | `ok-baseline.txt` |
| HOME, temp folder, proxy and tokens made safe; sourced first by every suite | `isolate.sh` |
| Stand-ins for `vercel`, `gh`, `security`, `launchctl` | `stubs/` |
| A fake `curl`, `aws` and `vercel` that answer from files | `lib/` |
| Recorded, anonymised answers of the hosts | `fixtures/<provider>/` |
| Swift tests of the app | `app/`, run by `app-tests.sh` (macOS) |

## A new suite

1. Name it `tests/<topic>-tests.sh` (a topic, not a round or a date) and start it with `. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"`.
2. Print `ok   ...` lines; make the exit code non-zero when something failed.
3. Add it to `suites.txt` (with a tag), add rows to `suites-map.txt`, and add a step to `.github/workflows/ci.yml`.
   `tests/welle10-tests.sh` checks that all three agree.
4. Let it time its own waits with a loop, not a fixed `sleep` (a slow Mac turns a fixed sleep into a flaky test).

## A fixture

`scripts/record-fixture.py` records one read-only GET, replaces names, domains and ids with made-up ones and refuses a file
that still holds something that looks like a key. Read the result before you commit it. The recording date is kept
(`RECORDED` in the folder), and `scripts/check-fixture-age.py` names fixtures older than six months.

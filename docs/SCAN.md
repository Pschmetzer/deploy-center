# Bug scan: Claude looks through a repo and opens one fix PR

"Find bugs with Claude" (right-click a row, or the project's details) runs the Claude Code CLI **on this Mac** against the project's repository. Claude looks for real bugs, fixes up to five, runs the build and tests, and Deploy Center opens one pull request with a report. Nothing is merged or deployed by itself. No routine and nothing in claude.ai is needed.

```
click ──> deploys scan start <owner/repo> <branch>   (returns at once)
            └─ fresh worktree of the repo, branch claude/scan-<repo>-<sha7>
                 └─ claude -p (its own login), edits + build/test commands only
                      ├─ no change   ──> "nothing to fix"
                      └─ changes     ──> commit, push, gh pr create (report as the PR body)
```

## Setup (once)

```bash
npm i -g @anthropic-ai/claude-code
claude login
```

The scan uses the CLI's own login, for example a Claude subscription. An `ANTHROPIC_API_KEY` in the environment is ignored for scans, so they are not billed per token by accident. `gh` must be logged in, since it clones and opens the PR.

## Rules

- **Only bugs.** No style changes, refactors, renames or new dependencies. Anything Claude is not sure about is listed under "Not changed" in the PR, not changed.
- **Only your own repos.** The scan runs build and test commands of the repo (`npm run`, `npm install`, `pytest`, …) on this Mac, with your rights. Scan only repos you trust, as you would before running `npm install` in them. The repo's own Claude settings, hooks and MCP servers are ignored (`claude --restricted --strict-mcp-config`), file tools stay in the scan's worktree, and only changed files and new test files go into the PR.
- **No install scripts.** `npm ci`, `npm install` and the pnpm, yarn and bun equivalents do not run `postinstall` and other install scripts in a bug scan. Builds and tests still run code of the repo and its packages with your rights, and a repo's `pnpm-workspace.yaml` with `ignoreScripts: false` switches pnpm's own scripts back on. A project that cannot build without its install scripts stays unverified, and the report says so.
- **Limited tools.** Read, search and edit, plus build, test and lint commands and read-only git. No push, no `rm`, no network tools. Committing, pushing and opening the PR are done by `deploys`, not by Claude. A scan is ended after 90 minutes (`DEPLOYS_SCAN_TIMEOUT`).
- **One at a time.** No second scan of a repo while one runs or while a scan PR of it is open. At most 4 scans per 24 hours (`DEPLOYS_SCAN_PER_DAY`).
- **The Mac must be awake.** A scan takes 10–30 minutes. One whose process is gone (restart, sleep) is marked failed.
- **Never merges, never deploys.** You review the PR. After merging, deploy as usual.

## Settings (environment)

| Variable | Default | |
|---|---|---|
| `DEPLOYS_SCAN_MODEL` | `claude-haiku-5-5` | model passed to `claude --model` |
| `DEPLOYS_SCAN_MAX_FIXES` | `5` | fixes per scan |
| `DEPLOYS_SCAN_PER_DAY` | `4` | scans per 24 hours |
| `DEPLOYS_SCAN_TIMEOUT` | `5400` | seconds before a scan is ended |
| `DEPLOYS_SCAN_DIR` | `~/.config/deploys/scan` | clones, worktrees, reports |
| `DEPLOYS_SCAN_FOREGROUND` | unset | `1`: `scan start` and `check start` run in the foreground instead of a background process. Set it in CI, or the job may end before the scan does |

## Commands

```
deploys scan start <owner/repo> [branch]
deploys scan status --json      installed, logged in, the newest scans
deploys scan list               the same as a table
deploys scan log <id>           Claude's report of one scan
```

Without a branch, `scan start` and `check start` take the repo's default branch (`main` when GitHub cannot be asked).
The fix PR never carries changes under `.github/`, `.gitlab-ci.yml`, `.circleci/` or `.husky/`: CI and git hooks stay
as they are, even when Claude touched them.

## Security check: OSV-Scanner, gitleaks and Semgrep

"Security check" (right-click a row, or the project's details) runs three free tools on a fresh copy of the repo, on this Mac:

It reads GitHub repos (`owner/repo`, cloned with `gh`; with plain `git` when `gh` is missing or refuses) and GitLab repos (`gitlab.com/group/name`, or a host in `DEPLOYS_GITLAB_HOSTS`, cloned with `git` and the token of [GitLab](GITLAB.md), else your git credential helper). The bug scan itself stays GitHub only.

| Tool | Finds | |
|---|---|---|
| OSV-Scanner | packages with known vulnerabilities (lockfiles, requirements) | free, open source; asks `api.osv.dev` for the package names and versions |
| gitleaks | keys and passwords in the code and the git history | free, offline |
| Semgrep CE | bug and security patterns in the code (`p/default`, metrics off) | free CLI; downloads the `p/default` rules from the Semgrep registry |
| oxlint (optional) | JavaScript and TypeScript: a missing `await`, a key twice in an object, comparisons that are always wrong | free, open source, offline |
| ruff (optional) | Python: undefined names, a loop variable caught by a function, a key twice in a dict | free, open source, offline |
| fallow (optional) | JavaScript and TypeScript: exports and packages nothing uses, imports that lead nowhere; unused files, types and dev packages are shown only | free, open source, offline |
| shellcheck (optional) | shell scripts: errors only, no style | free, open source, offline |

```bash
brew install osv-scanner gitleaks semgrep
npm install -g oxlint oxlint-tsgolint        # optional; oxlint-tsgolint finds the missing await
brew install ruff fallow shellcheck          # optional
```

oxlint and ruff run with Deploy Center's own short list of rules that name a bug, no style, and read no config of the repo. Their findings are in the list of code findings next to Semgrep's (`oxlint/…`, `ruff/…`); tests, build output and vendored files are left out. The first nightly check with a new linter is its baseline: only what appears later counts as new. A missing `await` is a warning, which the nightly check does not hand to Claude.

gitleaks, oxlint and ruff work fully offline. OSV-Scanner sends the names and versions of your dependencies to `api.osv.dev`, and Semgrep fetches its rules from `semgrep.dev`; no source code and no secret leaves the Mac ([SECURITY.md](../SECURITY.md#what-is-sent-where)). A missing tool is shown as missing (the app offers its install command under Settings > Claude > Nightly check); the others still run. The check runs **no code of the repo**, so it is safe on any repo.

**"Fix with Claude"** next to the result starts a bug scan (above) with the OSV and Semgrep findings: rule, file, line and message, as many as fit in one prompt, no code snippets. For a vulnerable package the scan may raise that package to a fixed version, the one exception to "no new dependencies".

**Secrets stay on this Mac.** gitleaks runs with `--redact`; only rule, file, line and commit are kept, never the value. Secret findings (gitleaks, and Semgrep's secret rules) are never handed to Claude and never put in a PR: on a public repo that PR would point at the leak, and a commit does not remove a key from the history anyway. The app lists them as "rotate these keys".

```
deploys check start <owner/repo> [branch]
deploys check show <id>                          findings (secrets redacted)
deploys export --format sarif --check <id>       the same findings as SARIF for GitHub code scanning
deploys scan start <owner/repo> [branch] --findings <id>
```

| Variable | Default | |
|---|---|---|
| `DEPLOYS_SEMGREP_CONFIG` | `p/default` | Semgrep rules |
| `DEPLOYS_CHECK_TIMEOUT` | `900` | seconds per tool; Semgrep checks a large repo in parts, then per part |
| `DEPLOYS_SEMGREP_PART` | `3000` | files per part |

**SARIF.** `deploys export --format sarif --check <id> --out check.sarif` writes the OSV-Scanner, Semgrep and linter findings of that check for [GitHub code scanning](https://docs.github.com/en/code-security/code-scanning/integrating-with-code-scanning/uploading-a-sarif-file-to-github) (the `upload-sarif` action or the `code-scanning/sarifs` API); deploys uploads nothing itself. Secret findings are not in the file, and a tool that did not check everything is left out, so that its open alerts are not closed.

## Findings: what is open and since when

```bash
deploys findings owner/repo --all        # with fingerprint, since when, and what became of it
```

- **Fingerprints** last while lines and messages move: `osv|file|ecosystem|package|version`, `sg|rule|file`, `lk|rule|file` (secrets), `cx|file|words of the title` (Codex; a reworded title is a new one). Several hits of one rule in a file are one finding with all its lines.
- **Open, fixing and fixed are worked out**, not stored: a finding is fixed when a finished check no longer has it, fixing while the pull request of its scan is open. A check whose tool failed settles nothing. One that comes back is open and new again.
- **Your verdicts** on secrets (`deploys leaks mark`) and Codex findings (`deploys codex mark`) show here as `accepted` or `falsePositive`. `deploys findings set owner/repo '<fingerprint>' ignored|falsePositive|accepted [--note <why>]` decides a package or code finding (quote the fingerprint); `open` takes it back. `findings-state.json` keeps these decisions and the branch of a fix.
- **`deploys overview --json`** adds per repo an urgency with its reasons: `critical` (a secret in today's code that is no test or example, a new secret of the last nightly check, a package with CVSS 9 or more), `high` (a high finding of the last seven days that was not there at the first check, a package with CVSS 7 or more), `medium` (other high findings, vulnerable packages, secrets only in the history), `low` and `none`. `neverChecked` and `stale` (no check for 14 days) are flags of their own.
- **`deploys overview refresh`** saves a new look in two steps, what is on this Mac and then the pull requests; when GitHub does not answer, the last ones and their time (`prsAt`) stay. Each change is a line in `history/overview/<day>.jsonl`; days over 31 days old are packed with gzip, none is deleted.
- Checks are listed for 30 days and the newest of each repo for good; older entries move to `scan/checks-archive/`.

## Nightly check: every repo, only what is new

Settings > Claude > "Nightly check", or `deploys nightly schedule on`, runs the security check above on every repo of your projects once a night (03:00 by default), one after the other, through launchd. A Mac that is asleep then runs it when it wakes. Both switches are **off** by default.

- **The first check of a repo is its starting point.** What is there already is noted, not reported and not sent to Claude; use "Fix with Claude" on a check for that.
- **Only new findings count.** Each finding gets a fingerprint (OSV: file, ecosystem, package and version, and a new advisory for a known package is news too; Semgrep: rule and file, without line and message, since both move). A finding is reported once, not every night.
- **"Claude fixes new findings"** (`deploys nightly fix on`): new vulnerable packages and new Semgrep findings of severity `ERROR` (or `CRITICAL`, `HIGH`) go to a bug scan (above) with **only those findings**, at most 2 a night (`DEPLOYS_NIGHTLY_MAX_SCANS`) and within the daily scan cap. A scan that is refused (an open scan PR of the repo, the cap) keeps its findings new for the next night. It opens a PR; it never merges or deploys.
- **Without a limit:** `deploys nightly limit off` lets one night start a scan for every repo that has findings (`limit 5`: at most 5); the daily scan cap does not apply to the nightly check then.
- **What was there before** (`deploys nightly backlog on`, with `fix on`): each scan is filled up to 15 findings with old ones Claude never had, vulnerable packages first, dead code last. Each goes to Claude once; one it leaves is not tried again.
- **Leaked keys are only reported**, as for the manual check: rotate them.
- **One notification** at the end, and none when nothing is new. A finding is in a notification once, also while it waits for a scan; a check that keeps failing is notified when it starts failing.
- Paused and ignored projects are left out, and so is a repo you skip (`deploys nightly skip <owner/repo>`, or "Skip" in the app). GitHub repos only.
- Build, type and test errors (tsc, ESLint, the test suite) are not part of the nightly check: they need `npm install`, which runs code of the repo unattended. The bug scan runs them when it fixes something.

The state is saved after every repo, so a run that breaks off does not give Claude the same findings again; what it had not notified yet goes into the next notification. A fix scan that fails is tried once more the next night.

### Nightly full test: one cloud session per repo

The nightly check above does not run builds or tests. `deploys nightly-tests` (also `deploys nightly tests`) does, in the cloud: every night one Claude Code cloud session per repo checks out its branch, runs the project's own lint, typecheck, test and build (with Turborepo `turbo run lint typecheck test build`), fixes real failures at their cause and opens **one** pull request `nightly-fix/<date>`. A green branch gets no pull request. A failure that only comes from the cloud environment (a missing secret, the network) is named, not "fixed".

- **The same repos** as the nightly check (`deploys nightly list`): paused, ignored and skipped ones stay out.
- **Off per repo** until you switch it on: `deploys nightly-tests on <owner/repo>` (or `--all`), `off` the same way. `deploys nightly-tests` lists each repo with its time and its last send.
- **Spread over the night**: the times are spread evenly over 00:00-06:00, sorted by repo, so the sessions do not all start at once. `deploys nightly-tests window 01:00-05:00` changes the window; `sync` spreads them anew (also for repos that came in).
- **Always the account in use**: each repo is a daily task `nt-<repo>` of [`deploys tasks`](TASKS.md) with the block `nightly-full-test`. The local job of `deploys tasks schedule on` sends it at its time to the routine of the Claude account signed in **at that moment**, not to a cloud routine of a fixed account. After a switch of accounts the next night runs on the new one; a Mac that slept sends a missed time when it wakes (up to 6 hours late).
- Nothing is merged or deployed. `deploys nightly-tests prompt` shows the text each session gets.

### Weekly review of the week's changes

`deploys nightly review on [1-7]` (or "Claude reviews the week's changes" in the app, off by default) adds a review to the nightly run once a week (default Sunday; 1 is Monday). For each repo whose branch moved since its last review, Claude gets a bug scan told to read `git diff <last reviewed commit>..HEAD` and look only for bugs those changes brought in. The first time, the base is the last commit older than a week.

- Changed files are taken from the clone the nightly check fetched; lockfiles, docs and images do not count, and a week with nothing else changed starts no scan. No commit messages go into the prompt.
- It **shares the nightly limit** (`DEPLOYS_NIGHTLY_MAX_SCANS`, 2) with the fixes, fixes first. Reviews that do not fit wait for the next nights, so with many repos a review week takes several nights.
- The reviewed commit moves on only when the scan ran (a PR or "nothing to fix"). A refused scan waits; a failing one is tried twice, then waits for the next week. No repo is reviewed twice within five days.

```
deploys nightly schedule on [HH:MM] | off     the launchd job (log: ~/Library/Logs/DeployCenter-nightly.log)
deploys nightly fix on | off                  new findings to a Claude bug scan
deploys nightly backlog on | off              also what was there before, 15 per repo and night
deploys nightly limit <N> | off               scans one night may start
deploys nightly history [--limit N]           what the last runs did (90 are kept)
deploys nightly review on [1-7] | off         the weekly review of the week's changes
deploys nightly skip | unskip <owner/repo>
deploys nightly list                          the repos a run checks
deploys nightly run | start                   one run now (start: in the background)
deploys nightly status --json                 settings and the last run per repo (no finding text)
```

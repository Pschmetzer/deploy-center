# Pull request upkeep

When many Claude Code sessions work on the same repositories, their pull requests start to conflict with each other
and wait. `deploys prs` looks at every open pull request you wrote, in every repository, and keeps them free of merge
conflicts: it merges the base branch into a conflicting branch (with Claude Code when git cannot do it alone), lets
GitHub bring branches that are behind up to date, and merges the ones that are green. Both automatic parts are off
until you turn them on.

A shorter walk-through with examples: [Keep pull requests conflict-free, merge the green ones](https://deploycenter.app/guides/keep-pull-requests-free-of-conflicts-and-merged/).

## In the terminal

```bash
deploys prs                          # your open pull requests and what blocks each one
deploys prs --json                   # the same for scripts and the app: a conflicts array and a summary
deploys prs run --dry-run            # what one pass would do, without touching anything
deploys prs set autoResolve on       # resolve conflicts (off by default)
deploys prs set autoMerge on         # merge green pull requests (off by default)
deploys prs set readyDrafts on       # mark your drafts ready for review (off by default; see "draft" below)
deploys prs run --yes                # one pass now
deploys prs schedule on              # one pass every 5 minutes (launchd); the first only reports what it would do
deploys prs schedule off
deploys prs allow acme/web           # only these repos (empty: all of them)
deploys prs deny acme/legacy         # never these
deploys prs drop-check acme/web main ci/test --yes   # a required check that never runs (GitHub Actions off): out of the branch protection and the repo's rulesets; only by hand, the report names it ("deadChecks")
deploys prs set perRun 2             # caps: resolves per pass, per day (perDay), merges per pass (mergesPerRun); 0 = no cap
deploys prs set train off            # the merge train (on by default): several pull requests per base in one pass, main merged into each branch right before its merge (a merge commit, never a rebase or a force push); with ignoreChecks also merged right after a resolve. With autoResolve off it resolves no conflict. Without ignoreChecks a pushed branch in a repo with checks waits for them
deploys prs set cloudResolve on      # what fails here goes to a Claude routine (off by default; see below)
deploys prs-usage [--days 7] [--json] # Claude runs and tokens of the conflict fixes per repo (JSON: also the cost the CLI names)
```

One GraphQL search, `is:pr is:open author:@me`, covers every repository, so nothing has to be set up first. It reads
every page; past GitHub's 1000 search results it splits the search by creation time until each part fits, so every
open pull request is seen. Each
one gets the risk light of a deploy (migrations red; lockfiles, env files, build config and size yellow), from the
files it changes alone: `risk` in `--json`, shown in the list when not green. The
settings are in `~/.config/deploys/prs.json`, what the passes did in `prs-state.json` next to it and in the journal.

## What a pass does

Ready pull requests are merged first. While conflicts are resolved (minutes each), the list is read again between two of
them, and what became ready meanwhile is merged right away. After 2 hours a pass starts no further conflict, so the local
checks of repos without CI still run; a pass cut off by its time limit keeps what it did as the last run.

| State | Means | What happens |
| --- | --- | --- |
| conflict | GitHub says `CONFLICTING` | The head branch is checked out in a temporary worktree of a cached clone and the base is merged into it. When git stops with conflicts, a headless `claude -p` resolves them there, keeping the intent of both sides, and runs the repo's checks. A normal merge commit is pushed only when no conflict marker is left and Claude ends with `RESULT: PASS`. |
| behind | the repo wants branches up to date | GitHub merges the base into the branch (`update-branch` with the expected head SHA). |
| ready | not a draft, `MERGEABLE`, `CLEAN`, checks green, no changes requested | `gh pr merge --merge --match-head-commit <sha>` (squash when the repo allows only that). |
| queued | the repo has a local check (no CI) | Checked on this Mac, then merged. See "Repos without CI" below. |
| unknown | GitHub has not computed mergeability yet | Nothing. This is normal on a first read; the next pass reads it again. Never notified. |
| draft | a draft, or any `rescue/` branch | Nothing. With `set readyDrafts on` (off by default) `prs run` marks a draft as ready for review (`gh pr ready`); later passes check and merge it like the rest. Left as drafts: `rescue/` branches and branches a busy Claude Code session on this Mac is on. |
| red, pending, changes, blocked | | Nothing. |

Rules that always hold:

- Never a rebase, never a force push, never `gh pr merge --admin`, never a merge with red or missing checks
  (`set mergeWithoutChecks on` allows a repo without any checks).
- One attempt per `repo#pr:headOid`. A new push to the branch is a new attempt.
- A stacked pull request whose base branch was merged while it was open is not merged (its code would never reach the
  default branch): it shows as blocked until you change its base. `develop`, `release/*` and other long-lived branches
  do not count. Stacks into a base that is still open merge as usual.
- A pull request that a pass just pushed to is not merged in the same pass; its checks have to run first. At most one
  merge per repo and base per pass, because the base moved and what GitHub said about the others is old.
- A branch that a busy Claude Code session on this Mac has checked out is skipped, so the pass never races that
  session's pushes. The sessions come from `~/.claude/sessions/*.json` and `claude agents --json` (folder, branch, busy).
- Pull requests from forks are skipped.
- One pass at a time: the lock `locks/prs` in the config folder holds the pid of its pass (lib/x-joblock.sh). A lock
  left by a pass that was killed hard is free as soon as that pid is gone, so a crash no longer blocks every later pass.
- When `deploys perf` says memory or swap is tight, the pass is skipped and the next one tries again.
- Claude runs with the CLI's own login (`claude login`), not an API key, with `--restricted`: the repo's own Claude
  settings and MCP servers are ignored, and the environment variables of this Mac that are not needed are removed.
- In a normal pass, merging is all it does. Auto-deploy stays as it is, and so does a host that deploys on every merge to main. The speed mode below also deploys after each round, but only if you switch that on.

## Several Claude accounts

Deploy Center's own Claude calls (conflicts, fixes of a red pull request, the limit probe) run with the CLI's login. When
one account reaches its weekly limit, save others and pick the one to use:

```bash
deploys prs claude accounts [--json]   # the saved accounts: name, email, plan, weekly use when known, which is in use
deploys prs claude add work            # a new account folder; opens Terminal to sign in to it once (claude auth login)
deploys prs claude use work            # Deploy Center uses it from now on; `use default` goes back to the CLI's own login
deploys prs claude login work          # sign in to that folder again
deploys prs claude remove work         # sign that folder out and delete it
```

Each account is its own CLI folder under `claude-profiles/` in the config folder, signed in once and kept; `deploys`
sets `CLAUDE_CONFIG_DIR` to the one in use (`claude.json`, `active`). Nothing switches by itself: you pick. The Claude
app keeps its own account. `DEPLOYS_KEEP_CLAUDE_CONFIG=1` leaves a `CLAUDE_CONFIG_DIR` you set yourself untouched.

## Conflicts this Mac cannot resolve: a Claude routine

Some conflicts fail here: git stops without conflicts ("git merge failed without conflicts"), Claude leaves conflict
markers, gives no answer, is at its limit, or the checks fail. `deploys prs set cloudResolve on` (off by default; in the
app: Settings > Pull requests, "Hand conflicts this Mac cannot resolve to a Claude routine") hands such a pull request to
a Claude Code routine in the cloud, the same kind autofix uses but with a prompt of its own:

```bash
deploys prs cloud prompt               # the routine's prompt: paste it into a new routine on claude.ai
pbpaste | deploys prs cloud set-token  # its API trigger token, into the keychain (DEPLOYS_PRS_ROUTINE_TOKEN wins)
deploys prs cloud routine trig_XXXX    # its id
deploys prs set cloudResolve on
deploys prs cloud status [--json]      # what is set up, the newest hand-overs
```

The routine needs the repos attached and pushes to any branch allowed (not only `claude/`). It gets the repo, number,
base, head branch and head commit and why it failed here, merges the base into the branch (a merge, never a rebase),
resolves the conflicts, runs the fast checks and pushes with a normal push. It never opens, closes or merges a pull
request; the next pass sees the new head and merges it as usual. Pull requests that failed before the switch was on are
handed over too. One hand-over per `repo#pr:headOid`; when the head has not moved after 90 minutes it goes out again, as
often as it takes (no cap). With `cloudResolve` on and `autoResolve` off, conflicts go straight to the routine and nothing
runs on this Mac.

## Resolved conflicts: a preview build first

`deploys prs set cloudTypecheck on|off` (on by default). A pull request whose conflict was resolved (by Claude on this
Mac or by the routine) is not merged at once: first a Vercel preview build of its head, for every Vercel project built
from the repo. It is started by plain commands (no Claude session, no local type check, no GitHub Actions) and costs
build minutes. Green: merged as usual. Red: the build error goes to the Claude routine (`cloudResolve`; asked again every
90 minutes while the head has not moved), else Claude on this Mac fixes it on the branch (`autoResolve`), and the new head
is built again. A routine that cannot start counts as no routine: the local fix runs, and without one the pull request
waits. Nothing is pushed while `claude agents` gives no answer. Merged as before when there is no Vercel project, the build cannot be started or is canceled, there is no
result after 2 hours, the project's main is red already, or neither way to fix it is on. Clean merges and repos with a
local check are not built. A routine you set up earlier keeps its old prompt: paste `deploys prs cloud prompt` again.

## Speed mode (a backlog)

A shorter walk-through: [Clear a backlog of hundreds of pull requests](https://deploycenter.app/guides/clear-a-backlog-of-hundreds-of-pull-requests/).

`deploys speed on` (or the bolt in the main window's header) is for a backlog of hundreds of pull requests. It is off by
default. While it is on, launchd runs rounds without a pause instead of one pass every 5 minutes: GitHub is read once, and
every repo with work gets its own worker (`prs run` for that repo, with its own lock `locks/prs.<owner>__<name>`), as many
at once as the Mac has CPU cores (`speed set workers <n>`). A repo with many conflicts gets several workers that share its pull requests
(`DEPLOYS_PRS_SHARD`). The round holds the global lock, so the normal pass waits.
Workers have no caps and may merge several pull requests into the same base; a failed merge is tried again in the next
round. What `prs set autoMerge|autoResolve` allows still decides what a worker may do at all.

After a round that merged something, autofix hands failed builds over without caps (`speed set autofix off`). Going
live stays with you: only with `speed set deploy on` (off by default) does `deploy-changed --yes --skip-failed` put
everything changed live. A round waits only while memory or swap is tight, so the Mac does not hang; a high CPU load
never stops merging.

`deploys speed auto on --threshold 50` turns it on by itself when at least 50 pull requests can be merged or brought up to
date, and off again below half of that; `deploys speed status` says why it is on and shows merges per minute, deploys and
the load. `deploys speed off` removes the launchd job `app.deploycenter.speed` (a job of that name written by hand is
replaced by `speed on` and removed by `speed off`).

### The load guard: step back before the Mac runs out of memory

`deploys speed set loadguard on` (off by default; in the app: "Step back when the Mac is overloaded" under Speed mode;
`deploys jobs loadguard on|off`) asks `deploys perf` before each speed round and each normal pass. While perf says RED
(say a load of 138 on 14 cores) or memory is getting tight (pressure at warn, swapping out, little swap left), Deploy
Center steps back before RAM and swap run out:

- the speed mode runs a quarter of its workers (at least one), and no longer waits for the load alone: what is left for
  this Mac is light (merges and GitHub's branch updates); tight memory or swap still stops a round
- conflicts leave this Mac: to the Claude routine when `deploys prs set cloudResolve on` is set up (see above), else they
  wait without counting as an attempt; local checks of repos without CI wait

Full power comes back once perf says GREEN and memory is not tight, at the earliest 5 minutes after stepping back. One
notification each way; `deploys speed status` shows `load guard: STEPPED BACK (…)` and `--json` has `loadGuard`
{on, throttled, since, level, reasons}. The state is in `loadguard-state.json`.

When the speed mode only waits because the load is high (many Claude Code sessions at once), `deploys speed focus on --yes`
(in the app: "Clear the Mac for the speed mode" in Settings or the menu) makes room. It asks the speed job, not the
command itself, to quit the Claude app (busy sessions get up to 3 minutes to finish their turn; transcripts and files stay)
and to end Claude Code sessions in a terminal (`claude --resume <id>` continues them; `focus status` lists the commands).
Once the backlog is 0, or two rounds in a row that the brake did not hold brought nothing, it opens the apps again and
turns speed off if focus turned it on. It does the same, and names the error, after 30 minutes in which GitHub
could not be read (for example `gh` signed out). `focus off` does that at once; `focus apps Claude,OtherApp` names more apps to quit.

## Repos without CI

For a repo that runs no CI (GitHub Actions turned off to save money), this Mac does the check:

```bash
deploys prs check acme/web "npm run typecheck && npm run build" --install "npm ci"   # --batch <1-200>, default 50
deploys prs check acme/web off
```

Its pull requests are then `queued`, whatever their (missing or failed) checks say. A pass takes up to `--batch` of
them (50 by default, at most 200), oldest first, per base branch: each base is its own group, so a feature branch that
fails holds only the pull requests stacked on it, not those against `main`. It merges them one after another onto the
newest base in a clone kept in `~/.config/deploys/prscheck/` (`node_modules` and build caches stay, `--install` runs
only when a lockfile changed) and runs the command once: one build for the whole group. When it passes, each gets the
commit status `deploy-center/verify` = success and is merged, in that order, as long as the base has not moved. When it
fails, the group is bisected to the first pull request that turns it red, in about log2(n) more builds (six for 50),
not one build each. A red result is run once more (a flaky test blames nobody). Those before it are merged; that one gets `failure` and stays open, and a new push is a new try.
Passing alone is not enough: a pull request that merges without a conflict can still break the build together with
the others, and checking them together on the newest base is what catches it.

When the base alone already fails, no pull request is blamed. Then each waiting pull request against it is tried alone
as a fix, three per pass and once per base commit: Deploy Center's own fix first, then the newest, wherever it is in
the queue, so one opened after the base broke is tried in the next pass. While the base stays red at the same commit,
no group is built again. When none fixes the default branch, Claude makes a fix pull request for it (not for a
feature branch, which is its author's to fix).

`deploys prs check auto` lists what it would set up; `deploys prs check auto --yes` does it, for every repo pushed to
in the last 30 days (yours, and your organisations' whoever pushed) or with your open pull requests (not drafts), reading the command from the repo: `package.json` scripts (typecheck, lint, test, build), `Package.swift`,
a `Makefile` with `test`, or Python tests. A repo with nothing to run is merged once it merges cleanly. It also adds the
ruleset below where GitHub allows it; `deploys prs check <owner/name> off` removes that ruleset again.

A pull request the check fails is never closed and never force-pushed. Claude on this Mac merges the base into its
branch, fixes what the check found and pushes a normal commit; the next pass checks it again. When that does not work
it is tried again once the base or the branch moves, at most three times a day per pull request.

The command runs the pull request's code, so it gets the environment Claude gets: no tokens or API keys of your shell
(a test that needs one reads it from a file of its own). What the Mac's keychain gives any program stays reachable. Git
in the kept clone runs no hooks of the repo.

The statuses API is free. To keep sessions and people from merging around the check, require the status
`deploy-center/verify` on the base branch (Settings > Rules > Rulesets, "Require status checks to pass", without
"up to date"). It needs `set autoMerge on` and the schedule, and it pauses with the load brake like the rest.

## Double work: `deploys overlap`

Many Claude Code sessions in one repo sometimes do the same task twice. `deploys overlap` compares what is open and
names each pair that may be the same work:

```bash
deploys overlap                      # pairs per repo: shared files, similar titles
deploys overlap --json               # {items, byKind, pairs: [{repo, a, b, files, sharedFiles, similarity, why}], errors}
deploys overlap --similar 0.7        # titles must be more alike (0 to 1, default 0.5)
deploys overlap --hours 24           # session branches with a commit in the last 24 hours (default 72)
deploys overlap --notify             # tell each new pair once: Mac notice, DEPLOYS_NOTIFY_CMD, the push webhook
```

It compares, per repo: your open pull requests (the first 100 files of each), branches under the prefix of
`deploys sessions` (`claude/`) in its watched repos that have no open pull request (their files against the default
branch, 30 a repo at most), and the Claude Code sessions running on this Mac (`deploys local-sessions`: the files
changed in their folder and their title). Two of them overlap when they share a file or when their titles are alike:
the words of three letters or more without common ones such as "fix" or "update", as a Jaccard index of at least
`--similar` and two words in common. A local session on the branch of a pull request is that pull request's work and is
not compared with it. `deploys conflicts` is the narrower view: only pull requests, only files, with a merge order.

`--notify` keeps what it told in `overlap-state.json` in the config folder; a pair that goes away is dropped, so it is
told again when it comes back. The push webhook of `deploys notify` is the way to your phone. To look every 30 minutes,
switch on the template in [examples/scheduled/](../examples/scheduled/README.md) (`overlap-watch.sh`, off by default).
The Mac app shows the pairs in Settings → Claude, "Double work", after a click on "Check".

Only a display and a notice: nothing is held back, closed, merged or stopped. The test (`tests/x/overlap.sh`) runs on a
made-up `gh` and reads the local sessions from a JSON file named in `DEPLOYS_OVERLAP_LOCAL` (only with `DEPLOYS_TESTING=1`).

## Why does my pull request not merge?

`deploys prs` shows the state of each one, and `deploys prs run --yes` ends with a "skipped" line and the reason for
every one it left alone.

| It says | Why | What to do |
| --- | --- | --- |
| autoResolve is off, autoMerge is off | that part is not turned on | `deploys prs set autoResolve on`, `set autoMerge on` |
| the branch is in a fork | pull requests from forks are never touched | merge it on GitHub |
| a Claude Code session on this Mac is working on this branch | a push would race the session | wait until it is idle |
| tried once at this commit | one conflict attempt per commit; a merge or an update is tried again after 6 hours | push a new commit, or resolve it yourself |
| cap of … per pass, per day, merges per pass reached | the caps | the next pass, or `set perRun`, `perDay`, `mergesPerRun` |
| the Mac is busy | memory or swap is tight | nothing: the next pass tries again |
| Claude is not available | signed out or at the usage limit | `deploys prs claude use <name>` with another saved account, or `claude auth login` |
| another pull request was merged into … in this pass | one merge per base and pass (with `set train off` or no answer from `claude agents`) | the next pass, or `set train on` |
| a review is required | a rule on GitHub | approve it |
| the repo allows neither merge commits nor squash | repository settings | allow one of the two |
| red: checks failed | CI failed, also a `deploy-center/verify` failure left from before `check off` | push a new commit |
| not merged: gh pr merge: … | GitHub refused the merge | fix what it names (rule, merge queue); tried again after a new push or the time it names |
| does not merge onto … here | a conflict GitHub has not reported yet | the next pass resolves it |
| … moved during the check | the base changed while the check ran | the next pass |
| failed the check | the check is red with this pull request | read `~/.config/deploys/prscheck/<repo>.log`; Claude tries a fix |
| fixed … times today without success | the fix limit | fix it yourself, or wait until tomorrow |
| already tried at this commit on this base | a fix was tried for exactly this state | push, or wait for the base to move |
| … itself fails the check | the base failed twice in a row, no pull request is blamed | merge a fix; Claude makes one for the default branch |
| … the fix is kept in … | Claude's fix could not be committed | commit it yourself in that folder, then remove the folder |
| GitHub rejects a direct push to the base | the ruleset "Deploy Center check" has no bypass | open a pull request, or `deploys prs check <owner/name> off` |

## How long things wait

| What | How long |
| --- | --- |
| A scheduled pass | every 5 minutes |
| A conflict attempt | once per commit of the branch; a failed clone or fetch does not count |
| A failed merge or branch update (no local check) | 6 hours |
| A refused merge after the local check | 6 hours (`DEPLOYS_PRSCHECK_MERGE_RETRY`); 15 minutes while another required check runs |
| Claude's fixes of a red pull request or base | 3 a day (`DEPLOYS_PRSCHECK_FIXES`), one per commit and base |
| Caps | `perRun` 2 and `perDay` 8 conflict attempts and updates, `mergesPerRun` 10 |

## In the app

The menu shows one line such as "PRs: 2 conflicts, 1 resolving, 3 merged today" and a "Resolve and merge now" item.
A notification goes out once per `repo#pr:headOid` for a conflict and once for each merge or failure. Settings > Deploy
has the toggles for resolving, merging and the 5-minute schedule.

**Review Inbox** lists the open pull requests that need you: your review is asked, changes were requested, someone wrote
since you last looked, or there is a conflict. Open it with "Review inbox …" in the pull request menu or search for
"Review Inbox" in the command palette (⌘K). It reads GitHub only when the window opens and on Reload. "Open" shows the
pull request, "Mark as read" clears it, "To a session …" hands it to a Claude session you pick. It merges nothing.

**Speed Mode Live** shows the running speed mode (see above): what it collects and merges right now. Open it with ⌘K or
with the "Collect" tile in the control room. Its switches act for real: switched on, speed mode merges in parallel
rounds, and if "Deploy after each round" is on, it deploys. "Clear the Mac for the speed mode" asks first, then quits
the Claude app and all Claude Code sessions on this Mac.

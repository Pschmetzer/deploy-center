# Repo upkeep

When Claude Code sessions work in worktrees or in the cloud and merge through pull requests, the main checkout of a
project stays on the branch it was last on. A few days later it is hundreds of commits behind `origin/main`, old
branches pile up, and so do worktrees nobody uses. `deploys repos` brings those checkouts back on top of origin,
and only where that cannot lose anything.

A shorter walk-through with examples: [Keep checkouts on origin/main, rescue left-behind work](https://deploycenter.app/guides/keep-checkouts-on-origin-main-and-rescue-left-behind-work/).

German: [REPOS.de.md](REPOS.de.md)

## In the terminal

```bash
deploys repos status            # fetch, then what each checkout is and what a sync would do; nothing changes
deploys repos sync --yes        # do it (without --yes: the same report as status)
deploys repos status --only needs-hand   # show one state only (also --name <repo>: that checkout only)
deploys repos unpushed          # branches, stashes, detached checkouts on no remote and not merged
deploys repos last --json       # the last result, without git or network (the app and the MCP server read it)
deploys repos schedule on       # every 30 minutes and at login, at low priority (a LaunchAgent)
deploys repos schedule off
```

## What happens to a checkout

After `git fetch origin` (old remote branches are pruned once `sync` has decided, so a branch deleted on origin is still recognised as fully pushed):

| The checkout | What happens |
| --- | --- |
| no changes, on `main` and behind | `git merge --ff-only origin/main` (never a merge commit) |
| no changes, on a branch that is merged | back to `main`, fast-forward, the branch is deleted |
| no changes, its branch gone on origin and every commit of it was pushed | back to `main`, fast-forward; the branch stays |
| no changes, a new branch without a commit yet | left as it is, also when `main` has moved on |
| no changes, a branch with commits of its own | reported (how far ahead and behind); nothing changes |
| uncommitted changes, untracked files, a conflict, a merge, rebase or cherry-pick running | **never touched**, shown as "needs you" |
| local `main` with commits that are not on origin | not switched to, shown as "needs you" |

A branch counts as merged when its commits are in `origin/main`, when merging it there would change nothing (a squash
merge), or when `gh` shows a merged pull request whose head is exactly this commit. The deleted branch's commit is in
the result and the journal: `git branch <name> <commit>` brings it back.

It also leaves a checkout alone when the fetch failed, when it was used in the last hour or a process or Claude session has its
folder in it (worktrees under `.claude/worktrees` do not count; the switch waits for a later run), and when the update would overwrite an ignored file such as a local `.env` that the new commit tracks. Git hooks
are off for these steps, so a background run never starts `npm install`.

Linked worktrees: `git worktree prune`, then a worktree with no changes, unused for a day, with no process inside and
whose branch is merged is removed with `git worktree remove` (no `--force`) and its branch deleted. Worktrees under
`.claude/worktrees` are left to the Claude app. `deploys clean` frees the disk space of old worktrees separately.

## Which repos

`repos.json` in the config folder (optional):

```json
{"roots": ["~/Code"], "repos": ["~/other/project"], "skip": ["some-repo", "archive-*"], "depth": 2}
```

Without it the `roots` of `clean.json`, without that `~/Documents/Claude`. A repo is a folder directly under a root with
a `.git` folder; a linked worktree belongs to its main checkout.
`"depth": 2` (up to 4) also looks one folder further down (`~/Code/org/repo`); `skip` takes names, paths and patterns.

## Left-behind work and its rescue

```bash
deploys repos stranded [--json]          # folders with uncommitted changes or commits on no remote (read-only)
deploys repos stranded --cached --json   # the last result, no git
deploys repos rescue <folder>            # what a rescue would do
deploys repos rescue <folder> --yes      # do it: a new branch rescue/<folder>-<time> and a draft pull request
```

A session archived by mistake, or one that stopped, can leave work in its worktree that nobody committed or pushed.
`stranded` looks at every work tree of the repos above, the ones under `.claude/worktrees` too, and lists those with
uncommitted changes (untracked files count, ignored ones do not) or commits that are on no remote. It leaves out a
folder a live Claude Code process works in and one changed within the last hour. First come folders whose desktop
session is archived, then folders with no known session, then the rest; within each, the oldest first. It does not
fetch and skips the scan while the Mac is overloaded (`deploys perf`). The result goes to `stranded-last.json`.

`rescue` never touches the folder: no checkout, no commit on its branch, not even its index. The commit is built in a
temporary index on top of the folder's HEAD and pushed as a new branch, never forced; then `gh pr create --draft`.
Commits that are only unpushed are pushed as they are. It refuses, and names the files, when the changes hold a
secret-like file (`.env`, `*.pem`, `*.key`, `id_rsa`, `credentials`, `.npmrc` ...), something that looks like a token
or private key, a file over 5 MB, more than 300 files (usually build output that is not ignored) or a nested repository.
It says when the repo is public, because pushing there publishes the work. The same changes twice are rescued once.
Each rescue is in the journal.

Limits: `DEPLOYS_STRANDED_MAX_FILES` (300), `DEPLOYS_STRANDED_MAX_KB` (5120) and `DEPLOYS_STRANDED_RECENT_MIN` (60,
the minutes a folder must be untouched). With `--json` a refusal is an answer (exit 0, `"state": "refused"`, the files
in `problems`); without it the exit code is 1. Tests (`tests/stranded-tests.sh`) use `DEPLOYS_STRANDED_NOW` (the
clock), `DEPLOYS_STRANDED_NO_PERF=1` (no load check) and `DEPLOYS_STRANDED_NO_AGENTS=1` (no `claude agents`), temporary repos with a local bare origin and stubs for `gh` and `claude`.

### Automatically

```bash
deploys repos rescue --auto              # what an automatic run would rescue (pushes nothing)
deploys repos rescue --auto --yes        # do it (only after the opt-in below)
deploys repos rescue schedule on         # the opt-in: every hour, a LaunchAgent; `off` and `status` too
```

The automatic mode takes the folders `stranded` lists and rescues, without asking, only those whose desktop session is
archived or that were not touched for 24 hours. Every refusal above stays, and it adds its own: never a folder a running
Claude Code session works in (the session files and `claude agents --json`), never a public repo or one whose
visibility `gh` cannot tell (pushing there publishes the work: rescue those by hand, or set `"public": true`), at most
3 rescues per run and 10 per day. Right before each push it asks again which sessions run and whether the repo is still private; when `claude agents --json` gives no answer, the run (and the daily cleanup) does nothing. A refusal is journaled once, not every hour; each run ends with one summary line in
the journal and its result in `rescue-last.json`. Settings, all optional, in `rescue.json` in the config folder:
`{"auto":true,"perRun":3,"perDay":10,"idleHours":24,"public":false}` (`schedule on` sets `auto`, `off` clears it).
Without `"auto": true`, `--auto --yes` does nothing.

In the menu bar, "Left-behind work: N folders" lists them (scanned once an hour, "Check now" for a fresh look). A click
on one shows what would be pushed and asks; only then it pushes and opens the draft pull request. A folder from an
archived session that is new in the list gets a notification; the first scan is silent.

## The daily cleanup

```bash
deploys repos clean                  # what would go and how much space it frees; nothing changes
deploys repos clean --yes            # do it
deploys repos clean schedule on      # daily at 04:00; off, status
```

`repos sync` leaves the worktrees under `.claude/worktrees` alone, and branches pile up. Once a week `repos clean`:

- runs the automatic rescue first (when it is on), so left-behind work is in a draft pull request before anything goes;
- removes a linked worktree (`git worktree remove`, no `--force`) whose branch is merged into `origin/main` or gone on
  origin, when it has no uncommitted change, no commit that is on no remote, no merge or rebase running, no lock, no
  process inside, no running Claude session (session files and `claude agents --json`), no open desktop session (an
  archived one is fine), and was not touched for a day;
- deletes local branches merged into `origin/main` (squash merges too) that no worktree has checked out; a branch that
  is only gone on origin stays;
- leaves a branch without a commit of its own, and its worktree: it was only just made, not finished (the worktree of
  an archived desktop session does go);
- runs `git worktree prune`.

A folder with changes is never removed, rescued or not. Every removal goes to the journal, deleted branches with one
line per repo; their names and commits are in `repos-clean-branches.log` (`git branch <name> <commit>` brings one back); the result goes to `repos-clean-last.json`. It shares
its lock with `repos sync`. `deploys clean` stays what it was: build output in old worktrees, when the disk is full.

## In the app and for Claude

Deploy menu → **Repo Upkeep …**: each checkout with its branch and how far behind it is, the ones that need you on top,
a **Sync now** button and the schedule switch. The MCP tool `deploys_repos` returns the last result (read-only);
`refresh: true` runs `deploys repos status` first.

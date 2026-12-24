# Session counter

Twenty or thirty Claude Code sessions at once are fine. What is not: ten tasks started at the same moment as ten
sessions, when one to three sessions working them one after another would do, or the same task running twice.
`deploys local-sessions` counts the sessions on this Mac, finds tasks that were started together on one repo and should have
been bundled, flags twins and idle sessions, and lists the extras so you can close them. It never closes a session by
itself.

German: [LOCAL-SESSIONS.de.md](LOCAL-SESSIONS.de.md)

## In the terminal

```bash
deploys local-sessions                 # every session: pid, idle time, CPU, RAM, state, title and folder; twins, idle ones, the hint
deploys local-sessions --json          # the same for scripts, the app and the MCP server (deploys_local_sessions)
deploys local-sessions stop 4242       # what ending that session would do
deploys local-sessions stop 4242 --yes # end it (SIGTERM); its transcript file stays, the Claude app may show it as stopped
```

What is flagged:

| Flag | Means |
| --- | --- |
| started together | More than `bundle-to` (default 3) sessions on one repository, each created within `burst-min` (default 10) minutes of the one before (its worktrees count as the repository). The ones beyond the first three are marked "close": those tasks belong in the first sessions. |
| twice | Two sessions with the same title (case, spaces and punctuation ignored): most likely the same task started twice. |
| same folder | Two sessions working in one folder (the same worktree): they may overwrite each other. Different worktrees of one repository are fine. |
| idle | No activity for longer than `idle-min` (default 60 minutes), and neither busy nor above 20 % CPU. |

The count turns yellow only near a limit: at `max-local` (default 30). The app's own session limit cannot be read on the
Mac, so this is a setting. With tasks started together, a twin or a yellow count, the hint is "bundle tasks". When a
task was created comes from the first time stamp of its transcript, not from the process start: after the desktop app
restarted all its sessions at once they are not "started together".

## Thresholds

```bash
deploys local-sessions set max-local 30   # yellow from this many sessions on this Mac
deploys local-sessions set max-cloud 30   # kept for a cloud count, see "Cloud sessions"
deploys local-sessions set bundle-to 3    # how many sessions tasks started together may use
deploys local-sessions set burst-min 10   # "together": each created within this many minutes of the one before, on one repository
deploys local-sessions set idle-min 60    # idle after this many minutes without activity
```

They are stored in `~/.config/deploys/local-sessions.json`.

## In the menu bar

The menu shows a line "Claude Code: 24 on this Mac" (cloud sessions have their own line, see below) with a green or yellow dot. Below it a "Bundle
tasks" menu names each group started together ("shop: 6 started within 4 min – 3 at most") and lists the extras, then
the twins, the sessions in one folder and the idle ones; a click on one asks first and then ends it. Nothing is ended without that click. Off with Settings → General → "Show the Claude Code session count".

## For Claude Code

The MCP server has a read-only tool `deploys_local_sessions` with the same JSON, so a session can check the count before
it starts new ones. It cannot end a session.

## Codex CLI and Gemini CLI

`deploys local-sessions` also lists running Codex CLI and Gemini CLI sessions, with folder, branch and age (`others` in
the JSON). Read-only: it reads the process list and each process's working folder, never those tools' files, so no
conversation or sign-in; the command line is not printed. The Codex desktop app's server and MCP servers are not listed.
They do not count towards the thresholds.

## Where the figures come from

All read-only:

- `~/.claude/sessions/<pid>.json`: one small file per running Claude Code process (CLI and desktop app) with its
  session id, folder, title and state. Only the `.json` files are read, never the files next to them.
- `ps`: whether the pid is alive and a Claude process, and that it started before the session (so a pid that was
  reused by another process is not counted); CPU and RAM of the session and everything it started.
- `~/.claude/projects/*/<session id>.jsonl`: the transcript; its modification time is the last activity, its first
  time stamp when the task was created. Without a transcript the process start counts for both.

## Cloud sessions

For cloud sessions as GitHub sees them (merged, waiting, stuck) there is `deploys sessions` and the Cloud Sessions
window. This counter covers the Mac. The number of cloud sessions running right now cannot be read on the Mac, so the
JSON says `"cloud": {"count": null, "status": "unknown"}`. What was checked:

- `claude --help` and `claude agents --json --all`: the CLI lists local and background sessions on this Mac; nothing
  in it marks or lists cloud sessions.
- `~/.claude/sessions/`: local processes only.
- The desktop app's own session files under `~/Library/Application Support/Claude/claude-code-sessions/`: a local
  session records the ids of the cloud sessions it started, but not whether they still run, and has no time stamp
  for them, so most of those ids belong to finished sessions. Cloud sessions started on the web or on the phone are
  not recorded on this Mac at all. Its "bridge" ids are Remote Control connections, not cloud sessions.
- The desktop app's session list as a Claude session sees it: only sessions of this Mac.
- The app's browser storage (IndexedDB, Local Storage) was not read: private and changes with every app version.
- GitHub (`deploys sessions`): the branches and pull requests cloud sessions push in the watched repositories. A good
  view of what finished or waits, but it sees only watched repositories and only sessions that pushed, so it is no
  count of running sessions either.

Counting any of these as "running" would be a guess, so the tool does not do it. The `max-cloud` threshold is kept
for the day a reliable source exists.

### Cloud sessions seen from GitHub: only in the cloud, orphaned

`deploys sessions` derives the cloud sessions from the `claude/` branches and pull requests of the watched
repositories, so it also shows sessions this Mac never ran. Each row carries:

- `lastActivity`: the newest of its last commit, the pull request's last change and its merge or close.
- `local`: `true` when a Claude Code session on this Mac (`deploys local-sessions`) has that branch checked out.
  The others are sessions only in the cloud; `summary.cloudOnly` counts the running ones (open, waiting, stuck,
  pushed), and the text says "N running only in the cloud". Rows of this Mac end with "(on this Mac)".
- state `orphaned`: a branch that never had a pull request (GitHub counts open, merged and closed ones) and has no
  commit for `orphan` hours (24; `deploys sessions set orphan <h>`). Usually a session that ended without opening one,
  or that died. Orphaned branches are listed also when they are older than the window (the newest 50 a repo), and
  `summary.orphaned` counts them. The Cloud Sessions window shows them with a purple badge, tells about each once when
  "Notify me" is on, and offers the follow-up to copy. Nothing is deleted: removing the branch is yours.

`deploys overlap` and `deploys claude-quality` read the same repositories.

## Which sessions could run in the cloud

```bash
deploys cloud-fit [--json]    # the local sessions that need nothing of this Mac, and why the others stay
```

A local session needs this Mac when its repo has an Xcode project or workspace or a `Package.swift`, a local database
(a compose file with a `postgres`, `mysql`, `mariadb`, `mongo`, `redis`, ... image, `supabase/config.toml`, or a
database URL to `localhost`, `127.0.0.1`, `host.docker.internal` or `*.orb.local` in `.env`, `.env.local` or
`.env.development`; the line is only matched, never printed), when a simulator, `xcodebuild`, `xcrun`, a database
server, `docker` or OrbStack runs under the session, or when the repo has no GitHub remote (a cloud session clones from
GitHub). Every other session is a cloud fit: its task can go to a cloud session (Claude Code on the web) and the
local one can close, which gives the Mac back its memory (the MB are those of the session and what runs under it).
`perf status` and `deploys morning` show the count as a hint. Read-only: nothing is moved or ended.

## Desktop sessions across accounts

`deploys desktop-sessions [--json]` looks at the Code sessions of the Claude desktop app, for every account signed in
on this Mac, and shows per account how many are open, done but still open, waiting on you and running, with the list.
It is read-only: it archives and ends nothing.

Done is judged conservatively. A session counts as done only when:

- it has at least one pull request and every one is merged or closed,
- it is not running: a live Claude Code process for it (`~/.claude/sessions/*.json`, matched by `hostSessionId` or
  the CLI session id, with a pid that is still alive) or `claude agents --json` does not say `busy`,
- nobody is asked: `interruptedAwaitingPerson` is unset, the summary has no `needs_action` and the process is not
  `waiting`,
- its summary is not `review_ready` or `blocked`.

A process that is alive but idle does not keep a session from being done (the app keeps processes of open sessions
around). A completed session without a pull request is only shown as idle after `idleHours` (default 4; set it in
`desktop-sessions.json` or per call with `--idle-hours N`).

### Ending finished sessions (with your yes)

The Claude app's own auto-archive is not reliable when you switch accounts, so Deploy Center looks at the files of
every account on this Mac. A session is a **candidate** when it has been idle for `idleHours` (4 by default, the later
of its last activity and its transcript) and it is either done (every pull request merged or closed) or has no pull
request and no live process. It is never a candidate while it is running, waiting on you, pinned (if the file says so),
holding an open pull request, stopped (limit, error, cut off) or showing a tool call without its result.

- `deploys desktop-sessions [--json] [--idle-hours N]` lists them (`candidates` in the JSON: account label, title,
  folder, pull requests, last activity, pid).
- MCP: `deploys_desktop_sessions` lists them, read-only. `deploys_desktop_close` (with `DEPLOYS_MCP_SESSION_CONTROL=1`)
  ends them after the server itself asked the human.
- `deploys desktop-sessions close [--idle-hours N] [--yes]` ends the process of each candidate that still runs (SIGTERM,
  after checking again that the pid is still that session's process). Without `--yes` it only lists. The menu has
  "End finished sessions" and asks first.

The threshold is also a stepper (1 to 48 hours) in Settings; it reads and writes `idleHours` in `desktop-sessions.json`, so the CLI, the MCP server and the menu use the same value and the other keys (`labels`, `stoppedMin`) stay.

Ending only stops the process, which frees memory. It never writes the app's JSON and never sets `isArchived`:
archiving is not done by ending. There is no timer, LaunchAgent or loop; nothing runs unless you
(or a client you confirmed) ask.

#### Archiving (a queue, then the Claude app)

Deploy Center does not write the Claude app's files. The capsule "Claude: N done" in the main window
(and `deploys desktop-sessions archive <local_id…>|--finished`, MCP `deploys_desktop_archive`) only writes a queue,
`archive-queue.json` in the config folder, and only for finished sessions (all pull requests merged or closed; never
running, waiting, pinned, stopped or with an open pull request). `deploys desktop-sessions archive --prompt` prints the
prompt (ids only, at most 20) that archives the queued sessions of the signed-in account with the Claude app's own
tool; the capsule opens it as a new Claude draft (`claude://code/new?q=…`), you send it, and Claude asks you before it
archives. Sessions of an account that is not signed in stay queued. `archive --status` shows each entry as pending or
archived (read from the session's own file, read-only). Undo: Claude's Archived list → Restore. Deploy Center has no
timer for any of this.

Where it reads: `~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_*.json`, one file
per desktop session (title, folder, branch, pull requests, last activity, archived or not). Only `local_*.json` is
read; never `.key` files, IndexedDB or Local Storage, and nothing there is ever written. `claude auth status --json`
marks the account in use; only its `orgId` is read. The same org can belong to more than one account folder, then
more than one is marked and the JSON says `"activeAmbiguous": true`.

Accounts are labelled "Account N (first 8 hex characters)", never by email. Your own labels go in
`~/.config/deploys/desktop-sessions.json`:

```json
{"labels": {"<account folder id>": "Work"}, "idleHours": 24, "stoppedMin": 10}
```

**Keep idle sessions going: a switch, an interval and a window.** `deploys desktop-sessions nudge on|off|status`,
`nudge every <minutes>` (10–1440) and `nudge window HH:MM HH:MM|always` (a window may run past midnight), also in the
menu under the toggle (Every, When), store `{"enabled", "everyMin", "from", "to"}` in `~/.config/deploys/nudge.json`:
on, every 30 minutes and always when the file is missing. Deploy Center only keeps the settings and nudges nothing
itself: whatever sends "keep going" to idle sessions (for example a scheduled task in the Claude app that fires every
15 minutes) runs `deploys desktop-sessions nudge due` first and goes on only when it prints `due` (exit 0). `due`
remembers the time (`lastRun`), so the interval set here holds whatever the task's own schedule is.

**Wake stopped sessions.** `deploys desktop-sessions wake on|off|status` (also `deploys jobs wake on`, and the row
"Leave a "weiter" for stopped Claude sessions after the limit resets (does not start them)" among the background jobs in Settings) installs a job that runs
`deploys desktop-sessions wake run --yes` every 10 minutes; off until turned on. Each **stopped** session (below) gets
one "weiter" through the session control inbox (`deploys control send`, the deploy-center plugin with
`session_control` on hands it over at the session's next step). This does **not** start a stopped session: it has no
next step until someone sends it a message, and nothing is reported as woken. It is due for: a usage limit once its reset time has passed (read from
the "resets 3pm (Area/City)" note, plus 2 minutes; without a time, 5 hours after the stop), an API error or a cut-off
turn after `wakeAfterMin` minutes (30, in `desktop-sessions.json`). A turn you stopped yourself ("[Request interrupted
by user") is never stopped, so it is never woken. Each stop point is woken once (`wake-state.json`); a new stop after it
ran again counts again. `wake run` without `--yes` lists what is due and when. Nothing of the Claude app is written.

**Warn when auto-archive is off.** `deploys desktop-sessions warn on|off|status` (also `deploys jobs warn-archive on`,
and the switch "Warn when auto-archive is off in a Claude account" among the background jobs in Settings) stores
`warnAutoArchive` in `desktop-sessions.json`, off until turned on. While it is on, each look at the sessions (the
app does one every five minutes, or this command) sends one notification for every Claude account whose remembered
setting "Auto-archive sessions when their pull request closes" is off, with the way to it (Claude → Settings →
Claude Code). An account is told once; it is told again only after the setting was seen on in between
(`warnedOff` in `claude-accounts.json`). `--json` names the accounts just told in `archiveWarnings`. A read-only run
(`DEPLOYS_READONLY`) tells nothing.

**Archiving is the Claude app's job.** Turn on "Auto-archive sessions when their pull request closes" (Settings →
Claude Code) once in each account; the app then archives a session when its pull request merges or closes, also
while it keeps running. Deploy Center does not edit the app's session files: they are private app state and an edit
races the running app.

In the menu bar (with "Show the Claude Code sessions on this Mac") a line "Done, still open: 14 across 5 accounts"
opens the list per account with that hint. A notification comes only for a session that newly became done or newly
waits on you; the first look after installing is silent.

### Stopped sessions

A session that is not done, not running and nobody is asked is **stopped** when the end of its transcript
(`~/.claude/projects/*/<cliSessionId>.jsonl`, the last 80 lines) shows that its last turn did not finish, and it has
been idle for `stoppedMin` minutes (10):

- `limit`: the last answer is a usage-limit message; its "resets ..." text is shown,
- `error`: an API error (`api_error`, a server error, "connection lost"),
- `cut`: a tool result or a prompt with no answer after it (the process died or the app restarted mid-turn).

Never stopped: a turn the person stopped (`[Request interrupted by user`), a tool call without its result (that can
be a permission prompt), a finished turn (a `stop_hook_summary` or a plain answer), a notice of a background task that
arrived after a finished turn, and anything done, running or waiting on you. Only the kind of the last entry and its
uuid (the stop point) are kept; no conversation text leaves the transcript, except the limit's reset time.

Each session has `openUrl` (`claude://claude.ai/epitaxy/<local id>`), which opens it in the Claude app. The menu lists
stopped sessions with an "Open in Claude" button. Notifications for them are opt-in (a switch in that menu), once
per stop point, at most 6 an hour and 30 a day.

**Why there is no automatic resume.** What was checked: `claude --bg --resume <id>` continues a session under the
same id only when no process runs it, and starts a copy when one does (`claude --help`). The desktop app keeps a
process for each open session of the account in use, so for that account every resume would be a copy on the same
transcript. For the other accounts `claude` is not signed in, and a resume would run under the wrong account. The
app's own way to send a message into a session is only open to Claude sessions inside the app. So Deploy Center
detects, tells and links, and the person (or a Claude session in the app) continues.

The account in use comes from `oauthAccount.accountUuid` in `~/.claude.json` (only that field is read); it names the
account folder. Without it the `orgId` of `claude auth status` is the fallback.

## The Claude browser: archiving cloud sessions

The Mac app has its own window **Claude browser**. After you signed in to claude.ai there (once per Claude account; the
password stays yours, the sign-in stays in that window's cookie store), the app **archives finished cloud sessions once
an hour. This is on by default** and does nothing until an account is signed in.

A session is archived only when all of this holds: its pull requests are merged or closed, it is not running, not waiting
and not pinned, nothing in it is unread, and Deploy Center has seen it like that for 24 hours (so the first run only takes
note). A session with an open pull request stays. The app clicks "Archive" only; nothing is ever deleted.
"Archive … now" in the Claude accounts panel skips the 24 hours and the unread rule, and asks first.

- **Switch it off:** Claude accounts panel, "Cloud sessions: archive automatically".
- **What it did:** `cloud-cleaner-journal.jsonl` in `~/.config/deploys`. "Test run" lists what it would archive.
- **Undo:** Claude's Archived list, "Restore".
- **From the terminal** (the app has to run): `deploys claude status | list | archive <session_id> | open [<session_id>] | cleanup [--test]`.
  `archive` archives that one session at once.

## Tests

`tests/localsessions-tests.sh` runs on made-up files: `DEPLOYS_LOCAL_SESSIONS_FIXTURE` (a folder with a `ps` output),
`DEPLOYS_LOCAL_SESSIONS_DIR` (the session files), `DEPLOYS_CLAUDE_PROJECTS` (the transcripts) and `DEPLOYS_LOCAL_SESSIONS_NOW`
(the clock). With `DEPLOYS_LOCAL_SESSIONS_FIXTURE` set, `stop --yes` sends nothing.

`tests/sessions-tests.sh` answers with a made-up `gh`; `DEPLOYS_SESSIONS_LOCAL` (only with `DEPLOYS_TESTING=1`) is the
JSON list of `owner/name#branch` the sessions on this Mac have checked out.

`tests/desktopsessions-tests.sh` runs on made-up account folders with made-up UUIDs: `DEPLOYS_DESKTOP_SESSIONS_BASE`
(the `claude-code-sessions` folder), `DEPLOYS_LOCAL_SESSIONS_DIR` (the live files), `DEPLOYS_DESKTOP_SESSIONS_FIXTURE`
(a folder with `auth.json`, `agents.json`, `alive` and `claude.json`, so `claude`, `kill -0` and `~/.claude.json` are
never used), `DEPLOYS_CLAUDE_PROJECTS` (made-up transcripts) and
`DEPLOYS_DESKTOP_SESSIONS_NOW` (the clock).

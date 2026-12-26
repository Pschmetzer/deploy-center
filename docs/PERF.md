# Performance guard

Running many Claude Code sessions on one Mac works until a dozen of them start `tsc`, `vitest` or `next build` at the
same moment: memory fills up, macOS swaps, and the whole Mac hangs. The performance guard shows how full the Mac is
and holds heavy commands until there is room. It is read-only by default: it never stops a live session.

German: [PERF.de.md](PERF.de.md)

## How full is the Mac?

```bash
deploys perf status          # level, reasons, biggest groups and processes
deploys perf status --json   # the same for scripts, the app and the MCP server (deploys_perf)
```

| Level | Means |
| --- | --- |
| green | Memory pressure normal, no swapping, load under one per core. Start anything. |
| yellow | Busy: pressure at "warn", some swapping, over 3 GB swap in use, load above the core count, or the cap of heavy checks reached. Heavy commands may still start if the gate lets them. |
| red | Overloaded: pressure critical, swap almost full and still growing, load over 4 per core, or under 10 % memory free. Heavy commands wait; after the wait they are refused. |

The signals: the kernel's memory pressure level (`kern.memorystatus_vm_pressure_level`), the swap-out rate (the
`Swapouts` counter of `vm_stat`, in MB per minute between two readings), free swap (`vm.swapusage`), load per core,
and how many heavy checks already run. The "free %" of `memory_pressure` counts inactive and compressible pages and
ignores swap, so it is only a side signal.

The level that the app, the history and `deploys perf status` show changes only after two equal readings of the agent, a minute
apart, so a short spike does not turn the menu bar yellow and back. Red because of memory (critical pressure, swap almost full,
under 10 % free) shows at once. When two readings in a row differ but are both worse (yellow, then red) or both better, the nearer
one shows. `perf/status.json` keeps the reading itself in `levelRaw` and `reasonsRaw`, the minute line in `lr`; causes, runs and
builds are noted with it. The gate below always goes by the reading.

Groups: Claude Code sessions, the Claude app, MCP servers, checks and builds, dev servers, Xcode and Swift, Chrome,
Docker and VMs, other.

## The gate: heavy commands wait for room

```bash
deploys perf gate [--max-wait 10m] [--fail-open] [--quiet] -- npm run verify
deploys perf wait [--max-wait 10m] [--fail-open] [--light]   # the same, without a command
```

A heavy command starts when all of these hold:

- memory pressure is normal, or at "warn" with a swap-out rate under 20 MB/min and at least 2 GB swap free;
- load is under 1 per core, now or over the last five minutes (a short spike from one build does not hold the next);
- the heavy checks that run weigh less than the cap (`max(2, cores / 4)`, see below);
- the last start through the gate was at least 20 s ago (so the new process shows up before the next one starts);
- it is first in line: commands that had to wait start one after the other, oldest first (`perf/queue`), and a newcomer
  does not jump ahead of them;
- a command that had to wait saw room in two readings in a row (`settle`, 10 s apart), so a short dip in the load does
  not release all waiting commands at once.

A check counts by what it costs, in units of one ordinary check (about four busy cores): a run with a worker pool
(`vitest`, `jest`, `playwright`, `next build`) weighs its workers / 4, taken from `--maxWorkers`, `--workers` or `-w`,
else from the node processes below it, else from the runner's default (cores - 1, for playwright cores / 2); a `tsc`
with a heap of 4 GB or more (`--max-old-space-size`) and any run over 4 GB of memory weigh at least 2; everything else
weighs 1. A run is the whole tree, so `npm run test` with its shell and its vitest counts once. On 14 cores a
`vitest run` with 13 workers weighs 3.25 and holds the next heavy command until it is done; three `eslint` runs fit
side by side. `deploys perf status` lists the runs with their weight. Compiler and
test runs outside node count the same way (`cargo build|test|check|clippy|nextest`, `swift build|test`,
`go build|test|vet`, `pytest`, `python -m unittest`, `mypy`, `pyright`, `docker build`, `docker buildx bake`, `deno test`,
`dotnet build|test|publish`, `rspec`, `mix test`, `flutter build|test`, `gradle` and `mvn` build and test runs,
`vite|nuxt|astro|ng|react-router build`, `vue-tsc`, `svelte-check`, `astro check`, `ng test`,
`webpack`, `node --test`, `tsx --test`), but not an editor's background builds, watchers or idle build daemons; they are only
counted, never stopped, paused or lowered.

It polls every 10 s and prints one status line a minute. After `--max-wait` a yellow Mac starts the command anyway; a
red one does not (exit 75) unless `--fail-open` is given. Any error of the guard itself lets the command run.

### Claude Code hook

`integrations/claude-code/hooks/perf-gate.sh` is a `PreToolUse` hook for the Bash tool. It recognises heavy commands
(`tsc`, `tsgo`, `vue-tsc`, `vitest`, `jest`, `eslint`, `playwright`, `pytest` (also `python -m` and `uv run`), `rspec`,
`mypy`, `pyright`, `basedpyright`,
`next|astro|nuxt|ng|vite|react-router build`, `webpack` (not `webpack serve`), `svelte-check`, `astro check`, `ng test`,
`node --test`, `tsx --test`, `nx run-many`, `turbo build|test|lint|typecheck`,
`npm|pnpm|yarn|bun run verify|test|build|typecheck|type-check|lint|e2e` (also for workspaces: `pnpm -r`, `--filter`,
`npm --prefix`, `-w`, `yarn workspace`), `npm test`, `npm ci|install`, `pnpm|yarn|bun install`, `deno test`,
`xcodebuild`, `swift build|test`, `cargo build|test|check|clippy|nextest`, `go build|test|vet`, `dotnet build|test`,
`mix test`, `flutter build|test`, `make`, `gradle build|test`, `mvn package|test|install|verify`, `docker build`, `docker buildx build|bake`,
`docker compose build|up --build`, `./build.sh`) only as commands of their own, so `grep tsc` passes. Your own patterns
go into `DEPLOYS_PERF_HEAVY_EXTRA` or `heavy.txt` in the config folder (one extended regular expression per line).
Light commands pass at once without starting anything. A heavy one waits through `deploys perf wait` (up to 10 minutes);
when the Mac stays red the command is not started, and Claude is told to wait or use a cloud session.
`DEPLOYS_PERF_GATE=0` turns it off for one session. A copy of the hook in `~/.claude/hooks` learns new commands only
when you copy it again.

A targeted run is light and waits only while the Mac is red, not in the line, not for the cap or the stagger:
`vitest`, `jest` or `playwright test` on named test files (`cart.test.ts`) or one test name (`-t`,
`--testNamePattern`, `--grep`), `node --test` on named test files (not a glob), and `eslint` on named source files, when nothing else heavy is in the same command.
One test file costs about one core for a few seconds; holding it for minutes behind a full run costs more than it saves.
`deploys perf wait --light` and `deploys perf gate --light` do the same by hand.

A full test run or a build (`vitest`, `jest`, `playwright test`, `next build`, `vite build`, `turbo`,
`npm|pnpm|yarn|bun run test|verify|build|e2e`) starts a worker pool. The hook passes `--pool`, and it starts only when
its expected weight ((cores - 1) / 4) fits under the cap on top of the checks that run, or when no heavy check runs.
So two full runs do not start side by side, even when the first has not spawned its workers yet. While it waits first
in line, the commands behind it wait too, so it is not starved by smaller ones.

`deploys perf brake pause 30m` pauses the load brake for a while (1 hour without a time, 24 hours at most): heavy
commands then start at once, from the hook and from `perf gate`. It switches itself back on when the time is over;
`deploys perf brake on` does it now and `deploys perf brake` shows the state. Shortcuts has the same ("Pause the load
brake").

The Shortcuts action "How busy is my Mac?" reads the level, load, swap, temperature and the waiting checks aloud and gives
the level (`green`, `yellow`, `red`, `unknown`) to the next action. Put it into a shortcut of that name and Siri answers to it.

```bash
deploys perf hook    # prints the entry for ~/.claude/settings.json; nothing is changed
```

Copy the script to `~/.claude/hooks/perf-gate.sh` and add the printed entry under `hooks.PreToolUse`. The hook
timeout is 660 s, above the 10-minute wait.

## Cleanup and notifications

```bash
deploys perf clean            # dry run: lists orphaned dev processes
deploys perf clean --yes      # stops them (TERM, then KILL after 10 s)
deploys perf install --yes    # launchd agent every minute (stops nothing; the weekly upkeep below does delete)
deploys perf install --clean --yes   # ... and let it stop orphans every 10 minutes
deploys perf uninstall
```

The agent measures at normal priority, so the readings stay on time while the Mac is full; its cleanup runs in the background. An
agent installed before 0.19 gets this with `deploys perf install --yes` once more (it keeps what is switched on).

Orphaned means, for processes of your user only:

- **A**: a short-lived check (`tsc`, `vitest`, a jest worker, `eslint`, `playwright`, `next build`) whose parent is
  launchd, older than 30 minutes: its session or terminal is gone.
- **B**: a node process, check or dev server whose working folder is inside a `.claude/worktrees/<name>` folder that no
  longer exists, older than 10 minutes, with no live Claude Code session above it.

Never stopped: processes launchd runs as a job, anything listening on a TCP port (except rule C below), Claude, Docker, databases, Chrome
and Xcode. Before the KILL the start time and command line are checked again, so a reused process id is left alone.

The agent writes `~/.config/deploys/perf/status.json` (the app and the menu bar read it), keeps samples for the
swap rate, logs to `~/.config/deploys/perf/clean.log`, and sends a macOS notification naming the biggest consumers
when the Mac has been red for 5 minutes (at most every 30 minutes).

Two more rules: **P**, a test browser (Playwright's, Chrome for Testing, chrome-headless-shell) whose parent is
launchd, older than 30 minutes, stopped with its process group; **C**, a dev server (`next dev`, `vite`) started
without a terminal, older than 2 hours, with no Claude Code session above it or in its folder: listed, and stopped only
with `--dev`. Your own Chrome (`/Applications/Google Chrome.app`) is never touched.

## Hung and orphaned processes (reap)

Everything that costs memory belongs to a class with one rule. `deploys perf reap` lists what hangs or is orphaned
(a dry run), `--all` every member with its class and verdict, `--yes` stops what may be stopped, `--pid N --yes` one
tree of any verdict (what the app's menu item does). `deploys perf install --reap --yes` lets the agent do the `--yes`
part every 5 minutes, with a notification ("stopped 3 process trees, about 2.1 GB RSS").

| Class | What | Stopped on its own (after `install --reap`) | Only reported (stop by click or `--pid`) |
| --- | --- | --- | --- |
| check | `npm run lint/typecheck/test/verify/build`, `npm exec tsc`, `eslint`, `tsc`, `vitest run`, `jest`, `playwright test`, `next build` | **hang**: older than 45 min without CPU progress for 15 min (and over 500 MB), or older than 90 min; **orphan**: its session is gone (parent launchd) for 10 min | |
| testbrowser | Playwright's browsers, Chrome for Testing, headless shell | **orphan** after 30 min | older than 1 h, no CPU progress for 15 min and over 500 MB (not `--headed`, `--ui`) |
| mcp | MCP servers | **orphan** after 10 min | |
| npmexec | other `npm exec` / `npx` runs | **orphan** after 30 min | |
| devserver | `next dev`, `vite`, `webpack-dev`, `nodemon`, checks in watch mode | | **useless**: no terminal, no Claude Code session above it or in its folder for 2 h |

The topmost process of a tree counts, with everything below it; the tree gets SIGTERM, survivors SIGKILL after 10 s
(only when start time and command line are unchanged). Hang limits shrink with pressure (yellow x0.6, red x0.35, never
under 15 min for checks); the orphan waits never shrink. `reap.perCommand` sets the hard limit per command
(`{"playwright": 120, "verify": 60}`). A session that is only quiet is never a reason to stop its MCP servers.
Never touched: Claude, your Chrome, databases, Docker, launchd jobs, a stopped process (state T), anything under an
editor (VS Code, Cursor, Xcode) or a debugger, and deploys itself. Each stop is logged with class, reason, folder,
command, run time and memory in `~/.config/deploys/perf/clean.log`.

## Docker, simulators and caches

```bash
deploys perf consumers [--json]      # Docker stacks, booted simulators, cache sizes
deploys perf docker [--json]         # the Docker stacks: running, RAM, CPU, in use or idle
deploys perf stop <stack> --yes      # docker stop of its containers (Supabase: the db last)
deploys perf wake <stack>            # docker start again (Supabase: the db first)
deploys perf stop simulators --yes   # shut down booted simulators, unless Xcode or Simulator.app runs
```

A stack is a compose project, a Supabase CLI project or a single container. Only `docker stop` and `docker start`:
containers, volumes and data always stay. A stack is "in use" while a TCP connection to one of its ports is open, its
CPU is over 1 %, or a Claude Code session works in its compose folder.

Idle stop is off by default. `deploys perf install --docker --yes` (or `"docker": {"autoStop": true}` in perf.json)
lets the agent stop a stack that was not in use for 2 hours (1 hour when the Mac is yellow, 30 minutes when red), with
a notification; `deploys perf wake <stack>` starts it again. Stacks in `"docker": {"always": [...]}` are never
stopped. Note: the Docker VM gives freed memory back to macOS slowly, so Docker Desktop's own Resource Saver (it
stops the VM when no container runs) and a lower memory limit in Docker's settings often help more.

Caches (npm, Playwright browsers, Xcode DerivedData, simulator caches, `~/.cache`) are measured once a day with low
priority and only reported, never deleted. To free disk space, see the next section.

## Disk space

```bash
deploys disk [--refresh] [--json]       # where the space goes, per category (cached 6 hours)
deploys disk free [--yes] [--json]      # cleanup (listed below); without --yes nothing is deleted
deploys disk schedule on|off|status [--min-free 100] [--yes]   # the perf agent frees space below <GB>
```

`deploys disk` measures every category at once, each `du` with a time limit (`DEPLOYS_DISK_TIMEOUT`, 120 seconds) at
the lowest priority. A category that runs out of time shows the last full count, marked as such. Categories: build
folders of old worktrees (`deploys clean`), Docker (images, build cache, volumes, containers), the npm, pnpm, Yarn,
bun, pip and Homebrew caches, Xcode DerivedData, iOS simulators, the rest of `~/Library/Caches`, the Trash, Claude
Code transcripts (`~/.claude/projects`), the Claude app's folders, temporary files (`$TMPDIR`), `~/.cache` (models in
`~/.cache/huggingface` separately), `/Applications`, `/Library` and local APFS snapshots (`tmutil listlocalsnapshots`:
installing or cancelling a pending macOS update frees an update snapshot; only shown). When the disk's used space is
well above what was measured, the report names the rest as not assigned (other users, system data, snapshots).

`deploys disk free --yes` runs `deploys clean --yes --docker --worktrees` (build folders of old worktrees, merged
worktrees without changes, Docker's build cache older than 3 days, dangling images), `npm cache clean --force`,
`pnpm store prune`, `yarn cache clean` (Yarn 2+: its global cache folder, never a project's own `.yarn/cache`),
`brew cleanup -s`, Xcode DerivedData older than 7 days (not while Xcode runs), `xcrun simctl delete unavailable`,
Xcode's test devices in `~/Library/Developer/XCTestDevices` (`xcrun simctl --set testing delete all`, not while Xcode
or xcodebuild runs), entries in your own `$TMPDIR` older than 3 days that no running process has open (`lsof`; never
`com.apple.*`), Deploy Center's own leftovers and Node's compile cache, and finished Claude worktrees (pull request
merged, no changes). Run by hand it also takes `node_modules` and build output (also Rust `target` and SwiftPM `.build`) of projects unchanged for 14 days
(`DEPLOYS_DEPS_DAYS`), Claude worktrees and `scratchDirs` folders unused for the transcript days, and Claude Code
transcripts older than that (`disk transcript-days`, else `cleanupPeriodDays` in `~/.claude/settings.json`, else 30, Claude Code's default; an invalid value deletes none),
packed into `disk/backup/transcripts` for 7 days. It never touches the Trash, Docker volumes or containers, the Claude
app's own folders, downloaded models in `~/.cache/huggingface`, or bun and pip caches.
[CLI.md](CLI.md#disk-what-is-gone-for-good-what-can-come-back) says what can be brought back.

`deploys disk schedule on --yes` writes `"auto": true` to `disk.json` in the config folder. The perf agent then looks
every 10 minutes; below `minFreeGB` (100) free it runs `disk free --yes` in the background (without `auto-all` it leaves out the idle
projects' dependencies, transcripts, old worktrees and scratch folders), at most every `everyHours`
(6) hours, with a notification of the GB freed and a journal entry. Once a day it measures the report again for the
app (`DEPLOYS_DISK_TICK_TIMEOUT`, 2400 seconds: a big `~/.cache` takes 20 minutes). It needs the perf agent (`deploys perf install --yes`).
`DEPLOYS_DISK_NOW` fixes the clock in tests and `DEPLOYS_DISK_TEST_AFTER_LOCK` runs a command right after the lock is taken (tests only); `DEPLOYS_DISK_APPS` and `DEPLOYS_DISK_LIBRARY` point the two shown-only
system folders elsewhere.

`deploys disk clear sim-runtimes [--yes] [--json]` deletes the simulator runtimes that are not the newest of their
platform (`xcrun simctl runtime list -j`, then `xcrun simctl runtime delete <id>`); the newest stays, also when it
comes with Xcode. Without `--yes` it only lists them; it refuses while Xcode or xcodebuild runs. Never automatic.

`deploys disk clear docker-volumes [--yes] [--json]` runs `docker volume prune -f`: Docker volumes that no container
uses go **with their data** (a database of a project whose containers were removed, for example). Volumes of
existing containers, also stopped ones, stay; Docker 23 and newer removes only anonymous volumes. The size is what
`docker system df` calls reclaimable. Only by click or `--yes`, never in `disk free` or the automatic run.

`deploys disk clear hf-old [--yes] [--json]` looks into the Hugging Face hub cache (`$HF_HUB_CACHE`, else
`${HF_HOME:-~/.cache/huggingface}/hub`). In each `models--*`, `datasets--*` and `spaces--*` folder it keeps every
revision a file in `refs/` names (without any ref, the newest snapshot) and deletes the other `snapshots/<revision>`
folders and the blobs only they link to. A model that is in use keeps working; a program that asks for an old commit
downloads it again. A folder with a download in progress (`*.incomplete`) is left alone. The plan lists the models and
GB. Only by click or `--yes`.

### Installers, app leftovers, Mail, iOS, logs, AI models

Each of these shows its plan without `--yes` (`--json` lists the items with their KB) and changes nothing:

| Command | What goes |
| --- | --- |
| `deploys disk clear installers` | `.dmg`, `.pkg`, `.xip` and `.ipsw` files in Downloads, Desktop and Documents (three folders deep) older than 14 days that `hdiutil info` does not show as mounted. **To the Trash.** |
| `deploys disk clear app-leftovers` | Entries in `~/Library` (Application Support, Caches, Containers, Group Containers, Preferences, Saved Application State, HTTPStorages, WebKit) named after a bundle id whose maker (the first two parts, `com.example`) has no app in `/Applications`, `~/Applications`, `/System/Applications` (three levels deep), `/Volumes/*/Applications`, among the running apps or in Spotlight. Only what nobody changed for 30 days and no process has open (`lsof`). Never `com.apple.*`, Deploy Center's or Claude's, nor those of command line tools (`com.vercel.*`, `org.swift.*`, `org.nodejs.*` and ids that name a program on the `PATH`), nor ids in `"leftoverKeep"` in `disk.json` (an id or a prefix). Nothing at all when no app is found or `lsof` fails. **To the Trash.** |
| `deploys disk clear mail-downloads` | Entries in Mail's `Mail Downloads` folder older than 30 days: copies of opened attachments; the mails keep them. |
| `deploys disk clear ios-leftovers` | Folders in `~/Library/Developer/Xcode/<platform> DeviceSupport` other than the newest (last used) of each platform (not while Xcode or xcodebuild runs), and `.ipsw` files in `~/Library/iTunes`. |
| `deploys disk clear xcode-archives` | Archives in `~/Library/Developer/Xcode/Archives` older than 90 days. **To the Trash.** |
| `deploys disk clear ios-backups` | Lists the backups in `~/Library/Application Support/MobileSync/Backup` with device, model and date. `--yes` alone is refused: `--yes --only <folder>` moves one to the Trash, not while a backup runs. |
| `deploys disk clear logs` | Files in `~/Library/Logs` (DiagnosticReports too) older than 14 days. |
| `deploys disk clear ai-models` | Only shown: Ollama models (`ollama rm <name>`), LM Studio models, `~/.cache/torch`, Whisper models in `~/.cache/whisper` and the Hugging Face hub cache (`huggingface-cli delete-cache`, or `disk clear hf-old`), each with how its own tool removes it. `--yes` is refused. |

What goes to the Trash frees space only when the Trash is emptied (`deploys disk clear trash --yes`); the result says
how much went there (`trashedKB`). `deploys disk auto-all on` turns the automatic run on and runs it at least once a day. It then takes everything
`disk free` does by hand, plus `installers`, `mail-downloads`, `logs`, idle and merged Claude worktrees,
`repo-copies`, `app-copies` and, weekly, `dedupe`; the other commands here go only by click or `--yes`. The app shows them under "You decide"; backups and
AI models open a list ("Show …"), and each backup asks again before it goes.

`disk free` also has a `wt-deps` step on macOS: a Claude worktree under the clean roots whose `node_modules` is a
real copy (its big files take their own blocks) while its lockfiles equal the main checkout's gets the main
checkout's `node_modules` as an APFS clone (`deploys worktree-deps`); not while a process has that folder as its own.

`deploys disk clear media-caches [--yes] [--json]` searches the home folder (one file system, not `~/Library`, not
hidden folders or `node_modules`, `DEPLOYS_MEDIA_DEPTH` 6 levels deep, `DEPLOYS_MEDIA_TIMEOUT` 120 seconds) for Final
Cut Pro libraries (`*.fcpbundle`) and Lightroom catalogs (`*.lrcat`). Of a library where nothing changed for
`DEPLOYS_MEDIA_DAYS` (30) days it deletes the `Render Files` and `Transcoded Media/Proxy Media` folders; of a catalog
unchanged that long and not open (no `.lrcat.lock`) the `<name> Previews.lrdata` and `<name> Smart Previews.lrdata`
next to it. A Final Cut Pro library is skipped while Final Cut Pro runs, a Lightroom catalog while Lightroom runs
(`pgrep`); the other app's caches can still go. `DEPLOYS_MEDIA_DAYS` must be a whole number of 1 or more, else 30
counts. Paths with a newline or tab are left alone. The app makes them again when the library or
catalog is opened, which can take time; proxies and smart previews only while the original media is reachable. Only
by click or `--yes`.

### Routine upkeep (weekly)

```bash
deploys perf maint [--json]     # what the weekly upkeep would do on this Mac
deploys perf maint --yes        # run it now
```

Once a week, while the Mac is green, the perf agent runs the upkeep a cleaner app would do, detached and at the lowest
priority (`taskpolicy -b`, else `nice 19`). Only what comes back by itself:

- Deploy Center's own logs over 1 MB (`*.log` in the config folder, `~/Library/Logs/DeployCenter-*.log`) become
  `<name>.log.1`; the one before goes.
- Docker or OrbStack, only while its engine already runs (a `docker` call is never used to start OrbStack; `docker
  context` picks the engine): build cache older than 7 days, dangling images and images from a registry that no
  container uses (also no stopped one) older than `dockerImageDays` (30). Images built on this Mac stay (with Docker's
  containerd image store, which cannot tell them apart, no unused image goes). Never containers or volumes.
- Xcode DerivedData unchanged for 7 days and `xcrun simctl delete unavailable`, not while Xcode, a build or the
  Simulator runs.
- `pnpm store prune`, `npm cache verify` (garbage collection; the cache stays), `uv cache prune`, `brew cleanup --prune=30`.
- Git: a repository whose git objects are over `gitTuneMB` (200) MB gets `core.untrackedCache=true` and
  `index.version=4` in its own config (only values not set yet, not with `feature.manyFiles`; `deploys git-tune` does
  the same by hand).
- Claude Code's own leftovers older than `claudeDays` (30, at least 7): `~/.claude/debug` logs, `shell-snapshots`,
  `todos` and `file-history` (the `/rewind` checkpoints) of sessions that ended long ago. Nothing whose name holds the
  id of a running session, and shell snapshots only from before the oldest running session. Transcripts stay with
  Claude Code's own `cleanupPeriodDays` and `deploys disk`.
- Time Machine leaves out what comes back by itself (`tmutil addexclusion`: sticky, no administrator; the folders
  stay on disk): `node_modules`, `.next`, `.turbo` and `.build` in the clean roots (`clean.json`) and in the repos
  of the running Claude Code sessions (four levels deep), Xcode DerivedData, simulator caches, `~/.npm`, the pnpm
  store and `~/.cache`. A worktree's `node_modules` cloned by `worktreeDeps` is left out right away: the clone takes
  no space on the Mac, but a backup would copy it in full.

The result is in `perf/maint.json` (steps, GB freed) and `perf/maint.log`. `"maintenance": {"enabled": false}` in
`perf.json` turns it off; `everyDays` (7) and `dockerImageDays` (30) set the rhythm and the image age. The bigger
cleanup stays with `deploys disk free` and `disk schedule`; their automatic runs (and the daily report) start at the
same lowest priority. In the process groups, OrbStack, Colima and Lima count
as "Docker, OrbStack and VMs".

## Shedding load under memory pressure

```bash
deploys perf shed              # what it would stop now (dry run)
deploys perf shed --yes        # stop them, only while memory is tight
deploys perf install --clean --shed --yes   # let the agent do it (off by default)
```

When memory is tight (pressure at "warn", swapping, under 10 % memory or under 2 GB swap free; load alone does not
count, a sleeping dev server costs no CPU) the agent stops, at most every 5 minutes and at most `shed.maxPerRun` (3)
at a time, biggest first, dev servers (`next dev`, `vite`, `webpack-dev`, `nodemon`, with everything they started)
that nobody uses any more. The folder decides, by the most specific Claude desktop session folder that holds it
(read-only, as `deploys desktop-sessions` reads them):

| Rule S | Stopped when |
| --- | --- |
| archived | every session with that folder is archived |
| done | every session with that folder is archived or done, and no client was connected to its port for `shed.idleMin` (30) minutes |
| idle | no client for 30 minutes, no Claude Code process above it, no terminal, and no open session with that folder |

"No client" means no open TCP connection on the server's side of one of its listening ports; the agent looks every
minute. A server that comes back after a stop (same folder and command) is left alone for 24 hours. With shedding on,
the Docker idle stop below also runs under memory pressure, for stacks without a database container (Postgres,
Supabase, Redis, MySQL, Mongo ...). Every stop sends a notification, goes to the journal and to
`~/.config/deploys/perf/clean.log`; TERM first, KILL after 10 s. Never stopped: Claude, Chrome, databases, launchd
jobs, anything under an editor or a debugger. `deploys perf clean` lists the same servers as rule S, but never stops
them.

### Dev servers of finished work

```bash
deploys perf finished          # what it would stop (dry run)
deploys perf install --clean --shed --stop-finished --yes   # the agent does it every 5 minutes
```

At any load, not only under pressure: a dev server (the same ones as rule S) whose folder belongs to a desktop session
that is archived or done (and to no open one), or, without a session, whose branch's pull request is merged or closed
(`gh`, cached for an hour), is stopped once it stayed so for `stopFinished.graceMin` (10)
minutes. TERM, KILL after 10 s, a notification and a journal entry; one that comes back is left alone for 24 hours.

### MCP servers

```bash
deploys perf mcp [--days 7] [--json]
```

Every Claude Code session starts its own MCP servers, so 20 sessions run 20 copies of each. This groups them by name
(processes, memory, in how many sessions), counts their tool calls in the last days in the session transcripts
(`~/.claude/projects/*/*.jsonl`, read-only, cached per file in `perf/mcp-usage.tsv`) per project (a worktree counts
as its repo) and reads only the server names in `~/.claude.json` (global or per project, never a command or env
value). The suggestion: off where it had no call at all, off in the projects that never used it, or only in the
projects that use it instead of everywhere. Nothing is changed: turning a server off is yours (`claude mcp remove`,
the plugin or connector settings, a project's `.mcp.json`). The Mac app shows the same in the performance panel.

### Quitting apps

Settings → General → "Quit apps I picked when the Mac is overloaded" (off by default) lists the running apps with
their memory and a "Not needed?" suggestion (everything running except Chrome and the never list) to pick with one
click; the list is `"quitApps": {"enabled", "apps": [bundle ids], "idleMin": 30, "helpers": false}` in `perf.json`.
Deploy Center itself does it, so it has to run, and it needs shedding on (`--shed`): only when the Mac is red with
memory pressure for 5 minutes and a shedding pass in that time had 90 s to work, one app at a time (at most one every 2 minutes), biggest first, only apps in the
background that were not active for `idleMin` minutes. Only like ⌘Q (`terminate`), never forced: an app with unsaved
documents asks and stays open, and is left alone until the pressure is over. With `helpers`, windowless helper
processes inside the quit app's bundle get a TERM (never login items, XPC services, launchd jobs or system services,
nothing with sudo). Each quit sends a notification with the app's name and the memory it held and goes to the journal.
The same quit also runs when the load per core stays at `"loadPerCore"` (1.0; 0 turns it off) or more for 5 minutes, without memory pressure or shedding: then only picked, idle apps that use at least 3 % CPU, busiest first. An app whose work in the background is its purpose (a sender, a sync, a recorder) is idle for this trigger too: list its bundle id under `"neverQuitOnLoad"` in `quitApps` and the load trigger never quits it. The `memhog` and `cpuhog` notifications about an agent that starts with the Mac also name the switch for it (`deploys login-items off <label> --yes`).
Never quit, whatever the file says: Claude, Terminal, iTerm, Xcode, the Simulator, Finder, Deploy Center.
`deploys perf clean` shows which apps would be quit now (from `perf/quit-plan.json`, which the app writes).

### Lower priority for heavy checks

`deploys perf gate` starts the command through `taskpolicy -b` (background QoS: efficiency cores, low disk priority,
no admin needed) while the Mac is yellow or red. `"lowPriority": "always"` does it always, `false` never.

The agent (`deploys perf install`) does the same for check runs that are already running, also those started without
the gate: every minute while the Mac is yellow or red, each process of a check run of your user (the runner and its
workers) gets `taskpolicy -b -p <pid>`. Children started later inherit it. When the Mac is green again, it gets
`taskpolicy -B -p <pid>`, so a check runs at full speed on an idle Mac. Where `taskpolicy` cannot change a running
process, `renice -n 10` is used instead (only lowered, never raised again). `perf/lowered.tsv` remembers what was
lowered, checked by start time so a reused pid is never touched; `clean.log` notes each round. Protected processes
(Claude, Xcode, databases, deploys itself) are never changed.

### Pause check runs while the load is red

```bash
deploys perf install --pause-checks --yes   # or "pauseChecks": {"enabled": true, "maxMin": 10} in perf.json
deploys perf resume                         # what is paused
deploys perf resume --yes                   # continue all now
```

With it on, the agent pauses check runs (SIGSTOP, for every process of the run, the runner first so it starts no new
worker) while the load is over `redLoadPerCore` (4 per core). The oldest run keeps going, so work still gets done.
When the load falls under 3/4 of that, one paused run a minute continues (SIGCONT, the oldest pause first); under
`maxLoadPerCore` all of them continue. After `maxMin` (10) minutes a run always continues, whatever the load, and is not
paused again. Each pause and each continue after `maxMin` goes to the journal and to `clean.log`. Only the same process
(by its start time) gets its SIGCONT; a process that was already stopped (a debugger, "Relieve the Mac") is left as it is.
A pause frees CPU, not memory, and a paused check also holds the Claude Code session that waits for it, which can
run into the Bash tool's timeout: keep `maxMin` below that timeout, or leave it off. The Claude
Code hook only waits: changing the command it runs would need `updatedInput` with `permissionDecision: "allow"`,
which skips your permission rules.

Shedding helps a Mac over a peak. It is no answer to a Mac that is full all day: then fewer local sessions, and more
work in cloud sessions, are.

## Shared build cache (Turborepo remote cache)

`deploys build-cache` sets up one remote cache that this Mac, the Claude Code cloud sessions and the night runs share: a build or test that ran once anywhere is a cache hit everywhere else. There are two options that cost nothing:

- **Vercel Remote Cache**: free on every Vercel plan, fair use (on Hobby about 100 GB of uploads a month), also for repos not hosted on Vercel. `deploys build-cache setup vercel --team <slug>` (on Hobby the slug of your own account), then a Vercel access token: `pbpaste | deploys build-cache set-token`.
- **A server of your own**, e.g. the open-source `ducktors/turborepo-remote-cache` (Docker, local disk or S3), on a machine you have anyway: `deploys build-cache setup self --url https://cache.example.com [--team <name>]`, then its token the same way.

Per repo: `deploys build-cache on <owner/repo>` (or `--all` for the repos of the nightly check), `off` the same way. `deploys build-cache check [<dir>]` says whether a repo can use it: Turborepo with a `turbo.json` whose tasks name their `outputs`; a plain Next.js app gets a `turbo.json` to add (`next build` has no remote cache of its own; Turborepo caches `.next/**` without `.next/cache/**`).

- **On this Mac**: `deploys build-cache exec -- npx turbo run build` (the repo from the folder's `origin`, or `--repo`). The token goes from the keychain into that one command's environment only.
- **In cloud sessions**: `deploys build-cache cloud` lists what to set in the environment: `TURBO_TEAM` (and `TURBO_API`) as variables, `TURBO_TOKEN` only as a stand-in, and the real token as a network secret for the cache's host (`api.vercel.com`), which the proxy puts into the requests. The nightly full tests (`deploys nightly-tests`) use it when these are set.
- **The token** is in the keychain (service `deploy-center-build-cache`) or in `DEPLOYS_BUILD_CACHE_TOKEN`; it is never printed, never in the repo, never in the journal. `deploys build-cache env <owner/repo>` prints the variables without it.

## Warnings before it gets tight

```bash
deploys perf warn                     # what holds now; an estimate says so
deploys perf warn quiet 22-7          # no notice from 22:00 to 6:59 (off: always)
deploys perf warn off                 # no notices (on is the default)
deploys perf warn red-message on      # after 15 minutes red a message through `deploys notify` (off by default)
```

The perf agent looks at its own minute lines and tells, with the cause:

| Key | When |
| --- | --- |
| `red-soon` | estimate: a straight line through the last 10 minutes of load or free memory reaches the red limit within 15 minutes |
| `throttle-soon` | estimate: the CPU gets warmer by over 2 °C a minute and has 65 °C or more (needs the app's temperature) |
| `throttled` | macOS holds the CPU back, or its thermal state is serious |
| `disk-full` | estimate of `deploys disk history`, 14 days or less; the notice itself is the one of `deploys disk` (under 7 days) |
| `unusual` | load or swap is over twice what this Mac has at this weekday and hour (the median of at least 3 weeks in `hourly.jsonl`) |
| `leak` | a process that only grew for 60 minutes, by 300 MB and a fifth: name, age, MB per hour |
| `restart` | swap over `maxSwapUsedMB` for 4 hours: a restart empties it |
| `free` | green for 10 minutes after an hour that was mostly busy: a good time for the full tests |
| `battery` | the battery drains for 10 minutes although the Mac is on mains: the charger gives too little |
| `agent-gap` | the agent did not run for 15 minutes or more although the Mac was awake |

A notice comes when a warning starts, not while it lasts. What starts in the same minute is one notice, and the same cause is told
at most every 30 minutes. In quiet hours (`DEPLOYS_CONTROL_QUIET` when nothing is set) nothing is told; what still holds is told
afterwards. When the agent itself stands still, `deploys perf status` and `deploys perf warn` say so with the command that starts
it. Warnings are advice: nothing is stopped, paused or moved, and no limit is changed.

`"warn"` in perf.json: `enabled`, `quiet`, `everyMin` (30), `redMessage`, `redAfterMin` (15) and `off`, a list of keys you do not want
(`["free", "unusual"]`).

## Is the Mac still as fast?

```bash
deploys perf bench                    # 50 seconds of full load and a score; only while the Mac is green
deploys perf bench --pad on           # the same with the cooling pad on (the switch in the app counts too)
deploys perf bench history            # the runs, the best of 90 days, with and without pad
deploys perf bench monthly on         # once a month by itself, on mains and while little else runs (off by default)
deploys perf battery                  # charge cycles and capacity by week, and whether it drains on mains
```

The load is the same arithmetic every time: 5 seconds on one core, then 45 on all. The score counts what all cores did per second;
"left at the end" compares the last 10 seconds with the first 10, so it shows what heat takes away. A run also notes the macOS
version, mains or battery, the temperature before it, the highest until three minutes after, and the seconds until 80 °C. The app
logs the temperature once a minute, so that time is as coarse. Scores of two different Macs say little about each other.
`perf/bench.jsonl` and `perf/battery.jsonl` keep the figures. The warning `battery` tells when the battery drains for ten minutes
although the Mac is on mains.

## Docker stacks over time

```bash
deploys perf stacks                   # each stack: now, mean, most, hours, growing or not (--days 1 to 14)
```

While Docker runs, the perf agent notes every 10 minutes how much memory each stack holds (`perf/stacks.jsonl`, 14 days). Next to it stands
what Docker and its virtual machine take of the Mac; that stays high after a stack has stopped. Below: open simulators and test
browsers with memory and age, and the hit rate of the shared build cache. For that, `deploys build-cache exec` asks Turborepo for its run
summary (`TURBO_RUN_SUMMARY`, files under `.turbo/runs` in the repo); only counts and the folder's name are kept.

## What could run elsewhere

```bash
deploys perf cloud                    # sessions moved to the cloud, build times, power, a suggestion (--days 30)
deploys perf cloud price 0.30         # the price of one kWh, for the cost of the power (off: none)
```

- **Moved sessions**: those `deploys cloud-move` asked and that used no CPU here on a later day. What that saved cannot be measured on this Mac;
  the estimate is one more day like their last one here, in CPU minutes and GB hours of memory.
- **Build time**: the median of local builds against the host's, for projects whose name is the folder's name.
- **Power**: kWh from the watts the Mac reports, for the hours in which it did.
- **Suggestion**: when up to three open sessions that need nothing of this Mac used 40 % or more of today's CPU time, it says so and names
  `deploys cloud-move`. Nothing is moved by it.

## Settings

`~/.config/deploys/perf.json`, every key optional:

```json
{
  "maxLoadPerCore": 1.0, "redLoadPerCore": 4, "maxSwapUsedMB": 3072,
  "maxSwapoutMBPerMin": 20, "redSwapoutMBPerMin": 50,
  "minSwapFreeMB": 2048, "redSwapFreeMB": 1536,
  "maxChecks": 0, "maxWait": "10m", "stagger": 20, "pollEvery": 10, "settle": 2,
  "clean": false, "lowPriority": "busy", "notifyAfterMin": 5, "notifyEveryMin": 30, "worktreeDeps": true,
  "reap": { "enabled": false, "limitMin": 45, "hardLimitMin": 90, "stallMin": 15, "stallMB": 500,
            "devserverIdleMin": 120, "perCommand": { "playwright": 120 } },
  "shed": { "enabled": false, "idleMin": 30, "maxPerRun": 3 },
  "stopFinished": { "enabled": false, "graceMin": 10 },
  "pauseChecks": { "enabled": false, "maxMin": 10 },
  "quitApps": { "enabled": false, "apps": [], "idleMin": 30, "helpers": false },
  "docker": { "autoStop": false, "always": [], "idleMin": 120, "idleMinYellow": 60, "idleMinRed": 30 },
  "maintenance": { "enabled": true, "everyDays": 7, "dockerImageDays": 30, "claudeDays": 30 },
  "warn": { "enabled": true, "everyMin": 30, "redMessage": false, "redAfterMin": 15, "off": [] },
  "bench": { "monthly": false }, "energy": { "pricePerKWh": 0.30 }
}
```

`maxChecks: 0` means `max(2, cores / 4)`; it is a weight, not a number of processes (see the gate above). `maxSwapUsedMB`: swap in use at or over it makes the level yellow, but does
not hold heavy commands (macOS keeps swap in use for hours after the pressure is gone; the swap rate and free swap
hold them).

`worktreeDeps` (on unless `false`): when a session file changed (a session started or moved to another folder), and
every 30 minutes anyway, the perf agent looks at the git worktrees of the repos the running Claude Code sessions work
in (their folder in `~/.claude/sessions/*.json`, then `git worktree list`). A worktree made
in the last day without `node_modules` gets the main checkout's as an APFS clone (`deploys worktree-deps`), so the
session's `npm install` finds everything there and the worktree takes no extra space. Only when the lockfiles are
byte for byte the main checkout's, macOS only, not while the Mac is red, at most 5 a minute, each worktree once
(`perf/wtdeps-seen`); what it cloned goes to `perf/clean.log`.

## Night window for heavy local runs

What the gate holds back by day and only this Mac can run (Xcode builds, the full tests of the Mac apps) can wait for the night: `deploys night-queue add -- xcodebuild -scheme MyApp test` in the project's folder (or `--dir`, `--name`, `--timeout <minutes>`, 180 by default) puts it in a queue. `deploys night-queue schedule on` starts the queue every night when the window opens (01:00-06:00, `window` changes it); `deploys night-queue run --yes` runs it by hand (`--now` also outside the window).

- **One after the other, with the whole Mac**: the gate is off for these runs (`DEPLOYS_PERF_GATE=0`), the Mac stays awake (`caffeinate`), and a run that is on for the build cache (`deploys build-cache`) uses it. A new run starts only while the window is open; the rest waits for the next night. A run is ended after its time limit.
- **Results in the journal**: one line per run (platform `local`, the run's name, `ok` or `failed`); its output is a log under `night-queue/logs/` in the config folder. `deploys night-queue` lists the queue and the last results. A notification only when a run failed.
- **A failure becomes a fix order**: a prompt with the command and the end of its log (secrets masked) under `night-queue/fixes/`, and, for a folder on GitHub, a one-time task of `deploys tasks` that the tasks job sends to Claude with the account in use. `deploys night-queue autofix off` keeps only the file.
- The same command in the same folder is queued once. Nothing is deployed, merged or pushed by the queue.

## The app

The menu bar icon gets a green dot, a yellow triangle or a red square, so the level can be read without its colour; a
grey ring means there is no level now, and the menu says why (nothing measured yet, the last reading is over 3 minutes
old, or it names no level). Settings → General can show the load per core as a number instead. The menu shows the reason, the three biggest groups, the
number of Claude Code sessions and heavy checks, and whether a heavy check may start now. Settings → General →
"Show how full the Mac is" turns it off. Under "Docker" each running stack has a Stop item and each stack the guard
stopped has a Wake item; under "Processes" the hung, orphaned and unused trees come first, then the biggest others, each
with class, run time, memory and a Stop item. Nothing happens without that click.

The pill "Mac: …" in the main window names the level and, while the Mac is busy, what weighs most (the heaviest check, or
the biggest process under memory pressure), with the peak load of the last 30 minutes as a small line, the load, the
memory pressure as macOS judges it, and the age of the reading. The arrows compare the last 5 minutes with the 20 before:
load counts from 0.15 per core, swap from 0.25 GB, both from a fifth. In demo mode only the names of common tools are
shown as they are.

The panel behind it keeps the level and the reason at the top and shows four gauges (memory in use, load per core, swap, free disk),
coloured by the guard's own limits (`maxLoadPerCore`, `redLoadPerCore`, `maxSwapUsedMB` in perf.json, `minFreeGB` in
disk.json), the last 60 minutes as small charts with the limits as dashed lines, and the biggest consumers as bars.
The history comes from the agent: one line a minute in `perf/history.jsonl` in the config folder, the last 24 hours
kept (`DEPLOYS_PERF_HISTORY_SEC` sets another window, for tests). A switch over the charts picks 1 hour, 6 hours or
24 hours; a coloured strip shows the level of every minute, and moving over a chart names what filled the Mac in that
minute. Each line also carries the kernel pressure, the swap-out rate, the check weight, whether a heavy command could
start, the number of Claude Code sessions, the peak load and swap since the last line (`pk`; every status reading
notes its figures in `perf/peak.tsv`), the biggest groups (`g`) and the biggest processes (`top`). Lines from before
that have only the first seven keys; the charts handle both.

A line's `t` is UTC, `tz` the minutes this Mac was ahead of it. After a time without a line, the next one says how long (`gap`,
seconds) and why (`gw`): `sleep`, `restart`, or `agent` when the Mac was awake and the agent did not run. `clk` says by how many
seconds the clock was moved; when it was wrong by an hour or more for a while, the history from before comes back once it is
right again. `tc`, `fan` and `th` are the temperature (°C), the fan (RPM) and macOS's thermal state from the app's
`perf/thermal.jsonl`; `null` where there was no reading in the last 150 seconds.

Since the sensors were added, each line also has these keys; `null` always means "no value", never 0. All are read without `sudo`:

| Keys | What | From |
| --- | --- | --- |
| `cu` `cs` `ci` | CPU for programs, for the system, idle, in % over one second | `iostat` |
| `gpu` | busiest graphics unit, % | `ioreg` |
| `cmp`, `pi` `po` | MB the memory compressor holds; MB per minute paged in and out | `vm_stat` |
| `dr` `dw`, `ni` `no` | MB per second read and written; in and out over Wi-Fi and cable (not the VPN a second time) | `ioreg`, `netstat` |
| `np` `nt`, `up` | processes, threads (every 5 minutes), seconds since the start | `ps`, `top`, `sysctl` |
| `bat` `ac` `bw` `sw` | battery %, 1 on mains, watts into (+) or out of (-) the battery, watts of the whole Mac | `ioreg` |
| `lim` | CPU speed limit in %; 100 is no limit, `null` where macOS does not say (often on Apple silicon) | `pmset -g therm` |
| `spot` `tm` `xp` | CPU of Spotlight, Time Machine and XProtect, % of one core | `ps` |
| `sim` `tb` | open simulators and test browsers (every 5 minutes; age and MB of each in `perf/open.json`) | `ps` |
| `own` | CPU milliseconds the agent's run before this one used, with everything it started | `times` |

Rates are the mean since the line before, `null` after a gap over 5 minutes or a restart. Once a day the agent adds a line to
`perf/sizes.jsonl` (two years): MB written to the disks on the day before (`ssdMB`), TB written over the life of the SSD
(`ssdTotalTB`, only with `smartctl` installed), the size of all Docker images and of Docker's build cache (only while Docker runs)
and the build caches from `perf/caches.json`.

While the Mac is yellow or red, the agent looks at load and swap every 5 seconds instead of once a minute (a few milliseconds a
look); the line of the minute keeps the peaks (`pk`). `schema` in `perf/status.json` is the version of these files (2).

The agent writes `perf/hourly.jsonl` (a line per finished hour, 90 days) and `perf/daily.jsonl` (a line per day of this Mac's
calendar, `d`, two years). Besides the keys below, each has `miss` (minutes without a line) with the reasons in `why`, and `st`: least,
mean, most and P95 of load, swap, free memory, checks, swap-out rate, temperature, fan, `ci`, `gpu`, `dr`, `dw`, `sw`, `bat` and `lim`. A day that is put together from its
hours, because its minutes are gone, has no P95 (`null`). `deploys perf uninstall` first copies what was measured to
`perf/archive/<date>/`; the five newest copies stay, and the files themselves are not deleted.

7 and 30 days appear as soon as `perf/hourly.jsonl` holds an hour the app can read. Of each line it reads `t` (start of
the hour), `n` (minutes measured), `y` and `r` (minutes yellow and red), all four needed, and `lpc` (mean load per
core), `pk` (`l`, `s`: peak load per core and swap MB), `swap`, `free` (lowest), `checks` and `g` (mean MB per group).

Where nothing was measured the charts, the strip and the sums have a hole, and a sensor that gave nothing is left out,
never drawn as 0.

Lines over the charts mark deploys, speed rounds and started sessions, when the gate was closed for 3 minutes or more
(not over days), what the guard ended, what was paused or quit, stopped Docker stacks (from `perf/clean.log` and
`perf/relief-history.json`) and the last restart of the Mac; the legend counts them. The time the load brake was paused
by hand is hatched (the last pause; older ones leave no trace). A click on a spike shows what ran then: the level, load,
swap, pressure, checks, gate, sessions, the biggest processes and groups, and what happened within 5 minutes of it. The
click takes the highest value close by; another click closes it.

VoiceOver reads each chart's highest value, the limit and the gaps, and plays it as an audio graph.

While heavy commands wait at the gate, the panel and the window list them: the place in the line, how long they have
waited, why the gate is closed, and about how long it still takes, judged by how long it was closed in the last 24 hours.
The command is shown up to its first option, path or assignment; a wait started by the Claude Code hook does not know it.
When the agent is older than the app (its lines have no `adm`), the panel says so and how to update it.

### The performance window

⌥⌘P (or the window button in the panel) opens the same charts in large, with: tiles for today (minutes yellow and red,
peak load and swap, the longest time the gate was closed, how often you relieved the Mac), today as one line (level,
deploys, session starts, a restart), the memory of the groups as a stacked area, the week as a heat map (weekday by hour,
mean minutes yellow and red), and a table of every line with a filter. "Compare with" draws yesterday or the same
weekday of last week as a pale line; it needs `perf/hourly.jsonl`. Export writes every line of the chosen range as CSV
or JSON; a missing sensor is an empty field or a missing key.

"Replay a file …" in the window shows a `history.jsonl`, also one from another Mac, as if its time were now: in the pill,
the menu, the panel and the window, with a slider and a play button (a minute of the file every half second). Process
names that are not common tools are always replaced by demo mode's stand-ins. Only what is shown changes: whatever acts
on its own keeps reading the real figures, and the buttons that stop something are hidden until "End replay". The file
holds no reasons, deploys or sessions, so those stay empty; the limits are this Mac's.

### Relieve the Mac

While the Mac is overloaded (load per core over `maxLoadPerCore`, memory pressure or swapping, or macOS's thermal
state "serious" or worse), the panel shows "Relieve the Mac": a short list, ranked by what helps against the cause
(memory freed under memory pressure, CPU freed when the CPU is busy or hot), each line with what it frees and one
button. Nothing happens without a click; "Relieve now" runs the ticked lines after one confirmation that lists them.

| Suggestion | Button |
| --- | --- |
| An app not in front for 15 minutes with 300 MB or 10 % CPU | Quit, like ⌘Q (the same quit as "Quitting apps" above: unsaved documents ask first) |
| A dev server or test browser without a terminal; a check or `npm exec` helper without a Claude Code session above it | Pause (SIGSTOP for the tree), or Quit (`deploys perf reap --pid`); one that listens on a port (most dev servers): Quit only |
| An MCP server, anything with a terminal, a check under a live session | Quit only: a pause would hang the session or the terminal |
| An idle Docker stack | Stop (the same as under "Docker") |
| The busiest idle Claude Code session | Pause when it has no terminal (the Claude app's sessions), else "End …" with the usual question |
| Spotlight, Time Machine, photo analysis, downloads, iCloud Drive using CPU | A hint what you can do; no button, nothing needs admin rights |

Never suggested: the app in front, Claude, terminals, Xcode, the Simulator, Finder, the Dock, apps inside macOS,
Deploy Center, and the apps under "Never suggest …" (`"quitApps": {"neverSuggest": [bundle ids]}` in `perf.json`).
A pause frees CPU, not memory: macOS can compress or swap the paused memory out. Paused processes are listed with
Resume (and Quit) and resume on their own: one a minute once the Mac has been calm for 10 minutes, each after 30
minutes at the latest, and all when Deploy Center quits or starts again after a crash. The agent resumes them after the
30 minutes too, when the app is not running (`perf/relief-paused.json`, only the same process by its start time); the
cleanup passes leave paused processes alone. `deploys perf resume` lists them, `--yes` resumes them now. A small
history (`perf/relief-history.json`, the last 50, on this Mac only) shows what was paused or quit, when, and the load
and free memory 3 minutes later from `perf/history.jsonl`. The card itself measures again 30 seconds after a click and
shows load and free memory before and after. The "Never suggest" list shows since when an app is on it, takes a reason,
and asks after 30 days whether it is still needed (`perf/relief-never.json`); an app never leaves the list on its own.

### Cooling pad

The cooling card compares the Mac with and without a cooling pad. Once a minute the app writes the CPU temperature, fan
speed, thermal state and load to `perf/thermal.jsonl` (about a week, on this Mac only). Set "Cooling pad on" whenever
you put the Mac on or off the pad.

- **Comparison:** per load band the medians, the minutes behind each side and the range of the middle half. With too few
  minutes on a side the row says so. The first minutes after switching the pad or changing the place are left out.
- **Marks by hand:** where the Mac stands (desk, stand, lid closed, external display) and the room temperature. The room
  counts for 12 hours; with enough such minutes the card also shows the degrees above the room. The comparison can be
  limited to minutes with the same place.
- **Forgotten switch:** when the last 15 minutes are 8 °C or 500 RPM away from the hour before, at a similar load and
  the same place, the card asks whether the switch is still right. It never flips the switch on its own.
- **Charts:** temperature over time, temperature against fan speed, and for the last seven days the minutes macOS
  reported "serious" or "critical", with their share of the measured time. A missing sensor, a sleeping Mac or a day
  without readings is a gap, never 0.
- **Export:** the CSV has a column for the room and one for the place; what was not measured is empty.

## Reports from the history

```bash
deploys perf history --since 6h              # minutes green, yellow and red, the peaks, what filled the Mac
deploys perf history --since 1d --csv        # one row a minute, for a spreadsheet
deploys perf history --summary               # one line
deploys perf export --day 2027-01-15         # that day as mac-load-2027-01-15.html
```

`perf history` reads `perf/history.jsonl` (one line a minute, the last 24 hours) and, for a longer `--since`, the hours of
`perf/hourly.jsonl` that have no minute line, when that file is there (`--csv` has the minutes only). Minutes without a line are named with the
reason (asleep, restart, the agent did not run) and count as neither green nor red. Lines of an older version have
only seven keys: what they lack stays empty. `--json` gives the minutes, the shares, the peaks with their time, the
causes by group and the course in blocks of 10 minutes.

`perf export` writes one static page (no server, no request to anywhere) with the load, the level of every minute and
a table per hour. It holds no name of a project, program, folder or session, so it can be passed on. `--lang de` writes it in
German, `--out -` prints it.

### Who uses the Mac, and why it was full

```bash
deploys perf usage                    # today: sessions by title, projects, the biggest other apps, the share that is not Claude
deploys perf commands --days 7        # per kind of command: median, P95, CPU, peak RAM, gate weight
deploys perf causes --since 24h       # what caused the red minutes and load spikes
deploys perf at 14:32                 # what ran then
deploys perf builds                   # deploys with the load of the Mac at their start
```

The perf agent looks at all processes once a minute. The CPU time a process used since the last look goes to the Claude
Code session above it, else to Deploy Center, the Claude app or the app it belongs to. `perf usage` adds that up per session
and project (a worktree counts as its repo) with GB hours (memory held times time) and finished test runs; a running session
that needs nothing of this Mac is marked `cloud-fit` (`deploys cloud-fit`). A process that starts and ends between two looks
is not seen, so runs under a minute are mostly missing and a run's time is right to about half a minute. The CPU time of a
Docker build is spent in Docker's VM and shows there.

`perf commands` compares the weight the gate gives a run with what it measured (four busy cores are 1; over 4 GB count at least
2). From five runs on, a factor under 0.7 or over 1.3 is printed as a suggestion. The gate is never changed by it.

A minute that is red, or whose peak load is over `redLoadPerCore`, gets a cause: with busy cores the check runs of one kind in
one folder ("3x vitest in shop"), the session or the app with the most CPU time in that minute, else the group with the most
memory. Each goes to `perf/causes.jsonl` (14 days). The journal gets a line too, but one cause at most every
`causeEveryMin` minutes (`perf.json`, 30; 0 writes none).

`perf at` puts together the history line, the check runs, causes, the agent's log and the journal around a time. `perf builds`
keeps the load at the start of every deploy, from the app and the terminal alike, in `perf/journal-load.jsonl` (90 days); the
journal itself is hash-chained and stays as it is.

All of it stays on this Mac, readable by your user only: `perf/usage/<day>.json` and `perf/runs.jsonl` (35 days). They hold
session titles, app names and the last part of folders, no path, no command line.

### What the load brake and the protection brought

```bash
deploys perf gate-stats               # the load brake: how many commands waited, how long, time lost today
deploys perf balance --days 7         # what was stopped, paused and quit, and what it brought
deploys perf calibrate                # were check runs really slower on a yellow or red Mac?
```

Every heavy command that reaches `perf wait`, `perf gate` or the Claude Code hook leaves one line in `perf/gate.jsonl` (35 days):
when it came, how long it waited, light, normal or pool, the level then and at the end, how many were in line and how it ended
(started, `--fail-open` on a red Mac, exit 75, brake paused). No command and no folder. One that is killed while it waits leaves
none. The log changes nothing: the brake answers as before, also when the log cannot be written.

`perf gate-stats` suggests one more or one less for `maxChecks` when the last 24 hours have 20 minutes at the cap: one less when
the Mac was overloaded in a third of them, one more when it had room and commands waited all the same.

`perf balance` counts what is in the agent's log (hung runs, orphans, dev servers, paused runs, busy cores), MCP servers that run
but were not called, the share of the night window (`deploys night-queue`), and what the relief window of the app did. Ten
minutes after a pause or quit there, the agent notes the load three to five minutes later and whether a quit app was opened again
(`perf/relief-effects.jsonl`, 90 days). That is what happened afterwards, not proof of the cause.

`perf calibrate` compares each check run with the usual time (median) of the same command in the same folder on a green Mac; more
than 1.5 times that is slow. It names the lowest load at which half of the runs were slow (`maxLoadPerCore`) or took three times
as long (`redLoadPerCore`). All three only suggest; `perf.json` is yours to change.

### The load elsewhere: Prometheus, Claude Code, status line, reports

```bash
deploys perf metrics                  # Prometheus' text format
deploys perf advice                   # a full test run now or later, and why
deploys perf selftest                 # our figures next to what top says
```

`perf metrics` prints what the perf agent wrote last: level, load per core, memory, swap, disk, sessions, checks, the minutes per
level and the load brake over 24 hours, and today's CPU time for Claude, Deploy Center and the rest. The names all start with
`deploycenter_mac_`; no session, project, app or folder is in it. For node_exporter's textfile collector, every minute from cron:

```bash
deploys perf metrics > "$DIR/deploycenter.prom.new" && mv "$DIR/deploycenter.prom.new" "$DIR/deploycenter.prom"
```

`perf advice` measures now and answers as `perf wait --pool` would: later while the Mac is overloaded or when a full run does not
fit next to the checks that run, with the usual time of a test run and of a wait. Sessions ask it through the MCP tool
`deploys_perf` (`view: "advice"`, also `history` and `causes`).

`perf selftest` reads our figures and `top -l 2` at the same moment and puts them side by side: load, CPU, memory, compressor,
pages swapped out, processes. It ends with 1 when one differs more than allowed; a figure without a value is not counted. The last
line says when the perf agent ran and how much CPU its run used.

`deploys-prompt.sh --mac` puts "Mac yellow, load 2.1" into a prompt or the status line of Claude Code
([how](../integrations/prompt/README.md#the-load-of-the-mac)). `deploys evening` has three lines about the day (level and main
cause, load brake, the session with the most Mac time), `deploys report` the last 7 days against the 7 before, as figures only.
Both leave it out when the agent has no figures.

# Claude Code plugin

[Deutsch](README.de.md)

A walk-through with examples: [The Claude Code plugin: deploy only after your yes](https://deploycenter.app/guides/claude-code-plugin-deploy-only-after-your-yes/).

Deploy Center works with Claude Code. This plugin teaches Claude how the `deploys` CLI fits into
your work: after a push it says what is waiting to go live, it reads failed build logs and fixes
them, and it deploys only after you say yes. Nothing here turns auto-deploy back on.

Claude writes the code and fixes failed builds. You decide what ships.

## Install

You need Claude Code and the `deploys` CLI (it comes with [Deploy Center](https://deploycenter.app)).
In a Claude Code session:

```text
/plugin marketplace add Pschmetzer/deploy-center
```

```text
/plugin install deploy-center@deploy-center
```

On Claude Code v2.1.275 or later, one line does both:

```text
/plugin install deploy-center --marketplace Pschmetzer/deploy-center
```

From your shell: `claude plugin install deploy-center --marketplace Pschmetzer/deploy-center`
(v2.1.292 or later). `/plugin` > **Installed** lists it; `claude plugin details deploy-center`
shows what it loaded. More in [docs/CLAUDE-CODE.md](../../docs/CLAUDE-CODE.md).

## What it adds

| Part | Name in Claude Code | What it does |
|---|---|---|
| Skill | `deploy-center` | Claude loads it on its own when you push, deploy, or a build failed. The rules: never deploy without your OK; after a push run `deploys changed --json` and say what is waiting; on a failed build read `deploys logs <p>`, find the first error, fix it; explain why auto-deploy is off; use `deploys explain` when numbers look odd. |
| Command | `/deploy-center:deploys-waiting` | What is waiting to go live (`deploys changed --json`). Read-only. |
| Command | `/deploy-center:deploys-status` | What is building, live or failed (`deploys status --json`). Read-only. |
| Command | `/deploy-center:deploys-precheck <project>` | Before a deploy, read-only: what waits, the notes, the risk, secrets in the diff, the deploy window and freeze, CI, the plan. Ends with **ship now**, **check first** or **wait**. Never deploys. |
| Command | `/deploy-center:deploys-diagnose <project>` | After a failed build or deploy, read-only: the first error in the log, whether it is code, a dependency, settings or the platform, the commit that fits, and the fix it would make. Changes nothing. |
| Command | `/deploy-center:deploys-fix <project>` | Reads the build log and fixes the cause in the current repository. Never deploys. |
| Command | `/deploy-center:deploys-ship <project>` | Shows what would go live and the open points of your `deploys checklist`, asks "Deploy … now? (yes/no)", and deploys only on yes. |
| Command | `/deploy-center:deploys-incident <project>` | A live site errors or is down, read-only: who is on call, whether a deploy went live just before, the first runtime error, earlier outages, and one way out (roll back, fix forward, wait). Changes nothing. |
| Command | `/deploy-center:deploys-cost` | What the builds cost so far this month, where the month ends and what the next deploy would cost, as estimates (`deploys forecast`, `deploys plan`). Read-only. |
| Command | `/deploy-center:deploys-weekly` | The last 7 days, read-only: what went live with its pull requests, failures, flaky and slow builds, what waits, the month's cost, and one or two things worth fixing. |
| Command | `/deploy-center:deploys-sites [project]` | The production sites, read-only: the fifteen site checks in one run (`deploys site-check`), and the few problems worth fixing first, each with its fix in one line. Changes nothing. |
| Command | `/deploy-center:deploys-repos` | The GitHub repositories, read-only: security alerts, scanning, branch protection, Actions, runtimes, hygiene and bot pull requests in one run (`deploys repo-check`), and the gaps worth closing first. Changes nothing. |
| Command | `/deploy-center:deploys-notes <project>` | The release notes of what waits, and one or two sentences on what changes for users. |
| Command | `/deploy-center:deploys-rollback <project>` | Shows the last deploys, asks "Roll back … ? (yes/no)", and rolls back only on yes. |
| Subagent | `ship-reviewer` | Read-only: plan, notes and risk per project, then ship now / check first / wait. Never deploys. |
| Hook | PostToolUse on `git push` | One line after Claude pushes, for example `3 commits waiting on app-web: deploy when ready (deploys changed)`. |
| Hook | PreToolUse on a deploy | When Claude is about to run `deploys deploy`, `deploys deploy-changed --yes`, `deploys rollback` or another `deploys` command that changes something, the user is asked first; for a deploy with the risk and the deploy window in the question. [Details](#before-a-deploy-and-after-a-failure) |
| Hook | PostToolUseFailure on a deploy | After a failed deploy, one line that points Claude to `/deploy-center:deploys-diagnose <project>`. Runs nothing itself. |
| Command | `/deploy-center:deploys-sessions` | Lists the Claude Code sessions on this Mac (`deploys control list`) and says which are stuck. Changes nothing; ends a hung call only after your yes. Needs `session_control`. |
| Subagent | `session-watch` | Read-only check of stuck sessions. It proposes a message or an end of a hung call; it ends nothing without your yes. |
| Subagent | `build-doctor` | Read-only, Haiku: every project that fails right now, with the first error, its kind and the fix to make. Points to `/deploy-center:deploys-fix`. |
| Subagent | `cost-watch` | Read-only, Haiku: the month's build cost and projection, team budgets, Actions minutes, the most expensive projects. Sets no limit. |
| Subagent | `pr-queue` | Read-only, Haiku: open pull requests and what blocks each, green bot pull requests, previews to review, what waits to go live. Merges nothing. |
| Hook | SubagentStop (option `agent_runs`) | After every subagent run, writes repo, agent, model, tokens, an API-price estimate and the start of the answer to `agent-runs.jsonl` in Deploy Center's config folder, in the background; `deploys agents runs` and the app's Agents card show them. Local only. Off: `agent_runs` false or `DEPLOYS_AGENT_RUNS=off`. |
| Subagent | `build-learner` | Read-only, Haiku: the causes that keep breaking builds (failed builds, autofix hand-overs, conflict fixes, flaky and slow builds), turned into a pre-push checklist per project. |
| Subagent | `prepush-coach` | Read-only, Haiku: before a push, how far the branch is behind origin/main, which files merged pull requests changed too, and the checks to run first. Runs no check itself. |
| Hook | Session heartbeat (option `session_control`) | Writes one small file per session to `~/.config/deploys/control`, and hands a message from `deploys control send` to the session at its next step. Off by default. [Details](#session-control) |
| MCP | optional, not loaded | See [MCP server](#mcp-server). |

Plugin commands carry the plugin name, so type `/deploys` and pick from the menu. They are
written as skills (`skills/<name>/SKILL.md`), the format the docs recommend for new commands,
with `disable-model-invocation: true`: only you start them. The exception is `/deploys-sessions`, which
Claude may use to list sessions; anything more waits for your yes.

## The hook

[`scripts/after-push.sh`](scripts/after-push.sh) runs after each command of Claude's Bash tool and
ends at once unless the command was a `git push` (also `cd dir && git push` and `git -C dir push`;
not `git stash push`, `--dry-run` or a rejected push). An `if: Bash(git push *)` rule would miss
some of those, so the script filters. It finds the pushed remote's repo (`owner/name` on GitHub,
`gitlab.com/group/name` on GitLab), calls
`deploys changed --json`, and prints one line for the projects that deploy that branch of that
repository (a push to a feature branch says nothing):
to you as a notice (`systemMessage`), and to Claude as context, with "do not deploy unless the
user says so".

- **Read-only.** It calls `deploys changed --json` and nothing else.
- **Fast.** It gives up after 8 seconds after a push, 15 at session start (`DEPLOYS_HOOK_TIMEOUT`) and says nothing.
- **Silent** when `deploys` or `jq` is missing, the remote is not a git URL it knows, nothing is waiting,
  or the CLI does not answer. It always exits 0, so it never gets in the way of a push.
- **Optional.** Turn it off with the plugin option `push_reminder` (`/plugin` > Installed >
  deploy-center > Configure options) or `DEPLOYS_PUSH_REMINDER=off`.
- **One line per turn, if you want.** With the plugin option `push_summary` (off by default) or
  `DEPLOYS_PUSH_REMINDER=turn` a push only notes its repo and branch; when Claude's turn ends you get one line for all
  of them, and the hosts are asked once. Only you see that line, Claude does not. The notes are in
  `~/.config/deploys/push-turn/` and are deleted when they are read.
- **At session start too, if you want.** The plugin option `session_hint` (off by default, since it
  asks GitHub at every start) prints the same line when a session opens in a repository with
  waiting commits. `DEPLOYS_SESSION_HINT=off` turns it off for one shell.
- It finds `deploys` in `DEPLOYS`, then in `/Applications/Deploy Center.app` and
  `~/Applications/Deploy Center.app`, then on `PATH`. The plugin's `bin/deploys` puts a small wrapper on Claude Code's
  PATH that does the same for the skills, so someone who installed only the Mac app (the CLI is inside it)
  needs no PATH entry. A `deploys` you installed yourself is used when the app is not there.
- After a push, the line names a project whose newest build failed (`/deploy-center:deploys-fix <project>`), and
  says so when auto-deploy is still on for one of the projects instead of claiming the push did not go live.

## The worklog of a pull request

The skill [`deploys-worklog`](skills/deploys-worklog/SKILL.md) tells a session to note what it checked on a pull request
([deploys worklog](../../docs/WORKLOG.md)): rebased on `origin/main` (measured in the checkout), the type check, the tests,
with its model. Deploy Center shows it next to the pull request; when no "type check green" entry is there, only a quiet
line says so. No merge waits for it.

## The project memory at session start

[`scripts/session-state.sh`](scripts/session-state.sh) (SessionStart) hands Claude the memory of the project in the
session's repository ([deploys state](../../docs/STATE.md)): decisions, known errors and what fixed them, your rules and
the last log lines, at most about 40 lines (`DEPLOYS_STATE_LINES`). It reads one file on this Mac (the repository comes
from `git remote get-url origin`) and asks nothing online. Information only: it allows and refuses nothing. Silent when
the repository's projects have no memory. Turn it off with the plugin option `state_hint` or `DEPLOYS_STATE_HINT=off`.
A session adds a line with `deploys state <project> add decision|error|rule "…"` (or the MCP tool `deploys_state_add`).

## Before a deploy and after a failure

Two more hooks, both read-only, both on by default and each with its own switch.

- [`scripts/before-deploy.sh`](scripts/before-deploy.sh) (PreToolUse, Bash) finds a command that starts a deploy or a
  rollback through `deploys` (also behind `cd dir &&`, `bash -c`, and a platform word as in `deploys vercel deploy web`;
  `deploys deploy --dry-run`, `deploys rollback --dry-run` and `deploys deploy-changed` without `--yes` are not deploys). It answers **ask**: Claude Code shows its
  permission question, and the text names the project, `Risk: yellow (a lockfile changed).` from `deploys risk` and
  `Deploy window: closed (…)` from `deploys window`, plus a commit parked with `deploys park` that the deploy would take. It never answers *allow* and never *deny*, so your own permission
  rules stay as they are; it only makes sure a person sees the question. It waits at most `DEPLOYS_HOOK_TIMEOUT`
  seconds (8) for each read and asks without the extra line when the CLI does not answer. Off with the option
  `deploy_gate` or `DEPLOYS_DEPLOY_GATE=off`. Without `jq` nothing can be read, so every command that names `deploys` (or a
  rule of the gate), and every edit of a guarded file, is asked with a fixed question. The command is read word by word, so wrappers (`command`, `env`,
  `nohup`, `time`, `sudo`, `xargs`, `eval`), an option with a value (`deploys --config x deploy web`), `(…)` and `{ …; }`,
  `for`/`if` bodies and an unreadable program (`$D deploy web`, `$(which deploys) deploy web`) are all asked about. A
  second class asks before every other command that `deploys readonly` would refuse, also as `deploys <platform> <verb>`:
  `autodeploy allow`, `freeze clear|remove`, `ignore`, `unlock`, `limit <p> off`, `guard schedule off`, `cancel`, `autodeploy-on|off`, `verify` without `--no-rollback` (it may roll back), `autoship run --yes`,
  `prs run --yes`, `prepare run`, `guard`, `autofix`, `schedule`, `tasks` and so on, and `readonly off`. Commands that
  only read (`list`, `status`) and the dry runs the CLI honours pass. It also asks before a write (`sed -i`, `>`, `tee`, `mv`, `rm`) to
  `~/.config/deploys/{window,rules,ignored,overrides,vercel-repos,schedule}.json`,
  and before a command sets one of the MCP server's write rules or this gate (`DEPLOYS_MCP_ALLOW_DEPLOY`,
  `DEPLOYS_MCP_CONFIRM`, `DEPLOYS_MCP_MAX_DEPLOYS`, `DEPLOYS_MCP_MAX_PER_HOUR`, `DEPLOYS_MCP_ALLOW_PROJECTS`,
  `DEPLOYS_MCP_ALLOW_REPOS`, `DEPLOYS_DEPLOY_GATE`), as in `claude mcp add -e DEPLOYS_MCP_CONFIRM=client` or `export`:
  with `DEPLOYS_MCP_CONFIRM=client` the server would deploy without asking the human.
- [`scripts/before-config-edit.sh`](scripts/before-config-edit.sh) (PreToolUse, `Edit|Write|MultiEdit`) asks before
  Claude edits one of those same files with an editor tool, and before an edit of a settings or MCP file (`.mcp.json`,
  `~/.claude.json`, `settings.json`, a shell profile, a `.env`) whose new text names one of those write rules. Code and
  docs that name them (`.mjs`, `.md`, `.sh`) are left alone. Same switch as above.
- [`hooks/perf-gate.sh`](hooks/perf-gate.sh) is not part of the plugin's `hooks.json`: copy it to `~/.claude/hooks/`
  and add the entry `deploys perf hook` prints. It holds heavy commands (build, test, install; also behind `env`,
  `bash -c`, `sudo`, `npx -y`, `node_modules/.bin/`) until the Mac has room. Only a command that *is*
  `deploys perf gate|wait` passes unchecked. Settings: `DEPLOYS_PERF_GATE=0` (off), `DEPLOYS_PERF_LIB`,
  `DEPLOYS_PERF_MAX_WAIT` (default 10m), `DEPLOYS_PERF_HEAVY_EXTRA` (an extended regular expression for more commands)
  and `~/.config/deploys/heavy.txt` (one expression per line). With [`hook-log.sh`](../hooks/hook-log.sh) next to it
  in `~/.claude/hooks/` it writes a line when it blocks or holds a command 5 s or more, for `deploys hook-stats`.
- [`scripts/after-failure.sh`](scripts/after-failure.sh) (PostToolUseFailure, and PostToolUse for a deploy whose
  output has the CLI's own failure line, an `Error:` line or "build … failed", when `| tail` or `|| true` hid the exit
  code; "0 errors" or a commit "fix error handling" in a good deploy's output is no failure) tells you and Claude, in one line, that the deploy failed and that
  `/deploy-center:deploys-diagnose <project>` reads the log. It calls nothing, and the note to Claude says: do not deploy
  again, do not roll back, do not change code unless you say so. Off with the option `failure_hint` or
  `DEPLOYS_FAILURE_HINT=off`.

The project name from the command goes into those lines only when it is one plain word of letters, digits and `. _ : -`.
A user who runs a deploy by hand in the terminal is not asked: the hooks see only what Claude runs.

### After the ship command: a line when the build is done

The first time you run `/deploys-ship` in a session, Claude Code starts [`scripts/build-watch.sh`](scripts/build-watch.sh)
in the background (a plugin monitor, [`monitors/monitors.json`](monitors/monitors.json)). It reads
`deploys status --json --no-github` every 30 seconds and hands Claude one line when a build starts, finishes or
fails, so nobody has to ask. It starts and repeats no deploy, and ends 20 minutes after the last build, or after two hours.
`DEPLOYS_BUILD_WATCH=off` turns it off; `DEPLOYS_BUILD_WATCH_EVERY` and `DEPLOYS_BUILD_WATCH_IDLE` set the seconds.
Claude Code starts monitors only in interactive sessions.

## Session control

Option `session_control` (off by default; `DEPLOYS_SESSION_CONTROL=1` in the environment does the same) turns on two things. The first is a heartbeat: each session
writes a small JSON file to `~/.config/deploys/control/sessions/` with its folder, its state, the last
step and, while a Bash call runs, its command and start time. Nothing leaves the Mac, and the hook starts
nothing. `deploys control list` reads these files and marks a session stuck when one Bash call runs
for 20 minutes or more (longer for builds: `deploys control limit`), or no step came for 20 minutes. When
Claude Code tells you that a session waits for your answer to a permission question (the Notification hook),
the heartbeat notes it and the list marks the session `?`: it is not stuck, it waits for you, and Deploy
Center never answers for you. The second is the inbox: a message from
`deploys control send <session> <text>` reaches the session as context after its next tool call or
prompt. With `--stop`, the next tool call is denied with the message as the reason, so the session stops
and reports. When a session is about to end its turn, the message makes it go on once, never twice in a row.

- **A message is plain text.** The session reads it; nothing in it is run, and it never allows a tool call
  or approves a permission.
- **Ending a hung call** (`deploys control abort <session> --yes`, or `/deploy-center:deploys-sessions`
  after your yes) ends that call and its processes, and the session is told why. Without `--yes` it only lists them.
- **Limits.** An idle session (waiting for you) reads a message only once you type there: no hook runs before that. Cloud sessions cannot
  be reached, because their files are not on this Mac. The inbox files are readable by you only.
- **Old messages.** What you typed still arrives later and says how old it is. A stop is dropped after an hour if it
  would arrive with a new prompt, and after a day in any case. What Deploy Center wrote by itself (nudges, hints) is
  dropped after an hour. Dropped messages are listed in `deploys control log <session>`.

## Status line

Claude Code can show one line under the prompt from a command (`statusLine` in `~/.claude/settings.json`). The
prompt segment from [`integrations/prompt/`](../prompt/) fits there: `✗1 ⚙1 ⏳3` (failed, building, waiting), from a
cache, so the line never waits; nothing when everything is live. Copy `deploys-prompt.sh` to `~/.local/bin/` and add:

```json
{
  "statusLine": { "type": "command", "command": "~/.local/bin/deploys-prompt.sh" }
}
```

It only reads. With a status line of your own, call the script from it and add its output. `deploys-prompt.sh --mac` prints
"Mac yellow, load 2.1" while the Mac is busy ([details](../prompt/README.md#the-load-of-the-mac)).

## MCP server

The MCP server in `integrations/mcp/` (read-only tools `deploys_changed`, `deploys_status`,
`deploys_plan`, `deploys_explain`, `deploys_notes`, `deploys_logs`, `deploys_doctor`, the prompt
`ship-check`, the estimates `deploys_simulate` and `deploys_ledger`, and for sessions `deploys_control_list`, `deploys_control_log`, `deploys_control_history`,
`deploys_control_send` and `deploys_control_abort`, which asks you to confirm; deploy and rollback only with `DEPLOYS_MCP_ALLOW_DEPLOY=1`) is not started by the
plugin: a plugin may only point at files inside its own folder, and the server is not in it.
The Mac app ships it ready to run (with its packages) in its bundle, so no clone and no `npm ci`
are needed. Add it yourself once:

```bash
claude mcp add deploys -- deploys mcp
```

`deploys mcp` finds the server itself: in the Mac app's bundle, or in a clone after `npm ci` in `integrations/mcp`. Or put
[`mcp/deploys.mcp.json`](mcp/deploys.mcp.json) into a project's `.mcp.json` (it names the app in `/Applications`). When `deploys` is not on your `PATH`, give
its full path, for example `"/Applications/Deploy Center.app/Contents/Resources/deploys"`. The skill and commands work without it: they call the CLI.

## Files

```text
.claude-plugin/marketplace.json        (repo root) the marketplace: deploy-center
integrations/claude-code/
├── .claude-plugin/plugin.json         the manifest (name, version, the options push_reminder, push_summary, session_hint, state_hint, deploy_gate, failure_hint, session_control)
├── .claude-plugin/icon.png
├── skills/deploy-center/SKILL.md      the skill Claude loads by itself
├── skills/deploys-*/SKILL.md          the commands (waiting, status, precheck, diagnose, fix, ship, notes, rollback, sessions, incident, weekly, sites, repos, worklog, cost)
├── agents/ship-reviewer.md            the read-only review subagent
├── agents/session-watch.md            the subagent that looks for stuck sessions
├── agents/build-doctor.md             the subagent that diagnoses failing builds
├── agents/cost-watch.md               the subagent that reads build costs and budgets
├── agents/pr-queue.md                 the subagent that reads the pull request queue
├── agents/build-learner.md            the subagent that learns from failed builds
├── agents/prepush-coach.md            the subagent that checks a branch before a push
├── hooks/hooks.json                   PreToolUse and PostToolUse(Failure), matcher Bash (the scripts find the command); SessionStart
├── monitors/monitors.json             starts scripts/build-watch.sh with the first /deploys-ship
├── scripts/after-push.sh              the push hook (--session-start for the session hint, --turn-end for one line per turn)
├── scripts/build-watch.sh             a line when a build starts, finishes or fails
├── scripts/before-deploy.sh           asks before a deploy, with risk and window
├── scripts/after-failure.sh           points to the read-only diagnosis after a failed deploy
├── scripts/deploys-call.sh            finds a deploy in a Bash command (sourced by the two above)
├── scripts/session-beacon.sh          the session heartbeat and inbox (option session_control)
├── scripts/session-state.sh           the project memory at session start (option state_hint)
└── mcp/deploys.mcp.json               optional MCP config (the app's bundled server), not loaded by the plugin
```

## Tests

`integrations/tests/run.sh` runs [`integrations/tests/claude-code.sh`](../tests/claude-code.sh),
which checks both JSON files, `hooks.json` and every `SKILL.md` against the documented format
(and runs `claude plugin validate --strict` when `claude` is installed). It also runs shellcheck on the
hook, and runs the hook against a stand-in `deploys`, including without any `deploys` at all, where it
must print nothing. `integrations/tests/ops.sh` runs the two deploy hooks against stand-ins (they must ask before a
deploy, never allow, stay silent for anything else, and name a failed deploy) and checks the two new skills.

To try local changes: `claude --plugin-dir integrations/claude-code`.

## Docs this follows

- Plugins, components and layout: https://code.claude.com/docs/en/plugins/components
- `plugin.json`: https://code.claude.com/docs/en/plugins-reference (manifest reference)
- Marketplaces: https://code.claude.com/docs/en/plugin-marketplaces and https://code.claude.com/docs/en/plugins/marketplace-reference
- Installing: https://code.claude.com/docs/en/plugins/install
- Skills and slash commands (`SKILL.md`, `$ARGUMENTS`, `disable-model-invocation`): https://code.claude.com/docs/en/skills
- Hooks (PostToolUse, `systemMessage`, `additionalContext`): https://code.claude.com/docs/en/hooks
- Permission rule syntax used in `allowed-tools`: https://code.claude.com/docs/en/permissions
- MCP servers in Claude Code: https://code.claude.com/docs/en/mcp

Claude and Claude Code are trademarks of Anthropic. Deploy Center is not affiliated with Anthropic.

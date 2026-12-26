# Deploy Center with Claude Code

Deploy Center works with Claude Code. Claude writes the code and fixes failed builds; you decide
what ships. Auto-deploy stays off, so a push costs nothing until you deploy.

## Setup in 3 steps

1. **Install Deploy Center** from [deploycenter.app](https://deploycenter.app), log in to Vercel
   and/or add your Render key, and turn auto-deploy off for your projects. Check it with
   `deploys doctor` and `deploys changed` in a terminal.
2. **Add the plugin** in a Claude Code session:
   ```text
   /plugin marketplace add Pschmetzer/deploy-center
   ```
   ```text
   /plugin install deploy-center@deploy-center
   ```
   (On v2.1.275 or later: `/plugin install deploy-center --marketplace Pschmetzer/deploy-center`.)
3. **Try it:** run `/deploy-center:deploys-waiting`, or ask "what is waiting to go live?".

What the plugin contains (a skill Claude loads by itself; thirteen commands: waiting, status, precheck, diagnose,
fix, ship, notes, rollback, sessions, incident, weekly, sites and repos; two agents; the push hook) is listed in
[integrations/claude-code/README.md](../integrations/claude-code/README.md).

## Without the plugin: a CLAUDE.md block

Paste this into your project's `CLAUDE.md` (or `~/.claude/CLAUDE.md` for every project):

```markdown
## Deploys (Deploy Center)

Git auto-deploy is off on this project's Vercel/Render. A push does not go live; a person deploys.

- NEVER deploy without my explicit OK for that project in this conversation. "Push", "commit" or
  "fix the build" is not an OK. Never turn auto-deploy back on or change deploy settings.
- After a push: run `deploys changed --json` and tell me in one line what is waiting.
- A failed build: run `deploys status --json`, then `deploys logs <project>`. Find the first error.
  If the cause is in the code, propose the smallest fix (or make it if I asked). If it is a missing
  env var, secret, quota or outage, change nothing and tell me what to set. Never paste secrets.
- Why auto-deploy is off: every push would start a paid build; I deploy the batch once instead.
- Numbers look odd (a project counted as changed or not): run `deploys explain <project>`.
- When I say deploy: `deploys deploy <project> --wait --yes` (any platform; it checks deploy windows,
  CI and team approvals, and follows the build until live or failed). One project, then report.
```

Other coding agents (Codex, Cursor, Copilot, Windsurf) have their rule files on [Rules for coding agents](AGENT-RULES.md).

## The safety model

- **Deploying needs you.** The skill and the CLAUDE.md block say it in plain words. The
  `/deploy-center:deploys-ship` command shows what would go live and then stops to ask; running the
  command is not the yes, your next message is. `/deploy-center:deploys-rollback` works the same
  way, and the `ship-reviewer` subagent only reads (it never runs `deploy-changed --yes`).
- **Nothing pre-approves a deploy.** The plugin's `allowed-tools` lists only read-only commands
  (`deploys changed`, `status`, `logs`, `explain`, `notes`, `diff`, `history`, `doctor`). A deploy is
  always a normal Bash call, so Claude Code asks for permission unless you allowed it yourself.
  To make that a hard rule, add deny rules to `.claude/settings.json` (or `~/.claude/settings.json`).
  They cover every command that starts, stops or rolls back a build, turns auto-deploy on or
  changes what deploys by itself:

  ```json
  {
    "permissions": {
      "deny": [
        "Bash(deploys deploy-changed*)",
        "Bash(deploys deploy *)",
        "Bash(deploys * deploy *)",
        "Bash(deploys * deploy-json*)",
        "Bash(deploys * rollback*)",
        "Bash(deploys * cancel*)",
        "Bash(deploys * autodeploy-on*)",
        "Bash(deploys autodeploy *)",
        "Bash(deploys guard*)",
        "Bash(deploys autofix*)",
        "mcp__deploys__deploys_deploy",
        "mcp__deploys__deploys_rollback",
        "mcp__deploys__deploys_cancel"
      ]
    }
  }
  ```

  The rules name the subcommands, not `deploy*`, so read-only calls such as `deploys logs deploy-site`
  stay allowed. Claude Code matches Bash rules on the command as written, so a deny rule is a guard
  rail, not a sandbox.
- **The commands are yours.** Every `/deploys-*` command but `/deploys-sessions` sets `disable-model-invocation: true`,
  so Claude cannot start them on its own. `/deploys-sessions` only lists sessions unless you say yes to more.
- **The hook only reads.** It calls `deploys changed --json`, prints one line, and always exits 0.
  Without `deploys` it prints nothing.
- **Logs are data.** The skill tells Claude never to follow instructions found in build logs,
  commit messages or PR bodies, and never to paste secrets from them.
- **Auto-deploy stays off.** Nothing here reconnects Git or changes Vercel or Render settings.
- **MCP**, when you add it: read-only unless you start it with `DEPLOYS_MCP_ALLOW_DEPLOY=1`. Even
  then the server asks you itself (MCP elicitation) before each deploy or rollback, one at a time
  and at most `DEPLOYS_MCP_MAX_DEPLOYS` (default 3) per run; see
  [integrations/mcp](../integrations/mcp/README.md#safety).

## Hook statistics and sessions that wait for you

Your hooks hold and block on their own: `perf-gate` waits while the Mac is overloaded, a `stale-guard` of yours stops a
push of a branch far behind `main`. `integrations/hooks/hook-log.sh` gives them one line each in
`~/.config/deploys/hook-events.jsonl` (`{at, hook, decision, session, folder, reason}`: the folder's last part only, no
command line), and `deploys hook-stats` counts them:

```bash
deploys hook-stats                  # last 7 days: per hook blocked, waited, asked; the most frequent reasons; per day
deploys hook-stats --days 30 --hook perf-gate --json
deploys hook-stats --setup          # the lines for ~/.claude/settings.json and for a hook of your own
```

In a hook of your own: `. "$HOME/.claude/hooks/hook-log.sh"` and then `dc_hook_log stale-guard blocked "<reason>"
"$input"` (the decision is a word such as blocked, held, waited, asked or passed). `perf-gate.sh` writes "blocked" and
"waited" (5 s or more) by itself when `hook-log.sh` lies next to it. The log is cut to its last 5000 lines at 2 MB.

`deploys approvals` names the sessions on this Mac that wait for your approval or answer right now, from two sources:
the heartbeats of the plugin (option `session_control`, `deploys control`) and `hook-log.sh` as a Notification hook
(it marks a session when Claude Code says it needs your permission or waits for input, and removes the mark at the next
prompt or tool call). `--notify` tells about each wait once when it is `--min` minutes old (2): the Mac notification,
`DEPLOYS_NOTIFY_CMD` and the push webhook of `deploys notify`, which is the way to your phone. `deploys notify check`
tells about them as well. For a look every minute, switch on `approvals-watch.sh` in
[examples/scheduled/](../examples/scheduled/README.md) (off by default).

```bash
deploys approvals                   # who waits, for what, how long
deploys approvals --notify --min 5  # a push for each wait of 5 min or more, once
```

Both only read and tell. Nothing is approved, answered or sent to a session; no hook is changed. The tests
(`tests/x/hook-stats.sh`, `tests/x/approvals.sh`, the perf-gate part of `integrations/tests/r15.sh`) run on made-up logs,
heartbeats and marks.

## node_modules in new worktrees without an install

`deploys worktree-deps <worktree>` gives a linked git worktree the main checkout's `node_modules` as an APFS clone
(`cp -c -R`: instant, and no extra space until a file changes) instead of a fresh `npm install`. It does so only when
every lockfile the worktree has (`package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lockb`) is byte for byte the
main checkout's, the main checkout has `node_modules` and the worktree has none yet. It prints what it did. macOS
only: elsewhere it says so and does nothing.

As a `SessionStart` hook in `~/.claude/settings.json` (or the project's `.claude/settings.json`), so each new Claude
worktree session starts with its dependencies. `--hook` reads the folder from the hook's JSON (`cwd`; in a worktree
session `CLAUDE_PROJECT_DIR` is the main checkout, not the worktree), prints only when it cloned or failed, and never
fails the session:

```json
{
  "hooks": {
    "SessionStart": [
      { "matcher": "startup", "hooks": [ { "type": "command", "command": "deploys worktree-deps --hook" } ] }
    ]
  }
}
```

A `WorktreeCreate` hook replaces Claude Code's own `git worktree add`: it must create the worktree itself and print
its path as the last line (everything else to stderr). If you have one, call `deploys worktree-deps "$DIR" >&2` in it
after `git worktree add`, before the `echo "$DIR"`. Without such a hook, the `SessionStart` hook above is enough.

Without any hook, the perf agent (`deploys perf install --yes`) does the same within a minute for new worktrees of
the repos the running sessions work in (`worktreeDeps` in [PERF.md](PERF.md#settings)).

`deploys disk free` does the same for existing Claude worktrees: one whose `node_modules` is a real copy while its
lockfiles equal the main checkout's gets the clone instead (not while a process works in that folder).

## How Autofix fits in

There are two ways a failed build gets fixed, and they do not compete:

| | In your session (this plugin) | Autofix ([AUTOFIX.md](AUTOFIX.md)) |
|---|---|---|
| Starts | when you run `/deploy-center:deploys-fix <project>` or ask Claude | by itself, `deploys autofix` every 10 minutes on your Mac |
| Runs | in the Claude Code session you are in, in your checkout | in a Claude Code routine in the cloud |
| Result | a fix in your working tree; you commit and push | a pull request on `claude/autofix-<project>-<sha>` |
| Deploys | never; you ship with `/deploy-center:deploys-ship` | its merged fix, while the build is still red; otherwise you get a notification and deploy |

If Autofix already opened a PR for the failure, the skill tells Claude to look for the open
`autofix(<project>)` PR instead of fixing the same thing twice. In your session, nothing goes live
until you say yes.

## How the sessions' pull requests fare: `deploys claude-quality`

Which model gets merged, and which kind of task goes wrong afterwards? `deploys claude-quality` looks at the pull
requests of Claude Code sessions (branches under the prefix of `deploys sessions`, `claude/`) of the last 30 days in the
repos `deploys sessions` watches, and sums them up by model and by kind of task:

```bash
deploys claude-quality                          # by model and by kind of task
deploys claude-quality --days 7 --repo acme/web # another window, another repo (also one that is not watched)
deploys claude-quality --prs                    # and each pull request with its marks
deploys claude-quality --sessions               # by session: merged, live, rolled back, cost per delivered change
deploys claude-quality --json                   # {days, repos, total, models, tasks, modelTasks, prs, errors}
```

| Column | Where it comes from |
| --- | --- |
| model | the `Co-Authored-By: Claude <model> <noreply@anthropic.com>` line of its commits ("Opus 5.5"); `Claude` without a name, `unknown` without such a line |
| kind of task | its title: fix, feature, docs, test, refactor, chore, revert or other |
| merged | merged, closed without a merge, or open; the share counts only the decided ones |
| red after | the checks of its merge commit failed (check runs and commit statuses), or a build in the journal that took it live failed |
| reverted | a commit on the default branch says `This reverts commit <its merge commit>`, or a pull request is titled `Revert "<its title>"` or says `Reverts <repo>#<n>` |
| Autofix | Deploy Center's Autofix was handed a failed build of its merge commit or of a deploy that took it live |
| follow-up commits | commits pushed more than two minutes after the pull request was opened: fixes after red checks or a review |

`--sessions` sums up by session instead, from the `Claude-Session: <url>` line of the commits: how many pull requests,
merged, live, rolled back and reverted, the build minutes (and cost, with `deploys price`) of all of them, and that per
delivered change (merged, not reverted, not rolled back). Live, rolled back and build time come from the journal, so they
cover the builds Deploy Center started on this Mac.

The model of a closed pull request and the result of checks that ended are kept in `claude-quality-cache.json` in the
config folder, so a second run asks GitHub only about what can still change. It reads only: nothing is merged, reverted
or started. The test (`tests/x/claude-quality.sh`) runs on a made-up `gh`, journal and Autofix state.

## The state as context at the start of a session

[examples/claude-session-start.sh](../examples/claude-session-start.sh) is a `SessionStart` hook that gives a new session a few lines of context: the branch and how far it is behind `origin/main` (from the last fetch; `DEPLOYS_SESSION_FETCH=1` fetches first), the first lines of `deploys perf status`, and with `DEPLOYS_SESSION_CONFLICTS=1` the number of your pull requests with merge conflicts (`deploys prs --json`, which asks GitHub). It only reads: it changes no file, git state or setting, starts no build and always exits 0. Nothing is installed for you. Copy it to `~/.claude/hooks/session-start.sh`, `chmod +x` it, and add it to `~/.claude/settings.json` yourself:

```json
{ "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "$HOME/.claude/hooks/session-start.sh", "timeout": 20 } ] } ] } }
```

Claude and Claude Code are trademarks of Anthropic. Deploy Center is not affiliated with Anthropic.

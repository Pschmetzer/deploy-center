# pre-push hook

[Deutsch](README.de.md)

A walk-through with examples: [See how many builds a git push starts, before it does](https://deploycenter.app/guides/see-how-many-builds-a-push-starts-before-you-push/).

Before a push, the hook says how many builds the push would start on projects that still deploy
on push:

```
deploys: this push starts 2 build(s), auto-deploy is still on for:
  vercel  site  (production, branch main)
  render  api  (production, branch main)
```

The hook knows how each platform reacts to a push. Vercel, with Git connected, builds every
branch you push: the production branch as production, any other branch as a preview. Render
builds only the branch it is set to. Which platforms build every branch comes from `deploys providers --json`
(the ones with previews: Vercel, Cloudflare Pages, AWS Amplify); a new provider needs no change here. A project
counts when its repo is the remote you push to.

```bash
integrations/hooks/install.sh path/to/repo              # or run it inside the repo without a path
integrations/hooks/install.sh path/to/repo --uninstall  # take it out, put the old hook back
```

A `pre-push` hook the repo already has is not overwritten: it is kept as `pre-push.local` and runs first, with the
same arguments and refs, and when it says no the push stops as before. A repo that runs its hooks from
`core.hooksPath` (husky, lefthook, a shared folder) is left as it is: the script prints the one line to add to that
tool's `pre-push` hook. By hand, without keeping an earlier hook:
`cp integrations/hooks/pre-push .git/hooks/pre-push && chmod +x .git/hooks/pre-push`.

| Setting | |
|---|---|
| (none) | Warn, then push. |
| `git config deploys.prepush.block true` | Stop the push when it would start builds. `git push --no-verify` goes anyway. |
| `git config deploys.prepush.agentBuildsPerDay 10` | A daily build budget for agent branches (`claude/`, `cursor/`, `codex/`, `copilot/`, `devin/`; other prefixes in `DEPLOYS_AGENT_BRANCHES`): the builds their pushes start are counted per day in `<config>/agent-builds.json` (`DEPLOYS_CONFIG`, else `~/.config/deploys`), and a push says "3 of 10 build(s) today" or that it is over. `DEPLOYS_AGENT_BUILDS_PER_DAY` does the same. |
| `git config deploys.prepush.blockOverBudget true` | Stop a push of an agent branch over that budget. `git push --no-verify` goes anyway. |
| `git config deploys.prepush.skip true` or `DEPLOYS_PREPUSH=off` | Do not check. |

If `deploys` or `jq` is missing, the remote is not on GitHub, or something fails, the push goes
ahead without a word. The check reads both platforms (no GitHub calls), so expect a few
seconds. After `DEPLOYS_PREPUSH_TIMEOUT` seconds (default 20) it gives up and lets the push go.

## hook-log.sh: a line per hook decision, and sessions that wait for you

[`hook-log.sh`](hook-log.sh) is for Claude Code hooks, not for git. Sourced by a hook of yours
(`. "$HOME/.claude/hooks/hook-log.sh"`, then `dc_hook_log <hook> <decision> "<reason>" "$input"`) it appends one line to
`~/.config/deploys/hook-events.jsonl` for [`deploys hook-stats`](../../docs/CLAUDE-CODE.md). Run as a Claude Code hook
for Notification, UserPromptSubmit, PreToolUse and SessionEnd, it marks a session that waits for your permission or
input and removes the mark when it goes on, for `deploys approvals` (a push to your phone with `--notify`).
`deploys hook-stats --setup` prints the settings entries. It never blocks or allows anything and always exits 0.

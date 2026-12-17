# Rules for coding agents

[Deutsch](README.de.md)

Copy-paste rules that tell a coding agent in your own repo how to use `deploys`: what to read, and that it starts
nothing unless you ask. For Claude Code there is the plugin ([../claude-code](../claude-code/README.md)); these are
for the others.

| File | For | Copy it to |
|---|---|---|
| [.cursor/rules/deploy-center.mdc](.cursor/rules/deploy-center.mdc) | Cursor | `.cursor/rules/deploy-center.mdc` in your repo |
| [AGENTS.snippet.md](AGENTS.snippet.md) | Codex, Windsurf, Zed, Jules and others that read `AGENTS.md` | the end of your repo's `AGENTS.md` |

The rules are advice to the agent, not a lock. `deploys deploy`, `rollback` and `cancel` act as soon as they run;
only `deploy-changed`, group runs and restores wait for `--yes`. A lock for an agent is the MCP server: read-only
unless `DEPLOYS_MCP_ALLOW_DEPLOY` is set, and then it asks for each start.

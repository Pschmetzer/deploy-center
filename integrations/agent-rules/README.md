# Rules for coding agents

[Deutsch](README.de.md)

Copy-paste rules that tell a coding agent in your own repo how to use `deploys`: what to read, and that it starts
nothing unless you ask. For Claude Code there is the plugin ([../claude-code](../claude-code/README.md)); these are
for the others.

| File | For | Copy it to |
|---|---|---|
| [.cursor/rules/deploy-center.mdc](.cursor/rules/deploy-center.mdc) | Cursor | `.cursor/rules/deploy-center.mdc` in your repo |
| [AGENTS.snippet.md](AGENTS.snippet.md) | Codex, Windsurf, Zed, Jules and others that read `AGENTS.md` | the end of your repo's `AGENTS.md` |

The rules are advice to the agent, not a lock: what keeps a build from starting is `deploys` itself (no start
without `--yes`), and for the MCP server `DEPLOYS_MCP_ALLOW_DEPLOY`.

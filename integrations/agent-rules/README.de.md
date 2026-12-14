# Regeln für Coding-Agenten

[English](README.md)

Regeln zum Kopieren, die einem Coding-Agenten in deinem eigenen Repo sagen, wie er `deploys` nutzt: was er lesen
soll, und dass er nichts startet, solange du nicht darum bittest. Für Claude Code gibt es das Plugin
([../claude-code](../claude-code/README.de.md)); diese hier sind für die anderen.

| Datei | Für | Kopieren nach |
|---|---|---|
| [.cursor/rules/deploy-center.mdc](.cursor/rules/deploy-center.mdc) | Cursor | `.cursor/rules/deploy-center.mdc` in deinem Repo |
| [AGENTS.snippet.md](AGENTS.snippet.md) | Codex, Windsurf, Zed, Jules und andere, die `AGENTS.md` lesen | ans Ende der `AGENTS.md` deines Repos |

Die Regeln sind ein Rat an den Agenten, kein Schloss: Was einen Build am Start hindert, ist `deploys` selbst (kein
Start ohne `--yes`), und beim MCP-Server `DEPLOYS_MCP_ALLOW_DEPLOY`.

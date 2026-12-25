# Regeln für Coding-Agenten (AGENTS.md, Cursor, Copilot, Windsurf)

Die deutsche Fassung von [AGENT-RULES.md](AGENT-RULES.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Die [Claude-Code-Seite](CLAUDE-CODE.de.md) hat einen `CLAUDE.md`-Block. Andere Coding-Agenten lesen ihre eigene Regeldatei;
diese Seite hat dieselbe Regel für jeden. Kopiere den Block in die Datei, die darüber steht. Jeder Block sagt dasselbe: Ein Push
geht nicht live, und ein Agent deployt nie ohne dein ausdrückliches Ja in diesem Gespräch.

Die Dateien sind nur eine Bitte an den Agenten; sie halten keinen Befehl auf. Für eine harte Sperre nimm die Deny-Regeln auf der
[Claude-Code-Seite](CLAUDE-CODE.de.md) oder die Befehlsliste deines Werkzeugs.

## Codex und andere `AGENTS.md`-Leser: `AGENTS.md`

```markdown
## Deploys (Deploy Center)

Git-Auto-Deploy ist bei den Hostern dieses Projekts aus. Ein Push geht nicht live; ein Mensch deployt.

- Nie `vercel --prod`, `vercel deploy`, `netlify deploy`, `render deploy` oder einen anderen Hosterbefehl ausführen, der deployt.
  Deploys nur über `deploys`, und nur wenn die Nutzerin oder der Nutzer es für dieses Projekt in diesem Gespräch sagt.
  „Push“, „commit“ oder „behebe den Build“ ist kein Ja.
- Auto-Deploy nie wieder einschalten, Deploy-Einstellungen nie ändern.
- Nach einem Push `deploys changed --json` ausführen und in einer Zeile sagen, was wartet.
- Fehlgeschlagener Build: `deploys status --json`, dann `deploys logs <projekt>`, den ersten Fehler finden. Liegt die Ursache im
  Code, beheben. Fehlende Variable, Secret, Kontingent oder Ausfall: nichts ändern, sagen was zu setzen ist. Nie Secrets einfügen.
- Heißt es „deploye“: `deploys deploy <projekt> --wait --yes`, ein Projekt, dann berichten.
```

## Cursor: `.cursor/rules/deploy-center.mdc`

```markdown
---
description: Deploys nur über Deploy Center und nur nach ausdrücklichem Ja
alwaysApply: true
---

Git-Auto-Deploy ist bei diesem Projekt aus. Ein Push geht nicht live; ein Mensch deployt.

- Nie `vercel --prod`, `vercel deploy` oder einen anderen deployenden Befehl ausführen. Nur `deploys`, und nur nachdem im
  Gespräch „deploye“ für dieses Projekt gesagt wurde. „Push“ oder „behebe den Build“ ist kein Ja.
- Auto-Deploy nie wieder einschalten, Deploy-Einstellungen nie ändern.
- Nach einem Push `deploys changed --json` ausführen und in einer Zeile berichten, was wartet.
- Fehlgeschlagener Build: `deploys status --json`, dann `deploys logs <projekt>`. Ursachen im Code beheben; bei fehlenden
  Variablen, Secrets oder Ausfällen nichts ändern und sagen, was zu setzen ist. Nie Secrets einfügen.
```

## GitHub Copilot: `.github/copilot-instructions.md`

```markdown
## Deploys (Deploy Center)

Git-Auto-Deploy ist bei diesem Projekt aus. Ein Push geht nicht live; ein Mensch deployt.

- Nie `vercel --prod`, `vercel deploy` oder einen anderen deployenden Befehl ausführen. Deploys nur über `deploys`, und nur
  wenn es für dieses Projekt in diesem Gespräch verlangt wird.
- Auto-Deploy nie wieder einschalten, Deploy-Einstellungen nie ändern.
- Nach einem Push `deploys changed --json` ausführen und in einer Zeile sagen, was wartet.
- Fehlgeschlagener Build: `deploys status --json`, dann `deploys logs <projekt>`; Ursachen im Code beheben, bei fehlenden
  Variablen, Secrets oder Ausfällen nichts ändern und sagen, was zu setzen ist. Nie Secrets einfügen.
```

## Windsurf: `.windsurf/rules/deploy-center.md`

```markdown
---
trigger: always_on
---

Nie `vercel --prod` ausführen. Deploys nur über `deploys`, und nur nachdem im Gespräch „deploye“ für dieses Projekt gesagt
wurde. Ein Push geht nicht live: Auto-Deploy ist aus. Nie wieder einschalten, Deploy-Einstellungen nie ändern, nie Secrets
einfügen. Nach einem Push `deploys changed --json` ausführen und in einer Zeile berichten, was wartet.
```

## Was die Blöcke voraussetzen

- Auto-Deploy ist bei deinen Projekten schon aus (`deploys doctor` prüft es).
- Der Befehl `deploys` ist installiert ([CLI](CLI.de.md)).
- Dateinamen und Kopfzeilen folgen der Dokumentation des jeweiligen Werkzeugs zum Zeitpunkt des Schreibens; prüfe dort, wenn
  das Werkzeug die Datei nicht aufnimmt.

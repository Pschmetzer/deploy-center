# SwiftBar und xbar

[English](README.md)

Eine Anleitung mit Beispielen: [Deploys in Raycast, Alfred, SwiftBar und im Prompt](https://deploycenter.app/de/anleitungen/deploys-in-raycast-alfred-swiftbar-und-im-prompt/).

Ein Menüleisten-Plugin für [SwiftBar](https://swiftbar.app) und [xbar](https://xbarapp.com): die Zahl der Projekte,
die fehlgeschlagen sind, bauen oder warten, in der Menüleiste, für alle, die die CLI `deploys` ohne die Mac-App nutzen.
Es liest `deploys status --json --no-github` (keine GitHub-Aufrufe) und `deploys changed --json` (was wartet, ohne
ignorierte und schlummernde Projekte). Es deployt nichts.

| In der Menüleiste | Bedeutet |
|---|---|
| `✗1 ⚙1 ⏳3` (rot) | Bei 1 Projekt schlug der neueste Deploy fehl, 1 baut, bei 3 warten Commits; eine Zahl, die 0 ist, fehlt |
| `⏳3` | 3 Projekte warten, nichts schlug fehl oder baut |
| `✓` | Alles ist live |
| `Deploys ?` | Die CLI oder `jq` fehlt, oder kein Projekt ließ sich lesen; das Menü sagt, warum |

Das Menü listet die fehlgeschlagenen, bauenden und wartenden Projekte (das längste Warten zuerst, mit Commits und
Alter). Ein Klick zeigt das Projekt in Deploy Center (`deploycenter://select?project=…`); sein Untermenü öffnet das
Build-Log in der App oder die Website (`deploys open`). Ohne die Mac-App tun diese Links nichts; „Website öffnen“
geht trotzdem.

## Installieren

1. Installiere SwiftBar (`brew install --cask swiftbar`) oder xbar, dazu `jq` (`brew install jq`).
2. Kopiere `deploys.5m.sh` in den Plugin-Ordner, den du gewählt hast, und mach die Datei ausführbar:

   ```bash
   cp integrations/swiftbar/deploys.5m.sh ~/SwiftBar/ && chmod +x ~/SwiftBar/deploys.5m.sh
   ```

3. Lade die Plugins neu. Das `5m` im Dateinamen sagt, wie oft es läuft: `deploys.1m.sh` für jede Minute,
   `deploys.15m.sh` für alle 15 Minuten. Jeder Lauf liest GitHub einmal über `deploys changed`.

## Einstellungen

| Variable | Was sie tut |
|---|---|
| `DEPLOYS` | Die CLI, die läuft. Standard: die in Deploy Center.app, dann `deploys` im PATH. |
| `DEPLOYS_LANG` | `de` für deutsche Texte. Standard: aus `LANG`. |

SwiftBar liest Variablen aus den Umgebungseinstellungen des Plugins; in xbar setzt du sie in den Variablen des Plugins
oder oben in der Datei.

## Sicherheit

Das Plugin liest nur. Kein Menüpunkt startet einen Build, einen Deploy oder einen Rollback, und „Website öffnen“
führt `deploys open <plattform>:<name>` ohne Shell aus; nur Projektnamen aus Buchstaben, Ziffern, `.`, `_` und `-`
kommen in eine Menüzeile. Tests: `integrations/tests/run.sh` (ein Ersatz-`deploys`, kein Netz).

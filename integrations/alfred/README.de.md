# Alfred

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Deploys in Raycast, Alfred, SwiftBar und im Prompt](https://deploycenter.app/de/anleitungen/deploys-in-raycast-alfred-swiftbar-und-im-prompt/).

Ein Script Filter für [Alfred](https://www.alfredapp.com) (Powerpack): Tippe ein Schlüsselwort und sieh, welche Projekte
bauen, fehlgeschlagen sind oder warten: bauen und fehlgeschlagen aus `deploys status --json --no-github`, warten aus
`deploys changed --json`, also zählen ignorierte und zurückgestellte Projekte nicht als wartend. Er deployt nichts.

| Taste | Was passiert |
|---|---|
| ↵ | Das Projekt in Deploy Center (`deploycenter://select?project=…`) |
| ⌘↵ | Seine Website (`deploys open`) |
| ⌥↵ | Ein fehlgeschlagener Build: kopiert den ersten Fehler seines Build-Logs (`deploys logs`, Schlüssel maskiert die CLI) als Prompt für Claude Code, Cursor oder einen Chat |
| ⌃↵ | Ein wartendes Projekt: kopiert seine Release Notes (`deploys notes`: was gemergt, aber nicht live ist, als Markdown) |

Zuerst kommt, was baut, dann Fehlgeschlagenes, dann Wartendes, dann der Rest. Tippen filtert nach Namen.

## Was der nächste Deploy kostet

Ein zweiter Script Filter, `deploys-plan.sh` (Schlüsselwort `dcp`), liest `deploys plan --json`: Der erste Eintrag ist die
Summe („3 builds, about $1.20“), danach ein Eintrag je Projekt mit seinem Preis. Die Zahlen sind eine Schätzung (Minuten mal
der Satz, den du mit `deploys price set <provider> <usd>` setzt); ein Projekt ohne Preis wird getrennt gezählt. ↵ zeigt
das Projekt in Deploy Center. Er startet nichts. Richte ihn wie den ersten Filter ein, mit eigenem Schlüsselwort.

## Was ein Rollback täte

Ein dritter Script Filter, `deploys-rollback.sh` (Schlüsselwort `dcr`), zeigt einen Rollback vorab. Tippe einen Teil eines
Namens, ergänze ihn mit Tab („web “), und die Liste zeigt den Produktions-Deploy, der live ist („Live now“), den Deploy, auf
den die Produktion zurückginge, und die neuesten Deploys (Vorschauen markiert), aus `deploys history <project> 20 --json`.
Vercel und Render nennen genau den Deploy, den ihr Rollback wählt (`deploys rollback <project> --dry-run --json`); bei anderen
Hosts ist es der neueste frühere Produktions-Deploy eines anderen Commits, der live ging, eine Vermutung. Vorschauen und
fehlgeschlagene oder laufende Builds sind nie „live“ oder das Ziel. `--dry-run` wird nur gesendet, wenn `deploys help` es
nennt: Vor 0.17.0 gab die CLI es an den echten Rollback weiter. ↵ zeigt das Projekt in Deploy Center. Er rollt nichts zurück:
Ein Rollback geschieht in Deploy Center, Raycast oder der CLI, die vorher fragen. Richte ihn wie den ersten Filter ein, mit
eigenem Schlüsselwort.

## Kosten, Journal, Wächter und Seiten-Checks

Fünf weitere Script Filter, jeder nur lesend (sie starten, rollen und führen nichts aus):

| Skript | Schlüsselwort | Was es zeigt |
|---|---|---|
| `deploys-costs.sh` | `dcc` | Die Vercel-Kosten dieses Monats (`deploys costs 31`), dann jedes Projekt der letzten 7 Tage mit seinem Preis und, wo die Zahl bekannt ist, dem Preis eines Builds. ↵ zeigt das Projekt in Deploy Center. Alfred behält die Antwort 5 Minuten: Die CLI macht einen Abrechnungs-Aufruf am Tag. |
| `deploys-timeline.sh` | `dct` | Was in den letzten 7 Tagen geschah, das Neueste zuerst (`deploys timeline --json`): Deploys, Fehlschläge, Rollbacks, erzwungene Starts. Jedes Wort der Suche muss passen. ↵ zeigt das Projekt in Deploy Center. |
| `deploys-journal.sh` | `dcj` | Das Journal der letzten 90 Tage durchsuchen (`deploys journal export`): Jedes Wort der Suche muss in Projekt, Plattform, Ergebnis oder Text stehen. Das Neueste zuerst, höchstens 40. ↵ zeigt das Projekt, ⌘C kopiert die Zeile. |
| `deploys-guard.sh` | `dcg` | Ob der Wächter an ist, wann er zuletzt lief, was er tat, die laufenden Freigaben und ob Deploys gerade gesperrt sind (`deploys freeze`). Er führt den Wächter nie aus. |
| `deploys-sites.sh` | `dcs` | Die fünfzehn Seiten-Checks der Produktionsseiten (`deploys site-check`): zuerst die Summe, dann jeder Check, die mit Problemen zuerst, mit den Seiten, die einen Blick brauchen. ↵ öffnet die Anleitung zu dem Check, ⌘C kopiert seinen Befehl (`deploys tls-check` …). Alfred behält die Antwort 10 Minuten. |

Richte jeden wie den ersten Filter ein (Script Filter, `/bin/bash`, „with input as argv“, das Skript mit `"$1"`), mit eigenem
Schlüsselwort und einer Aktion **Open URL** mit `{query}` für ↵ (die Einträge von Kosten und Journal).

## Einrichten

Der schnelle Weg: den fertigen Workflow bauen und doppelklicken (braucht `python3`; auf dem Mac `xcode-select --install`).

```bash
integrations/alfred/build-workflow.sh     # schreibt ./DeployCenter.alfredworkflow
```

Er enthält alle hier beschriebenen Schlüsselwörter und Zusatztasten; die Skripte werden hineinkopiert, also nach einem Update neu bauen.
Wird `deploys` nicht gefunden, setze `DEPLOYS` in den Variablen des Workflows. Oder von Hand einrichten:

1. Alfred Preferences → Workflows → **+** → Blank Workflow, Name „Deploy Center“.
2. Füge **Inputs → Script Filter** hinzu: Schlüsselwort `dc`, Language `/bin/bash`, „with input as argv“, und als Skript
   `"/path/to/deploy-center/integrations/alfred/deploys-filter.sh" "$1"`.
3. Verbinde ihn mit **Actions → Open URL** mit `{query}` (für ↵).
4. Füge **Actions → Run Script** hinzu (`/bin/bash`, input as argv):
   `"/path/to/deploy-center/integrations/alfred/deploys-open.sh" "$1"`, und verbinde es mit dem Modifier ⌘.
5. Für ⌥↵: Füge **Actions → Run Script** hinzu (`/bin/bash`, input as argv) mit
   `"/path/to/deploy-center/integrations/alfred/deploys-error.sh" "$1"`, verbinde es mit dem Modifier ⌥ und seine Ausgabe mit
   **Outputs → Copy to Clipboard** mit `{query}`. Es nimmt denselben Ausschnitt wie `deploys ai`: ab 10 Zeilen vor der ersten
   Fehlerzeile, höchstens 80 Zeilen.
6. Für ⌃↵: dasselbe mit `"/path/to/deploy-center/integrations/alfred/deploys-notes.sh" "$1"`, verbunden mit dem Modifier ⌃ und
   mit **Copy to Clipboard**. Schlägt das Lesen der Notes fehl, wird nichts kopiert (nicht die halben Notes).

Die Skripte finden `deploys` in der App Deploy Center, dann im `PATH` (die Ordner von Homebrew werden ergänzt), oder in
`DEPLOYS`, wenn du es in den Umgebungsvariablen des Workflows setzt. Ein Deploy bleibt in Deploy Center, im Terminal oder in
Raycast, wo vorher gefragt wird. Die Suche steht in `find-cli.sh`, das jedes Skript aus seinem eigenen Ordner liest: Ein in
den Workflow-Ordner kopiertes Skript braucht `find-cli.sh` daneben.

Hier getestet: das JSON des Filters gegen ein Stellvertreter-`deploys` (`integrations/tests/run.sh`) und die Filter für Kosten,
Journal und Wächter mit `integrations/alfred/test.sh`. Nicht getestet: innerhalb von Alfred.

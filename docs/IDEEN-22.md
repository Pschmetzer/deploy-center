# Deploy Center – Ideen, Runde 22 (Sitzungssteuerung)

Ideen für `deploys control` (`lib/x-control.sh`), den Plugin-Hook `integrations/claude-code/scripts/session-beacon.sh`, die MCP-Werkzeuge `deploys_control_*` und `deploys doctor`/`morning`.
Gebaut auf Runde 18 (`IDEEN-18-control.md`) und den App-Runden 20–24; was dort steht, wird hier nicht noch einmal gebaut.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

Feste Grenzen für jede Idee: Nichts genehmigt je eine Berechtigungsabfrage, ändert die Rechte einer Sitzung oder führt Text aus einer Nachricht aus. `abort` bleibt nur mit Bestätigung (`--yes` in der CLI, Rückfrage im MCP-Server). Der Hook bleibt reines Shell plus jq, ohne Netz. Neues ist nur lesend oder eine Mitteilung.

## Auf einen Blick

1. Zusammenfassung trennt „wartet auf dich“ von „wartet auf deine Freigabe“: die erste Zeile von `control list` lautet „3 live, 1 stuck, 1 wait for your answer, 1 waits for you“. Beleg: heute zählt sie nur hängende und Freigaben; eine fertige Sitzung, die auf die nächste Aufgabe wartet, fehlt in der Zeile. Status: PR.

2. `deploys control count [--json]`: nur die Zahlen (`live`, `working`, `waiting`, `asking`, `stuck`, `pending`) als eine Zeile oder JSON, für Statusleisten, tmux und Widgets. Beleg: wer heute „wie viele hängen?“ in eine Statuszeile will, muss `list --json` mit jq zählen. Status: PR.

3. `deploys control list --waiting`: nur Sitzungen, die auf dich warten (Zug beendet oder Freigabe offen); Exit 1, wenn eine wartet, wie `--stuck`. Beleg: `--stuck` gibt es, die häufigere Frage „wer braucht mich?“ nicht. Status: PR.

4. `deploys control show <sitzung>`: alles zu einer Sitzung – Ordner, Zustand, seit wann, Schritte, laufende Bash-Aufrufe mit PID und Alter, Hänge-Grenze, ungelesene Nachrichten, die letzte Übergabe. Nur lesend. Beleg: heute braucht das `list --json`, `log` und `limit` zusammen. Status: PR.

## Verlauf

5. `deploys control history [--last N] [--folder name]`: beendete Sitzungen mit Ordner, Beginn, Dauer, Zahl der Werkzeugaufrufe und Aufträge. `clean` schreibt vor dem Löschen eine Zeile nach `<config>/control/history.jsonl` (nur für den Nutzer lesbar, höchstens 500 Zeilen); der Hook zählt dafür die Aufträge (`prompts`). Beleg: `clean` (auch nächtlich) löscht heute spurlos; „wie lange lief die Sitzung gestern im shop?“ bleibt offen. Status: PR.

## Melden, aber zur rechten Zeit

6. Ruhezeiten: `DEPLOYS_CONTROL_QUIET=22-7` – `control alert` meldet in dieser Zeit nichts und merkt sich die Hänger nicht als gemeldet, damit sie danach einmal kommen. Beleg: `watch --notify` läuft auch nachts weiter und weckt mit jeder hängenden Sitzung. Status: PR.

7. `control alert` meldet auch eine Freigabe-Frage, die länger als `--asking-min` (Standard 10) offen ist, einmal je Frage: „shop: wartet seit 12 Min auf deine Freigabe (im Terminal beantworten)“. Deploy Center beantwortet sie nicht. Beleg: die App kann das (Runde 21-app, 1), die CLI und `watch --notify` nicht. Status: PR.

## Ist es eingeschaltet?

8. `deploys doctor --text` prüft die Sitzungssteuerung: wann zuletzt ein Herzschlag kam (Hinweis, wenn seit 7 Tagen keiner kam: Plugin-Option `session_control` aus?), und ob Herzschläge und Postfächer nur für den Nutzer lesbar sind (FIX sonst). Ohne `control`-Ordner keine Zeile. Beleg: wer die Option nie einschaltet, sieht heute nur „No session has reported yet“. Status: PR.

## Für Agenten

9. MCP: `deploys_control_log` (was einer Sitzung übergeben wurde) und `deploys_control_history` (beendete Sitzungen), beide nur lesend und maskiert wie `deploys_control_list`. Beleg: ein Agent kann heute senden, aber nicht nachsehen, ob es ankam. Status: PR.

10. `deploys morning` nennt in einer Zeile hängende und wartende Claude-Code-Sitzungen („Claude Code: 1 stuck (shop), 2 wait for you“), nur wenn es welche gibt. Beleg: der Morgenbericht ist der Ort, an dem man liest, was liegen blieb. Status: PR.

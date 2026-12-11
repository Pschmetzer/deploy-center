# Deploy Center – Ideen, Runde 23 (Sitzungssteuerung)

Folgerunde zu `IDEEN-22.md`: was beim Bauen von Runde 22 auffiel. Gleiche Grenzen: nichts genehmigt eine Berechtigungsabfrage, ändert Rechte einer Sitzung oder führt Nachrichtentext aus; `abort` nur mit Bestätigung; der Hook bleibt Shell plus jq ohne Netz.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

1. Tab-Vervollständigung für `deploys control`: die Unterbefehle (`list count show send abort unsend log history clean watch alert limit`) in der Tabelle von `lib/completion.sh`. Beleg: `deploys control <Tab>` bietet heute nichts an. Status: PR.

2. `list --json` nennt je Sitzung `folder` (den letzten Teil von `cwd`). Beleg: CLI, App, MCP und Morgenbericht schneiden ihn heute je selbst aus dem Pfad. Status: PR.

3. `control watch` nimmt `--stuck`, `--waiting` und `--folder` und reicht sie an `list` weiter. Beleg: `watch` kennt heute nur `--stuck-min`; wer nur einen Ordner beobachten will, sieht alle. Status: PR.

4. MCP `deploys_control_list` bekommt `waitingOnly` (wie `stuckOnly`): nur Sitzungen, die auf den Menschen warten. Beleg: „wer braucht mich?“ ist für einen Agenten heute ein eigener Filter über alle Zeilen. Status: PR.

5. `control alert --waiting-min N` (aus, solange nicht gesetzt): eine Sitzung, deren Zug seit über N Minuten beendet ist, wird einmal gemeldet („shop: fertig, wartet seit 30 Min auf dich“). Beleg: wer nebenher arbeitet, merkt heute nicht, dass eine Sitzung längst fertig ist. Status: PR.

6. Der Hook zählt fehlgeschlagene Werkzeugaufrufe (`failures`, aus `PostToolUseFailure`); `show` und `history` nennen sie. Beleg: eine Sitzung, die zehnmal denselben Test scheitern lässt, sieht heute aus wie jede andere. Status: PR.

7. `control show` findet auch eine schon aufgeräumte Sitzung im Verlauf und zeigt deren Zeile. Beleg: nach `clean` sagt `show` heute „No session“, obwohl `history` sie kennt. Status: PR.

8. `control history --summary`: je Ordner Zahl der Sitzungen, Laufzeit gesamt, Werkzeugaufrufe und Fehlschläge. Beleg: „wie viel Claude-Zeit ging diese Woche in den shop?“ braucht heute jq. Status: PR.

Verworfen: „eine Nachricht an alle wartenden Sitzungen“ in der CLI – eine Sitzung, deren Zug beendet ist, ruft keinen Hook auf, bis jemand in ihr tippt; die Nachricht käme erst dann an.

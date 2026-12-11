# Deploy Center – Ideen, Runde 18 (Sitzungssteuerung)

Ideen für `deploys control` (`lib/x-control.sh`), den Plugin-Hook `integrations/claude-code/scripts/session-beacon.sh` und die MCP-Werkzeuge `deploys_control_*`.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

Feste Grenzen für jede Idee: Nichts genehmigt je eine Berechtigungsabfrage, ändert die Rechte einer Sitzung oder führt Text aus einer Nachricht aus. `abort` bleibt nur mit Bestätigung (`--yes` in der CLI, Rückfrage im MCP-Server). Der Hook bleibt reines Shell plus jq, ohne Netz.

## Hängt sie wirklich?

1. Hänge-Schwelle je Befehl: ein `xcodebuild` oder `docker build` darf länger laufen als ein Test. Eingebaute Schwellen (z. B. `xcodebuild` 45 Min) und eigene in `<config>/control/stuck.json`, gesetzt mit `deploys control limit <wort> <min>`; `list --json` nennt je Sitzung `stuckAfterMin`. Beleg: heute gilt eine Schwelle (`DEPLOYS_CONTROL_STUCK_MIN`, 20 Min) für jeden Befehl, ein langer Build ist darum immer „stuck“. Status: PR.

2. Wartezeit auf den Nutzer: `list --json` nennt `waitingS`, wie lange eine Sitzung im Zustand `waiting` schon auf eine Antwort wartet; die Textliste sagt „wartet seit 12 Min auf dich“. Beleg: heute steht dort nur „last step … ago“, auch wenn die Sitzung fertig ist und auf dich wartet. Status: PR.

3. Wartet auf eine Freigabe: der Hook hört auf das Ereignis `Notification` von Claude Code und merkt sich, wenn eine Sitzung auf eine Berechtigungsfrage wartet (`asking: {kind: "permission", since}`); `list` zeigt „wartet auf deine Freigabe“. Weil kein Hook meldet, wann eine Frage beantwortet wurde, gilt die Ausnahme nur bis zur Hänge-Schwelle des Befehls; danach kann es auch ein genehmigter, hängender Aufruf sein. Deploy Center genehmigt nichts, es zeigt nur, wo jemand klicken muss. Beleg: heute rät der Grund „an approval nobody gave“ nur. Status: PR.

## Sehen, ohne nachzufragen

4. `deploys control watch [--every S]`: druckt die Liste alle paar Sekunden neu (Standard 5 s), bis Strg-C; `--count N` für Skripte und Tests. Status: offen.

5. Mitteilung, wenn eine Sitzung hängt: `deploys control alert` schickt je hängender Sitzung einmal eine Mitteilung mit dem Ordnernamen („shop: ein Bash-Aufruf läuft seit 25 Min“), über den gewohnten Weg (`af_notify`, `DEPLOYS_NOTIFY_CMD`). Dieselbe Hänge-Episode meldet es nur einmal; `watch --notify` ruft es bei jedem Durchlauf. Status: offen.

6. CPU und Speicher je Sitzung: `list` nimmt `cpu` und `mb` aus `deploys local-sessions` (der Claude-Prozess und alles darunter) dazu; die Textliste zeigt sie in der Zeile. Beleg: ein hängender Test, der eine CPU voll auslastet, ist heute nicht von einem schlafenden zu unterscheiden. Status: offen.

## Aufräumen und Nachvollziehen

7. `clean` läuft in der nächtlichen Prüfung (`deploys nightly run`) mit: Herzschläge beendeter Sitzungen verschwinden ohne Zutun nach einem Tag. Status: offen.

8. `deploys control log <sitzung>`: was Deploy Center einer Sitzung wann übergeben hat und bei welchem Ereignis (aus `delivered-<id>.log`), nur lesend. Status: offen.

9. `deploys control unsend <sitzung>`: eine noch nicht abgeholte Nachricht zurückziehen; `list --json` nennt `pendingS`, seit wann sie wartet. Beleg: heute bleibt eine Nachricht an eine Sitzung, die nichts mehr tut, liegen und kommt Stunden später an. Status: offen.

10. Filter: `list --stuck` zeigt nur hängende Sitzungen (Exit 1, wenn eine hängt, für Skripte), `--folder <name>` nur die eines Ordners; das MCP-Werkzeug `deploys_control_list` bekommt `stuckOnly`. Status: offen.

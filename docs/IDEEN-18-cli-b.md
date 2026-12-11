# Deploy Center – Ideen, Runde 18 (CLI, Teil B: Planung, Team, Sicherungen, Sicherheit)

Zehn Ideen für die Kommandozeile, die in keiner anderen `IDEEN-*.md` stehen. Jede neue Funktion ist ein eigener Befehl in
`lib/x-<name>.sh` mit Test in `tests/x/`. Nichts davon startet einen Build, Deploy oder Rollback ohne `--yes`.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

## Planung
1. `deploys schedule skip-next` – den nächsten Lauf des täglichen Deploys (oder die nächsten N Tage, `--days 3`) auslassen, ohne `schedule daily` abzuschalten und neu einzurichten; `schedule status` nennt die ausgelassenen Tage. Beleg: `schedule` kennt nur `daily`, `off`, `status`; ein Feiertag heißt heute „aus und wieder an“. Status: PR.
2. `deploys agenda [--days 7]` – alles Geplante in einer Liste: täglicher Deploy, `deploy-at`, `prepare`, `nightly`, mit dem Hinweis, wenn eine Zeit in ein geschlossenes Deploy-Fenster fällt. Beleg: jede Planung hat ihr eigenes `status`, keine gemeinsame Sicht. Status: offen.
3. `deploys window test "fri 16:00"` – ob das Deploy-Fenster zu einer bestimmten Zeit offen wäre und welche Regel greift (für Planung und zum Prüfen einer neuen `window.json`). Beleg: `window` antwortet nur für „jetzt“. Status: offen.

## Team
4. `deploys oncall` – wer diese Woche Bereitschaft hat (`oncall.json`: Wochen oder Tage → Name), `oncall set`, `oncall now`, `--json`; `digest` nennt die Bereitschaft der Woche. Beleg: `owners` sagt, wem ein Projekt gehört, nicht wer gerade dran ist. Status: offen.
5. `deploys claim <p> "note"` – „ich kümmere mich“ für einen fehlgeschlagenen Deploy, mit Ablauf (Standard 4 h); `list` und `outages` zeigen den Vermerk, `claim --done` gibt frei. Beleg: ein offener Fehlschlag sagt nicht, ob schon jemand daran sitzt. Status: offen.

## Sicherungen
6. `deploys settings backup [--keep 14]` – die Einstellungen (wie `settings export`) als datierte Datei in einen Ordner, die ältesten über `--keep` gehen; `settings backups` listet sie; als Job einmal am Tag. Beleg: `settings export` schreibt eine Datei auf Zuruf, ohne Verlauf. Status: offen.
7. `deploys journal backup [--keep 30]` – eine Kopie des Journals, vorher `journal verify` (eine gebrochene Kette wird gemeldet, nicht still gesichert), älteste über `--keep` gehen. Beleg: das Journal hat Prüfung und Export, aber keine Sicherung. Status: offen.
8. `deploys settings diff <file>` – Feld für Feld, was sich gegenüber einer Sicherung oder einem Export geändert hat (nicht nur „changed“ je Datei). Beleg: `settings import` ohne `--yes` nennt nur Dateinamen. Status: offen.

## Sicherheit
9. `deploys limit <p> 3/h` – höchstens N Produktions-Deploys je Stunde oder Tag für ein Projekt; darüber verweigert `deploy` ohne `--force "why"`, das Journal sagt warum. Beleg: `lock` sperrt ganz, `budget` zählt Geld, nichts bremst eine Schleife aus Deploys. Status: offen.
10. `deploys rollback <p> --dry-run` – welcher Deploy das Ziel wäre: seine ID, sein Commit, sein Alter und ob er damals live war, bevor irgendetwas zurückgeht. Beleg: `rollback` hat kein `--dry-run`; `deploy` hat eins. Status: offen.

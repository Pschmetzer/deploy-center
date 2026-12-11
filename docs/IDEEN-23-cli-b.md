# Deploy Center – Ideen, Runde 23 (CLI, Teil B: wer, wann und was gesichert ist)

Zehn Ideen für die Kommandozeile, die in keiner anderen `IDEEN-*.md` stehen. Runde 21 hat Sperren, Limits und Checklisten
dorthin gebracht, wo man deployt. Diese Runde bringt Bereitschaft, Ansprüche (`claim`) und Sicherungen in die Übersichten,
und sie macht Zeiten genauer. Nichts davon startet einen Build, Deploy oder Rollback ohne `--yes`.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

## Wer ist dran

1. `morning` nennt, wer heute Bereitschaft hat (mit Tausch), und die offenen `claim`s mit Notiz. Beleg: `morning` liest Journal, PRs und Autofix; wer morgens liest, sucht die Bereitschaft in `oncall`. Status: PR.
2. `handover` nennt, wer jetzt Bereitschaft hat und wer als Nächstes ab wann, und die offenen `claim`s. Beleg: `handover` ist für die nächste Person gedacht, nennt sie aber nicht. Status: offen.
3. `deploys oncall at <YYYY-MM-DD>` – wer an einem Tag Bereitschaft hat, Tausch eingerechnet; `--json`. Beleg: `oncall list` zeigt Einträge ab einem Tag; wer einen bestimmten Tag wissen will, rechnet selbst. Status: offen.

## Sicherungen

4. `doctor --text` nennt das Alter der neuesten Journal-Sicherung: `ok` bis 14 Tage, sonst `FIX … -> deploys journal backup`; ohne Journal keine Zeile. Beleg: `journal backup` gibt es, aber nichts erinnert daran. Status: offen.
5. `tips` kennt `journal backup` und `journal restore`: ein Tipp, wenn es ein Journal, aber keine Sicherung gibt. Beleg: `tips` nennt nur Befehle, die Einstellungsdateien hinterlassen. Status: offen.
6. `lint` prüft die Felder von `limits.json` (`n/h`, `n/d`), `oncall.json` (Datum, Name, Tausch), `snoozed.json` (Zeitpunkt), `deploy-at.json` und `owners.json`, nicht nur die JSON-Syntax. Beleg: `lint` prüft diese Dateien heute nur auf gültiges JSON. Status: offen.

## Zeiten

7. `deploys snooze <p> --until <YYYY-MM-DD[THH:MM]>` – bis zu einem festen Zeitpunkt statt einer Dauer. Beleg: „bis Montag früh“ heißt heute Stunden ausrechnen. Status: offen.
8. `agenda --zones <a,b>` – jede geplante Zeit zusätzlich in anderen Zeitzonen (Standard: die aus `zones`). Beleg: `zones` zeigt Sperrzeiten in mehreren Zonen, `agenda` nur in der eigenen. Status: offen.
9. `deploys zones --at <HH:MM> [--date <YYYY-MM-DD>]` – eine Uhrzeit in allen Team-Zonen, mit dem Hinweis, ob das Fenster dann offen ist. Beleg: „18:00 bei uns, wie spät ist das drüben, und dürfen wir dann?“ braucht heute zwei Befehle und Kopfrechnen. Status: offen.
10. `failing` nennt einen offenen `claim` („Alex ist dran: Migration prüfen“) neben dem Fehlschlag. Beleg: `outages` zeigt Ansprüche, `failing` nicht; wer dort schaut, fängt dieselbe Arbeit noch einmal an. Status: offen.

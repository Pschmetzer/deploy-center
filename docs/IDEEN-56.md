# Ideen, Runde 56

Die offenen Punkte aus Runde 55: Exit-Codes, `deploy-json` im Journal, der Monat von `journal report` (Stand nach
Runde 55). Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|S] lib/standalone.sh — ein Provider ohne `deploys` (Raycast-Skripte, Tests) beendete einen falschen Aufruf mit 1; `deploys` selbst gibt dafür schon 2 (und bei `--json` den Fehler als JSON) → dieselbe Regel im Ersatz-`die`, dazu `die_usage`. Status: PR.
- [Bug|S] deploys — `deploys <p> deploy-json <name>` (so starten Raycast und VS Code) schrieb keine Journalzeile: der Start fehlte im Verlauf → „Started from the terminal (<id>)“ wie bei `deploy`; Previews und die App (sie schreibt selbst) ausgenommen. Status: PR.
- [Bug|S] deploys — `journal report` wählte den Monat nach Ortszeit, verglich aber mit UTC-Zeiten: am Monatsrand landete ein Abend im falschen Monat → jede Zeile nach Ortszeit eingeordnet; ein falsches `--month` ist ein falscher Aufruf (2). Status: PR.

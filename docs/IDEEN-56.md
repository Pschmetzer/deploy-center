# Ideen, Runde 56

Die offenen Punkte aus Runde 55: Exit-Codes, `deploy-json` im Journal, der Monat von `journal report` (Stand nach
Runde 55). Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] deploys, lib/*.sh — ein falscher Aufruf (`Usage: …`, `Unknown option …`) endete an rund 160 Stellen mit 1, docs/CLI.md verspricht 2; ein Skript konnte „falsch aufgerufen“ nicht von „fehlgeschlagen“ trennen → `die_usage` (Exit 2) überall außer in den Disk-Bibliotheken einer anderen Sitzung; `lib/standalone.sh` kennt `die_usage` für Provider ohne `deploys`. `--force` ohne Grund bleibt 1 (so getestet). Status: PR.
- [Bug|S] deploys — `deploys <p> deploy-json <name>` (so starten Raycast und VS Code) schrieb keine Journalzeile: der Start fehlte im Verlauf → „Started from the terminal (<id>)“ wie bei `deploy`; Previews und die App (sie schreibt selbst) ausgenommen. Status: PR.
- [Bug|S] deploys — `journal report` wählte den Monat nach Ortszeit, verglich aber mit UTC-Zeiten: am Monatsrand landete ein Abend im falschen Monat → jede Zeile nach Ortszeit eingeordnet; ein falsches `--month` ist ein falscher Aufruf (2). Status: PR.

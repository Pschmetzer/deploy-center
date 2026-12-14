# Ideen, Runde 38

Aus dem Code gelesen (Stand nach Runde 37). Die iPhone-App durch Lesen mit konkreten Eingaben (kein Swift unter
Linux). Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für
eine spätere Runde.

## ios

- [Bug|S] ios/App/DeployHistory.swift — Ziehen zum Aktualisieren des Build-Logs bricht den eigenen Abruf ab („Canceled.“), weil das Leeren die Ansicht mit `.refreshable` austauscht → beim Ziehen nicht leeren. Status: PR.
- [Bug|S] ios/App/PhoneStore.swift — „Abbrechen“ in der Live-Aktivität nach einem Kaltstart sagt „kein laufender Build“, weil die gespeicherte Liste den Build noch nicht kennt → ohne Build-Id neu lesen. Status: PR.
- [Bug|S] ios/App/PhoneStore.swift, ios/App/SettingsView.swift — ein am iPhone getippter Vercel-Token geht mit der Team-Id des Mac raus (403, die Vercel-Liste fällt aus) → das Team gehört zum Token, von dem es kommt. Status: PR.
- [Bug|S] ios/App/PhoneStore.swift — ein selbst gestarteter, fehlgeschlagener Deploy meldet sich nur passiv (die Id beginnt nicht mit `failed:`) → `failed:` bei einem Fehlschlag. Status: PR.
- [Privat|S] ios/App/SettingsView.swift — „Beim Öffnen entsperren“ lässt Projektnamen im Widget-Katalog, bis die Liste neu geladen ist → den Schnappschuss gleich neu schreiben. Status: PR.
- [Text|S] ios/App/PhoneStore.swift, AutopilotCard.swift, ProjectRow.swift, DeployHistory.swift — „1 projects“, „in 1 days“, „1 bauen“, „1 PR warten“ → Einzahl. Status: PR.
- [Bug|M] ios/App/Project.swift, ios/App/Clients.swift — ein neues Feld nach einem Update verwirft die ganze gespeicherte Liste und Historie (`keyNotFound` bei Feldern mit Standardwert) → `decodeIfPresent` mit Standard, Test mit altem JSON. Status: offen.
- [Bug|S] ios/App/Clients.swift — „Heute live“ nimmt bei Vercel den Build-Start, nicht wann er live ging → die Bereit-Zeit. Status: PR (Runde 42).
- [Bug|S] ios/App/DeployHistory.swift, RecentDeploysView.swift — zwei gleichzeitige Abrufe: der langsamere gewinnt → nur die neueste Antwort. Status: PR (Runde 42).

## cli

- [Privat|S] deploys (logs) — ein Ctrl-C während des Lesens lässt das ungeschwärzte Build-Log im Temp-Ordner → die Falle vor dem Lesen setzen. Status: PR.
- [Bug|S] deploys (logs, history) — `08` geht unverändert an den Anbieter, Render bricht ab („value too great for base“) → zur Basis 10 lesen. Status: PR.
- [Perf|S] lib/http.sh — nach dem letzten 429 wird trotzdem bis zu 60 s gewartet, dann aufgegeben → nach dem letzten Versuch nicht warten. Status: PR.
- [Bug|S] lib/digest.sh — „Busiest day“ und der Zeitraum sind UTC-Tage → Ortszeit. Status: PR.
- [Bug|S] deploys — `DEPLOYS_TEAM_LIB` und `DEPLOYS_SAVINGS_LIB` laden Code auch außerhalb der Tests → nur mit `DEPLOYS_TESTING=1`. Status: PR.
- [Bug|S] deploys, lib/completion.sh, lib/verify.sh — `history <p> --bogus`, `logs --id` ohne Wert (oder `--id --follow`), `completion ksh`, `watch --and`/`--timeout`/`--interval` mit falschem Wert enden mit 1 → 2. Status: PR.
- [Bug|S] lib/onmany.sh — `--dry-run=1` gilt nicht als Probelauf, eine unbekannte Option wird als Site-Name an den Anbieter geschickt → Probelauf; unbekannte Option ablehnen. Status: PR.
- [Robust|S] lib/team.sh, deploys — `DEPLOYS_TEAM_TTL=10m` macht die Team-Einstellungen unlesbar; `DEPLOYS_WATCH_EVERY=0` fragt ohne Pause → auf den Standard zurückfallen. Status: PR.
- [Bug|S] deploys (schedule every) — die gedruckte cron-Zeile für 45m oder 20h läuft nicht im genannten Abstand (`*/45` = :00 und :45) → der nächste Schritt, den cron genau hält, und das sagen. Status: PR.
- [Bug|S] deploys (deploy-changed) — `--dry-run --yes` endet mit 1 statt 2 → `die_usage`. Status: PR.

# Ideen, Runde 37

Aus dem Code gelesen (Stand nach Runde 36); die CLI-Punkte mit erfundenem Journal und ohne Netz nachgestellt,
die App-Punkte durch Lesen mit konkreten Eingaben (kein Swift unter Linux). Nichts davon startet einen Build,
Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

## app

- [Bug|S] app/StoreSiteCheck.swift — ein Zertifikat mit weniger als einem Tag Rest heißt „abgelaufen“ → abgelaufen nur, wenn das Ende vorbei ist; sonst „endet heute“. Status: PR.
- [Bug|S] app/PullRequests.swift, app/Sessions.swift — eine Auffrischung während eines laufenden Abrufs fällt weg; ein eben umgelegter Schalter springt minutenlang zurück → danach noch einmal lesen (wie SpeedWatch). Status: PR.
- [Bug|S] app/StoreReminders.swift — „Letzte Woche“ zählt beim Nachholen Dienstag bis Dienstag und in Wochen mit Zeitumstellung eine Stunde zu wenig → Montag bis Montag im Kalender. Status: PR.
- [Bug|S] app/PullRequests.swift — ein langsamer Konto-Abruf von vor dem Wechsel überschreibt das neue Konto → nur die neueste Antwort zählt. Status: PR.
- [Text|S] app/DeployInsights.swift — „for the 3th time“, „21th“ → englische Ordnungszahlen. Status: PR.
- [A11y|S] app/Accounts.swift — welches Konto aktiv ist, zeigt nur ein für VoiceOver verborgenes Häkchen → Wert „aktiv“. Status: PR.
- [Text|S] app/DoneToday.swift, app/DomainExpiry.swift, app/HistoryExtras.swift — „1 PRs“, „1 days“, „1 deploys“ → Einzahl. Status: PR.
- [Bug|S] app/HistoryExtras.swift — die Tageslinie setzt Marken an Umstellungstagen falsch (25 h: alles nach 23 Uhr am Rand) → durch die echte Tageslänge teilen. Status: PR.
- [Bug|M] app/ReportExtras.swift — die automatischen Wochen- und Monatsberichte heißen nach der laufenden Woche bzw. nehmen 30 Tage ab heute statt des Vormonats → den ganzen Vorzeitraum bauen und danach benennen. Status: offen.
- [Bug|M] app/Shipped.swift, lib/x-merges.sh — „Heute: N PRs gemergt“ zählt den UTC-Tag, „Heute erledigt“ den Ortstag → Ortstag. Status: offen.

## cli

- [Bug|S] lib/insights.sh — `journal restore --yes` verweigert sich, wenn die Kette des aktuellen Journals kaputt ist (der Hauptgrund fürs Zurückholen), obwohl die Sicherung schon da ist → die Kopie prüfen, nicht den Exit-Code. Status: offen.
- [Bug|M] lib/x-tasks.sh — am späten Abend fällige Aufgaben gehen nach Mitternacht verloren (Mac schlief, 429) → auch gestern prüfen. Status: offen.
- [Bug|S] lib/x-vulns.sh, lib/x-scan-alerts.sh — nur die ersten 100 offenen Alerts; `vulns --min critical` kann 0 statt 1 liefern → alle Seiten. Status: offen.
- [Bug|S] lib/x-flaky.sh, x-pairs.sh, x-since.sh, x-control.sh, x-ci-health.sh, x-ci-minutes.sh — `08`/`09` brechen ab, `010` gilt als 8 → zur Basis 10 lesen. Status: offen.
- [Bug|S] lib/x-tasks.sh, x-claude.sh, x-worktree-deps.sh — Test-Overrides gelten ohne `DEPLOYS_TESTING=1` → nur in Tests. Status: offen.
- [Robust|S] lib/x-codex.sh — ein abgebrochener `codex`-Lauf lässt Checkout und Worktree liegen → beim Beenden aufräumen. Status: offen.
- [Bug|S] lib/x-tasks.sh, x-checklist.sh, notes.sh, x-codex.sh — falsche Werte enden mit Exit 1 statt 2 → `die_usage`. Status: offen.
- [Doku|S] lib/x-tasks.sh, docs/CLI.md, lib/x-speed.sh — Organisationen nur bis 30; CLI.md nennt Grenzen, die es nicht gibt; Kopf von x-speed sagt „deploy an“ → korrigieren. Status: offen.

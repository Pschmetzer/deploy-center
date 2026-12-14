# Ideen, Runde 49

Team- und Pull-Request-Befehle: `lib/x-calendar.sh`, `owners`, `agenda`, `handover`, `cost-per-pr`, `review-queue`,
`pairs`, `overdue`, `checklist` (Stand nach Runde 48). Alle lesen nur, bis auf `owners set` und `checklist add`, die
eigene Dateien schreiben. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

- [Bug|M] lib/x-calendar.sh — „heute“ war der UTC-Tag; westlich von UTC fehlte am Abend die Sperre desselben Abends (Los Angeles, Sonntag 17:00: die 18:00-Sperre erst nächste Woche) → einen Tag zu jeder Seite rechnen, behalten, was vor höchstens einem Tag endete und in den gefragten Tagen beginnt. Status: PR.
- [Bug|S] lib/x-calendar.sh — `"days":["Sat"]` sperrt im Fenster, der Kalender zeigte nichts; `[]` hieß hier „jeden Tag“, im Fenster „keinen“ → wie `WINDOW_RULE`. Status: PR.
- [Bug|S] lib/x-owners.sh — `owners set Vercel:api` und `vercel:shop-*` wurden gespeichert, passten aber nie → Plattform klein schreiben, Präfix auch gegen `platform:name`. Status: PR.
- [Bug|S] lib/x-agenda.sh — eine beschädigte deploy-at.json beendete `deploys agenda` stumm mit Exit 5 → wie `deployat_load`: kein Plan. Status: PR.
- [Bug|S] lib/x-review-queue.sh — nur die ersten 100 offenen Pull Requests; `Acme/Web` und `acme/web` zweimal gefragt und doppelt gelistet → alle Seiten, ohne Groß-/Kleinschreibung. Status: PR.
- [Bug|S] lib/x-pairs.sh — `--within 00m` lief mit 0 Minuten, `1440m` wurde abgelehnt, `24h` nicht → nur Nullen ablehnen, bis 1440m. Status: PR.
- [Bug|S] pairs, overdue, checklist — falsche Aufrufe endeten mit Exit 1 statt 2 (docs/CLI.md) → `die_usage`. Status: PR.
- [UX|S] handover, cost-per-pr — „1 deploys, 1 failures“, „1 pull requests“ → Einzahl. Status: PR.

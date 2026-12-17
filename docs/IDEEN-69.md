# Ideen, Runde 69

Eine Suche im Hauptskript `deploys` (ohne `lib/` und `providers/`) und die offenen Punkte der Runden 67 und 68.
Geprüft und in Ordnung: `workflow_hits` (läuft in `xargs bash -c`, ohne pipefail), die Meta-Pipes (kleine
Eingaben), Guard-, Allow- und Kostenzeiten (UTC mit Absicht und so beschriftet); `deploys` vergleicht die
Plattform des Journals nirgends. Alle Änderungen in `deploys` halten die Zeilenzahl. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] deploys `triggers` — scheiterte das Lesen bei Vercel (nicht angemeldet, Rate-Limit, kaputte `vercel-repos.json`), endete die Subshell unter `set -e`: Render, Blueprints und Workflows liefen nie, der Bericht war `[]` („nichts löst Builds aus“) → eine Zeile „unchecked“ für Vercel, der Rest läuft. Status: PR.
- [Bug|M] deploys `autodeploy allow` / `revoke` — eine kaputte Allow-Datei beendete den Befehl unter gehaltenem Lock; die nächsten fünf Minuten sagte jeder Guard-Lauf „lock busy“ → der Lock wird freigegeben. Status: PR.
- [Bug|M] deploys `cert_days_left` — Division rundet zur Null: ein vor weniger als einem Tag abgelaufenes Zertifikat war „0 days, EXPIRES SOON“ → abgerundet (-1); `certs` zeigt „expired“ (offen aus Runde 67). Status: PR.
- [Bug|M] deploys `af_state` — ein kaputtes `autofix.json` gab einen rohen jq-Fehler, `autofix sync` meldete sogar Erfolg → klarer Fehler mit Datei. Status: PR.
- [Bug|M] deploys `scan_run` — `ls-files | grep -zq` endete früh; bei über 64 KB weiterer ungetrackter Namen (ein Build-Ordner) Exit 141, der Lauf galt als „clean“, neue Tests blieben liegen → `grep -c`, das bis zum Ende liest. Status: PR.
- [Bug|S] deploys `autofix` — die Grenze pro Projekt zählte „web“ auf Vercel und „web“ auf Render zusammen → pro Plattform (alte Einträge ohne Plattform zählen weiter). Status: PR.
- [Tweak|S] deploys `scan list` — die Zeiten in UTC ohne Hinweis → Ortszeit, wie `autofix list`. `journal report` nahm den UTC-Monat als Vorgabe, gruppiert aber nach Ortszeit → lokaler Monat. Status: PR.
- [Tweak|S] deploys, lib/rules.sh, lib/repos.sh, lib/prepare.sh, lib/savings.sh — „1 days“, „1 files“, „1 commits wait“, „1 branches hold“, „1 pushes“, „1 Vercel projects“ → Plural (offen aus Runde 68). Status: PR.
- [Bug|S] lib/autofixlocal.sh — ein Projektname mit Leerzeichen ergab einen Branch, den git ablehnt → Zeichen außerhalb von `A-Za-z0-9._-` werden Striche; der PR-Titel behält den Namen, `af_prs` findet beide (offen aus Runde 67). Status: PR.
- [Bug|S] deploys `guard_state` — ein kaputtes `guard.json` wird still ersetzt; es ist eine Zustandsdatei, es kostet höchstens `firstRunPending`. Status: offen.

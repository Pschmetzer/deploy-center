# Ideen, Runde 64

`attack-mode`, `purge`, `render-scale`, `render-job`, `autofix-stale`, `shortcuts`, `new-projects`, `comment-live`,
`maintenance`, `bursts`, `by-platform`, `savings-card`, `rollback-prs`, `provider-check` (Stand nach Runde 63).
Geprüft und in Ordnung: nichts davon startet, skaliert oder schaltet ohne `--yes`; `ghcache` (ETag, 304), `spikes`,
`double-builds`, `joblock`. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] lib/x-attack-mode.sh, x-purge.sh, x-render-scale.sh, x-render-job.sh — Attack Mode, Cache leeren, Instanzen und ein einmaliger Job standen als `live` im Journal: sie zählten als Deploys (`by-platform`, `digest`, `forecast`) und beendeten einen Ausfall → `other`, und der Job heißt nicht mehr „Started …“. Status: PR.
- [Bug|M] lib/x-autofix-stale.sh — antwortete GitHub nicht, hieß es „No open autofix pull request …“, Exit 0 → das Repo wird genannt, Exit 1. Status: PR.
- [Bug|M] lib/x-new-projects.sh — ein beschädigtes `seen-projects.json` galt als erster Blick: neue Projekte gingen unter, die Datei wurde überschrieben → Fehler, Datei bleibt. Status: PR.
- [Bug|M] lib/x-comment-live.sh — scheiterte jeder Kommentar, war es Exit 0; ein beschädigtes `comment-live.json` wurde zu `{}` und hätte doppelt kommentiert; ein PR ohne Titel hieß „#6 null“ → Exit 1, Fehler bei beschädigter Datei, kein „null“. Status: PR.
- [Bug|S] lib/x-attack-mode.sh — `--hours` ohne Grenze (zehn Jahre, oder ein Überlauf ins Negative) → 1 bis 168. Status: PR.
- [Bug|S] lib/x-shortcuts.sh — eine Zeile, die das Muster nicht ganz liest (`keys: shortcutFor(.reload)`), leerte die ganze bis dahin gelesene Liste → sie wird übersprungen. Status: PR.
- [Bug|S] lib/x-maintenance.sh — eine seltsame Antwort von Render (HTML, eine Liste) endete in einem jq-Fehler, Exit 5 → klare Meldung. Status: PR.
- [UX|S] lib/x-by-platform.sh — die erste Spalte war so breit wie der Titel (rund 50 Leerzeichen nach „Vercel“) → der Titel steht außerhalb der Tabelle. Status: PR.
- [UX|S] lib/x-bursts.sh — zu große `--factor`/`--min` waren Exit 1 statt 2; lib/x-savings-card.sh — „1 builds skipped“ → Einzahl. Status: PR.
- [Bug|S] lib/x-maintenance.sh — `off` und `on` ohne `--url` senden `uri:""`; ob Render damit eine eigene Seite aus dem Dashboard ersetzt, ist ungeprüft. Status: offen.
- [Bug|S] lib/x-rollback-prs.sh — `--to 2024` (ein Commit-Präfix aus Ziffern) wird als Deploy-Nummer gelesen. Status: PR (Runde 66).
- [Bug|S] lib/x-provider-check.sh — ein Eintrag `null` in der Liste eines Providers lässt die ganze Liste als unlesbar gelten. Status: PR (Runde 66).

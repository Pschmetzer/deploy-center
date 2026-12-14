# Ideen, Runde 61

`follow`, `asof`, `share`, `error-watch` und die zwei offenen Punkte aus Runde 60 (Stand nach Runde 60). Geprüft und in
Ordnung: `limit` (Name und Sperre, nicht die Plattform), `claim` (Ortszeit), `journal-check` (Sekundenbruchteile),
`tag-live` (nur mit `--yes`), `heatmap` (sagt UTC), Exit 2 bei falschem Aufruf in `actions-secrets` und `changelog`.
Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] lib/x-follow.sh — `follow` sah keinen echten Start: das Journal schreibt die Plattform als Namen („Vercel“, „Cloudflare Pages“), behalten wurden nur IDs („vercel“); nach `deploy-changed --yes && deploys follow` hieß es „Nothing was started“ → der Name wird zur ID. Status: PR.
- [Bug|M] lib/x-follow.sh — ein `watch` ohne Antwort fiel aus der Zählung („0 live“, Exit 0) → zählt als „unknown“. Status: PR.
- [Bug|M] lib/x-asof.sh — `asof 99999d`, `asof 1234567h`, `asof 2026-13-45` endeten still mit Exit 1 oder 5 (`set -e` in der Zuweisung) → falscher Aufruf mit Hinweis, Exit 2. Status: PR.
- [Bug|M] lib/x-share.sh — ließ sich ein einziges Projekt nicht lesen, fiel die ganze Warteliste weg, und der Text sagte „not read (--offline)“ ohne `--offline` → die gelesenen bleiben; ohne `--offline` heißt es „could not be read“. Status: PR.
- [Bug|M] lib/x-error-watch.sh — ein Laufzeit-Log, das sich nicht lesen ließ (Plattform ohne Laufzeit-Logs), hieß „0 new error lines“, Exit 0 → Fehler beim ersten Lesen. Status: PR.
- [UX|S] lib/x-error-watch.sh — die Uhrzeit der Zwischenzeilen war UTC ohne Hinweis → Ortszeit. Status: PR.
- [UX|S] lib/x-runtimes.sh — einen halben Tag vor dem Ende hieß es „in 0 days“, einen halben Tag danach „ok“ → „in 1 day“ und „SUPPORT ENDED …, today“ (offen aus Runde 60). Status: PR.
- [Bug|S] lib/x-is-live.sh — „live since“ nahm auch Zeilen eines gleichnamigen Projekts auf einer anderen Plattform (offen aus Runde 60) → nur die eigene Plattform, Name oder ID. Status: PR.

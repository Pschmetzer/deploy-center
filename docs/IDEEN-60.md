# Ideen, Runde 60

Die Prüf-Befehle `access-check`, `sitemap-check`, `page-weight`, `is-live`, `deputies`, `pin`, `actions-audit`,
`report` und `runtimes` (Stand nach Runde 59). Geprüft und in Ordnung: `slo`, `pr-size`, `preview-links`; jede
Zahl-Option der Dateien wird vor dem zweiten `shift` geprüft (außer in `deputies`). Wichtig: `deploys` läuft mit
`set -euo pipefail`; Tests mit `set +e` sehen ein vorzeitiges Ende nicht, die neuen Fälle laufen deshalb streng.
Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] lib/x-access-check.sh, lib/x-sitemap-check.sh — eine Startseite über 800 KB oder eine Sitemap über 5 MB (90 000 Adressen, weit unter der Grenze von 50 MB) beendete den Befehl still mit Exit 141: `tr | head -c` gab `tr` ein SIGPIPE, `pipefail` und `set -e` taten den Rest → `head` zuerst; robots.txt liest awk ohne `exit` zu Ende. Status: PR.
- [Bug|M] lib/x-page-weight.sh — der live Commit kam nie aus dem Journal: das Journal schreibt die Plattform als Namen („Vercel“), verglichen wurde mit der ID („vercel“); der Test hatte die ID im Journal → beides, ohne Groß/klein. Status: PR.
- [Bug|M] lib/x-is-live.sh — kein Repo hält den Commit: Text mit `--exit-zero` gab 1, `--json` ohne gab 0 → Text und JSON gleich, `--exit-zero` immer 0. Status: PR.
- [Bug|M] lib/x-deputies.sh — `deputies set team-web sam --until` ohne Datum endete still mit Exit 1 (zweites `shift` unter `set -e`) → falscher Aufruf mit Hinweis, Exit 2. Status: PR.
- [Bug|S] lib/x-pin.sh — ein Pin ohne `at` brach `pin` und `pin <projekt>` mit einem jq-Fehler und Exit 5 ab → „?“ als Datum. Status: PR.
- [Bug|S] lib/x-pin.sh — das Datum eines Pins war UTC (nach Mitternacht hieß es „gestern“) → Ortszeit. Status: PR.
- [Bug|S] lib/x-actions-audit.sh — `${{ github.event.pull_request.base.ref }}` in `run:` galt als PROBLEM (Exit 1); den Zielzweig wählt aber das Repo, nicht der Autor → nicht mehr; `head.ref` bleibt eins. Status: PR.
- [UX|S] lib/x-actions-audit.sh, x-access-check.sh, x-report.sh, x-runtimes.sh, x-sitemap-check.sh — „1 problems, 1 warnings“, „1 links, 1 buttons“, „1 deploys … 1 build minutes“, „1 days ago“, „of the first 1 addresses“ → Einzahl. Status: PR.
- [UX|S] lib/x-runtimes.sh — am Tag vor dem Ende des Supports heißt es „in 0 days“ (abgerundet). Status: PR (Runde 61).
- [Bug|S] lib/x-is-live.sh — „live since“ sucht im Journal nur nach dem Namen; ein gleichnamiges Projekt auf einer anderen Plattform kann das Datum liefern. Status: PR (Runde 61).

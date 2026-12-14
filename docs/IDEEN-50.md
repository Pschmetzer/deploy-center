# Ideen, Runde 50

Repo- und CI-Befehle: `lib/x-actions-audit.sh`, `stale-previews`, `stale-branches`, `repo-check`, `ci-health`,
`ci-minutes`, `actions-secrets`, `env-age`, `branch-protection`, `scan-alerts`, `repo-hygiene`, `deps-drift` (Stand
nach Runde 49). Geprüft: nur `ci-rerun` ändert etwas, und nur nach `--yes` oder Rückfrage; kein Geheimnis in Ausgabe
oder Befehlszeile. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

- [Bug|S] lib/x-actions-audit.sh — ein Workflow nur aus `run:`-Schritten (keine `uses:`-Zeile) beendete den Lauf unter `pipefail` stumm mit Exit 1, bei jedem weiteren Lauf wieder → `{ grep … || true; }`. Status: PR.
- [Bug|S] lib/x-stale-previews.sh — ein nicht lesbarer Pull Request (404, Rate-Limit) beendete den ganzen Befehl → „keine Antwort“, wie der Kommentar verspricht. Status: PR.
- [Bug|S] lib/x-stale-branches.sh — der Vergleich galt, solange der Branch auf denselben Commit zeigt; später in den Default-Branch gemergt blieb er „3 commits not merged“ → Schlüssel mit dem Kopf des Default-Branch. Status: PR.
- [Bug|S] lib/x-stale-branches.sh — mehr als 250 Commits voraus: das Datum war das des 250. Commits → das des Branch-Kopfs. Status: PR.
- [Bug|S] lib/x-stale-branches.sh — ein Pull Request aus einem Fork mit gleichem Branch-Namen versteckte den eigenen Branch → nur Pull Requests dieses Repos. Status: PR.
- [Bug|S] lib/x-repo-check.sh — eine unsaubere Ausgabe einer Teilprüfung beendete den ganzen Bericht → diese Teilprüfung „could not run“. Status: PR.
- [Bug|S] ci-health, ci-minutes, actions-audit, branch-protection, stale-branches, scan-alerts, repo-hygiene, deps-drift — `Acme/Web` und `acme/web` zweimal gelesen und gezählt → ohne Groß-/Kleinschreibung gruppieren. Status: PR.
- [Bug|S] lib/x-deps-drift.sh — `owner/repo#v2.1` zählte als Version 2 → wie andere Git-Angaben auslassen. Status: PR.
- [UX|S] ci-health, ci-minutes, actions-audit, stale-branches, actions-secrets, env-age, stale-previews, repo-check — „1 flaky runs“, „1 runs“, „1 warnings“, „1 days ago“, „1 repos have“ → Einzahl. Status: PR.

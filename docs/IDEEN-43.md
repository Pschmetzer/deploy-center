# Ideen, Runde 43

Doku und Website gegen den Code gelesen (Stand nach Runde 42). Die Prüfskripte waren grün; das hier fangen sie nicht.
Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine
spätere Runde.

- [Bug|S] deploys (`provider_cmd`) — `deploys fly|heroku|railway|koyeb|northflank|deno|ghpages|firebase deploy <x> --yes`, wie es 16 Doku-Seiten und ~18 Anleitungen zeigen, endet mit „Unknown option --yes“ → `--yes` bei Start, Promote und Rollback ist das Go, kein Provider sieht es. Keine neue Rückfrage. Status: PR.
- [Bug|S] providers/firebase.sh, heroku.sh, railway.sh — `rollback <x> --yes` nahm „--yes“ als Versions-Id und schickte einen echten Release-Aufruf → `--yes` kommt nicht mehr an, und eine Id mit „-“ am Anfang wird abgewiesen. Status: PR.
- [Bug|S] deploys (`deploy`) — `deploys deploy web --yes` (SAFE-DEPLOY, Sperren-Anleitung) endet mit „Unknown option“ → `--yes` wird angenommen. Status: PR.
- [Bug|S] deploys (`safe_name`) — GitHub Pages sagt selbst „use owner/repo“, aber `owner/repo` wird vor dem Provider abgewiesen → ein `/` auch für ghpages. Status: PR.
- [Doku|S] docs/CLAUDE-CODE.md, .de.md, integrations/claude-code/README*.md — „alle vier Befehle“ / „alle“ mit `disable-model-invocation`; es sind 13, und `/deploys-sessions` darf Claude absichtlich selbst nehmen (nur Auflisten erlaubt) → die Ausnahme nennen. Status: PR.
- [Doku|S] docs/SAFE-DEPLOY.md, .de.md — „mit `--json` immer 0“; bei unlesbarer window.json 2 → so sagen. Status: PR.
- [Doku|S] docs/CLI.md — `DEPLOYS_CLI_TIMEOUT`/124 gilt nicht für GitLab (`DEPLOYS_GITLAB_TIMEOUT`, ein zweiter Versuch, dann 1) → richtigstellen. Status: PR.
- [Doku|S] docs/CLI.md — doppelte Zeilen `DEPLOYS_PRSCHECK_MERGE_RETRY`, `DEPLOYS_PRS_CLONE_WAIT`, `deploys failing --all` → je eine. `DEPLOYS_TRASH_DIR` (Platte, andere Session) bleibt. Status: PR / offen.
- [Doku|S] docs/SAFE-DEPLOY.md — der Rollback nach einer fehlgeschlagenen Prüfung gilt für jeden Host, nicht nur `vercel|render`. Status: PR.
- [Doku|S] docs/TROUBLESHOOTING.md — die Überschrift zitiert „(not found: renamed or deleted?)“, der Code sagt „(not found: no <kind> "<id>"; renamed or deleted?)“; die Überschrift ist ein Anker der Website. Status: offen.

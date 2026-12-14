# Ideen, Runde 34

Aus dem Code gelesen (Stand 6b1cd84d) und, wo es ohne Konto ging, mit Fixtures oder kleinen Aufrufen nachgestellt.
Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

## providers

- [Bug|S] providers/railway.sh — Railways Status `SLEEPING` (laufender Dienst, der schläft) hat keine Phase, und `railway_rollback_target` findet den Live-Deploy nicht („nichts zum Zurückgehen“) → `SLEEPING` als `ready`, im Rollback-Ziel wie `SUCCESS`. Status: PR.
- [Bug|S] providers/heroku.sh, providers/railway.sh — `logs <p> 0` gibt das ganze Log aus (jq `.[-0:]`), `08` bricht mit „value too great for base“ ab → 0 ablehnen, Basis 10 erzwingen (wie `vercel_logs`). Status: PR.
- [Bug|M] providers/netlify.sh, providers/render.sh — Steht der Live-Deploy nicht unter den neuesten 20, nimmt das Rollback-Ziel den neuesten fertigen Deploy, nach einem früheren Rollback also den kaputten → ablehnen wie Vercel. Status: PR.
- [Bug|S] providers/cloudflare.sh — `success:false` ohne `errors[]` endet mit „Cloudflare GET /x: “ ohne Grund (die Rückfalltext-Kette greift nie, jq endet mit 0) → Anfang der Antwort zeigen. Status: PR.
- [Bug|S] providers/ghpages.sh — `alice/site` und `bob/site`: `deploys deploy ghpages:site` nimmt still das erste → Kurzname nur, wenn eindeutig, sonst beide nennen. Status: PR.
- [UX|S] providers/cloudflare.sh, providers/firebase.sh — Projekt- und Vorschaukanal-Liste hören nach 100 bzw. 5 Seiten still auf → sagen, dass die Liste dort endet. Status: PR.
- [Bug|S] providers/render.sh, providers/vercel.sh — `--sha --no-cache` schickt `--no-cache` als Commit, ein fehlender Wert gibt die rohe bash-Meldung → 7 bis 40 Hex-Zeichen verlangen (wie Coolify). Status: PR.
- [Robust|S] providers/render.sh — `render_latest` setzt die Dienst-ID ungeprüft in den API-Pfad → Zeichen prüfen wie `render_status`. Status: PR.

## cli

- [Bug|M] deploys (`ci_of`) — Schlägt nur einer der beiden GitHub-Aufrufe fehl (Check-Runs), entscheidet die Regel aus den Commit-Status allein: ein roter Lauf kann `green` werden, `--when-green` deployt → teilweise unlesbar heißt `unknown`. Status: offen.
- [Bug|S] lib/verify.sh — `--path`, `--url`, `--match` ohne Wert enden über `${2:?}` mit Exit 1/127 statt 3 („falsche Option“); 1 heißt dort „zurückgerollt“ → eigenes `die` mit Exit 3. Status: offen.
- [Bug|S] lib/x-evening.sh, lib/x-merges.sh, lib/x-security-txt.sh, lib/x-shipped.sh, lib/prs.sh, lib/sessions.sh — `DEPLOYS_NOW` gilt ohne `DEPLOYS_TESTING=1` und als Epoch, sonst überall nur im Test und als „fri 15:30 …“ → dieselbe Wache wie in `now_parts`. Status: offen.
- [Bug|M] deploys (rollback, cancel), lib/completion.sh — Die Vervollständigung bietet `rollback --yes --to`, `cancel --yes`; kein Parser kennt sie, `--yes` landet als Deploy-ID beim Anbieter → unbekannte `-*` ablehnen, Einträge streichen. Status: offen.
- [Bug|S] deploys (deploy) — `--sha` und `--ref` zusammen: `--ref` überschreibt still den genannten Commit → „--sha oder --ref, nicht beides“. Status: offen.
- [Bug|S] lib/locks.sh — `deploys lock web` ohne Grund endet, während die Dateisperre gehalten wird; das nächste `unlock` wartet 5 s und schreibt dann ohne Sperre → Grund vor der Sperre prüfen. Status: offen.
- [Bug|S] deploys (`check_args`) — `deploys logs web -f` meldet „Invalid name or id "-f"“, obwohl `logs` `-f` kennt → kurze Schalter wie lange überspringen. Status: offen.
- [Bug|S] lib/completion.sh — `deploy`, `watch`, `changed`, `notes` stehen doppelt in `flags_table`; die zweite Zeile (`--ref`, `--then`, `--why`, `--format`) wird nie erreicht → Zeilen zusammenlegen. Status: offen.
- [Bug|S] deploys (notes, diff) — `notes web --days 7`, `--format=slack`, `diff web --bogus` werden still übergangen → unbekannte Optionen ablehnen. Status: offen.
- [Bug|S] lib/x-deploy-at.sh — `2026-02-30` geht durch (BSD-`date` macht den 2. März daraus), „morgen“ ist `now + 86400` und trifft am 25-Stunden-Tag denselben Tag → Rundreise-Prüfung wie `x-snooze.sh`, morgen ab Mittag rechnen. Status: offen.

## integrationen

- [Sicherheit|S] integrations/mcp/server.mjs (`deploys_pr_lead`) — `owner/name#42` geht ohne `DEPLOYS_MCP_ALLOW_REPOS` an die CLI; jedes andere Repo-Werkzeug prüft die Liste → `checkRepoAllowed` vorher. Status: offen.
- [Bug|S] integrations/raycast — Läuft `deploy`, `rollback` oder „alle geänderten deployen“ in die Zeitgrenze, steht „nicht gestartet“; Builds können längst laufen, „nochmal“ startet einen zweiten → „Ergebnis unbekannt, erst den Stand ansehen“ wie in VS Code. Status: offen.
- [Bug|S] integrations/mcp/server.mjs (`checkArgs`) — Arrays werden nicht geprüft (`maxItems`, `items.pattern` bei `deploys_desktop_archive`); falsche IDs fallen still weg → prüfen und ablehnen. Status: offen.
- [Bug|S] integrations/docker/scheduler.sh — `--tick 0` dreht die Hauptschleife ohne Pause (100 % CPU) → 0 ablehnen. Status: offen.
- [Bug|S] integrations/mcp/server.mjs (`deploys_window_test`) — `next fri 16:00` wird abgelehnt, die CLI kennt es → `next ` vor dem Tag zulassen. Status: offen.

## website

- [Bug|S] site/de/vercel-build-kosten-rechner/, site/datenschutz.html, site/impressum.html — Links „Deploy Center“ und „Zurück“ zeigen auf die englische Startseite statt `/de/`. Status: offen.
- [A11y|S] site/guides/index.html — der deutsche Link „Anleitungen auf Deutsch“ auf der englischen Seite hat kein `lang="de"` (WCAG 3.1.2). Status: offen.
- [Bug|S] site/index.html — JSON-LD `SoftwareApplication` hat `isAccessibleForFree` doppelt. Status: offen.

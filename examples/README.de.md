# Beispiele

Die deutsche Fassung von [README.md](README.md).

Deployen ohne Mac: Das Skript `deploys` ist bash und läuft auch auf Linux, zum Beispiel in CI. Was getestet ist: Die
Skripte, die diese Workflows aufrufen (`deploys`, die Schritte der Action), laufen in den Tests dieses Repos mit einer
Ersatz-CLI. Was nicht: ein Lauf dieser Workflows auf GitHub gegen echte Konten. Führe jeden einmal von Hand aus und lies
das Log; melde bitte in einem Issue, was du findest.

| Datei | Was sie tut |
|---|---|
| [starter/](starter/README.de.md) | Der Anfang für ein eigenes Repo: `deploy-center.json`, der tägliche Deploy, „What this ships“ und gebündelte Abhängigkeits-Updates in einem Ordner zum Kopieren. Die Workflows bleiben aus, bis du sie einschaltest. |
| [daily-deploy.yml](daily-deploy.yml) | GitHub Actions: an jedem Werktag alles deployen, was Commits hat, die nicht live sind (`deploys deploy-changed --yes`). Von Hand gestartet zeigt es nur die Liste. Es lädt das CLI-Tarball eines festgelegten Releases und prüft es gegen `checksums.txt`. |
| [daily-deploy-action.yml](daily-deploy-action.yml) | GitHub Actions: derselbe tägliche Deploy mit der [Action von Deploy Center](../integrations/action/), in weniger Zeilen: Sie folgt den Builds und kann deinem Chat Bescheid geben. |
| [gitlab/daily-deploy.gitlab-ci.yml](gitlab/daily-deploy.gitlab-ci.yml) | GitLab CI: derselbe tägliche Deploy als Pipeline-Zeitplan. Ohne die Variable `DEPLOY=yes` zeigt er nur die Liste. |
| [jenkins/Jenkinsfile](jenkins/Jenkinsfile) | Jenkins: dasselbe, mit dem Build-Parameter `DEPLOY`. |
| [circleci/daily-deploy.yml](circleci/daily-deploy.yml) | CircleCI: dasselbe, mit dem Pipeline-Parameter `deploy`. |
| [guard-hourly.yml](guard-hourly.yml) | GitHub Actions: `deploys guard` einmal pro Stunde, wo kein Mac ihn ausführt: Auto-Deploy geht wieder aus, wo es zurückkam. Es startet keinen Build. |
| [autofix-hourly.yml](autofix-hourly.yml) | GitHub Actions: `deploys autofix` einmal pro Stunde mit der Cloud-Routine, für rote Builds, während kein Mac wach ist. Der Actions-Cache merkt sich, was übergeben wurde. Bis die Variable `AUTOFIX_ON` auf `true` steht, zeigt der Zeitplan nur, was er täte; danach kann ein von dir gemergter Fix live gehen, wie auf dem Mac. |
| [click-path.cjs](click-path.cjs) | Ein Klickpfad für `deploys verify <Projekt> --script`: Seite öffnen, etwas in den Warenkorb legen, prüfen, ob es ankam. Ein Fehlschlag ist eine fehlgeschlagene Prüfung nach dem Deploy, mit Countdown und Rollback. |
| [post-deploy-github-deployment.sh](post-deploy-github-deployment.sh) | Ein `hooks.d`-Skript: nach einem Start aus deploys ein GitHub-Deployment für diesen Commit, damit Repo und Pull Requests „Deployed“ zeigen. Repos je Projekt in `github-deployments.json`. |
| [post-deploy-grafana-annotation.sh](post-deploy-grafana-annotation.sh) | Ein `hooks.d`-Skript: nach einem Start eine Annotation in Grafana (`GRAFANA_URL`, `GRAFANA_TOKEN`), damit ein Deploy in jedem Dashboard-Diagramm als Linie erscheint (optional `GRAFANA_DASHBOARD_UID`, und `GRAFANA_REGION_SECONDS` für eine Region statt eines Punkts). Es meldet nur. |
| [post-deploy-sentry-release.sh](post-deploy-sentry-release.sh) | Ein `hooks.d`-Skript: nach einem Start ein Deploy am Sentry-Release des Commits (`sentry-cli releases deploys <sha> new`). Es legt kein Release an und meldet nur; `SENTRY_SET_COMMITS=1` setzt auch die Commits (Suspect Commits), `SENTRY_FINALIZE=1` schließt das Release ab. |
| [post-deploy-sentry-new-issues.sh](post-deploy-sentry-new-issues.sh) | Ein `hooks.d`-Skript: nach einem Start die ungelösten Sentry-Fehlergruppen zählen, die zuerst im Release des Commits auftauchten (`SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`), und ab `SENTRY_ROLLBACK_AT` Gruppen (Standard 5) `deploys rollback` vorschlagen. Es rollt nie selbst zurück und meldet nur. |
| [post-deploy-datadog-event.sh](post-deploy-datadog-event.sh) | Ein `hooks.d`-Skript: nach einem Start ein Event in Datadog (`DD_API_KEY`, `DD_SITE`), mit Projekt und Umgebung als Tags. Es meldet nur. |
| [post-deploy-honeycomb-marker.sh](post-deploy-honeycomb-marker.sh) | Ein `hooks.d`-Skript: nach einem Start ein Deploy-Marker in Honeycomb (`HONEYCOMB_API_KEY`, `HONEYCOMB_DATASET`). Es meldet nur. |
| [post-deploy-diary.sh](post-deploy-diary.sh) | Ein `hooks.d`-Skript: nach einem Start eine Zeile in der Tagesnotiz in `DIARY_DIR` (ein Obsidian-Ordner für Tagesnotizen oder jeder Markdown-Ordner) |
| [post-deploy-notion.sh](post-deploy-notion.sh) | Ein `hooks.d`-Skript: nach einem Production-Start eine Seite in einer Notion-Datenbank (`NOTION_TOKEN`, `NOTION_DATABASE`) mit den Änderungen aus `deploys notes`. Es meldet nur. |
| [post-deploy-confluence.sh](post-deploy-confluence.sh) | Dasselbe als Seite in Confluence Cloud (`CONFLUENCE_URL`, `CONFLUENCE_USER`, `CONFLUENCE_TOKEN`, `CONFLUENCE_SPACE`, optional `CONFLUENCE_PARENT`). Es meldet nur. |
| [post-deploy-cdn-purge.sh](post-deploy-cdn-purge.sh) | Ein `hooks.d`-Skript: nach einem Produktions-Start den Cloudflare-Cache einer Zone leeren (alles oder die URLs in `CDN_PURGE_URLS`). Es meldet nur. |
| [post-deploy-indexnow.sh](post-deploy-indexnow.sh) | Ein `hooks.d`-Skript: nach einem Produktions-Start einer statischen Seite IndexNow anpingen (`INDEXNOW_HOST`, `INDEXNOW_KEY`), damit Suchmaschinen früher wiederkommen. Es meldet nur. |
| [dependency-updates-weekly.yml](dependency-updates-weekly.yml) + [bot-only.sh](bot-only.sh) | GitHub Actions: Projekte, die nur auf Bot-Commits warten (Dependabot, Renovate), gehen jeden Montag live. Setze `examples/bot-only.sh --hold` als Schritt vor den Deploy in `daily-deploy.yml`, dann lässt der tägliche Lauf sie aus. Ein Projekt mit irgendeinem menschlichen Commit geht weiter täglich live. |
| [telegram-waiting-bot.sh](telegram-waiting-bot.sh) | Ein nur lesender Telegram-Bot: `/waiting` und `/failed` in den Chats, die du angibst (`DEPLOYS_BOT_CHATS`). Long Polling, kein Webhook und kein offener Port; er hat keinen Befehl, der deployt. |
| [slack-home/](slack-home/README.de.md) | Der Home-Tab einer Slack-App zeigt, was fehlschlägt und was wartet, den Mitgliedern, die du einträgst. Nur lesend: kein Knopf, kein Befehl, der deployt. |
| [claude-session-start.sh](claude-session-start.sh) | Ein `SessionStart`-Hook für Claude Code, den du selbst einrichtest (er ändert keine Einstellung): der Branch und wie weit er hinter `origin/main` liegt, `deploys perf status` und mit `DEPLOYS_SESSION_CONFLICTS=1` die Pull Requests mit Konflikten, als wenige Zeilen Kontext. Nur lesend. |
| [scheduled/](scheduled/README.de.md) | Ein nächtlicher Prüflauf, ein wöchentlicher Aufräum-Vorschlag und ein Tagesbericht als launchd-Dateien (alle `Disabled`) und als Prompts für eine geplante Claude-Aufgabe, mit der Anleitung zum Einschalten. Sie schauen, schreiben einen Bericht und senden eine Mitteilung; sie löschen und deployen nichts. |
| [plan-pr-comment.yml](plan-pr-comment.yml) + [plan-comment.sh](plan-comment.sh) | GitHub Actions im Repo deiner App: Wird ein PR gemergt, kommentiert es, was der nächste Deploy starten und was er kosten würde (`deploys plan --json`, eine Schätzung), und aktualisiert diesen Kommentar bei späteren Merges. Nur lesend. `plan-comment.sh` macht aus dem Plan-JSON Markdown und maskiert Projektnamen. |
| [claude-pr-ship-check.yml](claude-pr-ship-check.yml) | GitHub Actions im Repo deiner App: Bei jedem PR kommentiert Claude „What this ships“ (betroffene Projekte, Risiko, Auto-Deploy aus). Siehe [docs/CLAUDE-IN-APP.de.md](../docs/CLAUDE-IN-APP.de.md). |
| [terraform/](terraform/main.tf) | Terraform oder OpenTofu: eine `data "external"`-Quelle über `deploys changed --json`; ein Apply hält an, solange noch Commits nicht live sind. Nur lesend |
| [warp/](warp/deploys-changed.yaml) | Warp-Workflows für `changed`, `notes` und eine `deploy-changed`-Vorschau: die YAML-Dateien nach `.warp/workflows/` kopieren |
| [renovate.json](renovate.json) | Renovate wartet bis zum Wochenende und fasst Minor- und Patch-Updates zusammen, damit Bot-Commits nicht täglich einen Build verlangen |
| [pre-deploy-db-backup.sh](pre-deploy-db-backup.sh) | Ein Pre-Deploy-Hook für `~/.config/deploys/hooks.d`: `pg_dump` vor einem Produktions-Deploy der Projekte, die du nennst; eine fehlgeschlagene Sicherung stoppt diesen Start. |
| [pre-deploy-migration-check.sh](pre-deploy-migration-check.sh) | Ein Pre-Deploy-Hook: Ein Produktions-Start wird abgelehnt, solange Prisma- oder Rails-Migrationen offen sind (`prisma migrate status`, `rails db:migrate:status`). Liest nur den Status. |
| [pre-deploy-perf-budget.sh](pre-deploy-perf-budget.sh) | Ein Pre-Deploy-Hook: Ein Produktions-Start wird abgelehnt, wenn der Lighthouse-Wert für Performance oder Barrierefreiheit der Vorschau-Adresse (`PERF_URL`) unter deinem Mindestwert liegt oder nichts gemessen werden konnte. |
| [../docs/deploy-on-label.yml](../docs/deploy-on-label.yml) | GitHub Actions im Repo deiner App: Ein gemergter PR mit dem Label `deploy` ruft einen Render-Deploy-Hook auf. |
| [../scripts/daily-deploy.plist.example](../scripts/daily-deploy.plist.example) | macOS-LaunchAgent: der tägliche Deploy auf deinem eigenen Mac um 18:00. |

**Jobs mit einem Deploy-Token** können zusätzlich begrenzen, wohin sie verbinden dürfen, zum Beispiel mit
`step-security/harden-runner` (auf einen Commit festgelegt) oder der Firewall deines Läufers. Zum Deployen braucht es
`api.github.com`, `api.vercel.com` und `api.render.com` (oder die API deiner Plattform) sowie `registry.npmjs.org`, wo die
Vercel-CLI installiert wird. Probiere die Liste erst im Audit-Modus aus: Dein Aufbau kann mehr Hosts brauchen.

## Fertige Konfigurationsdateien

[config/](config/) enthält Dateien für deinen Konfigurationsordner (`~/.config/deploys`, angezeigt von `deploys where`,
oder der Ordner, den `DEPLOYS_CONFIG` nennt), eine gemeinsame Konfiguration für ein Repo und eine Vercel-Einstellung.
Kopiere eine, ändere die erfundenen Namen (`example-web`, `example-api`) in deine und lies sie mit dem Befehl in der
letzten Spalte zurück. Keine davon startet einen Build.

| Datei | Was sie tut | Prüfen mit |
|---|---|---|
| [config/window-friday-freeze.json](config/window-friday-freeze.json) | `window.json`: freitags ab 15:00 und am Wochenende zu, in Berliner Zeit. | `deploys window`, `deploys freeze` |
| [config/window-holiday-freeze.json](config/window-holiday-freeze.json) | `window.json`: an vier Tagen zum Jahresende zu und jede Nacht von 22:00 bis 06:00. | `deploys window` |
| [config/rules-docs-ship.json](config/rules-docs-ship.json) | `rules.json`: Ein Vercel-Projekt, dessen Name auf `-docs` endet, geht von selbst live, wenn sich nur `docs/**` oder `*.md` geändert hat und CI grün ist. | `deploys rules check` |
| [config/rules-api-waits.json](config/rules-api-waits.json) | `rules.json`: Ein API-Dienst wartet, bis sein ältester Commit einen Tag alt ist; ein Web-Projekt geht live, wenn CI grün ist. | `deploys rules check` |
| [config/rules-collect-then-ship.json](config/rules-collect-then-ship.json) | `rules.json`: Ein Label `ship` geht sofort, fünf wartende Commits oder drei Tage gehen auch, der Rest wird nur genannt. | `deploys rules check` |
| [config/budget.json](config/budget.json) | `budget.json`: 50 $ im Monat für Vercel-Build-Kosten, ohne `strict`. Dasselbe wie `deploys budget set 50`. | `deploys budget` |
| [config/deploy-center-monorepo.json](config/deploy-center-monorepo.json) | `deploy-center.json` in der Wurzel eines Monorepos: drei Projekte, eines ignoriert, eine Gruppe, die die API vor dem Web-Projekt deployt und jedes prüft. | `deploys config`, [das Schema](../docs/deploy-center.schema.json) |
| [config/vercel-ignored-build-step.sh](config/vercel-ignored-build-step.sh) | Vercels Ignored Build Step für ein Monorepo: den Build auslassen, wenn sich unter dem Ordner des Projekts und in den gemeinsamen Paketen nichts geändert hat. | `sh examples/config/validate.sh` |
| [config/hooks.d/pre-deploy-friday](config/hooks.d/pre-deploy-friday) | `hooks.d`: lehnt einen Start ab Freitag 15:00 und am Wochenende ab. | `sh examples/config/validate.sh` |
| [config/hooks.d/pre-deploy-require-sha](config/hooks.d/pre-deploy-require-sha) | `hooks.d`: lehnt einen Start ab, der keinen Commit nennt. | `sh examples/config/validate.sh` |
| [config/hooks.d/post-deploy-notify](config/hooks.d/post-deploy-notify) | `hooks.d`: sagt einem Klartext-Webhook (etwa ntfy), was gestartet wurde; tut ohne `DEPLOY_NOTIFY_URL` nichts. | `sh examples/config/validate.sh` |
| [config/hooks.d/pre-deploy-backup](config/hooks.d/pre-deploy-backup) | `hooks.d`: sichert vor einem Start `window.json`, `rules.json`, `budget.json`, `ignored.json` und das Journal als privates tar (die neuesten 20 bleiben); kein Netzwerk. | `bash tests/examples-tests.sh` |
| [config/hooks.d/post-deploy-smoke](config/hooks.d/post-deploy-smoke) | `hooks.d`: fragt nach einem Start `DEPLOY_SMOKE_URL` ab (`%s` ist das Projekt), bis sie antwortet; sagt es auf stderr, wenn nicht. Kann einen Deploy nicht rückgängig machen. | `bash tests/examples-tests.sh` |

## Vorlagen für vier Arbeitsweisen

[presets/](presets/) hat einen Ordner je Arbeitsweise. Jeder enthält die Dateien für deinen Konfigurationsordner (und
eine gemeinsame `deploy-center.json`, wo sie hilft); kopiere die, die du willst, und ändere die erfundenen Namen
(`example-*`). Keine davon startet einen Build.

| Ordner | Für | Was drin ist |
|---|---|---|
| [presets/solo/](presets/solo/) | eine Entwicklerin oder ein Entwickler, wenige Projekte | zu von 22:00 bis 07:00; ein Label `ship` geht sofort, grün und einen Tag alt geht auch, der Rest wird genannt; 20 $ im Monat, nicht strikt |
| [presets/agency/](presets/agency/) | eine Agentur mit 20 Kundenseiten | `deploy-center.json` mit 20 Seiten (eine auf Render), offen Montag bis Donnerstag 09:00 bis 16:00; eine Seite geht live, wenn CI grün und ein Commit 4 Stunden alt ist, die Render-Seite nach einem Tag; 150 $ im Monat, strikt |
| [presets/monorepo-previews/](presets/monorepo-previews/) | ein Monorepo auf Hosts, wo du Vorschauen willst, keine Produktion | Produktion die ganze Woche zu, jede Regel sagt `hold`, ein Projekt braucht eine Freigabe |
| [presets/student/](presets/student/) | ein kleines Budget | zu von 23:00 bis 07:00; drei wartende Commits gehen zusammen live; 5 $ im Monat, strikt |

`bash tests/examples-tests.sh` prüft das alles (die Dateien oben, die Vorlagen, die Hooks) in einem Wegwerf-Ordner.

`sh examples/config/validate.sh` führt sie alle in einem Wegwerf-Ordner und -Repo aus: die Fenster zu festen Zeiten,
die Regeln und das Budget über ihre Form, die gemeinsame Konfiguration gegen das Schema (wenn Python `jsonschema` hat),
die Hooks mit den Variablen, die `deploys` setzt, und das Vercel-Skript an ein paar Commits. Es braucht kein Konto und
kein Netzwerk. Ein Hook kommt mit `chmod 700` nach `hooks.d`
([CLI.md](../docs/CLI.md#hooks-scripts-around-a-start-hooksd)).

## Was `deploys` außerhalb eines Macs braucht

- Das CLI-Tarball eines Releases (`deploys`, `VERSION`, `providers/`), nicht die Datei `deploys` allein; siehe
  [integrations/VERIFY.de.md](../integrations/VERIFY.de.md).
- `bash`, `curl`, `jq` und die Vercel-CLI (`npm i -g vercel@<version>`, braucht Node). Die Ubuntu-Runner von GitHub
  haben `jq`, `curl` und `gh`.
- `gh`, angemeldet über `GH_TOKEN`. Ohne das ist kein Branch-Stand bekannt, und nichts zählt als geändert.
- `VERCEL_TOKEN`: von der Vercel-CLI statt `vercel login` gelesen.
- `RENDER_API_KEY`: tritt an die Stelle des macOS-Schlüsselbunds.
- `DEPLOYS_CONFIG`: ein Ordner mit deiner `vercel-repos.json` (kopiert aus `~/.config/deploys/`). Ohne ihn haben
  Vercel-Projekte kein gemerktes Repo und können nicht deployt werden.
- `DEPLOYS_VERCEL_TEAM`: die Team-ID, wenn das Token mehrere Teams sieht.

**Geplante Workflows hören nach 60 Tagen auf.** GitHub schaltet einen `schedule:`-Workflow ab, wenn das Repo 60 Tage
lang keine Aktivität hatte, und ein privates „Ops“-Repo, in das niemand pusht, ist genau das: Der tägliche Deploy hört
dann ohne Fehler auf. Schau ab und zu in den Actions-Tab, oder halte es mit einem kleinen eigenen Workflow am Leben, der
alle paar Wochen `gh workflow enable daily-deploy.yml` ausführt (dafür braucht es ein Token, das Workflows verwalten
darf; das eigene `GITHUB_TOKEN` des Workflows kann es nicht). Das tägliche Beispiel endet mit einem Schritt, der an
`NOTIFY_URL` (ein Secret; ntfy oder ein Slack-Webhook) postet, wenn ein Lauf fehlschlägt, damit ein fehlgeschlagener
Deploy nicht nur eine Zeile im Actions-Log ist.

Die Befehle, die Auto-Deploy abschalten, führst du am besten einmal von einem Mac oder Terminal aus, wo du zusehen kannst.

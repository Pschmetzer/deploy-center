# Glossar (Deutsch)

Die deutsche Fassung von [GLOSSARY.md](GLOSSARY.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

## Speed-Modus
`deploys speed`: führt die PR-Runden ohne die fünfminütige Pause parallel aus. Nach einer Runde, die etwas gemergt hat, lässt er Autofix fehlgeschlagene Builds bearbeiten, außer du schaltest das aus, und deployt die geänderten Projekte nur mit `deploys speed set deploy on`. Standardmäßig aus.

## Lastbremse
`deploys perf`: beobachtet Speicher, Swap und CPU und hält schwere Arbeit (Builds, Scans, Runden) zurück, solange dem Mac das davon knapp ist.

## PR-Pflege
`deploys prs`: hält offene Pull Requests frei von Merge-Konflikten und merged die grünen, sobald du es einschaltest.

## Sitzung
Ein Claude-Code-Lauf auf diesem Mac. `deploys local-sessions` zählt sie und markiert Aufgaben, die hätten gebündelt werden sollen.

## Auto-Deploy
Die Plattform baut und deployt bei jedem Push ins Repo. Deploy Center schaltet das ab, damit nur gebaut wird, wenn du es startest.

## Deploy-Fenster
Eine Regel, die sagt, wann Deploys gesperrt sind (zum Beispiel Freitagnachmittag). `deploys window` zeigt, ob es offen ist, und endet mit 1, solange es gesperrt ist; `--force "Grund"` geht durch, und der Grund kommt ins Journal. Siehe [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md).

## Sperrzeit (Freeze)
Eine gesperrte Zeit im Deploy-Fenster, etwa Freitag ab 15:00 oder die Tage um einen Feiertag. `deploys freeze add fri 15:00 --reason "…"` schreibt sie in `window.json`; `deploys freeze` listet die Sperrzeiten. Siehe [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md) und [examples/config/](../examples/config/).

## Erzwungener Start
Ein Start in einer Sperrzeit oder über dem Budget, mit `--force "Grund"` bewusst gemacht. Der Grund und die Sperrzeit oder das Budget, das überschritten wurde, stehen als `forced`-Eintrag im Journal.

## Hook (`hooks.d`)
Eine ausführbare Datei namens `pre-deploy*` oder `post-deploy*` im Ordner `hooks.d` der Konfiguration. Sie läuft um `deploys deploy <Projekt>`, um `deploy-changed` und um den geplanten Job; die Form mit vorangestelltem Anbieter (`deploys vercel deploy <Name>`) führt keine Hooks aus. Ein `pre-deploy`-Hook mit Exit-Code ungleich 0 stoppt diesen Start; ein `post-deploy`-Hook kann das nicht. Nicht der Git-`pre-push`-Hook von `deploys hooks install`. Siehe [CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd) (englisch).

## Budget-Bremse
`budget.json` (`deploys budget set 50`): die Dollar im Monat an Vercel-Build-Kosten, die `deploy-changed --yes` ohne `--force "Grund"` nicht überschreiten darf. Mit `strict` hält es auch an, wenn die Kosten nicht lesbar sind.

## Regel (`rules.json`)
Eine „wenn … dann …“-Zeile für das tägliche Deploy: `when` nennt Bedingungen (Projekte, geänderte Pfade, CI grün, Labels, Alter, Zahl der Commits oder PRs), `then` ist `deploy`, `hold` oder `notify`. Die erste aktive Regel, die auf ein Projekt passt, entscheidet. `deploys rules check` zeigt, warum eine Regel passte oder nicht. Siehe [CLI.md](CLI.md#rules) (englisch).

## Konfigurationsordner
Wo Deploy Center seine Dateien auf einem Mac oder in CI ablegt: `~/.config/deploys` oder der Ordner, den `DEPLOYS_CONFIG` nennt. Hier liegen `window.json`, `rules.json`, `budget.json`, `ignored.json` und `hooks.d`. `deploys where` gibt ihn aus.

## Gemeinsame Konfiguration (`deploy-center.json`)
Eine Datei im Wurzelordner eines Repos (oder `.deploy-center.json`), die jedem Mac im Team dieselben Projekte, Gruppen, Fenster und Freigaben gibt, ohne Server. Die eigenen Dateien dieses Macs werden obendrauf gelegt. Siehe [TEAM.de.md](TEAM.de.md).

## Deploy-Gruppe
Projekte, die zusammen und der Reihe nach deployt werden: `deploys deploy <Gruppe>` startet jedes, sobald das davor live ist (Backend vor Frontend). Sie steht unter `groups` in `deploy-center.json`; mit `checks` laufen die Gesundheitsprüfungen jedes Mitglieds, mit `stopOnFail` hält ein Fehler den Rest an.

## Beobachter-Modus
Ein Modus, in dem `deploys` nur liest: Befehle, die etwas ändern, werden abgelehnt. Er wird mit `deploys readonly on`, `DEPLOYS_READONLY` oder einer Beobachterliste in der gemeinsamen `deploy-center.json` eingeschaltet. Siehe [TEAM.de.md](TEAM.de.md).

## Zwei-Personen-Regel
Eine optionale Team-Regel: Ein Live-Deploy braucht die Freigabe einer anderen Person, gespeichert in der gemeinsamen `deploy-center.json` des Repos, ohne Server. Siehe [TEAM.de.md](TEAM.de.md).

## Git-Verbindung (Vercel)
Die Verbindung zwischen einem Vercel-Projekt und seinem GitHub-Repo. Sie sorgt dafür, dass Vercel bei jedem Push baut. Deploy Center entfernt sie, um Auto-Deploy auszuschalten, und merkt sich vorher Repo und Branch in `~/.config/deploys/vercel-repos.json`.

## Auto-Deploy-Einstellung (Render)
Eine Einstellung pro Service bei Render: *On Commit*, *After CI Checks Pass* oder *Off*. Deploy Center setzt sie auf *Off* (`autoDeployTrigger: off` in der API und in `render.yaml`).

## Produktions-Branch
Der Branch, dessen neuester Commit live geht, meist `main`. Bei Vercel steht er als `ref` in `vercel-repos.json`, bei Render ist es der Branch des Services.

## Preview-Deployment
Ein Vercel-Deployment mit eigener URL, das die Produktion nicht ersetzt. `deploys vercel deploy my-project --preview` oder **Preview** im Rechtsklick-Menü der App.

## Rollback
Die Produktion geht auf den Deploy zurück, der vor dem aktuellen live war. Deploy Center überspringt einen älteren Deploy desselben Commits, damit ein Rollback wirklich ändert, was live ist.

## Ignored Build Step
Eine Vercel-Projekteinstellung (Settings → Build and Deployment → Ignored Build Step) mit einem Befehl, der entscheidet, ob gebaut wird. Endet er mit 0, überspringt Vercel den Build. In einem Monorepo überspringt `git diff --quiet HEAD^ HEAD -- .` den Build, wenn sich im Ordner des Projekts nichts geändert hat. Die App meldet dann „Skipped or canceled by Vercel (Ignored Build Step?)“. Auch „Ignore command“ genannt.

## Blueprint
Renders Infrastruktur als Code: Services, beschrieben in einer `render.yaml` im Repo. Mit **Auto-Sync** wendet Render die Datei bei einem Push erneut an, was Auto-Deploy wieder einschalten kann. Trage `autoDeployTrigger: off` bei jedem Service in der Datei ein.

## Deploy-Hook (Plattform)
Eine geheime URL, die einen Deploy startet, wenn etwas sie aufruft, zum Beispiel ein GitHub-Workflow. Sie funktioniert ohne Auto-Deploy und kann also weiterbauen, wenn Auto-Deploy aus ist. `deploys triggers` sucht Workflows, die eine aufrufen.

## Stop builds (Netlify)
Netlifys `build_settings.stop_builds`. Es stoppt Builds bei einem Push, aber auch über die API und über Build-Hooks, deshalb nutzt Deploy Center es nicht. Es schaltet Pushes mit einem Ignore-Befehl in `netlify.toml` ab und deployt über einen Build-Hook: [providers/netlify.de.md](providers/netlify.de.md).

## Branch-Steuerung (Cloudflare Pages)
Die Git-Schalter des Projekts für **Produktions-** und **Preview-Deployments**. `deploys cloudflare off` schaltet beide aus und merkt sich den alten Stand: [providers/cloudflare.de.md](providers/cloudflare.de.md).

## Auto-Build (AWS Amplify)
Mit Auto-Build baut Amplify jeden verbundenen Branch bei jedem Push. Deploy Center schaltet es pro Branch aus und startet beim Deployen einen Job: [providers/amplify.de.md](providers/amplify.de.md).

## Deploy on push (DigitalOcean), Auto-Deploy (Coolify)
Das `deploy_on_push` je Komponente bei DigitalOcean App Platform und das `is_auto_deploy_enabled` einer Anwendung bei Coolify. `autodeploy-off` setzt beides auf false: [providers/digitalocean.de.md](providers/digitalocean.de.md), [providers/coolify.de.md](providers/coolify.de.md).

## Merge Request (GitLab)
GitLabs Name für einen Pull Request. Bei einem Repo auf GitLab zählt „PRs waiting“ Merge Requests: [GITLAB.de.md](GITLAB.de.md).

## Build-Minuten
Was Vercel und Render fürs Bauen berechnen. Jeder Push mit eingeschaltetem Auto-Deploy kostet einen Build pro verbundenem Projekt.

## Live-Commit
Der Commit des Deploys, der jetzt live ist.

## Branch-Spitze
Der neueste Commit des Produktions-Branches auf GitHub, gelesen mit der GitHub-CLI (`gh`).

## Geändert / Neue Änderungen
Ein Projekt, dessen Live-Commit nicht die Branch-Spitze ist. Die genaue Regel steht in [NUMBERS.de.md](NUMBERS.de.md).

## Wartende Commits, wartende PRs
Wie viele Commits und gemergte Pull Requests auf dem Branch liegen, aber nicht live sind. Siehe [NUMBERS.de.md](NUMBERS.de.md).

## Täglicher Deploy
Alles mit Änderungen einmal am Tag deployen: **Alle mit Änderungen anhaken** und **Deploy** in der App oder `deploys deploy-changed --yes`.

## Startsperre
Ein zweiter Start desselben Projekts innerhalb einer Minute wird abgelehnt, in der App wie in der CLI, damit zwei schnelle Klicks nicht zwei Builds kosten.

## Ignoriertes Projekt
Ein Projekt, das bei `changed` und `deploy-changed` fehlt: `deploys ignore my-project`, rückgängig mit `deploys ignore my-project --undo`.

## Ausgeblendetes Projekt
Eine in der App ausgeblendete Zeile. Ausgeblendete Projekte stehen in Einstellungen → Allgemein, wo **Anzeigen** sie zurückbringt.

## Repo-Gruppe
Projekte, die ein GitHub-Repo teilen, unter einer Kopfzeile in der Liste. Die Kopfzeile klappt zu (der Zustand wird gemerkt) und zählt fehlgeschlagene Projekte. Siehe [SEARCH.md](SEARCH.md#repo-groups) (englisch).

## Gespeicherte Suche
Eine Suche wie `is:failed host:render`, die du mit dem Lesezeichen-Knopf neben dem Suchfeld behältst. Sie ist nur Text auf diesem Mac; sie auszuführen ändert nichts. Siehe [SEARCH.md](SEARCH.md#saved-searches) (englisch).

## Gemergter Fix
Ein [Autofix](AUTOFIX.de.md)-Pull-Request, der gemergt, aber noch nicht live ist. Seine Zeile fällt auf, und **Mehr → Die N gemergten Fixes ankreuzen** kreuzt alle an. Das Deployen braucht weiterhin einen Klick.

## Demo-Modus
Einstellungen → Allgemein → Demo-Modus ersetzt Projektnamen und Domains, für Screenshots.

## GitHub-Budget
GitHubs Stundenlimit an API-Aufrufen für deinen Login. Bei weniger als 300 übrig liest Deploy Center nur die Branch-Spitzen. `deploys github-budget` zeigt, was noch übrig ist.

## Verify (Gesundheitsprüfung)
`deploys verify <project>` fragt nach einem Deploy die Live-Seite ab und macht bei einer 5xx-Antwort einen Rollback, außer du gibst `--no-rollback` an.

## Autofix-Routine
Eine Claude-Code-Routine, die du einmal einrichtest. Schlägt ein Build fehl, schickt `deploys autofix` ihr das maskierte Build-Log, und die Routine öffnet einen Fix-Pull-Request. Die Routine mergt und deployt nie; Deploy Center deployt ihren gemergten Fix, solange der Build noch rot ist. Siehe [AUTOFIX.de.md](AUTOFIX.de.md).

## Guard
`deploys guard` bemerkt, wenn Auto-Deploy von selbst wieder an ist, und schaltet es erneut aus; es kann Auto-Deploy auch absichtlich für ein paar Stunden erlauben. Siehe [GUARD.de.md](GUARD.de.md).

## MCP-Server
Der `deploys`-Server, mit dem ein KI-Agent in Claude Code, Cursor oder Codex liest, was wartet, und nach deiner Bestätigung deployt. Siehe [integrations/mcp](../integrations/mcp/).

## Simulate und Ledger
`deploys simulate` schätzt, was Auto-Deploy einen Monat gekostet hätte, bevor du es abschaltest; `deploys ledger` schätzt, was das Abschalten gespart hat. Beides ist als Schätzung gekennzeichnet. Siehe [SAVINGS.de.md](SAVINGS.de.md).

## CI-Schranke (`--when-green`)
Eine Prüfung vor dem Deploy: Nur der Commit, dessen CI-Checks bestanden haben, geht live. Auf ausstehende Checks wird gewartet, rote werden übersprungen, und gar keine Checks gelten als Freigabe. Siehe [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md).

## Risiko-Ampel
Ein grüner, gelber oder roter Punkt für das, was zum Deploy wartet: Migrationen, Lockfiles, Konfiguration und Größe des Diffs. `deploys risk <project>` gibt ihn aus.

## Deploy-Journal
Die lokale Aufzeichnung jedes Deploys, Fehlschlags, Rollbacks, erzwungenen Starts und jeder Notiz auf deinem Mac, als Hash-Kette geführt. `deploys digest`, `timeline`, `weeks` und `journal report` lesen sie. Siehe [JOURNAL.de.md](JOURNAL.de.md).

## Schätzung (≈)
Jede Kosten- und Ersparnis-Zahl in Deploy Center ist eine Schätzung und trägt ein „≈“. Die JSON-Ausgabe nennt, wie sie entstand (`method`). Siehe [SAVINGS.de.md](SAVINGS.de.md).

## App sperren
Eine Einstellung der iPhone-App: Die App fragt bei jedem Öffnen nach Face ID, Touch ID oder dem Gerätecode, und kein Projektname erreicht Mitteilungen, Siri, Spotlight oder die Live-Aktivität („Ein Deploy“). Siehe [IPHONE.de.md](IPHONE.de.md).

## Nur Face ID oder Touch ID
Eine Einstellung der iPhone-App („Zum Deployen nur Face ID oder Touch ID (kein Code)“): Deploy, Zurückrollen oder Abbrechen nehmen nur Face ID oder Touch ID an, nicht den Gerätecode, damit niemand deployen kann, der den Code gesehen hat. Ohne eingerichtetes Face ID bleibt der Code der Weg hinein.

## MDM
Mobile Device Management: das System, mit dem ein Unternehmen Apps auf seine iPhones bringt und sie einrichtet (Jamf, Intune, Kandji und andere). Die iPhone-App von Deploy Center liest ihre Einstellungen daraus. Siehe [MDM.de.md](MDM.de.md).

## AppConfig
Der übliche Weg, auf dem ein MDM einer App ihre Einstellungen gibt: eine Liste von Schlüsseln, die die App beim Start liest (`role`, `allowDeployFromPhone`, `blockedProjects` …). Ein verwalteter Wert verschärft nur, was die Person eingestellt hat, er lockert nie. Siehe [MDM.de.md](MDM.de.md).

## Break Glass
Ein Deploy an einem Freeze oder fehlenden Freigaben vorbei, im Notfall, nur für Admins oder ein `breakGlassTeams`-Team erlaubt, mit einem Grund, der ins Journal und ins Audit-Log geht. Siehe [TEAM.de.md](TEAM.de.md).

## CAB
Change Advisory Board: die Gruppe, die in einem förmlichen Änderungsprozess Änderungen freigibt. Deploy Center hält keine Sitzungen ab; Freigaben am Pull Request und Änderungsklassen treten an ihre Stelle. Siehe [CHANGE-MANAGEMENT.de.md](CHANGE-MANAGEMENT.de.md).

## SoD
Separation of Duties (Funktionstrennung): Wer eine Änderung schreibt, gibt sie nicht selbst frei. Die Vier-Augen-Regel (`approvals`) und Rollen setzen das durch. Siehe [TEAM.de.md](TEAM.de.md) und [COMPLIANCE.de.md](COMPLIANCE.de.md).

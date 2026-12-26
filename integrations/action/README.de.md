# GitHub Action: deploy-center changed

Die deutsche Fassung von [README.md](README.md).

Führt `deploys changed --json` auf einem Linux-Runner aus und gibt dir das Ergebnis als Outputs. Sie deployt nur, wenn der
Workflow `deploy: true` setzt, und führt dann `deploys deploy-changed --yes` für die Projekte aus, die aus **diesem** Repository
deployen (Input `repo`), nicht für jedes Projekt, das die Tokens sehen.

```yaml
- uses: Pschmetzer/deploy-center/integrations/action@<tag or commit SHA>
  id: dc
  with:
    vercel-token: ${{ secrets.VERCEL_TOKEN }}
    render-api-key: ${{ secrets.RENDER_API_KEY }}
    repos-json: ${{ vars.DEPLOYS_REPOS_JSON }}   # your ~/.config/deploys/vercel-repos.json
    # deploy: true                               # only where a person asked for it
- env:   # outputs through env, never inside run: (a project name must not become shell code)
    COUNT: ${{ steps.dc.outputs.count }}
    NAMES: ${{ steps.dc.outputs.names }}
  run: echo "$COUNT waiting: $NAMES"
```

Hefte die Action an einen vollständigen Commit-SHA oder einen Release-Tag, nicht an `main`. Tags bis `v0.9.1` haben die Inputs
`repo`, `only`, `exclude`, `dry-run` und `setup` noch nicht: Dort startet `deploy: true` jedes geänderte Projekt, das die Tokens
sehen. Die Action bekommt deine Tokens für Vercel und Render, und ein Branch führt aus, was als Nächstes darauf gepusht wird.
Dependabot oder Renovate können den Tag aktuell halten. Gib dem Job ein `timeout-minutes`: Ein falscher Render-Key schlägt nach kurzer
Zeit mit 401 oder 403 fehl, das Zeitlimit fängt einen Host ab, der nicht antwortet.

| Input | Standard | |
|---|---|---|
| `deploy` | `false` | `true` startet die Deploys. `dry-run` schreibt in die Job-Zusammenfassung, was deployt würde, und startet nichts. `setup` richtet nur `$DEPLOYS` (und die Vercel-CLI) für spätere Schritte ein und fragt nichts. Jeder andere Wert berichtet nur. |
| `only` | keiner | Namen oder `plattform:name` (`vercel:web`), durch Kommas getrennt: Nur diese Projekte zählen und werden deployt. Ein Eintrag, der auf kein Projekt passt, lässt den Schritt scheitern, bevor etwas deployt wird. |
| `exclude` | keiner | Namen oder `plattform:name`, durch Kommas getrennt, die ausgelassen werden, auch beim Deploy. Ein Name ohne Plattform lässt ihn auf jedem Host aus. Ein Eintrag, der auf kein Projekt passt, lässt den Schritt scheitern. |
| `repo` | `github.repository` | Mit `deploy: true` werden nur Projekte gestartet, deren Repo dieses ist (`owner/name`, oder `host/group/name` bei GitLab; Groß- und Kleinschreibung zählt nicht). Aus einem „Ops“-Repo nennst du hier das App-Repo. `*` startet jedes geänderte Projekt in jedem Repo (was `deploy: true` in 0.9.1 und früher tat). |
| `vercel-token` | keiner | Liest die Vercel-CLI (`VERCEL_TOKEN`). Leer lassen, wenn du keine Vercel-Projekte hast. |
| `vercel-team` | keiner | Die Team-ID, wenn das Token mehrere Teams sieht. |
| `render-api-key` | keiner | Leer lassen, um Render zu überspringen. |
| `github-token` | `github.token` | Liest Branch-Köpfe und Pull Requests. Andere private Repos brauchen ein Token, das sie lesen darf. |
| `repos-json` | keiner | Der Inhalt von `vercel-repos.json`. Ohne ihn werden Vercel-Projekte, deren Git-Verbindung aus ist, nie gezählt. |
| `wait` | keiner | Mit `deploy: true`: jedem gestarteten Build folgen (`deploys watch`), bis er live oder fehlgeschlagen ist, höchstens so lange (`20m`, `90s`, `1h`; eine bloße Zahl sind Minuten; bis `6h`). Ein fehlgeschlagener Build lässt den Schritt scheitern. Ohne heißt `deployed` nur „gestartet“. |
| `when-green` | `false` | `true`: Mit `deploy: true` werden nur Commits gestartet, deren CI-Checks bestanden haben (`deploy-changed --when-green`); ein Projekt mit fehlschlagenden oder noch laufenden Checks wird ausgelassen. |
| `strict` | `false` | `true`: Mit `when-green` wird ein Projekt, dessen Checks nach dem Warten noch laufen, ausgelassen (`--strict`). |
| `by-rules` | `false` | `true`: Nur was eine `deploy`-Regel in `rules.json` trifft, wird gestartet; `hold`-Regeln zählen immer (`--by-rules`). Gilt auch für `deploy: dry-run`. |
| `max-cost` | keiner | Ein Betrag in US-Dollar: scheitern, bevor etwas deployt wird, wenn die Schätzung des nächsten Deploys (`deploys plan --json`) höher ist. Eine Schätzung, keine Rechnung. Sie scheitert auch, wenn die Grenze nicht geprüft werden kann: kein Plan, ein Build ohne Preis (`DEPLOYS_<PROVIDER>_USD_PER_MIN` im `env:` des Jobs setzen) oder ein Projekt, dessen Zustand nicht lesbar war. |
| `allow-untrusted-event` | `false` | Mit `deploy: true` lehnt die Action Ereignisse ab, die mit Secrets laufen und die jeder auslösen kann: `pull_request_target`, `workflow_run`, `issues`, `issue_comment`, `pull_request_review(_comment)`, `discussion(_comment)`, `fork`, `watch` und `gollum`. `true` erlaubt es. |
| `fail-on-risk` | keiner | `red` (oder `yellow`): scheitern, bevor etwas deployt wird, wenn ein Projekt mit Änderungen dieses Risiko oder ein höheres hat (Migrationen, Lockfiles, Konfiguration, Größe; siehe `deploys risk`). Sie scheitert auch, wenn das Risiko eines Projekts nicht geprüft wurde (nichts zum Vergleichen, Ausgabe `unchecked`) oder sein Zustand nicht lesbar war. Leer berichtet es nur. |
| `dry-run` | `false` | `true`: Nichts wird gestartet, auch nicht mit `deploy: true`; der Plan geht in die Job-Zusammenfassung und in den Output `plan` (wie `deploy: dry-run`). Ein Schalter für einen Workflow, der auf `main` deployt und bei einem Pull Request nur plant: `dry-run: ${{ github.event_name == 'pull_request' }}`. |
| `only-changed` | `false` | `true`: ein stiller Lauf, wenn nichts wartet: eine Zeile in der Zusammenfassung, kein Kommentar am Pull Request, und der Output `skipped` ist `true`. |
| `comment-on-pr` | `false` | `true`: an einem Pull Request ein Kommentar mit dem, was wartet, seinem höchsten Risiko und dem Plan (oder dem, was gestartet wurde), beim nächsten Lauf aktualisiert statt ein weiterer. Der Job braucht `pull-requests: write`; ein Kommentar, der sich nicht schreiben lässt, warnt und lässt den Lauf nicht scheitern. Nur Namen, die wie Projektnamen aussehen, kommen hinein, in Code-Spans. |
| `cost-label` | `false` | `true`: an einem Pull Request ein Label mit den geschätzten Kosten des nächsten Deploys (`deploys plan --json`): `deploy-cost: none`, `deploy-cost: <$1`, `deploy-cost: $1-10` oder `deploy-cost: >$10`. Das Label eines früheren Laufs wird ersetzt; die Ausgabe `cost-label` nennt es. Eine Schätzung, keine Rechnung; nichts wird gestartet. Braucht `pull-requests: write`; ein Label, das sich nicht setzen lässt, warnt und lässt den Lauf nicht scheitern. |
| `cost-label-steps` | `1,10` | Die zwei Dollarbeträge, die die Kosten-Labels trennen, der kleinere zuerst: `1,10` ergibt `deploy-cost: <$1`, `deploy-cost: $1-10` und `deploy-cost: >$10`. |
| `notify-url` | keiner | Ein Chat-Webhook aus einem Secret (`${{ secrets.DEPLOYS_NOTIFY_URL }}`), mehrere durch Kommas getrennt: Nach `deploy: true` eine Nachricht je gestartetem Projekt (live, fehlgeschlagen oder noch im Build, wenn es kein `wait` gab) und je fehlgeschlagenem Start, mit dem Commit, wer den Workflow ausgeführt hat, und einem Link zum Lauf. Dieselben Formate wie [notify](../notify/README.de.md) (Slack, Discord, Teams, ntfy, Telegram …); ihre zusätzlichen Einstellungen (`DEPLOYS_NOTIFY_PRIORITY`, `DEPLOYS_SIGNAL_NUMBER` …) kommen aus dem `env:` des Jobs. Die Adresse wird im Log maskiert und geht über stdin an curl. Eine Nachricht, die sich nicht senden lässt, warnt und lässt den Lauf nicht scheitern. |
| `notify-format` | geraten | Das Format von `notify-url`, wenn seine Adresse es nicht verrät (setzt `DEPLOYS_NOTIFY_FORMAT`; `slack`, `discord`, `teams`, `ntfy`, `plain`, `json` …). |
| `github-deployments` | `false` | `true`: mit `deploy: true` ein GitHub-Deployment (Umgebung „Production – <Projekt>“) für den Commit jedes gestarteten Projekts, damit die Deployments-Liste des Repos und der Pull Request es zeigen. Der Commit ist der, den der Host für dieses Deployment nennt; nennt er keinen, gibt es keinen Eintrag. Mit `wait` endet es als Erfolg oder Fehlschlag; ohne, und wenn das Ende nicht bekannt ist (`timeout`, `unknown`), bleibt es „in progress“. Das Token braucht `deployments: write` im Repo des Projekts; ein Eintrag, der sich nicht schreiben lässt, warnt nur. Lass es aus, wenn ein anderer Dienst auf GitHub-Deployments hin baut. |
| `verify` | `false` | Mit `deploy: true` und `wait`: prüft die Live-Seite jedes Builds, der live ging (`deploys verify --no-rollback`). Eine fehlgeschlagene Prüfung lässt den Schritt scheitern; nichts wird zurückgerollt. |
| `vercel-cli-version` | `65.12.1` | Wird nur installiert, wenn auf dem Runner kein `vercel` ist, in den Temp-Ordner des Runners (keine globale Installation), ohne Installationsskripte auszuführen. Der Actions-Cache behält nur die Downloads von npm (je Version und Runner-Typ), die npm vor der Nutzung erneut prüft. `scripts/bump-vercel-cli.sh` hebt den Standard an. |

**Setze `deploy: true` nicht unter `pull_request_target` oder einem anderen Ereignis, das jeder auslösen kann: Der Job läuft mit
deinen Secrets.** Die Action lehnt diese Ereignisse ab, solange `allow-untrusted-event` nicht `true` ist.

**Berechtigungen.** `contents: read` und `pull-requests: read` reichen zum Lesen, Planen und für `deploy: true` (das
`github-token` liest nur; die Deploys laufen mit deinen Plattform-Schlüsseln). `comment-on-pr` und `cost-label` brauchen
`pull-requests: write`. Lass die Action nicht unter `pull_request_target` laufen.

Jeder Aufruf der CLI ist begrenzt (eine Composite-Action hat kein eigenes `timeout-minutes`): 15 Minuten fürs Lesen,
30 für die Starts von `deploy: true`. `DEPLOYS_ACTION_TIMEOUT` (Sekunden) im `env:` des Jobs setzt eine andere Grenze. Die
Zusammenfassung des Laufs nennt, was gestartet wurde, mit Link, und was nicht starten konnte.

Schreibe mit `deploy: true` `true` und `false` klein. Jeder andere Wert von `dry-run`, `when-green`, `strict` oder `by-rules`
(wie `yes` oder `True`) lässt den Schritt scheitern, und nichts wird deployt.

| Output | |
|---|---|
| `cost-label` | Das mit `cost-label: true` gesetzte Kosten-Label (etwa `deploy-cost: <$1`), oder leer. |
| `count` | Wie viele Projekte Änderungen haben. |
| `names` | Ihre Namen, durch Kommas getrennt. |
| `projects` | Das JSON-Array aus `deploys changed --json`. |
| `started`, `failed` | Wie viele Deploys gestartet wurden und wie viele nicht starten konnten. |
| `started-json` | Mit `deploy: true`: die gestarteten Deploys als JSON-Array aus `{platform, name, id, url}` (`url` kann `null` sein), für einen PR-Kommentar, einen Smoke-Test oder einen Slack-Schritt. |
| `plan` | Mit `deploy: dry-run`: was gestartet würde, ein JSON-Array aus `{platform, name, action}` von `deploys deploy-changed --json`. Nichts wurde gestartet. |
| `deployed` | `true`, wenn jeder Start gelang und jeder Zustand gelesen werden konnte. Sonst scheitert der Schritt, nachdem er die Outputs geschrieben hat. |
| `risk`, `risky` | Das höchste Risiko dessen, was wartet (`green`, `yellow`, `red`; leer, wenn nichts verglichen wurde), und die Projekte, die gelb oder rot sind. |
| `unchecked` | Die Projekte mit Änderungen, deren Risiko nicht geprüft wurde. |
| `states` | Mit `wait`: JSON, Projektname zu `ready`, `failed`, `timeout` oder `unknown` (die Plattform ließ sich nicht fragen). |
| `skipped` | Mit `only-changed`: `true`, wenn nichts wartet, damit spätere Schritte ihre Arbeit überspringen können. |
| `failed-builds`, `live` | Mit `wait`: die Projekte, deren Build fehlschlug, und `true`, wenn jeder Build rechtzeitig live ging. |

Als Prüfung an Pull Requests oder vor einem geplanten Deploy macht `fail-on-risk: red` aus einem roten Risiko einen
fehlgeschlagenen Check, also bekommt eine Migration oder eine geänderte Lockfile erst einen Blick. `max-cost: 5` tut dasselbe für
die geschätzten Kosten des nächsten Deploys.

An einem Pull Request zeigt `dry-run: true` mit `comment-on-pr: true` den Plan als Kommentar und startet nichts; siehe
`examples/pr-plan-comment.yml`. Nur auf Nachfrage: `examples/pr-command.yml` schreibt denselben Kommentar, wenn jemand mit
Schreibrecht `/deploy-center plan` kommentiert.

Das Vier-Augen-Prinzip im Pull Request: `examples/team-approval.yml` hält einen Kommentar aktuell mit dem, was ein
Produktions-Deploy des Projekts noch braucht (`deploys team ask <Projekt> --json`: nötige und erteilte Freigaben). Es gibt nichts frei und deployt nichts.

`plan` füttert einen Freigabe-Schritt: Führe die Action mit `deploy: dry-run` aus, zeig `steps.<id>.outputs.plan` in einer
Job-Zusammenfassung oder einer Nachricht und lass einen zweiten Job mit `environment:` (erforderliche Reviewer) das echte
`deploy: true` ausführen.

Die Outputs `count`, `names` und `projects` nennen weiter jedes geänderte Projekt, das die Tokens sehen; nur der Deploy ist auf
`repo` beschränkt. So geht es: Jedes andere Projekt kommt in `ignored.json` im eigenen Einstellungsordner des Laufs (in
`RUNNER_TEMP`, nach dem Job weg), und `deploy-changed --json` wird zuerst gefragt, was es starten würde. Der Schritt scheitert und
startet nichts, wenn sich die Projektliste nicht lesen lässt, wenn ein Name in diesem Repo und in einem anderen vorkommt (ihn zu
deployen würde beide starten) oder wenn noch etwas außerhalb von `repo` gestartet würde.

Jeder Schritt schreibt auch eine kurze Zusammenfassung auf die Job-Seite. Lässt sich der Zustand eines Projekts nicht lesen,
warnt der Schritt und lässt dieses Projekt weg. Es wird nie als aktuell gezählt.

Das Beispiel [examples/deploy-on-marker.yml](examples/deploy-on-marker.yml) deployt nur, wenn der letzte Commit eines Pushs mit
`[deploy]` beginnt oder wenn jemand den Workflow von Hand ausführt und das Häkchen setzt. Für einen Deploy nach Zeit siehe
[../../examples/daily-deploy.yml](../../examples/daily-deploy.yml).

Noch nicht getestet: ein Lauf auf GitHubs Runnern gegen echte Konten. Die Skripte der Schritte sind lokal mit einem
Stellvertreter-`deploys` getestet (`integrations/tests/run.sh`); siehe die Tabelle in [../README.de.md](../README.de.md#was-getestet-wird-und-was-nicht).

# GitHub Pages in Deploy Center

Eine Pages-Site, die mit GitHub Actions gebaut wird, veröffentlicht, wenn ihr Workflow läuft. Deploy Center zeigt den neuesten Lauf des Workflows jedes Repositorys, das du nennst, und **startet ein Deploy, indem es diesen Workflow** auf seinem Branch auslöst (Dispatch). Den Push-Auslöser abschalten, eine Site zurückrollen oder Logs lesen (GitHub gibt die als Zip oder gar nicht) kann es nicht: Das wird abgelehnt.

## Was du brauchst

- Ein Repository, dessen Pages-Quelle "GitHub Actions" ist, mit einem Workflow, der `on: workflow_dispatch` hat.
- Ein Token (fein abgestuft: **Actions** lesen und schreiben, **Pages** lesen, Metadata lesen; oder ein klassisches Token mit `repo`). `GITHUB_PAGES_TOKEN`, `GH_TOKEN` oder `GITHUB_TOKEN`, in dieser Reihenfolge, oder der Schlüsselbund-Eintrag `deploy-center-ghpages`.

## Einschalten

```bash
deploys providers enable ghpages
```

Nenn deine Sites. Entweder in der Umgebung, `owner/repo[:workflow.yml[@branch]]`, durch Leerzeichen getrennt (Workflow standardmäßig `pages.yml`, Branch `main`):

```bash
export DEPLOYS_GHPAGES_SITES="example/docs:deploy.yml@main example/blog"
```

oder in `~/.config/deploys/ghpages.json`:

```bash
deploys ghpages add example/docs deploy.yml main
```

`deploys ghpages remove example/docs` nimmt eine wieder heraus. Dann speicher das Token:

```bash
pbpaste | deploys ghpages set-key
```

Es wird ausprobiert (`GET /rate_limit`) und nur dann im Schlüsselbund gespeichert, wenn GitHub es annimmt. Es geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Von hier aus nicht möglich: Die API von GitHub kann die Auslöser eines Workflows nicht ändern. Nimm den Auslöser `push` selbst aus der Workflow-Datei. `deploys ghpages autodeploy-off` wird ohne Aufruf abgelehnt, und eine Site erscheint mit `auto: false`, weil ihre Auslöser nicht gelesen werden.

## Von Hand deployen

```bash
deploys ghpages deploy <repo> --yes
```

Das ist `POST /repos/{owner}/{repo}/actions/workflows/{workflow}/dispatches` mit dem Branch der Site. Der neue Lauf wird ein paarmal gesucht (`DEPLOYS_GHPAGES_POLLS`, standardmäßig 6, im Abstand von 3 s); die Deploy-ID ist die Run-ID. Ist der Lauf noch nicht gelistet, hat die Antwort keine ID und sagt das. `--sha` (ein Dispatch läuft auf einem Branch), `--preview` und `--no-cache` werden abgelehnt. `deploys ghpages cancel <repo> <run id>` bricht einen Lauf ab, der wartet oder läuft.

## Weitere Befehle

`deploys ghpages list`, `latest <repo>`, `status <repo> <run id>`, `url <repo> [--dashboard]` (das Dashboard ist die Seite des Workflows auf GitHub), `doctor`.

## Grenzen und Ratenlimits

Ein Lauf mit `queued`, `waiting`, `requested` oder `pending` wartet; `in_progress` baut; `success` (oder `neutral`) ist fertig; `cancelled` und `skipped` sind abgebrochen; alles andere ist fehlgeschlagen. `lastSha` und `lastMsg` kommen vom neuesten erfolgreichen Lauf. Eine Site, deren Pages-Einstellungen sich nicht lesen lassen, wird mit einer Warnung gelistet, nicht mit einem Fehler. `rateLimit` im Doctor kommt von `GET /rate_limit` (core); `expiresAt` ist `null`. Nicht an einem echten Konto geprüft.

## Azure Static Web Apps (und andere Hosts mit Workflow-Build)

Auch Azure Static Web Apps bauen über einen GitHub-Workflow, darum kann derselbe Provider sie starten. Nimm den Workflow, den Azure dir angelegt hat (oft `azure-static-web-apps-<name>.yml`), als Site auf. In seinem `on:`-Block muss neben `push` auch `workflow_dispatch` stehen:

```yaml
on:
  push:
    branches: [main]
  workflow_dispatch:
```

```bash
deploys ghpages add example/webapp azure-static-web-apps-example.yml main
deploys ghpages deploy example/webapp --yes
```

Die Liste zeigt dann den neuesten Lauf dieses Workflows. Die angezeigte Pages-Adresse gehört zu GitHub Pages und kann bei Azure leer sein: Öffne die Site im Azure-Portal. Deploy Center liest die Auslöser des Workflows nicht und kann daher nicht sagen, ob `workflow_dispatch` fehlt; fehlt er, erscheint "GitHub did not start the workflow". Einen eigenen Azure-Provider braucht es dafür nicht.

## Rückgängig machen

Ein Dispatch ist ein gewöhnlicher Workflow-Lauf; um zu einer älteren Version zurückzugehen, starte einen älteren erfolgreichen Lauf in GitHub (Actions) neu. Nimm Sites mit `deploys ghpages remove` heraus, lösch den Schlüsselbund-Eintrag `deploy-center-ghpages` und widerrufe das Token bei GitHub.

# Deploy-Hooks (jeder Host mit einer URL, die einen Build startet)

Viele Hosts geben dir eine geheime URL. Eine Anfrage daran startet einen Build. Beispiele sind Deploy-Hooks von Cloudflare Pages, Build-Hooks von Netlify, DigitalOcean App Platform, Coolify, Dokploy, eingehende Webhooks von Amplify und `workflow_dispatch` eines CI. Der Anbieter `hook` macht aus jeder solchen URL ein Projekt, das Deploy Center von Hand deployen kann.

Er ist opt-in. Nichts erscheint, bis du einen Hook hinzufügst.

## Was er kann und was nicht

| | |
|---|---|
| Deployen | ja: eine Anfrage an die URL. Sie wird nie wiederholt, weil eine Wiederholung einen zweiten Build starten könnte. |
| Status | **nur "triggered"**. Hinter einem Hook steht keine Status-API. Eine 2xx-Antwort zählt als `ready` mit `lastState: "triggered"`. Der Build selbst kann beim Host trotzdem fehlschlagen; verfolge ihn dort. |
| Wartende Commits | ja, wenn du `--repo` angibst. Der Commit, der beim letzten erfolgreichen Auslösen der Kopf des Branches war, wird vermerkt. `deploys changed` zählt dann die Commits, die seitdem dazukamen. Dafür braucht es `gh`. |
| Auto-Deploy abschalten | nein. Das ist eine Einstellung beim Host (siehe unten). `deploys hook autodeploy-off` sagt das und hört auf. |
| Abbrechen, Zurückrollen, Logs, Vorschau, einen bestimmten sha deployen | nein |

## Befehle

```bash
deploys providers enable hook
deploys hook add <name> <url|-> [--repo owner/name] [--ref main] [--site https://…] \
                 [--status-url https://…] [--method POST] [--header 'Name: value'] [--body '{…}']
deploys hook remove <name>
deploys hook list
deploys hook deploy <name>
deploys hook set-key <name>      # die gespeicherte URL ersetzen, gelesen von stdin
deploys hook doctor              # JSON, URLs maskiert
```

Der Hook-Anbieter ist standardmäßig aus. Schalte ihn einmal mit `deploys providers enable hook` ein; `providers/hook.sh` läuft auch für sich allein, mit denselben Argumenten.

`add` für einen Namen, den es schon gibt, aktualisiert diesen Hook: Was du angibst, ändert sich, der
Rest (Methode, Header, Body, Repo, Ref, Site) bleibt, und die Antwort nennt, was blieb. Angegebene
Header kommen zu den vorhandenen dazu; um einen loszuwerden, entferne den Hook mit `remove` und füg ihn
neu hinzu.

**Wohin die Adresse zeigen darf.** Kein `user@` vor dem Host (`https://evil.com@127.0.0.1/x` geht an 127.0.0.1). Ein
Name wird beim Hinzufügen aufgelöst und noch einmal, wenn der Hook auslöst; zeigt er auf eine private oder lokale Adresse
(auch über `nip.io` oder eine DNS-Antwort, die sich später ändert), wird er abgelehnt, und curl bekommt die Adresse, die
geprüft wurde (`--allow-private`, wenn das gewollt ist). Nur `localhost` darf einfaches `http` nutzen.

**Eine Status-Adresse.** Ein Hook hat keine Status-API, eine gute Antwort heißt also nur "ausgelöst". Hat der Host eine
Seite, die den letzten Build als JSON meldet (`{"status": "building"}`, `phase` oder `state` gehen auch), nenn sie mit
`--status-url`: `deploys hook status <name>` und `deploys watch` zeigen dann daraus building, ready oder failed. Die
Wörter, die zählen: `ready` `success` `succeeded` `live` `deployed` (ready), `building` `in_progress` `running` `queued`
`pending` (building), `failed` `error` `canceled` (failed); alles andere fällt auf die Antwort des Auslösens selbst
zurück. Für diese Adresse gelten dieselben Regeln.
Meldet die Adresse nach einem Auslösen `failed` oder `canceled`, wartet das Projekt in `deploys changed` weiter; `deploy-changed` und die Zeitpläne bauen denselben Commit nicht von selbst noch einmal (`--force "warum"` tut es). Ohne Status-Adresse sieht niemand einen gescheiterten Build, ein gutes Auslösen zählt dann als live.
Eine Liste zählt mit ihrem ersten (neuesten) Eintrag: `[…]`, `deployments` (DigitalOcean) oder `workflow_runs` (GitHub, ein beendeter Lauf nach seiner `conclusion`).
Eine Status-Adresse auf demselben Host wie die Hook-URL (gleiches Schema und gleicher Port) wird mit den Headern des Hooks gefragt, darf also ein Token verlangen; andere Adressen bekommen sie nicht.
Die Liste fragt alle Status-Adressen gleichzeitig und wartet je 5 s (`hook status` und `watch` warten 20 s).

Ein Auslösen, das der Host abgelehnt hat (eine 4xx-Antwort) oder das nie rausging (keine Verbindung, kein solcher Host),
hält den nächsten Versuch nicht eine Minute auf; nach einem 5xx oder einer Zeitüberschreitung schon, weil ein Build
gestartet sein kann.

Gib `-` als URL an, um sie von stdin zu lesen. Die URL bleibt dann aus deinem Shell-Verlauf:

```bash
pbpaste | deploys hook add blog - --repo me/blog --site https://blog.example.com
```

## Geheimnisse

- **Die URL ist ein Geheimnis.** Wer sie hat, kann Builds starten. Auf einem Mac kommt sie in den Schlüsselbund als `deploy-center-hook-<name>`. Ohne Schlüsselbund (Linux) kommt sie nach `~/.config/deploys/hook-urls/<name>`, Modus 0600. `hooks.json` hält sie nie.
- **Sie ist überall maskiert.** `list`, `doctor`, `json` und Fehlermeldungen zeigen nur `https://host/•••`. Die URL erreicht curl über stdin, nie auf seiner Kommandozeile; sie taucht also nicht in `ps` auf.
- **Header-Werte sind Verweise, keine Geheimnisse.** Schreib `--header 'Authorization: Bearer $GH_TOKEN'`. `$VAR` und `${VAR}` werden beim Auslösen aus der Umgebung gelesen. Sonst wird nichts ersetzt und nichts mit `eval` ausgeführt. Der Schlüssel einer Plattform (`RENDER_API_KEY`, `GITHUB_TOKEN`, `GITLAB_TOKEN`, `COOLIFY_TOKEN` …) geht nur per https an diese Plattform (Coolify: der Host aus `COOLIFY_URL`), eine geänderte `hooks.json` kann ihn also nicht woanders hinschicken; für einen anderen Host braucht es `export DEPLOYS_HOOK_ENV_ALLOW="NAME@host"`. Ist die Variable nicht gesetzt, löst der Hook nicht aus. Ein Header, der wie ein Zugangsdatum aussieht (Authorization, Auth, Token, Key, Secret, Password, Cookie, Session, Signature, in jeder Schreibweise: auch `X-API-KEY`), oder dessen Wert wie ein bekannter Token aussieht (`ghp_…`, `sk-…`, `xoxb-…` …), wird abgelehnt, wenn er keine Variable nennt.
- **`--body` und `--status-url` enthalten keine Geheimnisse.** Beide stehen so, wie sie geschrieben sind, in `hooks.json`. Ein Body mit einer bekannten Token-Form oder einem festen Wert unter einem Schlüssel, der nach Zugangsdatum aussieht (`"token": "…"`), wird abgelehnt, ebenso eine Status-URL mit einer Token-Form oder einem Parameter wie `?access_token=…` oder `&key=…`.
- `deploys hook remove` löscht die hier gespeicherte URL. Beim Host funktioniert sie weiter, bis du sie dort löschst oder erneuerst.

## Rückgängig machen

```bash
deploys hook remove <name>
```

entfernt den Hook hier: seinen Eintrag in `hooks.json`, seinen Zustand und die gespeicherte URL (der
Schlüsselbund-Eintrag `deploy-center-hook-<name>` auf einem Mac, sonst `~/.config/deploys/hook-urls/<name>`). Lösch
oder erneuere die URL danach beim Host, denn dort funktioniert sie weiter, bis du das tust.

## Dateien

`~/.config/deploys/hooks.json`:

```json
[
  {"name": "blog", "method": "POST", "repo": "me/blog", "ref": "main", "site": "https://blog.example.com"},
  {"name": "ci", "method": "POST",
   "headers": {"Authorization": "Bearer $GH_DISPATCH", "Accept": "application/vnd.github+json"},
   "body": "{\"ref\":\"main\"}", "repo": "me/app", "ref": "main"}
]
```

`~/.config/deploys/hook-state.json` hält das letzte Auslösen jedes Hooks: `{ok, http, at, sha, msg}`. Nach einem fehlgeschlagenen Auslösen kommt `error` dazu, und der `sha` des letzten guten Auslösens bleibt.

## Beispiele

### Deploy-Hook von Cloudflare Pages

Geh zu Workers & Pages, dann zu deinem Projekt, dann Settings, dann Builds, dann **Deploy hooks**. Leg einen für den Produktions-Branch an und kopier die URL. Sie sieht so aus: `https://api.cloudflare.com/client/v4/pages/webhooks/deploy_hooks/<id>`.

```bash
pbpaste | deploys hook add site - --repo me/site --ref main --site https://site.pages.dev
```

Damit nicht jeder Push baut, geh zu Settings, dann Builds, dann **Branch control**. Schalte automatische Produktions-Deployments ab und setz Vorschau-Deployments auf "None", wenn du auch die nicht willst.

### Coolify

Geh in der Ressource zu **Webhooks**. Kopier den Deploy-Webhook (`https://coolify.example.com/api/v1/deploy?uuid=<uuid>&force=false`). Er braucht ein API-Token, das du unter Keys & Tokens, dann API tokens anlegst.

```bash
export COOLIFY_TOKEN=…   # in deinem Shell-Profil, nicht in der Datei
export COOLIFY_URL=https://coolify.example.com   # nur an diesen Host geht der Token
pbpaste | deploys hook add api - --method GET --header 'Authorization: Bearer $COOLIFY_TOKEN' \
  --repo me/api --site https://api.example.com
```

Schalte **Auto Deploy** in den Einstellungen General / Advanced der Ressource ab. Mit dem eigenen [Coolify-Anbieter](coolify.de.md) geht das auch von hier.

### DigitalOcean App Platform

App Platform hat keinen anonymen Hook. Sein API-Endpunkt für ein neues Deployment taugt als einer:

```bash
export DO_TOKEN=…
deploys hook add shop "https://api.digitalocean.com/v2/apps/<app-id>/deployments" \
  --header 'Authorization: Bearer $DO_TOKEN' --body '{"force_build":true}' \
  --repo me/shop --site https://shop.example.com
```

Die App-ID ist hier kein Geheimnis, der Anbieter speichert die URL aber trotzdem wie jede andere. Um das Bauen bei Push abzuschalten, geh in die Settings der App, dann zur Komponente, dann Source, und nimm das Häkchen bei **Autodeploy** weg.

### GitHub Actions `workflow_dispatch`

Das passt, wenn dein Deploy ein Workflow mit `on: workflow_dispatch` ist. Leg ein fein abgestuftes Token mit *Actions: read and write* auf dem Repo an.

```bash
export GH_DISPATCH=github_pat_…
deploys hook add app "https://api.github.com/repos/me/app/actions/workflows/deploy.yml/dispatches" \
  --header 'Authorization: Bearer $GH_DISPATCH' --header 'Accept: application/vnd.github+json' \
  --body '{"ref":"main"}' --repo me/app --ref main
```

GitHub antwortet mit `204 No Content`, das zählt als ausgelöst. Der Lauf erscheint im Tab Actions des Repos.

### GitHub Pages und Surge (statische Sites)

GitHub Pages und Surge haben keinen eigenen Deploy-Hook; ein Workflow baut die Site und lädt sie hoch,
der Dispatch oben ist also der Hook. Gib dem Workflow nur `on: workflow_dispatch` (kein `push:`), damit
ein Push nichts baut. Für GitHub Pages gilt das nur, wenn unter Settings → Pages → Source
**GitHub Actions** steht; mit "Deploy from a branch" baut Pages trotzdem jeden Push:

```yaml
on: workflow_dispatch
permissions: { contents: read, pages: write, id-token: write }
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: github-pages
    steps:
      - uses: actions/checkout@v4
      - run: npm ci && npm run build
      - uses: actions/upload-pages-artifact@v3
        with: { path: dist }
      - uses: actions/deploy-pages@v4
```

Für Surge sind die letzten beiden Schritte `npx surge dist my-site.surge.sh` mit `SURGE_TOKEN` aus den
Secrets des Repos. Füg ihn dann wie oben hinzu, mit `--site https://me.github.io/app` (oder der
surge.sh-Adresse), damit `deploys open` und die Site-Prüfung wissen, wo er wohnt.

### Netlify, Dokploy, Amplify und andere

Das Muster ist dasselbe: Hook-URL kopieren, dann `pbpaste | deploys hook add <name> - --repo … --site …`. Die Build-Hooks von Netlify stehen unter Project configuration, dann Developer settings, dann Continuous deployment, dann **Build hooks**. Netlify hört mit **Stop builds** unter Build settings auf, bei Push zu bauen.

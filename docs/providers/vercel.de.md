# Vercel

Standardmäßig an. `deploys` erledigt alles über die Vercel-CLI und hält deshalb nie ein eigenes Vercel-Token.

## Was es dir spart: Build-Minuten

Vercel baut jedes verbundene Projekt bei jedem Push: Produktion auf dem Produktions-Branch, eine Vorschau auf jedem anderen
Branch. Mit Auto-Deploy aus baut ein Push nichts, und du deployst einmal, wenn du es entscheidest. Der
[Build-Kosten-Rechner](https://deploycenter.app/vercel-build-cost-calculator/) und `deploys simulate` schätzen, was das für dich wert ist.

## Einrichten

```bash
npm i -g vercel
vercel login
```

In CI setzt du `VERCEL_TOKEN`, statt dich anzumelden, und installierst die CLI im Runner. `deploys doctor` sagt, was fehlt.
Sieht dein Login mehrere Teams, wähle eins mit `deploys vercel team <id>` (oder `DEPLOYS_VERCEL_TEAM`).
`deploys vercel team add <id>` zeigt ein weiteres Team in derselben Liste (`remove <id>` nimmt es heraus).
Start, Rollback, Status, Vorschauen und Auto-Deploy aus/an fragen dann das Team, zu dem das Projekt gehört; ein
Name, den zwei Teams haben, steht einmal in der Liste. Kosten, Domains, Variablen-Befehle und
`vercel status <Deployment-Id>` fragen weiter nur das gewählte Team: `DEPLOYS_VERCEL_TEAM=<id>` für ein anderes.

## Keine "Authorize Device"-Seite mehr

`deploys` nimmt das Token aus dem Schlüsselbund (`deploys vercel set-key`), wenn es eins gibt. Ein einfaches `vercel` in deiner
Shell kennt aber nur das CLI-Login, das nach ein paar Stunden abläuft und dann die Seite "Authorize Device" öffnet. Damit jeder
`vercel`-Aufruf dasselbe Token nimmt, stell den Shim an den Anfang deines `PATH`:

```bash
install -m 755 integrations/vercel-shim/vercel ~/.local/bin/vercel
```

`vercel login` und `vercel logout` gehen durch, und ein ausdrücklich gesetztes `VERCEL_TOKEN` gewinnt.

## Auto-Deploy ausschalten

```bash
deploys vercel autodeploy-off <projekt>      # oder --all
```

Das trennt die Git-Verbindung des Projekts. Repo und Produktions-Branch werden vorher in
`~/.config/deploys/vercel-repos.json` geschrieben, weil Vercel sie vergisst. GitHub-Workflows und Deploy-Hooks, die
deployen, funktionieren weiter; `deploys triggers` listet sie. Ein Projekt ohne gemerktes Repo gilt als nicht deploybar,
bis du sagst, woher es deployt: `deploys vercel map <projekt> <owner/repo> [branch]`.

## Deployen

```bash
deploys vercel deploy <projekt>              # der neueste Commit des gemerkten Branches
deploys vercel deploy <projekt> --preview    # erst eine Vorschau
deploys vercel deploy <projekt> --sha <commit>
```

`--sha` deployt diesen Commit statt des neuesten. Vercel ist hier der Host mit Vorschau-Deploys; Render hat keine.

## Weitere Befehle

| Befehl | Was er tut |
| --- | --- |
| `deploys vercel list` | die Projekte, ob ein Push sie baut (`manual`, wenn nicht), und das neueste Deployment |
| `deploys status` | was gerade baut oder fehlgeschlagen ist, auf jedem Host |
| `deploys logs <projekt> [zeilen]` | das Ende des neuesten Build-Logs |
| `deploys logs <projekt> [zeilen] --runtime` | was die Produktion in der letzten Stunde protokolliert hat (`vercel logs`, nur Team-Projekte) |
| `deploys vercel rollback <projekt>` | Produktion zurück auf das Deploy vor dem aktuellen |
| `deploys vercel cancel <deploy-id>` | hält einen laufenden Build an |

## Rückgängig machen

```bash
deploys vercel autodeploy-on <projekt>       # oder --all: verbindet Git wieder aus vercel-repos.json
```

Prüfe danach unter Project → Settings → Git → Production Branch, ob der gemerkte Branch eingetragen ist. Behalte
`vercel-repos.json`, bis jedes Projekt wieder verbunden ist: Für ein Projekt, das du mit Deploy Center getrennt hast, ist sie
die einzige Notiz, woher es deployt hat. Mehr: [AUTO-DEPLOY.de.md](../AUTO-DEPLOY.de.md), [TROUBLESHOOTING.de.md](../TROUBLESHOOTING.de.md#vercel).

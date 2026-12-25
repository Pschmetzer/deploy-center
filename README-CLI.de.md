# deploys: die CLI von Deploy Center

Die deutsche Fassung von [README-CLI.md](README-CLI.md).

`deploys` schaltet Auto-Deploy bei Vercel und Render ab (und, wenn du es einschaltest, bei Netlify, Cloudflare Pages,
AWS Amplify, DigitalOcean App Platform, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb,
Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Argo CD, Cloudflare Workers, Deno Deploy und jedem Deploy-Hook) und deployt dann von Hand: was sich geändert hat, wenn du es sagst. Es
ist dasselbe Skript, das die Mac-App ausführt, und es läuft allein auf macOS, Linux, WSL und in CI. MIT-Lizenz.
Website: [deploycenter.app](https://deploycenter.app/).

## Installieren

**Skript** (macOS, Linux, WSL): lädt das neueste Release, prüft seine SHA-256 gegen die `checksums.txt` des Releases
und installiert nach `~/.local/bin`. Ohne sudo.

```bash
curl -fsSL https://deploycenter.app/install.sh | sh
```

Optionen kommen hinter `sh -s --`:

```bash
curl -fsSL https://deploycenter.app/install.sh | sh -s -- --prefix /usr/local     # /usr/local/bin; fragt nur nach sudo, wenn nötig, und sagt es
curl -fsSL https://deploycenter.app/install.sh | sh -s -- --version <x.y.z>       # ein bestimmtes Release
curl -fsSL https://deploycenter.app/install.sh | sh -s -- --uninstall             # wieder entfernen (die Konfiguration bleibt)
```

Das Skript erst lesen: `curl -fsSLO https://deploycenter.app/install.sh`, dann `sh install.sh --help`.
Zwei Umgebungsvariablen für CI: `DEPLOYS_INSTALL_BASE` lädt von einem Spiegel statt von den GitHub-Releases, `DEPLOYS_REQUIRE_DEPS=1` lässt die Installation bei einem fehlenden Pflichtwerkzeug scheitern (Exit 3).
In CI hol dir eine Kopie, die an ein Release gebunden ist und standardmäßig dieses Release installiert:
`curl -fsSL https://deploycenter.app/install/<x.y.z>.sh | sh` (die Kopie eines Releases ist das Skript zum Stand
seines Tags; `--version latest` fragt weiterhin nach dem neuesten). Mit `--sha256 <hash>` ist auch das Tarball
festgelegt. Es installiert die Dateien nach `<prefix>/lib/deploys/` und einen kleinen Starter nach
`<prefix>/bin/deploys` und listet dann auf, was fehlt (`jq`, `gh`, `vercel`, …), mit dem Installationsbefehl für dein
System.

**Homebrew** (macOS und Linux):

```bash
brew install pschmetzer/tap/deploys
```

Homebrew 6 bittet dich einmal, einem fremden Tap zu vertrauen: `brew trust pschmetzer/tap`. Die Mac-App
(`brew install --cask deploy-center`) hat ihre eigene Kopie der CLI dabei; du brauchst nicht beides.

**Nix** (Linux und macOS, mit Flakes): `nix run github:Pschmetzer/deploy-center -- changed` oder
`nix profile install github:Pschmetzer/deploy-center`. Für oh-my-zsh gibt es ein kleines [Plugin](integrations/oh-my-zsh/).

**Docker** (CI, oder lokal nichts installiert): Das Image hat bash, jq, curl, git, gh und eine festgelegte
Vercel-CLI. Baue es aus einem Checkout:

```bash
docker build -f integrations/docker/Dockerfile -t deploys .
docker run --rm -e VERCEL_TOKEN -e RENDER_API_KEY -e GH_TOKEN -v "$PWD/deploys-config:/config" deploys changed --json
```

Siehe [integrations/docker](integrations/docker/README.de.md). Für GitHub Actions gibt es außerdem
[eine Action](integrations/action/README.de.md).

**Von Hand:** Lade `deploys-cli-<version>.tar.gz` und `checksums.txt` von den
[Releases](https://github.com/Pschmetzer/deploy-center/releases), führe `sha256sum -c checksums.txt --ignore-missing`
aus (macOS: `shasum -a 256 -c checksums.txt --ignore-missing`), entpacke und lege den Ordner irgendwohin; starte
`deploys` aus ihm heraus (es liest `VERSION` und `providers/` neben sich).

## Voraussetzungen

| Werkzeug | Gebraucht für |
| --- | --- |
| `bash` (3.2 oder neuer), `curl` | alles |
| `jq` (1.6 oder neuer) | alles |
| Vercel-CLI (`npm i -g vercel`) | Vercel-Projekte |
| GitHub-CLI `gh` | optional: was auf GitHub auf einen Deploy wartet (Commits, PRs) |
| GitLab-CLI `glab` oder `GITLAB_TOKEN` | optional: dasselbe für Repos auf GitLab ([docs/GITLAB.de.md](docs/GITLAB.de.md)) |
| `aws`-CLI | nur für AWS Amplify |
| `openssl` | nur für `deploys certs` (Daten der TLS-Zertifikate) |
| `git` | nur für `deploys hooks install` |
| `perl` | `autofix` und `ai` (Schlüssel in Logs maskieren), `check` und das Zeitlimit für Aufrufe von `gh`/`vercel`; auf jedem Mac und in den meisten Linux-Images |
| `security` (macOS) | der Schlüsselbund; auf Linux und in CI kommen die Schlüssel stattdessen aus Umgebungsvariablen (unten) |
| `column` | optional: ohne es füllt awk die Tabellen auf (`bsdextrautils` auf Debian/Ubuntu) |

## Linux und WSL

Die CLI ist reines Bash mit `curl` und `jq`; Lesen, Deployen, `deploys changed`, `plan`, `verify`, `ci` und die Prüfungen
laufen unter Linux, in WSL und in Shells mit diesen Werkzeugen genauso. Anders ist:

- **Schlüssel** kommen aus Umgebungsvariablen (oder `<NAME>_CMD`, einem Befehl, der den Schlüssel ausgibt) statt aus dem
  Schlüsselbund: unter Linux gibt es kein `security`. `deploys doctor` zeigt, wo jeder Schlüssel gefunden wurde.
- **Geplante Jobs** (`schedule`, `autoship`, `nightly`, `prs schedule`, `morning`, `clean`, die perf-Agenten, `desktop-sessions`)
  legen einen macOS-Launch-Agent an (`launchctl`). Unter Linux installieren sie nichts: derselbe Befehl läuft dort aus cron
  oder einem systemd-Timer, zum Beispiel `deploys deploy-changed --yes` nachts.
- **Nur für den Mac**: `desktop-sessions`, `login-items`, `startup` und die Time-Machine- und Xcode-Teile von `perf` und
  `disk` lesen macOS-Ordner und -Werkzeuge; unter Linux finden sie nichts und sagen das.
- **WSL**: `deploys` in der Linux-Seite ausführen, mit `~/.config/deploys` als Konfigurationsordner; eine Shell auf der
  Windows-Seite sieht ihn nicht. Benachrichtigungen können an `DEPLOYS_NOTIFY_CMD` gehen (zum Beispiel `notify-send` oder
  ein Webhook mit `curl`).

## Wo jeder Befehl beschrieben ist

`deploys --help` listet alle auf. Die vollständige Referenz ist [docs/CLI.md](docs/CLI.md)
([online](https://deploycenter.app/docs/cli/), eine deutsche Kurzfassung in [docs/CLI.de.md](docs/CLI.de.md)); die
Handbuchseite wird mit dem Skript und mit Homebrew installiert (`man deploys`).

| Befehle | Seite |
| --- | --- |
| `list`, `changed`, `deploy`, `deploy-changed`, `watch`, `logs`, `rollback`, `cancel`, `open`, `diff`, `notes`, `history`, `explain` | [docs/CLI.md](docs/CLI.md) |
| `plan`, `ci`, `window`, `verify`, `readonly`, `rules`, `risk`, `simulate`, `idle`, `status` | [docs/SAFE-DEPLOY.de.md](docs/SAFE-DEPLOY.de.md) |
| `guard`, `autodeploy allow\|allowed\|revoke` | [docs/GUARD.de.md](docs/GUARD.de.md) |
| `autofix`, `ai` | [docs/AUTOFIX.de.md](docs/AUTOFIX.de.md), [docs/CLAUDE-IN-APP.de.md](docs/CLAUDE-IN-APP.de.md) |
| `scan`, `check` | [docs/SCAN.de.md](docs/SCAN.de.md) |
| `costs`, `ledger`, `price`, `budget` | [docs/SAVINGS.de.md](docs/SAVINGS.de.md), [docs/CLI.md](docs/CLI.md) |
| `journal`, `triggers`, `certs`, `metrics`, `creds`, `schedule`, `watch` | [docs/CLI.md](docs/CLI.md), [docs/JOURNAL.de.md](docs/JOURNAL.de.md) |
| `team`, `config` | [docs/TEAM.de.md](docs/TEAM.de.md) |
| `providers`, `netlify`, `cloudflare`, `amplify`, `coolify`, `fly`, `railway`, `heroku`, `firebase`, `ghpages`, `koyeb`, `northflank`, `scalingo`, `azureswa`, `cloudrun`, `clevercloud`, `platformsh`, `argocd`, `workers`, `deno`, `hook` | [docs/PROVIDERS.de.md](docs/PROVIDERS.de.md), [docs/providers/](docs/providers/README.de.md) |
| `gitlab` | [docs/GITLAB.de.md](docs/GITLAB.de.md) |
| `hooks install` (ein Git-Hook in einem Repo) und der Ordner `hooks.d` (Skripte rund um einen Deploy) | [docs/CLI.md](docs/CLI.md) |
| `control` (Claude-Code-Sitzungen: auflisten, Nachricht senden, abbrechen, aufräumen) | [Claude-Code-Sitzungen](#claude-code-sitzungen) unten |
| `prs` (Pflege der Pull Requests, `speed` für einen Rückstau) | [docs/PRS.de.md](docs/PRS.de.md) |
| `perf` (Leistungswächter: Zustand des Macs, Aufräumen von Docker, Simulator und Caches) | [docs/PERF.de.md](docs/PERF.de.md) |
| `sys-watch`, `stuck-checks`, `notify` (Platte, RAM, Akku und große Caches; hängende Testläufe deiner Claude-Sitzungen; eine Mitteilung am Mac und ein Push-Webhook) | [docs/CLI.md](docs/CLI.md), geplante Vorlagen in [examples/scheduled/](examples/scheduled/README.de.md) |
| `repos` (Checkouts, Aufräumen, Rettung in Entwurfs-PRs) | [docs/REPOS.de.md](docs/REPOS.de.md) |
| `local-sessions`, `desktop-sessions` | [docs/LOCAL-SESSIONS.de.md](docs/LOCAL-SESSIONS.de.md) |
| `tasks` (deine Prompts für eine Claude-Routine nach Zeitplan) | [docs/TASKS.de.md](docs/TASKS.de.md) |
| `disk` (was Platz belegt, was wiederkommen kann) | [docs/CLI.md](docs/CLI.md#disk-what-is-gone-for-good-what-can-come-back) |
| `site-check` (fünfzehn Checks der Produktionsseiten) und `repo-check` (die GitHub-Repos), jeder auch einzeln | [docs/CLI.md](docs/CLI.md) |
| `settings` (die Einstellungen dieses Macs als eine Datei für einen anderen Mac, datierte Sicherungen, `diff`), `export` (Journal und Vercel-Kosten als CSV oder JSON) | [docs/CLI.md](docs/CLI.md), [Umzug auf einen neuen Mac](https://deploycenter.app/de/anleitungen/deploy-center-auf-einen-neuen-mac-umziehen/) |

## Erste Schritte

```bash
deploys doctor                      # Werkzeuge und Zugänge, als JSON
vercel login                        # oder VERCEL_TOKEN, siehe unten
deploys vercel list                 # deine Projekte, und ob ein Push sie noch deployt
deploys vercel autodeploy-off --all # Pushes bauen nicht mehr (das Repo wird vorher gemerkt)
deploys changed                     # was auf GitHub Commits hat, die nicht live sind
deploys deploy-changed              # zeigt die Liste; mit --yes wird sie deployt
```

Render: `export RENDER_API_KEY=…` (auf einem Mac legt `deploys render set-key` ihn stattdessen im Schlüsselbund ab),
dann `deploys render list`. `deploys --help` listet jeden Befehl. Tab-Vervollständigung:
`eval "$(deploys completion bash)"` in `~/.bashrc` (oder `zsh` in `~/.zshrc`; fish: `deploys completion fish | source`).

## Claude-Code-Sitzungen

`deploys control` beobachtet die Claude-Code-Sitzungen auf diesem Mac. Es braucht die Plugin-Option `session_control`
(standardmäßig aus; siehe [integrations/claude-code](integrations/claude-code/README.de.md)), die je Sitzung eine kleine
Heartbeat-Datei nach `~/.config/deploys/control` schreibt.

```bash
deploys control list                       # jede Sitzung: Ordner, Zustand, der laufende Bash-Aufruf und wie lange schon
deploys control list --stuck-min 20        # Sitzungen nach 20 min ohne Schritt oder in einem Aufruf als hängend markieren
deploys control send <session> "Please stop after this step and report."   # --stop bittet sie anzuhalten
deploys control abort <session>            # zeigt, welche Bash-Aufrufe enden würden (länger als 60 s)
deploys control abort <session> --yes      # beendet sie; die Sitzung erfährt, warum
deploys control clean --days 1             # entfernt die Einträge von Sitzungen, die vor über einem Tag endeten
deploys control watch                      # die Liste alle 5 s neu, bis Ctrl-C
deploys control watch --notify             # und eine Mitteilung mit dem Ordner, wenn eine Sitzung hängt
deploys control log <session>              # was dieser Sitzung übergeben wurde, wann und bei welchem Schritt
deploys control unsend <session>           # eine Nachricht zurücknehmen, die die Sitzung noch nicht gelesen hat
deploys control limit xcodebuild 60        # ein Bash-Aufruf mit xcodebuild gilt nach 60 min als hängend (limit: die Regeln)
```

Eine Sitzung wird über ihre ID genannt, deren Anfang (vier Zeichen oder mehr) oder ihren Ordner, wenn dort nur eine
Sitzung arbeitet. Grenzen: Eine untätige Sitzung (sie wartet auf dich) liest eine Nachricht erst bei ihrem nächsten
Schritt. Cloud-Sitzungen sind nicht erreichbar, weil ihre Dateien nicht auf diesem Mac liegen. Eine Nachricht ist dein
Wort an die Sitzung, keine Berechtigung: Sie kann nichts genehmigen, und kein Text daraus wird ausgeführt.

## In CI

Kein Login, kein Schlüsselbund: Schlüssel kommen aus der Umgebung und werden nie ausgegeben.

| Variable | Was |
| --- | --- |
| `VERCEL_TOKEN` | Vercel-Zugangstoken (vercel.com/account/tokens), von der Vercel-CLI gelesen |
| `RENDER_API_KEY` | Render-API-Schlüssel (Dashboard: Account settings, API keys) |
| `GH_TOKEN` | optional, für `gh`: die GitHub-API ohne das niedrige anonyme Limit |
| `GITLAB_TOKEN`, `GITLAB_HOST` | optional: GitLab-Repos; `GITLAB_HOST` für ein selbst betriebenes GitLab (Standard gitlab.com) |
| `NETLIFY_AUTH_TOKEN` | Netlify, sobald mit `deploys providers enable netlify` eingeschaltet |
| `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID` | Cloudflare Pages (die Account-ID nur, wenn das Token mehr als einen Account sieht) |
| `AWS_PROFILE` oder `DEPLOYS_AMPLIFY_PROFILE`, `AWS_REGION` | AWS Amplify, über die `aws`-CLI |
| `DIGITALOCEAN_TOKEN` | DigitalOcean App Platform |
| `COOLIFY_TOKEN`, `COOLIFY_URL` | Coolify und die URL deiner Instanz |
| `<NAME>_CMD` | ein Befehl, der einen Schlüssel ausgibt, wenn die Variable nicht gesetzt ist, z. B. `RENDER_API_KEY_CMD='op read op://vault/render/key'` (1Password, pass, Vault; kein Schlüsselbund nötig) |
| `DEPLOYS_NOTIFY_CMD` | dein eigener Benachrichtigungsbefehl (ntfy, Slack über `curl`); der Text steht in `DEPLOYS_MESSAGE` und auf stdin |
| `DEPLOYS_SCAN_FOREGROUND` | `1`: `scan` und `check` sind fertig, bevor der Befehl zurückkehrt, damit ein CI-Job nicht vorher endet |
| `DEPLOYS_VERCEL_TEAM` | die Vercel-Team-ID, wenn das Token mehrere Teams sieht |
| `DEPLOYS_CLI_TIMEOUT` | Sekunden, die ein Aufruf von `gh` oder `vercel api` dauern darf (Standard 90; `0` ohne Grenze). Die `vercel`-CLI nimmt zuerst `DEPLOYS_VERCEL_TIMEOUT` (Standard 60); `glab` folgt `DEPLOYS_GITLAB_TIMEOUT` |
| `DEPLOYS_NO_GITHUB` | `1`: keinen Git-Host fragen (dann zählt nichts als geändert) |
| `DEPLOYS_CONFIG` | Konfigurationsordner (Standard `~/.config/deploys`); behalte `vercel-repos.json` dort zwischen den Läufen |

Die zuschaltbaren Hosts sind aus, bis `deploys providers enable <name>`; siehe [docs/PROVIDERS.de.md](docs/PROVIDERS.de.md).

Lege in CI das getestete Release mit `--version` fest: Die Läufe bleiben reproduzierbar, und ein neues Release (gut oder
schlecht) erreicht deine Pipeline erst, wenn du die Nummer hochsetzt.

Vercel braucht in CI zwei Dinge, die ein Mac schon hat: die Vercel-CLI und `vercel-repos.json` (von wo jedes getrennte
Projekt deployt). Ohne die CLI ist Vercel nicht eingerichtet und wird ausgelassen; ohne die Datei ist kein
Vercel-Projekt deploybar. Behalte den Konfigurationsordner zwischen den Läufen:

```yaml
- run: curl -fsSL https://deploycenter.app/install.sh | sh -s -- --version <x.y.z>   # ein Release festlegen, siehe die Releases-Seite
- run: echo "$HOME/.local/bin" >> "$GITHUB_PATH"
- run: npm i -g vercel
- uses: actions/cache@v4
  with:
    path: deploys-config
    key: deploys-config-${{ github.run_id }}
    restore-keys: deploys-config-
- run: deploys deploy-changed --yes
  env:
    DEPLOYS_CONFIG: ${{ github.workspace }}/deploys-config
    VERCEL_TOKEN: ${{ secrets.VERCEL_TOKEN }}
    RENDER_API_KEY: ${{ secrets.RENDER_API_KEY }}
    GH_TOKEN: ${{ github.token }}
```

Team-Modus: Wenn eine gemeinsame `deploy-center.json` Beobachter aufführt, muss `deploys` wissen, wer es ausführt, und
deployt sonst nicht. Das `github.token` von Actions kann `/user` nicht lesen: Nimm dort ein Token, das es kann (ein
fein granulares Personal Access Token), als `GH_TOKEN`.

Beim ersten Mal lege `deploys-config/vercel-repos.json` mit `deploys vercel map <project> <owner/repo> <branch>` an (oder
kopiere sie aus `~/.config/deploys` auf deinem Mac).

## Aktualisieren und deinstallieren

Führe den Installationsbefehl erneut aus für das neueste Release, oder `brew upgrade deploys`. Zum Entfernen:
`… | sh -s -- --uninstall` (mit demselben `--prefix` wie bei der Installation) oder `brew uninstall deploys`. Deine
Konfiguration in `~/.config/deploys` bleibt; lösche sie von Hand, wenn sie weg soll.

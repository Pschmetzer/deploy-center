<p align="center"><a href="README.md">English</a> · <b>Deutsch</b></p>

<h1 align="center">Deploy Center</h1>

<p align="center"><b>Auto-Deploy bei Vercel, Render und weiteren Hosts abschalten. Was sich geändert hat, mit einem Klick deployen.</b><br>
Dein Agent pusht 40-mal. Du deployst einmal.<br>
Passt bestens zu Claude Code: Der Agent pusht, du entscheidest, was live geht.</p>

<p align="center">
  <a href="https://github.com/Pschmetzer/deploy-center/releases/latest"><img alt="Neueste Version" src="https://img.shields.io/github/v/release/Pschmetzer/deploy-center?label=release"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple">
  <a href="#installieren"><img alt="Homebrew Cask" src="https://img.shields.io/badge/brew-cask-orange?logo=homebrew&logoColor=white"></a>
  <a href="https://github.com/Pschmetzer/deploy-center/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Pschmetzer/deploy-center/actions/workflows/ci.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-green"></a>
</p>

<p align="center"><img src="docs/images/app.png" width="900" alt="Deploy Center: 149 PRs warten aufs Deploy, die Vercel-Buildkosten der letzten 7 Tage und die Projekte mit wartenden Commits"></p>
<p align="center"><sub>Die echte Build-Rechnung des Autors: 99 $ in 7 Tagen. Projektnamen im Demo-Modus ausgeblendet.</sub></p>

<details>
<summary><b>Mehr Screenshots</b></summary>

| | |
|---|---|
| <img src="docs/images/main-dark.webp" width="430" alt="Hauptfenster im Dunkelmodus: Projekte mit wartenden Commits und die Buildkosten der letzten 14 Tage"><br><sub>Was wartet, und was Builds kosten</sub> | <img src="docs/images/details-dark.webp" width="430" alt="Detailfenster eines Projekts: der Commit, der live ist, der CI-Status und die drei wartenden Commits"><br><sub>Details: was live ist, was wartet, CI-Status</sub> |
| <img src="docs/images/log-dark.webp" width="430" alt="Build-Log mit hervorgehobenem ersten Fehler und den Knöpfen Zum ersten Fehler springen und Für Claude kopieren"><br><sub>Build-Log: zum ersten Fehler springen, für Claude kopieren</sub> | <img src="docs/images/settings-dark.webp" width="430" alt="Einstellungen, Bereich Autofix: Routine, API-Token, Prüfung alle 10 Minuten, Test ohne Senden"><br><sub>Autofix: Ein fehlgeschlagener Build wird zum Fix-PR</sub> |
| <img src="docs/images/menu-dark.webp" width="300" alt="Menüleisten-Menü: wartende Commits pro Projekt, Deploy Center öffnen, Alles mit Änderungen deployen"><br><sub>Die Menüleiste: was wartet, auf einen Blick</sub> | |

<sub>Demo-Modus: Die Projektnamen sind Platzhalter.</sub>
</details>

## Installieren

```bash
brew tap pschmetzer/tap && { brew trust pschmetzer/tap 2>/dev/null; brew install --cask deploy-center; }
```

Oder [das Zip herunterladen](https://github.com/Pschmetzer/deploy-center/releases/latest), entpacken und
**Deploy Center** in *Programme* ziehen. Kostenlos, MIT, von Apple signiert und notarisiert.
Website: [deploycenter.app](https://deploycenter.app).

**Nur die CLI** (macOS, Linux, WSL, CI; ohne App): `deploys` allein, gegen die SHA-256 der Version geprüft,
nach `~/.local/bin` ohne sudo. Oder mit Homebrew auf macOS und Linux:

```bash
curl -fsSL https://deploycenter.app/install.sh | sh
brew install pschmetzer/tap/deploys
```

Docker, CI-Keys und erste Schritte: [README-CLI.de.md](README-CLI.de.md).

<details>
<summary>Hinweise zu Homebrew und Voraussetzungen</summary>

Homebrew 6 fragt einmal, ob du einem fremden Tap vertraust (`brew trust`). Ohne Admin-Rechte hängst du
`--appdir="$HOME/Applications"` an. Updates: Die App aktualisiert sich selbst (**Nach Updates suchen …** im App-Menü); `brew upgrade --cask --greedy deploy-center` geht auch.

| Was | Wofür | Installieren |
|---|---|---|
| macOS 15 oder neuer, Apple Silicon oder Intel | die App | |
| `jq` | alles (die App fragt danach, wenn es fehlt) | `brew install jq` |
| Vercel CLI, braucht Node.js | Vercel | `npm i -g vercel`, dann `vercel login` |
| Render-API-Key | Render | dashboard.render.com → Account Settings → API Keys |
| GitHub CLI `gh` | optional: was wartet (*Neue Änderungen*, Commits und PRs) | `brew install gh`, dann `gh auth login` |
| GitLab CLI `glab` | optional: dasselbe für Repos auf GitLab | `brew install glab`, dann `glab auth login` |

Die App findet `vercel` aus nvm, volta oder fnm nur, wenn deine Login-Shell sie einrichtet (`~/.zprofile`, nicht nur `~/.zshrc`).
Siehe [Fehlerbehebung](docs/TROUBLESHOOTING.de.md#vercel-ist-installiert-nvm-volta-fnm-aber-die-app-findet-es-nicht).
</details>

## Warum

Jeder Push baut jedes verbundene Projekt, und Build-Minuten kosten Geld. KI-Coding-Agenten pushen
viele Male am Tag, da kommt einiges zusammen. Einmal am Tag per Klick deployen kostet einen Bruchteil,
und nichts geht aus Versehen live. Probier den [Kostenrechner](https://deploycenter.app/vercel-build-cost-calculator/).

## So funktioniert's

1. **Verbinden.** Vercel nutzt dein `vercel login`. Für Render fügst du einen API-Key ein; er liegt im macOS-Schlüsselbund.
2. **Auto-Deploy abschalten.** Ein Klick für alle Projekte. Ein Push baut ab jetzt nichts mehr.
3. **Deployen, wann du willst.** Die App zeigt, was wartet. *Alle mit Änderungen anhaken* + *Deployen* ist das tägliche Deploy.

Neu dabei? [Sicher ausprobieren](docs/SAFE-START.de.md): erst schauen, dann ein Projekt, dann alle.

Viele Pushes auf einmal (KI-Agenten)? [Sichere Deploys](docs/SAFE-DEPLOY.de.md): grüne CI in der CLI, ein Health-Check mit Rollback, Deploy-Fenster und eine Risikoampel.

## Funktionen

- Schaltet Auto-Deploy für alle Vercel-Projekte und Render-Services auf einmal ab, und wieder ein. [Was sich ändert](docs/AUTO-DEPLOY.de.md) · weitere Hosts zum Einschalten (Netlify, Cloudflare Pages, AWS Amplify, Fly.io, Railway, Heroku und andere): [Provider](docs/PROVIDERS.de.md)
- Zeigt, was auf GitHub oder GitLab wartet (Commits und gemergte PRs, die noch nicht live sind), deployt den neuesten Commit für ein Projekt oder viele und verfolgt jedes Deploy. [Wie gezählt wird](docs/NUMBERS.de.md) · [GitLab](docs/GITLAB.de.md)
- Preview-Deploys, Rollback, [sichere Deploys](docs/SAFE-DEPLOY.de.md) (grüne CI, Health-Check, Deploy-Fenster), ein [Wächter](docs/GUARD.de.md), der Auto-Deploy wieder abschaltet, und ein [Team-Modus](docs/TEAM.de.md) ohne Server
- Buildkosten und eine Schätzung, was Auto-Deploy im Monat kosten würde und was das Abschalten gespart hat. [Wie geschätzt wird](docs/SAVINGS.de.md)
- In der Mac-App: Menüleisten-Symbol, Mitteilungen, Widgets, Befehlspalette und Spotlight; Deutsch und Englisch. Eine [App für iPhone und iPad](docs/IPHONE.de.md) wird aus `ios/` gebaut
- Eine Bash-CLI, `deploys`, die das ohne die App kann, auch unter Linux und in CI. [CLI-Referenz](docs/CLI.de.md)
- Fehlgeschlagene Builds: [Autofix](docs/AUTOFIX.de.md) öffnet einen Fix-PR, [Claude fragen](docs/CLAUDE-IN-APP.de.md) erklärt sie
- Pflege, aus bis du sie einschaltest: [Pull Requests](docs/PRS.de.md), [Repos](docs/REPOS.de.md), [lokale Sitzungen](docs/LOCAL-SESSIONS.de.md), ein [Bug-Scan](docs/SCAN.de.md) und ein [Leistungswächter](docs/PERF.de.md)
- Checks, die nur lesen: [Sicherheit](docs/SCAN.de.md#sicherheits-check-osv-scanner-gitleaks-und-semgrep), [Produktionsseiten](https://deploycenter.app/de/anleitungen/#sites) und [GitHub-Repos](https://deploycenter.app/de/anleitungen/github-repos-absichern-workflows-und-branch-schutz/)
- Erweiterungen: GitHub Action, MCP-Server, Editor- und Launcher-Erweiterungen und mehr. [Integrationen](integrations/README.de.md)

## Deploy Center + Claude Code

- **Autofix: Ein fehlgeschlagener Build repariert sich (fast) selbst.** Deploy Center gibt das maskierte Build-Log
  an eine Claude-Code-Routine, und Claude öffnet einen PR mit dem Fix. Autofix mergt nie.
  Ist sein Fix-PR gemergt und der Build noch rot, deployt Deploy Center genau diesen Commit selbst. [Autofix](docs/AUTOFIX.de.md)
- **Ein Deploy für viele Pushes.** Der Agent darf pushen, so oft er will; gebaut wird erst, wenn du deployst, was sich geändert hat.
- **Für Claude kopieren.** Im Build-Log eines fehlgeschlagenen Deploys kopiert ein Knopf den Fehler und das Log drumherum als Prompt, fertig zum Einfügen.
- **MCP-Server.** Claude kann fragen, was wartet, und deployt nur mit deinem OK. [MCP-Server](integrations/mcp/README.de.md) · [Claude-Code-Plugin](integrations/claude-code/README.de.md)
- **Agent-Digest.** Einmal am Tag, was der Agent gepusht hat, zum Freigeben. [Digest](integrations/digest/README.de.md)
- **Sitzungssteuerung.** `deploys control` zeigt die Claude-Code-Sitzungen auf deinem Mac und markiert die hängenden. Du schickst einer Sitzung eine Nachricht oder beendest einen hängenden Test mit deinem OK. Aus, bis du die Plugin-Option `session_control` einschaltest. [Claude-Code-Sitzungen](README-CLI.de.md#claude-code-sitzungen)

Mehr: [deploycenter.app/claude-code](https://deploycenter.app/claude-code/)

## Was es ändert, und wie du es rückgängig machst

| | Was Deploy Center tut | Rückgängig machen |
|---|---|---|
| **Vercel** | Entfernt die Git-Verbindung des Projekts. Vorher notiert es Repo und Branch in `~/.config/deploys/vercel-repos.json`. | Project → Settings → Git → Repository wieder verbinden. |
| **Render** | Stellt Auto-Deploy des Service auf *Off*. Der Service bleibt mit seinem Repo verbunden. | Service → Settings → Build & Deploy → Auto-Deploy → *On Commit*. |
| **Opt-in-Hosts** | Nichts, bis du den Host einschaltest (`deploys providers enable <name>`) und dann Auto-Deploy für ein Projekt ausschaltest. Netlify: legt einen Build-Hook namens `deploy-center` an und zeigt die `ignore`-Zeile, die du in `netlify.toml` einträgst. Cloudflare Pages, AWS Amplify, DigitalOcean und Coolify: schaltet das Bauen bei jedem Push ab. Deploy-Hooks ändern beim Host nichts. | Wie es wieder angeht, auf der Seite des Hosts: [Netlify](docs/providers/netlify.de.md#rückgängig-machen), [Cloudflare Pages](docs/providers/cloudflare.de.md#rückgängig-machen), [AWS Amplify](docs/providers/amplify.de.md#auto-build-abschalten), [DigitalOcean](docs/providers/digitalocean.de.md#rückgängig-machen), [Coolify](docs/providers/coolify.de.md#befehle). |

Auto-Deploy wieder einschalten: `deploys vercel autodeploy-on <projekt>|--all` und `deploys render autodeploy-on <service>|--all`, oder im jeweiligen Dashboard.
Deinstallieren schaltet es nicht wieder ein. Deploy-Hooks und GitHub-Workflows, die deployen, laufen weiter;
`deploys triggers` listet sie auf. Bei Render kann ein Blueprint mit Auto-Sync Auto-Deploy wieder einschalten:
Trag `autoDeployTrigger: off` bei deinen Services in `render.yaml` ein.
Details: [Auto-Deploy aus und wieder an](docs/AUTO-DEPLOY.de.md) · [Deinstallieren](docs/UNINSTALL.de.md).

Wieder entfernen:

```bash
deploys vercel autodeploy-on --all    # nur, wenn Auto-Deploy zurück soll
```

```bash
deploys render autodeploy-on --all
```

```bash
brew uninstall --cask deploy-center
```

Hintergrundjobs und Einstellungsdateien: [Deinstallieren](docs/UNINSTALL.de.md).

## Kommandozeile

```bash
deploys changed               # was auf GitHub gemergt und nicht live ist
deploys deploy-changed --yes  # alles davon deployen
deploys simulate              # Schätzung: Auto-Deploy im Monat vs. einmal am Tag
deploys ledger                # Schätzung: gespart, seit Auto-Deploy aus ist
```

Liegt in der App unter `Deploy Center.app/Contents/Resources/deploys`. Alle Befehle, CI-Variablen und
Einstellungen: [docs/CLI.de.md](docs/CLI.de.md), die vollständige englische Referenz: [docs/CLI.md](docs/CLI.de.md).

## Roadmap

- [x] Vercel und Render: Auto-Deploy aus, Deploy, Preview, Rollback
- [x] Was wartet (Commits und PRs) und Vercel-Buildkosten
- [x] Menüleiste, Mitteilungen, Englisch und Deutsch
- [x] `deploys`-CLI, GitHub Action, Badges, tägliche Webhook-Zusammenfassung, Pre-Push-Hook, Docker-Image
- [x] Autofix für fehlgeschlagene Builds
- [x] Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean App Platform, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Deno Deploy (zum Einschalten)
- [x] Allgemeiner Deploy-Hook (jede Plattform mit einer Deploy-URL)
- [x] GitLab als Quelle neben GitHub
- [x] MCP-Server für KI-Agenten, Claude-Code-Plugin, Agent-Digest, VS-Code-Erweiterung
- [x] Raycast-Erweiterung, Neovim-Plugin, Emacs-Paket
- [x] Linux-Pakete für die CLI (`install.sh`, Homebrew-Formel)
- [x] Team-Modus (eine gemeinsame `deploy-center.json`, kein Server)
- [x] Mac-Widgets, Befehlspalette, Claude in der App
- [ ] Bitbucket und Gitea als Quelle
- [ ] iPhone-App im App Store

### Nicht geplant

- Ein eigener Server oder ein eigenes Konto: alles läuft auf deinem Mac, deiner CLI und deinen Plattform-Konten.
- Deploy bei jedem Push als Standard: ein Deploy startet nach einem Klick, einem Zeitplan von dir oder `--yes`.
- Hosting deiner Seiten: Deploy Center startet Builds auf den Plattformen, die du schon nutzt.

Welche Plattform soll als Nächstes kommen? [Stimm per Issue ab](https://github.com/Pschmetzer/deploy-center/issues/new?template=platform-request.yml).

## Alternativen

- **Vercels Ignored Build Step.** In Vercel eingebaut und kostenlos. Ein Befehl pro Projekt entscheidet bei
  jedem Push, ob gebaut wird. Super für Monorepos und gut mit Deploy Center kombinierbar. Einen Ort, an dem
  du siehst und deployst, was wartet, gibt er dir nicht. Siehe [Glossar](docs/GLOSSARY.de.md#ignored-build-step).
- **Der Schalter im Dashboard.** Git bei Vercel trennen oder Auto-Deploy bei Render von Hand auf *Off* stellen.
  Für ein, zwei Projekte völlig in Ordnung. Bei vielen sind es viele Klicks, und du deployst aus jedem Dashboard einzeln.
- **Menüleisten-Apps, die nur den Status zeigen.** Sie zeigen den Deploy-Status, manche für mehr Anbieter, als
  Deploy Center unterstützt. Auto-Deploy lassen sie, wie es ist. Wenn du Builds nur beobachten willst, reicht das vielleicht schon.

| Du hast | Nimm |
|---|---|
| ein oder zwei Projekte | den Schalter im Dashboard |
| ein Monorepo auf Vercel, das unberührte Apps baut | den Ignored Build Step |
| nur den Wunsch, Builds zu sehen | eine Status-App |
| viele Projekte, mehrere Hosts oder Agenten, die den ganzen Tag pushen | Deploy Center, auch zusammen mit dem Ignored Build Step |

## FAQ

**Was kostet es?** Nichts. Deine Hosts (Vercel, Render, …) bezahlst du für die Builds, die du startest, und davon gibt es weniger.

**Deployt es etwas von selbst?** Nicht solange du es nicht einschaltest. Geplante Deploys (`deploys schedule`, `deploys deploy-at`), Autoship, der Speed-Modus und Autofix deployen von selbst, wenn du sie einschaltest: der Speed-Modus nur mit `deploys speed set deploy on`, Autofix seinen gemergten Fix, solange der Build noch rot ist. Sonst deployt es, wenn du **Deployen** drückst oder einen `deploys`-Befehl mit `--yes` ausführst. Beispiele für geplante Deploys: [examples/](examples/). Die Liste der Hintergrundjobs: [SECURITY.md](SECURITY.md#what-starts-a-build-and-what-runs-on-its-own).

**Wo liegt mein Render-Key?** Im macOS-Schlüsselbund. Er geht nur an api.render.com. Er gibt vollen Zugriff
auf dein Render-Konto.

**Schickt die App Daten irgendwohin?** Keine Telemetrie, kein Konto, kein eigener Server. Sie spricht mit
deinen Hosts und GitHub über deine eigenen Logins, mit deinen Websites für Logos und den Check nach einem
Deploy, mit den öffentlichen Statusseiten von Vercel, Render und GitHub, und einmal am Tag mit deploycenter.app/appcast.xml wegen Updates, die von GitHub geladen werden (abschaltbar in den Einstellungen). Claude bekommt Text oder Code nur, wenn du Claude in der App, Autofix, einen Bug-Scan oder die PR-Pflege einschaltest. Bei `deploys codex` liest OpenAI Codex den Code deiner Repos, wenn du es startest oder planst; zweite Meinung, Erklärungen und Fixes nutzen Claude. Der Sicherheitscheck fragt, wenn du ihn startest, api.osv.dev nach deinen Paketen. [Datenschutz (englisch)](SECURITY.md#what-is-sent-where). Fehler landen in `~/Library/Logs/DeployCenter.log` auf deinem Mac.

**GitLab oder Bitbucket?** GitLab ja: gitlab.com und eigene Instanzen, über `glab` oder `GITLAB_TOKEN` ([GitLab](docs/GITLAB.de.md), Englisch). Bitbucket noch nicht.

**Windows oder Linux?** Die App braucht macOS 15. Die `deploys`-CLI ist Bash und läuft unter Linux, in WSL und in CI: `curl -fsSL https://deploycenter.app/install.sh | sh`.

Mehr: [FAQ](docs/FAQ.de.md) · [Fehlerbehebung](docs/TROUBLESHOOTING.de.md) · [Sicher ausprobieren](docs/SAFE-START.de.md) · [CLI](docs/CLI.de.md) · [Glossar](docs/GLOSSARY.de.md) · [Alle Docs](docs/README.de.md)

## Mitmachen

Ideen und Fehlerberichte gern in den [Issues](https://github.com/Pschmetzer/deploy-center/issues).
Am meisten gesucht: Bitbucket oder Gitea neben GitHub und GitLab, und Hinweise, wenn eine Zahl in der App falsch aussieht.
Kleine Aufgaben für den Einstieg: [Good first issues](docs/GOOD-FIRST-ISSUES.de.md). Bauen und testen:
[CONTRIBUTING.md](CONTRIBUTING.md).

```bash
./build.sh               # App und Zip in build/
tests/script-tests.sh    # die Regeln in deploys, ohne Netzwerk
tests/app-tests.sh       # die Regeln in der App
tests/all.sh             # alle Suiten aus der CI, mit Zusammenfassung (--quick: ohne App und Integrationen)
```

Die vollständige Liste (Team-, Install- und Integrationstests, die Prüfung aufs öffentliche Repo): [CONTRIBUTING.md](CONTRIBUTING.md#tests) (Englisch).

## Lizenz

MIT, siehe [LICENSE](LICENSE). Du schreibst darüber? [CITATION.cff](CITATION.cff) sagt, wie du es zitierst. Nicht verbunden mit Vercel, Render, Netlify, Cloudflare, AWS, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Google, Koyeb, Northflank, Deno, GitHub oder GitLab.
Claude ist eine Marke von Anthropic; keine Verbindung.

[Impressum](https://deploycenter.app/impressum.html) · [Datenschutz](https://deploycenter.app/datenschutz.html)

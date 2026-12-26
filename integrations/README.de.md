# Integrationen

Die deutsche Fassung von [README.md](README.md).

Kleine Erweiterungen, die die `deploys`-CLI aufrufen. Jede liest nur. Ausnahmen sind die GitHub Action, wenn ein
Workflow `deploy: true` setzt (auch der Freigabe-Workflow des Digests, nachdem ein Mensch freigegeben hat), der MCP-Server, wenn er mit `DEPLOYS_MCP_ALLOW_DEPLOY=1` gestartet wird, und die Raycast-Erweiterung, die VS-Code-Erweiterung, das Neovim-Plugin und das Emacs-Paket, nachdem du einen Deploy bestätigt hast. Auto-Deploy
bleibt aus: Nichts hier deployt, ohne dass ein Mensch darum bittet.

| Ordner | Was er tut | Schreibt? |
|---|---|---|
| [action/](action/) | Eine GitHub Action, die auflistet, was Änderungen hat (`deploys changed --json`), und nur mit `deploy: true` deployt. Dabei ist ein Beispiel-Workflow für eine `[deploy]`-Markierung im Commit. | deployt nur mit `deploy: true` |
| [protection-rule/](protection-rule/) | Eine GitHub-Deployment-Protection-Rule: fragt `deploys preview` und die Checks des Commits und gibt frei, lehnt ab oder lässt warten. Ohne `--yes` kommentiert sie nur. | gibt Deployments frei oder lehnt sie ab, nur mit `--yes` |
| [hooks/](hooks/) | Ein git-`pre-push`-Hook. Er warnt, wie viele Builds ein Push bei Projekten starten würde, die noch bei jedem Push deployen. | nein |
| [gh-extension/](gh-extension/) | `gh deploys …`: das CLI als Erweiterung der GitHub CLI; jedes Argument geht unverändert an `deploys`. |
| [agent-rules/](agent-rules/) | Regeln zum Kopieren für Cursor (`.cursor/rules`) und Agenten, die `AGENTS.md` lesen: was sie mit `deploys` lesen, und dass sie ungefragt nichts starten. |
| [badge/](badge/) | Ein SVG-Badge je Projekt, zum Beispiel `live · 01.12.2026 · 4 Commits warten` (der Tag, an dem der Live-Commit live ging). Kein Server nötig. | SVG- und JSON-Dateien in einem Ordner deiner Wahl |
| [statuspage/](statuspage/) | Eine statische Seite „was ging wann raus“ (`index.html`, ein Atom-Feed, `status.json`) für die Projekte, die du angibst, wahlweise mit einer Prüfung der Website. Jeder statische Host reicht. | die Seitendateien in einem Ordner deiner Wahl |
| [backstage/](backstage/) | Eine Karte für den Backstage-Katalog: was wartet, wann das Projekt zuletzt live war und eine Risikostufe, gelesen aus der `status.json` der Statusseite. | nichts |
| [notify/](notify/) | Eine tägliche Zusammenfassung („heute live / wartet“) an einen oder mehrere Webhooks: Discord, Slack-kompatibel (Mattermost, Rocket.Chat), ntfy, Telegram, Microsoft Teams, Google Chat, Matrix hookshot, Pushover oder dein eigenes jq-Template; `--event` meldet einen Deploy als Slack-Blöcke, Discord-Embed oder Teams Adaptive Card mit Status, Dauer, Link und einem Hinweis zum Rollback; E-Mail über SMTP; `watch.sh` meldet jeden Deploy, sobald er im Journal endet, je Projekt und Ereignis an das passende Ziel, mit Ruhezeiten und gebündelten Serien. | Nachrichten an deine Webhooks |
| [claude-code/](claude-code/) | Ein Claude-Code-Plugin: fünfzehn Skills (`/deploy-center:deploys-*`) und eine Erinnerung nach `git push`, die nur liest. Es deployt erst, wenn du ja sagst. Installieren: `/plugin marketplace add Pschmetzer/deploy-center`, dann `/plugin install deploy-center@deploy-center`. Siehe [docs/CLAUDE-CODE.de.md](../docs/CLAUDE-CODE.de.md). | deployt nach deinem Ja |
| [mcp/](mcp/) | Ein MCP-Server für KI-Coding-Agenten (Claude Code, Claude Desktop, Cursor, VS Code). Werkzeuge, die nur lesen: was wartet, was baut, Release Notes, Logs, das Journal (Suche, Prüfung der Kette), eine Vorschau auf den Rollback, Kosten, die Seiten- und Repo-Checks und mehr, dazu zehn Prompts (Ship-Check, warum nicht live, Seiten-Gesundheit, Störung …); Deploy, Rollback und Build-Abbruch eines Projekts nur mit `DEPLOYS_MCP_ALLOW_DEPLOY=1`. | deployt nur mit `DEPLOYS_MCP_ALLOW_DEPLOY=1` |
| [raycast/](raycast/) | Eine Raycast-Erweiterung mit 18 Befehlen: Waiting Deploys, Deploy Status, Search Projects, Timeline, Idle Projects, Certificates, Deploy Costs, Costs, Rollback Preview, Is It Live?, Site Checks, Repo Checks, Search Journal, Guard Status, Deploy All Changed, Deploy Project und zwei Einträge in der Menüleiste (die Zahl der wartenden Projekte und die Kosten). Sie deployt erst nach einer Bestätigung. Noch nicht im Raycast Store ([PUBLISHING.md](raycast/PUBLISHING.md)). | deployt nach einer Bestätigung |
| [alfred/](alfred/) | Alfred-Script-Filter: Projekte, die bauen, fehlgeschlagen sind oder warten (↵ zeigt eines in Deploy Center, ⌘↵ öffnet seine Website), die Kosten des nächsten Deploys, eine Vorschau auf den Rollback, die Kosten des Monats, die Zeitleiste, eine Suche im Journal, der Zustand des Wächters und die fünfzehn Seiten-Checks. Nur lesend. | nein |
| [swiftbar/](swiftbar/) | Ein Menüleisten-Plugin für SwiftBar und xbar: `✗1 ⚙1 ⏳3` (fehlgeschlagen, baut, wartet) für alle, die die CLI ohne die Mac-App nutzen; ein Klick zeigt ein Projekt in Deploy Center, sein Untermenü öffnet das Build-Log oder die Website. Nur lesend. | nein |
| [oh-my-zsh/](oh-my-zsh/) | Ein Plugin für oh-my-zsh: Tab-Vervollständigung für `deploys` und drei Aliasse, die nur lesen. | nein |
| [prompt/](prompt/) | Ein Baustein für den Shell-Prompt (Starship, zsh, bash, fish, Nushell), die Statuszeile von tmux oder Zellij, WezTerm, SketchyBar, Hammerspoon oder Übersicht auf dem Mac und Waybar, Polybar, i3blocks oder das Xfce-Panel unter Linux: `✗1 ⚙1 ⏳3`, aus einem Cache, der sich im Hintergrund aktualisiert, sodass der Prompt nie wartet. Nur lesend. | eine kleine Cache-Datei |
| [streamdeck/](streamdeck/) | Text für Elgato-Stream-Deck-Tasten (fehlgeschlagen, im Build, wartend) aus dem Prompt-Cache und eine Taste, die die App öffnet. Nur lesend; keine Taste deployt. | der Prompt-Cache |
| [chat-command/](chat-command/) | Ein Beispiel für einen Slash-Befehl in Slack auf einem eigenen Server: `/deploy status`, `waiting`, `failing`, `why <projekt>`. Prüft Slacks Signatur; kein Wort aus dem Chat startet etwas. | nichts |
| [vscode/](vscode/) | Eine VS-Code-Erweiterung, auch für Cursor und Windsurf (Open VSX): `⏳ 3 waiting` in der Statusleiste für das Repo dieses Ordners, ein Projektbaum, Deploy mit Bestätigung, das Build-Log und „Copy for AI“, „Is This Commit Live Yet?“, „Why Is It Not Live?“, die Seiten- und Repo-Checks, die Kosten und eine Rollback-Vorschau. Deployt, macht einen Rollback oder stoppt einen Build erst nach einem Klick und einer Bestätigung. | deployt nach Klick und Bestätigung |
| [neovim/](neovim/) | Ein Neovim-Plugin: `:Deploys` listet fehlgeschlagene, bauende und wartende Projekte, mit „Warum ist es nicht live?“, dem Build-Log, „Ist dieser Commit schon live?“ und `✗1 ⚙1 ⏳3` für die Statuszeile. `:DeploysDeploy` deployt erst nach deiner Bestätigung. | deployt nach deiner Bestätigung |
| [emacs/](emacs/) | Ein Emacs-Paket: `M-x deploy-center` listet fehlgeschlagene, bauende und wartende Projekte, mit „Warum ist es nicht live?“, dem Build-Log, „Ist dieser Commit schon live?“ und `✗1 ⚙1 ⏳3` in der Modeline. `deploy-center-deploy` deployt erst, wenn du yes tippst. | deployt, wenn du yes tippst |
| [ide/](ide/) | External Tools für JetBrains-IDEs (IntelliJ IDEA, WebStorm, PyCharm und die übrigen) Tasks für Zed und ein Build-System für Sublime Text: was baut, fehlschlug und wartet, warum ein Projekt nicht live ist, sein Build-Log und „ist HEAD live?“, für das Projekt des offenen Ordners. Nur lesend. | nein |
| [fzf/](fzf/) | Eine Projektauswahl fürs Terminal mit fzf: Fehlgeschlagenes, Bauendes, Wartendes und Live in einer Liste, `deploys why` in der Vorschau, Build-Log und Website auf einer Taste; Enter gibt `plattform:name` für andere Befehle aus. Strg-D deployt erst nach einer j/N-Frage. | deployt nach einer y/N-Frage |
| [rofi/](rofi/) | Dieselbe Liste in rofi, wofi, fuzzel, bemenu oder dmenu unter Linux: Projekt wählen, dann warum es nicht live ist, die Seite, das Build-Log im Terminal oder ein Deploy hinter einem zweiten Menü, das auf „Nein“ steht. | deployt hinter einem zweiten Menü |
| [worker/](worker/) | Was wartet, ohne Mac: ein kleiner Empfänger für GitHubs Push-Webhook, als Cloudflare Worker oder mit Node auf dem eigenen Server. Er listet die Commits, die noch nicht live sind, und startet nichts. | die eigene Liste |
| [discord-command/](discord-command/) | `/waiting`, `/failing`, `/status` und `/why` in Discord: ein kleiner HTTP-Endpunkt auf deinem Server. Er liest nur und antwortet nur gelisteten IDs. | die eigene Liste |
| [digest/](digest/) | Ein täglicher Überblick über das, was wartet, Commits von Agenten und von Menschen getrennt, als Markdown, als Issue und als Webhook-Nachricht. Ein Mensch gibt mit einem Knopf oder dem Label `deploy-approved` frei; ein Beispiel-Workflow deployt dann nur die freigegebenen Projekte. | ein Issue und eine Nachricht; deployt nur, was ein Mensch freigab |
| [docker/](docker/) | Ein Linux-Image mit `deploys` und seinen Werkzeugen, für CI, und ein zweites (`Dockerfile.cron`), das lesende Aufgaben nach Zeitplan auf einem Server ausführt (Berichte, Statusseite, notify). | nein |
| [devcontainer/](devcontainer/) | Ein Dev-Container-Feature, das `deploys` installiert, für Codespaces und andere Dev-Container. | nein |
| [lib/](lib/) | Gemeinsame Shell-Hilfen der Add-ons (an Webhooks senden, die Projektliste lesen). | - |
| [tests/](tests/) | Die Tests der Add-ons (`tests/run.sh`), mit Stellvertretern für `deploys`, `curl` und `gh`. | - |
| [vercel-shim/](vercel-shim/) | Ein kleines `vercel` vor der echten Vercel-CLI, das ihr den Token aus dem Schlüsselbund übergibt, den Deploy Center dort hält, damit ein einfaches `vercel` nicht erneut zum Anmelden auffordert. Es startet nie selbst einen Build. | keinen eigenen Build |
| [VERIFY.de.md](VERIFY.de.md) | Wie du ein Release prüfst: SHA-256, `codesign`, `spctl`; die `.vsix`, das Docker-Image und die Action auf einen Commit pinnen. | - |

Anleitungen auf der Website, eine je Erweiterung:

- action: [Aus GitHub Actions auf Vercel deployen](https://deploycenter.app/de/anleitungen/vercel-aus-github-actions-deployen/)
- hooks: [Vor dem Push sehen, wie viele Builds er startet](https://deploycenter.app/de/anleitungen/vor-dem-push-sehen-wie-viele-builds-er-startet/)
- badge: [Ein Deploy-Status-Badge in der README](https://deploycenter.app/de/anleitungen/deploy-status-badge-in-der-readme/)
- statuspage: [Eine Statusseite für deine Deploys einrichten](https://deploycenter.app/de/anleitungen/deploy-statusseite-einrichten/)
- notify: [Jeden Deploy an Slack, Discord, Teams oder ntfy senden](https://deploycenter.app/de/anleitungen/jeden-deploy-an-slack-discord-teams-oder-ntfy-senden/)
- claude-code: [Das Claude-Code-Plugin: deployen erst nach deinem Ja](https://deploycenter.app/de/anleitungen/claude-code-plugin-deployen-erst-nach-deinem-ja/)
- raycast, alfred, swiftbar, prompt: [Deploys in Raycast, Alfred, SwiftBar und im Prompt](https://deploycenter.app/de/anleitungen/deploys-in-raycast-alfred-swiftbar-und-im-prompt/)
- vscode: [Aus VS Code, Cursor oder Windsurf deployen](https://deploycenter.app/de/anleitungen/aus-vs-code-cursor-oder-windsurf-deployen/)
- neovim: [Deploy-Status und Deploys von Hand in Neovim](https://deploycenter.app/de/anleitungen/deploy-status-und-deploys-in-neovim/)
- emacs: [Deploy-Status und Deploys von Hand in Emacs](https://deploycenter.app/de/anleitungen/deploy-status-und-deploys-in-emacs/)
- ide: [Deploy-Status in JetBrains-IDEs und Zed](https://deploycenter.app/de/anleitungen/deploy-status-in-jetbrains-ides-und-zed/)
- fzf: [Ein Projekt mit fzf wählen und deployen](https://deploycenter.app/de/anleitungen/ein-projekt-mit-fzf-waehlen-und-deployen/)
- rofi, prompt unter Linux: [Deploy-Status unter Linux: Waybar, rofi und tmux](https://deploycenter.app/de/anleitungen/deploy-status-auf-dem-linux-desktop-waybar-rofi-und-tmux/)
- digest: [Agenten-Deploys einmal am Tag per Digest freigeben](https://deploycenter.app/de/anleitungen/agenten-deploys-einmal-am-tag-per-digest-freigeben/)
- docker: [Deploy-Berichte mit Docker auf einem Server](https://deploycenter.app/de/anleitungen/deploy-berichte-mit-docker-auf-einem-server/)
- vercel-shim: [Die Vercel-CLI nicht mehr ständig neu anmelden](https://deploycenter.app/de/anleitungen/vercel-cli-nicht-mehr-staendig-neu-anmelden/)

Tests: `integrations/tests/run.sh`. Sie nutzen ein Ersatz-`deploys`, -`curl` und -`gh` und brauchen deshalb
weder Netz noch Konten. Die MCP-Tests brauchen außerdem `node` und `npm ci` in `mcp/`, die Tests der Action
und des Freigabe-Workflows `ruby` und die VS-Code-Tests `npm ci` in `vscode/`; jeder Teil meldet
`skip …`, wenn sein Werkzeug fehlt.

## Was getestet wird und was nicht

| Erweiterung | Hier getestet (mit Ersatz, ohne Netz) | Vom Projekt nicht getestet |
|---|---|---|
| MCP-Server | jedes Werkzeug, die eigene Bestätigung des Servers (ja, nein, abbrechen, kein Häkchen, keine Elicitation), Grenzen, Zeitlimits, Maskieren | ein echter Deploy über jeden Host (Claude Code, Claude Desktop, Cursor, VS Code) |
| Action | die Skripte der Schritte (changed, only/exclude, Probelauf, Deploy, auf Builds warten, Risiko-Sperre, Prüfung der Einrichtung) | ein Lauf auf GitHubs Runnern gegen echte Konten |
| Digest und Freigabe-Workflow | die Skripte, die Texte von Issue und Nachricht, die Prüfung der Freigabe | ein Lauf auf GitHub und eine echte Nachricht |
| Notify, Badge, Statusseite | die Texte, Payloads, Dateien und Fehlerfälle; bei `watch.sh` Routen, Ruhezeiten, Bündel, Eskalation und Zuständige (`tests/notify-watch.sh`) | eine echte Nachricht, eine veröffentlichte Seite |
| Claude-Code-Plugin | der Hook (welche Befehle zählen), die Dateien mit `claude plugin validate`, wenn installiert | eine Sitzung gegen echte Konten |
| pre-push-Hook | welche Pushes Builds starten, die Zeitlimits | — |
| VS-Code-Erweiterung | der CLI-Aufruf, das Modell, das Maskieren, die Eingrenzung; der Controller gegen ein Ersatz-`vscode` (Bestätigung, doppelter Start, ein Repo deployen, Fehler, Copy for AI) | in einem echten Editor (kein Lauf mit `@vscode/test-electron`) |
| Neovim-Plugin | die Liste und ihre Reihenfolge, ein Name auf zwei Hosts, why, is-live, Abbrechen startet nichts, Deployen startet nur den Deploy des Anbieters, deutsche Texte, eine CLI, die fehlschlägt oder fehlt (Neovim ohne Oberfläche) | in deiner eigenen Neovim-Einrichtung |
| Emacs-Paket | der Listen-Buffer und seine Reihenfolge, ein Name auf zwei Hosts, why, log, is-live, „nein“ startet nichts, „ja“ startet nur den Deploy des Anbieters, deutsche Texte, eine CLI, die fehlschlägt oder fehlt, der Modeline-Modus, das Kompilieren (Emacs im Batch-Modus, ERT) | in deiner eigenen Emacs-Einrichtung |
| Raycast-Erweiterung | Typprüfung, Lint, Unit-Tests (`npm test`: die Listen, die Log-Regeln, die Abweichung vom Plan); die Log-Regeln sind dieselben wie bei VS Code | die Befehle in Raycast |
| Alfred-Filter | die JSON-Einträge, die Sortierung, die Suche, eine CLI, die fehlschlägt, die Prüfung der Namen | in Alfred |
| Prompt-Baustein und SketchyBar | die Zahlen, die tmux-Farben, das Waybar-JSON und die Tags für den Xfce-Generic-Monitor (auch auf Deutsch), die Aktualisierung im Hintergrund und ihre Sperre, ein frischer Cache, der nichts startet, eine CLI, die fehlschlägt; Beschriftung und Farben in SketchyBar | in einer echten Shell, in tmux, Waybar, im Xfce-Panel oder in SketchyBar |
| IDE-Hülle (JetBrains, Zed, Sublime Text) | das Projekt aus den Remotes des Ordners (GitHub, GitLab, mehrere, `upstream` ausgenommen), why, logs, is-live und seine Commit-Prüfung, deutsche Texte, eine fehlende CLI; die Zed-Tasks und das Sublime-Build-System rufen nur bekannte Befehle auf | in den IDEs |
| fzf-Auswahl | die Liste und ihre Reihenfolge, deutsche Texte, Deploy mit Nein oder Ja beantwortet, eine CLI, die keine Liste liefert | in fzf |
| rofi- und dmenu-Menü | der Skript-Modus von rofi und `--menu` mit einem Ersatz-Menü: die Liste, die Aktionen, das zweite Menü mit Nein zuerst, Nein startet nichts, Ja startet nur den Deploy des Hosts, deutsche Texte, ein fehlendes `deploys-fzf.sh` | in rofi, wofi, fuzzel oder dmenu |
| SwiftBar-Plugin | der Titel und die Menüzeilen, die Links, deutsche Texte, eine CLI, die fehlschlägt, kein Deploy-Punkt | in SwiftBar oder xbar |
| vercel-Shim | welches `vercel` es startet (auch über einen Symlink und mit zwei Kopien im PATH), wann es das Token aus dem Schlüsselbund liest, kein Token für `build` und `dev`, keine Schleife, wenn es sich selbst aufrufen würde | auf einem Mac mit echtem Schlüsselbund und der echten Vercel-CLI |
| Docker-Image | baut und führt `doctor` aus (von Hand) | ein Lauf gegen echte Konten |

Fehlt einem Teil sein Werkzeug (nvim, emacs, fzf, die Pakete von VS Code oder MCP), wird er übersprungen und am Ende von
`tests/run.sh` gezählt; ebenso die Prüfung des Plugin-Hooks ohne `deploys` im PATH, wo Deploy Center.app installiert ist.
Mit `REQUIRE_ALL=1` zählt jedes Überspringen als Fehler.

## Jedes Projekt lesen

Badge, Notify, die Statusseite und der Hook brauchen jedes Projekt, auch die, die auf dem neuesten Stand
sind. Das ist `deploys list --json`: jeder Provider, der an und eingerichtet ist (siehe [lib/projects.sh](lib/projects.sh)).
Render wird nur gelesen, wenn ein Schlüssel da ist, in `RENDER_API_KEY` oder im Schlüsselbund des Macs. Ist der
Render-Schlüssel falsch oder abgelaufen, schlägt `deploys render list --json` innerhalb einer Minute fehl und sagt das
(HTTP 401/403). Setz einen funktionierenden Schlüssel oder entferne den falschen.

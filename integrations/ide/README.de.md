# Deploy Center in JetBrains-IDEs und Zed

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Deploy-Status in JetBrains-IDEs und Zed](https://deploycenter.app/de/anleitungen/deploy-status-in-jetbrains-ides-und-zed/).

Was baut, fehlschlug und wartet, warum ein Projekt nicht live ist, sein Build-Log und „ist dieser Commit schon live?“,
aus den Menüs des Editors: ein Werkzeugsatz für die External Tools der JetBrains-IDEs (IntelliJ IDEA, WebStorm, PyCharm,
GoLand, PhpStorm, RubyMine, Rider, CLion) und Tasks für Zed. Beide rufen `deploys-ide.sh` auf, eine kleine Hülle um die
`deploys`-CLI, die das Projekt des offenen Ordners findet. Nur lesend: Nichts hier startet einen Build, einen Deploy
oder einen Rollback. Zum Deployen nimm die CLI mit `--yes`, die Mac-App oder die [VS-Code-Erweiterung](../vscode/) mit
ihrer Rückfrage.

## Die Hülle

```bash
mkdir -p ~/.local/bin
cp integrations/ide/deploys-ide.sh ~/.local/bin/
chmod +x ~/.local/bin/deploys-ide.sh
```

```text
deploys-ide.sh status                  was baut oder fehlschlug, dann was Commits hat, die nicht live sind
deploys-ide.sh why [<projekt>]         warum ein Projekt nicht live ist, mit dem Befehl, der jeden Grund behebt
deploys-ide.sh logs [<projekt>]        das Ende des neuesten Build-Logs, Schlüssel maskiert
deploys-ide.sh is-live [<commit>|#42]  ist es schon live, und wo (Standard: HEAD des Repos im Ordner)
```

Ohne Projektnamen nehmen `why` und `logs` das eine Projekt, das aus dem Git-Repo des Ordners deployt: seine Remotes
gegen die Repos, die die CLI kennt (`owner/name` bei GitHub und Hosts wie `gitlab.com/group/name`; ein Remote namens
`upstream` zählt nicht). Deployen mehrere Projekte daraus, listet es sie auf, und du nennst eins. Die CLI sucht es in
Deploy Center.app, dann `deploys` im PATH; `DEPLOYS` zeigt auf eine andere, `DEPLOYS_LANG=de` gibt die Meldungen auf
Deutsch.

## JetBrains-IDEs

1. Beende die IDE.
2. Kopiere [jetbrains/deploy-center.xml](jetbrains/deploy-center.xml) in den Ordner `tools` der IDE-Einstellungen
   (leg ihn an, wenn er fehlt). Unter macOS ist das `~/Library/Application Support/JetBrains/<produkt><version>/tools/`,
   zum Beispiel `IntelliJIdea2026.3`; unter Linux `~/.config/JetBrains/<produkt><version>/tools/`.
3. Starte die IDE. Die vier Werkzeuge stehen unter **Tools → External Tools → Deploy Center** und in **Find Action**
   (Suche „Deploy Center“): Status, Why not live, Build log und Is HEAD live. Jedes läuft im Run-Fenster, im Ordner des
   Projekts.

„Why not live“ und „Build log“ fragen nach einem Projektnamen; lass ihn leer für das Projekt dieses Repos. Die
Werkzeuge rufen `$UserHome$/.local/bin/deploys-ide.sh` auf; liegt die Hülle woanders, ändere **Program** unter
**Settings → Tools → External Tools**. Ein Tastenkürzel für eins davon: **Settings → Keymap → External Tools**.

## Zed

Übernimm [zed/tasks.json](zed/tasks.json) in `~/.config/zed/tasks.json` (alle Projekte) oder in `.zed/tasks.json`
eines Projekts. **task: spawn** zeigt dann fünf Tasks: Status, warum es nicht live ist, das Build-Log, ist HEAD live,
und ist der markierte Commit live (markiere vorher einen Hash im Editor). Zed führt sie in seinem Terminal aus, im
Ordner des Worktrees. Die Tasks rufen `deploys-ide.sh` beim Namen auf, also muss `~/.local/bin` im PATH deiner Shell
liegen.

## Sublime Text

Kopiere [sublime/deploy-center.sublime-build](sublime/deploy-center.sublime-build) in deinen Ordner `Packages/User`
(**Preferences → Browse Packages…**; auf dem Mac `~/Library/Application Support/Sublime Text/Packages/User/`, unter
Linux `~/.config/sublime-text/Packages/User/`). Wähle **Tools → Build System → deploy-center**; **Build** (⌘B oder
Strg+B) zeigt den Status, und **Build With…** (⇧⌘B oder Strg+Umschalt+B) bietet warum es nicht live ist, das Build-Log
und ist HEAD live. Sie laufen im ersten Ordner des Fensters und rufen `~/.local/bin/deploys-ide.sh` auf; liegt die
Hülle woanders, ändere die Pfade in der Datei.

## Helix

Helix kennt keine Plugins, aber `:sh` führt einen Befehl aus und zeigt die Ausgabe in einem Popup. Vier Tasten hinter
`\` (Backslash, in der Grundeinstellung frei; nimm eine andere, wenn du ihn belegt hast): `\ s` der Stand,
`\ w` warum es nicht live ist, `\ l` das Build-Log, `\ h` ist HEAD live. Sie laufen in dem Ordner, in dem du Helix
gestartet hast.

```toml
# ~/.config/helix/config.toml
[keys.normal."\\"]
s = ":sh ~/.local/bin/deploys-ide.sh status"
w = ":sh ~/.local/bin/deploys-ide.sh why"
l = ":sh ~/.local/bin/deploys-ide.sh logs"
h = ":sh ~/.local/bin/deploys-ide.sh is-live"
```

## Andere Editoren

Alles, was einen Befehl im Projektordner ausführt, kann die Hülle genauso nutzen, etwa eine Taste im
Terminal-Multiplexer.

## Sicherheit

Es liest nur. Die Hülle ruft `deploys status`, `changed`, `why`, `logs` und `is-live` auf, nimmt einen Commit nur als
7 bis 40 Hex-Zeichen oder `#42` und startet nie einen Build, einen Deploy oder einen Rollback. Tests:
`integrations/tests/run.sh` (ein Ersatz-`deploys` und ein Wegwerf-Git-Repo, kein Netz).

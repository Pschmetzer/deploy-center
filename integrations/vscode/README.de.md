# Deploy Center für VS Code, Cursor und Windsurf

Die deutsche Fassung von [README.md](README.md).

Sieh, was bei Vercel, Render und jeder anderen Plattform, die `deploys` kennt, gemergt, aber nicht live ist, direkt dort, wo
du programmierst, und deploye es mit einem Klick von Hand. Das ist die Editor-Seite von [Deploy Center](https://deploycenter.app):
Auto-Deploy bleibt aus, und nichts baut, solange du nicht auf **Deployen** klickst und bestätigst.

Gemacht für das Programmieren mit KI. Merged Claude Code oder Cursor ein paar PRs, sagt die Statusleiste `⏳ 7 Commits warten`.
Schlägt ein Build fehl, legt **Für KI kopieren** den ersten Fehlerblock in die Zwischenablage, bereit, um ihn dem Agenten
zurückzugeben.

Eine Anleitung: [Aus VS Code, Cursor oder Windsurf deployen](https://deploycenter.app/de/anleitungen/aus-vs-code-cursor-oder-windsurf-deployen/).

## Was sie zeigt

- **Statusleiste:** `⏳ 7 Commits warten` (`⏳ 3 wartend`, dann werden Projekte gezählt, wenn nicht für alle eine Zahl von Commits
  bekannt ist) für die Projekte, deren Repo zum Git-Remote dieses Ordners passt (oder alle Projekte, wenn keins passt), dazu
  `1 fehlgeschlagen` und `2 im Build`, wenn es welche gibt. Ein Klick darauf bietet **Deployen** (mit Bestätigung), **Seite öffnen**,
  **Log zeigen** und **Release Notes kopieren**.
- **Kosten des Monats:** ein zweiter Eintrag in der Statusleiste, `$ 12.35`, mit den Vercel-Kosten dieses Monats (aus
  `deploys costs`; ein `+` heißt, dass sich einige Tage nicht lesen ließen). Er wird höchstens alle 30 Minuten gelesen; die
  Einstellung `deployCenter.showCosts` schaltet ihn ab.
- **Deploy-Freeze:** Hat `window.json` Sperrzeiten (`deploys freeze`), sagt ein Eintrag in der Statusleiste `Deploys gesperrt`
  (mit den Regeln und dem Grund im Tooltip) oder `Deploy-Fenster offen`. Der Haupt-Tooltip wiederholt es, solange gesperrt ist.
  Ohne Sperrzeiten wird nichts gezeigt.
- **Ansicht „Wartende Commits“** im Explorer: jedes wartende Projekt mit der Zahl seiner Commits, die meisten zuerst. Klapp eines
  auf für die Nachricht des neuesten Commits, die Pull Requests, wie lange es schon wartet und sein Repo.
- **Baum „Deploy Center“** im Explorer: jedes Projekt mit seinen wartenden Commits und PRs, wie lange sie schon warten und ob es
  baut oder fehlgeschlagen ist. Aktualisieren steht in der Titelleiste der Ansicht.
- **Fehlgeschlagene Builds:** **Build-Log zeigen** öffnet das Build-Log als schreibgeschütztes Dokument (der Ausgabekanal
  „Deploy Center“ behält seine Warnungen und Deploy-Ergebnisse). **Für KI kopieren** kopiert den ersten Fehler und die Zeilen
  drumherum, mit maskierten Tokens und Schlüsseln. Schlägt ein Build fehl, während du arbeitest, meldet die Erweiterung
  das einmal, egal wer ihn gestartet hat.
- **Ein Log mit Farben:** Fehler, Warnungen und Links heben sich ab, und das Log eines fehlgeschlagenen Builds öffnet beim ersten Fehler (nach der Regel von **Für KI kopieren**). **Zum ersten Fehler** in der Titelleiste des Logs springt dorthin zurück.
- **Werkzeuge für den Agenten des Editors:** siehe [unten](#werkzeuge-für-den-agenten-des-editors).

## Befehle

| Befehl | Was er tut |
|---|---|
| Deploy Center: Wartende Projekte dieses Repos deployen | Jedes wartende Projekt aus dem Repo dieses Ordners, nach einer Bestätigung |
| Deploy Center: Aktualisieren | Die Projekte neu lesen |
| Deploy Center: Aktionen zeigen | Die Schnellauswahl der Statusleiste |
| Deploy Center: Build-Log zeigen / Build-Fehler für KI kopieren / Release Notes kopieren / Seite öffnen / Dashboard öffnen | Für ein Projekt |
| Deploy Center: Zum ersten Fehler | In einem offenen Build-Log: setzt den Cursor auf die erste Fehlerzeile |
| Deploy Center: Wartende Änderungen zeigen | Für ein Projekt, bei dem etwas wartet: warum es als geändert zählt und die Commits und Dateien, die noch nicht live sind (`deploys explain`, `deploys diff`), als schreibgeschütztes Dokument. Liest nur |
| Deploy Center: Wartendes Projekt zurückstellen | Nimmt ein wartendes Projekt für 6 Stunden bis eine Woche aus „wartend“ und aus `deploy-changed` heraus (`deploys snooze`); es kommt von selbst zurück, und die Meldung hat Rückgängig. Deployt nichts |
| Deploy Center: Vorschau deployen | Wo die Plattform Vorschauen hat (Vercel, Cloudflare Pages, AWS Amplify): den neuesten Commit unter einer Vorschau-Adresse, nach einer Bestätigung; die Produktion bleibt |
| Deploy Center: Rollback-Vorschau | Wo die Plattform zurückrollen kann: worauf ein Rollback zurückginge, aus `deploys rollback <p> --dry-run --json` (Vercel und Render nennen genau den Deploy), mit einer älteren CLI eine Vermutung aus dem Deploy-Verlauf. Ändert nichts; sein Knopf „Zurückrollen …“ öffnet nur die Bestätigung von Produktion zurückrollen |
| Deploy Center: Letzte Deploys zeigen | Die letzten 7 Tage aus dem Journal (`deploys timeline --json`, eine lokale Datei): Deploys, Fehlschläge, Rollbacks, Abbrüche, das Neueste zuerst, nur die Projekte dieses Repos, wenn der Ordner zu einem passt. Wähl einen Eintrag für die Aktionen seines Projekts. Auch der Verlaufs-Knopf in der Titelleiste des Baums |
| Deploy Center: Deploy-Freeze anzeigen / Kosten des Monats anzeigen | Die Sperrzeiten und die Kosten des Monats, jetzt gelesen |
| Deploy Center: Ist dieser Commit schon live? | Der hier ausgecheckte Commit (oder `#42`), je Projekt: live seit wann oder noch nicht (`deploys is-live`). Liest nur |
| Deploy Center: Produktionsseiten prüfen | DNS, Suchmaschinen, Sicherheits-Header, Weiterleitungen, gemischte Inhalte, Cookies, Caching, Komprimierung, Head-Tags, TLS-Versionen, fehlende Seiten, security.txt, Bilder, die Sitemap und Barrierefreiheit in einem Lauf, mit dem, was einen Blick braucht (`deploys site-check`). Liest nur; Kopieren kopiert den Text |
| Deploy Center: Repos prüfen | Sicherheitswarnungen, Secret- und Code-Scanning, Branch-Schutz, riskante Workflows, Laufzeiten, Repo-Hygiene und Bot-Pull-Requests der GitHub-Repos deiner Projekte in einem Lauf (`deploys repo-check`). Liest nur; Kopieren kopiert die Markdown-Liste |
| Deploy Center: Warum ist es nicht live? | Für ein wartendes oder fehlgeschlagenes Projekt: was es aufhält (Snooze, Sperre, Deploy-Fenster, ein fehlgeschlagener Build, eine Halte-Regel, nichts Neues), jeweils mit dem Befehl, der es aufhebt (`deploys why`). Auch im Projektmenü und im Kontextmenü des Baums. Liest nur; „Befehle kopieren“ kopiert diese Befehle und führt keinen aus |
| Deploy Center: Produktion zurückrollen | Wo die Plattform zurückrollen kann: die Produktion zurück auf den Deploy davor, nach einer Bestätigung |
| Deploy Center: Laufenden Build abbrechen | Ein Projekt, das baut, wo die Plattform abbrechen kann: stoppt diesen Build nach einer Bestätigung; die Produktion bleibt. Auch der Knopf ⏹ an einem bauenden Projekt im Baum |

Welche Plattform was kann (Vorschau, Rollback, einen Build stoppen, genau den Commit deployen), kommt aus
`deploys providers --json`, einmal gelesen (lokal, ohne Netz). Mit einer CLI, die dafür zu alt ist, antwortet eine eingebaute
Liste der Plattformen, die mit Deploy Center kommen.

## Werkzeuge für den Agenten des Editors

Ab VS Code 1.95 kann der Agent-Modus von Copilot drei Werkzeuge nutzen, ohne dass du einen MCP-Server einrichtest
(andere Editoren, wo sie dieselbe Schnittstelle `vscode.lm` anbieten). Im Chat kannst du sie auch nennen:

| Werkzeug | Was der Agent bekommt |
|---|---|
| `#deploysWaiting` | Die Projekte, deren gemergte Commits noch nicht live sind, mit dem neuesten Commit |
| `#deploysStatus` | Jedes Projekt mit dem Stand seines neuesten Deploys |
| `#deploysLog` | Den ersten Fehlerblock im neuesten Build-Log eines Projekts, Tokens und Schlüssel maskiert |

Sie lesen nur; keines kann deployen oder zurückrollen. Was sie liefern, geht an das Modell deines Editors:
Projektnamen, Commit-Nachrichten und beim Log Zeilen aus dem Build. Der [MCP-Server](../mcp/README.de.md) kann mehr.

## Aufgaben

Terminal → Aufgabe ausführen → deploys zeigt lesende Aufgaben: `changed`, `status`, `site-check` und
`logs <Plattform:Name>` je Projekt. Eine Aufgabe startet die CLI als Prozess (keine Shell). In einem Build-Log
werden Zeilen wie `src/app.ts:42:7 - error …` zu Problemen (Problem-Matcher `$deploys-build`): ein Klick öffnet
die Datei an der Zeile. In `tasks.json`: `{ "type": "deploys", "command": "logs", "project": "vercel:web" }`.
Keine Aufgabe deployt oder rollt zurück.

## Sprachen

Englisch und Deutsch, nach der Anzeigesprache des Editors (`Configure Display Language`). Der Text, den **Für KI kopieren** in
die Zwischenablage legt, bleibt englisch.

## Voraussetzungen

Die CLI `deploys`, die mit der kostenlosen Mac-App kommt. Sie wird in dieser Reihenfolge gesucht:

1. die Einstellung `deployCenter.cliPath`,
2. `/Applications/Deploy Center.app/Contents/Resources/deploys`,
3. `~/Applications/Deploy Center.app/Contents/Resources/deploys`,
4. `deploys` im `PATH` (auch `/opt/homebrew/bin` und `/usr/local/bin`).

Ohne sie sagt die Statusleiste `deploys nicht gefunden` und bietet den Download und die Einstellung an.

`deploys` bekommt nur einen Teil der Umgebung des Editors: die Grundlagen des Systems, Proxys, `DEPLOYS_*` und die Schlüssel der
Hosts (`VERCEL_TOKEN`, `RENDER_API_KEY`, `FLY_API_TOKEN` … und ihre `<NAME>_CMD`). Braucht ein Schlüssel-Befehl mehr (`op read`
mit `OP_SERVICE_ACCOUNT_TOKEN`, `VAULT_ADDR` von Vault), nenne diese Namen in `DEPLOYS_PASS_ENV`, durch Kommas getrennt, in der
Umgebung, mit der der Editor startet.

In einem Remote-Fenster (SSH, WSL, Dev Container) läuft die Erweiterung auf deinem eigenen Rechner, wo die App und deine
Anmeldungen sind (`extensionKind: ui`). Von dort kann sie die Git-Remotes des entfernten Ordners nicht lesen, also zeigt sie mit
`deployCenter.scope` auf `auto` jedes Projekt.

## Einstellungen

| Einstellung | Standard | |
|---|---|---|
| `deployCenter.cliPath` | leer | Voller Pfad zu `deploys` |
| `deployCenter.scope` | `auto` | `auto`: die Projekte dieses Repos, sonst alle. `repo`: nur die dieses Repos. `all`: jedes Projekt |
| `deployCenter.pollMinutes` | `5` | Wie oft geprüft wird, solange das Fenster den Fokus hat. Es prüft auch, wenn das Fenster den Fokus wiederbekommt (höchstens einmal in der Minute) |
| `deployCenter.timeoutSeconds` | `120` | Wie lange ein Aufruf der CLI dauern darf |
| `deployCenter.logLines` | `200` | Wie viele Zeilen des Build-Logs gezeigt werden |
| `deployCenter.showCosts` | `true` | Die Vercel-Kosten des Monats in der Statusleiste |
| `deployCenter.previewBeforeDeploy` | `true` | Vor der Deploy-Frage `deploys preview` lesen und ihr Risiko, ein geschlossenes Deploy-Fenster, eine Hold-Regel, das Budget und deine Checkliste ergänzen |

## Wie es funktioniert

Alle paar Minuten führt sie `deploys changed --json` (was wartet, von GitHub) und `deploys status --json --no-github` (was baut
und fehlgeschlagen ist, ohne GitHub-Aufrufe) aus, mit `execFile`, einer Argumentliste und einem Timeout, nie über eine Shell. Vor
der Deploy-Frage liest sie `deploys preview <name> --json` (startet nichts; höchstens 30 s, wird weggelassen, wenn es scheitert).
Ein Deploy ist `deploys <platform> deploy-json <name>`, das dieselbe Startsperre von einer Minute nimmt wie die App, also kann
ein Doppelklick nicht zwei Builds starten. Logs, Release Notes und die Adresse der Seite kommen aus `deploys logs`,
`deploys notes` und `deploys open`; ein Rollback ist `deploys <platform> rollback <name> --yes` und das Stoppen eines Builds
`deploys <platform> cancel <name> --yes`, beides nur nach einer Bestätigung.

Sie liest und sendet sonst nichts. Keine Telemetrie.

## Entwickeln

```bash
cd integrations/vscode
npm ci
npm test          # Unit-Tests gegen ein Stellvertreter-deploys
npm run build     # dist/extension.js
npm run package   # deploy-center-<version>.vsix
```

Drück in VS Code mit diesem Ordner F5, um es in einem Extension Development Host auszuprobieren, oder installiere die `.vsix`
mit **Extensions: Install from VSIX…** (auch in Cursor und Windsurf). Veröffentlichen: [PUBLISHING.md](PUBLISHING.md).

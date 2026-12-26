# Deploy Center für Raycast

[English](README.md)

Eine Anleitung mit Beispielen: [Deploys in Raycast, Alfred, SwiftBar und im Prompt](https://deploycenter.app/de/anleitungen/deploys-in-raycast-alfred-swiftbar-und-im-prompt/).

Sieh in Raycast, bei welchen Projekten Commits warten (Vercel, Render, Netlify, Cloudflare, AWS Amplify, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy und Deploy-Hooks), und deploye sie von Hand.

[Deploy Center](https://github.com/Pschmetzer/deploy-center) schaltet den Git-Auto-Deploy bei Vercel und Render ab,
sodass ein Push keinen Build mehr startet. Diese Erweiterung ist eine Oberfläche für seine CLI `deploys`: Sie liest,
was wartet, und startet einen Deploy, einen Rollback oder stoppt einen Build nur, wenn du es bestätigst.

Was ein Host kann (zurückrollen, einen Build stoppen, genau einen Commit deployen), kommt aus
`deploys providers --json`, einem lokalen Lesezugriff. `--dry-run` geht nur dann an `deploys rollback`, wenn die Hilfe
der CLI es nennt: Eine ältere CLI gab es an den echten Rollback des Hosts weiter.

Die Befehle und Texte der Erweiterung sind englisch: Raycast-Erweiterungen haben keine Übersetzungen. Diese Seite
nennt sie deshalb so, wie Raycast sie zeigt.

## Befehle

| Befehl | Was er zeigt | Aktionen |
|---|---|---|
| **Waiting Deploys** | Projekte mit Commits oder PRs, die noch nicht live sind, mit dem Alter des ältesten wartenden Commits (`deploys changed --json`). | Deploy (fragt vorher), Show Waiting Changes (warum es zählt, die Commits und Dateien, aus `deploys explain` und `deploys diff`; nur lesend), Why Is It Not Live? (was es aufhält und der Befehl, der es aufhebt, aus `deploys why`; nur lesend), Snooze… (6 Stunden bis 1 Woche, `deploys snooze`; Undo im Hinweis), Open Site, Open Dashboard, Copy Release Notes, Show in Deploy Center |
| **Search Projects** | Jedes Projekt auf jeder eingeschalteten Plattform, fehlgeschlagene zuerst, dann bauende, wartende und aktuelle, mit wartenden Commits und PRs (`deploys changed --json`, ignorierte und schlummernde Projekte zählen nicht) und seinem Zustand (`deploys status --json --no-github`). | Deploy (fragt vorher; bei einem aktuellen Projekt kommt „Deploy Again“ zuletzt), Show Waiting Changes, Snooze…, Stop Build (fragt vorher), Copy Build Error, Show Log, Preview Rollback (sein Rollback fragt vorher), Open Site, Open Dashboard, Copy Release Notes, Show in Deploy Center |
| **Deploy Status** | Projekte, die gerade bauen, und Projekte, deren neuester Deploy fehlschlug (`deploys status --json --no-github`); „changes waiting“ kommt aus `deploys changed --json`, ignorierte und schlummernde Projekte sind also nicht markiert. | Stop Build (bauende, wo der Host abbrechen kann; fragt vorher), Copy Build Error und Show Log (fehlgeschlagene), Open Site, Open Dashboard, Copy Release Notes, Show in Deploy Center |
| **Deploy Center Menu Bar** | In der Menüleiste: wie viele Projekte warten, das Symbol rot, wenn ein neuester Build fehlschlug. Alle 10 Minuten liest es `deploys changed --json` (was wartet; ignorierte und schlummernde Projekte nicht, wie in Waiting Deploys) und `deploys status --json --no-github` (baut, fehlgeschlagen). | Klick auf ein fehlgeschlagenes Projekt kopiert seinen Build-Fehler; Waiting Deploys öffnen |
| **Timeline** | Was in den letzten 7 Tagen geschah, der neueste Tag zuerst: Deploys, Fehlschläge, Rollbacks, erzwungene Starts (`deploys timeline --json`). | Show in Deploy Center, Copy Line, Refresh. Nur lesend. |
| **Idle Projects** | Projekte ohne Deploy seit 90 Tagen oder mehr oder nie deployt (`deploys idle --json`): Kandidaten zum Pausieren. | Copy Name, Refresh. Pausieren machst du selbst. |
| **Certificates** | Das TLS-Zertifikat jeder Projektadresse, eigene Domains und die der Plattform, mit den verbleibenden Tagen (`deploys domains --json`): abgelaufen, bald erneuern (unter 30 Tagen), nicht lesbar, gültig. | Open Address, Copy Address, Refresh. Nur lesend. |
| **Deploy Costs** | Was der nächste Deploy starten würde und was er kosten würde, je Projekt (`deploys plan --json`). Eine Schätzung (Build-Minuten mal Tarif), keine Rechnung. | Show in Deploy Center, Copy Name, Refresh. Hier startet nichts. |
| **Rollback Preview** | Wähle ein Projekt auf einem Host, der zurückrollen kann: der Deploy, der live ist, und der, zu dem Produktion zurückginge. Vercel und Render nennen diesen Deploy selbst (`deploys rollback <projekt> --dry-run --json`); sonst ist es eine Schätzung aus `deploys history <projekt> 10 --json` (Previews und fehlgeschlagene Builds übersprungen). | Roll Back Production (fragt vorher und nennt den Deploy), Show in Deploy Center, Refresh |
| **Is It Live?** | Tippe einen Commit oder einen Pull Request (`#42`): je Projekt live seit wann, noch nicht live oder unbekannt (`deploys is-live <ref> --exit-zero --json`; GitHub über gh, und das Journal). Liest nur. | Copy Summary, Copy Deploy Command (bei einem wartenden Projekt; hier läuft nichts), Ask Again |
| **Site Checks** | DNS, Suchmaschinen, Sicherheits-Header, Weiterleitungen, gemischte Inhalte, Cookies, Caching, Komprimierung, Head-Tags, TLS-Versionen, fehlende Seiten, security.txt, Bilder, die Sitemap und Barrierefreiheit der Produktionsseiten in einem Lauf, je mit dem, was einen Blick braucht (`deploys site-check --exit-zero --json`; DNS-Antworten und gewöhnliche Abrufe deiner Seiten). Liest nur. | Copy as Markdown, Copy Command, Check Again |
| **Repo Checks** | Sicherheitswarnungen, Secret- und Code-Scanning, Branch-Schutz, riskante Workflows, Laufzeiten, Repo-Hygiene und Bot-Pull-Requests der GitHub-Repos deiner Projekte in einem Lauf, je eine Zeile mit dem, was einen Blick braucht (`deploys repo-check --markdown --exit-zero`; liest GitHub mit `gh`). Nur lesend. | Copy as Markdown, Copy Command, Check Again |
| **Costs** | Was Vercel diesen Monat berechnet hat, je Projekt (letzte 7 Tage, mit dem Preis eines Builds) und je Tag (`deploys costs 31`). | Copy Summary, Refresh. Nur lesend. |
| **Search Journal** | Das Journal der letzten 90 Tage (`deploys journal export`): Jedes Wort, das du tippst, muss im Projekt, in der Plattform, im Ergebnis oder im Text stehen. | Copy Line, Show in Deploy Center, Refresh. Nur lesend. |
| **Guard Status** | Ob der Wächter an ist, wann er zuletzt lief und was er tat, die laufenden Erlaubnisse und ob Deploys gerade gesperrt sind (Deploy-Freeze, mit seinen Regeln). | Refresh. Nur lesend; der Wächter läuft hier nie. |
| **Deploy Center Costs Menu Bar** | Die Kosten dieses Monats (`$12.35`, ein `+`, wenn Tage nicht lesbar waren) und ein Schloss, solange Deploys gesperrt sind; sein Menü hat den Freeze und den Wächter. Alle 30 Minuten gelesen. | Open Costs, Search the Journal, Refresh. Nur lesend. |
| **Deploy Project** | Tippe nach dem Befehl einen Projektnamen (`plattform:name`, wenn ein Name auf zwei Plattformen liegt). | Deploy (fragt vorher) |
| **Deploy All Changed** | Dieselbe Liste wie Waiting Deploys. Nichts startet, bevor du ↵ drückst und bestätigst. | Deploy All (fragt vorher und nennt jedes Projekt) |

Vor jeder Deploy-Frage liest die Erweiterung `deploys preview <projekt> --json` (das startet nichts; höchstens 30 s,
ausgelassen, wenn es fehlschlägt) und ergänzt, was sie weiß: das Risiko und seine Gründe, ein geschlossenes
Deploy-Fenster (der Start würde abgelehnt), eine Regel, die „halten“ sagt, ein überschrittenes Budget und deine
Checkliste. Die Einstellung **Deploy Question → Show the deploy preview** schaltet das ab.

Der Kopf von **Waiting Deploys** zeigt auch, was der nächste Deploy kosten würde („next deploy ≈ $1.20“), getrennt von
der Liste aus `deploys plan --json` gelesen. Es ist eine Schätzung; lässt sie sich nicht berechnen, zeigt die Liste
einfach keine Zahl.

Copy Build Error kopiert den ersten Fehlerblock des neuesten Build-Logs, mit Schlüsseln und Tokens maskiert wie in der
Mac-App und der VS-Code-Erweiterung, fertig zum Einfügen in Claude Code oder einen Chat.

Deploy All startet genau die Projekte der Liste, die du bestätigt hast, in einem
`deploys deploy-changed --yes --json` (mit den Regeln der CLI: Freeze, Deploy-Fenster, Startsperre). Es fragt die CLI
zuerst, was sie starten würde; ist das nicht die bestätigte Liste (ein Push kam dazwischen), startet nichts. Jede Zeile
zeigt danach „started“ oder „not started“, die Liste wird neu gelesen, und Deploy All bleibt aus, bis du den Befehl
wieder öffnest.

### Raycast AI

Mit Raycast AI kannst du `@deploy-center` fragen, zum Beispiel „Was wartet?“. Es hat fünf Werkzeuge:

- **Get Waiting Deploys** und **Get Deploy Status** lesen nur.
- **Get Why It Is Not Live** sagt, was ein Projekt aufhält; ist der neueste Deploy gescheitert, kommt der erste Fehler
  aus dem Build-Log dazu, Schlüssel und Tokens maskiert. **Get Rollback Preview** sagt, auf welchen Deploy die
  Produktion zurückginge. Beide lesen nur; kein Werkzeug kann zurückrollen.
- **Deploy a Waiting Project** deployt ein wartendes Projekt in die Produktion. Raycast fragt dich vorher und zeigt das
  Projekt, den Commit und was wartet. Hat der Branch dann einen neueren Commit oder wartet das Projekt nicht, startet nichts.

Was die Werkzeuge liefern (Projektnamen, Commit-Nachrichten, Zeilen aus dem Build-Log), geht an das KI-Modell, das du in Raycast gewählt hast.

## Voraussetzungen

- macOS mit installiertem [Deploy Center](https://github.com/Pschmetzer/deploy-center/releases) oder nur die CLI `deploys`.
- Die Anmeldungen, die Deploy Center nutzt: `vercel login`, ein Render-Schlüssel (`deploys render set-key`) und `gh auth login` für die wartenden Commits.

Die Erweiterung sucht `deploys` in dieser Reihenfolge:

1. die Einstellung **Path to deploys**,
2. `/Applications/Deploy Center.app/Contents/Resources/deploys`,
3. `~/Applications/Deploy Center.app/Contents/Resources/deploys`,
4. jeden Ordner im `PATH`.

Raycast startet Befehle mit einem kurzen `PATH`. Die Ordner von Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`)
kommen immer dazu, also werden `jq`, `gh` und `vercel` aus Homebrew gefunden. Liegt `vercel` woanders (zum Beispiel in
einem globalen npm-Ordner), trag diesen Ordner unter **Extra PATH** ein.

`deploys` bekommt nur einen Teil der Umgebung von Raycast: die Grundlagen des Systems, Proxys, `DEPLOYS_*` und die
Schlüssel der Hosts (`VERCEL_TOKEN`, `RENDER_API_KEY`, `FLY_API_TOKEN` … und ihre `<NAME>_CMD`). Braucht ein
Schlüsselbefehl mehr (`op read` mit `OP_SERVICE_ACCOUNT_TOKEN`, `VAULT_ADDR` von Vault), nenn diese Namen in
`DEPLOYS_PASS_ENV`, durch Kommas getrennt, in der Umgebung, mit der Raycast startet.

## Fehler

- **Deploy Center's CLI was not found**: Installiere die App oder setz **Path to deploys**.
- **Not logged in**: Die Meldung von `deploys` sagt, welche Anmeldung fehlt.
- **Some projects could not be read**: steht als erste Zeile. Die Liste enthält, was lesbar war; was fehlt, zählt nicht
  als aktuell.

## Datenschutz

Die Erweiterung führt `deploys` auf deinem Mac aus und sonst nichts. Sie sendet selbst keine Daten irgendwohin.

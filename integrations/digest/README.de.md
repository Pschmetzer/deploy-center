# Agent-Digest und Freigabe

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Agenten-Deploys einmal am Tag per Digest freigeben](https://deploycenter.app/de/anleitungen/agenten-deploys-einmal-am-tag-per-digest-freigeben/).

Coding-Agenten (Claude Code, Cursor, Codex, Devin, Bots wie Dependabot) pushen viele Male am Tag. Mit Auto-Deploy aus warten ihre
Commits. Einmal am Tag sagt dieser Digest je Projekt, was wartet: wie viele Commits von Agenten kamen und wie viele von Menschen, die
Pull Requests und was du zuerst prüfen solltest. Ein Mensch gibt mit einem Klick frei, und erst dann wird etwas deployt.

```
# Deploys waiting – 2026-11-10

2 projects waiting: 4 commits by agents, 2 by people.

## app-web (vercel, me/app)

4 commits waiting: 3 agent, 1 human

Pull requests:
- #12 Login page – agent (author claude, co-author Claude)
- #13 New copy – agent (label ai-generated)

Commits without a pull request:
- `c4` Fix typo – dev-two, human

Check before shipping:
- CI failed on the branch head
- changes package.json
```

Kein Server von uns ist beteiligt. Die Freigabe ist ein GitHub-Workflow in einem Repo von dir:

- **Knopf:** Die Slack-Nachricht hat einen Knopf *Approve deploy* (Telegram und ntfy bekommen auch einen, Discord einen Link). Er
  öffnet den Workflow `approve-deploy`. Drück **Run workflow** und gib die Projekte ein, die die Nachricht nennt, oder `all`.
- **Issue:** Der Digest öffnet ein Issue am Tag, „Deploys waiting – <date>“, und aktualisiert es über den Tag. Setz das Label
  `deploy-approved`, und die in diesem Issue genannten Projekte werden deployt. Ein Projekt, dessen Branch sich nach dem Digest bewegt hat, bleibt draußen und wird im Lauf genannt. Der Lauf kommentiert das Ergebnis, nimmt das Label
  ab und schließt das Issue, wenn jeder Deploy gestartet ist. Der Digest schließt die Issues früherer Tage, also lässt sich keine
  alte Liste freigeben.

So oder so prüft der Workflow die Person gegen `DEPLOYS_APPROVERS`, lehnt Bots ab, lässt jedes nicht freigegebene Projekt aus
(`deploys ignore`) und führt dann die [Action](../action/README.de.md) mit `deploy: true` aus. Jedes freigegebene Projekt wird mit
seinem Branch-Kopf in diesem Moment deployt.

## Einrichtung in 5 Schritten

1. **Wähl ein Repo für Freigaben**, zum Beispiel ein privates `ops`-Repo. Kopiere
   [examples/approve-deploy.yml](examples/approve-deploy.yml) und [examples/daily-digest.yml](examples/daily-digest.yml) in sein
   `.github/workflows/`, auf dem Standard-Branch (GitHub zeigt **Run workflow** nur für Workflows dort). Hefte die Zeilen `uses:`
   und `ref:` an einen Release-Tag oder Commit-SHA.
2. **Secrets anlegen**: `VERCEL_TOKEN`, `RENDER_API_KEY` (lass weg, was du nicht nutzt) und `DEPLOYS_NOTIFY_URL` (dein Webhook für
   Slack, Discord, ntfy oder Telegram, wie bei [notify](../notify/README.de.md); das Format kommt aus der Adresse,
   `DEPLOYS_NOTIFY_FORMAT` setzt es für eine, an der man es nicht erkennt). **Variablen anlegen**: `DEPLOYS_REPOS_JSON` (deine
   `~/.config/deploys/vercel-repos.json`) und `DEPLOYS_VERCEL_TEAM`, wenn du ein Team nutzt.
3. **Sag, wer freigeben darf**: die Variable `DEPLOYS_APPROVERS`, GitHub-Logins durch Kommas getrennt. Ohne sie wird nichts deployt.
   Trag kein Login ein, dessen Token ein Agent benutzt.
4. **Sag, wer als Agent zählt** (optional): die Variablen `DEPLOYS_AGENT_AUTHORS` und `DEPLOYS_AGENT_LABELS`, siehe unten. Labels, die
   die Agenten an ihre Pull Requests setzen, helfen am meisten. Läuft der Digest mit einem eigenen Token (ein Bot-Konto oder eine App
   statt `github-actions`), setze die Variable `DEPLOYS_DIGEST_BOT` auf dieses Login (bei einer App mit oder ohne `[bot]`): Die
   Freigabe traut nur dem Text des Issues und den Kommentaren dieses Kontos.
5. **Ausprobieren**: Führe *daily digest* von Hand aus (Tab Actions). Du bekommst das Issue und die Nachricht. Gib mit dem Label oder
   dem Knopf frei. Lokal, ohne zu schicken:
   ```bash
   DEPLOYS_DIGEST_REPO=you/ops integrations/digest/digest.sh --issue --post --dry-run
   ```

Sind die Projekt-Repos privat, kann `github.token` des Ops-Repos sie nicht lesen: Gib dem Digest-Schritt ein Token, das sie lesen und
im Ops-Repo Issues schreiben darf.

## Wer als Agent zählt

[classify.sh](classify.sh) prüft jeden wartenden Commit, der erste Treffer gewinnt:

| Regel | Beispiel |
|---|---|
| GitHub kennzeichnet den Autor (oder den Autor des PRs) als Bot | `dependabot[bot]` |
| Das Login des Autors passt auf `DEPLOYS_AGENT_AUTHORS` | `claude`, `devin-ai-integration` |
| Ein Trailer `Co-Authored-By:` passt darauf | `Co-Authored-By: Claude <noreply@anthropic.com>` |
| Der Pull Request hat ein Label aus `DEPLOYS_AGENT_LABELS` | `ai-generated` |
| Der Pull Request wurde von einem passenden Login geöffnet | der PR eines Agenten, von einem Menschen gemergt |
| Der Branch des Pull Requests beginnt mit einem Präfix aus `DEPLOYS_AGENT_BRANCHES` (Standard `claude/ cursor/ codex/ copilot/ devin/`) | `claude/fix-login` |

Alles andere ist menschlich. Eine Zeile „Generated with …“ im Text eines Commits wird nicht gelesen (der Digest bekommt nur die Titel
der Commits); Branch und Co-Autor-Trailer sind die verlässlichen Zeichen. Muster sind Globs (`*`, `?`), ohne Groß- und
Kleinschreibung gegen das ganze Login geprüft; bei einem Co-Autor auch gegen das erste Wort des Namens, und ein Muster mit `@` gegen
die E-Mail (`*@cursor.com`). Eine gesetzte Variable ersetzt ihre Standardliste:

- Autoren: `*[bot] claude claude-code cursor cursoragent cursor-agent devin devin-ai-integration codex chatgpt-codex-connector copilot copilot-swe-agent`
- Labels: `agent ai-generated ai claude codex cursor devin copilot`

Es liest JSON und ruft nur jq auf, also funktioniert es auch allein:
`deploys details me/app <live sha> main | jq .commits | integrations/digest/classify.sh`.

## digest.sh

| | |
|---|---|
| `digest.sh` | Den Digest als Markdown ausgeben. `--out file` schreibt ihn auch, `--json` gibt JSON aus. |
| `--issue` | Das heutige Issue in `DEPLOYS_DIGEST_REPO` öffnen oder aktualisieren (braucht `gh`). |
| `--post` | Eine kurze Fassung an `DEPLOYS_NOTIFY_URL` schicken (oder an die Adresse in der Datei `DEPLOYS_NOTIFY_URL_FILE`), mit dem Knopf, wenn `DEPLOYS_DIGEST_REPO` gesetzt ist. |
| `--dry-run` | Mit `--issue`/`--post`: ausgeben, was geschickt würde. |

Es liest `deploys changed --json` (also gilt `deploys ignore`), dann je Projekt `deploys details` für die Commits und `gh api` für
Titel, Labels und Autor jedes Pull Requests. Bei einem GitLab-Repo (`gitlab.com/group/name`) fragt es stattdessen `glab api` nach
jedem Merge Request, also braucht glab dort eine Anmeldung (`glab auth login` oder `GITLAB_TOKEN`). „Check before shipping“ nennt die
Dateien, die `deploys details` als riskant markiert, einen fehlgeschlagenen CI-Lauf auf dem Branch-Kopf und, wenn die CLI es hat, was
`deploys risk <project> --json` sagt. `DEPLOYS_DIGEST_WORKFLOW` nennt eine andere Workflow-Datei. `DEPLOYS_LANG=de` schreibt den Digest auf Deutsch; der
Issue-Titel bleibt englisch, weil ältere Digests daran gefunden werden. Eine Liste, die länger ist, als ein Issue fassen kann,
wird gekürzt, der Freigabe-Teil bleibt immer. „Heute“ ist der UTC-Tag, oder der
Tag in `DEPLOYS_TZ` (zum Beispiel `Europe/Berlin`).

Ohne `gh` (oder `glab` bei GitLab) stehen Commit-Nachrichten für die PR-Titel, und Labels werden nicht gelesen.

## Der Wochen- und Monatsbericht

[`report.sh`](report.sh) macht einen Bericht über die letzte Woche oder den letzten Monat für Leute, die den täglichen Digest nicht
lesen: Deploys, fehlgeschlagene Deploys und die **Fehlerquote** (im Vergleich zum Zeitraum davor), Rollbacks, erzwungene Starts, den
geschäftigsten Tag, eine Tabelle je Projekt, die letzten Fehlschläge und die **geschätzte Ersparnis** aus `deploys ledger`. Er
schreibt Markdown und eine HTML-Seite in einer Datei (ohne fremde Dateien, hell und dunkel) und auf Wunsch eine Mail-Datei. **Nichts
wird verschickt**: Die `.eml` ist eine Datei für dein eigenes Mail-Programm, zum Beispiel `sendmail -t < report.eml`.

```bash
integrations/digest/report.sh                         # die letzten 7 Tage nach ./reports/ (.md und .html)
integrations/digest/report.sh --period month          # die letzten 30 Tage
integrations/digest/report.sh --days 14 --out out     # jeder Zeitraum, 1 bis 365 Tage
integrations/digest/report.sh --format md --print     # Markdown auf stdout, keine Dateien
integrations/digest/report.sh --mail-file report.eml --to team@example.com --from deploys@example.com
integrations/digest/report.sh --lang de --title "Deploy-Bericht Acme"
```

Die Zahlen sind `deploys digest --days N --json`, zweimal gefragt (der Zeitraum, und der doppelte Zeitraum, um den davor zu bekommen).
Die Ersparnis braucht das Netz (`deploys ledger`): `--no-savings` lässt sie weg, und lässt sie sich nicht lesen, sagt der Bericht das,
statt eine Zahl zu zeigen. Sie ist eine Schätzung der Builds, die nicht gelaufen sind, seit Auto-Deploy aus ist, nicht nur in diesem
Zeitraum, und der Bericht sagt das.

- **Fehlertexte bleiben draußen**, standardmäßig: Eine Zeile im Journal kann einen Pfad oder einen Namen enthalten. `--details` nimmt
  sie auf.
- **Die Mail-Datei** hat `From`, `To` (eine oder mehrere schlichte Adressen, durch Kommas getrennt), einen `Subject` (kodiert, wenn er
  nicht ASCII ist), eine Message-ID und beide Teile, Markdown als reinen Text und das HTML, als base64. Ein Name, ein
  Anführungszeichen oder ein Zeilenumbruch in einer Adresse wird abgelehnt, damit niemand darüber einen Header einschleusen kann.
- **Wöchentlich ausführen**: ein Job per launchd oder cron, ein Workflow wie der tägliche Digest, oder der Job `report` der
  [Cron-Variante des Docker-Images](../docker/README.de.md#cron-variante). Er liest nur.
- Namen werden in Markdown und HTML escaped. Exit 1 und keine Datei, wenn die CLI keinen Digest liefert. Waren Projekte nicht lesbar und ist nichts aufgeführt, sagt der Digest das, `--issue` schließt nichts, und der Exit-Code ist 1.

Tests: `integrations/tests/ops.sh` führt ihn gegen ein Stellvertreter-`deploys` und Testdaten aus (`tests/fixtures/ops/`), samt der
Mail-Datei und der abgelehnten Adressen.

## Eine Kalenderdatei

[`ics.sh`](ics.sh) macht aus `deploys timeline --json` eine iCalendar-Datei, damit, was live ging, fehlschlug oder
zurückgerollt wurde, in jeder Kalender-App steht:

```bash
integrations/digest/ics.sh --days 30 --out deploys.ics
integrations/digest/ics.sh --project web --result failed
```

Jeder Eintrag ist ein 15-Minuten-Termin zur Uhrzeit (UTC) mit stabiler UID; ein erneuter Import verdoppelt nichts.
Der Detailtext (Commit-Text, Fehler) bleibt ohne `--details` weg. Das Skript liest nur.

## Grenzen

- GitHub kann Workflow-Eingaben nicht aus einem Link füllen, also öffnet der Knopf die Seite des Workflows, und die Projekte werden
  eingetippt. Der Weg über das Issue braucht kein Tippen.
- Slack zeigt nach einem Klick auf den Knopf vielleicht eine kleine Warnung, weil kein Server antwortet. Der Link öffnet sich trotzdem.
- Freigegeben wird je Projekt, nicht je Commit: Commits, die nach dem Digest gepusht wurden, gehen mit.
- Für eine zweite Prüfung ergänze `environment: production` mit erforderlichen Reviewern am Job.

Noch nicht getestet: Läufe auf GitHubs Runnern und echtes Schicken. Die Skripte und die Schritte des Workflows sind lokal mit einem
Stellvertreter-`deploys`, -`curl` und -`gh` getestet (`integrations/tests/run.sh`).
Alle Zusätze auf einen Blick: [was getestet ist](../README.de.md#was-getestet-wird-und-was-nicht).

Die Projekte werden zu viert gelesen (`DEPLOYS_DIGEST_JOBS`, Standard `4`), jedes mit einem `deploys details` und einem GitHub-Aufruf je
Pull Request. Ein Projekt, das sich nicht zusammensetzen lässt, wird weggelassen, und der Digest sagt, dass einige Projekte sich nicht
lesen ließen.

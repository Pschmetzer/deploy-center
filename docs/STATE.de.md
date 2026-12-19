# Projekt-Gedächtnis: deploys state

Die deutsche Fassung von [STATE.md](STATE.md).

Jedes Projekt kann auf diesem Mac ein kurzes Gedächtnis haben: was entschieden wurde, welche Fehler auftraten und was sie
behoben hat, die Regeln, die jede Sitzung kennen soll, und ein Verlauf der letzten Deploys. Es ist eine Markdown-Datei pro
Projekt und liegt nie in einem Repository.

```bash
deploys state                                    # die Projekte mit Gedächtnis
deploys state shop-web                           # die ganze Datei
deploys state shop-web --compact                 # nur Abschnitte mit Zeilen, die letzten 5 Verlaufszeilen
deploys state shop-web add decision "pnpm statt npm"
deploys state shop-web add error "error TS2322: Type 'string' is not assignable" --fix "Summe typisiert" --pr 12 --commit abc1234
deploys state shop-web add rule "Freitags keine Deploys"
deploys state shop-web add log "Cache von Hand geprüft"
deploys state shop-web edit                      # in $VISUAL oder $EDITOR öffnen
deploys state shop-web path                      # wo die Datei liegt
deploys state --repo example/shop                # das Gedächtnis aller Projekte, die aus diesem Repository deployen
deploys state shop-web --json                    # {project, path, exists, repo, decisions, errors, rules, log}
```

Die Abschnitte heißen auch auf Deutsch: `add entscheidung|fehler|regel|verlauf`.

## Wo es liegt

`~/.config/deploys/state/<projekt>.md` (der Konfigurationsordner, `DEPLOYS_CONFIG`), nur für dich lesbar. Liegt dieser
Ordner in einem Git-Arbeitsverzeichnis, wird nichts geschrieben: das Gedächtnis landet nie in einem Commit. Die Datei
darfst du frei bearbeiten; `add` hängt eine Zeile (`- JJJJ-MM-TT Text`) ans Ende ihres Abschnitts. Deutsche Überschriften
(Entscheidungen, Bekannte Fehler, Regeln, Verlauf) gelten als dieselben Abschnitte. Ein Text, der wie ein Schlüssel oder
Token aussieht, wird abgelehnt, wie bei `deploys note`.

## Was von selbst dazukommt

- **Ein Deploy aus dem Terminal** (`deploys deploy`, `deploy-changed`): eine Verlaufszeile mit Plattform, Zeit und Commit.
- **Ein gemergter Autofix-PR** ([AUTOFIX.de.md](AUTOFIX.de.md)): die Fehlerzeile des gescheiterten Builds unter „Known
  errors and fixes“, mit PR und Merge-Commit, einmal pro PR, und eine Verlaufszeile.

Der Verlauf behält seine neuesten 20 Zeilen. `DEPLOYS_STATE_AUTO=off` schaltet diese automatischen Zeilen ab; was du
einträgst, bleibt.

## Claude-Code-Sitzungen

Das Claude-Code-Plugin ([CLAUDE-CODE.de.md](CLAUDE-CODE.de.md)) gibt Claude beim Start einer Sitzung das Gedächtnis des
Repositorys mit: die kompakte Form, höchstens etwa 40 Zeilen (`DEPLOYS_STATE_LINES`). Das Repository kommt aus
`git remote get-url origin`; ein Projekt zählt, wenn seine Datei eine Zeile `Repo: owner/name` hat, wenn es aus diesem
Repository deployt (`vercel-repos.json`) oder wenn die Datei so heißt wie das Repository. Online wird nichts gefragt.
Abschalten: Plugin-Option `state_hint` oder `DEPLOYS_STATE_HINT=off`.

Der MCP-Server hat `deploys_state` (lesend) und, mit Sitzungssteuerung, `deploys_state_add`: Eine Sitzung trägt eine
Entscheidung oder einen behobenen Fehler ein; ihre Zeile beginnt mit `session:`, damit du sie von deinen unterscheidest.

## Gab es diesen Fehler schon?

`deploys recurring <projekt>` vergleicht die Fehlerzeile des neuesten Fehlschlags (oder `--line "…"`) mit den bekannten
Fehlern im Gedächtnis, den gemergten Autofix-PRs und dem Journal (ein Fehlschlag und der Start, der danach live ging) und
zeigt den früheren Fix mit PR und Commit, den nächsten Treffer zuerst:

```bash
deploys recurring shop-web                       # die Fehlerzeile des neuesten Fehlschlags
deploys recurring shop-web --line "error TS2322: Type 'string' is not assignable to type 'number'"
deploys recurring shop-web --json                # {project, line, known: [{source, when, error, fix, pr, commit, score}]}
```

Zwei Zeilen sind derselbe Fehler, wenn sie denselben Code nennen (`TS2322`, `P3009`, `ERR_…`) und Wörter teilen, oder die
meisten Wörter teilen; Pfade, Zeilennummern und andere Zahlen zählen nicht, und ein bloßes „Build failed: exit 1“ passt
zu nichts. `deploys why` zeigt den früheren Fix als eine Zeile mehr (ein Hinweis, er hält nichts auf), und Autofix gibt
ihn der Übergabe mit, über dem Build-Log, als Daten für die Sitzung ([AUTOFIX.de.md](AUTOFIX.de.md)). Der MCP-Server hat
`deploys_recurring`.

## Information, keine Sperre

Nichts liest das Gedächtnis, um etwas zu erlauben oder abzulehnen. Eine Regel darin ist ein Hinweis für Menschen und
Sitzungen; Deploys, Autofix und die Hooks arbeiten mit und ohne gleich.

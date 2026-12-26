# Zusatzbefehle

Kleine Befehle neben den großen. Jeder liegt in einer eigenen Datei, `lib/x-<name>.sh`, damit `deploys` selbst klein bleibt.
`deploys more` listet sie mit je einer Zeile, `deploys more <Befehl>` zeigt die Anwendung eines Befehls. Keiner startet einen
Build, einen Deploy oder einen Rollback; die, die etwas schreiben (eine Sicherungsdatei, eine Kalenderdatei), sagen es und
schreiben nur dorthin, wohin du zeigst.

English: [EXTRAS.md](EXTRAS.md)

```bash
deploys more                # alle Zusatzbefehle, je eine Zeile
deploys more heatmap        # die Anwendung eines Befehls
deploys more domain         # kein Name: sucht in Name, Kurztext und Aufruf
deploys more --json         # für Skripte
```

## heatmap: das Journal als Kalender

```bash
deploys heatmap                      # 12 Wochen, Montag oben: · keine, ░ wenige, ▒ einige, ▓ viele, █ am meisten, ! ein Fehlschlag an dem Tag
deploys heatmap --weeks 26 --project web --json
```

Gezählt wie bei [`deploys digest`](CLI.de.md), in UTC. Gelesen wird nur das Journal.
## trend: eine Sparkline je Projekt

```bash
deploys trend                        # je Projekt eine Sparkline: Deploys pro Tag der letzten 30 Tage, Fehlschläge darunter
deploys trend web --days 14 --json
```

Gezählt wie bei [`deploys digest`](CLI.de.md), in UTC. Gelesen wird nur das Journal; höchstens 20 Projekte, die geschäftigsten zuerst.
## merges: gemergte Pull Requests pro Tag, und wie viele live gingen

```bash
deploys merges                       # die letzten 14 Tage: gemergt je Owner, und live (in einem gestarteten Deploy)
deploys merges --days 1 --json       # nur heute, für die Kopfzeile der App
deploys merges --owner my-org        # einen Owner mitzählen, den kein Projekt nennt
```

Gezählt mit GitHubs Suche (`is:pr is:merged user:<owner> merged:<JJJJ-MM-TT>`, ein GraphQL-Aufruf je Tag, ihr `issueCount`: genau, auch über die 1000 Treffer hinaus, die die Suche auflistet). Tage sind UTC. Owner und Repos kommen aus `vercel-repos.json`, `merges-repos.txt` (jedes Repo, aus dem ein Deploy kam), den lokalen Checkouts von `deploys repos`, `merges.json` (`{"owners":[…], "repos":["owner/repo"]}`) und `--owner`. Jeder Tag liegt in `merges-cache.json`; ein vergangener Tag ist fest, heute wird nach 15 Minuten neu gefragt. Die Suche erlaubt 30 Aufrufe pro Minute: zwischen den Aufrufen liegen zwei Sekunden, am Limit hört der Lauf auf und behält, was er gezählt hat.

## shipped: welche Pull Requests jeder Deploy live brachte

```bash
deploys shipped                      # die Deploys der letzten 7 Tage mit ihren Pull Requests
deploys shipped web --days 30 --json
```

Ein Start durch `deploy` oder `deploy-changed` schreibt die Pull Requests zwischen dem Live-Commit und dem gebauten Commit in seine Journal-Zeile (`repo`, `fromSha`, `sha`, `prs: [{n, title}]`). Sie kommen aus GitHubs Vergleich der beiden Commits: ein Squash-Merge nennt seinen PR als „Titel (#12)“, ein Merge-Commit als „Merge pull request #12“ mit dem Titel darunter; ein Rebase-Merge nennt keinen. `changed --json` listet die wartenden als `pendingList` (höchstens 100). Die App zeigt beides aufklappbar in den Details eines Projekts und „heute N PRs gemergt · M live“ in der Kopfzeile. `DEPLOYS_NO_SHIP=1` lässt die Liste weg.

## handover: für die nächste Schicht

```bash
deploys handover                     # was gerade scheitert, Notizen, Zahlen, das Deploy-Fenster und seine nächste Änderung
deploys handover --hours 48 --json
```

`handover` fragt keine Plattform und kein GitHub: es liest das Journal und `window.json`. „Scheitert gerade“ heißt: der neueste
Start oder Fehlschlag des Projekts ist ein Fehlschlag. Eine Notiz mit `deploys note <Projekt> "Text"` erscheint in der Übergabe.
Die nächste Änderung des Fensters wird in den nächsten 8 Tagen gesucht, in der Uhr des Fensters (eine Umstellung auf Sommerzeit
zählt nicht); das gemeinsame Fenster aus `deploy-center.json` und `deploys lock` gehören nicht dazu. Mit einer Rota (`deploys oncall`) nennt es,
wer jetzt Bereitschaft hat und wer als Nächstes ab welchem Tag (ein Tausch zählt), und es listet die offenen Ansprüche (`deploys claim`) mit Notiz.
## flaky: Wiederholen hat geholfen

```bash
deploys flaky                        # Projekte mit 2 oder mehr Fehlschlägen, die binnen 30 Minuten wieder klappten (letzte 30 Tage)
deploys flaky --within 2h --min 1 --json
```

Ein Fehlschlag, auf den binnen `--within` ein Start desselben Projekts folgt, zählt als schnelle Wiederholung. Nennen beide
Journal-Zeilen ihren Commit und sind die Commits verschieden, ging eine Korrektur raus, und das ist keine Wiederholung; eine
Wiederholung am selben Commit wird eigens gezählt. Ein Hinweis, dass Wiederholen half, kein Urteil.
## besttime: wann Deploys am besten liefen

```bash
deploys besttime                     # die Zeitfenster (Wochentag und Stunde, UTC), die am besten liefen, die am häufigsten scheiterten, das nächste gute
deploys besttime --next              # nur das: "Wed 11:00 (2026-12-16T11:00:00Z)"
```

Ein Zeitfenster braucht `--min` (5) Starts und Fehlschläge, um zu zählen. Das nächste gute Fenster wird in den nächsten 15 Tagen
gesucht und überspringt die, die das Deploy-Fenster (`window.json`, in seiner eigenen Uhr gelesen) schließt; `deploys lock` und
das gemeinsame Fenster aus `deploy-center.json` werden nicht gelesen. Ein Hinweis aus der eigenen Geschichte, keine Regel.
## slo: ein Ziel, wie viele Deploys klappen

```bash
deploys slo set 95                   # ein Ziel: 95 % der Deploys jedes Projekts klappen (slo.json im Konfigurationsordner)
deploys slo --days 30                # jedes Projekt dagegen; Exit 1, wenn eines darunter liegt (für Cron oder CI)
deploys slo --goal 99.5 --project web   # ein eigenes Ziel nur für diesen Lauf, nichts wird geschrieben
deploys slo --by-month --months 12  # je Kalendermonat nebeneinander; * = unter dem Ziel
deploys slo off
```

`slo` zählt wie `deploys digest`: Starts gegen Starts plus Fehlschläge. Ein Projekt ohne beides im Zeitraum wird nicht bewertet.
`set` und `off` werden im Beobachter-Modus abgelehnt. `--by-month` endet mit Exit 1, wenn ein Projekt im laufenden Monat unter dem Ziel liegt.
## overdue: aus dem eigenen Takt

```bash
deploys overdue                      # jedes Projekt gegen seinen eigenen Takt: überfällig nach dem Dreifachen des üblichen Abstands
deploys overdue --factor 5 --min 6 --json
```

Der übliche Abstand ist der Median der Zeit zwischen den Deploys eines Projekts in den letzten `--days` (180). Ein Projekt braucht
`--min` (4) Deploys, um einen Takt zu haben. `deploys idle` fragt andersherum: kein Deploy seit einer festen Zahl von Tagen. Exit 1,
wenn eines überfällig ist.
## buildtimes: wie lange Builds dauern

```bash
deploys buildtimes                   # je Projekt: Builds, p50, p90, längster (letzte 30 Tage)
deploys buildtimes --days 90 --project web --json
```

Aus den `seconds` der „live"-Zeilen des Journals, die die App schreibt. Die Perzentile sind Rangwerte (nearest rank).
`deploys slowbuilds` warnt, wenn die neuesten Builds langsamer wurden; das hier ist die schlichte Tabelle.

## sim: der feste iPhone-Simulator

```bash
deploys sim status            # Xcode- und SDK-Version, passende iOS-Runtimes, das Gerät „Deploy Center iPhone“
deploys sim ensure --yes      # fehlt eine passende Runtime: laden (mehrere GB) und das Gerät auf der neuesten anlegen
deploys sim test              # ios/test.sh, ios/build.sh, ios/smoke.sh auf diesem Gerät; nur bei `deploys perf status` GREEN
```

Ein neues Xcode mit einer älteren iOS-Runtime hat keinen passenden Simulator, die iOS-App lässt sich dann nicht ansehen. `status`
sagt das, `ensure` behebt es. Ohne `--yes` wird nichts geladen und kein Gerät ersetzt. Die Bilder von `test` landen im Cache-Ordner
dieses Macs (`DEPLOYS_SIM_OUT`), nie in einem Repository. Nichts hier startet einen Build oder Deploy eines Projekts.

## after-hours: Deploys außerhalb der Arbeitszeit

```bash
deploys after-hours                  # werktags 08:00-18:00 ist Arbeitszeit, der Rest und das Wochenende nicht
deploys after-hours --hours 09-17 --tz Europe/Berlin --json
```

Die Uhr ist die dieses Rechners oder `--tz`. Scheitern Deploys nach Feierabend öfter als die anderen, sagt der Hinweis das:
eine Sperrzeit im Deploy-Fenster (`deploys freeze add`) kann diese Stunden freihalten.

## by-platform: welche Plattform öfter scheitert

```bash
deploys by-platform                  # je Plattform: Projekte, Deploys, Fehlschläge, Fehlerquote, mittlere Build-Zeit
deploys by-platform --days 90 --json
```

Gezählt wie bei [`deploys digest`](CLI.de.md). Die eigenen Zeilen des CLI (Notizen, Ablehnungen) bleiben außen vor.

## bursts: Deploy-Stürme

```bash
deploys bursts                       # Tage mit dem Dreifachen der üblichen Deploys oder mehr (und mindestens 5)
deploys bursts --days 30 --factor 4 --json
```

Der übliche Tag ist der Median der Tage, an denen deployt wurde. [`deploys heatmap`](CLI.de.md) zeigt jeden Tag; das hier nennt die Ausreißer.

## pairs: was zusammen rausgeht

```bash
deploys pairs                        # Paare, die 3-mal oder öfter in derselben Runde deployt wurden (Abstände höchstens 10 Minuten)
deploys pairs --within 1h --min 2 --json
```

„Zusammen" ist der Anteil der Runden des selteneren Projekts, in denen auch das andere dabei war. Ein Paar, das immer zusammen
rausgeht, ist ein Kandidat für [`deploys group`](TEAM.de.md), das in fester Reihenfolge deployt und beim ersten Fehlschlag anhält.

## failing: was gerade scheitert

```bash
deploys failing                      # die Projekte, deren neuester Start oder Fehlschlag ein Fehlschlag ist, und seit wann
deploys failing --json || echo "etwas scheitert"
```

Kein Netz und kein Schlüssel: gelesen wird nur das Journal, die Antwort kommt in Millisekunden (Cron, Shell-Prompt).
`deploys status` fragt dagegen die Plattformen. Jedes Projekt nennt seinen Besitzer ([`deploys owners`](CLI.de.md)), und am
Ende steht, wer heute Bereitschaft hat (`deploys oncall`), wo das eingetragen ist. Ein Projekt, das jemand übernommen hat
(`deploys claim`), zeigt die Notiz und bis wann, damit niemand dieselbe Arbeit noch einmal anfängt.

## ack: jemand kümmert sich

```bash
deploys ack web "schaue mir die Lockfile an"   # nur für ein Projekt, das gerade scheitert
deploys failing --unacked                      # was scheitert und noch niemand übernommen hat (Exit 1)
```

Eine Zeile im Journal (Ergebnis `ack`), wie bei `deploys note`; ein Text, der wie ein Geheimnis aussieht, wird abgelehnt. Der
nächste Start oder Fehlschlag des Projekts beendet die Quittung: ein neuer Fehlschlag braucht eine neue. Gestartet wird nichts.

## journal-check: ist das Journal in Ordnung?

```bash
deploys journal-check                # jedes Problem mit Zeilennummer; Exit 1, wenn es eines gibt
deploys journal-check --limit 200 --json
```

`deploys journal verify` prüft die Hash-Kette; das hier prüft, was die anderen Befehle lesen. Außer der Reihe heißt: mehr als
5 Minuten älter als die Zeile davor (App und CLI schreiben gleichzeitig). Geändert wird nichts.

## checklist und lint: eigene Punkte, eigene Dateien

```bash
deploys checklist add web "Migration als Probelauf"
deploys checklist add '*' "Support vor einem Freitags-Deploy informieren"   # * = jedes Projekt
deploys checklist web                                                     # die Punkte für web, dann die für alle
deploys checklist remove web 1
deploys lint                                                              # window, budget, slo, checklists, limits und der Rest: gültig, und die richtigen Felder?
```

Eine Checkliste ist eine Erinnerung: nichts wartet auf ein Häkchen, und kein Deploy-Befehl liest sie, sie hält also keinen Deploy
auf und lässt keinen durch (dafür gibt es [Regeln und das Deploy-Fenster](SAFE-DEPLOY.de.md)). `add` und `remove` ändern
`checklists.json` und sind im Beobachter-Modus verboten; ein Punkt, der wie ein Geheimnis aussieht, wird abgelehnt. `deploys lint`
nennt Datei, Regel und Problem (`rule 2: "from" must be HH:MM`) und endet mit 1; `deploys doctor` prüft Werkzeuge und Zugänge,
`lint` deine Dateien. Die Felder werden geprüft in window, budget, slo, checklists, limits (`max`, `per`), oncall (Daten, Namen,
Tausch), snoozed, deploy-at und owners; die übrigen Dateien nur auf gültiges JSON.

### Checklisten nach Art der Aufgabe

```bash
deploys checklist kind "Spalte für die Rechnungsnummer anlegen, alte Bestellungen per Backfill füllen" --file db/migrations/0042_invoice.sql
deploys checklist kind --git                  # die Dateien, die dieser Branch gegenüber dem Standard-Branch von origin ändert
echo "Login: Konto nach fünf falschen Passwörtern sperren" | deploys checklist kind --stdin --json
deploys checklist kinds                       # jede Art, ihr Titel, wie viele Punkte, eingebaut oder deine eigene
```

Aus dem Text einer Aufgabe und den Dateien, die sie ändert, nennt `checklist kind` ihre Art: `migration` (Datenbank), `auth`
(Anmeldung und Rechte), `build-fix`, `api`, `ui`, `docs` oder `small`. Wörter im Text zählen doppelt, jede Datei einmal; bei
Gleichstand gewinnt die zuerst genannte Art. Eine kleine Änderung („Tippfehler", „umbenennen", „bump") oder eine Aufgabe ohne
Hinweis auf eine Art ist `small` und bekommt keine Liste. Jede andere Art hat eine kurze Checkliste mit 5 bis 8 Punkten, eine
Markdown-Datei in `lib/checklists/<art>.md`. Deine eigene `~/.config/deploys/checklists/<art>.md` ersetzt sie (die erste
`# `-Zeile ist der Titel, jede `- `-Zeile ein Punkt); eine leere Datei schaltet diese Liste ab. Die eingebauten Listen sind
englisch, weil sie in Briefs für Claude-Sitzungen landen; eine eigene Datei darf deutsch sein.

Die Liste kommt ans Ende der Briefs, die Deploy Center schreibt: des Autofix-Prompts (`deploys autofix prompt`, immer die
Build-Fix-Liste) und der Briefs von `deploys dispatch` (unten). Sie ist Hilfe für die Sitzung, nie eine Sperre: nichts
prüft, ob ein Punkt abgehakt ist, und nichts wartet darauf.

### dispatch plan: eine Liste von Aufgaben als Session-Briefs

```bash
deploys dispatch plan aufgaben.md --repo acme/shop            # die Bündel und ihre Briefs
deploys dispatch plan aufgaben.md --out briefs                # briefs/brief-1.md … eine Datei je Bündel
deploys dispatch plan --task "Spalte für die Rechnungsnummer anlegen" --task "Tippfehler im Footer" --json
cat aufgaben.md | deploys dispatch plan - --bundles 2
```

Eine Aufgabe ist ein `## `-Abschnitt der Datei, sonst ein Listenpunkt (`- `, `1. `, `- [ ] `; eingerückte Zeilen gehören
dazu), sonst ein Absatz, sonst eine Zeile; erledigte Punkte (`- [x]`, ~~durchgestrichen~~) bleiben weg, höchstens 30. Jede
Aufgabe bekommt ihre Art (wie `checklist kind` sie nennt) und eine Id, `[dc-task:<id>]`. Verwandte Arten kommen in ein
Bündel (migration, api und auth; ui und docs; Build-Fixes; Kleinkram), 1 bis 3 Bündel (`--bundles`, Standard 3): bei mehr
Gruppen geht der Kleinkram ins kleinste Bündel, dann werden die zwei kleinsten Bündel zusammengelegt. Das Modell ist ein
Vorschlag: `opus`, wenn eine Aufgabe Architektur oder einen schweren Fehler nennt (ein Rennen, ein Deadlock, ein Leck,
Datenverlust, eine unklare Ursache), `haiku`, wenn jede Aufgabe Kleinkram ist, sonst `sonnet`.

Jedes Bündel sagt auch, wo es laufen würde: `local`, wenn eine Aufgabe etwas nennt, das nur der Mac hat (wie bei
`dispatch list`), sonst `cloud`, dann mit der Zeile `dispatch start`, die es startet. Mit `--repo` werden die offenen
Pull Requests des Repos verglichen: einer mit dem Marker der Aufgabe, mit einer Datei, die die Aufgabe nennt, oder mit
passendem Titel steht beim Bündel und in seinem Brief, damit nichts doppelt gemacht wird. Antwortet GitHub nicht, sagt
`plan` das.

Jeder Brief enthält die Aufgaben mit ihren Markern; die Regeln „auf dem neuesten origin/main aufsetzen", „vor jedem Push
origin/main wieder hineinmergen und die volle Typprüfung laufen lassen, nur bei Grün pushen", „Branch pushen und einen Pull
Request mit den Markern öffnen", „nie mergen, deployen oder force-pushen"; und die Checkliste jeder Art im Bündel. Die
Briefs selbst sind englisch, weil Claude-Sitzungen sie lesen. `dispatch plan` schreibt nur Text: nichts wird gestartet,
gesendet oder gespeichert. Einen Brief gibst du selbst einer Sitzung (oder eine Claude-Sitzung tut es mit dem MCP-Werkzeug
`deploys_dispatch`). Die Pull Requests, die daraus entstehen, tragen die Marker: `deploys prs` und `deploys sessions` zeigen
sie. Backlog-Dateien deiner Repos gehen stattdessen mit `dispatch tick --yes` von selbst hinaus.
## whatsnew: was ein Update gebracht hat

```bash
deploys whatsnew                       # der Abschnitt des Changelogs zur installierten Version
deploys whatsnew --since 0.15.0        # jeder Abschnitt nach 0.15.0 bis zu dieser Version, der neueste zuerst
deploys whatsnew 0.14.0 --json
```

Liest die CHANGELOG.md neben `deploys` (ein Checkout oder ein Release-Paket, das sie enthält), sonst die des Tags dieser Version
auf GitHub. `self-update --check` sagt, ob es eine neuere Version gibt; dies sagt, was in einer steckt. Es ändert nichts.
## changelog: Release-Notizen nach Art

```bash
deploys changelog web                  # Markdown: Breaking changes, Features, Fixes, Performance, Documentation, ...
deploys changelog web --authors --format text
deploys changelog web --json
```

Liest dieselben Commits wie `deploys notes web --json` (gemergt, aber nicht live) und sortiert sie nach dem Conventional-Commit-Präfix
des Titels (`feat:`, `fix(scope):`, `docs:` …). Ein `!` hinter der Art oder „BREAKING CHANGE" im Titel stellt einen Commit unter „Breaking
changes". Ein Titel ohne Präfix kommt unter „Other"; Commits von Abhängigkeits-Bots stehen für sich. Autoren fehlen, solange du sie nicht
verlangst. Es wird nichts geschrieben oder deployt.
## calendar: Sperrzeiten und geplante Läufe im Kalender

```bash
deploys calendar                       # die Sperrzeiten und geplanten Läufe der nächsten 30 Tage als .ics-Datei im Terminal
deploys calendar --days 90 --out sperren.ics
deploys calendar --freezes-only        # nur die Sperrzeiten
```

Ein Termin „Deploys closed“ je gesperrtem Zeitraum aus den „deny“-Regeln von `window.json` (der Grund, oder „closed by the
deploy window“, ist sein Text). Die Zeiten sind die lokalen Zeiten des Fensters, mit seinem `tz` als Zeitzone des Kalenders.
Die Läufe aus [`deploys agenda`](CLI.de.md) (täglicher Deploy, prepare, deploy-at, der nächtliche Check; höchstens die nächsten
31 Tage) sind Termine von 15 Minuten, „Deploy Center: daily“ usw., in UTC; ein mit `schedule skip-next` ausgelassener Tag fehlt,
und ein Lauf, den das Deploy-Fenster ablehnen würde, sagt es. [`deploys freeze import`](SAFE-DEPLOY.de.md) liest eine
Kalenderdatei in die andere Richtung.

## sentry: fertige Deploys

```bash
pbpaste | deploys sentry set-token                              # oder SENTRY_AUTH_TOKEN; Recht project:releases oder org:ci
deploys sentry set my-project --org my-org --project web        # --environment staging, --url https://de.sentry.io
deploys sentry report my-project [--yes]                        # der Live-Stand; ohne --yes nur, was gesendet würde
deploys sentry list | off my-project | forget-token
```

Aus, bis ein Projekt eingerichtet ist. Für so ein Projekt meldet `deploys watch` (auch `deploy --wait`, `follow`) einen
Production-Build, den es fertig werden sieht: ein [Release](https://docs.sentry.io/api/releases/) mit dem Namen des
Live-Commits und dazu einen Deploy. Jeder Commit wird einmal gemeldet. Schlägt die Meldung fehl, wird das gesagt; am
Deploy ändert sich nichts. Einen Deploy, dem niemand zusieht, meldet nichts von selbst: danach `deploys sentry report`.
Im Beobachter-Modus wird nichts gesendet.

`deploys verify` nennt auch, wie viele Issues Sentry seit dem Live-Gang des Deploys zum ersten Mal gesehen hat, in der
eingestellten Umgebung (`sentry` in `--json`). Dafür braucht der Token das Recht event:read; lassen sich die Issues nicht
lesen, sagt es das und zeigt nie "0". Es informiert nur: über Prüfung, Exit-Code und Rollback entscheidet allein die Seite.

## otel: Deploys als OpenTelemetry-Spans

```bash
deploys otel                                                    # der letzte Tag als OTLP-JSON; sendet nichts
export OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318        # dein Collector (OTLP über HTTP)
deploys otel --send                                             # wie viele gesendet würden
deploys otel --send --yes                                       # senden; per cron, etwa alle 10 Minuten
```

Ein Span je beendetem Deploy: Start, Ende, Projekt, Plattform, Ergebnis und Commit. Ein fehlgeschlagener hat den Status
„error“. Die Detailtexte des Journals werden nicht gesendet. Jeder Deploy geht je Collector und Projekt einmal raus;
`--again` sendet die gewünschten Tage noch einmal, mit denselben Ids. `OTEL_EXPORTER_OTLP_HEADERS` darf einen Header
enthalten (`Authorization=Bearer%20...`). Einfaches http geht nur zu diesem Rechner, außer mit `DEPLOYS_ALLOW_HTTP=1`.
Der Beobachter-Modus sendet nichts.

## vitals: vor und nach einem Deploy

```bash
deploys vitals my-project --save          # vor dem Deploy (--runs 1..9, ab Werk 3: der Median zählt)
deploys vitals my-project [--json]        # danach: mit dem Gemerkten vergleichen
deploys vitals --before <url> --after <url>   # zwei Adressen gegeneinander
```

Braucht die [lighthouse](https://github.com/GoogleChrome/lighthouse)-CLI (`npm i -g lighthouse`) und Chrome. Verglichen
werden Performance-Wert, LCP, FCP, Total Blocking Time und Layout-Verschiebung. Das sind Laborwerte, nicht die der
Besucher; INP braucht einen Menschen, dafür steht die Blocking Time. Schlechter heißt: Wert -5, LCP oder FCP +10 % und
200 ms, Blocking Time +10 % und 100 ms, Verschiebung +0,02. Exit 0 nichts schlechter, 1 schlechter, 3 nicht gemessen. Die
Seite wird nur geladen; beim Host wird nichts gestartet oder geändert.

## ticket-status: Linear und Jira

```bash
pbpaste | deploys ticket-status set-token linear            # oder LINEAR_API_KEY; jira: JIRA_API_TOKEN
deploys ticket-status set my-project --linear --status Done [--auto]
deploys ticket-status set my-project --jira https://acme.atlassian.net --email dev@acme.example --status Done
deploys ticket-status my-project                            # Probelauf: welche Tickets sich ändern würden
deploys ticket-status my-project --yes                      # ändern
deploys ticket-status list | off my-project | forget-token linear
```

Aus, bis ein Projekt eingerichtet ist. Die Tickets sind die Schlüssel (`OPS-123`) in den Titeln und Commit-Texten der
Pull Requests, die der neueste Deploy live genommen hat (aus dem Journal, vom Host bestätigt; die Commit-Texte brauchen
`gh`). Mit `--auto` setzt sie `deploys watch` (auch `deploy --wait`, `follow`), sobald es einen Production-Build fertig
werden sieht; sonst nur `--yes`. Ein Ticket, das für einen Commit gesetzt wurde, wird dafür nicht noch einmal gesetzt.
Jira mit `--email` ist Jira Cloud (E-Mail und API-Token), ohne ein persönliches Zugriffstoken von Data Center. Ein Ticket,
das sich nicht ändern lässt, wird genannt; am Deploy ändert sich nichts. Im Beobachter-Modus wird nichts geändert.

## Einen neuen hinzufügen

`lib/x-<name>.sh` neben `deploys` legen. Die Datei definiert `x_<name>_main` (Bindestriche im Namen werden zu Unterstrichen)
und sagt in einer Kopfzeile, was sie ist: `# x-command: <name> | <was er tut> | <Anwendung>`. Die Tests kommen nach
`tests/x/<name>.sh`; `tests/x-tests.sh` führt alle aus. Eine Zeile in der Hilfe oben in `deploys` (das nahe an seiner
Größengrenze ist) braucht er nicht: `deploys help <name>` und `deploys more` lesen die Kopfzeile, und
`scripts/check-cli-docs.py` zählt ihn als Befehl.

# Kommandozeile: `deploys` (Kurzfassung, Deutsch)

Eine kurze deutsche Übersicht der wichtigsten Befehle. Vollständig und maßgeblich ist die englische [CLI.md](CLI.md); `deploys --help` zeigt jeden Befehl, und `deploys <befehl> --help` die Zeile zu einem Befehl.

Die App ist ein Fenster über einem bash-Skript, `deploys`. Du kannst es auch allein benutzen. Es steckt in der App unter `Deploy Center.app/Contents/Resources/deploys`; wie du nur die CLI installierst, steht in [README-CLI.md](../README-CLI.md).

Ein Projekt heißt überall gleich: mit seinem Namen, oder als `<plattform>:<name>`, wenn zwei Plattformen eines dieses Namens haben (`render:api`). Namen, die einen API-Pfad ändern würden (`/ ? # & %`), werden abgelehnt, bevor etwas gefragt wird. Wer lieber aus einer Liste wählt, statt zu tippen: Die [fzf-Auswahl](../integrations/fzf/README.de.md) gibt `<plattform>:<name>` aus, etwa `deploys logs "$(deploys-fzf.sh)"`.

`deploy-changed` zeigt ohne `--yes` nur die Liste und startet nichts.

## Was will ich? Welcher Befehl?

| Ich will | Befehl |
|---|---|
| sehen, was verbunden ist und was zu tun ist | `deploys doctor --text` |
| alle Projekte sehen | `deploys list` |
| sehen, was gemergt, aber nicht live ist | `deploys changed` (warum es wartet: `--why`) |
| einen Build bis zum Ende verfolgen | `deploys watch my-project` |
| lesen, warum ein Build scheiterte | `deploys logs my-project 200 --grep error` |
| die letzten Deploys sehen, oder nur die fehlgeschlagenen | `deploys history my-project 30 --failed` |
| zum Deploy davor zurück | `deploys rollback my-project --dry-run` zeigt, welcher es ist; ohne `--dry-run` startet er sofort |
| einen laufenden Build stoppen | `deploys cancel my-project` |
| das Wochenende für Deploys sperren | `deploys freeze add sat,sun 0 --reason "weekend"` |
| sehen, was Builds kosten | `deploys costs` (Vercel) oder `deploys cost-per-pr` |
| meine Schlüssel und ihr Alter prüfen | `deploys creds` |
| sehen, welche Hintergrundjobs an sind | `deploys jobs` |
| einen Hinweis auf etwas Ungenutztes | `deploys tips` |

Alle Befehle mit ihren Optionen stehen weiter unten.

## Alltag

```bash
deploys doctor                          # was verbunden ist (JSON)
deploys secrets my-project              # hinzugefügte Zeilen, die wie ein Schlüssel oder Token aussehen; Exit 1, wenn es welche gibt (ein Tor), 3, wenn GitHub für eine Datei keinen Patch schickte (nicht geprüft)
deploys <vercel|netlify|cloudflare|firebase> previews <project>   # neueste Vorschau je Pull Request (Cloudflare: je Branch; Firebase: je Preview-Channel, mit Ablaufzeit) mit URL (JSON, nur lesend)
deploys preview-links [--pr <n>|--branch <b>] [--all] [--project <p>]... [--markdown] [--json]   # die Vorschau-Adresse jedes Projekts in einer Liste: die neueste fertige Vorschau je Projekt, oder mit --pr 42 dieser Pull Request über alle Projekte (--branch dasselbe für einen Branch; nicht fertige dann mit ihrem Zustand); --all jede fertige Vorschau, nicht nur die neueste; --markdown eine Liste zum Einfügen in einen Pull Request. Die Mac-App kopiert dieselbe Liste aus der Befehlspalette (⌘K, „Vorschau-Links kopieren“). Nur lesend
deploys conflicts [--repo <owner/name>]... [--json]   # deine offenen Pull Requests, die dieselben Dateien ändern (verglichen werden die ersten 100 Dateien, gleiches Repo und gleicher Basis-Branch), mit einer vorgeschlagenen Merge-Reihenfolge: die kleinste zuerst (Zeilen hinzugefügt und gelöscht), dann die älteste. Nur Anzeige und Vorschlag: nichts wird zurückgehalten, gemergt oder rebased. Die Mac-App zeigt es in Einstellungen → Deploy, „Pull Requests, die sich in die Quere kommen“. Nur lesend
deploys overlap [--repo <owner/name>]... [--similar 0.5] [--hours 72] [--notify] [--json]   # Doppelarbeit: deine offenen Pull Requests, Sitzungs-Branches ohne einen (claude/ in den Repos von `deploys sessions`) und die Claude-Code-Sitzungen auf diesem Mac, die eine Datei teilen oder einen ähnlichen Titel haben (Jaccard der Wörter, --similar); --notify meldet jedes neue Paar einmal (Mac, DEPLOYS_NOTIFY_CMD, der Push-Webhook). Die Mac-App zeigt es unter Einstellungen → Claude, „Doppelarbeit“ ([PRS.de.md](PRS.de.md)). Nur lesend
deploys main-check [run|status|prompt <owner/name>] [--repo <owner/name>]... [--force] [--json]   # nach Merges: besteht der neueste origin/main jedes eingerichteten Repos noch die Typprüfung (`./build.sh --typecheck`, sofern die Konfiguration nichts anderes sagt)? Eingerichtet in main-check-config.json im Konfigurationsordner: {"repos": {"owner/name": {"dir": "/pfad/zum/klon", "cmd": "…"}}}. Läuft in einem temporären Worktree, einmal je main-Commit, und wartet, solange `deploys perf status` nicht grün ist (--force übergeht das). Rot: die seit dem letzten grünen main gemergten Pull Requests werden als Verdächtige genannt, eine Benachrichtigung geht raus, und `main-check prompt <owner/name>` liefert den Auftrag für eine Fix-Session. Nur eine Warnung, nie ein Gate: nichts wird zurückgehalten oder zurückgedreht. Ergebnis in main-check.json; auch eine Karte in Einstellungen → Deploy
deploys companion-sync [--json]   # für Repos, die doppelt gebaut werden: die Pull Requests eines Haupt-Repos, die weder einen Gegenstück-Pull-Request (nennt den Haupt-PR als owner/repo#12 oder per Adresse, oder liegt auf einem Branch gleichen Namens) noch einen Abschnitt mit einer bestimmten Überschrift (Vorgabe: Name des Gegenstück-Repos) in der Beschreibung haben. Offene und gemergte werden angesehen. Die Paare stehen in companion-sync.json im Konfigurationsordner: {"pairs": [{"main": "owner/haupt-repo", "companion": "owner/gegenstueck-repo", "section": "Companion"}]}. Nur lesend (gh); auch eine Karte in Einstellungen → Deploy
deploys stale-previews [--days 14] [--project <p>]... [--json]   # Vorschauen, die niemand mehr braucht: ihr Pull Request ist gemergt oder geschlossen (per gh gefragt, wenn das Repo auf GitHub liegt), oder ihr neuester Deploy ist älter als --days und der Pull Request nicht offen. Löscht nichts: aufräumen beim Host. Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Vorschauen zum Aufräumen“. Nur lesend
deploys review-queue [--all] [--no-drafts] [--project <p>]... [--markdown] [--json]   # die offenen Pull Requests der Repos deiner Projekte mit fertiger Vorschau, neueste zuerst, jeweils mit der Adresse jeder Vorschau (offene Pull Requests über gh, 5 Minuten zwischengespeichert; Vorschauen von den Hosts, die welche haben); --all auch die ohne fertige Vorschau, --no-drafts ohne Entwürfe, --markdown eine Liste zum Einfügen. Die Mac-App kopiert sie aus der Befehlspalette (⌘K, „Review-Liste kopieren“). Nur lesend
deploys certs [--days 14] [--json]      # TLS-Zertifikat der Adresse jedes Projekts (auch der Anbieter-Domain); Exit 1, wenn eines innerhalb von N Tagen abläuft. Ein nicht erreichbarer Host ist „unknown“, kein Fehler.
deploys creds [--max-age 90] [--json]   # je Plattform: woher der Schlüssel kommt (Umgebung, Schlüsselbund, Login), ob er geht, wie alt ein Schlüsselbund-Schlüssel ist. Nur lesend; zeigt nie einen Schlüssel.
deploys keys [age] [--json]             # je eingeschalteter Plattform: woher ihr Schlüssel kommt (Umgebung, Schlüsselbund, Login der Plattform, fehlt) und wie alt ein Schlüssel im Schlüsselbund ist; ohne Netz, nie ein Wert (ob er angenommen wird: creds)
deploys keys review [--every 90] [--max-age 90] [--json] [--exit-zero]   # die Zugriffsprüfung: diese Liste, wann und von wem sie zuletzt bestätigt wurde, was sich seitdem geändert hat; Exit 1, wenn eine Prüfung fällig ist (nie bestätigt oder vor --every Tagen) oder ein Schlüssel älter als --max-age ist
deploys keys confirm --yes [--note "..."]   # festhalten, dass die Liste angesehen wurde und stimmt: wer, wann, welche Schlüssel wie alt, in access-review.json (0600, die letzten 50) und als Notiz im Journal. Die iPhone-App hat dieselbe Regel
deploys tips [--all] [--json]           # je Aufruf ein Hinweis auf etwas, das dieser Mac noch nie benutzt hat (aus den Einstellungsdateien und dem Journal); jeder kommt einmal, bevor einer wiederkommt
deploys doctor --text                   # eine Zeile je Prüfung (ok oder das Problem), mit der Lösung; auch die Einstellungsdateien, wie die Erweiterung `lint` sie prüft, und das Alter der neuesten Journal-Sicherung
deploys doctor --fix [--json]           # was bei jedem Problem zu tun ist, als Befehle zum Selbsttippen; zeigt nur an, führt nichts aus und ändert nichts (Sperrdateien, die ein abgestürzter Lauf im Einstellungsordner ließ und die älter als eine Stunde sind, werden mit dem `rm`-Befehl genannt, nie entfernt)
deploys setup [--offline] [--json]      # eine Checkliste für den Anfang in sieben Schritten: Werkzeuge, eine Plattform, Auto-Deploy aus, der Wächter, ein Deploy von Hand und (dir überlassen) ein Deploy-Fenster und ein täglicher Deploy; jeder offene Schritt mit dem Befehl dafür. Nur lesend; Einstellungen → Hilfe zeigt dasselbe
deploys morning [--hours 24] [--json] [--no-notify] [--no-file] [--offline] [--speak]   # über Nacht: was deployt wurde, gescheitert ist, gemergt wurde (deploys prs), an Autofix ging und noch wartet, wer heute Bereitschaft hat, die offenen Ansprüche (claim), der neueste Codex-Bug-Scan (deploys codex) und offene Autofix-PRs, deren Projekt wieder grün ist (deploys autofix-stale); schreibt ~/.config/deploys/morning/<Datum>.txt (die neuesten 30 bleiben) und schickt eine Mitteilung (auch an DEPLOYS_NOTIFY_CMD). Startet nichts
deploys morning schedule on [08:00] | off | status [--json]   # dasselbe jeden Morgen (launchd; aus, bis du es einschaltest)
deploys codex [--only <repo>] [--full] [--dry-run] [--json] [--no-notify]   # OpenAI Codex (codex exec, schreibgeschützte Sandbox) liest die neuen Commits auf dem Standard-Branch jedes Repos von deploys repos und listet Bugs: Schwere, Datei, Zeile, was schiefgeht. Läuft auf einem temporären Worktree; schreibt ~/.config/deploys/codex/<Datum>-<Uhrzeit>.json und schickt eine Mitteilung. Behebt, merged und deployt nichts; Exit 3 ohne Codex
deploys codex last [--json] [--repo <Name>] [--severity high|medium|low]   # der neueste Bug-Scan, jeder Fund nummeriert (n), auf ein Repo oder eine Schwere eingegrenzt (die Nummern bleiben); deploys morning zeigt ihn in einer Zeile
deploys codex fix <n> [--preview]     # Fund <n> des neuesten Scans an Autofix wie ein fehlgeschlagener Build, mit dessen Engine (local: Claude auf diesem Mac; cloud: die Routine; siehe AUTOFIX.de.md): Claude prüft ihn und öffnet einen Fix-PR. Nur GitHub-Repos; Exit 5, wenn die Cloud-Engine keine Routine hat. --preview zeigt den maskierten Text und sendet nichts
deploys codex schedule on [06:00] | off | status [--json]   # der Bug-Scan jeden Tag zu dieser Zeit (launchd; aus, bis du es einschaltest)
deploys overview [--no-prs] [--json]  # je Repo die Funde aller Prüfungen und die Fix-Pull-Requests (nur lesend)
deploys digest [--days 7] [--json] [--no-savings]   # die letzte Woche aus dem Journal: Deploys, Fehler, Rollbacks, aktivster Tag, wer sie gestartet hat, die Freigaben des Teams (freigegeben, von wem, erzwungen, angefragt), Projekte und die Ersparnis aus `ledger` (eine Schätzung; --no-savings lässt sie weg, sie braucht das Netz)
deploys oncall set team-web [--from 2026-12-14]   # wer ab dem Tag Bereitschaft hat; `oncall rota a,b,c [--weeks 8]` je eine Woche ab diesem Montag; `oncall` / `oncall list` [--json]; der Digest nennt die Bereitschaft
deploys oncall swap 2026-12-24 sam       # ein Tag mit jemand anderem, die Rota bleibt (`swap 2026-12-24 --undo`); oncall, list, der Digest und failing nennen es an dem Tag
deploys oncall at 2026-12-24 [--json]    # wer an dem Tag Bereitschaft hat, vergangen oder kommend (ein Tausch zählt)
deploys phone-feed [--refresh|--refresh-all] [--part <name>] [--json] | status [--json]   # was die iPhone-App nicht selbst lesen kann, als ein versioniertes JSON-Dokument, das die Mac-App weitergibt: Deploys heute und fehlgeschlagen, Deploys je Tag über 14 Tage, Build-Minuten und Kosten von 7 Tagen, das Deploy-Fenster (jetzt zu, warum, und wann es als Nächstes auf- oder zugeht), wer Bereitschaft hat, der Beobachtermodus (an, und ob aus DEPLOYS_READONLY, `deploys readonly on` oder der Beobachterliste des Teams); mit --refresh auch Budget (und die Projekt- und Team-Linien, die knapp oder darüber sind), Ersparnis, Domain- und Zertifikatsablauf, die Zahl der Claude-Sessions und wie viele hinzugefügte Zeilen jedes wartenden Projekts wie ein Geheimnis aussehen (nur Zahl und Dateinamen) (zwischen zwei Abrufen gemerkt, null wenn unbekannt; `--part <name>` liest einen Teil neu, `status` sagt, wie alt jeder Teil ist und wie groß der Feed). Nur Zahlen und Daten: kein Schlüssel, kein Env-Wert, kein Commit-Text. DEPLOYS_PHONE_FEED_NOW und DEPLOYS_PHONE_FEED_SELF (Tests)
deploys remote verbs|exec [--dry-run]|fingerprint|pair <Gerät> --name <n> --fingerprint <fp>|devices|unpair <Gerät>|classes [set <Klasse> on|off]|journal [--last N] [--json]   # was die iPhone-App diesen Mac tun lassen darf (docs/REMOTE.de.md): ein signierter Befehl auf stdin wird geprüft (Signatur, Zeit, seq, ID, Klasse, Verb, Argumente, bei live Pin plus Fenster und Geheimnisse) und wird zu einem festen `deploys`-argv; Klassen read, session, ops und panic standardmäßig an, die anderen (live, shell, screen, control, mac, power, files) aus; nie `speed set deploy on` oder `autoship on`, ein freier Befehl nur über die Klasse shell. DEPLOYS_REMOTE_NOW, DEPLOYS_REMOTE_SELF und DEPLOYS_REMOTE_SHELL_TIMEOUT (Tests)
deploys mac apps|open|front|quit <app>|volume|brightness <0-100>|dnd on|off|awake on|off|status|lock|sleep|restart|shutdown --yes   # fixed actions on this Mac, what the iPhone asks for through deploys remote (classes mac, power)
deploys claim shop "schaue mir den Build an" [--for 4h]   # „ich kümmere mich“ um einen Fehlschlag: läuft allein ab (5m bis 24h), `claim --done shop` früher, `claim` listet sie; `outages` zeigt den Vermerk neben einem offenen Ausfall
deploys limit shop 3/h                  # höchstens 3 Produktions-Starts von shop je Stunde (10/d je Tag); darüber braucht ein Start --force "warum" wie bei einer Sperre; `limit` listet sie mit den Starts gerade, `limit shop off` hebt sie auf; `limit '*' 20/d` begrenzt alle Projekte zusammen
deploys settings backup [--keep 14] [--dir <ordner>]   # der Export als datierte Datei in config/backups (0600), nur wenn sich etwas geändert hat; die ältesten über --keep gehen. `settings backups [--json]` listet sie, `settings import <datei>` holt eine zurück, `settings backup schedule on [03:30]|off` einmal am Tag
deploys settings diff <datei> [--json]   # Feld für Feld, was ein Import eines Exports oder einer Sicherung hier ändern würde: ~ geändert, + kommt, - geht (ein Import ersetzt eine ganze Datei); Dateien, die der Export nicht hat, bleiben
deploys digest --by-owner [--days 7] [--json]   # dasselbe je Besitzer aus owners.json: Deploys, Fehler und Projekte, „kein Besitzer“ zuletzt
deploys report [--week | --month | --quarter] [--json | --csv | --md] [--no-savings]   # die letzten 7 (30 oder 90) Tage in einem Bericht: Deploys, Fehler und Quote, Build-Minuten, die langsamsten Builds, die Projekte, der Zeitraum davor und die Ersparnis durch Auto-Deploy aus (eine Schätzung, braucht das Netz; --csv ist eine Zeile je Projekt, --md Markdown für ein Issue oder ein Wiki; liest nur)
deploys owners set shop team-web        # wer sich um ein Projekt kümmert (freier Text; ein Name, platform:name oder ein Präfix wie shop-*); `deploys owners` zeigt jedes gesehene Projekt mit Besitzer, `owners remove <p>`
deploys deputies set team-web sam --until 2027-01-03   # wer ein Besitzer vertritt, solange er weg ist (auch --from); `deploys deputies` zeigt sie, `deputies who <p>` nennt, wen man heute fragt, `deputies remove <owner>`, `deputies prune` entfernt die abgelaufenen
deploys mcp-policy set writes preview        # die Regeldatei des MCP-Servers für jeden Client (writes off|preview|on, projects a,b, max-deploys, max-per-hour); sie engt nur ein, was die Umgebung des Clients erlaubt; `mcp-policy` zeigt sie, `mcp-policy clear [<rule>]`
deploys list --format tsv               # Plattform, Projekt, auto oder manuell, letzter Stand: Tabs, ohne Kopfzeile, für Skripte ohne jq
deploys idle [--days 90] [--json]       # Projekte ohne Deploy seit N Tagen: Kandidaten zum Pausieren (nur lesend)
deploys now                              # in fünf Zeilen: was wartet, was fehlschlägt, Speed-Modus, Platte, nächster Befehl
deploys prompt [--hours 24] [--json] [--format plain|tmux|zsh|starship]     # eine kurze Zeile für den Shell-Prompt (PS1, Starship, tmux): gescheiterte Deploys der letzten 24 h, ein geschlossenes Fenster, Beobachtermodus oder Speed-Modus, der auch deployt; nichts, wenn alles gut ist. `--format tmux` oder `zsh` färbt die Teile (rot: gescheitert, gelb: Fenster geschlossen oder Beobachter), `--format starship` gibt den Ausschnitt für `~/.config/starship.toml` aus. Ohne Netz, darf vor jedem Prompt laufen
deploys cache [ls] [--json]             # was die CLI aufbewahrt, um schneller zu sein (Kopien dessen, was ein Host oder GitHub sagte, das aufbewahrte Completion-Skript): Größe und Alter je Cache; alles wird vom nächsten Aufruf, der es braucht, neu gemacht. Nur lesend
deploys cache clear <name>...|--all [--yes]   # diese Caches entfernen; ohne --yes sagt es nur, was weggehen würde. Ein Name außerhalb der Liste wird abgelehnt; keine Einstellung, kein Schlüssel und kein Journal ist darin
deploys notify-test [--json]            # eine Testnachricht über die Desktop-Mitteilung und `DEPLOYS_NOTIFY_CMD` (die Nachricht auf stdin und in `$DEPLOYS_MESSAGE`), mit Exit-Code und Zeit deines Befehls (höchstens 20 Sekunden); Exit 1, wenn er scheitert oder nicht antwortet. Startet nichts, ändert keine Datei
deploys prs-usage [--days 7]             # Claude-Läufe und Tokens der Konfliktlösung je Repo
deploys changed                         # was auf GitHub gemergt und nicht live ist: Commits und PRs je Projekt
deploys deploy-changed                  # das tägliche Deploy: zeigt die Liste; mit --yes startet es
deploys deploy-changed --when-green --yes  # nur Commits, deren CI bestanden hat (wartet auf laufende Checks)
deploys render deploy mein-dienst --no-cache  # Build ohne den Cache des Anbieters (Render, Netlify, DigitalOcean, Coolify; andere Anbieter lehnen es ab)
deploys deploy mein-projekt             # ein Projekt nach Produktion, auf welcher Plattform auch immer
deploys deploy-changed --skip-failed      # lässt auch einen gescheiterten Build aus, dessen Commit unbekannt ist. Immer: ein Commit, dessen Build scheiterte, wird nicht von selbst noch einmal gebaut (deploy, deploy-changed, Autofix, Autoship; failed-shas.json), ein neuerer Commit (ein Fix) geht trotzdem; --force "warum" baut ihn trotzdem
deploys deploy-changed --between 03:00-05:00 --yes  # außerhalb dieser Ortszeiten startet --yes nichts und endet mit Exit 0
deploys plan [--when-green] [--skip-failed] [--since 1d]  # dieselbe Liste mit Schätzung je Build und Summe (startet nichts); --since: nur was sich in dieser Zeit geändert hat
deploys status                          # was gerade baut und was zuletzt fehlschlug
deploys watch mein-projekt [--timeout 30m]  # dem neuesten Deploy folgen, bis es live oder fehlgeschlagen ist
deploys logs mein-projekt               # das Ende des neuesten Build-Logs, Schlüssel und Tokens immer maskiert
deploys logs mein-projekt 200 --id <deploy>   # das Log dieses Deploys statt des neuesten, 200 Zeilen
deploys outages --open                      # nur die Ausfälle, die noch dauern
deploys list --repo acme/shop             # nur die Projekte, die aus diesem Repository deployen
deploys open mein-projekt --repo            # das Repository, aus dem es deployt (GitHub oder GitLab)
deploys logs mein-projekt 500 --grep error  # nur die Zeilen mit diesem Text (Groß/klein egal; nach dem Maskieren gesucht); Exit 1: keine
deploys open mein-projekt [--dashboard] [--print]   # die Seite oder ihre Seite bei der Plattform; --print schreibt nur die Adresse
deploys ignore mein-projekt             # aus changed / deploy-changed herauslassen
deploys snooze mein-projekt 2d          # für 30m, 6h, 2d (höchstens 30 Tage) aus changed / deploy-changed herauslassen; kommt allein zurück (--undo, --list, --json)
deploys snooze mein-projekt --until 2026-12-14T07:30   # dasselbe bis zu einer festen Ortszeit (nur ein Tag: 00:00)
deploys list                            # jedes Projekt jeder eingeschalteten Plattform
deploys list --platform render --manual   # eingrenzen: eine Plattform; --auto (ein Push baut von selbst) oder --manual
```

`freeze` schreibt nur die `deny`-Liste von `window.json` (`tz` und andere Schlüssel bleiben) und startet nichts; im Beobachter-Modus ist es erlaubt, weil es nur Zeiten sperrt. Eine `window.json`, die nicht lesbar ist, wird nie überschrieben.
`--json` gibt es bei jedem Befehl, der etwas auflistet: `list`, `idle`, `certs`, `creds`, `plan`, `history`, `providers`, `window`, `freeze`, `digest`, `timeline`, `recovery`, `outages`, `quiet-days`, `journal-check`, `failing`, `pairs`, `bursts`, `by-platform`, `after-hours`, `heatmap`, `trend`, `shortcuts`, `handover`, `flaky`, `besttime`, `slo`, `overdue`, `buildtimes`, `slowbuilds`, `when`, `health`, `weeks`, `export --format json`, `streak`, `doctor --fix`, `ignore --list`, `team list`, `scan list` und `autofix list`.

## Sicher deployen ([SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md))

```bash
deploys verify mein-projekt [--path /health] [--no-rollback]   # die Seite fragen; bei 5xx zurückrollen
deploys risk mein-projekt               # grün/gelb/rot für das, was wartet: rot bei Migrationen und zerstörerischem SQL darin (DROP, TRUNCATE, DELETE FROM, eine NOT-NULL-Spalte ohne Default); gelb bei Abhängigkeiten, einem Lockfile ohne geändertes Manifest, Laufzeit, Env-Dateien, Konfiguration, einem neuen CI-Schritt, der selbst deployt (vercel --prod, eine Deploy-Hook-URL), einer API-Beschreibung, die Zeilen verliert, einem Commit, der den Live-Commit zurücknimmt, und einem großen Diff
deploys ci owner/repo [<ref>] [--wait 30m]   # das CI-Urteil eines Commits (ein Projektname statt owner/repo liest dessen Repo)
deploys window                          # ist das Deploy-Fenster (window.json) jetzt offen?
deploys zones --zones Europe/Berlin,America/New_York,Asia/Tokyo   # die Sperrzeiten des Deploy-Fensters der nächsten 7 Tage (--days) je Zeitzone nebeneinander; die Zonen des Teams können in zones.json {"zones":[...]} stehen (--json)
deploys zones --at 18:00 [--date 2026-12-14]   # eine Uhrzeit dieses Rechners in jeder Zone, und ob das Deploy-Fenster dann offen ist (--json)
deploys window test "fri 16:00"         # wäre es dann offen (der nächste Freitag; auch "16:00" heute oder "2026-12-24 16:00") und welche Regel schließt es; Exit 1, wenn zu, --json
deploys window next [--json]              # wann das Fenster das nächste Mal schließt oder öffnet (window.json, innerhalb von 8 Tagen)
deploys freeze                          # die gesperrten Zeiten aus window.json, nummeriert, und ob Deploys jetzt gesperrt sind (auch --json)
deploys freeze add fri 15:00            # freitags ab 15 Uhr sperren (<Tage>: fri, fri,sat, mon-fri, weekend, weekdays, daily; <bis> ist 24:00, wenn es fehlt)
deploys freeze add sat,sun 0 --reason "Wochenende"   # ein Grund steht in der Absage
deploys holidays [<Jahr>] [--country DE|AT|CH|US] [--region <Land>] [--upcoming] [--dates] [--observed] [--json]   # die gesetzlichen Feiertage eines Jahres, hier berechnet (ohne Netz): Deutschland (--region: ein Bundesland, BW … TH), Österreich, Schweiz (die Tage der meisten Kantone), USA (Bundesfeiertage am eigenen Datum, ohne Ersatztag). --upcoming: ab heute (bis ins nächste Jahr); --dates: ein Datum je Zeile. Die iPhone-App nutzt dieselben Regeln
deploys freeze add "$(deploys holidays 2027 --region BY --dates | paste -sd, -)" --reason "Feiertag"   # die Feiertage eines Jahres sperren
deploys schedule skip $(deploys holidays --region BY --upcoming --dates)   # oder den täglichen Deploy an ihnen auslassen
deploys freeze remove 2 | clear         # Regel 2 entfernen (die Nummern zeigt `freeze`), oder alle
deploys deploy mein-projekt --force "hotfix"   # im geschlossenen Fenster; der Grund kommt ins Journal
```

## Wachdienste: `sys-watch`, `stuck-checks`, `notify`

`sys-watch` liest, wie voll der Rechner ist: Platte des Home-Ordners, RAM und Swap, Akku, laufende Container (OrbStack oder Docker) und die größten `node_modules`- und Build-Cache-Ordner unter `~/Documents/Claude` oder je `--root`. Der Status ist `ok`, `warn` oder `crit`. Es schlägt ein Aufräumen als Text vor und löscht, stoppt oder ändert nie selbst etwas. Die Grenzen stehen in `~/.config/deploys/sys-watch.json`.

`stuck-checks` listet `vitest`-, `jest`-, `tsc`-, `eslint`- und `playwright`-Läufe, die länger als das Limit (30 Minuten; `--min N` oder `~/.config/deploys/stuck-checks.json`) laufen und unter einer deiner Claude-Sitzungen gestartet wurden. Prozesse anderer Nutzer und alles, was nicht unter einer Claude-Sitzung hängt, werden nie aufgeführt oder angefasst. Ohne `--yes` listet es nur, Kommandozeilen zeigt es nie (sie können ein Token enthalten). Mit `--yes` beendet es die gelisteten Läufe (TERM, nach 5 Sekunden KILL); `--pid N` beendet einen.

`notify` sendet nur Hinweise: Mac-Mitteilung (`DEPLOYS_NOTIFY=0` schaltet sie ab), `DEPLOYS_NOTIFY_CMD` und ein Push-Webhook (`DEPLOYS_NOTIFY_URL` oder erste Zeile von `~/.config/deploys/notify-webhook`, `chmod 600`, nur https). Die URL geht über die Standardeingabe an `curl`, steht also auf keiner Kommandozeile und wird nie ausgegeben oder protokolliert. `notify check` meldet je einmal einen roten Build, ein abgemeldetes Claude-Konto und eine wartende Sitzung. Zum Planen: [examples/scheduled/](../examples/scheduled/README.de.md).

## Plattformen

Vercel und Render sind standardmäßig an; Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean App Platform, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Deno Deploy, Koyeb, Northflank und Deploy-Hooks sind aus, bis `deploys providers enable <p>` sie einschaltet ([PROVIDERS.de.md](PROVIDERS.de.md), und je eine Seite in [providers/](providers/), englisch).

```bash
deploys providers [--json]              # jede Plattform: an oder aus, eingerichtet oder nicht
deploys providers enable netlify        # an; nennt den nächsten Schritt, wenn sie noch nicht eingerichtet ist
deploys <p> list                        # ihre Projekte
deploys <p> autodeploy-off <name>|--all # Pushes bauen nicht mehr
deploys <p> autodeploy-on <name>        # wieder an
deploys <p> deploy <name> [--preview]   # ein Deploy starten
deploys <p> rollback <name>
deploys <p> set-key                     # Schlüssel im Schlüsselbund speichern (liest stdin)
```

Eigene Befehle der Plattformen, zum Beispiel:

```bash
deploys vercel map mein-projekt ich/mein-repo main   # woraus ein Projekt deployt (--no-check: offline)
deploys vercel team [<id>]              # das Vercel-Team anzeigen oder setzen (bei Vercel geprüft)
deploys render status mein-dienst <deploy-id>
deploys render restart mein-dienst [--yes]  # den laufenden Dienst neu starten, ohne Build; `resume` einen pausierten fortsetzen, `run-cron <cron job>` einen Lauf jetzt; ohne --yes sagt jeder nur, was er täte
deploys cloudflare selftest <projekt> --yes     # ein echter Build: klappt das Deployen mit abgeschalteten Push-Builds?
deploys cloudflare account [<id>]
deploys coolify set-url https://coolify.example.com [--allow-http]
deploys netlify autodeploy-off meine-seite [--rule-added]
deploys hook add <name> <url> [--header 'Authorization: Bearer $TOKEN'] | remove <name> | list   # add und list nennen jede Variable, die die Header eines Hooks senden, und an welchen Host; $DEPLOYS_*-Einstellungen werden nie gesendet
```

## Team ([TEAM.de.md](TEAM.de.md))

```bash
deploys config [--json] [--refresh]     # die gültige Konfiguration und woher jeder Wert kommt
deploys team add|remove owner/repo | list | refresh | journal | ask <project>
deploys team ack <at|last> "Schlüssel getauscht, PR 42"   # ein Nachbereitungs-Vermerk zu einem erzwungenen Deploy (Break-Glass) im Team-Journal; <at> aus team journal --json
deploys changes <projekt> [--days 90] [--json]   # der Change-Verlauf eines Projekts, neueste zuerst: Deploys, Rollbacks, Freigaben, --force, Abweisungen, Notizen, iPhone-Einträge, mit dem Hash der Regeln von jetzt
deploys hygiene [--online] [--min-score <n>] [--json]   # eine Punktzahl für das, was Aufräumen braucht: Projekte (kein Deploy, kein Besitzer, keine Freigaberegel, fehlschlagend), fällige Schlüssel, mit --online ungeschützte Branches und veraltete Previews (Pull Request gemergt oder geschlossen, oder 30 Tage unberührt); Exit 1 unter --min-score. Liest nur
deploys freeze ics > freezes.ics            # die gesperrten Zeiten aus window.json und die gemeinsamen Freezes und quietDays aus deploy-center.json als Kalender (Wochenregeln wiederholen sich); liest nur
deploys compliance [--days 90] [--json] [--exit-zero]   # wie die Deploy-Kontrollen stehen: Freigaben nötig und mit Ablauf, Freeze oder Fenster, Journal-Kette und Kopie, wer jede Zeile auslöste, --force-Deploys, Produktions-Deploys ohne Freigabe in der Nähe; je mit SOC-2-/ISO-27001-Kontrolle; Exit 1, wenn eine fehlschlägt. Eine Hilfe fürs Audit, keine Zertifizierung
deploys compliance evidence --dir <neuer Ordner> [--days 90] [--sample 10] [--seed <n>]   # ein Ordner für Prüfer: Journal als CSV, Kettenprüfung, Team-Journal (maskiert), die geltenden Regeln, die Prüfung als JSON, eine wiederholbare Stichprobe von Produktions-Deploys mit Freigaben, README.txt mit SHA-256 jeder Datei
deploys project-hygiene [--days 90] [--failing-days 7] [--min-score <n>] [--json]   # die Projekte des letzten Jahres, die Aufräumen brauchen: seit --days kein Deploy (Aufräumkandidat), kein Besitzer in owners.json, in der Team-Konfiguration ohne Freigaberegel, der neueste Deploy schlug vor mehr als --failing-days fehl; eine Punktzahl (Anteil aufgeräumter Projekte). Aus Journal, owners.json und der zwischengespeicherten Team-Konfiguration, ohne Netz. --min-score: darunter Exit 1. Liest nur
deploys readonly [on|off]               # Beobachter-Modus: jeder ändernde Befehl wird abgelehnt (auch DEPLOYS_READONLY=1; readonly --json: {readonly, from})
deploys journal verify | export [--since D] [--project p] | report [--month YYYY-MM]   # siehe JOURNAL.de.md
deploys audit verify <Datei> [--json]   # die Hash-Kette eines Journals oder eines iPhone-Audit-Logs (das Handy schreibt das Journal-Format); Exit 1 bei einer Lücke
deploys audit import <Datei>            # ein iPhone-Audit-Log in <config>/audit aufbewahren (0700/0600): nur wenn die Kette hält und kein Text wie ein Schlüssel aussieht; ein schon bekanntes Log kommt nicht doppelt, eine längere Kopie ersetzt die kürzere
deploys audit list [--days 30 | --since <Datum>] [--until <Datum>] [--by <Login>] [--project <p>] [--action deploy,rollback] [--source mac|iphone|team] [--json|--csv|--ecs]   # wer was getan hat, aus Journal, Team-Journal (Freigaben, --force) und importierten iPhone-Logs, älteste zuerst; --csv entschärft Formeln, --ecs ist eine JSON-Zeile je Eintrag mit Feldnamen des Elastic Common Schema für ein SIEM. `audit imports` listet die importierten Logs
deploys audit summary [--month YYYY-MM] [--json]   # der Monat: Einträge je Aktion und Quelle, Abweisungen, --force-Deploys, wie viele Personen
deploys audit gaps [--days 30 | --since <Datum>] [--until <Datum>] [--project <p>] [--json] [--exit-zero]   # Produktions-Deploys von Projekten, die Freigaben brauchen, ohne Freigabe 15 min davor bis 5 min danach im Team-Journal (ein --force steht getrennt, mit Begründung); Exit 1 bei einer Lücke
deploys audit approvals [--days 90] [--names] [--json|--csv]   # Freigaben aus dem Team-Journal: je Projekt wie viele und die Wartezeit im Median und die längste (vom ersten „Waiting for approval“ eines Commits bis zur Freigabe), wie viele jede Person gab (nummeriert, außer mit --names); --csv listet jede Freigabe
deploys audit export --from <datum> --to <datum> [--project <p>]   # die Audit-Liste als CSV für Prüfer, nach drei #-Zeilen mit Zeitraum, Anzahl und wie man die Ketten prüft
deploys journal-tail [--project shop] [--result failed] [--lines 20] [--no-follow]   # das Journal live mitlesen wie tail -f: eine farbige Zeile je Eintrag (Zeit, Ergebnis, Plattform/Projekt, Detail), gefiltert; für einen zweiten Bildschirm. Liest nur
deploys journal backup [--keep 30]      # eine geprüfte Kopie des Journals in config/backups (0600); eine gebrochene Kette wird trotzdem kopiert, „-broken“ genannt und gemeldet (Exit 1)
deploys journal restore latest [--yes]  # eine Kopie zurück an ihren Platz: ohne --yes nur, was sich ändern würde; mit --yes wird das Journal vorher gesichert
```

PR-Pflege (`deploys prs`): deine offenen Pull Requests in jedem Repo, Konflikte lösen und grüne mergen. Beide Teile sind aus, bis du sie einschaltest; siehe [PRS.de.md](PRS.de.md):

```bash
deploys prs [--json]                     # deine offenen Pull Requests und was jeden aufhält
deploys prs run --dry-run                # was ein Durchgang täte, ohne etwas anzufassen
deploys prs set autoResolve on|off       # Konflikte lösen (standardmäßig aus)
deploys prs set autoMerge on|off         # grüne Pull Requests mergen (standardmäßig aus)
deploys prs run --yes                    # ein Durchgang jetzt
deploys prs schedule on|off              # ein Durchgang alle 5 Minuten (launchd); der erste meldet nur, was er täte
deploys prs allow|deny <owner/repo>      # nur diese Repos bzw. nie diese
deploys prs drop-check <owner/repo> <branch> <check> --yes   # einen Pflicht-Check, der nie läuft, aus dem Branch-Schutz nehmen (nur von Hand)
deploys prs claude accounts|add|use|login|remove <name>   # gespeicherte Claude-Konten für die Konfliktlösung
```

Speed-Modus (`deploys speed`), für einen Rückstau vieler PRs. Er ist aus, bis du ihn einschaltest; siehe [PRS.de.md](PRS.de.md):

```bash
deploys speed on|off|status [--json]    # PR-Runden ohne Pause, parallel; aus, bis du ihn einschaltest
deploys speed set deploy on|off         # nach einer Runde, die etwas gemergt hat: die geänderten Projekte deployen (Standard: aus)
deploys speed set autofix on|off        # fehlgeschlagene Builds danach an Autofix geben (Standard: an, während der Modus läuft)
```

Im Beobachter-Modus bleiben alle lesenden Befehle erlaubt (`changed`, `status`, `diff`, `waiting`, `preview`, `rollback --dry-run` …); was bei Vercel, Render oder GitHub etwas ändert (`deploy`, `deploy-changed --yes`, `rollback`, `cancel`, `verify` ohne `--no-rollback`, Autofix, Scan …), wird vor dem Start mit einer Meldung abgelehnt. Die eigenen Einstellungen dieses Macs (`ignore`, Schlüssel, Team-Repos, `readonly`) bleiben erlaubt, ebenso `freeze add`, weil es nur Zeiten sperrt; `freeze clear`, `unlock` und `limit <p> off` öffnen etwas und werden abgelehnt.

## Mehr

```bash
deploys explain mein-projekt            # warum ein Projekt (nicht) als geändert zählt
deploys diff mein-projekt               # Commits und Dateien zwischen live und Branch, dazu der Vergleichslink auf GitHub
deploys waiting [--out waiting.md]      # alles, was gemergt und nicht live ist, als ein Markdown-Bericht zum Einfügen: Commits, Risiko und Pull Requests je Projekt, das riskanteste zuerst
deploys cab [--markdown] [--json]       # was auf den Deploy wartet, sortiert wie ein Change Advisory Board es liest (ITIL): Notfall (ein Titel sagt hotfix, emergency, urgent, incident, SEV-1/2, P0), normal (Risiko unbekannt, Migrationen, Konfiguration, Umgebungsdateien, Laufzeit, Workflows, API-Beschreibungen, ein Revert, ein großer Diff oder mehr als 50 Dateien), Standard (der Rest: geringes Risiko oder nur Abhängigkeiten); je mit den Freigaben, die die Team-Konfiguration verlangt. --markdown: zum Einfügen (fremde Titel entschärft). Die iPhone-App nutzt dieselben Regeln. Liest nur
deploys preview mein-projekt [--json]   # was ein Produktions-Deploy tun würde: Commits, Dateien, Risiko, Regel, Deploy-Fenster, Budget, deine Checkliste, Urteil; startet nichts
deploys shipped [mein-projekt] [--days 7]   # die Pull Requests, die jeder Deploy live gebracht hat (deploy und deploy-changed schreiben sie ins Journal; nur lesend)
deploys is-live <commit>|'#<pr>' [--repo <owner/name>] [--project <p>]... [--exit-zero] [--json]   # ist dieser Commit (oder der Merge-Commit von Pull Request #42) schon live: je Projekt, dessen Repo ihn enthält, sagt GitHubs Vergleich mit dem Live-Commit live oder noch nicht; ein live gegangener nennt den ersten Deploy nach dem Commit aus dem Journal („live since“), ein wartender nennt `deploys deploy`. Ein Pull Request braucht ein Repo (--repo, --project oder Projekte mit einem gemeinsamen). Exit 1, solange einer wartet (--exit-zero: 0). In der Mac-App: Commit oder #42 in die Befehlspalette tippen, „Ist … schon live?“. Nur lesend
deploys backup-check supabase|render <id> [--max-age <Stunden>] [--json]   # wie alt ist das neueste Datenbank-Backup (grün, gelb, rot; Exit 1, wenn nicht grün)
deploys price-radar [--days 30] [--json]   # hat der Anbieter die Preise geändert? abgerechneter Preis je Build-Minute gegen den von dir gesetzten (Exit 1: weicht ab)
deploys pr-lead '#<n>'|<owner/name>#<n> [--repo <owner/name>] [--markdown] [--json]   # der Weg eines Pull Requests: wann er geöffnet und gemergt wurde (gh) und je Projekt seines Repos, wann der Deploy live ging, der ihn mitnahm (die Startzeilen im Journal, die ihn nennen, `deploys shipped`), mit den Wartezeiten dazwischen. Ein Projekt, dessen Journal ihn in keinem live gegangenen Deploy nennt, ist „not live yet (by the journal)“. In der Mac-App: #42 in die Befehlspalette tippen, „Den Weg von … kopieren“. Nur lesend
deploys env-diff mein-projekt [--json]  # Variablen-NAMEN, die es in Produktion, aber nicht in der Vorschau gibt, und umgekehrt (Vercel; nie Werte); Exit 1, wenn sie sich unterscheiden
deploys env-diff warn on|off|status     # aus, bis du es einschaltest: preview und plan nennen vor einem Deploy jedes Projekt, dessen Namen sich unterscheiden; nie ein Wert, nie ein Stopp
deploys env-age [<projekt>...] [--days 180] [--all] [--json]   # Umgebungsvariablen-NAMEN, die seit --days (180) Tagen oder länger nicht geändert wurden, je Projekt, älteste zuerst, von den Hosts, die sagen, wann eine Variable zuletzt geändert wurde (Vercel); Variablen, die der Host selbst setzt, fehlen; --all listet jede Variable mit ihrem Alter. Produktionsvariablen, die nach dem Live-Deploy geändert wurden, werden auch genannt (sie brauchen einen Deploy, um die Seite zu erreichen). Eine Erinnerung, Schlüssel zu erneuern; Werte werden nie gelesen. Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Schlüssel zum Erneuern“. Nur lesend
deploys traffic <projekt>   # Seitenaufrufe seit dem Live-Deploy und in der gleich langen Zeit davor (Vercel Web Analytics, vercel metrics); nur lesend
deploys attack-mode <projekt> on [--hours <n>]|off [--yes] | status [--json]   # Vercels Attack Challenge Mode für einige Stunden (Standard 1; Besucher bekommen eine Challenge-Seite) oder aus; fragt vorher
deploys ci-rerun <projekt> [--yes]   # die fehlgeschlagenen Jobs des neuesten gescheiterten GitHub-Actions-Laufs auf dem Branch des Projekts neu starten (gh run rerun --failed); fragt vorher
deploys render-scale <dienst> <instanzen> [--yes]   # wie viele Instanzen ein Render-Dienst laufen lässt (je Instanz berechnet; ohne Wirkung, solange Autoscaling an ist); fragt vorher
deploys render-job <dienst> "<befehl>" [--yes]   # einen einmaligen Job auf einem Render-Dienst starten (Render berechnet ihn); fragt vorher
deploys crons [<projekt>...] [--json]   # die Vercel-Cron-Jobs deiner Projekte (Pfad, Zeitplan, abgeschaltet oder nicht); nur lesend, abgeschaltet werden sie bei Vercel
deploys comments <projekt> [--branch <name>]   # die offenen Vercel-Vorschaukommentare eines Projekts (vercel comments), zum Lesen vor dem Ausliefern; nur lesend
deploys retention [<projekt>...] [--json]   # wie lange Vercel die Deployments jedes Projekts aufhebt, je Art (Retention-Einstellungen); nur lesend, geändert wird bei Vercel
deploys purge <projekt> [--type cdn|data] [--yes]   # CDN- und Data-Cache eines Vercel-Projekts ohne Deploy leeren (vercel cache purge); fragt vorher
deploys maintenance <dienst> [on|off] [--url <seite>] [--yes]   # Renders Wartungsmodus eines Web-Dienstes: zeigt ihn oder schaltet ihn (fragt vorher; --url: eigene Seite)
deploys vercel-budget [<projekt>] [--set <dollar>] [--yes]   # Budget und Ausgaben aus Vercels Spend Management, Team oder Projekt (vercel billing budgets); --set ändert nur den Betrag und fragt vorher (--yes ohne Terminal)
deploys env-check mein-projekt [--json] # Namen, die der wartende Code liest (process.env.X, os.environ …) und die Produktion nicht hat; nur Namen, Exit 1 als Tor, 3 wenn nicht jede Datei durchsucht werden konnte (Vercel)
deploys forecast [--warn 80] [--json]   # die Build-Kosten des Monats bis jetzt und wo sie enden (Schätzung) gegen `budget`; Exit 1 darüber
deploys codex [--only <repo>] [--full] [--dry-run] [--json]   # OpenAI Codex liest die neuen Commits der Repos aus deploys repos (beim ersten Mal den ganzen Stand) und listet Fehler; codex last zeigt den letzten Lauf, codex schedule on [06:00]|off plant ihn täglich. Behebt, mergt und deployt nichts
deploys cost-centers [--by cost|deploys] [--days 30] [--json|--csv] | set <projekt> <kostenstelle> | remove <projekt> | list   # Vercels Build-Kosten je Kostenstelle (cost-centers.json: ein genauer Name oder ein Präfix mit *), mit dem Anteil jeder Kostenstelle in Prozent; --by deploys teilt stattdessen nach den Deploys im Journal (Render, ohne Preis). Eine Zelle, die mit = + - @ beginnt, wird in der CSV entschärft
deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--json]   # die Build-Minuten hinter jedem Pull Request, die teuersten zuerst: ein Start, der seine Pull Requests im Journal nennt (`deploys shipped`), verteilt seine Build-Sekunden (auch fehlgeschlagene) gleich auf sie, bepreist mit deinem Preis einer Build-Minute (`deploys price`, DEPLOYS_<P>_USD_PER_MIN), wo einer gesetzt ist; die Summe, der Wert je Pull Request und die Builds ohne. Die Mac-App zeigt die fünf teuersten im Kosten-Fenster. Nur lesend
deploys claude-report [--yesterday] [--json] [--push] [--offline]   # ein Tag Claude Code: Tokens und geschätzte Kosten je Modell, die von den Sitzungen verlinkten Pull Requests und wie viele gemergt sind (gh; nicht mit --offline), fehlgeschlagene Builds, wie lange Sitzungen auf dich gewartet haben, und die 3 größten Verschwender mit Hinweisen; --push schickt die Zeile über deploys notify. Auch in deploys morning (gestern) und deploys digest. Nur lesend ([CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md))
deploys claude-quality [--days 30] [--repo <owner/name>]... [--prs] [--json]   # die Pull Requests von Claude-Code-Sitzungen (claude/-Branches in den Repos von `deploys sessions`) nach Modell (die Co-Authored-By-Zeile) und Art der Aufgabe (aus dem Titel): gemergt, roter Build nach dem Merge, zurückgedreht, Autofix nötig, Nachbesserungen ([CLAUDE-CODE.de.md](CLAUDE-CODE.de.md)). Nur lesend
deploys claude-usage [--today|--days 7] [--project <p>] [--session <id>] [--top 10] [--json]   # die Tokens (Eingabe, Ausgabe, Cache schreiben und lesen) der Claude-Code-Sitzungen auf diesem Mac je Modell, Projekt, Tag und Sitzung aus ihren Verläufen, mit Schätzung zu API-Listenpreisen (eigene Preise: claude-prices.json). Die Mac-App zeigt auf Wunsch die Tagessumme in der Menüleiste. Nur lesend, kein Nachrichtentext ([CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md))
deploys model-check [--days 1] [--all] [--json] | rule [--json]   # die Claude-Code-Sitzungen, deren Modell nach deiner Regel nicht zur Aufgabe passt (Haiku für Kleinkram, Sonnet für normale Umsetzung, Opus für Architektur und schwere oder wiederholte Fehler): Opus zum Nachschlagen, Haiku, das viele Dateien ändert. Nach Wörtern der ersten Nachricht, geänderten Dateien, Antworten und fehlgeschlagenen Tool-Aufrufen; die Regel in model-rule.json. Nur ein Hinweis mit Vorschlag: Nichts wird umgestellt ([CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md))
deploys long-sessions [--days 2] [--all] [--json] | limits [--json]   # Claude-Code-Sitzungen, die zu lang wurden (Kontext, Tokens, Antworten, Nachrichten, Komprimierungen) oder mehrere Aufgaben haben (Branches, Pull Requests, lange Nachricht nach einer Pause), mit dem Hinweis „archivieren, neu starten“; Grenzen in long-sessions.json. Nur ein Hinweis
deploys fail-cost [--days 30] [--project <p>] [--top 10] [--json]   # die Build-Minuten und Kosten der fehlgeschlagenen Builds je Projekt, die meisten zuerst, und ihr Anteil an allen Build-Minuten (aus dem Journal; bepreist mit `deploys price` oder DEPLOYS_<P>_USD_PER_MIN, wo einer gesetzt ist; nur lesend)
deploys pr-size [--days 30] [--project <p>] [--top 5] [--json]   # die Pull Requests aus den Builds im Journal, nach Größe (Zeilen hinzugefügt und gelöscht, von GitHub; S unter 50, M unter 400, L unter 1000, XL darüber), mit dem Anteil fehlgeschlagener Builds je Größe; die mittlere Größe je Repo und die größten. Größen gemergter PRs bleiben in pr-size-cache.json. Auch eine Karte im Kosten-Fenster der Mac-App. Nur lesend
deploys domains [--warn 30] [--json]    # eigene Domains und Plattform-Adressen mit den Tagen, die ihr TLS-Zertifikat noch hat; Exit 1 innerhalb von --warn
deploys domains-expiry [--warn 30] [--exit-zero] [--json]   # wann die Registrierung jeder eigenen Domain ausläuft, früheste zuerst: der registrierte Name (shop.example.com → example.com) wird einmal per RDAP nachgeschlagen (rdap.org, nur der Domainname geht hinaus; Antworten einen Tag in rdap-cache.json). Exit 1, wenn eine binnen --warn Tagen ausläuft oder abgelaufen ist (--exit-zero: trotzdem 0); ein Name ohne RDAP-Antwort ist „unknown“. Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Domain-Registrierungen“. Nur lesend
deploys dns-check [--exit-zero] [--json]   # ob der DNS-Eintrag jeder eigenen Domain auf den Host ihres Projekts zeigt: der CNAME (sonst die A-Einträge) vom eigenen Resolver des Macs (dig, sonst host) gegen die Domains und veröffentlichten Adressen jedes Hosts. „elsewhere“, wenn er einen anderen Host nennt (ein halber Umzug), „none“, wenn nichts antwortet, „unknown“ bei einem Proxy oder einer unbekannten Adresse. Probleme zuerst; Exit 1 bei elsewhere oder none (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen, „Seiten-Checks“. Nur lesend
deploys seo-check [<project>...] [--exit-zero] [--json]   # ob eine Produktionsseite versehentlich vor Suchmaschinen versteckt ist: Startseite (eigene Domain, sonst URL) und /robots.txt per curl; gemeldet werden noindex im X-Robots-Tag-Header oder im robots-Meta-Tag und eine robots.txt, die allen Crawlern alles verbietet (die Staging-Einstellung, die in Produktion gelandet ist). Außerdem notiert: keine robots.txt, keine Sitemap darin. Vorschauen werden nicht geprüft. Versteckte zuerst; Exit 1 bei einer versteckten Seite (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen, „Seiten-Checks“. Nur lesend
deploys health-paths [<project>...] [--path /x]... [--save] [--json]   # welche Health-Endpunkte jede Produktionsseite beantwortet: /health, /healthz, /api/health, /api/healthz, /status, /_health, /ping, /up und jeder --path, je ein GET; einer zählt, wenn er mit 2xx und einem kleinen Inhalt antwortet, der keine HTML-Seite ist (eine Single-Page-App beantwortet jeden Pfad). Fragt außerdem 3 Adressen der Sitemap ab (pages in --json). Schlägt den ersten als Adresse für verify und Uptime-Checks vor; --save merkt ihn je Projekt in health-paths.json, und `deploys verify` ohne --path fragt ihn. Sonst nur lesend
deploys autofix-stale [<project>...] [--json]   # offene Autofix-Pull-Requests, deren Projekt wieder grün ist: ein späteres Deploy ist fertig, jemand anderes hat es behoben. Je mit dem gh-Befehl, der ihn schließt; hier wird nichts geschlossen. Nur lesend
deploys follow [--since 15m] [--timeout 30m] [--json]   # was laut Journal in den letzten --since gestartet wurde (der neueste Start je Projekt), jedes verfolgt, bis es live oder gescheitert ist, alle zugleich; eine Zeile als Summe („8 live, 1 failed“). Exit 1, wenn eines scheiterte oder abgebrochen wurde. Nach einem Stapel: deploys deploy-changed --yes && deploys follow. Schaut nur zu
deploys provider-check [<provider>...] [--json]   # jeder eingeschaltete Anbieter gegen seinen Vertrag (docs/PROVIDERS.md) mit deinem Konto geprüft: eine JSON-Liste, jeder Schlüssel da, eine bekannte phase, eine latestId zu jeder phase, lastAt in Sekunden, repo als owner/name. Exit 1 bei einem Problem. Nur lesend
deploys headers-check [<project>...] [--exit-zero] [--json]   # die Sicherheits-Header jeder Produktionsseite (eigene Domain, sonst URL; curl, HEAD sonst GET, die letzte Antwort nach Weiterleitungen): Strict-Transport-Security mit max-age ab 180 Tagen, Content-Security-Policy, X-Content-Type-Options: nosniff, Einbettungsschutz (X-Frame-Options oder CSP frame-ancestors), Referrer-Policy, Permissions-Policy; Note A (alle sechs) bis F. Außerdem notiert: ein Server- oder X-Powered-By-Header mit Versionsnummer. Schlechteste zuerst; Exit 1, wenn eine Seite weder HSTS noch Einbettungsschutz hat (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen, „Seiten-Checks“. Nur lesend
deploys redirect-check [<project>...] [--exit-zero] [--json]   # ob http:// und der www/Apex-Zwilling jeder eigenen Domain zu einer https-Adresse führen: curl folgt http:// und https:// der Domain und ihres Zwillings (www.example.com zu example.com und umgekehrt); „no https redirect“, wenn http:// auf http bleibt, „split“, wenn der Zwilling woanders landet. Ein Zwilling ohne DNS ist in Ordnung. Probleme zuerst; Exit 1 bei einem (--exit-zero: trotzdem 0). Die Mac-App führt es zusammen mit dns-check, seo-check und headers-check unter Einstellungen → Plattformen, „Seiten-Checks“, aus. Nur lesend
deploys site-check [<project>...] [--exit-zero] [--json]   # dns-check, seo-check, headers-check, redirect-check, mixed-content, cookie-check, cache-check, compress-check, meta-check, tls-check, notfound-check, security-txt, image-check, sitemap-check und access-check nebeneinander, je eine Zeile mit dem, was einen Blick braucht (--json: das JSON jedes Checks, null für einen, der nicht lief, und die Probleme zusammengezählt). Exit 1, wenn einer ein Problem fand (--exit-zero: trotzdem 0). Dasselbe wie die Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys page-weight [<project>...] [--no-save] [--json]   # wie viele Bytes die Startseite jeder Produktionsseite ausliefert: die Seite und die Skripte und Stylesheets derselben Seite, die sie nennt (höchstens 40), so wie gesendet (komprimiert, wo der Server komprimiert), je Art. Jeder Lauf bleibt in page-weight.json (die letzten 60 je Projekt, mit dem Live-Commit aus dem Journal), so sagt der nächste, wie viel seit dem letzten und seit dem ersten Lauf dazukam; --no-save lässt den Verlauf in Ruhe. Größte zuerst. Die Befehlspalette misst und nennt den größten Zuwachs. Nur lesend
deploys link-check [<project>...] [--max 60] [--external] [--markdown] [--exit-zero] [--json]   # kaputte Links auf den Produktionsseiten: die Links der Startseite und die Adressen in /sitemap.xml (nur dieselbe Seite, mit --external auch andere), bis zu --max je Seite, einzeln per curl gefragt (HEAD, sonst GET). Kaputt: jedes 4xx oder 5xx oder keine Antwort; 401, 403 und 429 gelten als hinter Login oder Limit. Die meisten kaputten zuerst; Exit 1 bei einem kaputten Link (--exit-zero: trotzdem 0). Die Befehlspalette kopiert die kaputten als Markdown. Nur lesend
deploys mixed-content [<project>...] [--exit-zero] [--json]   # http://-Ressourcen auf den https-Produktionsseiten: die Startseite wird nach Skripten, Stylesheets, Frames, Bildern und Medien durchsucht, die über einfaches http:// laden. Browser blockieren Skripte, Styles und Frames („blocked“) und warnen bei Bildern und Medien („warned“); normale Links bleiben außen vor. Die meisten zuerst; Exit 1 bei einem blockierten (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys cookie-check [<project>...] [--exit-zero] [--json]   # die Cookies, die die Produktions-Startseiten setzen (Weiterleitungen eingeschlossen): Secure, HttpOnly und SameSite von jedem. Schwach: kein Secure auf einer https-Seite oder ein Sitzungs-Cookie (session, sid, auth, token, jwt, login im Namen) ohne HttpOnly; fehlendes SameSite und HttpOnly bei anderen Cookies sind Hinweise. Nur Namen werden behalten, nie ein Wert. Die meisten schwachen zuerst; Exit 1 bei einem schwachen Cookie (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys legal-check [<project>...] [--exit-zero] [--json]   # Impressum und Datenschutzseite der Produktions-Seiten und die Tracker der Startseite (Exit 1: eine Seite fehlt)
deploys unused-subs [--days 30] [--json]   # bezahlte Dienste (deploys subs), deren gleichnamiges Projekt seit 30 Tagen nichts ausgeliefert hat, mit den Monatskosten
deploys quota-pace <name>=<used>/<limit>... [--warn <percent>] [--exit-zero] [--json]   # Prozent verbraucht und Hochrechnung bis Monatsende für genannte Kontingente (Bandbreite, Aufrufe, Bilder); Exit 1 bei warn oder over
deploys i18n-check <folder>... [--base <lang>] [--exit-zero] [--json]   # Übersetzungsschlüssel, die eine Sprache hat und eine andere nicht, aus den Sprachdateien eines Ordners (Exit 1: ein Schlüssel fehlt)
deploys cache-check [<project>...] [--exit-zero] [--json]   # Cache-Control jeder Produktions-Startseite und bis zu sechs ihrer Skripte und Stylesheets derselben Seite: erreicht ein Deploy die Browser sofort? Ein Problem: HTML länger als fünf Minuten ohne Revalidierung gehalten oder eine Datei ohne Inhalts-Hash im Namen einen Tag oder länger gehalten. Hinweise: HTML ohne Cache-Control, eine gehashte Datei kürzer als einen Tag gehalten. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys compress-check [<project>...] [--exit-zero] [--json]   # brotli oder gzip auf jeder Produktions-Startseite und bis zu sechs ihrer Skripte und Stylesheets derselben Seite (dieselben wie bei cache-check). Ein Problem: eine Textdatei über 1 KB unkomprimiert gesendet. Ein Hinweis: gzip, wo brotli kleiner wäre. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys meta-check [<project>...] [--exit-zero] [--json]   # der <head> jeder Produktions-Startseite: Titel, Viewport, <html lang>, Beschreibung, der Canonical-Link und die Open-Graph-Tags, die Link-Vorschauen nutzen. Ein Problem: kein Titel, kein Viewport, ein Canonical-Link auf einen anderen Host (oft die Adresse der Plattform oder Staging) oder ein og:image, das nicht lädt. Hinweise: keine Beschreibung, kein lang, og:title oder og:image. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys tls-check [<project>...] [--exit-zero] [--json]   # welche TLS- und HTTP-Versionen jede Produktionsadresse spricht: HTTP/2 oder HTTP/1.1, HTTP/3 per Alt-Svc angeboten, TLS 1.3, und ob TLS 1.0 oder 1.1 noch angenommen wird (ein Problem; nur eine Antwort zählt). Hinweise: kein TLS 1.3, nur HTTP/1.1. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys notfound-check [<project>...] [--exit-zero] [--json]   # was ein ausgedachter Pfad auf jeder Produktionsadresse antwortet, Weiterleitungen gefolgt. Ein Problem: 200 (ein Soft-404: Suchmaschinen nehmen die Fehlerseite auf, Monitore sehen nichts; häufig bei Single-Page-Apps) oder ein Serverfehler. Hinweise: eine Weiterleitung vor der Antwort, eine 404-Seite ohne Link zurück. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys security-txt [<project>...] [--exit-zero] [--json]   # /.well-known/security.txt (RFC 9116) auf jeder Produktionsadresse: wie Forschende eine Lücke melden. Eine HTML-Antwort zählt als keine Datei. Probleme: kein Contact-Feld, kein Expires-Feld, Expires-Datum vorbei. Hinweise: keine Datei, Expires in weniger als 30 Tagen oder mehr als ein Jahr voraus. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys image-check [<project>...] [--exit-zero] [--json]   # die <img>-Tags jeder Produktions-Startseite (die ersten 20 mit src), jedes Bild einmal geladen. Probleme: kein alt-Attribut (alt="" für ein schmückendes ist in Ordnung), ein Bild, das nicht lädt, über 500 KB. Hinweise: keine width und height (die Seite springt beim Laden), ein JPEG oder PNG über 100 KB. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys sitemap-check [<project>...] [--exit-zero] [--json]   # jede Produktions-Sitemap, gefunden über robots.txt oder unter /sitemap.xml (ein Index: seine erste Sitemap): ihre Adressen gezählt und die ersten zehn abgefragt, ohne Weiterleitungen zu folgen. Probleme: eine in robots.txt genannte Sitemap, die nicht als XML lädt, Adressen auf einem anderen Host, Adressen mit 404 oder 5xx. Hinweise: keine Sitemap, Adressen, die weiterleiten, kein lastmod, das neueste lastmod älter als 180 Tage. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys access-check [<project>...] [--exit-zero] [--json]   # die Barrierefreiheits-Grundlagen jeder Produktions-Startseite, aus ihrem HTML wie ausgeliefert. Probleme: Links und Buttons ohne Text, den ein Screenreader sagen könnte (keine Worte, kein aria-label, title oder Bild mit alt darin), Formularfelder ohne Label (ein Platzhalter ist keins), ein Viewport, der Zoomen sperrt. Hinweise: kein <h1> oder mehrere, übersprungene Überschriftenebenen, iframes ohne title. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys runtimes [--warn 90] [--refresh] [--exit-zero] [--json]   # die Node- und Python-Version, die das GitHub-Repo jedes Projekts festlegt (.nvmrc, .node-version, engines in package.json, .tool-versions, .python-version, runtime.txt; per gh gelesen, einen Tag in runtimes-cache.json, --refresh fragt neu), und wann der Support dieser Version endet, beendete zuerst. Exit 1, wenn einer beendet ist oder binnen --warn Tagen endet oder ein Repo sich nicht lesen ließ (--exit-zero: trotzdem 0). Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Laufzeiten“. Nur lesend
deploys vulns [--min low|medium|high|critical] [--exit-zero] [--json]   # die offenen Dependabot-Sicherheitswarnungen im GitHub-Repo jedes Projekts (per gh, jedes Repo einmal), schlimmste zuerst: Anzahl je Schweregrad, die Pakete und ihre Fix-Version, seit wann die älteste offen ist. Ein Repo, dessen Warnungen sich nicht lesen lassen (Dependabot aus, kein Zugriff), steht als nicht lesbar da. --min lässt niedrigere Schweregrade weg; Exit 1, wenn eine Warnung bleibt (--exit-zero: trotzdem 0). Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Sicherheitswarnungen“. Nur lesend: nichts wird verworfen
deploys bot-prs [--stale 30] [--json]   # die offenen Pull Requests von Dependabot, Renovate und anderen Bot-Konten im GitHub-Repo jedes Projekts, älteste zuerst, je mit dem Stand der Checks ihres letzten Commits (grün, rot, laufend, keine) und veraltet nach --stale Tagen. Die grünen sind schnelle Gewinne zum Mergen in GitHub; hier wird nichts gemergt. Auch eine Karte in den Einstellungen der Mac-App unter Plattformen. Nur lesend
deploys scan-alerts [--exit-zero] [--json]   # die offenen Secret-Scanning-Warnungen (Art, Gültigkeit, Alter; das Secret selbst verbirgt GitHub, es wird nie gelesen) und Code-Scanning-Warnungen (Regel, Schwere, Werkzeug, Datei) im GitHub-Repo jedes Projekts; ein Repo, in dem eine Art aus ist, sagt das. Geleakte Secrets zuerst. Exit 1 bei einer Secret-Warnung oder einer kritischen oder hohen Code-Warnung, oder wenn sich die Warnungen keines Repos lesen ließen (--exit-zero: trotzdem 0). Auch eine Karte in den Einstellungen der Mac-App unter Plattformen. Nur lesend
deploys repo-check [--markdown] [--exit-zero] [--json]   # vulns, scan-alerts, branch-protection, actions-audit, runtimes, repo-hygiene und bot-prs nebeneinander, je eine Zeile mit dem, was einen Blick braucht; Probleme sind die Funde, bei denen jeder Check mit Exit 1 endet (ein nicht lesbares Repo zählt nicht), Hygiene und Bot-Pull-Requests informieren nur (--markdown: eine Liste zum Einfügen; --json: das JSON jedes Checks, null für einen, der nicht lief). Exit 1, wenn einer ein Problem fand (--exit-zero: trotzdem 0). In der Mac-App: „Repos prüfen“ in der Befehlspalette kopiert das Markdown. Nur lesend
deploys deps-drift [--package <name>] [--dev] [--refresh] [--markdown] [--json]   # die npm-Pakete, die zwei oder mehr Repos deiner Projekte in verschiedenen Hauptversionen nutzen (package.json per gh, einen Tag in deps-cache.json; --refresh fragt neu), größte Spreizung zuerst, mit den Repos hinter der neuesten. 0.x behält die Nebenversion (0.14); workspace:, file:, git und * bleiben draußen. --dev zählt devDependencies mit, --package zeigt ein Paket überall, wo es vorkommt. Die Befehlspalette kopiert es als Markdown. Nur lesend
deploys ci-minutes [--days 30] [--repo <owner/repo>]... [--price <usd per minute>] [--json]   # wie viele Minuten GitHub Actions für die Repos deiner Projekte (oder das angegebene --repo) in den letzten --days Tagen lief, je Repo und je Workflow, die meisten zuerst, mit Läufen, fehlgeschlagenen Läufen und dem Schnitt je Lauf (gh, höchstens 1000 Läufe je Repo). Jeder Lauf zählt von Start bis letzter Änderung, aufgerundet: eine Schätzung, nicht die Rechnung (öffentliche Repos und Freiminuten eines Plans kosten nichts). --price rechnet Minuten in US-Dollar um (Linux-Runner: 0.008). Die Mac-App prüft es im Kosten-Fenster. Nur lesend
deploys stale-branches [--days 90] [--repo <owner/repo>]... [--markdown] [--json]   # Branches in den Repos deiner Projekte (oder im angegebenen --repo), die schon im Standard-Branch stecken oder deren letzter Commit älter als --days Tage ist, je Repo, gemergte zuerst (gh; Standard-Branch, geschützte Branches und solche mit offenem Pull Request bleiben draußen; ein Vergleich bleibt in stale-branches-cache.json, solange der Branch auf denselben Commit zeigt). Die Befehlspalette kopiert es als Markdown. Nur lesend: nichts wird gelöscht
deploys actions-secrets [--days 365] [--all] [--repo <owner/repo>]... [--exit-zero] [--json]   # die GitHub-Actions-Repository-Secrets der Repos deiner Projekte (oder des angegebenen --repo), die seit --days Tagen oder länger unverändert sind, älteste zuerst (gh; nur Namen und Daten, GitHub gibt nie einen Wert heraus). --all zeigt jedes Secret mit Alter; ein Repo ohne Admin-Zugriff ist „nicht lesbar“. Eine Erinnerung zum Erneuern von Schlüsseln, wie env-age für die Hosts. Die Mac-App prüft es unter Einstellungen → Plattformen. Nur lesend
deploys branch-protection [--repo <owner/repo>]... [--exit-zero] [--json]   # ist der Standard-Branch im Repo jedes Projekts (oder im angegebenen --repo) geschützt? Klassischer Branch-Schutz und die Rulesets, die für ihn gelten (gh): geschützt oder nicht, Pull Request nötig, Status-Checks nötig, Force-Pushes und Löschen gesperrt. Ungeschützt ist ein Problem; ein geschützter Branch ohne nötigen Pull Request oder Check ist ein Hinweis, und was nur ein Admin lesen darf, heißt „unbekannt“ statt geraten. Ungeschützte zuerst; Exit 1 bei einem ungeschützten oder einem nicht lesbaren Repo (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen. Nur lesend: auf GitHub wird nichts geändert
deploys repo-hygiene [--repo <owner/name>]... [--json]   # im GitHub-Repo jedes Projekts (oder den --repo-Repos): ein README, eine LICENSE und eine SECURITY.md (öffentliche Repos), CODEOWNERS, eine Dependabot- oder Renovate-Konfiguration und eine .gitignore, gesucht im Wurzelverzeichnis, in .github/ und docs/. Archivierte Repos werden übersprungen; die Repos mit den meisten Lücken zuerst. Auch eine Karte in den Einstellungen der Mac-App unter Plattformen. Nur lesend
deploys org-hygiene [--org <Name>]... [--json] [--min-score <n>]   # wie jede GitHub-Organisation der Projekte (oder die per --org) eingestellt ist: Zwei-Faktor-Anmeldung Pflicht (30 Punkte) und von jedem Mitglied genutzt (20), Basisrecht der Mitglieder read oder keins (20), höchstens 3 Inhaber (10), Mitglieder können keine öffentlichen Repositories anlegen (10), keine externen Mitarbeiter (10); eine Punktzahl der lesbaren Prüfungen (was nur Inhaber lesen dürfen, ist für andere „unbekannt“). Nur Zahlen, nie ein Name. Die iPhone-App bewertet genauso. Liest nur
deploys change-log [<projekt>] [--days 30] [--json]   # die Änderungen an Produktion eines Projekts (oder aller) aus dem Journal, neueste zuerst: Deploys, die live gingen oder scheiterten, Rollbacks und jedes --force, mit wer, warum und der Change-Klasse; Zählung je Art. Nur lesend. Dieselben Journal-Wörter wie der Change-Verlauf der iPhone-App (ios/App/ChangeLog.swift). DEPLOYS_CHANGE_LOG_NOW (Tests)
deploys freeze-breaches [--file deploy-center.json] [--days 90] [--json] [--exit-zero]   # Produktions-Deploys (live, rollback; keine Previews), die das Journal in einem Freeze von deploy-center.json zeigt (oberste Ebene: jedes Projekt der Datei; projects.<Name>: dieses; beide Enden zählen mit, in der tz des Freezes), ohne eine "forced"-Zeile desselben Projekts in den 6 Stunden davor: ein Deploy aus dem Dashboard des Anbieters, ein git push oder ein anderer Mac. Forced-Zeilen stehen getrennt als Notfall-Freigabe. Exit 1 bei einem Verstoß. Dieselben Regeln wie die iPhone-App (ios/Tests/fixtures/freeze-breaches). DEPLOYS_FREEZE_BREACHES_NOW (Tests)
deploys phone-setup-link [--provider vercel|render|github]... [--vercel-team <ID>] [--github-org <Org>]... [--team-repo <owner/name>]... [--label <Text>] [--from-config] [--json] | check <Link> [--json]   # ein deploycenter://setup-Link für die iPhone-App (Anbieter, Vercel-Team, GitHub-Organisationen, Repos mit deploy-center.json, ein Etikett), der nie einen Schlüssel enthält: ein Name oder Wert, der wie ein Schlüssel aussieht, ein unbekannter Name oder ein unpassender Wert lehnt den ganzen Link ab; check zeigt, was ein Link einträgt. --from-config: die hier eingeschalteten Anbieter und die Repos von deploys team. QR: qrencode -t ansiutf8 '<Link>'. Die Regeln der App stehen in ios/App/SetupLink.swift (dieselben Fälle); die App zeigt, was ein solcher Link einstellt, und fragt, bevor sie es übernimmt
deploys release-train [--file deploy-center.json] [--next 4] [--json]   # wann die nächsten Release-Züge aus deploy-center.json fahren ("releaseTrain": days, at, tz, projects; docs/TEAM.de.md); eine Abfahrt in einem Freeze auf oberster Ebene steht als ausgelassen da, mit Grund; zeigt nur, nichts startet von selbst. Dieselben Regeln wie die iPhone-App (ios/Tests/fixtures/release-train). DEPLOYS_RELEASE_TRAIN_NOW (Tests)
deploys actions-audit [--repo <owner/repo>]... [--exit-zero] [--json]   # riskante Muster in den GitHub-Actions-Workflows der Repos deiner Projekte (oder des angegebenen --repo; gh). Probleme: permissions: write-all, pull_request_target mit Checkout des Pull-Request-Codes (ein „Pwn-Request“) und Event-Text (Titel, Body, Branch-Name, Commit-Nachricht) direkt in einem run:-Skript. Warnungen: kein permissions:-Block, Actions von Dritten ohne Commit-SHA (actions/* und github/* bleiben draußen). Befunde bleiben in actions-audit-cache.json, solange eine Datei gleich bleibt. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen. Nur lesend
deploys ci-health [--days 14] [--repo <owner/repo>]... [--markdown] [--exit-zero] [--json]   # die GitHub-Actions-Workflows auf dem Standard-Branch der Repos deiner Projekte (oder des angegebenen --repo) in den letzten --days Tagen (gh, höchstens 300 Läufe): der Zustand jedes Workflows jetzt (sein letzter fertiger Lauf), wie lange er schon rot ist, der Anteil bestandener Läufe und wackelige Läufe (ein Fehlschlag, der später auf demselben Commit bestand). Rote zuerst; Exit 1, wenn einer gerade rot ist oder ein Repo sich nicht lesen ließ (--exit-zero: trotzdem 0). Die Befehlspalette kopiert es als Markdown. Nur lesend: nichts wird neu gestartet
deploys unreleased [--repo <owner/repo>]... [--min 1] [--markdown] [--json]   # wie viele Commits seit dem letzten Release (sonst dem neuesten Tag) auf dem Standard-Branch jedes Repos gelandet sind, seit wann, die neuesten davon und die Pull Requests darunter, die meisten zuerst (gh). --min lässt Repos mit weniger Commits weg; ein Repo ohne Release und Tag ist „nie veröffentlicht“. Die Befehlspalette kopiert es als Markdown. Nur lesend: nichts wird getaggt
deploys failing [--unacked] [--all] [--json]    # die Projekte, die gerade scheitern, aus dem Journal, ohne Netz; Exit 1, wenn eines scheitert (für Cron und den Shell-Prompt)
deploys ack mein-projekt "schaue mir die Lockfile an"   # einen Fehlschlag bestätigen (eine Journal-Zeile); failing und handover zeigen ihn als bekannt
deploys timeline [--days 3] [--project <name>] [--cost]   # was geschah, der neueste Tag zuerst: Deploys, Fehler, Rollbacks, erzwungene Starts (aus dem Journal; nur lesend)
deploys handover [--hours 24]           # für die nächste Bereitschaft: was noch scheitert, Notizen, Zahlen, wann das Fenster schließt, ein Budget nahe am Ende
deploys worklog [<pr|branch> [show|add <prüfung> [ok|failed] "Text"|post [--yes]]] [--repo <owner/name>] [--json]   # was Sitzungen an einem Pull Request geprüft haben (auf origin/main aufgesetzt, Typprüfung, Tests, Modell, Zeit); nie eine Sperre; post --yes als PR-Kommentar (docs/WORKLOG.de.md)
deploys state [<projekt> [show|add decision|error|rule|log "Text"|edit|path]] [--repo <owner/name>] [--compact] [--json]   # das Gedächtnis eines Projekts auf diesem Mac (eine Markdown-Datei in ~/.config/deploys/state, nie im Repository): Entscheidungen, bekannte Fehler mit Fix, Regeln, ein kurzer Verlauf; Deploy und Autofix tragen selbst ein (docs/STATE.de.md)
deploys recurring <projekt> [--line "Fehlerzeile"] [--offline] [--json]   # gab es diesen Build-Fehler schon, und was hat ihn behoben: Gedächtnis, gemergte Autofix-PRs und Journal, mit PR und Commit; why und Autofix zeigen es auch; nur lesend (docs/STATE.de.md)
deploys health [--days 30] [--no-ci]    # 0–100 je Projekt aus Fehlern, Erholung, Alter des letzten Deploys und CI, das schlechteste zuerst
deploys group add web api shop | run web [--yes]   # eigene Gruppen in fester Reihenfolge: run wartet auf jedes Mitglied und stoppt beim ersten Fehler; startet nur mit --yes oder „y“
deploys lock api "Migration läuft"      # ein Projekt für Starts sperren, bis `deploys unlock api` es öffnet (ein Start braucht dann --force "warum")
deploys compare shop-staging shop-prod   # zwei Projekte nebeneinander: Branch, Live-Commit, Status, Alter; Unterschiede markiert (nur lesend, --json)
deploys notes mein-projekt              # dasselbe als Release-Notes (Markdown)
deploys history mein-projekt [n]        # die letzten n Deploys
deploys history mein-projekt 30 --failed   # nur die fehlgeschlagenen unter den letzten 30
deploys costs [tage]                    # Vercel-Kosten pro Tag (nur Vercel)
deploys simulate [--days 30]            # Schätzung: Auto-Deploy einen Monat vs. einmal am Tag (siehe SAVINGS.de.md)
deploys ledger                          # Schätzung: gesparte Builds und Geld seit Auto-Deploy aus ist
deploys ledger --card saved.svg         # die Summen als Karte zum Teilen (SVG, 1200×630, ohne Projektnamen)
deploys budget set 50 [--strict]        # deploy-changed --yes stoppt, bevor es 50 $ im Monat überschreitet
deploys team-budget set team_abc123 20 --name "Shop-Team"   # eine Monatsgrenze je Vercel-Team neben dem gemeinsamen Budget; `deploys team-budget` zeigt Ausgaben und Prognose je Team, warnt nahe (--warn 80) und darüber, Exit 1 darüber (nur eine Warnung: hält nichts an)
deploys project-budget set shop 10       # eine monatliche Warnlinie je Projekt, aus der Prognose von `deploys forecast`; `deploys project-budget [--warn 80] [--json]` zeigt jede, Exit 1 darüber (nur eine Warnung: hält nichts an)
deploys share [--project shop] [--demo]  # was rot ist und was wartet als ein maskierter Markdown-Block für Chat oder Ticket; --demo ersetzt die Projektnamen, --offline liest nur das Journal
deploys quiet-hours [--days 60]          # die Stunden der Woche ohne Deploy, als `deploys freeze add`-Zeilen zum Kopieren (nur gezeigt, nichts wird geschrieben)
deploys deploy-diff shop 2 1             # zwei Deploys eines Projekts aus dem Journal (1 = der neueste, oder ein Commit-Anfang): Abstand, Commits und Dateien, Migrationen und Lockfiles genannt; --markdown für ein Ticket oder einen Pull Request
deploys double-builds [--days 30]        # derselbe Commit eines Repos auf zwei Plattformen oder von zwei Projekten gebaut; Exit 1, wenn es einen gibt
deploys issue-report [--out report.md]  # Version, System, Werkzeuge, Plattformen und doctor als ein Markdown-Block für einen Fehlerbericht; Schlüssel maskiert, Home als ~, keine Projektnamen; sendet nichts
deploys asof 7d [--project shop]         # was vor 7 Tagen (oder 36h, oder an einem Datum) live war und was seitdem live ging, je Projekt, aus dem Journal
deploys error-kind shop                  # die Art eines Build-Fehlers nach festen Regeln (Speicher, Lockfile, fehlendes Modul, Typen, Variablen …) mit der üblichen Lösung; offline, auch `--stdin`; Exit 1, wenn nichts passt
deploys spikes [--days 30] [--factor 3]  # Tage, an denen ein Projekt viel öfter gebaut hat als sonst; Exit 1, wenn es einen gibt
deploys host-compare [--price netlify=0.007]  # die Build-Minuten je Projekt und Monat (Journal), bepreist für jede Plattform mit bekanntem Preis; eine Schätzung nur der Minuten
deploys tag-live shop [--yes]            # ein Git-Tag auf GitHub für den Commit, den der neueste Deploy live brachte (deploy-shop-<UTC-Zeit>; --name wählt); ohne --yes sagt er nur, was er täte
deploys comment-live shop [--yes]        # „Live auf … seit …" an jedem Pull Request, den der neueste Deploy live brachte, einmal je Pull Request und Commit; ohne --yes nur die Liste
deploys commit-status shop [--yes]       # der Commit-Status "deploy-center/live" auf dem Commit, den der neueste Deploy live brachte, für Branch-Regeln und Werkzeuge, die Status lesen (--context benennt um); ohne --yes sagt er nur, was er täte
deploys comment-next shop [--yes]        # vor dem Deploy: „geht mit dem nächsten Deploy live" an jedem wartenden Pull Request, einmal; ohne --yes nur Liste
deploys savings-card [--svg]             # übersprungene Builds und gespartes Geld seit Auto-Deploy aus ist (deploys ledger) als Karte zum Teilen; nur Summen, keine Namen
deploys error-watch shop [--minutes 10]  # nach einem Deploy neue Fehlerzeilen im Laufzeit-Log zählen; Exit 1 über --max 5 (rollt nichts zurück)
deploys new-projects [--peek]           # Projekte, die seit dem letzten Blick auf einer Plattform dazukamen, und ob ein Push sie deployt; Exit 1, wenn einer es tut
deploys rollback-prs shop [--to 3]       # die Pull Requests, die ein Rollback wieder aus der Produktion nähme, aus dem Journal; rollt nichts zurück
deploys checklist shop --after           # die Punkte für nach dem Deploy (anlegen als after:shop oder after:*)
deploys checklist kind "Spalte für die Rechnungsnummer" --git   # die Art einer Aufgabe (migration, auth, ui, build-fix, api, docs oder small) aus Text und geänderten Dateien, und ihre Checkliste; `checklist kinds` listet sie
deploys error-kind --failing             # die Fehlerart für jedes Projekt, das gerade scheitert, eine Zeile je Projekt
deploys share --copy                     # derselbe Text, zusätzlich in der Zwischenablage (pbcopy, wl-copy oder xclip); `issue-report --copy` ebenso
deploys quiet-hours --apply [--yes]      # die vorgeschlagenen ruhigen Stunden als Sperrzeiten in window.json eintragen (nur mit --yes; eine Sperre macht Deploys seltener)
deploys triggers                        # Builds, die niemand von hier gestartet hat, deployende Workflows, Blueprints
deploys details <owner/repo> [<live sha>] [<branch>]  # ein Repo im Detail: Commits, die nicht live sind, ihre PRs und Dateien, CI, offene PRs, in den Commits genannte Issue-Schlüssel (ENG-123) (JSON)
deploys github-budget                   # die GitHub-API-Aufrufe, die in dieser Stunde noch frei sind (ein Satz im Terminal; JSON bei Umleitung oder mit --json)
deploys where                           # Konfigurationsordner, Version, Schlüsselquelle, Logins (--json: Version, Pfade, Anbieter, Logins als ein Objekt)
deploys where --support                 # ein Markdown-Block für ein Issue: Versionen, System, welche Logins gehen; ohne Namen und Schlüssel
deploys autofix [--dry-run]             # siehe AUTOFIX.md
deploys autofix engine [local|cloud]    # wo der Fix läuft: auf diesem Mac (Standard) oder in der Cloud-Routine
deploys guard [--dry-run] | status | schedule on|off   # Auto-Deploy aus, wo er ohne Freigabe an ist
deploys schedule daily 09:00 [--when-green] [--by-rules]   # deploy-changed --yes einmal am Tag (launchd oder Cron-Zeile)
deploys schedule skip-next [--days 3]   # der nächste Lauf (oder die nächsten 3) des täglichen Deploys startet nichts, der Job bleibt an (ein Feiertag); `schedule status` nennt die Tage, `schedule skip-clear` nimmt es zurück
deploys schedule skip 2026-12-24 2026-12-31   # feste Tage (Feiertage) starten nichts, der Job bleibt an; `--undo` nimmt einen Tag zurück, `schedule skip-clear` alle
deploys agenda [--days 7] [--json]      # alles Geplante, das Nächste zuerst: täglicher Deploy (mit ausgelassenen Tagen), prepare, deploy-at, der nächtliche Check; ein Lauf, der bei geschlossenem Deploy-Fenster deployen würde, ist mit der Regel als CLOSED markiert
deploys agenda --zones [America/New_York,Asia/Tokyo]   # jede Zeit auch in diesen Zonen (ohne Namen: die aus zones.json); --json: zones
deploys deploy-at shop 18:00 --yes        # ein Deploy später (oder "2026-12-24 18:00", höchstens 7 Tage voraus): das --yes von jetzt gilt für den Commit von jetzt; ein verschobener Branch oder eine verpasste Zeit (--grace 30m) startet nichts; list, cancel <p>, --any-commit
deploys autoship on | off | status          # selbst deployen, wenn jeder wartende Commit auf deine Muster passt (autoship.json; standardmäßig aus)
deploys autoship run --dry-run              # jetzt einmal prüfen: was würde starten, warum wartet der Rest (run --yes deployt)
deploys schedule daily 03:00 --when-green --skip-failed --between 03:00-05:00   # nachts gesammelt: was am selben Commit gescheitert ist, wartet; ein Lauf, den launchd zu spät startet (Mac schlief), startet nichts
deploys hooks install [<repo>]          # vor jedem Push: welche Builds er starten würde (ein Git-Hook, nicht hooks.d)
deploys logs mein-projekt --follow      # Build-Log laufend lesen (DEPLOYS_FOLLOW_EVERY Sekunden)
deploys rollback mein-projekt | cancel mein-projekt   # zurück auf den Deploy davor, oder einen laufenden Build stoppen
deploys rollback mein-projekt --dry-run   # auf welchen Deploy es zurückginge (ID, Commit, Alter, ob er live war) und was jetzt live ist; nichts geht zurück, auch im Beobachter-Modus (--json)
deploys pin mein-projekt --live ["vor dem Umbau"]   # den Commit des neuesten Live-Deploys, der geklappt hat, als bekannt gut merken (oder `pin mein-projekt <sha>`); `rollback --dry-run` und die Rollback-Frage der App nennen ihn; `pin` listet alle, `pin mein-projekt --remove` vergisst einen (pins.json)
deploys pin restore mein-projekt [--yes]   # zurück zum gemerkten Stand: ein Rollback auf dessen Deploy, wenn das Journal die Deploy-ID kennt und die Plattform darauf zurückrollen kann, sonst ein neuer Build dieses Commits (deploy --sha); ohne --yes sagt es nur, was es täte
deploys why mein-projekt [--offline] [--json]   # warum es nicht live ist, eine Prüfung pro Zeile: Beobachter-Modus, ignore, snooze, lock und limit, das Deploy-Fenster, ein fehlgeschlagener neuester Deploy, ein geplantes deploy-at, ein claim und (ohne --offline) ob es überhaupt Neues gibt und eine Halte-Regel; jeder Grund mit dem Befehl, der ihn aufhebt. Nur lesend, Exit 0; die Details der App zeigen dasselbe
deploys eta [mein-projekt ...] [--days 90] [--json]   # wie lange die wartenden Deploys dauern (ohne Namen: was `changed` listet), aus der mittleren Build-Zeit jedes Projekts im Journal: nacheinander und gleichzeitig; ein Projekt ohne gemessenen Build zählt mit dem Median der anderen. Die Deploy-Frage der App sagt dasselbe („etwa 4 Min.“)
deploys since [--peek] [--hours N] [--json]   # was seit dem letzten Blick passiert ist (beim ersten Mal: die letzten 24 Stunden): Deploys, die live gingen, Fehlschläge, Rollbacks, erzwungene und abgebrochene Starts, Notizen und was jetzt scheitert; offline, aus dem Journal. Die Marke (since-mark) rückt auf jetzt, außer mit --peek; --hours schaut so weit zurück und lässt sie stehen. Nach 8 Stunden Pause sagt die App dasselbe einmal als Hinweis
deploys repo-match mein-projekt | --all [--json]   # aus welchem deiner GitHub-Repos (und dem deiner Organisationen, über gh) ein Projekt ohne Git-Quelle am ehesten deployt, die besten drei nach Namen mit Punktzahl; --all nimmt jedes Projekt ohne Repo. Verknüpft nichts: es nennt `deploys vercel map`, und der Dialog „Mit Repo verknüpfen“ der App zeigt dasselbe als Knöpfe
deploys star [<projekt>...] [--off] [--clear] [--json]   # Favoriten: markierte Projekte stehen in changed, plan und deploy-changed vorn (sonst in ihrer Reihenfolge, `"starred": true` in --json); `--starred` zeigt bei diesen dreien nur sie. Die Mac-App heftet markierte Projekte oben an und markiert, was du dort anheftest. Liegt in stars.json; startet nichts
deploys metrics --out datei.prom        # wartende Commits, Alter, Fehler als Prometheus-Text (Grafana)
eval "$(deploys completion zsh)"        # Tab-Vervollständigung (auch bash; fish: deploys completion fish | source); `deploys completion install [zsh|bash|fish] [--yes]` trägt die Zeile in ~/.zshrc oder ~/.bashrc ein (fish: schreibt die Completion-Datei; ohne --yes: zeigt sie nur); `deploys completion uninstall [--yes]` nimmt sie wieder heraus
```

## Auswertungen aus dem Journal

Alle lesen nur das Journal auf diesem Mac und starten nichts; `--json` gibt dieselben Zahlen für Skripte.

```bash
deploys weeks [--days 7] [--project <p>|--by-project]   # die letzten Tage gegen die gleiche Zahl davor: Deploys, Fehlerquote, Erholung
deploys trend [<p>] [--days 30]          # Deploys pro Tag je Projekt als Sparkline, Fehlertage darunter markiert
deploys heatmap [--weeks 12] [--project <p>]   # die letzten Wochen als Kalender, ein Block je Tag (! = ein Fehlschlag)
deploys when [--days 90] [--by weekday|hour]   # an welchem Wochentag oder zu welcher Stunde Deploys öfter scheitern (UTC)
deploys besttime [--days 90] [--next]    # wann es am besten und am schlechtesten lief; --next: der nächste gute Zeitpunkt, den das Fenster offen lässt
deploys sim status|ensure|test [--json] [--yes] [--ipad]   # der feste iPhone-Simulator für die iOS-Prüfungen: passen Xcode und iOS-Runtime (status), gibt es das Gerät „Deploy Center iPhone“ (ensure; ein Runtime-Download von mehreren GB braucht --yes), ios/test.sh, ios/build.sh und ios/smoke.sh darauf, nur wenn der Mac grün ist (test)
deploys after-hours [--hours 08-18]      # Deploys außerhalb der Arbeitszeit und am Wochenende, mit Fehlerquote drinnen und draußen
deploys by-platform [--days 30]          # je Plattform: Deploys, Fehler, Fehlerquote, typische Bauzeit
deploys buildtimes [--days 30]           # Bauzeit je Projekt: Median, p90, längste
deploys incident start "Seite down" [--rollback shop] [--project shop] [--yes] | end [--yes]   # die ersten Minuten eines Vorfalls in einem Schritt: Deploys für jeden Tag schließen, optional ein Projekt auf den vorigen Deploy zurücksetzen, eine Journalzeile, eine Postmortem-Vorlage unter config/incidents/; ohne --yes nur der Plan; `end` nimmt die Sperre wieder weg (nicht den Rollback)
deploys export-iac [<project>...] [--json]   # die Zeilen für vercel.json (git.deploymentEnabled false) oder render.yaml (autoDeployTrigger: off), die Auto-Deploy im Repo ausgeschaltet halten, für die Projekte, bei denen es jetzt aus ist, damit ein erneuter Import oder Blueprint-Sync es nicht still einschaltet; druckt nur, schreibt nichts
deploys preflight [<dir>] [--yes] [--timeout 600]   # der eigene Build des Projekts (buildCommand aus vercel.json, sonst npm run build) auf diesem Rechner vor dem bezahlten Build, ein Übersetzungsfehler kostet dann Sekunden; ohne --yes sagt er nur, was er ausführen würde; startet keinen Deploy
deploys freeze-say "Freitag nach 15 Uhr nichts" [--yes]   # eine Sperrzeit in Alltagssprache, Englisch oder Deutsch ("friday after 15:00", "am 24.12.2026 nichts", "Wochenende"), von einem kleinen festen Leser (kein Modell) in die `freeze add`-Zeile übersetzt; zeigt sie zuerst, schreibt nur mit --yes; ein nicht ganz lesbarer Satz wird abgelehnt
deploys why-expensive [--days 7] [--json]   # warum die letzten Tage so viel kosteten: die drei größten Ursachen in je einem Satz (das Projekt mit den meisten Minuten, Minuten verlorener Fehl-Builds, ein Tag mit vielen Builds), gegen die Tage davor; aus dem Journal. `why` erklärt einen Deploy. Liest nur
deploys provider-status [github] [vercel] [--all] [--json]   # hat ein Anbieter gerade eine Störung? fragt die öffentlichen Statusseiten (Atlassian Statuspage, ohne Schlüssel) deiner Anbieter und von GitHub, bevor du einen Build startest; Exit 1 bei einer Störung. Liest nur
deploys footprint [--days 30] [--project shop] [--json]   # eine grobe Energie- (kWh) und CO2-Schätzung der Builds im Journal: Build-Minuten mal DEPLOYS_KWH_PER_MIN (Standard 0.01) und DEPLOYS_G_CO2_PER_KWH (Standard 400), beides Annahmen, die du setzen kannst; fehlgeschlagene Builds zählen mit. Liest nur
deploys config-check [<dir>] [--json]   # liest vercel.json, render.yaml und netlify.toml auf Kostenfallen mit Datei und Zeile: ein Build, der den Cache löscht, kein ignoreCommand / ignore, autoDeploy: true, mehrere Regionen oder Instanzen; Exit 1 bei einem Fund. Einfache Textprüfung; ändert nichts
deploys repeat-failures [--times 3] [--days 7] [--json]   # die Projekte, deren neueste Builds N-mal hintereinander gleich fehlschlugen (gleicher Fehlertext, Ziffern ignoriert, kein Erfolg dazwischen): ein neuer Start kostet wahrscheinlich wieder einen Build; Exit 1, wenn es eins gibt. Liest nur
deploys slowbuilds [--threshold 40]      # Projekte, deren neueste Builds viel langsamer sind als üblich
deploys flaky [--days 30] [--within 30m] # Builds, die scheitern und kurz darauf wieder gehen (ein Neuversuch half)
deploys recovery [--days 30]             # wie lange ein Fehlschlag bis zum nächsten Deploy dauerte
deploys quiet-days [--days 30]           # Tage (UTC) ohne Deploy und ohne Fehlschlag
deploys streak [--days 90]               # Deploys in Folge ohne Fehlschlag je Projekt, mit der runden Zahl (10, 25, 50, 100 …), die gerade erreicht ist
deploys dora [--days 30] [--project <p>] [--offline] [--markdown] [--json]   # die vier DORA-Kennzahlen mit ihrer Stufe (elite, high, medium, low): Deploy-Häufigkeit (live gegangene Deploys am Tag), Vorlaufzeit (Median vom Merge eines Pull Requests bis zum Deploy, der ihn live brachte: die Pull Requests aus dem Journal, ihre Merge-Zeit über gh, in dora-cache.json gemerkt; --offline fragt gh nicht und nimmt nur die gemerkten Zeiten), Fehlerquote (live gegangene Deploys, die vor dem nächsten zurückgerollt wurden), Wiederherstellungszeit (Median von einem fehlgeschlagenen Deploy bis zum nächsten, der live ging). Die Mac-App kopiert sie aus der Befehlspalette (⌘K). Nur lesend
deploys wrapped [--year 2026] [--markdown] [--json]   # das Jahr in Deploys aus dem Journal: wie viele live gingen, fehlschlugen und zurückgerollt wurden, das häufigste Projekt, der stärkste Tag, Monat und Wochentag, der schnellste und langsamste Build, die Build-Zeit gesamt, die längste Serie ohne Fehler, der erste und letzte Deploy. Die Mac-App kopiert es aus dem Markdown-Menü des Journals. Nur lesend
deploys bursts [--factor 3]              # Tage mit weit mehr Deploys als üblich
deploys pairs [--within 10m]             # oft zusammen deployte Projekte, Kandidaten für deploys group
deploys overdue [--factor 3]             # Projekte, die sonst regelmäßig deployen und es lange nicht mehr taten (Exit 1)
deploys slo [--goal 95] | set <Prozent> | off   # ein Ziel dafür, wie viele Deploys klappen; Exit 1 darunter
deploys merges [--days 14] [--owner <o>] # gemergte Pull Requests pro Tag je Owner und Repo, und wie viele live gingen
deploys journal-check [--limit 50]       # das Journal Zeile für Zeile prüfen: kaputt, in der Zukunft, unbekannt, doppelt
```

## Rund um diesen Mac

Was etwas ändert oder löscht, zeigt ohne `--yes` nur, was es tun würde.

```bash
deploys disk [--refresh]                 # wohin der Speicherplatz geht; disk free [--yes] leert Caches, die wiederkommen
deploys disk large | apps | idle         # die größten Dateien, die Apps, ungenutzte Ordner mit Lösch-Empfehlung
deploys disk apps trash <app>... [--with-data] [--yes]   # eine App in den Papierkorb; --with-data: auch Einstellungen und Daten
deploys clean [--worktrees] [--yes]      # Platz in alten Worktrees freigeben (ohne --yes nur ein Bericht)
deploys repos status | sync [--yes] | unpushed | stranded   # Checkouts auf origin/main, liegen gebliebene Arbeit (REPOS.md)
deploys perf status|gate|brake|clean     # wie voll der Mac ist; schwere Befehle zurückhalten (PERF.md)
deploys best-account [--json]            # das Claude-Konto mit dem meisten freien 7-Tage-Limit: neue Sitzungen dort starten
deploys waiting-sessions [--json] [--archive|--nudge --yes]   # Sitzungen, die auf dich warten: mit gemergtem/geschlossenem PR archivieren, den Rest mit „weiter“ anstoßen
deploys start-day [--json]               # erster Blick des Tages: Anmeldungen, fehlgeschlagene Builds, Fix-PRs, Konto mit Reserve (nur lesen)
deploys fix-job <plattform> <projekt> [--json]   # ein fehlgeschlagener Build als ein Auftrag für Claude: Log-Link, Fehlertext, Projekt und Konto (startet nichts)
deploys sys-watch [--json] [--top N] [--root <Ordner>]   # Platte, RAM/Swap, Akku, Container, größte node_modules und Build-Caches; schlägt Aufräumen vor, löscht nichts
deploys stuck-checks [--json] [--min N] [--pid N] [--yes]   # zu lange laufende vitest/tsc/playwright-Läufe deiner Claude-Sitzungen; beendet nur mit --yes
deploys notify "<Text>" | check [--hours N] [--dry-run] | status   # Mitteilung am Mac und Push-Webhook; check meldet roten Build, abgemeldetes Claude-Konto, wartende Sitzung
deploys cloud-fit [--json]               # lokale Claude-Code-Sitzungen, die nichts von diesem Mac brauchen (kein Xcode, Simulator, lokale DB): könnten in die Cloud
deploys perf maint [--yes]               # wöchentliche Pflege im perf-Agent: eigene Logs, Docker/OrbStack, DerivedData, pnpm/npm/brew (PERF.md)
deploys night-queue add -- xcodebuild -scheme MyApp test   # schwere lokale Läufe warten aufs Nachtfenster (01:00-06:00) und laufen nacheinander mit voller Last (`schedule on`, `run --yes`); Ergebnisse ins Journal, ein Fehler wird zur Fix-Aufgabe (list, remove, clear, window, autofix; PERF.de.md)
deploys local-sessions [--json]          # Claude-Code-Sitzungen auf diesem Mac, gleichzeitig gestartete und doppelte
deploys desktop-sessions [--json|close]  # Claude-Desktop-Sitzungen: fertig, aber noch offen; close beendet sie mit --yes
deploys desktop-sessions today [--json]  # heute fertig gewordene Claude-Sitzungen (auch archivierte): Zeit, Titel, Projekt, Kurzfassung, PRs; Leiste „Heute erledigt“ im Hauptfenster
deploys control list|send|abort|clean    # hängende Sitzungen finden, eine Nachricht schicken, einen hängenden Test beenden
deploys control loops [--n 3] [--min 10] [--json]   # Sitzungen, die sich im Kreis drehen (derselbe Fehler oder Aufruf 3-mal in 10 Minuten, mit oder ohne Plugin); `list` markiert sie mit ↻, `alert` meldet jede einmal. Nur Anzeige
deploys hook-stats [--days 7] [--hook <name>] [--json] | --setup   # wie oft deine Claude-Code-Hooks (perf-gate, stale-guard, eigene) blockiert, gewartet oder gefragt haben, aus den Zeilen, die integrations/hooks/hook-log.sh in hook-events.jsonl schreibt: je Hook und Entscheidung, je Tag, die häufigsten Gründe; --setup zeigt die Einträge für die Einstellungen ([CLAUDE-CODE.de.md](CLAUDE-CODE.de.md)). Nur lesend
deploys approvals [--min 2] [--notify] [--json]   # die Claude-Code-Sitzungen auf diesem Mac, die gerade auf deine Freigabe oder Antwort warten (Herzschläge des Plugins und Marken von hook-log.sh); --notify meldet jedes Warten ab --min Minuten einmal über die Wege von `deploys notify` (Mac, DEPLOYS_NOTIFY_CMD, der Push-Webhook aufs Telefon). Gibt nichts frei
deploys control nudge [--yes]            # Sitzungen anstoßen, die von selbst hängen: „weiter“ an eine, deren Zug ohne Frage an dich endete, „nicht wiederholen“ an eine, die sich im Kreis dreht, ein hängender Bash-Aufruf wird beendet; bei Stillstand Journal und Mitteilung. Nie eine, die auf deine Antwort wartet
deploys sessions [--hours 6]             # Claude-Cloud-Sitzungen auf GitHub: gemergt, wartend, festgefahren; verwaist (nie ein Pull Request, seit `orphan` Std. kein Commit: `deploys sessions set orphan <h>`, 24), nur in der Cloud (keine Sitzung dieses Macs hat den Branch ausgecheckt), letzte Aktivität
deploys speed on|off|status              # Turbo für einen PR-Rückstand (standardmäßig aus)
deploys worktree-deps <Worktree>         # ein Worktree bekommt node_modules des Haupt-Checkouts als APFS-Klon (macOS)
```

## Claude, Plan und Einrichtung

```bash
deploys ai explain|notes|ship|ask <p>    # Claude fragen (eigener Anthropic-Schlüssel): warum ein Build scheiterte, Release-Notes, ob es sicher ist
deploys scan start <owner/repo> | status # Claude Code auf diesem Mac sucht Fehler und öffnet eine Fix-PR (mergt nie)
deploys check start <owner/repo>         # OSV-Scanner, gitleaks und Semgrep lokal, nur lesend
deploys nightly schedule on [HH:MM]|off  # jede Nacht der Check über alle Repos, nur neue Funde zählen (standardmäßig aus)
deploys nightly-tests on <owner/repo> | --all   # jede Nacht je Repo eine Cloud-Session: voller Test des Branches (Lint, Typecheck, Test, Build), echte Fehler fixen, ein PR; Zeiten verteilt über 00:00-06:00 (`window`), gesendet von `deploys tasks` mit dem gerade aktiven Claude-Account (list, sync, off, prompt, status --json; auch `deploys nightly tests`)
deploys dispatch [list|tick --yes|schedule on]   # die IDEEN-, BACKLOG- und TODO-Listen deiner Repos als eine Warteschlange: gebündelte Claude-Sitzungen (je 1 bis 3 Aufgaben) starten, so viele wie Platz ist – auf dem Mac nur, was ihn braucht, und nur bei grüner Lastbremse; alles andere in der Cloud (höchstens 25 gleichzeitig). Was schon in main oder in einem offenen PR steckt, bleibt draußen
deploys dispatch plan aufgaben.md [--repo acme/shop] [--out briefs]   # eine Liste von Aufgaben (Datei, - für stdin, oder --task "Text") als 1 bis 3 Bündel verwandter Aufgaben, je mit vorgeschlagenem Modell (haiku: Kleinkram, sonnet: Umsetzung, opus: Architektur oder ein schwerer Fehler) und fertigem Session-Brief: [dc-task:<id>]-Marker, auf origin/main aufsetzen, volle Typprüfung vor jedem Push, Branch pushen und Pull Request öffnen, die Checkliste jeder Art. Startet nichts; --bundles 1|2|3, --json
deploys tasks list|add|run|schedule      # deine Prompts nach Zeitplan an eine Claude-Routine für gewählte Repos
deploys jobs [--json]                    # jeder Hintergrundjob mit seinem Schalter (außer opus-saver alle standardmäßig aus)
deploys more [<Befehl>]                  # die Zusatzbefehle und wie man sie aufruft
deploys build-cache setup vercel --team <slug>   # ein Turborepo-Remote-Cache für Mac, Cloud-Sessions und Nachtläufe (Vercels kostenloser oder `setup self --url`); Token: `pbpaste | deploys build-cache set-token` (Schlüsselbund); on|off <owner/repo>, exec -- <befehl>, env, cloud, check, status (PERF.de.md)
deploys evening [--hours N]              # der Tag: gemergte PRs, live, gescheitert, noch offen
deploys prepare on [HH:MM] | off | status   # ein Morgenjob, der einen Deploy vorbereitet; er startet nur mit gespeichertem --yes
deploys rules check                      # welche Regel aus rules.json auf welches wartende Projekt passt, und warum nicht
deploys export [--format csv|json]       # Journal und Kosten mit festen Spalten, Geheimnisse maskiert
deploys price set <vercel|render> <usd>  # dein Preis für eine Build-Minute
deploys note <p> "Text"                  # eine Zeile ins Journal
deploys cancel <p>                       # einen laufenden Build stoppen
deploys vercel list                      # je Plattform: Projekte und ob ein Push noch deployt deploys render list                      # dasselbe für Render-Services
deploys autodeploy allow <Plattform|all> <p> <Stunden>   # Auto-Deploy befristet wieder an (1–168 h)
deploys gitlab set-token                 # ein GitLab-Token in den Schlüsselbund (liest von stdin)
deploys shortcuts [<Wort>]               # die Tastenkürzel der Mac-App
deploys self-update --check              # gibt es ein neueres Release? prüft nur
deploys exit-codes [<Code>]              # was die Exit-Codes bedeuten
```

## Autoship: wer freigeben darf

Ein Muster in `autoship.json` wie `Approved-by: release-bot` ist nur Text in der Commit-Nachricht: **jeder mit
Push-Recht (oder der Autor eines Pull Requests) kann ihn schreiben**. Zwei optionale Felder sind strenger. Sie gelten
für jeden wartenden Commit; ein falscher Wert wird nie ignoriert: eine ungültige `authors`-Liste deployt nichts, und jedes `requireVerified` außer `false` gilt als an.

```json
{"projects": ["vercel/site"], "patterns": ["^docs:"], "authors": ["octo-dev"], "requireVerified": true}
```

- `authors`: GitHub-Logins. GitHub ordnet den Login über die E-Mail des Commits zu, die jeder setzen kann; allein
  schützt das also nur vor Versehen.
- `requireVerified`: der Commit hat eine von GitHub geprüfte Signatur. Zusammen mit `authors` muss auch der Committer
  in der Liste stehen (oder GitHubs `web-flow`, der Merge-Knopf). Ein Squash-Merge trägt den Login des PR-Autors: wer
  in dessen Branch pushen kann, gehört dazu.

`deploys autoship status` zeigt, was geprüft wird.

## Hooks rund um einen Start (`hooks.d`)

Ausführbare Dateien `pre-deploy*`, `post-deploy*` und `on-failure*` in `~/.config/deploys/hooks.d` laufen vor und nach jedem Start aus dem Terminal (`DEPLOYS_PLATFORM`, `DEPLOYS_PROJECT`, `DEPLOYS_SHA`, danach `DEPLOYS_STATE` und `DEPLOYS_DEPLOY_ID`); `on-failure` läuft, wenn ein Start von `deploy-changed` selbst fehlschlug. Ein `pre-deploy`-Skript mit Exit-Code ungleich null stoppt diesen Start. Läuft es länger als `DEPLOYS_HOOK_TIMEOUT` Sekunden (Standard 300), wird es beendet. Dateien, die Gruppe oder andere beschreiben dürfen oder die einem anderen Konto gehören, laufen nie; ebenso wenig Symlinks und Sicherungs- oder Restdateien (`*~`, `.bak`, `.orig`, `.swp`, `.disabled`, `.dpkg-*`, `.rpmsave`, `.rpmnew`), und kein Hook läuft, solange der Ordner `hooks.d` für Gruppe oder alle beschreibbar ist. Beispiele und Regeln: [CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd). Nicht zu verwechseln mit `deploys hooks install` (ein Git-Hook im Repo).

Schlüssel aus einem Passwortmanager: `RENDER_API_KEY_CMD='op read op://tresor/render/key'` (jede `<NAME>_CMD` wird nach der Variablen und vor dem Schlüsselbund gefragt). Eigene Mitteilung statt macOS: `DEPLOYS_NOTIFY_CMD` (Text in `DEPLOYS_MESSAGE`).

## JSON und Exit-Codes

`--json` liefert die maschinenlesbare Antwort der meisten Befehle (`changed`, `deploy-changed`, `status`, `list`, `providers`, `config`, `plan`, `verify` und weitere, die volle Liste steht in [CLI.md](CLI.md#json)). `logs`, `explain` und `diff` sind nur Text; `watch --json` gibt sein Ergebnis als eine JSON-Zeile auf stdout aus (`project`, `id`, `phase`, `state`, `url`). Mit `--json` geht ein Fehler trotzdem als Text nach stderr, mit einem Exit-Code ungleich null, und zusätzlich als eine Zeile `{"error":{"code":"…","message":"…"}}` nach stdout. `deploy` und `deploy-changed` lassen diese Zeile weg: ihr stdout enthält nur, was davor schon getan wurde.

`DEPLOYS_CHROME_DIR` nennt den Chrome-Ordner, aus dem `deploys logins` Namen und Ablaufzeiten der Cookies liest (Standard `~/Library/Application Support/Google/Chrome`).

Die Exit-Codes und alle Umgebungsvariablen (`DEPLOYS_READONLY`, `DEPLOYS_NO_GITHUB`, `DEPLOYS_CONFIG`, …) stehen in [CLI.md](CLI.md). Fehlermeldungen: [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md).

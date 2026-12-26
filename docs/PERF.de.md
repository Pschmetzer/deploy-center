# Leistungswächter

> Gekürzte Fassung: Die Abschnitte folgen [PERF.md](PERF.md), manche sind kürzer. Vollständig und maßgeblich ist die englische Seite.

Viele Claude-Code-Sitzungen auf einem Mac gehen gut, bis ein Dutzend davon gleichzeitig `tsc`, `vitest` oder
`next build` startet: Der Speicher läuft voll, macOS swappt, und der ganze Mac hängt. Der Leistungswächter zeigt, wie
voll der Mac ist, und hält schwere Befehle zurück, bis Platz ist. Er beendet nie eine laufende Sitzung.

Deutsche Kurzfassung. Englisch, mit allen Details: [PERF.md](PERF.md)

## Die Anzeige lesen

In der Menüleiste steht neben dem Deploy-Center-Symbol ein Punkt:

| Punkt | Bedeutet | Was tun |
| --- | --- | --- |
| grün | Speicherdruck normal, kein Swappen, Last unter einem Prozess pro Kern. | Alles starten. |
| gelb | Ausgelastet: Speicherdruck auf „warn“, etwas Swappen, mehr als 3 GB Swap belegt, Last über einem Prozess pro Kern, oder die Grenze für schwere Checks ist erreicht. | Schwere Checks warten kurz, bis die Bremse sie durchlässt. |
| rot | Überlastet: Speicherdruck kritisch, Swap fast voll und wächst, Last über 4 pro Kern. | Nichts Schweres mehr lokal starten. Alte Sitzungen archivieren, Arbeit in Cloud-Sitzungen geben. |

Das Menü zeigt darunter den Grund, die drei größten Verbraucher (zum Beispiel „Checks and builds (26) – 7,3 GB“),
wie viele Claude-Code-Sitzungen und schwere Checks laufen und ob ein schwerer Check gerade starten darf.

Im Terminal: `deploys perf status` (mit `--json` für Skripte, die App und das MCP-Werkzeug `deploys_perf`). Abschalten in den Einstellungen → Allgemein → „Auslastung des Macs zeigen“.

Die Stufe, die App, Verlauf und `deploys perf status` zeigen, wechselt erst nach zwei gleichen Messungen des Agenten im Abstand
einer Minute, damit eine kurze Spitze die Menüleiste nicht gelb und wieder grün macht. Rot wegen des Speichers (Druck kritisch,
Swap fast voll, unter 10 % frei) gilt sofort. Sind zwei Messungen hintereinander verschieden, aber beide schlechter (gelb, dann
rot) oder beide besser, gilt die nähere. `perf/status.json` behält die Messung selbst in `levelRaw` und `reasonsRaw`, die Zeile der
Minute in `lr`; Ursachen, Prüfläufe und Builds werden damit notiert. Die Lastbremse unten richtet sich immer nach der Messung.

## Die Lastbremse

`deploys perf gate -- npm run verify` startet den Befehl erst, wenn Platz ist (höchstens 10 Minuten warten). Der
Claude-Code-Hook (`integrations/claude-code/hooks/perf-gate.sh`) macht das automatisch für `tsc`, `vitest`, `eslint`,
`next build`, `playwright`, `npm run verify|test|build|typecheck|lint` und ähnliche. Leichte Befehle laufen sofort.
Bleibt der Mac die ganze Wartezeit rot, startet der Befehl nicht, und Claude bekommt den Hinweis, später oder in einer
Cloud-Sitzung weiterzumachen.

`deploys perf brake pause 30m` hält die Lastbremse eine Weile an (ohne Zeit 1 Stunde, höchstens 24 Stunden): Schwere
Befehle starten dann sofort. Danach ist sie von selbst wieder an; `deploys perf brake on` schaltet sie gleich wieder
ein, `deploys perf brake` zeigt den Stand. Dasselbe geht in Kurzbefehle („Lastbremse anhalten“).

Die Aktion „Wie ausgelastet ist mein Mac?“ in Kurzbefehle liest Stufe, Last, Swap, Temperatur und die wartenden Checks vor
und gibt die Stufe (`green`, `yellow`, `red`, `unknown`) an die nächste Aktion weiter. In einem Kurzbefehl mit diesem Namen
antwortet Siri darauf.

`deploys perf gate [--max-wait 10m] [--fail-open] [--quiet] -- <befehl>` und `deploys perf wait [--max-wait 10m] [--fail-open]`
(ohne Befehl) starten einen schweren Befehl erst, wenn alle Bedingungen gelten: Speicherdruck normal oder „warn“ mit weniger
als 20 MB/min Swap-Ausgabe und mindestens 2 GB freiem Swap; Last unter 1 je Kern (jetzt oder in den letzten fünf Minuten;
läuft keine schwere Prüfung, ist der Speicherdruck normal und der Mac nicht rot, hält die Last allein nicht auf: Warten
würde die Last der übrigen Programme nicht senken, der Erste in der Reihe startet nach dem üblichen Abstand, die Stufe bleibt gelb);
die laufenden schweren Prüfungen wiegen weniger als das Limit (`max(2, Kerne / 4)`); der letzte Start durch die Bremse liegt mindestens 20 s zurück; wartende Befehle starten einer nach dem anderen, der älteste
zuerst (`perf/queue`), ein neuer drängelt sich nicht vor; ein Befehl, der warten musste, braucht zwei Messungen in Folge mit
Platz (`settle`, 10 s Abstand), damit ein kurzer Lastabfall nicht alle Wartenden auf einmal startet.
Nach `--max-wait` startet ein gelber Mac den Befehl trotzdem, ein roter nicht (Exit 75), außer mit `--fail-open`. Ein Fehler
der Bremse selbst lässt den Befehl laufen. Ein gezielter Lauf ist leicht und wartet nur bei Rot: `vitest`, `jest` oder
`playwright test` mit benannten Testdateien oder einem Testnamen (`-t`, `--grep`) und `eslint` auf benannten Dateien,
wenn sonst nichts Schweres im Befehl steht (`deploys perf wait --light` von Hand). Ein voller Testlauf oder Build startet
einen Worker-Pool: Der Hook übergibt `--pool`, und er startet erst, wenn sein erwartetes Gewicht ((Kerne - 1) / 4) zu den
laufenden Prüfungen unter das Limit passt oder keine schwere Prüfung läuft.

Eine Prüfung zählt nach ihrem Gewicht, in Einheiten einer gewöhnlichen Prüfung (etwa vier ausgelastete Kerne): ein Lauf
mit Worker-Pool (`vitest`, `jest`, `playwright`, `next build`) wiegt Worker / 4, aus `--maxWorkers`, `--workers` oder
`-w`, sonst aus den Node-Prozessen darunter, sonst aus der Vorgabe des Runners (Kerne - 1, bei playwright Kerne / 2); ein
`tsc` mit 4 GB Heap oder mehr und jeder Lauf über 4 GB Speicher wiegen mindestens 2, alles andere 1. Ein Lauf ist der
ganze Baum: `npm run test` mit Shell und vitest zählt einmal. `deploys perf status` zeigt die Läufe mit Gewicht. Ebenso zählen
Compiler- und Testläufe außerhalb von node (`cargo build|test|check|clippy|nextest`, `swift build|test`,
`go build|test|vet`, `pytest`, `python -m unittest`, `mypy`, `pyright`, `docker build`, `docker buildx bake`, `deno test`,
`dotnet build|test|publish`, `rspec`, `mix test`, `flutter build|test`, Build- und Testläufe von `gradle` und `mvn`,
`vite|nuxt|astro|ng build`, `vue-tsc`), nicht aber die Hintergrund-Builds eines Editors, Watcher oder wartende
Build-Daemons; sie werden nur gezählt, nie beendet, angehalten oder heruntergestuft.

### Claude-Code-Hook

Der Hook (`integrations/claude-code/hooks/perf-gate.sh`) ist ein `PreToolUse`-Hook für das Bash-Werkzeug und erkennt schwere
Befehle nur als eigene Befehle, sodass `grep tsc` durchgeht. Dazu zählen auch die Formen für Monorepos (`pnpm -r`,
`--filter`, `npm --prefix`, `-w`, `yarn workspace`), `python -m pytest`, `uv run pytest`, `mypy`, `pyright`, `docker buildx build|bake`, `npm install` und Befehle
nach `then` oder `do`. Eine Kopie des Hooks in `~/.claude/hooks` lernt das erst, wenn du sie neu kopierst. `deploys perf hook` druckt den Eintrag für
`~/.claude/settings.json` und ändert nichts: Kopiere das Skript nach `~/.claude/hooks/perf-gate.sh` und trage den Eintrag unter
`hooks.PreToolUse` ein. Das Hook-Timeout ist 660 s, über den 10 Minuten Wartezeit. `DEPLOYS_PERF_GATE=0` schaltet ihn für
eine Sitzung aus. `deploys perf uninstall` entfernt nur den Job; den Hook und seinen Eintrag entfernst du von Hand
([UNINSTALL.de.md](UNINSTALL.de.md)).

## Aufräumen und Mitteilungen

`deploys perf clean` listet verwaiste Dev-Prozesse (alte Checks ohne Elternprozess, Prozesse in gelöschten
Worktrees), `--yes` beendet sie. `deploys perf install --yes` richtet einen launchd-Agenten ein, der jede Minute misst,
bei mehr als 5 Minuten Rot eine Mitteilung mit den größten Verbrauchern schickt und alle 10 Minuten aufräumt (nur
Bericht, mit `--clean` auch beenden). Die wöchentliche Pflege unten löscht dagegen auch ohne `--clean`. Protokoll: `~/.config/deploys/perf/clean.log`.
Der Agent misst mit normaler Priorität, damit die Werte auch bei vollem Mac pünktlich kommen; aufgeräumt wird im Hintergrund. Ein
vor 0.19 eingerichteter Agent bekommt das mit einem weiteren `deploys perf install --yes` (was eingeschaltet ist, bleibt).

## Hängende und verwaiste Prozesse

Alles, was Speicher kostet, gehört zu einer Klasse mit einer Regel: Prüfläufe (Lint, Typecheck, Tests, Builds),
Test-Browser, MCP-Server, `npm exec`-Reste und Dev-Server. `deploys perf reap` zeigt, was hängt oder verwaist ist,
`--all` alle mit Klasse und Einstufung, `--yes` beendet. Selbst beendet (nach `deploys perf install --reap --yes`, alle
5 Minuten, mit Mitteilung) wird nur Eindeutiges: ein Prüflauf, der über 45 Minuten ohne CPU-Fortschritt oder über
90 Minuten läuft (bei Rot kürzer, nie unter 15), und Prozesse, deren Sitzung weg ist. Ungenutzte Dev-Server werden nur
gemeldet. Im Menü unter „Prozesse“ stehen zuerst die hängenden, verwaisten und ungenutzten, dann die größten, jeweils
mit Klasse, Laufzeit, Speicher und „Beenden“. Claude, dein Chrome, Datenbanken, Docker und alles unter einem Editor
oder Debugger werden nie angefasst.

Playwright-Browser, Chrome for Testing und die Headless-Shell gelten als Testbrowser. Verwaiste werden nach 30 Minuten
beendet. Als liegengeblieben gelten sie, wenn sie älter als 1 Stunde sind, seit 15 Minuten keine CPU-Zeit verbraucht haben und
über 500 MB belegen; mit `--headed`, `--ui` oder `PWDEBUG` gestartete werden verschont.

## Docker und andere Verbraucher

`deploys perf consumers` zeigt Docker-Stacks, gebootete Simulatoren und die Größe wachsender Caches (Caches werden nur
gemeldet, nie gelöscht). Im Menü unter „Docker“ hat jeder laufende Stack „Stoppen“ und jeder vom Wächter gestoppte
„Wecken“; `deploys perf stop <stack> --yes` und `deploys perf wake <stack>` machen dasselbe im Terminal. Gestoppt
wird nur mit `docker stop`: Container, Volumes und Daten bleiben. Automatisches Stoppen nach 2 Stunden ohne Benutzung
(bei Gelb 1 Stunde, bei Rot 30 Minuten) ist aus und wird mit `deploys perf install --docker --yes` eingeschaltet;
Stacks unter `"docker": {"always": [...]}` in `~/.config/deploys/perf.json` bleiben immer an.

`deploys perf docker` zeigt die Stacks mit Laufzeit, RAM, CPU und ob sie benutzt werden; `deploys perf stop simulators --yes`
fährt gebootete Simulatoren herunter, außer Xcode oder Simulator.app läuft. Ein Stack ist ein Compose-Projekt, ein
Supabase-CLI-Projekt oder ein einzelner Container. „Benutzt“ heißt: eine TCP-Verbindung zu einem seiner Ports ist offen, seine
CPU liegt über 1 % oder eine Claude-Code-Sitzung arbeitet in seinem Compose-Ordner. Der Docker-VM gibt freien Speicher nur
langsam an macOS zurück; Docker Desktops eigener Resource Saver (er stoppt die VM, wenn kein Container läuft) und ein
niedrigeres Speicherlimit in Docker helfen oft mehr. Caches werden einmal am Tag mit niedriger Priorität gemessen und nur
gemeldet, nie gelöscht.

## Speicherplatz

`deploys disk` zeigt, wohin der Platz geht: Build-Ordner alter Worktrees, Docker, Paket-Caches (npm, pnpm, Yarn,
bun, pip, Homebrew), Xcode, `~/Library/Caches`, Papierkorb, Claude-Code-Verläufe und die Ordner der Claude-App.
Gemessen wird parallel und mit Zeitlimit, das Ergebnis bleibt 6 Stunden gespeichert. `deploys disk free --yes`
räumt unter anderem Build-Ordner und gemergte, unveränderte Worktrees (`deploys clean --docker --worktrees`), npm-,
pnpm-, Yarn- und Homebrew-Cache, alte Xcode DerivedData und temporäre Dateien, nicht mehr verfügbare Simulatoren und
fertige Claude-Worktrees. Von Hand gestartet auch `node_modules` und Build-Ausgaben ruhender Projekte, alte
Claude-Worktrees und Scratch-Ordner sowie alte Claude-Code-Verläufe (gepackt, 7 Tage in `disk/backup/transcripts`);
ohne `--yes` wird nichts gelöscht. Papierkorb, Docker-Volumes und -Container, die Ordner der Claude-App und
`~/.cache/huggingface` bleiben unangetastet. `deploys disk schedule on --yes` lässt den
Lastwächter das automatisch tun, wenn weniger als 100 GB frei sind (`minFreeGB` in `~/.config/deploys/disk.json`).
In der Mac-App: Deploy → Speicher freigeben.

### Was nur per Klick oder `--yes` geht

Jeder dieser Befehle zeigt ohne `--yes` nur seinen Plan (`--json` listet die Einträge mit ihren KB) und ändert nichts:

| Befehl | Was weggeht |
| --- | --- |
| `deploys disk clear sim-runtimes` | Simulator-Runtimes, die nicht die neueste ihrer Plattform sind (`xcrun simctl runtime delete`); die neueste bleibt. Nicht, solange Xcode oder xcodebuild läuft. |
| `deploys disk clear docker-volumes` | `docker volume prune -f`: Docker-Volumes, die kein Container benutzt, **samt ihren Daten** (etwa die Datenbank eines Projekts, dessen Container entfernt wurden). Volumes bestehender Container, auch gestoppter, bleiben. |
| `deploys disk clear hf-old` | Im Hugging-Face-Hub-Cache die Revisionen, die keine Datei in `refs/` nennt, und die Blobs, auf die nur sie zeigen. Ein Ordner mit laufendem Download (`*.incomplete`) bleibt. |
| `deploys disk clear installers` | `.dmg`, `.pkg`, `.xip` und `.ipsw` in Downloads, Schreibtisch und Dokumente (drei Ordner tief), älter als 14 Tage und nicht eingebunden. **In den Papierkorb.** |
| `deploys disk clear app-leftovers` | Einträge in `~/Library`, die nach einer Bundle-ID benannt sind, deren Hersteller keine App mehr auf dem Mac hat; nur was 30 Tage niemand geändert hat und kein Prozess offen hat (`lsof`). Nie `com.apple.*`, Deploy Center oder Claude, nie Kommandozeilen-Werkzeuge (`com.vercel.*`, `org.swift.*`, `org.nodejs.*` und IDs, die ein Programm im `PATH` nennen), nie IDs in `"leftoverKeep"` in `disk.json`. **In den Papierkorb.** |
| `deploys disk clear mail-downloads` | Einträge im Ordner `Mail Downloads` von Mail, älter als 30 Tage: Kopien geöffneter Anhänge; die Mails behalten sie. |
| `deploys disk clear ios-leftovers` | Ordner in `~/Library/Developer/Xcode/<platform> DeviceSupport` außer dem neuesten jeder Plattform und `.ipsw`-Dateien in `~/Library/iTunes`. |
| `deploys disk clear xcode-archives` | Archive in `~/Library/Developer/Xcode/Archives`, älter als 90 Tage. **In den Papierkorb.** |
| `deploys disk clear ios-backups` | Listet die iPhone-Backups mit Gerät, Modell und Datum. `--yes` allein wird abgelehnt: `--yes --only <folder>` legt eines in den Papierkorb, nicht während ein Backup läuft. |
| `deploys disk clear logs` | Dateien in `~/Library/Logs` (auch DiagnosticReports), älter als 14 Tage. |
| `deploys disk clear media-caches` | Render- und Proxy-Dateien von Final-Cut-Pro-Mediatheken und Vorschauen von Lightroom-Katalogen, an denen 30 Tage (`DEPLOYS_MEDIA_DAYS`) nichts geändert wurde; nicht, solange die App läuft. Die App erzeugt sie beim Öffnen neu; Proxys und Smart-Vorschauen nur, solange die Originalmedien erreichbar sind (nicht bei einer getrennten Platte). |
| `deploys disk clear ai-models` | Nur angezeigt: Ollama-, LM-Studio-, Torch-, Whisper- und Hugging-Face-Modelle, jeweils mit dem Befehl ihres eigenen Werkzeugs. `--yes` wird abgelehnt. |

Was in den Papierkorb geht, macht erst Platz, wenn er geleert wird (`deploys disk clear trash --yes`); das Ergebnis sagt,
wie viel dorthin ging (`trashedKB`). Mit `deploys disk auto-all on` läuft die Automatik mindestens einmal am Tag und nimmt alles, was `disk free` von Hand
nimmt, dazu `installers`, `mail-downloads`, `logs`, ruhende und gemergte Claude-Worktrees, `repo-copies`, `app-copies`
und wöchentlich `dedupe`; alles andere hier geht nur per Klick oder `--yes`. Die App zeigt sie unter „Entscheidest du“;
Backups und KI-Modelle öffnen eine Liste („… zeigen“), und jedes Backup fragt vor dem Löschen noch einmal.
[PERF.md](PERF.md#installers-app-leftovers-mail-ios-logs-ai-models) hat die Einzelheiten.

### Routinepflege (wöchentlich)

```bash
deploys perf maint [--json]     # was die wöchentliche Pflege auf diesem Mac täte
deploys perf maint --yes        # jetzt ausführen
```

Einmal pro Woche, wenn der Mac grün ist, erledigt der perf-Agent die Pflege, für die man sonst eine Aufräum-App
nimmt, abgekoppelt und mit niedrigster Priorität (`taskpolicy -b`, sonst `nice 19`). Nur was von selbst wiederkommt:
eigene Logs über 1 MB werden zu `<Name>.log.1`; bei Docker oder OrbStack, nur wenn die Engine schon läuft (OrbStack
wird dafür nie gestartet, `docker context` wählt die Engine), Build-Cache älter als 7 Tage, hängende Images und
Images aus einer Registry, die kein Container nutzt, älter als `dockerImageDays` (30); selbst gebaute Images bleiben (mit
Dockers containerd-Image-Store, der sie nicht unterscheiden kann, geht kein ungenutztes Image), nie Container oder Volumes; Xcode-DerivedData,
die 7 Tage unverändert sind, und `xcrun simctl delete unavailable` (nicht während Xcode, ein Build oder der Simulator
läuft); `pnpm store prune`, `npm cache verify`, `uv cache prune`, `brew cleanup --prune=30`; Claude Codes eigene Reste älter als `claudeDays` (30): `~/.claude/debug`, `shell-snapshots`, `todos` und `file-history` beendeter Sitzungen, nie die einer laufenden; Time Machine lässt aus, was von selbst
wiederkommt (`tmutil addexclusion`, ohne Administrator; die Ordner bleiben): `node_modules`, `.next`, `.turbo` und
`.build` in den Clean-Wurzeln und den Repos laufender Sessions, DerivedData, Simulator-Caches, `~/.npm`, der
pnpm-Store und `~/.cache`. Ein per `worktreeDeps` geklontes `node_modules` wird sofort ausgelassen. Ergebnis in `perf/maint.json` und
`perf/maint.log`. `"maintenance": {"enabled": false}` in `perf.json` schaltet sie ab.

## Entlasten bei Speicherdruck

`deploys perf install --clean --shed --yes` schaltet es ein (Standard: aus), `deploys perf shed` zeigt, was gerade
gestoppt würde. Wird der Speicher knapp (Speicherdruck „warn“, Swappen, wenig freier Speicher oder Swap; hohe Last
allein zählt nicht), stoppt der Agent höchstens alle 5 Minuten bis zu 3 Dev-Server (`next dev`, `vite` …), die
niemand mehr braucht: deren Claude-Sitzung archiviert ist, deren Sitzung fertig ist und an deren Port seit
30 Minuten kein Client hing, oder die ohne Sitzung, Terminal und Claude-Prozess 30 Minuten unbenutzt sind. Dazu
ungenutzte Docker-Stacks ohne Datenbank. Jeder Stopp kommt als Mitteilung und ins Protokoll. Nie gestoppt: Claude,
Chrome, Datenbanken, launchd-Jobs. Das hilft über Spitzen; ist der Mac den ganzen Tag voll, gehören Sitzungen in die
Cloud.

### Dev-Server fertiger Arbeit

`deploys perf install --clean --shed --stop-finished --yes` stoppt unabhängig von der Last Dev-Server, deren
Claude-Sitzung archiviert oder fertig ist oder deren Branch-PR gemergt oder geschlossen ist, nach 10 Minuten Karenz,
mit Mitteilung und Protokolleintrag. `deploys perf finished` zeigt sie vorher.

### MCP-Server

`deploys perf mcp` zeigt die MCP-Server aller Claude-Code-Sitzungen nach Name: Prozesse, Speicher, in wie vielen
Sitzungen, und wie oft ihre Tools in den letzten 7 Tagen aufgerufen wurden (aus den Sitzungsverläufen, nur lesend).
Dazu ein Vorschlag, wo ein Server aus sein könnte. Geändert wird nichts; Abschalten entscheidest du. Die Mac-App zeigt
dasselbe im Leistungs-Panel.

### Apps beenden

Einstellungen → Allgemein → „Ausgewählte Apps beenden, wenn der Mac überlastet ist“ (Standard: aus) zeigt die
laufenden Apps mit ihrem Speicher und einen Vorschlag „Nicht benötigt?“ zum Übernehmen mit einem Klick. Deploy Center
muss laufen, und Entlasten (`--shed`) muss an sein. Beendet wird nur bei Rot mit Speicherdruck seit 5 Minuten, nachdem das Entlasten oben seine Chance hatte,
eine App nach der anderen, die größte zuerst, nur im Hintergrund und mindestens 30 Minuten unbenutzt, und nur wie ⌘Q:
Mit ungesicherten Dokumenten bleibt die App offen. Optional auch ihre fensterlosen Helfer (nur TERM, nie Systemdienste
oder launchd-Jobs). Jede App kommt als Mitteilung mit Name und Speicher und ins Protokoll. Nie: Claude, Terminal,
iTerm, Xcode, Simulator, Finder, Deploy Center. `deploys perf clean` zeigt, was beendet würde.

### Niedrigere Priorität für schwere Prüfungen

`deploys perf gate` startet schwere Befehle bei Gelb oder Rot mit niedriger Priorität (`taskpolicy -b`);
`"lowPriority": false` in `perf.json` schaltet das ab. Der Agent (`deploys perf install`) stuft auch schon laufende
Prüfungen herab, auch solche, die ohne Bremse gestartet wurden: bei Gelb oder Rot bekommt jeder Prozess eines Prüflaufs
(Runner und Worker) jede Minute `taskpolicy -b -p <pid>`; bei Grün gibt `taskpolicy -B -p <pid>` die volle Priorität
zurück. Wo `taskpolicy` einen laufenden Prozess nicht ändern kann, gilt `renice -n 10` (nur herab). `perf/lowered.tsv`
merkt sich das, geprüft über die Startzeit; geschützte Prozesse (Claude, Xcode, Datenbanken) bleiben unberührt.

### Prüfläufe anhalten, solange die Last rot ist

Mit `deploys perf install --pause-checks --yes` (oder `"pauseChecks": {"enabled": true, "maxMin": 10}`) hält der Agent
Prüfläufe an (SIGSTOP für jeden Prozess des Laufs), solange die Last über `redLoadPerCore` (4 je Kern) liegt; der älteste
Lauf läuft weiter. Fällt die Last unter 3/4 davon, geht jede Minute ein angehaltener Lauf weiter (SIGCONT), unter
`maxLoadPerCore` alle. Nach `maxMin` (10) Minuten geht ein Lauf immer weiter und wird nicht noch einmal angehalten; jede
Pause und jedes Fortsetzen nach `maxMin` steht im Journal und in `clean.log`. `deploys perf resume --yes` setzt alle sofort
fort. Eine Pause spart CPU, keinen Speicher, und hält auch die Claude-Code-Sitzung an, die auf den Check wartet: `maxMin`
unter dem Timeout des Bash-Werkzeugs halten oder es aus lassen.

## Gemeinsamer Build-Cache (Turborepo Remote Cache)

`deploys build-cache` richtet einen Remote-Cache ein, den dieser Mac, die Claude-Code-Cloud-Sessions und die Nachtläufe teilen: ein Build oder Test, der einmal irgendwo lief, ist überall sonst ein Treffer. Zwei Wege kosten nichts:

- **Vercel Remote Cache**: auf jedem Vercel-Tarif kostenlos, mit Fair Use (Hobby etwa 100 GB Uploads im Monat), auch für Repos, die nicht bei Vercel laufen. `deploys build-cache setup vercel --team <slug>` (bei Hobby der Slug des eigenen Kontos), dann ein Vercel-Zugangstoken: `pbpaste | deploys build-cache set-token`.
- **Ein eigener Server**, z. B. das quelloffene `ducktors/turborepo-remote-cache` (Docker, lokale Platte oder S3) auf einem Rechner, den du ohnehin hast: `deploys build-cache setup self --url https://cache.example.com [--team <name>]`, dann sein Token genauso.

Je Repo: `deploys build-cache on <owner/repo>` (oder `--all` für die Repos der nächtlichen Prüfung), `off` genauso. `deploys build-cache check [<ordner>]` sagt, ob ein Repo ihn nutzen kann: Turborepo mit einer `turbo.json`, deren Tasks ihre `outputs` nennen; eine reine Next.js-App bekommt eine `turbo.json` zum Einfügen (`next build` hat keinen eigenen Remote-Cache; Turborepo cacht `.next/**` ohne `.next/cache/**`).

- **Auf diesem Mac**: `deploys build-cache exec -- npx turbo run build` (das Repo aus dem `origin` des Ordners, oder `--repo`). Das Token kommt aus dem Schlüsselbund nur in die Umgebung dieses einen Befehls.
- **In Cloud-Sessions**: `deploys build-cache cloud` listet, was in der Umgebung zu setzen ist: `TURBO_TEAM` (und `TURBO_API`) als Variablen, `TURBO_TOKEN` nur als Platzhalter, und das echte Token als Netzwerk-Secret für den Host des Caches (`api.vercel.com`), das der Proxy in die Anfragen setzt. Die nächtlichen Volltests (`deploys nightly-tests`) nutzen ihn, wenn das gesetzt ist.
- **Das Token** liegt im Schlüsselbund (Dienst `deploy-center-build-cache`) oder in `DEPLOYS_BUILD_CACHE_TOKEN`; es wird nie ausgegeben, nie ins Repo geschrieben, nie ins Journal. `deploys build-cache env <owner/repo>` gibt die Variablen ohne es aus.

## Warnungen, bevor es eng wird

```bash
deploys perf warn                     # was jetzt gilt; eine Schätzung heißt auch so
deploys perf warn quiet 22-7          # keine Meldung von 22:00 bis 6:59 (off: immer)
deploys perf warn off                 # keine Meldungen (on ist der Standard)
deploys perf warn red-message on      # nach 15 Minuten Rot eine Nachricht über `deploys notify` (ab Werk aus)
```

Der Perf-Agent sieht sich seine eigenen Minutenzeilen an und meldet mit der Ursache:

| Schlüssel | Wann |
| --- | --- |
| `red-soon` | Schätzung: eine Gerade durch die letzten 10 Minuten von Last oder freiem Speicher erreicht die rote Grenze in höchstens 15 Minuten |
| `throttle-soon` | Schätzung: die CPU wird pro Minute über 2 °C wärmer und hat 65 °C oder mehr (braucht die Temperatur der App) |
| `throttled` | macOS bremst die CPU, oder ihr Wärmezustand ist ernst |
| `disk-full` | Schätzung von `deploys disk history`, 14 Tage oder weniger; die Meldung selbst kommt von `deploys disk` (unter 7 Tagen) |
| `unusual` | Last oder Swap sind mehr als doppelt so hoch wie sonst an diesem Wochentag um diese Zeit (Median aus mindestens 3 Wochen in `hourly.jsonl`) |
| `leak` | ein Prozess, der 60 Minuten lang nur wuchs, um 300 MB und ein Fünftel: Name, Alter, MB pro Stunde |
| `restart` | 4 Stunden lang Swap über `maxSwapUsedMB`: ein Neustart leert ihn |
| `free` | 10 Minuten grün nach einer Stunde, in der meist viel los war: gute Zeit für die vollen Tests |
| `battery` | der Akku leert sich 10 Minuten lang, obwohl der Mac am Netz hängt: das Ladegerät gibt zu wenig |
| `agent-gap` | der Agent lief 15 Minuten oder länger nicht, obwohl der Mac wach war |

Eine Meldung kommt, wenn eine Warnung anfängt, nicht solange sie dauert. Was in derselben Minute anfängt, ist eine Meldung, und
dieselbe Ursache wird höchstens alle 30 Minuten gemeldet. In den Ruhezeiten (`DEPLOYS_CONTROL_QUIET`, wenn nichts eingestellt ist)
kommt nichts; was dann noch gilt, wird danach gemeldet. Steht der Agent selbst still, sagen es `deploys perf status` und
`deploys perf warn` mit dem Befehl, der ihn startet. Warnungen sind Hinweise: Nichts wird beendet, angehalten oder verschoben, und
keine Grenze wird geändert.

`"warn"` in perf.json: `enabled`, `quiet`, `everyMin` (30), `redMessage`, `redAfterMin` (15) und `off`, eine Liste der Schlüssel, die
du nicht willst (`["free", "unusual"]`).

## Ist der Mac noch so schnell?

```bash
deploys perf bench                    # 50 Sekunden volle Last und eine Punktzahl; nur solange der Mac grün ist
deploys perf bench --pad on           # dasselbe mit Kühlpad (der Schalter in der App zählt auch)
deploys perf bench history            # die Läufe, der beste aus 90 Tagen, mit und ohne Pad
deploys perf bench monthly on         # einmal im Monat von selbst, am Netz und wenn sonst wenig läuft (ab Werk aus)
deploys perf battery                  # Ladezyklen und Kapazität je Woche, und ob er sich am Netz leert
```

Die Last ist jedes Mal dieselbe Rechnung: 5 Sekunden auf einem Kern, dann 45 auf allen. Die Punktzahl zählt, was alle Kerne pro
Sekunde schafften; „left at the end“ vergleicht die letzten 10 Sekunden mit den ersten 10 und zeigt, was die Wärme kostet. Ein Lauf
notiert auch die macOS-Version, Netz oder Akku, die Temperatur davor, die höchste bis drei Minuten danach und die Sekunden bis
80 °C. Die App schreibt die Temperatur einmal pro Minute auf, genauer ist diese Zeit also nicht. Die Punktzahlen zweier
verschiedener Macs sagen wenig übereinander. Die Werte stehen in `perf/bench.jsonl` und `perf/battery.jsonl`. Die Warnung `battery`
meldet, wenn sich der Akku zehn Minuten lang leert, obwohl der Mac am Netz hängt.

## Docker-Stacks über die Zeit

```bash
deploys perf stacks                   # je Stack: jetzt, im Mittel, höchstens, Stunden, wächst er (--days 1 bis 14)
```

Solange Docker läuft, notiert der Perf-Agent alle 10 Minuten, wie viel Speicher jeder Stack hält (`perf/stacks.jsonl`, 14 Tage). Daneben
steht, was Docker und seine virtuelle Maschine dem Mac nehmen; das bleibt hoch, auch wenn ein Stack beendet ist. Darunter: offene
Simulatoren und Test-Browser mit Speicher und Alter und die Trefferquote des gemeinsamen Build-Caches. Dafür bittet
`deploys build-cache exec` Turborepo um seine Zusammenfassung (`TURBO_RUN_SUMMARY`, Dateien unter `.turbo/runs` im Repo); behalten
werden nur Zahlen und der Name des Ordners.

## Was woanders laufen könnte

```bash
deploys perf cloud                    # in die Cloud verschobene Sitzungen, Build-Zeiten, Strom, ein Vorschlag (--days 30)
deploys perf cloud price 0.30         # der Preis einer kWh, für die Stromkosten (off: keiner)
```

- **Verschobene Sitzungen**: die, die `deploys cloud-move` gebeten hat und die an einem späteren Tag hier keine CPU mehr brauchten. Was das
  sparte, kann dieser Mac nicht messen; die Schätzung ist ein weiterer Tag wie ihr letzter hier, in CPU-Minuten und GB-Stunden.
- **Build-Zeit**: der Median der lokalen Builds neben dem beim Hoster, für Projekte, die wie ihr Ordner heißen.
- **Strom**: kWh aus den Watt, die der Mac meldet, für die Stunden, in denen er es tat.
- **Vorschlag**: Brauchten bis zu drei offene Sitzungen, die nichts von diesem Mac benötigen, 40 % oder mehr der CPU-Zeit von heute, steht
  es da, mit dem Befehl `deploys cloud-move`. Verschoben wird dadurch nichts.

## Einstellungen

`~/.config/deploys/perf.json`, jeder Schlüssel ist optional:

```json
{
  "maxLoadPerCore": 1.0, "redLoadPerCore": 4, "maxSwapUsedMB": 3072,
  "maxSwapoutMBPerMin": 20, "redSwapoutMBPerMin": 50,
  "minSwapFreeMB": 2048, "redSwapFreeMB": 1536,
  "maxChecks": 0, "maxWait": "10m", "stagger": 20, "pollEvery": 10, "settle": 2,
  "clean": false, "lowPriority": "busy", "notifyAfterMin": 5, "notifyEveryMin": 30, "worktreeDeps": true,
  "reap": { "enabled": false, "limitMin": 45, "hardLimitMin": 90, "stallMin": 15, "stallMB": 500,
            "devserverIdleMin": 120, "perCommand": { "playwright": 120 } },
  "shed": { "enabled": false, "idleMin": 30, "maxPerRun": 3 },
  "stopFinished": { "enabled": false, "graceMin": 10 },
  "pauseChecks": { "enabled": false, "maxMin": 10 },
  "quitApps": { "enabled": false, "apps": [], "idleMin": 30, "helpers": false },
  "docker": { "autoStop": false, "always": [], "idleMin": 120, "idleMinYellow": 60, "idleMinRed": 30 },
  "maintenance": { "enabled": true, "everyDays": 7, "dockerImageDays": 30, "claudeDays": 30 },
  "warn": { "enabled": true, "everyMin": 30, "redMessage": false, "redAfterMin": 15, "off": [] },
  "bench": { "monthly": false }, "energy": { "pricePerKWh": 0.30 }
}
```

Wichtig: `maxChecks: 0` heißt `max(2, Kerne / 4)`, gemessen als Gewicht, nicht als Zahl der Prozesse. Ein Swap-Verbrauch ab `maxSwapUsedMB`
macht die Stufe gelb, hält schwere Befehle aber nicht an: macOS hält Swap stundenlang belegt, nachdem der Druck weg ist.
Angehalten wird erst durch die Swap-Ausgabe und den freien Swap.

`worktreeDeps` (an, außer `false`): Wenn sich eine Session-Datei ändert, sonst alle 30 Minuten, schaut der perf-Agent in die Git-Worktrees der Repos, in denen die
laufenden Claude-Code-Sessions arbeiten. Ein Worktree vom letzten Tag ohne `node_modules` bekommt die des
Haupt-Checkouts als APFS-Klon (`deploys worktree-deps`): kein eigenes `npm install`, kein zusätzlicher Platz. Nur bei
byte-gleichen Lockfiles, nur auf macOS, nicht wenn der Mac rot ist, höchstens 5 pro Minute, jeder Worktree einmal.

## Nachtfenster für schwere lokale Läufe

Was die Lastbremse tagsüber zurückhält und nur dieser Mac kann (Xcode-Builds, volle Tests der Mac-Apps), kann auf die Nacht warten: `deploys night-queue add -- xcodebuild -scheme MyApp test` im Ordner des Projekts (oder `--dir`, `--name`, `--timeout <minuten>`, Standard 180) stellt es in eine Warteschlange. `deploys night-queue schedule on` startet sie jede Nacht, wenn das Fenster aufgeht (01:00-06:00, `window` ändert es); `deploys night-queue run --yes` startet sie von Hand (`--now` auch außerhalb des Fensters).

- **Nacheinander, mit dem ganzen Mac**: die Lastbremse ist für diese Läufe aus (`DEPLOYS_PERF_GATE=0`), der Mac bleibt wach (`caffeinate`), und ein Lauf, für dessen Repo der Build-Cache an ist (`deploys build-cache`), nutzt ihn. Ein neuer Lauf startet nur, solange das Fenster offen ist; der Rest wartet auf die nächste Nacht. Ein Lauf endet nach seinem Zeitlimit.
- **Ergebnisse im Journal**: eine Zeile je Lauf (Plattform `local`, der Name des Laufs, `ok` oder `failed`); die Ausgabe liegt als Log unter `night-queue/logs/` im Konfigurationsordner. `deploys night-queue` listet die Warteschlange und die letzten Ergebnisse. Eine Mitteilung nur, wenn ein Lauf fehlschlug.
- **Ein Fehler wird zum Fix-Auftrag**: ein Prompt mit dem Befehl und dem Ende seines Logs (Secrets maskiert) unter `night-queue/fixes/`, und für einen Ordner auf GitHub eine einmalige Aufgabe von `deploys tasks`, die der Aufgaben-Job mit dem gerade aktiven Account an Claude schickt. `deploys night-queue autofix off` lässt nur die Datei.
- Derselbe Befehl im selben Ordner steht nur einmal in der Warteschlange. Die Warteschlange deployt, mergt und pusht nichts.

## Die App

Die Stufe hat auch eine Form: grüner Punkt, gelbes Dreieck, rotes Quadrat; ein grauer Ring heißt, dass es gerade keine Stufe gibt, und das Menü sagt warum (noch nichts gemessen, letzte Messung älter als 3 Minuten, oder sie nennt keine Stufe). Einstellungen → Allgemein zeigt auf Wunsch die Last pro Kern als Zahl statt des Punkts.

Die Anzeige „Mac: …“ im Hauptfenster nennt die Stufe und bei Last, was am meisten wiegt (den schwersten Check, bei Speicherdruck den größten Prozess), dazu die Lastspitzen der letzten 30 Minuten als kleine Linie, die Last, den Speicherdruck nach macOS und das Alter der Messung. Die Pfeile vergleichen die letzten 5 Minuten mit den 20 davor. VoiceOver liest zu jedem Diagramm Höchstwert, Grenze und Lücken vor und spielt es als Audiograph.

Das Menüleisten-Symbol hat den Punkt von oben; das Menü zeigt Grund, Verbraucher, Sitzungen und je laufendem Docker-Stack und auffälligem Prozess einen Eintrag zum Stoppen. Ohne Klick passiert nichts.

Das Fenster hinter „Mac: …“ im Hauptfenster zeigt vier Anzeigen (Speicher, Last pro Kern, Swap, freie Platte) in den
Farben der Grenzen des Wächters, die letzten 60 Minuten als kleine Verläufe mit den Grenzen als gestrichelte Linien
und die größten Verbraucher als Balken. Der Verlauf kommt vom Agenten: eine Zeile pro Minute in
`perf/history.jsonl`, die letzten 24 Stunden bleiben. Ein Schalter über den Verläufen wählt 1, 6 oder 24 Stunden; ein
Farbstreifen zeigt die Stufe jeder Minute, und beim Überfahren steht, was den Mac in dieser Minute gefüllt hat. Jede
Zeile enthält außerdem Speicherdruck, Swap-Rate, Check-Gewicht, ob ein schwerer Befehl starten durfte, die Zahl der
Claude-Code-Sitzungen, die Spitzen von Last und Swap seit der letzten Zeile (`pk`; jede Statusabfrage notiert ihre Werte
in `perf/peak.tsv`) sowie die größten Gruppen (`g`) und Prozesse (`top`). Ältere Zeilen haben nur die ersten sieben
Felder; die Verläufe kommen mit beiden zurecht.

`t` einer Zeile ist UTC, `tz` sind die Minuten, die dieser Mac voraus war. Nach einer Zeit ohne Zeile sagt die nächste, wie lange
(`gap`, Sekunden) und warum (`gw`): `sleep` (Ruhezustand), `restart` (Neustart) oder `agent`, wenn der Mac wach war und der Agent
nicht lief. `clk` sagt, um wie viele Sekunden die Uhr verstellt wurde; ging sie eine Zeit lang um eine Stunde oder mehr falsch,
kommt der Verlauf von davor zurück, sobald sie wieder stimmt. `tc`, `fan` und `th` sind Temperatur (°C), Lüfter (U/min) und der
Wärmezustand von macOS aus `perf/thermal.jsonl` der App; `null`, wenn es in den letzten 150 Sekunden keinen Wert gab.

Mit den Messfühlern hat jede Zeile auch diese Schlüssel; `null` heißt immer „kein Wert“, nie 0. Alles wird ohne `sudo` gelesen:

| Schlüssel | Was | Woher |
| --- | --- | --- |
| `cu` `cs` `ci` | CPU für Programme, für das System, frei, in % über eine Sekunde | `iostat` |
| `gpu` | am stärksten belegte Grafikeinheit, % | `ioreg` |
| `cmp`, `pi` `po` | MB im Speicher-Kompressor; MB pro Minute ein- und ausgelagert | `vm_stat` |
| `dr` `dw`, `ni` `no` | MB pro Sekunde gelesen und geschrieben; herein und hinaus über WLAN und Kabel (das VPN nicht doppelt) | `ioreg`, `netstat` |
| `np` `nt`, `up` | Prozesse, Threads (alle 5 Minuten), Sekunden seit dem Start | `ps`, `top`, `sysctl` |
| `bat` `ac` `bw` `sw` | Akku %, 1 am Netz, Watt in den Akku (+) oder heraus (-), Watt des ganzen Macs | `ioreg` |
| `lim` | Tempogrenze der CPU in %; 100 ist keine Grenze, `null`, wo macOS nichts sagt (oft bei Apple-Chips) | `pmset -g therm` |
| `spot` `tm` `xp` | CPU von Spotlight, Time Machine und XProtect, % eines Kerns | `ps` |
| `sim` `tb` | offene Simulatoren und Test-Browser (alle 5 Minuten; Alter und MB von jedem in `perf/open.json`) | `ps` |
| `own` | CPU-Millisekunden, die der vorige Lauf des Agenten brauchte, mit allem, was er startete | `times` |

Raten sind der Mittelwert seit der vorigen Zeile, `null` nach einer Lücke über 5 Minuten oder einem Neustart. Einmal am Tag kommt
eine Zeile in `perf/sizes.jsonl` dazu (zwei Jahre): am Vortag auf die Platten geschriebene MB (`ssdMB`), über das Leben der SSD
geschriebene TB (`ssdTotalTB`, nur mit installiertem `smartctl`), die Größe aller Docker-Images und des Build-Caches von Docker
(nur solange Docker läuft) und die Build-Caches aus `perf/caches.json`.

Solange der Mac gelb oder rot ist, sieht der Agent alle 5 Sekunden statt einmal pro Minute nach Last und Swap (wenige
Millisekunden je Blick); die Zeile der Minute behält die Spitzen (`pk`). `schema` in `perf/status.json` ist die Version dieser
Dateien (2).

Der Agent schreibt `perf/hourly.jsonl` (eine Zeile je abgeschlossener Stunde, 90 Tage) und `perf/daily.jsonl` (eine Zeile je Tag
nach dem Kalender dieses Macs, `d`, zwei Jahre). Außer den Feldern unten hat jede `miss` (Minuten ohne Zeile) mit den Gründen in
`why` und `st`: kleinster, mittlerer und größter Wert und P95 von Last, Swap, freiem Speicher, Checks, Auslagerungsrate,
Temperatur, Lüfter, `ci`, `gpu`, `dr`, `dw`, `sw`, `bat` und `lim`. Ein Tag, der aus seinen Stunden zusammengesetzt ist, weil die Minuten weg sind, hat kein P95 (`null`).
`deploys perf uninstall` kopiert das Gemessene zuerst nach `perf/archive/<Datum>/`; die fünf neuesten Kopien bleiben, die Dateien
selbst werden nicht gelöscht.

7 und 30 Tage erscheinen, sobald `perf/hourly.jsonl` eine Stunde enthält, die die App lesen kann. Je Zeile liest sie `t`
(Beginn der Stunde), `n` (gemessene Minuten), `y` und `r` (Minuten gelb und rot), alle vier nötig, dazu `lpc` (mittlere
Last pro Kern), `pk` (`l`, `s`: Spitze von Last und Swap-MB), `swap`, `free` (kleinster Wert), `checks` und `g`
(mittlere MB je Gruppe).

Wo nichts gemessen wurde, haben Verläufe, Streifen und Summen eine Lücke; ein Sensor ohne Wert fehlt und wird nie als 0
gezeichnet.

Linien in den Verläufen markieren Deploys, Speed-Runden und gestartete Sitzungen, wann die Bremse 3 Minuten oder länger zu
war (nicht über Tage), was der Wächter beendet hat, was pausiert oder beendet wurde, gestoppte Docker-Stacks (aus
`perf/clean.log` und `perf/relief-history.json`) und den letzten Neustart des Macs; die Legende zählt sie. Die Zeit, in der
die Lastbremse von Hand pausiert war, ist schraffiert (die letzte Pause; ältere hinterlassen keine Spur). Ein Klick auf eine
Spitze zeigt, was dann lief: Stufe, Last, Swap, Speicherdruck, Checks, Bremse, Sitzungen, die größten Prozesse und Gruppen
und was in den 5 Minuten davor und danach geschah. Der Klick nimmt den höchsten Wert in der Nähe; noch ein Klick schließt es.

Warten schwere Befehle an der Bremse, zeigen Panel und Fenster sie mit Platz in der Schlange, Wartezeit, Grund und geschätzter Dauer (danach, wie lange die Bremse in den letzten 24 Stunden zu war). Ist der messende Agent älter als die App, steht das dort mit dem Weg zum Aktualisieren. „Mac entlasten“ misst 30 Sekunden nach einem Klick neu und zeigt vorher und nachher; die Liste „Nie vorschlagen“ hat Datum und Grund und fragt nach 30 Tagen, ob der Eintrag noch nötig ist.

### Das Leistungsfenster

⌥⌘P (oder der Fenster-Knopf im Panel) öffnet dieselben Verläufe in groß, dazu Kacheln für heute (Minuten gelb und rot,
höchste Last und höchster Swap, wie lange die Bremse am längsten zu war, wie oft du entlastet hast), den Tag in einer Zeile
(Stufe, Deploys, gestartete Sitzungen, ein Neustart), den Speicher der Gruppen als gestapelte Fläche, die Woche als
Heatmap (Wochentag mal Stunde, mittlere Minuten gelb und rot) und eine Tabelle aller Zeilen mit Filter. „Vergleichen
mit“ zeichnet gestern oder den gleichen Wochentag der Vorwoche als blasse Linie; das braucht `perf/hourly.jsonl`. Der
Export schreibt jede Zeile des Zeitraums als CSV oder JSON; ein fehlender Sensor ist ein leeres Feld oder fehlt.

„Datei abspielen …“ zeigt eine `history.jsonl`, auch von einem anderen Mac, als wäre ihre Zeit jetzt: in Anzeige, Menü, Panel und Fenster, mit Regler und Abspielknopf. Unbekannte Prozessnamen werden immer ersetzt wie im Demo-Modus. Es ändert sich nur die Anzeige: Was von selbst handelt, liest weiter die echten Werte, und die Knöpfe zum Beenden sind bis „Wiedergabe beenden“ ausgeblendet.

### Mac entlasten

Solange der Mac überlastet ist (Last pro Kern über `maxLoadPerCore`, Speicherdruck oder Auslagern, oder macOS meldet
die Temperatur „ernst“ oder schlimmer), zeigt das Fenster „Mac entlasten“: eine kurze Liste, sortiert nach dem, was
gegen die Ursache hilft (bei Speicherdruck freier Speicher, bei hoher Last oder Hitze freie CPU), jede Zeile mit dem,
was sie freigibt, und einem Knopf. Ohne Klick passiert nichts; „Jetzt entlasten“ führt die angehakten Zeilen nach einer
Bestätigung aus, die sie auflistet.

- Apps, seit 15 Minuten nicht im Vordergrund, mit 300 MB oder 10 % CPU: Beenden wie ⌘Q (dasselbe Beenden wie oben).
- Dev-Server und Test-Browser ohne Terminal, Checks und `npm exec` ohne Claude-Code-Sitzung darüber: Pausieren
  (SIGSTOP für den Baum) oder Beenden. Was auf einem Port lauscht (die meisten Dev-Server), MCP-Server, alles mit
  Terminal und Checks unter einer Sitzung: nur Beenden.
- Ungenutzte Docker-Stacks: Stoppen. Die geschäftigste wartende Claude-Code-Sitzung: Pausieren ohne Terminal, sonst
  „Beenden …“ mit der üblichen Rückfrage.
- Spotlight, Time Machine, Foto-Analyse, Downloads, iCloud Drive: nur ein Hinweis, was du tun kannst.

Nie vorgeschlagen: die App vorne, Claude, Terminals, Xcode, Simulator, Finder, Dock, Apps von macOS, Deploy Center und
die Apps unter „Nie vorschlagen …“ (`"quitApps": {"neverSuggest": [...]}` in `perf.json`). Pausieren gibt CPU frei,
keinen Speicher. Pausiertes steht mit „Fortsetzen“ in der Liste und läuft von selbst weiter: eins pro Minute, sobald
der Mac 10 Minuten ruhig ist, spätestens nach 30 Minuten, und alles, wenn Deploy Center beendet wird oder nach einem
Absturz neu startet. Der Agent setzt nach 30 Minuten ebenfalls fort (`perf/relief-paused.json`); `deploys perf resume
--yes` setzt sofort alles fort. Ein kleiner Verlauf (`perf/relief-history.json`, nur auf diesem Mac) zeigt, was wann
pausiert oder beendet wurde und wie Last und freier Speicher 3 Minuten danach standen.

### Kühlpad

Die Kühl-Karte vergleicht den Mac mit und ohne Kühlpad. Einmal pro Minute schreibt die App CPU-Temperatur,
Lüfterdrehzahl, Hitzestufe und Last nach `perf/thermal.jsonl` (etwa eine Woche, nur auf diesem Mac). Stell „Kühlpad an“
um, wann immer du den Mac aufs Pad stellst oder runternimmst.

- **Vergleich:** je Lastbereich die Mediane, die Minuten hinter jeder Seite und der Bereich der mittleren Hälfte. Bei zu
  wenigen Minuten auf einer Seite steht das in der Zeile. Die ersten Minuten nach dem Umschalten des Pads oder einem
  Wechsel des Standorts zählen nicht.
- **Marken von Hand:** wie der Mac steht (Tisch, Ständer, Deckel zu, externer Bildschirm) und die Raumtemperatur. Sie
  gilt 12 Stunden; bei genug solchen Minuten zeigt die Karte auch die Grad über Raumtemperatur. Der Vergleich lässt sich
  auf Minuten mit demselben Standort beschränken.
- **Vergessener Schalter:** Weichen die letzten 15 Minuten bei ähnlicher Last und gleichem Standort 8 °C oder 500 U/min
  von der Stunde davor ab, fragt die Karte, ob der Schalter noch stimmt. Sie stellt ihn nie selbst um.
- **Diagramme:** Temperatur über die Zeit, Temperatur gegen Lüfterdrehzahl und für die letzten sieben Tage die Minuten,
  in denen macOS „ernst“ oder „kritisch“ meldete, mit ihrem Anteil an der gemessenen Zeit. Ein fehlender Sensor, ein
  schlafender Mac oder ein Tag ohne Messung ist eine Lücke, nie 0.
- **Export:** Die CSV hat eine Spalte für den Raum und eine für den Standort; nicht Gemessenes bleibt leer.

## Auswertungen aus dem Verlauf

```bash
deploys perf history --since 6h              # Minuten grün, gelb und rot, die Spitzen, was den Mac gefüllt hat
deploys perf history --since 1d --csv        # eine Zeile pro Minute, für eine Tabelle
deploys perf history --summary               # eine Zeile
deploys perf export --day 2027-01-15         # der Tag als mac-load-2027-01-15.html
```

`perf history` liest `perf/history.jsonl` (eine Zeile pro Minute, die letzten 24 Stunden) und für ein längeres
`--since` die Stunden aus `perf/hourly.jsonl`, die keine Minutenzeile haben, wenn es die Datei gibt (`--csv` hat nur die
Minuten). Minuten ohne Zeile, weil der
Mac schlief oder der Agent aus war, werden genannt und zählen weder als grün noch als rot. Zeilen einer älteren Version
haben nur sieben Werte: Was fehlt, bleibt leer. `--json` gibt die Minuten, die Anteile, die Spitzen mit Uhrzeit, die
Ursachen nach Gruppe und den Verlauf in Blöcken von 10 Minuten.

`perf export` schreibt eine statische Seite (kein Server, keine Anfrage nach außen) mit der Last, der Stufe jeder Minute
und einer Tabelle pro Stunde. Darin steht kein Name eines Projekts, Programms, Ordners oder einer Sitzung, du kannst sie
also weitergeben. `--lang de` schreibt sie auf Deutsch, `--out -` gibt sie aus.

### Wer den Mac nutzt, und warum er voll war

```bash
deploys perf usage                    # heute: Sitzungen mit Titel, Projekte, die größten anderen Apps, der Anteil ohne Claude
deploys perf commands --days 7        # pro Art von Befehl: Median, P95, CPU, höchster RAM, Gewicht an der Schranke
deploys perf causes --since 24h       # was die roten Minuten und Lastspitzen verursacht hat
deploys perf at 14:32                 # was da lief
deploys perf builds                   # Deploys mit der Last des Macs bei ihrem Start
```

Der Perf-Agent sieht einmal pro Minute alle Prozesse an. Die CPU-Zeit eines Prozesses seit dem letzten Blick geht an die
Claude-Code-Sitzung darüber, sonst an Deploy Center, die Claude-App oder die App, zu der er gehört. `perf usage` zählt das pro
Sitzung und Projekt zusammen (ein Worktree zählt zu seinem Repo), mit GB-Stunden (gehaltener Speicher mal Zeit) und beendeten
Testläufen; eine laufende Sitzung, die nichts von diesem Mac braucht, ist mit `cloud-fit` markiert (`deploys cloud-fit`). Was
zwischen zwei Blicken startet und endet, wird nicht gesehen: Läufe unter einer Minute fehlen meist, und die Dauer eines Laufs
stimmt auf etwa eine halbe Minute. Die CPU-Zeit eines Docker-Builds entsteht in der VM von Docker und steht dort.

`perf commands` vergleicht das Gewicht, das die Schranke einem Lauf gibt, mit dem gemessenen (vier beschäftigte Kerne sind 1;
über 4 GB zählen mindestens 2). Ab fünf Läufen steht ein Faktor unter 0,7 oder über 1,3 als Vorschlag da. Die Schranke ändert
er nie.

Eine Minute, die rot ist oder deren höchste Last über `redLoadPerCore` liegt, bekommt eine Ursache: bei beschäftigten Kernen die
Prüfläufe einer Art in einem Ordner („3x vitest in shop“), die Sitzung oder die App mit der meisten CPU-Zeit in dieser Minute,
sonst die Gruppe mit dem meisten Speicher. Jede steht in `perf/causes.jsonl` (14 Tage). Auch das Journal bekommt eine Zeile, eine
Ursache aber höchstens alle `causeEveryMin` Minuten (`perf.json`, 30; 0 schreibt keine).

`perf at` stellt Verlauf, Prüfläufe, Ursachen, das Protokoll des Agenten und das Journal um eine Uhrzeit zusammen. `perf builds`
hält die Last beim Start jedes Deploys fest, aus der App wie aus dem Terminal, in `perf/journal-load.jsonl` (90 Tage); das
Journal selbst ist über Hashes verkettet und bleibt, wie es ist.

Alles bleibt auf diesem Mac, nur für deinen Benutzer lesbar: `perf/usage/<Tag>.json` und `perf/runs.jsonl` (35 Tage). Darin
stehen Titel von Sitzungen, Namen von Apps und der letzte Teil von Ordnern, kein Pfad und keine Befehlszeile.

### Was die Lastbremse und der Schutz gebracht haben

```bash
deploys perf gate-stats               # die Lastbremse: wie viele Befehle gewartet haben, wie lange, heute verlorene Zeit
deploys perf balance --days 7         # was beendet, angehalten und geschlossen wurde, und was es gebracht hat
deploys perf calibrate                # waren Prüfläufe auf einem gelben oder roten Mac wirklich langsamer?
```

Jeder schwere Befehl, der bei `perf wait`, `perf gate` oder dem Claude-Code-Hook ankommt, hinterlässt eine Zeile in
`perf/gate.jsonl` (35 Tage): wann er kam, wie lange er wartete, leicht, normal oder Pool, die Stufe dabei und am Ende, wie viele
in der Schlange standen und wie es ausging (gestartet, `--fail-open` auf rotem Mac, Exit 75, Bremse pausiert). Kein Befehl und
kein Ordner. Einer, der beim Warten abgebrochen wird, hinterlässt keine. Das Protokoll ändert nichts: Die Bremse antwortet wie
bisher, auch wenn es sich nicht schreiben lässt.

`perf gate-stats` schlägt für `maxChecks` eins mehr oder eins weniger vor, wenn die letzten 24 Stunden 20 Minuten an der Grenze
haben: eins weniger, wenn der Mac in einem Drittel davon überlastet war, eins mehr, wenn er Luft hatte und trotzdem Befehle
warteten.

`perf balance` zählt, was im Protokoll des Agenten steht (hängende Läufe, Waisen, Dev-Server, angehaltene Läufe, beschäftigte
Kerne), MCP-Server, die laufen, aber nicht aufgerufen wurden, den Anteil des Nachtfensters (`deploys night-queue`) und was das
Entlasten-Fenster der App bewirkt hat. Zehn Minuten nach einem Anhalten oder Beenden dort hält der Agent die Last drei bis fünf
Minuten danach fest und ob eine beendete App wieder geöffnet wurde (`perf/relief-effects.jsonl`, 90 Tage). Das ist, was danach
geschah, kein Beweis für die Ursache.

`perf calibrate` vergleicht jeden Prüflauf mit der üblichen Zeit (Median) desselben Befehls im selben Ordner auf grünem Mac; mehr
als das 1,5-Fache ist langsam. Es nennt die niedrigste Last, bei der die Hälfte der Läufe langsam war (`maxLoadPerCore`) oder
dreimal so lange brauchte (`redLoadPerCore`). Alle drei schlagen nur vor; `perf.json` änderst nur du.

### Die Last anderswo: Prometheus, Claude Code, Statuszeile, Berichte

```bash
deploys perf metrics                  # Textformat von Prometheus
deploys perf advice                   # volle Tests jetzt oder später, und warum
deploys perf selftest                 # unsere Werte neben denen von top
```

`perf metrics` druckt, was der Perf-Agent zuletzt geschrieben hat: Stufe, Last pro Kern, Speicher, Swap, Platte, Sitzungen,
Prüfläufe, die Minuten pro Stufe und die Lastbremse über 24 Stunden und die CPU-Zeit von heute für Claude, Deploy Center und den
Rest. Die Namen beginnen alle mit `deploycenter_mac_`; keine Sitzung, kein Projekt, keine App und kein Ordner steht darin. Für den
Textfile-Collector von node_exporter, jede Minute per Cron:

```bash
deploys perf metrics > "$DIR/deploycenter.prom.new" && mv "$DIR/deploycenter.prom.new" "$DIR/deploycenter.prom"
```

`perf advice` misst jetzt und antwortet wie `perf wait --pool`: später, solange der Mac überlastet ist oder ein voller Lauf nicht
neben die laufenden Prüfungen passt, mit der üblichen Dauer eines Testlaufs und einer Wartezeit. Sitzungen fragen es über das
MCP-Werkzeug `deploys_perf` (`view: "advice"`, auch `history` und `causes`).

`perf selftest` liest unsere Werte und `top -l 2` im selben Moment und stellt sie nebeneinander: Last, CPU, Speicher, Kompressor,
ausgelagerte Seiten, Prozesse. Es endet mit 1, wenn einer mehr als erlaubt abweicht; ein Wert, den es nicht gibt, zählt nicht. Die
letzte Zeile sagt, wann der Perf-Agent lief und wie viel CPU sein Lauf brauchte.

`deploys-prompt.sh --mac` bringt „Mac gelb, Last 2,1“ in den Prompt oder die Statuszeile von Claude Code
([so geht es](../integrations/prompt/README.de.md#die-last-des-macs)). `deploys evening` hat drei Zeilen über den Tag (Stufe und
Hauptursache, Lastbremse, die Sitzung mit der meisten Mac-Zeit), `deploys report` die letzten 7 Tage gegen die 7 davor, nur als
Zahlen. Beide lassen es weg, wenn der Agent keine Werte hat.

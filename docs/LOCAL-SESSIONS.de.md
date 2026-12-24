# Sitzungszähler

> Gekürzte Fassung: Nicht jeder Abschnitt von [LOCAL-SESSIONS.md](LOCAL-SESSIONS.md) ist übersetzt. Vollständig und maßgeblich ist die englische Seite.

20 oder 30 Claude-Code-Sitzungen gleichzeitig sind in Ordnung. Nicht in Ordnung: zehn Aufgaben, die im selben Moment
als zehn Sitzungen starten, wo eine bis drei Sitzungen sie nacheinander abarbeiten könnten, oder dieselbe Aufgabe
doppelt. `deploys local-sessions` zählt die Sitzungen auf diesem Mac, findet zusammen gestartete Aufgaben auf einem Repo,
markiert doppelte und untätige und listet die überzähligen zum Schließen. Sie beendet nie selbst eine Sitzung.

Deutsche Kurzfassung. Englisch, mit allen Details: [LOCAL-SESSIONS.md](LOCAL-SESSIONS.md)

## Im Terminal

```bash
deploys local-sessions                 # jede Sitzung: PID, untätig seit, CPU, RAM, Zustand, Titel und Ordner; doppelte, untätige, Hinweis
deploys local-sessions --json          # dasselbe für Skripte, die App und den MCP-Server (deploys_local_sessions)
deploys local-sessions stop 4242 --yes # diese Sitzung beenden; die Transkript-Datei bleibt, die Claude-App zeigt sie evtl. als gestoppt
```

Markiert wird: mehr als drei Sitzungen auf einem Repo, jede höchstens 10 Minuten nach der vorigen gestartet (die
überzähligen zum Schließen), derselbe Titel zweimal, zwei Sitzungen im selben Ordner und Sitzungen ohne Aktivität seit
mehr als 60 Minuten, die weder busy sind noch mehr als 20 % CPU brauchen. Gelb wird die Zahl erst ab 30 Sitzungen.

```bash
deploys local-sessions set max-local 30   # gelb ab so vielen Sitzungen auf diesem Mac
deploys local-sessions set bundle-to 3    # so viele Sitzungen dürfen zusammen gestartete Aufgaben nutzen
deploys local-sessions set burst-min 10   # „zusammen“: jede höchstens so viele Minuten nach der vorigen, auf einem Repo
deploys local-sessions set idle-min 60    # untätig nach so vielen Minuten
```

## Schwellen

```bash
deploys local-sessions set max-local 30   # gelb ab so vielen Sitzungen auf diesem Mac
deploys local-sessions set max-cloud 30   # für eine Cloud-Zählung, siehe „Cloud-Sitzungen“
deploys local-sessions set bundle-to 3    # wie viele zusammen gestartete Aufgaben eine Gruppe haben dürfen
deploys local-sessions set burst-min 10   # „zusammen“: jede innerhalb von so vielen Minuten nach der vorigen, im selben Repo
deploys local-sessions set idle-min 60    # untätig nach so vielen Minuten ohne Aktivität
```

Gespeichert in `~/.config/deploys/local-sessions.json`.

## In der Menüleiste

Im Menü steht „Claude Code: 24 auf diesem Mac“ (Cloud-Sessions haben eine eigene Zeile) mit grünem oder gelbem Punkt. Darunter das Menü
„Aufgaben bündeln“ mit den zusammen gestarteten Gruppen und ihren überzähligen Sitzungen, den doppelten, den Sitzungen im
selben Ordner und den untätigen; ein Klick fragt nach
und beendet dann die Sitzung. Ohne diesen Klick wird nichts beendet.

## Für Claude Code

Der MCP-Server hat das reine Lesewerkzeug `deploys_local_sessions` mit demselben JSON, sodass eine Sitzung die Zahl
prüfen kann, bevor sie neue startet. Sie kann keine Sitzung beenden.

## Codex CLI und Gemini CLI

`deploys local-sessions` listet auch laufende Sitzungen der Codex CLI und der Gemini CLI, mit Ordner, Branch und Alter
(`others` im JSON). Nur lesend: gelesen werden die Prozessliste und der Arbeitsordner jedes Prozesses, nie die Dateien
dieser Werkzeuge, also weder Unterhaltungen noch Anmeldungen; die Befehlszeile wird nicht ausgegeben. Der Server der
Codex-Desktop-App und MCP-Server werden nicht aufgeführt. Sie zählen nicht zu den Schwellen.

## Woher die Zahlen kommen

Alles nur lesend:

- `~/.claude/sessions/<pid>.json`: eine kleine Datei je laufendem Claude-Code-Prozess (CLI und Desktop-App) mit Sitzungs-Id,
  Ordner, Titel und Zustand. Es werden nur die `.json`-Dateien gelesen, nie die Dateien daneben.
- `ps`: ob die PID lebt und ein Claude-Prozess ist und vor der Sitzung gestartet wurde (so zählt eine PID nicht, die
  ein anderer Prozess wiederverwendet hat); CPU und RAM der Sitzung und alles, was sie gestartet hat.
- `~/.claude/projects/*/<Sitzungs-Id>.jsonl`: das Protokoll; dessen Änderungszeit ist die letzte Aktivität, sein erster
  Zeitstempel der Zeitpunkt, an dem die Aufgabe entstand. Ohne Protokoll zählt der Prozessstart für beides.

## Cloud-Sitzungen

Cloud-Sitzungen, wie GitHub sie sieht (gemergt, wartend, hängend), zeigt `deploys sessions` und das Fenster
„Cloud-Sessions“. Wie viele Cloud-Sitzungen gerade laufen, lässt sich auf dem Mac nicht lesen: Weder die Claude-CLI noch
die Dateien der Desktop-App sagen es, und GitHub sieht nur beobachtete Repos und nur Sitzungen, die schon gepusht haben.
Deshalb steht im JSON „unbekannt“ statt einer geratenen Zahl. Details in [LOCAL-SESSIONS.md](LOCAL-SESSIONS.md).

### Cloud-Sitzungen von GitHub aus: nur in der Cloud, verwaist

`deploys sessions` leitet die Cloud-Sitzungen aus den `claude/`-Branches und Pull Requests der beobachteten Repos ab
und zeigt so auch Sitzungen, die nie auf diesem Mac liefen. Jede Zeile trägt:

- `lastActivity`: das Neueste aus letztem Commit, letzter Änderung des Pull Requests und seinem Merge oder Schließen.
- `local`: `true`, wenn eine Claude-Code-Sitzung auf diesem Mac (`deploys local-sessions`) den Branch ausgecheckt hat.
  Die anderen sind Sitzungen nur in der Cloud; `summary.cloudOnly` zählt die laufenden (offen, wartend, hängend,
  gepusht), und der Text sagt „N running only in the cloud“. Zeilen dieses Macs enden mit „(on this Mac)“.
- Zustand `orphaned` (verwaist): ein Branch, der nie einen Pull Request hatte (GitHub zählt offene, gemergte und
  geschlossene) und seit `orphan` Stunden keinen Commit (24; `deploys sessions set orphan <h>`). Meist eine Sitzung, die
  ohne einen endete oder abbrach. Verwaiste Branches stehen auch dann in der Liste, wenn sie älter als das Zeitfenster
  sind (die neuesten 50 je Repo), und `summary.orphaned` zählt sie. Das Fenster „Cloud-Sessions“ zeigt sie mit einem
  lila Zähler, meldet jeden einmal, wenn „Mitteilungen“ an ist, und bietet die Nachfrage zum Kopieren an. Gelöscht wird
  nichts: den Branch zu entfernen, bleibt dir.

`deploys overlap` und `deploys claude-quality` lesen dieselben Repos.

## Welche Sitzungen in die Cloud könnten

```bash
deploys cloud-fit [--json]    # lokale Sitzungen, die nichts von diesem Mac brauchen, und warum die anderen bleiben
```

Eine lokale Sitzung braucht diesen Mac, wenn ihr Repo ein Xcode-Projekt oder -Workspace oder ein `Package.swift` hat,
eine lokale Datenbank (eine Compose-Datei mit einem `postgres`-, `mysql`-, `mariadb`-, `mongo`-, `redis`-Image ...,
`supabase/config.toml` oder eine Datenbank-URL auf `localhost`, `127.0.0.1`, `host.docker.internal` oder `*.orb.local`
in `.env`, `.env.local` oder `.env.development`; die Zeile wird nur geprüft, nie ausgegeben), wenn unter der Sitzung ein
Simulator, `xcodebuild`, `xcrun`, ein Datenbankserver, `docker` oder OrbStack läuft, oder wenn das Repo kein
GitHub-Remote hat (eine Cloud-Sitzung klont von GitHub). Alle anderen passen in die Cloud: Ihre Aufgabe kann eine
Cloud-Sitzung (Claude Code im Web) übernehmen, die lokale schließt, und der Mac bekommt ihren Speicher zurück.
`perf status` und `deploys morning` zeigen die Zahl als Hinweis. Nur lesend: nichts wird verschoben oder beendet.

## Desktop-Sitzungen aller Konten

`deploys desktop-sessions [--json]` zeigt die Code-Sitzungen der Claude-Desktop-App für jedes auf diesem Mac
angemeldete Konto: offen, fertig aber noch offen, wartet auf dich, läuft. Nur lesend. Fertig heißt: alle Pull Requests
gemergt oder geschlossen, nichts läuft, niemand wird gefragt, nicht `review_ready` oder `blocked`. Archivieren macht
die Claude-App selbst: in jedem Konto „Auto-archive sessions when their pull request closes“ einschalten
(Einstellungen → Claude Code). Die App archiviert eine Sitzung dann, wenn ihr Pull Request gemergt oder geschlossen wird,
auch während sie weiterläuft. Deploy Center ändert die Sitzungsdateien der App nicht: Sie sind privater Zustand der App,
und eine Änderung liefe der laufenden App in die Quere.

Fertig wird vorsichtig beurteilt. Ein lebender, aber untätiger Prozess hält eine Sitzung nicht davon ab, fertig zu sein
(die App hält Prozesse offener Sitzungen vor). Eine abgeschlossene Sitzung ohne Pull Request gilt erst nach `idleHours`
als untätig (Standard 4; in `desktop-sessions.json` oder je Aufruf mit `--idle-hours N`).

Woher es liest: `~/Library/Application Support/Claude/claude-code-sessions/<konto>/<org>/local_*.json`, eine Datei je
Desktop-Sitzung (Titel, Ordner, Branch, Pull Requests, letzte Aktivität, archiviert oder nicht). Gelesen wird nur
`local_*.json`, nie `.key`-Dateien, IndexedDB oder Local Storage, und dort wird nie etwas geschrieben. `claude auth status
--json` markiert das benutzte Konto; nur seine `orgId` wird gelesen. Gehört dieselbe Org zu mehr als einem Kontoordner,
sind mehrere markiert, und das JSON sagt `"activeAmbiguous": true`.

Konten heißen „Account N (erste 8 Hex-Zeichen)“, nie nach der E-Mail. Eigene Namen kommen nach
`~/.config/deploys/desktop-sessions.json`:

```json
{"labels": {"<kontoordner-id>": "Arbeit"}, "idleHours": 24, "stoppedMin": 10}
```

In der Menüleiste (mit „Claude-Code-Sitzungen auf diesem Mac zeigen“) öffnet eine Zeile „Fertig, noch offen: 14 in 5
Konten“ die Liste je Konto mit diesem Hinweis. Eine Mitteilung kommt nur für eine Sitzung, die neu fertig wurde oder neu
auf dich wartet; der erste Blick nach der Installation bleibt still.

Stehen gebliebene Sitzungen (Nutzungslimit, API-Fehler, mitten im Schritt abgebrochen, seit `stoppedMin` Minuten
untätig) zeigt der Befehl als `stopped` mit einem Link `claude://claude.ai/epitaxy/<id>`, der sie in der Claude-App
öffnet. Selbst fortgesetzt wird nichts: von außen gibt es dafür keinen sauberen Weg (unten unter „Warum es kein
automatisches Fortsetzen gibt“).

### Fertige Sitzungen beenden (nur mit deinem Ja)

Als Kandidat gilt eine Sitzung, die seit `idleHours` (Standard 4, auch
`--idle-hours N`) untätig ist und entweder fertig ist (alle Pull Requests gemergt oder geschlossen) oder keinen Pull
Request und keinen laufenden Prozess hat; nie laufend, wartend, angepinnt, mit offenem PR oder stehen geblieben.
`deploys desktop-sessions close [--idle-hours N] [--yes]` beendet deren Prozess (spart RAM; ohne `--yes` nur Liste), im
Menü „Fertige Sitzungen beenden“ (fragt erst), per MCP `deploys_desktop_sessions` (lesend) und `deploys_desktop_close`
(der Server fragt selbst). Die Stundenschwelle lässt sich auch in den Einstellungen einstellen (1 bis 48 Stunden); sie liest und schreibt `idleHours` in `desktop-sessions.json`, CLI, MCP und Menü nutzen denselben Wert, die übrigen Schlüssel bleiben. Die App-Dateien werden nie angefasst und nichts wird archiviert: das Archivieren in der
Seitenleiste ist nicht Sache des Beendens. Keine Automatik, kein Timer.

#### Archivieren (Warteschlange, dann die Claude-App)

Deploy Center schreibt nicht in die Dateien der Claude-App. Die Kapsel
„Claude: N fertig“ im Hauptfenster (und `deploys desktop-sessions archive <local_id…>|--finished`, MCP
`deploys_desktop_archive`) schreibt nur eine Warteschlange (`archive-queue.json` im Konfigurationsordner), nur für
fertige Sitzungen (nie laufend, wartend, angepinnt, stehen geblieben oder mit offenem PR). `archive --prompt` gibt den
Prompt aus (nur Ids, höchstens 20), der die vorgemerkten Sitzungen des angemeldeten Kontos mit dem eigenen Werkzeug der
Claude-App archiviert; die Kapsel öffnet ihn als neuen Claude-Entwurf (`claude://code/new?q=…`), du sendest ihn ab, und
Claude fragt dich vor dem Archivieren. Sitzungen eines nicht angemeldeten Kontos bleiben vorgemerkt. `archive --status`
zeigt je Eintrag „pending“ oder „archived“. Rückgängig: Archiv-Liste in Claude → Wiederherstellen.

**Untätige Sitzungen weiterlaufen lassen: ein Schalter, ein Abstand und ein Zeitfenster.** `deploys desktop-sessions nudge on|off|status`,
`nudge every <Minuten>` (10–1440) und `nudge window HH:MM HH:MM|always` (ein Fenster darf über Mitternacht gehen), auch im
Menü unter dem Schalter („Alle“, „Wann“), speichern `{"enabled", "everyMin", "from", "to"}` in `~/.config/deploys/nudge.json`:
an, alle 30 Minuten und immer, wenn die Datei fehlt. Deploy Center merkt sich nur die Einstellungen und stößt selbst
nichts an: Was untätigen Sitzungen „mach weiter“ schickt (etwa eine geplante Aufgabe in der Claude-App, die alle
15 Minuten läuft), führt zuerst `deploys desktop-sessions nudge due` aus und macht nur weiter, wenn es `due` ausgibt (Exit 0).
`due` merkt sich die Zeit (`lastRun`), damit der hier gesetzte Abstand gilt, egal wie der Zeitplan der Aufgabe ist.

### Gestoppte Sitzungen

Eine Sitzung, die weder fertig ist, noch läuft, noch jemanden fragt, gilt als **gestoppt**, wenn das Ende ihres Protokolls
(`~/.claude/projects/*/<cliSessionId>.jsonl`, die letzten 80 Zeilen) zeigt, dass der letzte Zug nicht fertig wurde, und sie
seit `stoppedMin` Minuten (10) untätig ist:

- `limit`: die letzte Antwort ist eine Meldung über das Nutzungslimit; ihr Text „resets …“ wird angezeigt,
- `error`: ein API-Fehler (`api_error`, ein Serverfehler, „connection lost“),
- `cut`: ein Werkzeugergebnis oder eine Eingabe ohne Antwort danach (der Prozess ist gestorben oder die App mitten im Zug neu gestartet).

Nie gestoppt: ein Zug, den du selbst angehalten hast (`[Request interrupted by user`), ein Werkzeugaufruf ohne Ergebnis
(das kann eine Berechtigungsfrage sein), ein fertiger Zug (`stop_hook_summary` oder eine einfache Antwort), eine Mitteilung
über eine Hintergrundaufgabe nach einem fertigen Zug sowie alles, was fertig, laufend oder wartend ist. Behalten werden nur
die Art des letzten Eintrags und seine uuid (der Haltepunkt); Gesprächstext verlässt das Protokoll nie, außer der
Zeit des Limits.

Jede Sitzung hat `openUrl` (`claude://claude.ai/epitaxy/<lokale Id>`), das sie in der Claude-App öffnet. Das Menü listet
gestoppte Sitzungen mit einem Knopf „In Claude öffnen“. Mitteilungen dazu sind optional (ein Schalter in diesem Menü),
je Haltepunkt einmal, höchstens 6 pro Stunde und 30 pro Tag.

**Gestoppte Sitzungen wecken.** `deploys desktop-sessions wake on|off|status` (auch `deploys jobs wake on` und die Zeile
„Stehen gebliebenen Claude-Sitzungen nach dem Limit-Reset ein „weiter“ hinterlegen (startet sie nicht)“ unter den Hintergrundjobs in den Einstellungen) richtet einen Job ein,
der alle 10 Minuten `deploys desktop-sessions wake run --yes` ausführt; aus, bis du ihn einschaltest. Jede **gestoppte** Sitzung
(oben) bekommt ein „weiter“ über den Posteingang der Sitzungssteuerung (`deploys control send`; das Plugin deploy-center mit
`session_control` an übergibt es beim nächsten Schritt der Sitzung). Das **startet** eine gestoppte Sitzung **nicht**:
sie hat keinen nächsten Schritt, bis ihr jemand schreibt, und nichts wird als geweckt gemeldet. Fällig ist es: bei einem Nutzungslimit, sobald die Reset-Zeit vorbei ist
(gelesen aus dem Hinweis „resets 3pm (Area/City)“, plus 2 Minuten; ohne Zeit 5 Stunden nach dem Stopp), bei einem API-Fehler
oder einem abgebrochenen Zug nach `wakeAfterMin` Minuten (30, in `desktop-sessions.json`). Ein Zug, den du selbst angehalten
hast („[Request interrupted by user“), gilt nie als gestoppt und wird also nie geweckt. Jeder Haltepunkt wird einmal geweckt
(`wake-state.json`); ein neuer Stopp, nachdem sie wieder lief, zählt neu. `wake run` ohne `--yes` listet, was fällig ist und wann.
Von der Claude-App wird nichts geschrieben.

**Warnen, wenn Auto-Archivieren aus ist.** `deploys desktop-sessions warn on|off|status` (auch `deploys jobs warn-archive on` und der Schalter „Warnen, wenn Auto-Archivieren
in einem Claude-Konto aus ist“ unter den Hintergrundjobs in den Einstellungen) speichert `warnAutoArchive` in
`desktop-sessions.json`, aus, bis du es einschaltest. Ist er an, schickt jeder Blick auf die Sitzungen (die App schaut alle
fünf Minuten, oder dieser Befehl) je Claude-Konto eine Mitteilung, dessen gemerkte Einstellung „Auto-archive sessions when
their pull request closes“ aus ist, mit dem Weg dorthin (Claude → Einstellungen → Claude Code). Ein Konto wird einmal gewarnt
und erst wieder, nachdem die Einstellung zwischendurch an war (`warnedOff` in `claude-accounts.json`). `--json` nennt in
`archiveWarnings` die gerade gewarnten Konten. Ein reiner Lesedurchlauf (`DEPLOYS_READONLY`) warnt nie.

**Warum es kein automatisches Fortsetzen gibt.** Geprüft wurde: `claude --bg --resume <id>` setzt eine Sitzung nur dann
unter derselben Id fort, wenn kein Prozess sie ausführt, und startet eine Kopie, wenn einer läuft (`claude --help`). Die
Desktop-App hält für jede offene Sitzung des benutzten Kontos einen Prozess, also wäre für dieses Konto jedes Fortsetzen
eine Kopie auf demselben Protokoll. Für die anderen Konten ist `claude` nicht angemeldet, und ein Fortsetzen liefe unter dem
falschen Konto. Der eigene Weg der App, eine Nachricht in eine Sitzung zu schicken, steht nur Claude-Sitzungen in der App
offen. Deploy Center erkennt also, sagt Bescheid und verlinkt, und du (oder eine Claude-Sitzung in der App) machst weiter.

Das benutzte Konto kommt aus `oauthAccount.accountUuid` in `~/.claude.json` (nur dieses Feld wird gelesen); es benennt den
Kontoordner. Fehlt es, dient die `orgId` aus `claude auth status` als Ersatz.

## Der Claude-Browser: Cloud-Sitzungen archivieren

Die Mac-App hat ein eigenes Fenster **Claude-Browser**. Hast du dich dort bei claude.ai angemeldet (einmal je
Claude-Konto; das Passwort bleibt bei dir, die Anmeldung im Cookie-Speicher dieses Fensters), **archiviert die App einmal
pro Stunde fertige Cloud-Sitzungen. Das ist standardmäßig an** und tut nichts, solange kein Konto angemeldet ist.

Archiviert wird nur, wenn alles gilt: ihre Pull Requests sind gemergt oder geschlossen, sie läuft nicht, wartet nicht und
ist nicht angeheftet, nichts darin ist ungelesen, und Deploy Center sieht sie seit 24 Stunden so (der erste Lauf merkt
sich also nur, was da ist). Eine Sitzung mit offenem Pull Request bleibt. Die App klickt nur auf „Archivieren“; gelöscht
wird nie etwas. „… jetzt archivieren“ im Fenster der Claude-Konten überspringt die 24 Stunden und die Ungelesen-Regel und
fragt vorher.

- **Abschalten:** Fenster der Claude-Konten, „Cloud-Sitzungen automatisch archivieren“.
- **Was passiert ist:** `cloud-cleaner-journal.jsonl` in `~/.config/deploys`. Der „Testlauf“ zeigt, was archiviert würde.
- **Rückgängig:** Claudes Liste „Archiviert“, „Wiederherstellen“.
- **Im Terminal** (die App muss laufen): `deploys claude status | list | archive <session_id> | open [<session_id>] | cleanup [--test]`.
  `archive` archiviert genau diese Sitzung sofort.

## Tests

`tests/localsessions-tests.sh` läuft auf erfundenen Dateien: `DEPLOYS_LOCAL_SESSIONS_FIXTURE` (ein Ordner mit einer
`ps`-Ausgabe), `DEPLOYS_LOCAL_SESSIONS_DIR` (die Sitzungsdateien), `DEPLOYS_CLAUDE_PROJECTS` (die Protokolle) und
`DEPLOYS_LOCAL_SESSIONS_NOW` (die Uhr). Mit gesetztem `DEPLOYS_LOCAL_SESSIONS_FIXTURE` sendet `stop --yes` nichts.

`tests/sessions-tests.sh` antwortet mit einem erfundenen `gh`; `DEPLOYS_SESSIONS_LOCAL` (nur mit `DEPLOYS_TESTING=1`) ist
die JSON-Liste der `owner/name#branch`, die die Sitzungen auf diesem Mac ausgecheckt haben.

`tests/desktopsessions-tests.sh` läuft auf erfundenen Kontoordnern mit erfundenen UUIDs: `DEPLOYS_DESKTOP_SESSIONS_BASE`
(der Ordner `claude-code-sessions`), `DEPLOYS_LOCAL_SESSIONS_DIR` (die Live-Dateien), `DEPLOYS_DESKTOP_SESSIONS_FIXTURE`
(ein Ordner mit `auth.json`, `agents.json`, `alive` und `claude.json`, damit `claude`, `kill -0` und `~/.claude.json` nie
benutzt werden), `DEPLOYS_CLAUDE_PROJECTS` (erfundene Protokolle) und `DEPLOYS_DESKTOP_SESSIONS_NOW` (die Uhr).

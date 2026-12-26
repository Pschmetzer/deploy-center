# Bug-Scan: Claude durchsucht ein Repo und öffnet einen Fix-PR

Die deutsche Fassung von [SCAN.md](SCAN.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

„Mit Claude nach Bugs suchen“ (Rechtsklick auf eine Zeile oder in den Details des Projekts) führt die Claude-Code-CLI **auf diesem Mac** gegen das Repository des Projekts aus. Claude sucht nach echten Bugs, behebt bis zu fünf, führt Build und Tests aus, und Deploy Center öffnet einen Pull Request mit einem Bericht. Nichts wird von selbst gemergt oder deployt. Es braucht keine Routine und nichts in claude.ai.

```
click ──> deploys scan start <owner/repo> <branch>   (returns at once)
            └─ fresh worktree of the repo, branch claude/scan-<repo>-<sha7>
                 └─ claude -p (its own login), edits + build/test commands only
                      ├─ no change   ──> "nothing to fix"
                      └─ changes     ──> commit, push, gh pr create (report as the PR body)
```

## Einrichtung (einmalig)

```bash
npm i -g @anthropic-ai/claude-code
claude login
```

Der Scan nutzt die eigene Anmeldung der CLI, zum Beispiel ein Claude-Abo. Ein `ANTHROPIC_API_KEY` in der Umgebung wird bei Scans ignoriert, damit nicht versehentlich pro Token abgerechnet wird. `gh` muss angemeldet sein, denn es klont und öffnet den PR.

## Regeln

- **Nur Bugs.** Keine Stiländerungen, Refactorings, Umbenennungen oder neuen Abhängigkeiten. Alles, bei dem Claude sich nicht sicher ist, steht im PR unter „Not changed“, statt geändert zu werden.
- **Nur deine eigenen Repos.** Der Scan führt Build- und Test-Befehle des Repos (`npm run`, `npm install`, `pytest`, …) auf diesem Mac aus, mit deinen Rechten. Scanne nur Repos, denen du vertraust, so wie du es vor einem `npm install` darin tun würdest. Die eigenen Claude-Einstellungen, Hooks und MCP-Server des Repos werden ignoriert (`claude --restricted --strict-mcp-config`), Datei-Werkzeuge bleiben im Worktree des Scans, und nur geänderte Dateien und neue Testdateien kommen in den PR.
- **Keine Installationsskripte.** `npm ci`, `npm install` und die Entsprechungen von pnpm, yarn und bun führen im Bug-Scan weder `postinstall` noch andere Installationsskripte aus. Build und Tests führen weiterhin Code des Repos und seiner Pakete mit deinen Rechten aus, und eine `pnpm-workspace.yaml` des Repos mit `ignoreScripts: false` schaltet die eigenen Skripte bei pnpm wieder ein. Ein Projekt, das ohne seine Installationsskripte nicht baut, bleibt ungeprüft, und der Bericht sagt das.
- **Begrenzte Werkzeuge.** Lesen, Suchen und Bearbeiten, dazu Build-, Test- und Lint-Befehle und Git nur lesend. Kein Push, kein `rm`, keine Netzwerk-Werkzeuge. Committen, Pushen und das Öffnen des PR erledigt `deploys`, nicht Claude. Ein Scan wird nach 90 Minuten beendet (`DEPLOYS_SCAN_TIMEOUT`).
- **Einer nach dem anderen.** Kein zweiter Scan eines Repos, solange einer läuft oder ein Scan-PR davon offen ist. Höchstens 4 Scans pro 24 Stunden (`DEPLOYS_SCAN_PER_DAY`).
- **Der Mac muss wach sein.** Ein Scan dauert 10 bis 30 Minuten. Einer, dessen Prozess weg ist (Neustart, Ruhezustand), wird als fehlgeschlagen markiert.
- **Mergt nie, deployt nie.** Du prüfst den PR. Nach dem Merge deployst du wie gewohnt.

## Einstellungen (Umgebung)

| Variable | Standard | |
|---|---|---|
| `DEPLOYS_SCAN_MODEL` | `claude-haiku-5-5` | Modell, das an `claude --model` übergeben wird |
| `DEPLOYS_SCAN_MAX_FIXES` | `5` | Fixes pro Scan |
| `DEPLOYS_SCAN_PER_DAY` | `4` | Scans pro 24 Stunden |
| `DEPLOYS_SCAN_TIMEOUT` | `5400` | Sekunden, bis ein Scan beendet wird |
| `DEPLOYS_SCAN_DIR` | `~/.config/deploys/scan` | Klone, Worktrees, Berichte |
| `DEPLOYS_SCAN_FOREGROUND` | nicht gesetzt | `1`: `scan start` und `check start` laufen im Vordergrund statt als Hintergrundprozess. Setze es in CI, sonst kann der Job enden, bevor der Scan fertig ist |

## Befehle

```
deploys scan start <owner/repo> [branch]
deploys scan status --json      installed, logged in, the newest scans
deploys scan list               the same as a table
deploys scan log <id>           Claude's report of one scan
```

Ohne Branch nehmen `scan start` und `check start` den Standard-Branch des Repos (`main`, wenn GitHub nicht antwortet).
Die Fix-PR enthält nie Änderungen unter `.github/`, `.gitlab-ci.yml`, `.circleci/` oder `.husky/`: CI und Git-Hooks
bleiben, wie sie sind, auch wenn Claude sie angefasst hat.

## Sicherheits-Check: OSV-Scanner, gitleaks und Semgrep

„Sicherheits-Check“ (Rechtsklick auf eine Zeile oder in den Details des Projekts) führt drei kostenlose Werkzeuge auf einer frischen Kopie des Repos aus, auf diesem Mac:

Er liest GitHub-Repos (`owner/repo`, mit `gh` geklont; mit reinem `git`, wenn `gh` fehlt oder ablehnt) und GitLab-Repos (`gitlab.com/gruppe/name` oder ein Host aus `DEPLOYS_GITLAB_HOSTS`, mit `git` und dem [GitLab](GITLAB.de.md)-Token geklont, sonst mit deinem Git-Credential-Helper). Der Bug-Scan selbst bleibt bei GitHub.

| Werkzeug | Findet | |
|---|---|---|
| OSV-Scanner | Pakete mit bekannten Schwachstellen (Lockfiles, requirements) | kostenlos, Open Source; fragt `api.osv.dev` mit den Paketnamen und Versionen |
| gitleaks | Keys und Passwörter im Code und im Git-Verlauf | kostenlos, offline |
| Semgrep CE | Bug- und Sicherheitsmuster im Code (`p/default`, Metriken aus) | kostenlose CLI; lädt die `p/default`-Regeln aus der Semgrep-Registry |
| oxlint (optional) | JavaScript und TypeScript: ein vergessenes `await`, ein Schlüssel doppelt im Objekt, immer falsche Vergleiche | kostenlos, Open Source, offline |
| ruff (optional) | Python: undefinierte Namen, eine Schleifenvariable in einer Funktion, ein Schlüssel doppelt im Dict | kostenlos, Open Source, offline |
| fallow (optional) | JavaScript und TypeScript: Exporte und Pakete, die nichts nutzt, Importe ins Leere; unbenutzte Dateien, Typen und Dev-Pakete werden nur angezeigt | kostenlos, Open Source, offline |
| shellcheck (optional) | Shell-Skripte: nur Fehler, kein Stil | kostenlos, Open Source, offline |

```bash
brew install osv-scanner gitleaks semgrep
npm install -g oxlint oxlint-tsgolint        # optional; oxlint-tsgolint findet das vergessene await
brew install ruff fallow shellcheck          # optional
```

oxlint und ruff laufen mit einer eigenen kurzen Regelliste von Deploy Center, die nur Fehler nennt, keinen Stil, und lesen keine Konfiguration des Repos. Ihre Funde stehen bei den Code-Funden neben denen von Semgrep (`oxlint/…`, `ruff/…`); Tests, Build-Ausgaben und fremde Dateien bleiben außen vor. Die erste nächtliche Prüfung mit einem neuen Linter ist sein Ausgangsstand: Nur was später dazukommt, zählt als neu. Ein vergessenes `await` ist eine Warnung, die die nächtliche Prüfung nicht an Claude gibt.

gitleaks, oxlint und ruff arbeiten ganz offline. OSV-Scanner sendet die Namen und Versionen deiner Abhängigkeiten an `api.osv.dev`, und Semgrep holt seine Regeln von `semgrep.dev`; kein Quellcode und kein Secret verlässt den Mac ([SECURITY.md](../SECURITY.md#what-is-sent-where)). Ein fehlendes Werkzeug (die App bietet den Installationsbefehl unter Einstellungen > Claude > Nächtliche Prüfung an) wird als fehlend angezeigt; die anderen laufen trotzdem. Der Check führt **keinen Code des Repos** aus und ist deshalb auf jedem Repo sicher.

**„Mit Claude beheben“** neben dem Ergebnis startet einen Bug-Scan (oben) mit den Funden von OSV und Semgrep: Regel, Datei, Zeile und Meldung, so viele, wie in einen Prompt passen, keine Code-Ausschnitte. Bei einem verwundbaren Paket darf der Scan dieses Paket auf eine behobene Version anheben, die einzige Ausnahme von „keine neuen Abhängigkeiten“.

**Secrets bleiben auf diesem Mac.** gitleaks läuft mit `--redact`; nur Regel, Datei, Zeile und Commit werden behalten, nie der Wert. Funde von Secrets (gitleaks und die Secret-Regeln von Semgrep) werden nie an Claude weitergegeben und nie in einen PR geschrieben: Bei einem öffentlichen Repo würde dieser PR auf das Leck zeigen, und ein Commit entfernt einen Key ohnehin nicht aus dem Verlauf. Die App listet sie als „diese Keys erneuern“.

```
deploys check start <owner/repo> [branch]
deploys export --format sarif --check <id>       dieselben Funde als SARIF für GitHub Code Scanning
deploys check show <id>                          findings (secrets redacted)
deploys scan start <owner/repo> [branch] --findings <id>
```

| Variable | Standard | |
|---|---|---|
| `DEPLOYS_SEMGREP_CONFIG` | `p/default` | Semgrep-Regeln |
| `DEPLOYS_CHECK_TIMEOUT` | `900` | Sekunden pro Werkzeug; Semgrep prüft ein großes Repo in Teilen, dann pro Teil |
| `DEPLOYS_SEMGREP_PART` | `3000` | Dateien pro Teil |

**SARIF.** `deploys export --format sarif --check <id> --out check.sarif` schreibt die Funde von OSV-Scanner, Semgrep und den Lintern dieses Checks für [GitHub Code Scanning](https://docs.github.com/en/code-security/code-scanning/integrating-with-code-scanning/uploading-a-sarif-file-to-github) (Action `upload-sarif` oder die API `code-scanning/sarifs`); deploys lädt selbst nichts hoch. Funde von Geheimnissen stehen nicht in der Datei, und ein Werkzeug, das nicht alles geprüft hat, bleibt weg, damit seine offenen Alerts nicht geschlossen werden.

## Funde: was offen ist und seit wann

```bash
deploys findings owner/repo --all        # mit Fingerabdruck, seit wann und was daraus wurde
```

- **Fingerabdrücke** bleiben, wenn Zeilen und Meldungen wandern: `osv|Datei|Ökosystem|Paket|Version`, `sg|Regel|Datei`, `lk|Regel|Datei` (Secrets), `cx|Datei|Wörter des Titels` (Codex; ein umformulierter Titel ist ein neuer). Mehrere Treffer einer Regel in einer Datei sind ein Fund mit allen Zeilen.
- **Offen, in Arbeit und behoben werden berechnet**, nicht gespeichert: Ein Fund ist behoben, wenn ein vollständiger Check ihn nicht mehr hat, und in Arbeit, solange der Pull Request seines Scans offen ist. Ein Check, dessen Werkzeug scheiterte, erledigt nichts. Kommt ein Fund zurück, ist er wieder offen und neu.
- **Deine Urteile** zu Secrets (`deploys leaks mark`) und Codex-Funden (`deploys codex mark`) stehen hier als `accepted` oder `falsePositive`. `deploys findings set owner/repo '<Fingerabdruck>' ignored|falsePositive|accepted [--note <warum>]` entscheidet einen Paket- oder Code-Fund (den Fingerabdruck in Anführungszeichen setzen); `open` nimmt es zurück. `findings-state.json` hält diese Entscheidungen und den Branch eines Fixes.
- **`deploys overview --json`** nennt je Repo eine Dringlichkeit mit Gründen: `critical` (ein Secret im heutigen Code, das kein Test oder Beispiel ist, ein neues Secret der letzten Nachtprüfung, ein Paket mit CVSS ab 9), `high` (ein hoher Fund der letzten sieben Tage, den der erste Check noch nicht hatte, ein Paket mit CVSS ab 7), `medium` (andere hohe Funde, verwundbare Pakete, Secrets nur in der Historie), `low` und `none`. `neverChecked` und `stale` (seit 14 Tagen kein Check) sind eigene Kennzeichen.
- **`deploys overview refresh`** speichert einen neuen Blick in zwei Schritten: was auf diesem Mac liegt, dann die Pull Requests; antwortet GitHub nicht, bleiben die letzten samt ihrer Zeit (`prsAt`). Jede Änderung ist eine Zeile in `history/overview/<Tag>.jsonl`; Tage, die über 31 Tage alt sind, werden mit gzip gepackt, keiner wird gelöscht.
- Checks stehen 30 Tage in der Liste, der neueste je Repo dauerhaft; ältere Einträge wandern nach `scan/checks-archive/`.

## Nächtliche Prüfung: jedes Repo, nur was neu ist

Einstellungen > Claude > „Nächtliche Prüfung“ oder `deploys nightly schedule on` führt den Sicherheits-Check von oben einmal pro Nacht (standardmäßig 03:00) auf jedem Repo deiner Projekte aus, eins nach dem anderen, über launchd. Ein Mac, der schläft, führt ihn beim Aufwachen aus. Beide Schalter sind standardmäßig **aus**.

- **Die erste Prüfung eines Repos ist sein Ausgangspunkt.** Was schon da ist, wird vermerkt, nicht gemeldet und nicht an Claude geschickt; nutze dafür „Mit Claude beheben“ bei einem Check.
- **Nur neue Funde zählen.** Jeder Fund bekommt einen Fingerabdruck (OSV: Datei, Ökosystem, Paket und Version, und ein neuer Hinweis zu einem bekannten Paket zählt auch als neu; Semgrep: Regel und Datei, ohne Zeile und Meldung, da beide wandern). Ein Fund wird einmal gemeldet, nicht jede Nacht.
- **„Claude behebt neue Funde“** (`deploys nightly fix on`): Neue verwundbare Pakete und neue Semgrep-Funde mit Schweregrad `ERROR` (oder `CRITICAL`, `HIGH`) gehen an einen Bug-Scan (oben) mit **nur diesen Funden**, höchstens 2 pro Nacht (`DEPLOYS_NIGHTLY_MAX_SCANS`) und innerhalb der täglichen Scan-Obergrenze. Ein Scan, der abgelehnt wird (ein offener Scan-PR des Repos, die Obergrenze), lässt seine Funde für die nächste Nacht neu bleiben. Er öffnet einen PR; er mergt und deployt nie.
- **Ohne Grenze:** Mit `deploys nightly limit off` startet eine Nacht für jedes Repo mit Funden einen Scan (`limit 5`: höchstens 5); die tägliche Scan-Obergrenze gilt für die nächtliche Prüfung dann nicht.
- **Was vorher schon da war** (`deploys nightly backlog on`, zusammen mit `fix on`): Jeder Scan wird bis 15 Funde mit alten aufgefüllt, die Claude noch nie hatte, verwundbare Pakete zuerst, toter Code zuletzt. Jeder geht einmal an Claude; was Claude stehen lässt, kommt nicht noch einmal.
- **Geleakte Keys werden nur gemeldet**, wie beim manuellen Check: erneuere sie.
- **Eine Mitteilung** am Ende, und keine, wenn nichts neu ist. Ein Fund steht einmal in einer Mitteilung, auch während er auf einen Scan wartet; ein Check, der immer wieder fehlschlägt, wird gemeldet, wenn er anfängt zu scheitern.
- Pausierte und ignorierte Projekte bleiben außen vor, ebenso ein Repo, das du auslässt (`deploys nightly skip <owner/repo>` oder „Auslassen“ in der App). Nur GitHub-Repos.
- Build-, Typ- und Testfehler (tsc, ESLint, die Testsuite) gehören nicht zur nächtlichen Prüfung: Sie brauchen `npm install`, und das führt unbeaufsichtigt Code des Repos aus. Der Bug-Scan führt sie aus, wenn er etwas behebt.

Der Stand wird nach jedem Repo gespeichert; ein abgebrochener Lauf gibt Claude also nicht noch einmal dieselben Funde, und was noch nicht gemeldet war, kommt mit der nächsten Meldung. Ein Fix-Scan, der fehlschlägt, wird in der nächsten Nacht noch einmal versucht.

### Nächtlicher Volltest: je Repo eine Cloud-Session

Die nächtliche Prüfung oben baut und testet nicht. `deploys nightly-tests` (auch `deploys nightly tests`) tut das, in der Cloud: jede Nacht checkt je Repo eine Claude-Code-Cloud-Session den Branch aus, lässt die eigenen Befehle des Projekts laufen (Lint, Typecheck, Test, Build; mit Turborepo `turbo run lint typecheck test build`), behebt echte Fehler an der Ursache und öffnet **einen** Pull Request `nightly-fix/<Datum>`. Ein grüner Branch bekommt keinen. Ein Fehler, der nur aus der Cloud-Umgebung kommt (fehlendes Secret, Netz), wird genannt, nicht „behoben“.

- **Dieselben Repos** wie die nächtliche Prüfung (`deploys nightly list`): pausierte, ignorierte und übersprungene bleiben draußen.
- **Je Repo aus**, bis du es einschaltest: `deploys nightly-tests on <owner/repo>` (oder `--all`), `off` genauso. `deploys nightly-tests` listet jedes Repo mit Uhrzeit und letztem Versand.
- **Über die Nacht verteilt**: die Zeiten liegen gleichmäßig zwischen 00:00 und 06:00, nach Repo sortiert, damit nicht alle Sessions zugleich starten. `deploys nightly-tests window 01:00-05:00` ändert das Fenster; `sync` verteilt neu (auch für neue Repos).
- **Immer der aktive Account**: jedes Repo ist eine tägliche Aufgabe `nt-<repo>` von [`deploys tasks`](TASKS.de.md) mit dem Block `nightly-full-test`. Der lokale Job von `deploys tasks schedule on` schickt sie zu ihrer Zeit an die Routine des Claude-Accounts, der **in diesem Moment** angemeldet ist, nicht an eine Cloud-Routine eines festen Accounts. Nach einem Account-Wechsel läuft die nächste Nacht auf dem neuen; ein Mac, der schlief, sendet eine verpasste Zeit beim Aufwachen (bis 6 Stunden spät).
- Nichts wird gemergt oder deployt. `deploys nightly-tests prompt` zeigt den Text, den jede Session bekommt.

### Wöchentliche Prüfung der Änderungen der Woche

`deploys nightly review on [1-7]` (oder „Claude prüft die Änderungen der Woche“ in der App, standardmäßig aus) fügt dem nächtlichen Lauf einmal pro Woche eine Prüfung hinzu (standardmäßig Sonntag; 1 ist Montag). Für jedes Repo, dessen Branch sich seit der letzten Prüfung bewegt hat, bekommt Claude einen Bug-Scan mit dem Auftrag, `git diff <last reviewed commit>..HEAD` zu lesen und nur nach Bugs zu suchen, die diese Änderungen gebracht haben. Beim ersten Mal ist die Basis der letzte Commit, der älter als eine Woche ist.

- Geänderte Dateien kommen aus dem Klon, den die nächtliche Prüfung geholt hat; Lockfiles, Doku und Bilder zählen nicht, und eine Woche, in der sich nur sie geändert haben, startet keinen Scan. Keine Commit-Nachrichten kommen in den Prompt.
- Sie **teilt sich das nächtliche Limit** (`DEPLOYS_NIGHTLY_MAX_SCANS`, 2) mit den Fixes, Fixes zuerst. Prüfungen, die nicht mehr passen, warten auf die nächsten Nächte; bei vielen Repos braucht eine Prüfwoche also mehrere Nächte.
- Der geprüfte Commit rückt erst weiter, wenn der Scan gelaufen ist (ein PR oder „nothing to fix“). Ein abgelehnter Scan wartet; ein fehlschlagender wird zweimal versucht und wartet dann auf die nächste Woche. Kein Repo wird innerhalb von fünf Tagen zweimal geprüft.

```
deploys nightly schedule on [HH:MM] | off     the launchd job (log: ~/Library/Logs/DeployCenter-nightly.log)
deploys nightly fix on | off                  new findings to a Claude bug scan
deploys nightly backlog on | off              also what was there before, 15 per repo and night
deploys nightly limit <N> | off               scans one night may start
deploys nightly history [--limit N]           what the last runs did (90 are kept)
deploys nightly review on [1-7] | off         the weekly review of the week's changes
deploys nightly skip | unskip <owner/repo>
deploys nightly list                          the repos a run checks
deploys nightly run | start                   one run now (start: in the background)
deploys nightly status --json                 settings and the last run per repo (no finding text)
```

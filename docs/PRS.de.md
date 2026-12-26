# Pull Requests pflegen

Arbeiten viele Claude-Code-Sitzungen an denselben Repos, geraten ihre Pull Requests in Konflikt und bleiben liegen.
`deploys prs` sieht sich jeden offenen Pull Request an, den du geschrieben hast, in jedem Repo, und hält sie frei von
Merge-Konflikten: Bei einem Konflikt merged es die Basis in den Branch (mit Claude Code, wenn git es nicht allein
schafft), lässt GitHub zurückliegende Branches aktualisieren und merged die grünen. Beide automatischen Teile sind aus,
bis du sie einschaltest. Die englische Seite [PRS.md](PRS.md) ist maßgeblich, wenn sich beide unterscheiden.

Kürzer und mit Beispielen: [Viele Pull Requests konfliktfrei halten und die grünen mergen](https://deploycenter.app/de/anleitungen/pull-requests-konfliktfrei-halten-und-mergen/).

## Im Terminal

```bash
deploys prs                          # deine offenen Pull Requests und was jeden aufhält
deploys prs --json                   # dasselbe für Skripte und die App: ein Array conflicts und eine Zusammenfassung
deploys prs run --dry-run            # was ein Durchlauf täte, ohne etwas anzufassen
deploys prs set autoResolve on       # Konflikte lösen (Standard: aus)
deploys prs set autoMerge on         # grüne Pull Requests mergen (Standard: aus)
deploys prs set readyDrafts on       # deine Entwürfe als bereit markieren (Standard: aus; siehe „draft“ unten)
deploys prs run --yes                # jetzt einen Durchlauf
deploys prs schedule on              # alle 5 Minuten ein Durchlauf (launchd); der erste zeigt nur, was er täte
deploys prs schedule off
deploys prs allow acme/web           # nur diese Repos (leer: alle)
deploys prs drop-check acme/web main ci/test --yes   # ein Pflicht-Check, der nie läuft (GitHub Actions aus): aus Branch-Schutz und Rulesets des Repos; nur von Hand, der Bericht nennt ihn ("deadChecks")
deploys prs deny acme/legacy         # diese nie
deploys prs set train off            # der Merge-Zug (Standard: an): mehrere Pull Requests je Basis in einem Durchlauf, main wird direkt vor jedem Merge in den Branch gemergt (Merge-Commit, nie Rebase oder Force-Push); mit ignoreChecks auch gleich nach einer Konfliktlösung. Mit autoResolve aus löst er keine Konflikte. Ohne ignoreChecks wartet ein gepushter Branch in einem Repo mit Checks auf diese
deploys prs set perRun 2             # Grenzen: Lösungen je Durchlauf, je Tag (perDay), Merges je Durchlauf (mergesPerRun); 0 = keine Grenze
deploys prs set cloudResolve on      # was hier scheitert, geht an eine Claude-Routine (Standard: aus; siehe unten)
deploys prs-usage [--days 7] [--json] # Claude-Läufe und Tokens der Konfliktlösungen je Repo (JSON: auch die Kosten, die die CLI nennt)
```

Eine GraphQL-Suche, `is:pr is:open author:@me`, deckt jedes Repo ab; vorher muss nichts eingerichtet werden. Sie liest
jede Seite; über GitHubs 1000 Suchergebnisse hinaus teilt sie die Suche nach Erstellungszeit, bis jeder Teil passt, so
dass jeder offene Pull Request gesehen wird. Jeder bekommt die Risiko-Ampel eines Deploys (Migrationen rot; Lockfiles,
Env-Dateien, Build-Konfiguration und Größe gelb oder rot), allein aus den Dateien, die er ändert: `risk` in `--json`,
in der Liste gezeigt, wenn nicht grün. Die Einstellungen stehen in `~/.config/deploys/prs.json`, was die Durchläufe
taten, in `prs-state.json` daneben und im Journal.

## Was ein Durchlauf tut

Zuerst werden die fertigen Pull Requests gemergt. Während Konflikte gelöst werden (je Minuten), wird die Liste zwischen
zwei Konflikten neu gelesen, und was inzwischen fertig wurde, wird sofort gemergt. Nach 2 Stunden beginnt ein Durchlauf
keinen weiteren Konflikt, damit die lokalen Prüfungen der Repos ohne CI noch laufen; ein vom Zeitlimit abgebrochener
Durchlauf behält, was er getan hat, als letzten Durchlauf.

| Zustand | Bedeutet | Was passiert |
| --- | --- | --- |
| conflict | GitHub sagt `CONFLICTING` | Der Head-Branch wird in einem temporären Worktree eines zwischengespeicherten Klons ausgecheckt und die Basis hineingemergt. Hält git mit Konflikten an, löst ein headless `claude -p` sie dort, behält die Absicht beider Seiten und führt die Checks des Repos aus. Ein normaler Merge-Commit wird nur gepusht, wenn kein Konfliktmarker übrig ist und Claude mit `RESULT: PASS` endet. |
| behind | das Repo will aktuelle Branches | GitHub merged die Basis in den Branch (`update-branch` mit dem erwarteten Head-SHA). |
| ready | kein Entwurf, `MERGEABLE`, `CLEAN`, Checks grün, keine Änderungen verlangt | `gh pr merge --merge --match-head-commit <sha>` (Squash, wenn das Repo nur das erlaubt). |
| queued | das Repo hat einen lokalen Check (kein CI) | Auf diesem Mac geprüft, dann gemergt. Siehe „Repos ohne CI“ unten. |
| unknown | GitHub hat die Mergebarkeit noch nicht berechnet | Nichts. Beim ersten Lesen normal; der nächste Durchlauf liest neu. Nie eine Mitteilung. |
| draft | ein Entwurf, oder jeder `rescue/`-Branch | Nichts. Mit `set readyDrafts on` (Standard: aus) markiert `prs run` einen Entwurf als bereit zur Prüfung (`gh pr ready`); spätere Durchläufe prüfen und mergen ihn wie die anderen. Entwürfe bleiben: `rescue/`-Branches und Branches, an denen gerade eine Claude-Code-Sitzung auf diesem Mac arbeitet. |
| red, pending, changes, blocked | | Nichts. |

Regeln, die immer gelten:

- Nie ein Rebase, nie ein Force-Push, nie `gh pr merge --admin`, nie ein Merge mit roten oder fehlenden Checks
  (`set mergeWithoutChecks on` erlaubt ein Repo ganz ohne Checks).
- Ein Versuch je `repo#pr:headOid`. Ein neuer Push auf den Branch ist ein neuer Versuch.
- Ein gestapelter Pull Request, dessen Basis-Branch gemergt wurde, während er offen war, wird nicht gemergt (sein Code
  käme nie in den Standard-Branch): Er steht als blockiert da, bis du seine Basis umstellst. `develop`, `release/*` und
  andere lange lebende Branches zählen nicht. Stapel in eine noch offene Basis werden wie immer gemergt.
- Ein Pull Request, auf den ein Durchlauf gerade gepusht hat, wird im selben Durchlauf nicht gemergt; erst müssen
  seine Checks laufen. Höchstens ein Merge je Repo und Basis pro Durchlauf, weil sich die Basis bewegt hat und was
  GitHub über die anderen sagte, alt ist.
- Einen Branch, den eine beschäftigte Claude-Code-Sitzung auf diesem Mac ausgecheckt hat, überspringt er, damit er
  nie mit deren Pushes um die Wette läuft. Die Sitzungen kommen aus `~/.claude/sessions/*.json` und
  `claude agents --json` (Ordner, Branch, beschäftigt).
- Pull Requests aus Forks werden übersprungen.
- Immer nur ein Durchlauf: die Sperre `locks/prs` im Konfigurationsordner hält die PID ihres Durchlaufs
  (lib/x-joblock.sh). Eine Sperre eines hart beendeten Durchlaufs ist frei, sobald diese PID weg ist; ein Absturz
  blockiert also keine späteren Durchläufe.
- Sagt `deploys perf`, dass Speicher oder Swap knapp sind, fällt der Durchlauf aus und der nächste versucht es wieder.
- Claude läuft mit dem eigenen Login der CLI (`claude login`), nicht mit einem API-Schlüssel, und mit `--restricted`:
  die Claude-Einstellungen und MCP-Server des Repos werden ignoriert, und nicht benötigte Umgebungsvariablen dieses
  Macs werden entfernt.
- Es merged nur. Auto-Deploy bleibt, wie es ist; eine Plattform, die bei jedem Merge auf main deployt, tut das weiter.

## Mehrere Claude-Konten

Die eigenen Claude-Aufrufe von Deploy Center (Konflikte, Fixes eines roten Pull Requests, die Grenzabfrage) laufen mit
dem Login der CLI. Erreicht ein Konto seine Wochengrenze, speichere weitere und wähle, welches benutzt wird:

```bash
deploys prs claude accounts [--json]   # die gespeicherten Konten: Name, E-Mail, Tarif, Wochenverbrauch, wenn bekannt, welches benutzt wird
deploys prs claude add arbeit          # ein neuer Konto-Ordner; öffnet das Terminal, um sich einmal anzumelden (claude auth login)
deploys prs claude use arbeit          # Deploy Center benutzt es ab jetzt; `use default` geht zurück zum Login der CLI
deploys prs claude login arbeit        # in diesem Ordner neu anmelden
deploys prs claude remove arbeit       # diesen Ordner abmelden und löschen
```

Jedes Konto ist ein eigener CLI-Ordner unter `claude-profiles/` im Konfigurationsordner, einmal angemeldet und
behalten; `deploys` setzt `CLAUDE_CONFIG_DIR` auf das benutzte (`claude.json`, `active`). Nichts wechselt von selbst:
du wählst. Die Claude-App behält ihr eigenes Konto. `DEPLOYS_KEEP_CLAUDE_CONFIG=1` lässt ein `CLAUDE_CONFIG_DIR`, das du
selbst setzt, unangetastet.

## Konflikte, die dieser Mac nicht lösen kann: eine Claude-Routine

Manche Konflikte scheitern hier: git hält ohne Konflikte an („git merge failed without conflicts“), Claude lässt
Konfliktmarker stehen, antwortet nicht, ist an seiner Grenze, oder die Checks scheitern. `deploys prs set cloudResolve
on` (Standard: aus; in der App: Einstellungen > Pull Requests, „Konflikte, die dieser Mac nicht löst, an eine
Claude-Routine geben“) gibt so einen Pull Request an eine Claude-Code-Routine in der Cloud, dieselbe Art, die Autofix
nutzt, aber mit eigenem Prompt:

```bash
deploys prs cloud prompt               # der Prompt der Routine: in eine neue Routine auf claude.ai einfügen
pbpaste | deploys prs cloud set-token  # ihr API-Trigger-Token in den Schlüsselbund (DEPLOYS_PRS_ROUTINE_TOKEN hat Vorrang)
deploys prs cloud routine trig_XXXX    # ihre ID
deploys prs set cloudResolve on
deploys prs cloud status [--json]      # was eingerichtet ist, die neuesten Übergaben
```

Die Routine braucht die Repos angehängt und darf auf jeden Branch pushen (nicht nur `claude/`). Sie bekommt Repo,
Nummer, Basis, Head-Branch und Head-Commit und den Grund, warum es hier scheiterte, merged die Basis in den Branch
(ein Merge, nie ein Rebase), löst die Konflikte, führt die schnellen Checks aus und pusht normal. Sie öffnet, schließt
oder merged nie einen Pull Request; der nächste Durchlauf sieht den neuen Head und merged ihn wie gewohnt. Pull
Requests, die scheiterten, bevor der Schalter an war, werden auch übergeben. Eine Übergabe je `repo#pr:headOid`; hat
sich der Head nach 90 Minuten nicht bewegt, geht er wieder hinaus, so oft es nötig ist (keine Grenze). Mit
`cloudResolve` an und `autoResolve` aus gehen Konflikte direkt an die Routine, und auf diesem Mac läuft nichts.

## Gelöste Konflikte: erst ein Preview-Build

`deploys prs set cloudTypecheck on|off` (Standard: an). Ein Pull Request, dessen Konflikt gelöst wurde (von Claude auf
diesem Mac oder von der Routine), wird nicht sofort gemergt: erst ein Vercel-Preview-Build seines Heads, für jedes
Vercel-Projekt aus dem Repo. Er wird nur per Befehl gestartet (keine Claude-Session, kein lokaler Typecheck, keine GitHub
Actions) und kostet Build-Minuten. Grün: gemergt wie gewohnt. Rot: der Build-Fehler geht an die Claude-Routine
(`cloudResolve`; alle 90 Minuten erneut, solange sich der Head nicht bewegt), sonst behebt ihn Claude auf diesem Mac auf
dem Branch (`autoResolve`), und der neue Head wird wieder gebaut. Gemergt wie bisher, wenn es kein Vercel-Projekt gibt,
der Build nicht startet oder abgebrochen wird, nach 2 Stunden kein Ergebnis da ist, main des Projekts schon rot ist oder
keiner der beiden Wege an ist. Saubere Merges und Repos mit lokalem Check werden nicht gebaut. Eine früher eingerichtete
Routine behält ihren alten Prompt: `deploys prs cloud prompt` neu einfügen.

## Speed-Modus (ein Rückstau)

Kürzer erklärt: [Rückstau von Hunderten Pull Requests abarbeiten](https://deploycenter.app/de/anleitungen/rueckstau-von-hunderten-pull-requests-abarbeiten/).

`deploys speed on` (oder der Blitz im Kopf des Hauptfensters) ist für einen Rückstau von Hunderten Pull Requests.
Standardmäßig ist er aus. Solange er an ist, lässt launchd Runden ohne Pause laufen statt eines Durchlaufs alle
5 Minuten: GitHub wird einmal gelesen, und jedes Repo mit Arbeit bekommt einen eigenen Worker (`prs run` für dieses
Repo, mit eigener Sperre `locks/prs.<owner>__<name>`), so viele gleichzeitig, wie der Mac CPU-Kerne hat
(`speed set workers <n>`). Ein Repo mit vielen Konflikten bekommt mehrere Worker, die sich seine Pull Requests teilen
(`DEPLOYS_PRS_SHARD`). Die Runde hält die globale Sperre, der normale Durchlauf wartet also. Worker haben keine Grenzen
und dürfen mehrere Pull Requests in dieselbe Basis mergen; ein gescheiterter Merge wird in der nächsten Runde wieder
versucht. Was `prs set autoMerge|autoResolve` erlaubt, entscheidet weiterhin, was ein Worker überhaupt darf.

Nach einer Runde, die etwas gemergt hat, übergibt Autofix gescheiterte Builds ohne Grenzen (`speed set autofix off`).
Live stellen bleibt bei dir: nur mit `speed set deploy on` (standardmäßig aus) bringt
`deploy-changed --yes --skip-failed` alles Geänderte live. Eine Runde wartet nur, solange Speicher oder Swap knapp sind,
damit der Mac nicht hängt; eine hohe CPU-Last hält das Mergen nie auf.

`deploys speed auto on --threshold 50` schaltet ihn von selbst ein, wenn mindestens 50 Pull Requests gemergt oder
aktualisiert werden können, und unter der Hälfte davon wieder aus; `deploys speed status` sagt, warum er an ist, und
zeigt Merges pro Minute, Deploys und die Last. `deploys speed off` entfernt den launchd-Job `app.deploycenter.speed`
(einen von Hand geschriebenen Job dieses Namens ersetzt `speed on` und entfernt `speed off`).

### Der Lastwächter: zurücktreten, bevor dem Mac der Speicher ausgeht

`deploys speed set loadguard on` (Standard: aus; in der App: „Bei Überlast zurückschalten“ unter
Speed-Modus; `deploys jobs loadguard on|off`) fragt vor jeder Speed-Runde und jedem normalen Durchlauf
`deploys perf`. Solange perf ROT sagt (etwa eine Last von 138 auf 14 Kernen) oder der Speicher knapp wird (Druck auf
warn, Auslagern, wenig Swap übrig), tritt Deploy Center zurück, bevor RAM und Swap ausgehen:

- der Speed-Modus lässt ein Viertel seiner Worker laufen (mindestens einen) und wartet nicht mehr nur wegen der Last:
  was für diesen Mac bleibt, ist leicht (Merges und GitHubs Branch-Updates); knapper Speicher oder Swap hält eine
  Runde weiterhin an
- Konflikte verlassen diesen Mac: an die Claude-Routine, wenn `deploys prs set cloudResolve on` eingerichtet ist
  (siehe oben), sonst warten sie, ohne als Versuch zu zählen; lokale Checks von Repos ohne CI warten

Volle Leistung kommt zurück, sobald perf GRÜN sagt und der Speicher nicht knapp ist, frühestens 5 Minuten nach dem
Zurücktreten. Eine Mitteilung je Richtung; `deploys speed status` zeigt `load guard: STEPPED BACK (…)`, und `--json`
hat `loadGuard` {on, throttled, since, level, reasons}. Der Zustand steht in `loadguard-state.json`.

Wartet der Speed-Modus nur, weil die Last hoch ist (viele Claude-Code-Sitzungen gleichzeitig), schafft
`deploys speed focus on --yes` Platz (in der App: „Mac freiräumen für Speed-Modus“ in den Einstellungen oder im
Menü). Es bittet den Speed-Job, nicht den Befehl selbst, die Claude-App zu beenden (beschäftigte Sitzungen bekommen
bis zu 3 Minuten, um ihren Zug zu beenden; Transkripte und Dateien bleiben) und Claude-Code-Sitzungen in einem
Terminal zu beenden (`claude --resume <id>` setzt sie fort; `focus status` listet die Befehle). Ist der Rückstau 0,
oder brachten zwei Runden hintereinander, die die Bremse nicht anhielt, nichts, öffnet es die Apps wieder und schaltet
Speed aus, wenn focus ihn eingeschaltet hat. Dasselbe passiert, mit dem Fehler in der Meldung, wenn GitHub 30 Minuten
lang nicht gelesen werden konnte (zum Beispiel `gh` abgemeldet). `focus off` tut das sofort; `focus apps Claude,OtherApp` nennt weitere
Apps zum Beenden.

## Repos ohne CI

Für ein Repo ohne CI (GitHub Actions ausgeschaltet, um Geld zu sparen) übernimmt dieser Mac den Check:

```bash
deploys prs check acme/web "npm run typecheck && npm run build" --install "npm ci"   # --batch <1-200>, Standard 50
deploys prs check acme/web off
```

Seine Pull Requests sind dann `queued`, was auch immer ihre (fehlenden oder gescheiterten) Checks sagen. Ein
Durchlauf nimmt bis zu `--batch` davon (Standard 50, höchstens 200), die ältesten zuerst, je Basis-Branch: jede Basis
ist eine eigene Gruppe, so hält ein scheiternder Feature-Branch nur die auf ihm gestapelten Pull Requests auf, nicht
die gegen `main`. Er merged sie nacheinander auf die neueste Basis in einem Klon in `~/.config/deploys/prscheck/`
(`node_modules` und Build-Caches bleiben, `--install` läuft nur, wenn sich eine Lockfile geändert hat) und führt den
Befehl einmal aus: ein Build für die ganze Gruppe. Besteht er, bekommt jeder den Commit-Status
`deploy-center/verify` = success und wird in dieser Reihenfolge gemergt, solange sich die Basis nicht bewegt hat.
Scheitert er, wird die Gruppe bis zum ersten Pull Request halbiert, der sie rot macht, in etwa log2(n) weiteren Builds
(sechs für 50), nicht einem Build je Pull Request. Ein rotes Ergebnis läuft noch einmal (ein wackeliger Test
beschuldigt niemanden). Die davor werden gemergt; dieser bekommt `failure` und bleibt offen, und ein neuer Push ist ein
neuer Versuch. Allein zu bestehen reicht nicht: ein Pull Request, der ohne Konflikt merged, kann zusammen mit den
anderen den Build trotzdem brechen, und sie gemeinsam auf der neuesten Basis zu prüfen, fängt genau das.

Scheitert schon die Basis allein, wird kein Pull Request beschuldigt. Dann wird jeder wartende Pull Request gegen sie
allein als Fix versucht, drei je Durchlauf und einmal je Basis-Commit: zuerst der eigene Fix von Deploy Center, dann
der neueste, wo auch immer er in der Warteschlange steht, so dass einer, der nach dem Bruch geöffnet wurde, im nächsten
Durchlauf drankommt. Solange die Basis am selben Commit rot bleibt, wird keine Gruppe neu gebaut. Repariert keiner den
Default-Branch, macht Claude einen Fix-Pull-Request dafür (nicht für einen Feature-Branch, den repariert sein Autor).

`deploys prs check auto` listet, was es einrichten würde; `deploys prs check auto --yes` tut es, für jedes Repo, in das
in den letzten 30 Tagen gepusht wurde (deine und die deiner Organisationen, egal wer pushte) oder das offene Pull
Requests von dir hat (keine Entwürfe), und liest den Befehl aus dem Repo: Skripte in `package.json` (typecheck, lint,
test, build), `Package.swift`, ein `Makefile` mit `test` oder Python-Tests. Ein Repo ohne etwas zum Ausführen wird
gemergt, sobald es sauber merged. Es legt auch das Ruleset unten an, wo GitHub es erlaubt; `deploys prs check
<owner/name> off` entfernt dieses Ruleset wieder.

Ein Pull Request, an dem der Check scheitert, wird nie geschlossen und nie force-gepusht. Claude auf diesem Mac merged
die Basis in seinen Branch, behebt, was der Check fand, und pusht einen normalen Commit; der nächste Durchlauf prüft
ihn wieder. Klappt das nicht, wird es wieder versucht, sobald sich Basis oder Branch bewegen, höchstens dreimal am Tag
je Pull Request.

Der Befehl führt den Code des Pull Requests aus und bekommt deshalb die Umgebung, die Claude bekommt: keine Tokens oder
API-Schlüssel deiner Shell (ein Test, der einen braucht, liest ihn aus einer eigenen Datei). Was der Schlüsselbund des
Macs jedem Programm gibt, bleibt erreichbar. Git im behaltenen Klon führt keine Hooks des Repos aus.

Die Status-API ist kostenlos. Damit Sitzungen und Menschen nicht am Check vorbei mergen, verlange den Status
`deploy-center/verify` auf dem Basis-Branch (Settings > Rules > Rulesets, „Require status checks to pass“, ohne „up to
date“). Es braucht `set autoMerge on` und den Zeitplan, und es pausiert mit der Lastbremse wie der Rest.

## Doppelarbeit: `deploys overlap`

Viele Claude-Code-Sitzungen in einem Repo erledigen manchmal dieselbe Aufgabe zweimal. `deploys overlap` vergleicht, was
offen ist, und nennt jedes Paar, das dieselbe Arbeit sein könnte:

```bash
deploys overlap                      # Paare je Repo: gemeinsame Dateien, ähnliche Titel
deploys overlap --json               # {items, byKind, pairs: [{repo, a, b, files, sharedFiles, similarity, why}], errors}
deploys overlap --similar 0.7        # Titel müssen sich mehr ähneln (0 bis 1, Standard 0,5)
deploys overlap --hours 24           # Sitzungs-Branches mit einem Commit in den letzten 24 Stunden (Standard 72)
deploys overlap --notify             # jedes neue Paar einmal melden: Mac-Mitteilung, DEPLOYS_NOTIFY_CMD, der Push-Webhook
```

Verglichen wird je Repo: deine offenen Pull Requests (die ersten 100 Dateien von jedem), Branches unter dem Präfix von
`deploys sessions` (`claude/`) in dessen beobachteten Repos, die keinen offenen Pull Request haben (ihre Dateien gegen den
Standard-Branch, höchstens 30 je Repo), und die Claude-Code-Sitzungen, die auf diesem Mac laufen (`deploys
local-sessions`: die geänderten Dateien in ihrem Ordner und ihr Titel). Zwei überschneiden sich, wenn sie eine Datei
teilen oder ihre Titel sich ähneln: die Wörter ab drei Buchstaben ohne allgemeine wie „fix“ oder „update“, als
Jaccard-Index von mindestens `--similar` und mit zwei gemeinsamen Wörtern. Eine lokale Sitzung auf dem Branch eines Pull
Requests ist dessen Arbeit und wird nicht mit ihm verglichen. `deploys conflicts` ist die engere Sicht: nur Pull
Requests, nur Dateien, mit einer Merge-Reihenfolge.

`--notify` merkt sich das Gemeldete in `overlap-state.json` im Konfigurationsordner; ein Paar, das verschwindet, fällt
heraus und wird wieder gemeldet, wenn es zurückkommt. Der Push-Webhook von `deploys notify` ist der Weg aufs Telefon. Für
einen Blick alle 30 Minuten schalte die Vorlage in [examples/scheduled/](../examples/scheduled/README.de.md) ein
(`overlap-watch.sh`, ab Werk aus). Die Mac-App zeigt die Paare unter Einstellungen → Claude, „Doppelarbeit“, nach einem
Klick auf „Prüfen“.

Nur Anzeige und Mitteilung: nichts wird zurückgehalten, geschlossen, gemergt oder gestoppt. Der Test
(`tests/x/overlap.sh`) läuft mit einem erfundenen `gh` und liest die lokalen Sitzungen aus einer JSON-Datei, die
`DEPLOYS_OVERLAP_LOCAL` nennt (nur mit `DEPLOYS_TESTING=1`).

## Warum merged mein Pull Request nicht?

`deploys prs` zeigt den Zustand jedes einzelnen, und `deploys prs run --yes` endet mit einer Zeile „skipped“ und dem
Grund für jeden, den es in Ruhe gelassen hat. Die Meldungen sind englisch; hier stehen sie so, wie du sie siehst.

| Es steht da | Warum | Was tun |
| --- | --- | --- |
| autoResolve is off, autoMerge is off | dieser Teil ist nicht eingeschaltet | `deploys prs set autoResolve on`, `set autoMerge on` |
| the branch is in a fork | Pull Requests aus Forks werden nie angefasst | auf GitHub mergen |
| a Claude Code session on this Mac is working on this branch | ein Push liefe mit der Sitzung um die Wette | warten, bis sie untätig ist |
| tried once at this commit | ein Konfliktversuch je Commit; ein Merge oder Update wird nach 6 Stunden wieder versucht | einen neuen Commit pushen oder selbst lösen |
| cap of … per pass, per day, merges per pass reached | die Grenzen | der nächste Durchlauf, oder `set perRun`, `perDay`, `mergesPerRun` |
| the Mac is busy | Speicher oder Swap sind knapp | nichts: der nächste Durchlauf versucht es wieder |
| Claude is not available | abgemeldet oder an der Nutzungsgrenze | `deploys prs claude use <name>` mit einem anderen gespeicherten Konto, oder `claude auth login` |
| another pull request was merged into … in this pass | ein Merge je Basis und Durchlauf (mit `set train off` oder ohne Antwort von `claude agents`) | der nächste Durchlauf, oder `set train on` |
| a review is required | eine Regel auf GitHub | freigeben |
| the repo allows neither merge commits nor squash | Repo-Einstellungen | eines der beiden erlauben |
| red: checks failed | CI scheiterte, auch ein `deploy-center/verify`-Fehlschlag von vor `check off` | einen neuen Commit pushen |
| not merged: gh pr merge: … | GitHub lehnte den Merge ab | beheben, was es nennt (Regel, Merge-Queue); neuer Versuch nach einem neuen Push oder der genannten Zeit |
| does not merge onto … here | ein Konflikt, den GitHub noch nicht gemeldet hat | der nächste Durchlauf löst ihn |
| … moved during the check | die Basis änderte sich, während der Check lief | der nächste Durchlauf |
| failed the check | der Check ist mit diesem Pull Request rot | `~/.config/deploys/prscheck/<repo>.log` lesen; Claude versucht einen Fix |
| fixed … times today without success | die Fix-Grenze | selbst beheben oder bis morgen warten |
| already tried at this commit on this base | für genau diesen Stand wurde ein Fix versucht | pushen oder warten, bis sich die Basis bewegt |
| … itself fails the check | die Basis ist rot, kein Pull Request wird beschuldigt | einen Fix mergen; Claude macht einen für den Default-Branch |
| GitHub rejects a direct push to the base | das Ruleset „Deploy Center check“ hat keine Ausnahme | einen Pull Request öffnen, oder `deploys prs check <owner/name> off` |

## Wie lange was wartet

| Was | Wie lange |
| --- | --- |
| Ein geplanter Durchlauf | alle 5 Minuten |
| Ein Konfliktversuch | einmal je Commit des Branches; ein gescheiterter Klon oder Fetch zählt nicht |
| Ein gescheiterter Merge oder Branch-Update (kein lokaler Check) | 6 Stunden |
| Ein abgelehnter Merge nach dem lokalen Check | 6 Stunden (`DEPLOYS_PRSCHECK_MERGE_RETRY`); 15 Minuten, solange ein anderer Pflicht-Check läuft |
| Claudes Fixes eines roten Pull Requests oder einer roten Basis | 3 am Tag (`DEPLOYS_PRSCHECK_FIXES`), einer je Commit und Basis |
| Grenzen | `perRun` 2 und `perDay` 8 Konfliktversuche und Updates, `mergesPerRun` 10 |

## In der App

Das Menü zeigt eine Zeile wie „PRs: 2 Konflikte, 1 wird gelöst, 3 heute gemergt“ und einen Eintrag „Jetzt lösen und
mergen“. Eine Mitteilung geht einmal je `repo#pr:headOid` für einen Konflikt hinaus und einmal für jeden Merge oder
Fehlschlag. Einstellungen > Deploy hat die Schalter für Lösen, Mergen und den 5-Minuten-Zeitplan.

Der **Review-Eingang** listet die offenen Pull Requests, die dich brauchen: dein Review ist gefragt, Änderungen wurden
verlangt, jemand hat seit deinem letzten Blick geschrieben, oder es gibt einen Konflikt. Öffnen: „Review-Eingang …“ im
Pull-Request-Menü oder in der Befehlspalette (⌘K) „Review-Eingang“ suchen. GitHub wird nur beim Öffnen des Fensters und
bei „Neu laden“ gefragt. „Öffnen“ zeigt den Pull Request, „Als gelesen markieren“ räumt ihn ab, „An eine Sitzung …“
gibt ihn an eine Claude-Sitzung deiner Wahl. Gemergt wird dort nichts.

**Speed-Modus live** zeigt den laufenden Speed-Modus (siehe oben): was gerade eingesammelt und gemergt wird. Öffnen: ⌘K
oder die Kachel „Einsammeln“ im Leitstand. Die Schalter wirken echt: Eingeschaltet mergt der Speed-Modus in parallelen
Runden, und mit „Nach jeder Runde deployen“ deployt er. „Mac freiräumen für Speed-Modus“ fragt erst nach und beendet dann
die Claude-App und alle Claude-Code-Sitzungen auf diesem Mac.

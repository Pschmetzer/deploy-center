# Ideen, Runde 35

Aus dem Code gelesen (Stand nach Runde 34) und, wo es ohne Konto ging, mit kleinen Aufrufen nachgestellt.
Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

## cli

- [Bug|S] lib/schedule.sh, lib/morning.sh, lib/x-tasks.sh, lib/autoship.sh — `schedule daily`, `morning schedule on`, `tasks schedule on`, `autoship on` enden ohne launchctl (Linux) mit Exit 1, obwohl alles geschrieben ist (`command -v launchctl && echo` als letzte Zeile) → `! command -v … || echo`. Status: PR.
- [Bug|M] lib/x-zones.sh, lib/x-calendar.sh — eine Sperrzeit, die am Vorabend begann (`sat,sun 22:00-06:00`), fehlt am Montagmorgen in `zones` und `calendar`, obwohl `freeze` „geschlossen“ sagt → auch den Vortag lesen, nur was in den Zeitraum reicht. Status: PR.
- [Bug|S] lib/x-agenda.sh — benannte Tages-Deploys (`schedule daily --name`) fehlen im `agenda` und damit im Kalender → auch `.named` lesen. Status: PR.
- [Bug|S] lib/nightly.sh — `nightly history` zeigt UTC ohne es zu sagen → Ortszeit (`strflocaltime`). Status: PR.
- [Bug|S] lib/x-stale-branches.sh — nur die ersten 100 offenen PRs: Branches mit einem PR auf Seite 2 gelten als verwaist → alle Seiten. Status: PR.
- [Bug|S] lib/morning.sh — alte Morgenberichte werden bei einem Leerzeichen im Konfigurationspfad nie aufgeräumt, `rm` zielt auf einen relativen Pfad → Zeile für Zeile lesen. Status: PR.
- [Robust|S] lib/x-after-hours.sh — `--project` lässt bei einem Fehler eine gefilterte Kopie des Journals im Temp-Ordner → beim Beenden löschen. Status: PR.
- [Bug|S] lib/notes.sh (streak), lib/morning.sh, lib/x-calendar.sh — unbekannte Option endet mit Exit 1 statt 2 → `die_usage`. Status: PR.

## integrationen

- [Bug|S] integrations/vscode/src/extension.ts — nach dem Start eines Deploys beginnt das Verfolgen erst, wenn man die Meldung schließt; bis dahin bleibt die Sperre „wird schon gestartet“ → zuerst verfolgen, die Meldung nicht abwarten. Status: offen.
- [Bug|S] integrations/vscode/src/repo.ts — ein SSH-Alias ohne Benutzer (`github-work:me/app`) passt zu keinem Projekt → Benutzer im scp-Muster optional. Status: offen.
- [Bug|S] integrations/vscode/src/extension.ts — liefert ein Anbieter beim Verfolgen kurz nichts, heißt es sofort „Ergebnis unbekannt“ → bei Teilfehlern weiter warten. Status: offen.
- [Bug|S] integrations/statuspage/statuspage.sh — „Coming next“ fragt `notes` nur mit dem Namen; gibt es ihn auf zwei Plattformen, kommen fremde Commits → `plattform:name`. Status: offen.
- [Robust|S] integrations/lib/post.sh — frühe `return 1` in `webhook_send` und `mail_send` lassen die eigenen INT/TERM-Traps des Aufrufers ersetzt → bei jedem Ausgang zurücksetzen. Status: offen.

## skripte

- [Bug|S] scripts/check-workflows.py — liest nur `*.yml`, und `jobs:` mit Kommentar oder CRLF lässt jede Job-Prüfung still aus → `*.yaml` dazu, `jobs:` per Regex finden. Status: offen.
- [Bug|S] scripts/check-bash32.py, scripts/check-secrets.py — ein `<<` in `$(( 1 << n ))` gilt als Heredoc und schaltet die Prüfung für den Rest der Datei ab → Arithmetik ausnehmen. Status: offen.
- [Bug|S] scripts/check-links.py — „außerhalb der Seite“ ist ein reiner Präfixvergleich (`site-old/` gilt als innen) → `commonpath`. Status: offen.
- [Bug|S] scripts/check-release.py — ein Appcast ohne `<channel>` oder ohne Eintrag geht durch → als Problem melden. Status: offen.
- [Idee] scripts/check-secrets.py — `curl --user=…`, `-u"$u:$p"`, `--header=…` rutschen durch. Status: offen (eine neue, strengere Regel; nach den Regeln dieser Runden nicht ohne Rückfrage).
- [Idee] scripts/check-disables.sh — prüft nicht, dass jede Ausnahme einen Grund nennt, wie ihr Kopf sagt. Status: offen (neue Prüfregel).

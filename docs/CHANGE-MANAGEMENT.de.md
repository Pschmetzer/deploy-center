# Change-Management mit Deploy Center

Die deutsche Fassung von [CHANGE-MANAGEMENT.md](CHANGE-MANAGEMENT.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Wie ein Team Änderungen an der Produktion mit Deploy Center steuert, so wie ein Prüfer einen Change-Prozess liest (ITIL,
SOC 2 CC8, ISO 27001 A.8.32): Jeder Change bekommt eine Klasse, wird freigegeben, wenn er muss, geht in einer vereinbarten
Zeit live, hat einen Weg zurück, wird danach geprüft und hinterlässt einen Nachweis. Es gibt keinen Server: Die Regeln
stehen in `deploy-center.json` im Repo ([Team-Modus](TEAM.de.md)), jeder Mac und die iPhone-App lesen dieselbe Datei, und
der Nachweis ist das Journal auf jedem Mac. Nichts hier startet einen Deploy von selbst.

## 1. Den Change einordnen

`deploys cab` sortiert, was gemergt, aber nicht live ist, in drei Klassen, wie ein Change Advisory Board sie liest:

| Klasse | Wann |
|---|---|
| Notfall (Emergency) | ein wartender Titel sagt hotfix, emergency, urgent, incident, SEV-1/2 oder P0 |
| Normal | das Risiko ist unbekannt, der Diff berührt mehr als Abhängigkeiten (Migrationen, Konfiguration, Env-Dateien, Workflows, ein Revert) oder der Diff ist groß (mehr als 30 Dateien oder 500 Zeilen) |
| Standard | alles andere: geringes Risiko oder nur Abhängigkeiten mit ihrem Manifest |

`deploys cab --markdown` ist die Liste für das wöchentliche CAB-Treffen, mit den Freigaben, die jedes Projekt braucht. Die
iPhone-App nutzt dieselben Regeln (`ios/App/ChangeClass.swift`, gegen dieselben Fälle getestet).

Dein Team kann in `deploy-center.json` eigene Größengrenzen setzen, oben oder je Projekt:
`"changeClasses": {"maxFiles": 80, "maxLines": 2000}` (siehe [Team-Modus](TEAM.de.md)). Migrationen und Konfiguration
bleiben normale Changes, egal was die Grenzen sagen.

## 2. Freigeben

`approvals` in `deploy-center.json` ist das Vier-Augen-Prinzip: Ein Produktions-Deploy braucht so viele Freigaben von
anderen als der Person, die deployt (ein Review am Pull Request oder ein Label). `approvalsValidHours`, `dismissStale` und
`blockOnChangesRequested` machen es strenger. Siehe [Vier-Augen-Prinzip](TEAM.de.md).

## 3. In einer vereinbarten Zeit ausliefern

- `window`: Deploys nur in diesen Stunden (zum Beispiel Dienstag und Donnerstag 10–12 Uhr).
- `freeze`: keine Deploys für eine Zeitspanne (Jahresende, ein Launch). `freezeExempt: true` unter einem Projekt hebt den
  Freeze auf oberster Ebene der Datei für dieses auf (eine Doku-Seite). `deploys holidays --region BY --upcoming --dates`
  zeigt offline berechnete Feiertage für einen Freeze oder `deploys schedule skip`.
- `releaseTrain`: feste Tage und eine Uhrzeit, zu denen das Team gemeinsam ausliefert; `deploys release-train` zeigt die
  nächsten Abfahrten.
- `deploys calendar --out deploys.ics` schreibt gesperrte Zeiten und geplante Läufe als Kalender zum Teilen; die iPhone-App
  erzeugt einen aus der Teamdatei (Fenster und Freezes) und sagt, wann das nächste Fenster öffnet, in ihrer Zeit und mit der
  Teamzeit daneben, wenn beide sich unterscheiden.

Außerhalb des Fensters oder im Freeze lehnen jeder Mac und die iPhone-App mit Grund ab; `--force "warum"` ist der Notfall-
Weg (Break Glass) und landet im Journal. `deploys freeze-breaches` zeigt Produktions-Deploys, die ohne das im Freeze live
gingen (aus dem Dashboard eines Anbieters oder von einem Mac, der die Datei nicht gelesen hat).

## Eine Change-Notiz

Für die Change-Notiz hat die iPhone-App noch keine Oberfläche; vom Telefon lässt sie sich heute nicht teilen. Die Notiz enthält: Projekt und Commit, die Commits, die live gehen, Klasse und
Risiko, wer freigegeben hat und das Ticket. `changeNoteTemplate` in `deploy-center.json` legt das eigene Format des Teams
fest (höchstens 4096 Bytes), mit Platzhaltern in geschweiften Klammern: `{project}`, `{sha}`, `{commits}`, `{count}`,
`{class}`, `{risk}`, `{approvers}`, `{ticket}`, `{when}`, `{by}`. Sie werden einmal ersetzt; nichts wird ausgeführt, und
ein unbekannter Platzhalter bleibt stehen. Aus einem Deploy-Fenster entsteht auch der Text für eine Statusseite („Wartung
Di, Do 10:00–12:00 (Europe/Berlin): …“).

```json
"changeNoteTemplate": "[{class}] {project} {sha} — {ticket}\nfreigegeben von {approvers}\n{commits}"
```

## 4. Einen Weg zurück haben

`requireRollbackPlan: true` lehnt einen Produktions-Deploy ab, wenn weder das Journal noch der Anbieter (was gerade live
ist) einen erfolgreichen Produktions-Deploy des Projekts zeigt, zu dem man zurückrollen kann; `requireRollbackPlan: 30` verlangt zusätzlich, dass er höchstens 30 Tage
alt ist. Der erste Deploy eines Projekts braucht `--force "erster Deploy"`. `deploys rollback <projekt>` (mit `--yes`) ist
der Weg zurück selbst.

## 5. Nach dem Livegang prüfen

`deploys verify <projekt>` fragt nach einem Deploy die Health-Pfade des Projekts ab (`health`, `checks`) und rollt zurück,
wenn sie scheitern (außer mit `--no-rollback`). Eine gescheiterte Prüfung und ihr Rollback landen im Journal; eine
bestandene Prüfung zeigt ihr Ergebnis und schreibt nichts. Auf dem iPhone landet die Bestätigung, dass ein Deploy geprüft
wurde, im Audit-Log der App (`deploy.verified`); ein Produktions-Deploy, der seit mehr als 30 Minuten ohne sie live ist,
kommt auf die Liste für eine Erinnerung (`ChangeLog.unverified`).

## 6. Den Nachweis aufbewahren

- Das Journal (`deploys journal`, `deploys journal verify`) enthält jeden Deploy, Rollback und jedes `--force` mit wer und
  warum, in einer Hash-Kette, die eine geänderte oder entfernte Zeile zeigt.
- Das Team-Journal enthält jede angefragte, erteilte und übergangene Freigabe.
- `deploys compliance` prüft die Kontrollen (Freigaben gesetzt, ein Freeze oder Fenster, Beobachter) und sammelt die Belege
  für ein Audit in einem Ordner.
- Die iPhone-App führt ein eigenes Audit-Log im selben Format, mit der Change-Klasse eines Deploys (`changeClass`);
  `deploys audit import` führt es mit den Journalen zusammen.
- `deploys change-log [<projekt>] [--days 30] [--json]` listet die Änderungen an Produktion aus dem Journal, neueste zuerst:
  Deploys, die live gingen oder scheiterten, Rollbacks und jedes `--force`, mit wer, warum und der Change-Klasse. Die
  iPhone-App (`ios/App/ChangeLog.swift`) ergänzt Änderungen an Produktions-Umgebungsvariablen (nur Namen), Domains und dem
  Auto-Deploy-Schalter und zählt je Monat den Anteil der Notfall-Changes (Ziel: unter 10 %) und die Change-Fehlerquote je Klasse.

## Auf dem iPhone

Die iPhone-App liest dieselbe `deploy-center.json` (`ios/App/TeamRules.swift`): Beobachter, Freeze (mit
`freezeExempt`), Fenster und Freigaben lehnen einen Produktions-Deploy vom Telefon so ab wie am Mac, `requireRollbackPlan`
hält einen Deploy zurück, wenn der Verlauf beim Anbieter keinen erfolgreichen zeigt, zu dem man zurück kann (ein `--force` gibt es am Telefon nicht: Der erste Deploy kommt vom Mac), und `iphone` begrenzt, was das Telefon überhaupt darf. Sie deployt nie von selbst: Jeder Deploy ist ein Tipp und Face ID.

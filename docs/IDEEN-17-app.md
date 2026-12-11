# Deploy Center – Ideen, Runde 17 (Mac-App, bestehende Oberfläche)

Ideen für die vorhandene Oberfläche der Mac-App (`app/*.swift`). Nichts davon startet einen Build, Deploy oder Rollback.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Hauptfenster
1. Wartezeit in der Schlange: „Platz 4 von 7 (etwa 4 Min)“ aus der üblichen Build-Zeit und der Zahl paralleler Builds. Beleg: `Store.queueText` nannte nur den Platz. Status: PR.
2. Zeile „hier nicht deploybar“ bricht auf kleinen Fenstern um (zwei Zeilen) statt abgeschnitten zu werden, mit Tooltip zum Grund. Beleg: `Row.reasonLine` hatte `lineLimit(1)`. Status: PR.
3. Fehlgeschlagene Zeile: den ersten Satz der Fehlerursache auch bei einem Fehler aus einem früheren Lauf zeigen (heute nur im aktuellen Lauf, sonst „Zuletzt deployt … · Error“). Status: offen.
4. Hängendes INITIALIZING: nach dem Doppelten der üblichen Zeit ein Hinweis „hängt die Bereitstellung?“ mit Link zum Log, auch in der Phase vor dem Build. Beleg: die Warnfarbe in `Row.status` gilt nur für `.running`. Umgesetzt als `StuckHint` (Knopf „Hängt es? Log“, ohne übliche Zeit nach 10 Min vor dem Build). Status: PR.
3. Fehlgeschlagene Zeile: den ersten Satz der Fehlerursache auch bei einem Fehler aus einem früheren Lauf zeigen (heute nur im aktuellen Lauf, sonst „Zuletzt deployt … · Error“). Beleg: `Row.reasonLine` las nur `.failed` des laufenden Laufs; jetzt aus dem Journal (`Journal.lastEnded`, `Row.earlierError`). Status: PR.
4. Hängendes INITIALIZING: nach dem Doppelten der üblichen Zeit ein Hinweis „hängt die Bereitstellung?“ mit Link zum Log, auch in der Phase vor dem Build. Beleg: die Warnfarbe in `Row.status` gilt nur für `.running`. Status: offen.
5. Warteschlange: Zeile „wartet auf <Backend>“ mit Knopf „Backend zuerst zeigen“, der zur Zeile springt. Status: offen.
6. Filterleiste: aktive Filter als Chips mit „×“ und einem „Alle Filter löschen“; heute ist ein aktiver Filter in kleinen Fenstern schwer zu erkennen. Umgesetzt als `ActiveFilterChips` (`ActiveFilters.list`, `.removing`). Status: PR.
5. Warteschlange: Zeile „wartet auf <Backend>“ mit Knopf „Backend zuerst zeigen“, der zur Zeile springt. Regel jetzt in `QueueBlock.backend`, Link in `Row.status`. Status: PR.
6. Filterleiste: aktive Filter als Chips mit „×“ und einem „Alle Filter löschen“; heute ist ein aktiver Filter in kleinen Fenstern schwer zu erkennen. Status: offen.
7. Werkzeugleiste: Beschriftungen der Knöpfe in schmalen Fenstern in ein „Mehr“-Menü falten, statt sie abzuschneiden. Umgesetzt mit `ViewThatFits` im Kopf des Fensters (`HeaderFold`). Status: PR.
8. Leerer Zustand bei Suche ohne Treffer: gibt es schon („Nichts passt zu …“, „Suche leeren“, Hinweis auf ausgeblendete Treffer; `MainWindow`, leere Liste). Geprüft, nichts zu tun. Status: erledigt (war vorhanden).
9. Große Projektlisten: `queueText` und `waitReason` je Zeile nur neu rechnen, wenn sich die Schlange ändert (Cache je Schlangenstand). Status: offen.
10. VoiceOver: die Wartezeit der Schlange in `spoken` vorlesen (sie steht jetzt im Text). Status: PR (folgt aus 1).
11. Tastatur: Pfeil hoch/runter springt zwischen Zeilen, Leertaste hakt an, Return öffnet die Details. Status: offen.
12. Fehlerzustand der Liste: bei „konnte nicht laden“ den letzten Stand grau zeigen mit „Stand von vor 12 Min“ und Knopf „Neu laden“. Das Banner nannte nur die Uhrzeit; jetzt `StaleList` (graue Zeilen, Alter, „Neu laden“). Status: PR.
11. Tastatur: Pfeil hoch/runter springt zwischen Zeilen, Leertaste hakt an, Return öffnet die Details. Umgesetzt mit der Auswahl der Liste als Markierung (`ListKeys`), in ⌘/ aufgeführt. Status: PR.
12. Fehlerzustand der Liste: bei „konnte nicht laden“ den letzten Stand grau zeigen mit „Stand von vor 12 Min“ und Knopf „Neu laden“. Status: offen.

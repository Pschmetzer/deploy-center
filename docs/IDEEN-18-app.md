# Deploy Center – Ideen, Runde 18 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), vor allem für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen
1. Letzter Schritt je Sitzung: „letzter Schritt vor 3 min: Edit“ aus `idleS` und `lastTool`, wenn kein Bash-Aufruf läuft. Beleg: die Zeile zeigte nur „wartet“/„arbeitet“, die CLI (`deploys control`) nennt den letzten Schritt schon. Umgesetzt als `SessionControlText.lastStep`. Status: PR.
2. Laufende Aufrufe aufklappbar: jeder Bash-Aufruf mit Alter, Prozesszahl und Befehl. Beleg: `calls` stand nur im Dialog von „Test abbrechen“. Umgesetzt (`SessionControlText.callLines`). Status: PR.
3. „Stoppen lassen“ fragt vorher, wie „Test abbrechen“: es unterbricht die Arbeit der Sitzung. Die Rückfrage nennt, was die Sitzung gerade tut (`SessionControlText.stopQuestion`). Status: PR.
4. Vorlagen im Nachrichtenfenster: „Wie ist der Stand?“, „Tests laufen lassen und berichten“, „Committen und pushen, was fertig ist“. Nur Text; nichts wird freigegeben. Eine Vorlage füllt nur das Feld. Status: PR.
5. Schalter „nur hängende“ mit Zähler, damit bei vielen Sitzungen sichtbar bleibt, welche Hilfe braucht. Umgesetzt als Schalter „Nur hängende (n)“, gemerkt. Status: PR.
6. Fehlerzustand: wenn `deploys control list` scheitert, die letzte Liste grau mit Alter und „Neu laden“ zeigen. Beleg: `refresh()` leerte `sessions` bei jedem Fehler. Jetzt `SessionControlText.failedNote`, graue Liste ohne Aktionen. Status: PR.
7. Je Zeile „Im Finder zeigen“ (der Ordner der Sitzung) und „Sitzungs-ID kopieren“. Der Finder-Knopf erscheint nur, wenn der Ordner existiert (`SessionControlText.folderURL`). Status: PR.
8. „Aktualisiert vor 20 s“ und ein Knopf „Neu laden“ im Fenster (heute nur alle 20 s von selbst). Umgesetzt (`SessionControlText.updatedText`, ⌘R). Status: PR.

## Hauptfenster
9. Fußzeile: „2 angehakte Zeilen sind ausgefiltert“ mit Knopf „Zeigen“, damit ein Deploy keine Zeilen mitnimmt, die man gerade nicht sieht. Umgesetzt (`HiddenTicks`); „Zeigen“ leert Suche und „Nur mit Änderungen“. Status: PR.
10. Tastatur: ⌥↓ / ⌥↑ springt zur nächsten / vorigen fehlgeschlagenen Zeile (baut auf Runde 17, Idee 11). Status: PR (`app/FailedJump.swift`, springt im Kreis, überspringt eingeklappte Gruppen).

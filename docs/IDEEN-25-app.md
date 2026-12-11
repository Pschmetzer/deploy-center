# Deploy Center – Ideen, Runde 25 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Die Suche findet auch den eigenen Namen einer Sitzung („Umbau Login“), nicht nur Ordner, Zustand und Befehl. Status: PR (`SessionControlText.matches(_:_:label:)`; im Demo-Modus nicht, wie die Zeile ihn dort verbirgt).
2. Tempo: neben der Laufzeit „12 Schritte/h“, wenn es genug Schritte gibt; zeigt, welche Sitzung zügig arbeitet. Status: PR (`SessionControlText.pace`; ab 30 Minuten und 10 Schritten).
3. Neue Sitzung: ein kleines Kennzeichen „neu“ in den ersten fünf Minuten nach dem Start. Status: PR (`SessionControlText.isNew`).
4. Filter nach Herkunft (CLI, VS Code, Desktop …), sobald Sitzungen aus mehr als einer Herkunft laufen. Status: PR (`SessionControlText.origins`, `byOrigin`; nicht gemerkt, da die Herkünfte wechseln).
5. Speicherwarnung in der Summe: über 8 GB zusammen färbt sich die Zeile und sagt es. Status: PR (`SessionControlText.memoryHeavy`).
6. Namen aufräumen: „Alle Namen entfernen“ im Menü des Fensters, mit Rückfrage. Status: PR (`SessionControlText.clearLabelsQuestion`; das Fenster hat kein eigenes Menü, darum ein Link unter der Liste ab zwei Namen, nicht im Demo-Modus).
7. Mitteilungsprobe: ein Knopf schickt eine Test-Mitteilung, damit man sieht, ob macOS sie zeigt. Status: PR (`SessionControlText.testResult`; sagt, wo man nachsieht, wenn keine erscheint).
8. Wartende zuerst: wer auf eine Nachricht wartet, steht in der Reihenfolge direkt unter den hängenden (Schalter). Status: PR (`SessionControlText.waitingFirst`; die Reihenfolge innerhalb bleibt, angeheftete zuerst).

## Hauptfenster

9. ⌥⌘C kopiert die Seiten-Adresse der hervorgehobenen Zeile (wie im Menü „Mehr“; im Demo-Modus aus). Status: PR (`ListKeys.siteAddress`, `addressToast`).
10. ⌥⌘E öffnet die hervorgehobene Zeile in einem eigenen Fenster. Status: PR (`ListKeys.windowKey`; nur wo das Menü es anbietet, sonst ein Ton).

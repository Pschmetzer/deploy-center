# Deploy Center – Ideen, Runde 30 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Suchwort `is:named`: Sitzungen mit eigenem Namen (im Demo-Modus keine, wie die Zeile). Status: PR (`SessionControlText.ownToken`).
2. Suchwort `dir:<Text>`: sucht nur im Ordnernamen, nicht im Befehl oder Zustand. Status: PR (`SessionControlText.isToken`; ein Teil des Namens genügt).
3. Sortieren „Am längsten laufend“: die älteste Sitzung zuerst (`startedAt`), das Gegenstück zu „Neueste zuerst“. Status: PR (`SessionControlText.byAge`; hängende bleiben oben).
4. „Gerade beendet (3)“: die Überschrift zählt die gezeigten beendeten Sitzungen. Status: PR (`SessionControlText.endedTitle`; ab zwei).
5. Tooltip an „CPU 140 %“: über 100 % heißt, die Sitzung nutzt mehr als einen Kern. Status: PR (`SessionControlText.usageHelp`; nennt die Zahl der Kerne, aufgerundet).
6. „Laufende Befehle kopieren“: die laufenden Bash-Befehle aller Sitzungen (maskiert), je Zeile Ordner und Befehl. Status: PR (`SessionControlText.runningText`; Knopf neben „Bericht kopieren“, nur wenn einer läuft).
7. Mitteilungen nennen den eigenen Namen der Sitzung, wenn es einen gibt (im Demo-Modus den maskierten Ordner). Status: PR (`SessionControlText.notifyName`; hängt, Frage offen, wartet, fertig).
8. Suchwörter `is:pinned` und `is:muted`. Status: PR (`SessionControlText.ownToken`; auch in „3 von 8“ gezählt).

## Hauptfenster

9. ⌥⌘V kopiert die wartenden Commits der hervorgehobenen Zeile (wie „Wartende Commits kopieren“ im Menü). Status: PR (`Row.waitingCopy`, `ListKeys.commitsToast`; ohne wartende ein Piepton).
10. ⌥⌘L kopiert den Fehler der hervorgehobenen Zeile, wenn ihr letzter Deploy fehlschlug (wie „Fehler kopieren“). Status: PR (`ListKeys.errorText`; maskiert wie im Menü, sonst ein Piepton).

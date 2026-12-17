# Deploy Center – Ideen, Runde 31 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Suchwörter `is:heavy` (CPU ab 200 % oder Speicher ab 4 GB, wie die orange Zahl) und `is:unread` (eine Nachricht wartet noch). Status: PR (`SessionControlText.isToken`).
2. Nachricht liegt lange: „Nachricht wartet seit 12 min“ wird ab 10 Minuten orange, mit dem Hinweis, dass die Sitzung keinen Schritt macht. Status: PR (`SessionControlText.pendingStale`, `pendingHelp`).
3. „Als Vorlage merken“ im Nachrichtenfenster: der Text kommt unter die eigenen Vorlagen (einmal, nicht wenn er wie ein Schlüssel aussieht). Status: PR (`SessionControlText.addingTemplate`; im Vorlagen-Menü, nur einzeilige Texte).
4. Der kopierte Bericht nennt die eigenen Namen der Sitzungen (im Demo-Modus nicht). Status: PR (`SessionControlText.report`; der Name steht in Anführungszeichen hinter dem Ordner).
5. „Gerade beendet“: Rechtsklick kopiert auch den Ordnerpfad (im Demo-Modus aus). Status: PR (`SessionControlText.copyablePath`, wie bei laufenden Zeilen).
6. „Alle stumm schalten …“: alle laufenden Sitzungen stumm, mit Rückfrage; das Gegenstück zu „Alle wieder einschalten“. Status: PR (`SessionControlText.unmutedCount`, `muteAllQuestion`; ab zwei nicht stummen).
7. „Alle Ordner kopieren“: die Pfade der laufenden Sitzungen, je Zeile einer, ohne doppelte (im Demo-Modus aus). Status: PR (`SessionControlText.folderPaths`; Rechtsklick auf „Bericht kopieren“).
8. Suchwort `is:long`: Sitzungen, die seit über acht Stunden laufen (wie der Hinweis „vielleicht neu beginnen“). Status: PR (`SessionControlText.isToken` über `longHint`).

## Hauptfenster

9. ⌥⌘J kopiert die Notiz der hervorgehobenen Zeile. Status: PR (`ListKeys.noteCopy`; ohne Notiz und im Demo-Modus ein Piepton).
10. ⌥⌘Y kopiert den Namen der hervorgehobenen Zeile, z. B. für `deploys` im Terminal (im Demo-Modus maskiert). Status: PR (`ListKeys.nameCopy`, `nameToast`).

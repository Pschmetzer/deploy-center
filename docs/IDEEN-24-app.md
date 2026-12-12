# Deploy Center – Ideen, Runde 24 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Zeichen zählen im Nachrichtenfenster: ab 1500 Zeichen steht „1834 / 2000“ darunter, über 2000 ist „Senden“ aus (die CLI nimmt nicht mehr an). Status: PR (`SessionControlText.lengthNote`, `canSend`; gezählt wie die Shell zählt, nach Unicode-Zeichen, am gekürzten Text).
2. Sortieren „Neueste zuerst“ nach Startzeit (`startedAt`), damit die gerade begonnene Sitzung oben steht. Status: PR (`SessionControlText.byStart`).
3. „Nächste wartende“ (⌘J): öffnet das Nachrichtenfenster der Sitzung, die am längsten auf eine Nachricht wartet. Gesendet wird erst mit „Senden“. Status: PR (`SessionControlText.longestWaiting`; ein gespeicherter Entwurf steht schon im Feld).
4. Menüleiste: unter der Zusammenfassung bis zu drei hängende oder wartende Sitzungen mit Ordnernamen; ein Klick öffnet das Fenster. Status: PR (`SessionControlText.menuLines`; hängende zuerst, dann die am längsten wartenden).
5. „Übergeben“-Blatt: Knopf „Kopieren“ für die gezeigten Zeilen (schon maskiert). Status: PR (`SessionControlText.handedCopy`; mit einer Überschrift, die den Ordner nennt).
6. Mitteilungen für eine Stunde pausieren: ein Knopf, der alle Mitteilungen der Sitzungen bis zu einer Uhrzeit anhält und sie nennt. Status: PR (`SessionControlText.isPaused`, `pauseText`; ein Klick auf die Uhrzeit schaltet sie wieder ein; was in der Pause geschah, wird danach nicht nachgemeldet).
7. Lange Sitzung: nach acht Stunden Laufzeit ein leiser Hinweis „läuft seit 9 h – vielleicht neu beginnen“. Status: PR (`SessionControlText.longHint`; nur ein Hinweis, nichts wird beendet).
8. Ordnerpfad kopieren: Rechtsklick auf den Ordner-Knopf; im Demo-Modus aus. Status: PR (`SessionControlText.copyablePath`).

## Hauptfenster

9. ⌥⌘G öffnet das Repo der hervorgehobenen Zeile bei seinem Git-Host (wie „Repo öffnen“ im Menü). Status: PR (`ListKeys.repoURL`; im Demo-Modus aus wie im Menü, sonst ein Ton).
10. ⇧⌥⌘K (⌥⌘K ist der globale Hotkey der Befehlspalette) prüft die Seite der hervorgehobenen Zeile jetzt (eine Anfrage, nichts wird deployt). Status: PR (`ListKeys.canCheckSite`; das Ergebnis kommt als Meldung wie im Menü).

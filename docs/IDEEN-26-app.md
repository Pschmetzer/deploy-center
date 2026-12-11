# Deploy Center – Ideen, Runde 26 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Das letzte Ereignis in Worten: der Zustand einer Zeile erklärt im Tooltip, was zuletzt geschah („hat ihren Schritt beendet“, „verdichtet ihren Kontext“). Status: PR (`SessionControlText.eventText`; ein unbekanntes Ereignis steht mit seinem Namen da).
2. Die Tastenkürzel des Sitzungsfensters (⌘F, ⌘R, ⌘J) stehen in der Liste der Tastenkürzel (⌘/). Status: PR (eigene Gruppe in `ShortcutCatalog`).
3. „Alle hängenden stoppen lassen …“: bittet jede hängende Sitzung, anzuhalten und zu berichten, nach einer Frage, die sie nennt. Nichts wird mit Gewalt beendet. Status: PR (`SessionControlText.stopAllQuestion`; ab zwei hängenden, eine hängt schon an ihrem eigenen Knopf).
4. Stumm geschaltete zählen: eine Zeile „2 stumm geschaltet“ mit „Alle wieder einschalten“. Status: PR (`SessionControlText.mutedNote`; zählt nur laufende Sitzungen).
5. Vorlage zum laufenden Befehl: im Nachrichtenfenster „Frag nach dem Befehl“ setzt „Was macht `npm test` gerade, und wie lange dauert es noch?“ ins Feld (maskiert). Status: PR (`SessionControlText.commandQuestion`; nur solange ein Befehl läuft).
6. Ungelesene Nachrichten zählen: oben „2 Nachrichten noch ungelesen“, wenn Sitzungen Nachrichten noch nicht abgeholt haben. Status: PR (`SessionControlText.unreadNote`; zählt Sitzungen, nicht einzelne Nachrichten, da der Herzschlag nur „wartet eine“ meldet).
7. „Allen wartenden schreiben“: das Fenster nennt die Empfänger unter dem Feld, bevor man sendet. Status: PR (`SessionControlText.targetsLine`; höchstens sechs Namen, die Rückfrage vor dem Senden nennt alle).
8. Esc leert die Suche im Sitzungsfenster. Status: PR (`EscapeClear.applies` wie im Hauptfenster; steht in der Liste der Tastenkürzel).

## Hauptfenster

9. ⌥⌘U zeigt die wartenden Commits der hervorgehobenen Zeile bei ihrem Git-Host. Status: PR (`ListKeys.waitingCommitsURL`; nur wenn Commits warten, sonst ein Ton).
10. ⌥⌘I kopiert den Live-Commit (SHA) der hervorgehobenen Zeile (im Demo-Modus aus). Status: PR (`ListKeys.liveSha`, `shaToast`; dieselben Bedingungen wie im Menü).

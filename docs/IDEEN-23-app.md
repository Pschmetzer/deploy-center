# Deploy Center – Ideen, Runde 23 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Eigene Vorlagen: unter den festen Vorlagen im Nachrichtenfenster stehen eigene, eine je Zeile in den Einstellungen des Fensters, nur auf diesem Mac. Status: PR (`SessionControlText.allTemplates`; die Liste steht aufklappbar im Nachrichtenfenster, Zeilen, die wie ein Schlüssel aussehen, fallen weg).
2. Entwurf behalten: wer das Nachrichtenfenster mit „Abbrechen“ schließt, findet den Text beim nächsten Öffnen für dieselbe Sitzung wieder; gesendet oder leer löscht ihn. Status: PR (`SessionControlText.keepDraft`; nur im Speicher, solange die App läuft, damit nichts Geheimes auf der Platte landet; die Zeile zeigt, dass ein Entwurf wartet).
3. Mitteilung, wenn eine Sitzung endet (abschaltbar, aus für stumm geschaltete Sitzungen): „shop ist fertig“. Status: PR (`SessionControlText.newlyEnded`; Schalter mit Zielflagge, anfangs aus; der erste Blick nach dem Start meldet nichts).
4. Sortieren nach Last: CPU zuerst, damit die Sitzung auffällt, die den Mac bremst. Status: PR (`SessionControlText.byLoad`; dann Speicher; ohne Werte zuletzt).
5. Alte Sitzungen ausblenden: Schalter „ruhige ausblenden“ für Sitzungen, die seit über zwei Stunden nichts getan haben und nicht warten. Status: PR (`SessionControlText.isQuiet`, `hidingQuiet`; angeheftete bleiben, eine Zeile nennt die Zahl der ausgeblendeten).
6. Befehl zum Fortsetzen kopieren: `cd '<Ordner>' && claude --resume <ID>`, sicher in Anführungszeichen, für ein Terminal auf diesem Mac. Status: PR (`SessionControlText.resumeCommand`; Rechtsklick auf den ID-Knopf; nur kopiert, nie ausgeführt).
7. Zeile als Text kopieren: Ordner, Zustand, laufender Befehl (Geheimnisse maskiert), Wartezeit – für einen Chat. Status: PR (`SessionControlText.rowText`; Knopf mit zwei Blättern je Zeile).
8. „Nochmal senden“: das Nachrichtenfenster bietet die zuletzt an diese Sitzung geschickte Nachricht als Text an; abgeschickt wird erst mit „Senden“. Status: PR (`SessionControlText.againText`; Knopf „Letzte Nachricht übernehmen“, nur solange die App läuft).

## Hauptfenster

9. ⌥⌘O öffnet die Seite der hervorgehobenen Zeile (wie „Seite öffnen“ im Kontextmenü). Status: PR (`ListKeys.siteURL`; nur ein Link, den `SafeLink` erlaubt, sonst ein Ton).
10. ⌥⌘S kopiert die Zusammenfassung der hervorgehobenen Zeile (wie „Zusammenfassung kopieren“). Status: PR (`ListKeys.summaryToast`; eine Meldung bestätigt das Kopieren).

# Deploy Center – Ideen, Runde 19 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), wieder vor allem für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Zähler im Titel: „3 arbeiten · 1 wartet · 1 hängt“, damit der Zustand ohne Scrollen klar ist. Reine Funktion über `live`. Status: PR (`SessionControlText.counts`).
2. Suchfeld über der Liste: filtert nach Ordner, Zustand und laufendem Befehl (ohne Groß/Klein), ⌘F setzt den Fokus. Status: PR (`SessionControlText.matches`).
3. Sortierung „am längsten still zuerst“ als Wahl neben „Ordner“ (hängende bleiben oben), gemerkt in `@AppStorage`. Status: PR (`SessionControlText.byIdle`).
4. „Wartet auf dich seit 12 min“: eine Sitzung im Zustand `waiting`, die seit über 10 min nichts tut, bekommt einen Hinweis. Nur ein Hinweis, keine Antwort an die Sitzung. Status: PR (`SessionControlText.waitingHint`).
5. Warnung im Nachrichtenfenster, wenn der Text wie ein Schlüssel aussieht (`LogTools.maskSecrets` ändert ihn): die Nachricht landet als Text in der Warteschlange der Sitzung. Senden bleibt möglich, aber erst nach dem Hinweis. Status: PR (`SessionControlText.looksSecret`, „Maskieren“, Rückfrage vor dem Senden).
6. Letzte gesendete Nachricht je Sitzung unter der Zeile: „Gesendet vor 2 min: Wie ist der Stand?“ (nur im Speicher, gekürzt und maskiert), damit man nicht doppelt schreibt. Status: PR (`SessionControlText.sentNote`, `lastSent` im Speicher).
7. „Bericht kopieren“: alle Sitzungen als kurze Markdown-Liste (Ordner, Zustand, laufender Befehl maskiert, Grund bei hängenden) in die Zwischenablage, für ein Ticket oder einen Chat. Status: PR (`SessionControlText.report`).
8. Abschnitt „Gerade beendet“: Sitzungen mit Zustand `ended`/`gone` der letzten 10 Minuten blass unter der Liste, damit eine verschwundene Sitzung erklärt ist. Ohne Knöpfe. Status: PR (`SessionControlText.recentlyEnded`).

## Hauptfenster

9. Fußzeile bei angehakten Zeilen: „üblicher Build: 2–4 min“ aus `usualMinutes` der angehakten Projekte, vor dem Klick auf Deploy. Fehlt eine Zeit, steht „für 1 Projekt keine Zeit“. Status: PR (`app/TickedBuild.swift`).
10. ⇧⌘C kopiert die Namen der angehakten Projekte (je Zeile einer, im Demo-Modus maskiert), z. B. für eine Notiz zum Deploy. Status: PR (`app/TickedNames.swift`).

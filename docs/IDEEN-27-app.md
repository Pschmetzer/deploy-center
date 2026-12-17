# Deploy Center – Ideen, Runde 27 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Erinnerung, wenn eine Sitzung seit 15 Minuten auf eine Nachricht wartet (abschaltbar, anfangs aus, einmal je Warten). Status: PR (`SessionControlText.newlyLongWaiting`; Schalter mit Sanduhr; Pause und Stummschaltung gelten).
2. Sortieren „Nach Name“: der eigene Name, sonst der Ordner. Status: PR (`SessionControlText.byName`; im Demo-Modus nur der Ordner).
3. „Gerade beendet“: Rechtsklick auf eine Zeile kopiert den Befehl zum Fortsetzen. Status: PR (`SessionControlText.resumeCommand` wie bei laufenden Sitzungen).
4. Pfad des Verlaufs kopieren: Rechtsklick auf den Verlauf-Knopf; im Demo-Modus aus. Status: PR (`SessionControlText.copyableTranscript`).
5. Schalter „nur angeheftete“. Status: PR (`SessionControlText.onlyPinned`; sichtbar, sobald eine laufende Sitzung angeheftet ist).
6. Das Nachrichtenfenster zeigt oben, was die Sitzung gerade tut (laufender Befehl oder letzter Schritt). Status: PR (`SessionControlText.sheetContext`; eine offene Frage zuerst; frisch aus der Liste, solange das Fenster offen ist).
7. „Gerade beendet“ ausblenden: ein Knopf blendet die gezeigten aus, bis neue enden. Status: PR (`SessionControlText.unhiddenEnded`; gemerkt, solange das Fenster offen ist).
8. Folder-Zeile im Kopf der Zeile kürzt lange Namen in der Mitte („shop-…-api“), damit Knöpfe Platz behalten. Status: PR (`.truncationMode(.middle)` von SwiftUI; der Tooltip zeigt den ganzen Pfad, im Demo-Modus nur den Namen: `SessionControlText.folderHelp`).

## Hauptfenster

9. ⌥⌘A kopiert die Repo-Adresse der hervorgehobenen Zeile (im Demo-Modus aus). Status: PR (`ListKeys.repoAddress`; ⌥⌘A statt ⌥⌘R, das schon den Bericht öffnet).
10. Die Liste der Tastenkürzel (⌘/) bekommt ein Suchfeld. Status: PR (`ShortcutCatalog.filtered`; jedes Wort muss in Titel oder Tasten vorkommen).

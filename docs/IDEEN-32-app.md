# Deploy Center – Ideen, Runde 32 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), diesmal ganz für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Suchwörter mit Zahl: `steps>50` (mehr als 50 Schritte) und `cpu>100` (mehr als 100 % CPU). Status: PR (`SessionControlText.numberToken`; ohne Zahl ist es gewöhnlicher Text).
2. Suchwort `is:bash`: gerade läuft ein Bash-Aufruf. Status: PR (`SessionControlText.isToken`).
3. Letzte Suchen: ein kleines Menü neben dem Suchfeld mit den letzten fünf Suchen (nur auf diesem Mac). Status: PR (`SessionControlText.rememberSearch`, `searchList`; ↩ im Feld merkt eine Suche, nichts, was wie ein Schlüssel aussieht).
4. Sortieren „Höchster Speicher zuerst“ (`mb`), neben „Höchste Last zuerst“, das nach CPU geht. Status: PR (`SessionControlText.byMemory`; hängende bleiben oben).
5. „Gerade beendet“: Rechtsklick „Nur diese ausblenden“ blendet eine einzelne Zeile aus. Status: PR (`SessionControlText.unhiddenEnded` mit einer ID; wie „Ausblenden“ nur, solange das Fenster offen ist).
6. Mitteilung, wenn alle Sitzungen zusammen über 8 GB Speicher kommen (abschaltbar, anfangs aus, einmal je Überschreiten). Status: PR (`SessionControlText.memoryCrossed`; Schalter mit dem Speicherchip neben den anderen Mitteilungen).
7. Rechtsklick auf „Gesendet vor 3 min …“ kopiert den gesendeten Text. Status: PR (`SessionControlText.sentCopy`; ganz, Geheimnisse maskiert).
8. ⌘] und ⌘[ wählen die nächste und vorige Sortierung; beide stehen in der Liste der Tastenkürzel (⌘/). Status: PR (`SessionControlText.sortOrders`, `nextSort`; ringsum, wie die Liste der Wahl).
9. Die Summe unter der Liste nennt die Zahl der Sitzungen: „4 Sitzungen: CPU …“. Status: PR (`SessionControlText.totalsPrefix`; statt „Alle Sitzungen:“).
10. Der Fenstertitel sagt, wenn Mitteilungen pausiert sind: „Claude-Code-Sitzungen – Mitteilungen pausiert“ (wenn nichts hängt oder fragt). Status: PR (`SessionControlText.windowTitle`; der Titel folgt beim nächsten Lesen, spätestens nach 5 s).

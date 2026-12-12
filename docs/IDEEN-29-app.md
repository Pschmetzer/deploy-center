# Deploy Center – Ideen, Runde 29 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Suchwörter `is:asking` (Berechtigungsfrage offen) und `is:quiet` (seit über zwei Stunden still) in der Suche des Sitzungsfensters. Status: PR (`SessionControlText.isToken`; im Tooltip der Suche genannt).
2. Suchwort `tool:<Name>`: findet Sitzungen, deren letzter Schritt dieses Werkzeug war (`tool:bash`, `tool:edit`), ohne Groß/Klein. Status: PR (`SessionControlText.isToken`; der ganze Name muss passen).
3. Sortieren „Nach Schritten“: die Sitzung mit den meisten Schritten (`tools`) zuerst. Status: PR (`SessionControlText.bySteps`; hängende bleiben oben).
4. „Gerade beendet“: „Befehle zum Fortsetzen kopieren“ kopiert für alle gezeigten beendeten Sitzungen den Befehl, je Zeile einen (im Demo-Modus aus). Status: PR (`SessionControlText.resumeAll`; nur kopiert).
5. Summe unter der Liste nennt auch die Schritte aller Sitzungen zusammen: „… · 340 Schritte“. Status: PR (`SessionControlText.totals`; nur, wo Sitzungen Schritte melden).
6. „Gerade beendet“ nennt den letzten Schritt vor dem Ende („zuletzt Bash“), damit man sieht, ob sie mitten in etwas aufhörte. Status: PR (`SessionControlText.endedTool`, `endedFull`).
7. Bei gesetzter Suche steht neben dem Feld „3 von 8“, damit klar ist, dass Zeilen ausgeblendet sind. Status: PR (`SessionControlText.searchCount`; zählt nur die Suche, nicht die Schalter).
8. „Alle lösen“: im Menü des Fensters alle angehefteten Sitzungen wieder lösen, mit Rückfrage. Status: PR (`SessionControlText.pinnedCount`, `unpinAllQuestion`; ab zwei angehefteten; unter der Liste wie „Alle Namen entfernen …“).

## Hauptfenster

9. ⌥⌘X schaltet „Kritisch“ der hervorgehobenen Zeile um (wie im Menü der Zeile), mit einer kurzen Meldung. Status: PR (`ListKeys.criticalToast`; deployt nichts, ändert nur die Rückfrage).
10. ⇧⌥⌘D (⌥⌘D blendet systemweit das Dock aus) öffnet das Dashboard der hervorgehobenen Zeile beim Host (wie im Menü der Zeile). Status: PR (`ListKeys.dashboard`; Render über die Adresse, Vercel über das Skript, sonst ein Piepton).

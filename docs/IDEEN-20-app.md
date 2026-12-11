# Deploy Center – Ideen, Runde 20 (Mac-App)

Ideen für die Mac-App (`app/*.swift`). Das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`) zeigt bisher nur einen Teil
dessen, was `deploys control list --json` liefert (`asking`, `pendingS`, `stuckAfterMin`, `cpu`, `mb`) und nutzt `control log`,
`control unsend` und `control limit` noch nicht. Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt
eine Berechtigungsabfrage von Claude: eine offene Abfrage wird nur angezeigt, beantwortet wird sie im Terminal der Sitzung.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Offene Berechtigungsfrage zeigen: „Wartet seit 3 min auf deine Antwort im Terminal“, wenn `asking.kind` `permission` ist. Ohne Knopf zum Beantworten. Status: PR (`SessionControlText.askingHint`; dazu dekodiert `ControlSession` die neuen Felder).
2. Ungelesene Nachricht zurückziehen: bei „Nachricht wartet“ (mit Alter aus `pendingS`) ein Knopf „Zurückziehen …“ mit Rückfrage, dann `deploys control unsend`. Status: PR (`SessionControlText.pendingText`, `SessionControlStore.unsend`).
3. „Übergeben“: je Sitzung ein Blatt mit dem, was Deploy Center ihr übergeben hat (`deploys control log --json`), mit Zeit und Schritt, maskiert, nur lesen. Status: PR (`ControlLog`, `SessionControlText.deliveredLines`).
4. Grenze beim Bash-Aufruf: „Bash 4 min von 20“ aus `stuckAfterMin`, ab drei Vierteln orange, damit ein Hängen vorher sichtbar wird. Status: PR (`SessionControlText.limitLevel`, `limitText`).
5. CPU und Speicher je Sitzung: „CPU 140 % · 2,1 GB“ aus `cpu` und `mb`, damit ein Ausreißer auffällt. Status: PR (`SessionControlText.usage`, orange ab 200 % CPU oder 4 GB).
6. Gründe auf Deutsch: die drei Gründe der CLI („a Bash call runs for …“, „no step for …“, „no answer to a permission question …“) in der Oberfläche übersetzen; Unbekanntes bleibt wie geliefert. Status: PR (`SessionControlText.reasonText`, auch in Mitteilung, Bericht und Suche).
7. Grenzen ansehen: ein Popover mit den Regeln von `deploys control limit --json` („xcodebuild 45 min“), nur lesen, mit dem Hinweis auf den Befehl zum Ändern. Status: PR (`SessionControlText.limitLines`, Popover am Titel).
8. Menüzeile nennt den Ordner, wenn genau eine Sitzung hängt: „Claude Code: 3 aktiv, shop hängt“. Status: PR (`SessionControlText.summary`).

## Hauptfenster

9. „Liste als Markdown kopieren“ im Mehr-Menü: die gezeigten Zeilen mit Name, Plattform und Kennzahl (fehlgeschlagen, wartet, zuletzt live), im Demo-Modus maskiert. Status: PR (`app/ListMarkdown.swift`).
10. Esc in der Liste leert Suche und Filter, wenn welche gesetzt sind; sonst tut Esc nichts Neues. Status: PR (`EscapeClear` in `app/ListKeys.swift`).

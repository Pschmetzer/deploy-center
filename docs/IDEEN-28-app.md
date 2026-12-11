# Deploy Center – Ideen, Runde 28 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Schritte seit deiner Nachricht: unter „Gesendet vor 3 min“ steht „seitdem 12 Schritte“, damit man sieht, ob sie daran arbeitet. Status: PR (`SessionControlText.stepsSince`; der Zählerstand beim Senden bleibt nur, solange die App läuft).
2. Abgeholt: „Gesendet vor 3 min · abgeholt“, sobald die Sitzung die Nachricht gelesen hat. Status: PR (`SessionControlText.pickedUp`; aus `pending` im Herzschlag).
3. Die Prozess-ID steht im Tooltip der Laufzeit (für die Aktivitätsanzeige). Status: PR (`SessionControlText.pidHelp`).
4. Ordner im Terminal öffnen: Rechtsklick auf den Ordner-Knopf. Startet nichts in der Sitzung. Status: PR (`SessionControlText.terminalApp`; ein neues Terminal-Fenster im Ordner, nur wo der Ordner-Knopf steht).
5. Fortschritt bis „hängt“: ein schmaler Balken unter dem laufenden Befehl, wie weit er bis zur Grenze ist. Status: PR (`SessionControlText.limitFraction`; orange ab drei Vierteln wie die Zeile darüber).
6. Suchwörter `is:stuck`, `is:waiting`, `is:working` in der Suche des Sitzungsfensters. Status: PR (`SessionControlText.isToken`; mit anderen Wörtern kombinierbar).
7. „Gerade beendet“ nennt, wie lange die Sitzung lief. Status: PR (`SessionControlText.ranFor`; vom Start bis zum letzten Ereignis).
8. „Hängende kopieren“: die Zeilen aller hängenden Sitzungen als Text (maskiert) für einen Chat. Status: PR (`SessionControlText.stuckText`; dieselbe Zeile wie „Zeile kopieren“).

## Hauptfenster

9. ⌥⌘T öffnet „Seiten für die Prüfung nach dem Deploy …“ der hervorgehobenen Zeile. Status: PR (wie der Eintrag im Menü der Zeile; ändert nur die gespeicherten Seiten).
10. ⌥⌘B öffnet das Monatsbudget der hervorgehobenen Zeile (nur Vercel). Status: PR (`ListKeys.canEditBudget`, `ListKeys.budgetDraft`; sonst ein Piepton).

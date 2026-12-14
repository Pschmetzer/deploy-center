# Deploy Center – Ideen, Runde 44 (Mac-App)

Behobene Befunde aus einer Code-Durchsicht der Mac-App (`app/*.swift`), dazu die noch offenen Punkte 83 und 100 aus `IDEEN-15.md`.
Nichts davon startet von selbst einen Build, Deploy oder Rollback.
Status: **PR** = umgesetzt. Geprüft wird von den Tests in `tests/app/ideen44-d.swift` und `scripts/ci-local.sh` auf dem Mac.

## Befunde und offene Punkte

1. Eine Weiterleitung auf eine Login-, Wartungsseite oder einen anderen Host zählt nicht mehr als Fehler: ein Hinweis, ohne Fehler-Mitteilung, ohne Erinnerung nach 30 Minuten und ohne Aufgaben bei Fehlschlag. Status: PR (`Store.noteLanding`, `say` ohne `key`).
2. Die seit dem letzten grünen Deploy geänderten Dateien werden abseits des Hauptthreads gelesen, git wird nach 5 s beendet. Status: PR (`SinceGreen.files`; der Kopierknopf wartet darauf).
3. „Dieser Mac ist offline“ nur noch bei der Antwort eines Captive Portals (Weiterleitung oder 200 ohne „Success“). Fehler und Zeitüberschreitung zählen als online, damit „Produktion kaputt“ und der automatische Rollback nicht still ausfallen. Status: PR (`Store.captiveAnswerIsOpen`).
4. Ein Lauf mit unbekanntem Status ist in der Zusammenfassung kein Erfolg. Status: PR (`Store.summary(_:unknown:)`).
5. „Status unbekannt“ hat jetzt „Log zeigen“, die Erinnerung und den Ton für Fehler, aber keine Aufgaben und kein „Nochmal“. Status: PR (`say(unknown:)`, `NotifyRouter.unknownCategory`).
6. Die Pause ist sichtbar: eine Zeile über der Fußleiste mit Endzeit und „Fortsetzen“. Das Menü meldet sich wie die Befehlspalette und liest beim Fortsetzen sofort. „Bis morgen“ vor 7:00 meint heute 7:00. Status: PR (`PauseBanner.swift`, `RefreshPause.tomorrow`).
7. Nur noch Aufrufe im Hintergrund warten auf einen der vier Plätze, erkannt am Aufrufer (`background:`), nicht an den Argumenten; nach 30 s laufen sie ohne Platz. Status: PR (`ToolGate.acquire`, `Tool.run`).
8. Der Import nennt vorher jede App-Option mit Wert. `undoSeconds`, `watchMinutes` und `notifications` werden nicht importiert; der Typ jedes Werts muss zum bekannten Standard passen. Status: PR (`SettingsTransfer.options`, `previewLines`).
9. Im Demo-Modus ist das fremde Weiterleitungsziel in der Meldung aus Punkt 1 ein Platzhalter. Status: PR (`Store.landingText`, `Demo.mask`).
10. Fehler des Skripts bei „Später deployen“ zeigen im Demo-Modus keine Projektnamen. Status: PR (`DeployLaterSection`, `Demo.scrub`).
11. Die Erinnerung vor dem Ende einer Erlaubnis folgt auch dem regelmäßigen Lesen des Wächter-Status; Gründe werden nur nach einem gelungenen Lesen verworfen. Status: PR (`AllowanceReason.sync`).
83. Das Meldungs-Popover hat eine Überschrift; VoiceOver beginnt dort, die Tastatur auf der neuesten Meldung (aus IDEEN-15). Status: PR (`MessagesPopover.swift`).

100. „Key testen“ fragt Render, ohne den Key zu speichern, er steht nur im Kopf der Anfrage (aus IDEEN-15). Ein ungültiger neuer Key wurde schon vorher nicht gespeichert. Status: PR (`RenderKeyTest`).

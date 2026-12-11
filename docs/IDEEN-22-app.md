# Deploy Center – Ideen, Runde 22 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Sitzung stumm schalten: keine Mitteilungen mehr über Hängen oder offene Fragen dieser Sitzung, bis sie endet. Gemerkt je Sitzungs-ID, aufgeräumt, wenn sie nicht mehr da ist. Status: PR (`SessionControlText.unmuted`, `pruneMuted`).
2. Sitzung anheften: ein Stern hält sie oben (unter den hängenden), gemerkt je Sitzungs-ID. Status: PR (`SessionControlText.pinnedFirst`).
3. Eigener Name je Sitzung („Umbau Login“), nur auf diesem Mac, im Demo-Modus ausgeblendet. Status: PR (`SessionControlText.label`).
4. Woher die Sitzung kommt: kleines Kennzeichen „CLI“, „VS Code“, „Desktop“ aus `entrypoint` im Herzschlag. Status: PR (`SessionControlText.origin`).
5. Schalter „nur wartende“ neben „nur hängende“, passend zu „Allen wartenden schreiben“. Status: PR (`SessionControlText.onlyWaiting`; immer nur einer der beiden Schalter an).
6. Knopf „Stand?“ je Sitzung: schickt mit einem Klick die Vorlage „Wie ist der Stand? Antworte in drei Zeilen.“ Status: PR (`SessionControlText.statusQuestion`, `canAskStatus`; aus, solange eine Nachricht ungelesen wartet).
7. Summe unter der Liste: „Alle Sitzungen: CPU 320 % · 6,2 GB“, damit die Last aller Sitzungen zusammen sichtbar ist. Status: PR (`SessionControlText.totals`, ab zwei Sitzungen mit Werten).
8. Verlauf im Finder zeigen: die Transkript-Datei der Sitzung (`transcript` im Herzschlag) im Finder markieren, wenn es sie gibt. Status: PR (`SessionControlText.transcriptURL`).

## Hauptfenster

9. ⌥⌘P heftet die hervorgehobene Zeile an oder löst sie (wie „Anheften“ im Kontextmenü). Status: PR (`ListKeys.pinToast`; eine Meldung sagt, ob angeheftet oder gelöst).
10. ⌥⌘N öffnet die Notiz der hervorgehobenen Zeile. Status: PR (`ListKeys.noteDraft`; dasselbe Fenster wie „Notiz hinzufügen …“ im Kontextmenü).

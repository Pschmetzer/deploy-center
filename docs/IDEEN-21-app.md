# Deploy Center – Ideen, Runde 21 (Mac-App)

Ideen für die Mac-App (`app/*.swift`), wieder zuerst für das Fenster der Claude-Code-Sitzungen (`app/SessionControl.swift`).
Nichts davon startet einen Build, Deploy oder Rollback, und nichts bestätigt eine Berechtigungsabfrage von Claude.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde. Geprüft wird nur von der macOS-CI (kein Swift auf Linux).

## Claude-Code-Sitzungen

1. Mitteilung, wenn eine Berechtigungsfrage seit über 5 min offen ist (einmal je Sitzung und Frage, mit demselben Schalter wie bei hängenden). Die Mitteilung sagt, dass die Antwort im Terminal gegeben wird. Status: PR (`SessionControlText.newlyAsking`).
2. Laufzeit und Schritte je Sitzung: „läuft seit 2 h · 34 Schritte“ aus `startedAt` und `tools`, die die CLI schon liefert. Status: PR (`SessionControlText.runtime`).
3. Gleicher Ordner: arbeiten zwei oder mehr Sitzungen im selben Ordner, steht an jeder „2 Sitzungen in diesem Ordner“, damit man sieht, dass sie sich in die Quere kommen können. Status: PR (`SessionControlText.sameFolder`; ein Hinweis je Zeile statt einer Überschrift, weil hängende oben stehen und die Sitzungen eines Ordners deshalb nicht immer beieinander sind).
4. „Allen wartenden schreiben …“: eine Nachricht an alle Sitzungen im Zustand `waiting`, mit Rückfrage, die die Ordner nennt. Status: PR (`SessionControlText.waitingTargets`, `allQuestion`, `SessionControlStore.sendAll`).
5. Fenstertitel mit Zähler: „Claude-Code-Sitzungen – 1 hängt“, damit es im Fenster-Menü und in Mission Control auffällt. Status: PR (`SessionControlText.windowTitle`; ohne hängende zählt er offene Berechtigungsfragen).
6. Schneller lesen, solange das Fenster offen ist: alle 5 s statt alle 20 s, danach wieder 20 s. Status: PR (`SessionControlText.interval`, `windowOpen`).
7. „Befehl kopieren“ im Kontextmenü des laufenden Bash-Aufrufs (maskiert), z. B. um ihn im Terminal nachzusehen. Status: PR (`SessionControlText.copyableCommand`; ein Knopf neben „Sitzungs-ID kopieren“ statt eines Kontextmenüs).
8. Im Nachrichtenfenster die letzten drei übergebenen Texte der Sitzung (aus `deploys control log`), damit man weiß, was sie schon bekommen hat. Status: PR (`SessionControlText.recentHanded`).

## Hauptfenster

9. Gespeicherte Suchen zeigen, wie viele Zeilen sie gerade treffen: „is:failed host:render (3)“. Dafür wandert der Suchfilter aus `visible` in eine testbare Funktion. Status: PR (`app/SearchFilter.swift`; `visible` nutzt dieselbe Funktion).
10. ⇧⌘A hebt alle Haken auf (wie „Auswahl leeren“ im Mehr-Menü). Status: PR (im App-Menü an „Auswahl leeren“, in ⌘/ gelistet).

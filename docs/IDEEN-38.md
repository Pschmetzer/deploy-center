# Ideen, Runde 38

Aus dem Code gelesen (Stand nach Runde 37). Die iPhone-App durch Lesen mit konkreten Eingaben (kein Swift unter
Linux). Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für
eine spätere Runde.

## ios

- [Bug|S] ios/App/DeployHistory.swift — Ziehen zum Aktualisieren des Build-Logs bricht den eigenen Abruf ab („Canceled.“), weil das Leeren die Ansicht mit `.refreshable` austauscht → beim Ziehen nicht leeren. Status: PR.
- [Bug|S] ios/App/PhoneStore.swift — „Abbrechen“ in der Live-Aktivität nach einem Kaltstart sagt „kein laufender Build“, weil die gespeicherte Liste den Build noch nicht kennt → ohne Build-Id neu lesen. Status: PR.
- [Bug|S] ios/App/PhoneStore.swift, ios/App/SettingsView.swift — ein am iPhone getippter Vercel-Token geht mit der Team-Id des Mac raus (403, die Vercel-Liste fällt aus) → das Team gehört zum Token, von dem es kommt. Status: PR.
- [Bug|S] ios/App/PhoneStore.swift — ein selbst gestarteter, fehlgeschlagener Deploy meldet sich nur passiv (die Id beginnt nicht mit `failed:`) → `failed:` bei einem Fehlschlag. Status: PR.
- [Privat|S] ios/App/SettingsView.swift — „Beim Öffnen entsperren“ lässt Projektnamen im Widget-Katalog, bis die Liste neu geladen ist → den Schnappschuss gleich neu schreiben. Status: PR.
- [Text|S] ios/App/PhoneStore.swift, AutopilotCard.swift, ProjectRow.swift, DeployHistory.swift — „1 projects“, „in 1 days“, „1 bauen“, „1 PR warten“ → Einzahl. Status: PR.
- [Bug|M] ios/App/Project.swift, ios/App/Clients.swift — ein neues Feld nach einem Update verwirft die ganze gespeicherte Liste und Historie (`keyNotFound` bei Feldern mit Standardwert) → `decodeIfPresent` mit Standard, Test mit altem JSON. Status: offen.
- [Bug|S] ios/App/Clients.swift — „Heute live“ nimmt bei Vercel den Build-Start, nicht wann er live ging → die Bereit-Zeit. Status: offen.
- [Bug|S] ios/App/DeployHistory.swift, RecentDeploysView.swift — zwei gleichzeitige Abrufe: der langsamere gewinnt → nur die neueste Antwort. Status: offen.

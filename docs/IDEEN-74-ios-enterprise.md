# Ideen 74: iPhone/iPad-App für Unternehmen (Enterprise, Team, Sicherheit, Compliance)

Stand 19.12.2026. Bereich dieser Liste: Enterprise, Team, Admin, Sicherheit, Compliance, Audit, Rollen, mehrere
Konten und Teams, Freigaben, Kosten, Berichte, für `ios/`, `widgets/`, `shared/` und was die iPhone-App dafür von
CLI, Mac und Doku braucht. Andere Bereiche (Oberfläche, Apple-Plattform, Daten/Anbieter) haben eigene Listen
(`docs/IDEEN-74-*`); `docs/IDEEN-72-ios.md` ist der Stand davor. Was dort schon ✅ oder ⏭ ist, steht hier nicht noch
einmal (z. B. Schlüssel-Rotation nach 90 Tagen, Face-ID-Kulanzzeit, Diagnose-Paket, Rate-Limit-Anzeige).

Grundlage: Code in `ios/App` (Keychain, KeyHealth, LockGrace, SettingsFile, Diagnostics, Clients), `shared/`
(PhoneLink, DeploySnapshot), CLI (`lib/team.sh`, `x-owners`, `x-cost-centers`, `x-team-budget`, Journal),
`docs/TEAM.md`, `docs/SECURITY-MODEL.md`. Markt: Vercel Enterprise (SAML-SSO, Directory Sync, Audit Log, Access
Groups, Deployment Protection, Spend Management), Render (Teams, Rollen Admin/Developer/Viewer, Audit Logs, SAML),
Netlify (Rollen, Audit Log, SSO), GitHub Enterprise (Audit-Log-Streaming, Environments mit Required Reviewers,
fein granulare Tokens mit Ablauf, SAML-Autorisierung), Datadog (RBAC, Audit Trail), PagerDuty/Opsgenie
(Bereitschaft, Eskalation, Status), Apple (Managed App Configuration `com.apple.configuration.managed`, Managed
Pasteboard, Per-App-VPN, Apple Business Manager, Custom Apps, Managed Apple IDs), SOC 2 (CC6 Zugriff, CC7 Betrieb,
CC8 Change Management), ISO 27001 A.8/A.12, NIS2 und EU-DORA (Protokollierung, Änderungsnachweise).

Regeln bleiben: nichts startet einen Build, Deploy oder Rollback ohne ausdrücklichen Tipp und Face ID; die App
spricht nur mit `api.vercel.com`, `api.render.com`, `api.github.com` (`ios/Tests/check-hosts.py`); keine echten
Namen; Geheimnisse nie in Logs, Journal oder Export; Texte über `L(en, de)`.

Spalten je Punkt: was – Ort im Code – Nutzen – Aufwand S/M/L – **Cloud** (Doku, CLI in bash 3.2, Python-Prüfung,
reine Foundation-Logik mit Tests über `swiftc`) oder **Mac** (SwiftUI, Xcode, Signierung, Gerät).

Wichtigster Fund vorab: Die iPhone-App ruft die Anbieter-APIs direkt auf. Die Teamregeln des Macs
(`deploy-center.json`: `approvals`, `observers`, Freeze) gelten dort heute nicht. Abschnitt B und C schließen
diese Lücke zuerst.

## A. Mehrere Konten und Teams (Keychain, TokenKey, Clients)

1. Mehrere Vercel-Teams je Schlüssel: Teamliste über `/v2/teams` lesen, alle Teams statt nur `vercelTeam` abfragen. — `ClientVercel.swift` — sieht alle Projekte eines Firmenkontos — M — Mac
2. Reine Logik „Kontenliste“: Struktur `Account {provider, label, team, keyRef}` mit Codable und Grenzen (höchstens 20). — neu `ios/App/Accounts.swift` — Grundlage für mehrere Konten — S — Cloud
3. Schlüsselname je Konto: `vercel.<id>` statt `vercel`, Migration des alten Eintrags (Tests mit Fake-Backend). — `Keychain.swift` — kein Datenverlust beim Umbau — M — Cloud
4. Kontenumschalter oben in der Liste (Alle / Konto A / Konto B). — `ProjectList.swift` — Agenturen trennen Kunden — M — Mac
5. Konto-Etikett frei wählbar („Kunde Nord“), mit Farbe. — `SettingsView.swift` — schnelle Unterscheidung — S — Mac
6. Projektzeile zeigt das Konto-Etikett, wenn mehr als ein Konto da ist. — `ProjectRow.swift` — keine Verwechslung gleichnamiger Projekte — S — Mac
7. Projekt-ID schließt das Konto ein (`Vercel/<team>/<prj>`), damit Anheften und Stumm je Konto gelten. — `Project.swift` `id` — gleiche Namen in zwei Teams kollidieren nicht — S — Cloud
8. Migration alter Pins/Stumm-Einträge auf die neue ID (eindeutig zuordenbar, sonst behalten). — `SettingsFile.swift` — Einstellungen bleiben — S — Cloud
9. Render-Owner (Workspace) auswählbar: `/v1/owners` lesen, Filter je Owner. — `ClientRender.swift` — Firmen-Workspace getrennt vom privaten — M — Mac
10. GitHub-Organisationen des Tokens auflisten (`/user/orgs`) und anzeigen, welche das Token sieht. — `ClientGitHub.swift` — erklärt fehlende Repos — S — Mac
11. Reine Logik: welche Org fehlt für welches Repo (Repo-Besitzer ∉ sichtbare Orgs). — neu `AccountScope.swift` — klare Fehlermeldung statt leerer PR-Liste — S — Cloud
12. Konto pausieren (nicht abfragen, Schlüssel bleibt). — `PhoneStore.swift` — Ruhe für Konten im Urlaub — S — Mac
13. Konto entfernen löscht genau dessen Schlüssel und Cache, sonst nichts. — `Keychain.swift`, `HistoryCache.swift` — sauberes Offboarding — S — Cloud
14. Reihenfolge der Konten (Ziehen), gemerkt. — `SettingsView.swift` — Hauptkonto zuerst — S — Mac
15. Einstellungsdatei exportiert Kontenetiketten (nie Schlüssel). — `SettingsFile.swift` — Umzug aufs neue Gerät — S — Cloud
16. Konten-Grenze: Hinweis, wenn zwei Schlüssel dasselbe Konto treffen (gleiche `whoami`). — `KeyHealth.swift` — keine doppelten Abrufe — S — Cloud
17. Je Konto eigener Rate-Limit-Zähler in „Limits und Schlüssel“. — `KeyHealthView.swift` — sieht, welches Konto drosselt — S — Mac
18. Je Konto eigene Fehleranzeige in der Fußzeile („Konto B: Schlüssel abgelaufen“). — `ListExtras.swift` — Fehler nicht vermischt — S — Mac
19. Widgets filtern nach Konto (AppIntent-Parameter). — `widgets/FilteredWidget.swift` — Kunde A auf dem Home-Bildschirm — M — Mac
20. DeploySnapshot bekommt optional `account` je Projekt (zuletzt, optional, alte Snapshots decodieren). — `shared/DeploySnapshot.swift` — Mac und iPhone sprechen dieselbe Sprache — S — Cloud
21. LinkedKeys vom Mac trägt mehrere Vercel-Teams (`vercelTeams: [String]?`, optional). — `shared/PhoneLink.swift` — Kopplung übernimmt alle Teams — S — Cloud
22. QR-Kopplung mit mehreren Konten (Größe prüfen, sonst zwei Codes). — `ConnectMac.swift` — Agenturen koppeln in einem Schritt — M — Mac
23. Siri: „Was wartet bei Kunde Nord?“ (Konto als Parameter). — `Intents.swift` — Sprachabfrage je Mandant — M — Mac
24. Spotlight-Einträge mit Konto-Etikett. — `Spotlight` in `PhoneStore` — findet das richtige Projekt — S — Mac
25. Fokus-Filter je Konto (Arbeit zeigt Firmenkonto, Privat das eigene). — `FocusFilter.swift` — Trennung Arbeit/Privat — M — Mac
26. Reine Logik Fokus-Filter → Kontenmenge. — `FocusFilter`-Logik auslagern — testbar — S — Cloud
27. Mitteilungen nennen das Konto, wenn mehr als eins. — `NotePlan.swift` — eindeutige Meldung — S — Cloud
28. Morgenbericht je Konto gegliedert. — `MorningSummaryNote.swift` — Überblick je Kunde — S — Cloud
29. Konto-Wechsel ohne Neuladen aller Konten (Cache je Konto). — `HistoryCache.swift` — schnell — M — Mac
30. Doku: „Mehrere Konten und Teams“ in `docs/IPHONE.md` (en/de). — Doku — klärt Grenzen — S — Cloud
31. Persönliches und Firmen-Konto getrennt sperren (Firmenkonto immer Face ID). — `LockGrace.swift` — strengere Regeln nur, wo nötig — M — Mac
32. Reine Logik: Sperr-Regel je Konto (strengste gewinnt bei „Alle“). — neu in `LockGrace.swift` — testbar — S — Cloud
33. Team-Rolle je Vercel-Team anzeigen (OWNER/MEMBER/VIEWER aus `/v2/teams/<id>`). — `ClientVercel.swift` — weiß, ob Deploy überhaupt erlaubt ist — S — Mac
34. Reine Logik: Vercel-Rolle → darf deployen? (VIEWER, BILLING nein). — neu `ProviderRole.swift` — Knopf ausblenden statt 403 — S — Cloud
35. Render-Rolle je Workspace (Admin/Developer/Viewer aus Owner-Mitgliedern, wenn lesbar). — `ClientRender.swift` — gleicher Nutzen — M — Mac
36. GitHub-Repo-Rechte (`permissions.push`) lesen, für PR-Aktionen. — `ClientGitHub.swift` — keine sinnlosen Knöpfe — S — Mac
37. Konten-Übersicht „Wer bin ich wo“ (Login, Team, Rolle je Anbieter) als Seite. — neu `AccountsView` — Selbstauskunft für Audits — M — Mac
38. Text dieser Übersicht teilbar (ohne Schlüssel). — Logik in `Accounts.swift` — Nachweis an Admin — S — Cloud
39. Warnung, wenn ein persönliches Token für ein Firmenteam genutzt wird (Token-Besitzer ≠ Team-Mitglied mit SSO). — `KeyHealth.swift` — Policy-Verstoß sichtbar — M — Mac
40. Hobby-Konto erkannt (Vercel `plan`), Hinweis, dass Teamfunktionen fehlen. — `ClientVercel.swift` — erklärt fehlende Felder — S — Mac
41. Konto-Gesundheit je Konto (Schlüsselalter, Limits, letzte Fehler) in einer Zeile. — `KeyHealth.swift` — Admin-Blick — S — Cloud
42. Demo-Modus mit drei Konten und gleichnamigen Projekten. — `DemoExtras.swift` — Screenshots und Tests der Trennung — S — Cloud
43. Test: zwei Teams, gleiches Projekt `shop`, Anheften nur eines. — `ios/Tests/list-tests.swift` — schützt vor ID-Kollision — S — Cloud
44. Konto-Farbe mit Kontrastprüfung (Contrast.swift). — `Contrast.swift` — lesbar — S — Cloud
45. Abruf-Reihenfolge: aktives Konto zuerst, andere danach. — `PhoneStore.swift` — schneller erster Blick — S — Mac
46. Konto-Limit pro Abruflauf (höchstens N parallel), damit Rate-Limits nicht reißen. — `Clients.swift` — stabil bei 10 Konten — M — Mac
47. Reine Logik: Verteilung der Abrufe über Konten nach Restlimit. — neu — testbar — S — Cloud
48. Firmen-Konto per MDM vorgegeben (Etikett, Team-ID), Nutzer tippt nur den Schlüssel. — siehe E — weniger Fehler bei der Einrichtung — M — Mac
49. „Konto gehört der Firma“-Markierung: nicht exportierbar, nicht teilbar. — `SettingsFile.swift` — Datenabfluss verhindern — S — Cloud
50. Hinweis bei zwei Konten mit gleichem Etikett. — `Accounts.swift` — eindeutig — S — Cloud
51. Fehlende Team-ID bei Vercel-Team-Token erkennen (`403 team scope`) und Team-Auswahl anbieten. — `ClientVercel.swift` — Einrichtung ohne Rätsel — S — Mac
52. Reine Logik: Vercel-Fehlercodes `forbidden`, `team_unauthorized`, `sso_required` übersetzen. — `FailureHint.swift` — klare Ursache — S — Cloud
53. Render-Fehler `401`/`403` je Workspace unterscheiden. — `ClientRender.swift` — klare Ursache — S — Cloud
54. Liste „Projekte ohne Konto“ (Snapshot vom Mac, aber kein Schlüssel hier) mit Erklärung. — `PhoneStoreInfo.swift` — kein stilles Fehlen — S — Mac
55. Konto-Wechsel per Kurzbefehl (App Intent „Konto anzeigen“). — `Intents.swift` — Automationen — S — Mac
56. iPad: Konten als Abschnitte der Seitenleiste. — `ProjectList.swift` — Übersicht auf großem Schirm — M — Mac
57. Bildschirmzeit/Arbeitszeit: Firmenkonto außerhalb der Arbeitszeit ausblenden (Einstellung). — `FocusFilter.swift` — Abschalten nach Feierabend — S — Mac
58. Reine Logik Arbeitszeit-Fenster (über Mitternacht, Wochenende). — neu `WorkHours.swift` — testbar — S — Cloud
59. Konto-Info im Diagnose-Text: Zahl der Konten je Anbieter, nie Namen. — `Diagnostics.swift` — Support ohne Daten — S — Cloud
60. Abmelden aller Konten auf einmal („Gerät abgeben“) mit Face ID. — `SettingsView.swift` — Geräterückgabe — S — Mac
61. Reine Logik „Gerät abgeben“: Liste aller Schlüssel, Caches, Defaults, die gelöscht werden. — neu `Wipe.swift` — vollständig und testbar — S — Cloud
62. Prüfung, dass „Gerät abgeben“ alle bekannten UserDefaults-Schlüssel erfasst (Python liest Swift-Quelltext). — neu `ios/Tests/check-wipe.py` — nichts vergessen — S — Cloud
63. Anzeige „Zuletzt benutzt“ je Konto. — `Accounts.swift` — ungenutzte Konten finden — S — Cloud
64. Hinweis nach 60 Tagen ohne Nutzung: Konto entfernen? — `NotePlan.swift` — weniger herumliegende Schlüssel — S — Cloud
65. GitHub Enterprise Server: eigener API-Host je Konto (nur per MDM freigegeben). — `ClientGitHub.swift`, `check-hosts.py` — Firmen mit GHES — L — Mac
66. Prüfung: GHES-Host nur aus verwalteter Konfiguration, nie aus Nutzereingabe. — `check-hosts.py` — keine Schlüssel an fremde Hosts — S — Cloud
67. Reine Logik: Host-Validierung (https, kein Port außer 443, keine IP, keine Benutzerinfo). — neu `HostRule.swift` — Schutz gegen Fehlkonfiguration — S — Cloud
68. Gleichzeitige Builds je Konto zählen (Vercel Concurrency) und anzeigen. — `ClientVercel.swift` — erklärt Warteschlange — M — Mac
69. Konto-Plan-Limits (Build-Minuten, Concurrency) anzeigen, soweit die API sie nennt. — `KeyHealth.swift` — Planung — M — Mac
70. Zwei Geräte, gleiche Konten: Hinweis, dass Pins nicht synchronisiert werden (Doku). — `docs/IPHONE.md` — Erwartung klar — S — Cloud
71. Konten aus Einstellungsdatei-Import nie automatisch aktivieren, nur Etiketten. — `SettingsFile.apply` — kein Überraschungsabruf — S — Cloud
72. Zustand „Konto ohne Projekte“ mit Hinweis auf Rechte. — `ProjectList.swift` — kein leerer Bildschirm ohne Grund — S — Mac
73. Kontoname im App-Umschalter-Schutzbild nicht zeigen. — `LockCover` — Datenschutz — S — Mac
74. Netlify/Fly-Konten nur lesend vorbereiten (Struktur, keine Hosts). — `Accounts.swift` — zukunftssicher — S — Cloud
75. Doku-Tabelle: welche Rolle welcher Anbieter für Lesen/Deployen braucht. — `docs/IPHONE.md` — Admin richtet minimal ein — S — Cloud
76. Kurzbefehl „Alle Konten prüfen“ (Schlüssel testen). — `Intents.swift` — Routine-Check — S — Mac
77. Konten-Export als Liste für die IT (Anbieter, Etikett, Rolle, Alter; ohne Schlüssel). — `Accounts.swift` — Inventar — S — Cloud
78. Konto-Etikett maskiert im Demo/Datenschutz-Modus. — `Accounts.swift` — Screenshots ohne Kundennamen — S — Cloud
79. Abfrage nur der Projekte mit Zugriff (Vercel `projects?teamId`), nicht aller Teams, wenn MDM eingrenzt. — `ClientVercel.swift` — weniger Daten auf dem Gerät — M — Mac
80. Test: Kontenliste lehnt mehr als 20 Konten und leere Etiketten ab. — `ios/Tests` — Grenzen — S — Cloud

## B. Rollen, Beobachter und Rechte auf dem iPhone

81. Beobachter-Modus auf dem iPhone: keine Deploy-, Rollback-, Abbruch-Knöpfe. — `SettingsView.swift`, `ProjectDetail.swift` — Leute, die nur schauen sollen — S — Mac
82. Reine Logik `Role {viewer, deployer, admin}` mit `may(_ action)`. — neu `ios/App/Roles.swift` — eine Stelle entscheidet — S — Cloud
83. Aktionen-Liste als Enum (`deploy`, `rollback`, `cancel`, `promote`, `redeploy`, `bulkDeploy`, `exportData`). — `Roles.swift` — vollständig prüfbar — S — Cloud
84. Test: Beobachter darf nichts davon, Deployer alles außer Policy ändern. — `ios/Tests` — Absicherung — S — Cloud
85. Beobachter-Schalter mit Face ID ausschalten, Einschalten ohne. — `SettingsView.swift` — wie beim Mac: Lockern braucht Bestätigung — S — Mac
86. Fußzeile „Beobachter“ wie auf dem Mac. — `ListExtras.swift` — sichtbarer Zustand — S — Mac
87. Beobachter aus `deploy-center.json` (`observers` enthält den GitHub-Login des Tokens). — neu `TeamFile.swift` — gleiche Regel wie CLI — M — Cloud
88. Reine Logik: `deploy-center.json` lesen (defaults, projects, observers, approvals, approvalsValidHours, freeze). — `TeamFile.swift` — iPhone kennt Teamregeln — M — Cloud
89. Zusammenführung wie `lib/team.sh`: Plattform < Repo-Defaults < Projekt-Eintrag; lokal nur verschärfen. — `TeamFile.swift` — identisch zur CLI — M — Cloud
90. Gemeinsame Test-Fixtures für CLI und iPhone (`tests/fixtures/team/*.json`, erwartete Ergebnisse). — `ios/Tests/fixtures` — beide Seiten gleich — S — Cloud
91. Teamdatei über `api.github.com/repos/<r>/contents/deploy-center.json` laden (ETag, 10 min Cache). — `ClientGitHub.swift` — kein neuer Host — M — Mac
92. Teamdatei-Cache mit Ablauf und „veraltet“-Markierung. — `HistoryCache.swift` — offline sicher — S — Cloud
93. Teamdatei fehlerhaft → Deploy-Knopf gesperrt mit Erklärung (fail closed), Einstellung „lockern“ nur per MDM. — `TeamFile.swift` — kein stilles Umgehen — S — Cloud
94. Anzeige der geltenden Teamregeln je Projekt im Detail („2 Freigaben nötig, Freeze Fr 14–Mo 8“). — `ProjectDetail.swift` — Transparenz — S — Mac
95. Quelle der Regel nennen (Repo-Datei, MDM, lokal). — `TeamFile.swift` — nachvollziehbar — S — Cloud
96. Rolle aus MDM (`role=viewer`) gewinnt gegen lokale Einstellung. — `ManagedConfig.swift` (E) — zentral steuerbar — S — Cloud
97. Strengste Rolle gewinnt (MDM, Teamdatei, lokal). — `Roles.swift` — nur verschärfen — S — Cloud
98. Siri und Kurzbefehle respektieren die Rolle (PrepareDeployIntent sagt „nur Beobachter“). — `Intents.swift` — keine Hintertür — S — Mac
99. Mitteilungsaktion „Erneut deployen“ entfällt für Beobachter. — `NotePlan.swift` — keine Hintertür — S — Cloud
100. Widget-Steuerelemente ohne Deploy-Aktion für Beobachter. — `widgets/WidgetControls.swift` — keine Hintertür — S — Mac
101. Deep-Link `deploycenter://deploy` prüft die Rolle (heute nur anzeigen; Regel festschreiben). — `DeployCenterApp.swift` — keine Hintertür — S — Mac
102. Prüfung (Python): jede Stelle, die `deploy(`/`rollback(`/`cancelBuild(` aufruft, geht über `Roles.may`. — neu `ios/Tests/check-gates.py` — keine vergessene Stelle — M — Cloud
103. Rolle „Release-Manager“: darf Produktions-Deploys, andere nur Previews. — `Roles.swift` — feinere Trennung — S — Cloud
104. Projektbezogene Rollen (Deployer für `shop-*`, Beobachter sonst) mit Präfix-Muster wie `x-owners`. — `Roles.swift` — Team-Zuständigkeit — M — Cloud
105. Reine Logik Muster-Abgleich wie CLI: exakter Name > `platform:name` > längstes Präfix. — `Roles.swift` — gleiches Verhalten wie `owners` — S — Cloud
106. Besitzer (`owners.json` vom Mac) auf dem iPhone anzeigen. — Snapshot/Link — wer ist zuständig — S — Mac
107. DeploySnapshot.Project bekommt optional `owner`. — `shared/DeploySnapshot.swift` — Weitergabe vom Mac — S — Cloud
108. Filter `owner:team-web` in der Suche. — `ListQuery.swift` — eigene Projekte finden — S — Cloud
109. „Meine Projekte“ = Besitzer passt zum Login. — `ListQuery.swift` — Fokus — S — Cloud
110. Rolle in der Diagnose (nur Rollenname). — `Diagnostics.swift` — Support — S — Cloud
111. Rollenwechsel ins Audit-Log (D). — `AuditLog.swift` — nachvollziehbar — S — Cloud
112. Admin-PIN für Policy-Änderungen am Gerät (zusätzlich zu Face ID), optional per MDM. — `SettingsView.swift` — geteilte Geräte — M — Mac
113. Reine Logik PIN-Prüfung mit Sperre nach 5 Fehlversuchen und wachsender Wartezeit. — neu `AdminPin.swift` — kein Durchprobieren — S — Cloud
114. PIN nur als gesalzener Hash im Schlüsselbund. — `Keychain.swift` — kein Klartext — S — Cloud
115. Geteiltes Gerät (Bereitschafts-iPhone): Modus „Schicht“, Nutzer meldet sich mit eigenem Token an, Abmelden am Schichtende. — `Accounts.swift` — Bereitschaftsgeräte — L — Mac
116. Reine Logik Schichtende: automatische Abmeldung zu fester Zeit. — `WorkHours.swift` — kein vergessenes Abmelden — S — Cloud
117. Doku: Rollenmodell des iPhones und Verhältnis zu Anbieter-Rollen (Anbieter bleibt die echte Grenze). — `docs/IPHONE.md`, `docs/TEAM.md` — ehrliche Erwartung — S — Cloud
118. Hinweis „Rolle hier ist keine Zugriffskontrolle; der Schlüssel kann mehr“ wie beim Mac. — `SettingsView.swift` — Ehrlichkeit — S — Mac
119. Empfehlung: Lese-Token für Beobachter (Vercel „read-only“ gibt es nicht → Hinweis auf Viewer-Rolle). — Doku — minimale Rechte — S — Cloud
120. Erkennen, dass der Schlüssel mehr darf als die Rolle braucht (Deployer-Token bei Beobachter). — `KeyHealth.swift` — Least Privilege — M — Mac
121. Reine Logik: Rolle vs. Token-Rechte → Hinweis-Text. — `KeyHealth.swift` — testbar — S — Cloud
122. Teamdatei-Feld `iphone: {allowDeploy: false}` (neu, CLI ignoriert unbekannt). — `lib/team.sh` Doku, `TeamFile.swift` — Team sperrt Handy-Deploys — S — Cloud
123. CLI `deploys team show <project>` zeigt auch iPhone-Regeln. — `lib/team.sh` — eine Wahrheit — S — Cloud
124. Schema `docs/deploy-center.schema.json` um `iphone`-Block ergänzen. — Schema — Editor-Hilfe — S — Cloud
125. Teamdatei-Feld `allowRollbackFromPhone`. — Schema, `TeamFile.swift` — Rollback als Notfallweg erlauben, Deploy nicht — S — Cloud
126. Teamdatei-Feld `requireBiometricsOnly` (kein Gerätecode). — Schema — strengere Bestätigung — S — Cloud
127. Teamdatei-Feld `phoneMaxBulk` (höchstens N Projekte auf einmal). — Schema, `Roles.swift` — begrenzt Schaden — S — Cloud
128. Reine Logik Bulk-Grenze in `deployMany`. — `LiveDeploy.swift` → Logik — testbar — S — Cloud
129. Teamdatei-Feld `phoneHours` (Deploys vom Handy nur in Arbeitszeit). — Schema, `WorkHours.swift` — nachts kein Daumen-Deploy — S — Cloud
130. Hinweis im Deploy-Dialog, welche Teamregel greift. — `Asks.swift` — keine Überraschung — S — Mac
131. Rolle „Notfall“: Rollback ja, Deploy nein. — `Roles.swift` — Bereitschaft — S — Cloud
132. Break-Glass: Notfall-Deploy trotz Sperre mit Pflicht-Grund, ins Team-Journal und Audit-Log. — `Asks.swift`, `AuditLog.swift` — wie `--force` — M — Mac
133. Reine Logik Break-Glass-Grund (mind. 10 Zeichen, kein reiner Platzhalter wie „test“). — neu — sinnvolle Gründe — S — Cloud
134. Break-Glass erzeugt Ticket-Text zum Teilen (Commit, Grund, Zeit, wer). — Logik — Nachbereitung — S — Cloud
135. Break-Glass nur n-mal pro Tag (Teamdatei). — Schema — kein Dauer-Umgehen — S — Cloud
136. CLI liest iPhone-Break-Glass aus Team-Journal-Exports (siehe D) in `deploys team journal`. — `lib/team.sh` — eine Liste — M — Cloud
137. Rolle sichtbar im Kopf der Einstellungen („Rolle: Beobachter · aus MDM“). — `SettingsView.swift` — klar — S — Mac
138. VoiceOver-Text für Rolle und Sperrgrund. — Views — barrierefrei — S — Mac
139. Leerer Zustand „Keine Projekte mit Deploy-Recht“ im Mehrfachauswahl-Modus. — `ListTools.swift` — klar — S — Mac
140. Mehrfachauswahl blendet Projekte ohne Recht aus und zählt sie. — `ListTools.swift` — keine halben Läufe — S — Cloud
141. Reine Logik: Auswahl filtern nach `Roles.may` und Teamregeln, mit Begründung je Projekt. — `ListTools.swift` — testbar — S — Cloud
142. Prüfung: kein neuer Deploy-Pfad ohne Test in `ios/Tests` (Python sucht Aufrufe). — `check-gates.py` — Regel erzwingen — S — Cloud
143. Doku-Abschnitt in `SECURITY-MODEL.md`: „iPhone und Teamregeln“. — Doku — Prüfer finden es — S — Cloud
144. GitHub-Environments lesen (`/repos/<r>/environments`): Required Reviewers anzeigen. — `ClientGitHub.swift` — GitHub-eigene Freigaben sichtbar — M — Mac
145. Reine Logik: Environment-Schutzregeln (reviewers, wait_timer, branch policy) → Text. — neu `EnvProtection.swift` — testbar — S — Cloud
146. Wartende GitHub-Deployments mit „Review pending“ als Zustand. — `ClientGitHub.swift` — sieht blockierte Deploys — M — Mac
147. Vercel Deployment Protection (Passwort/SSO für Previews) anzeigen. — `ClientVercel.swift` — weiß, warum ein Preview-Link fragt — S — Mac
148. Reine Logik: Vercel `ssoProtection`/`passwordProtection` Felder deuten. — `ClientVercel.swift` Logik — testbar — S — Cloud
149. Hinweis „Preview öffentlich“ als Risiko, wenn keine Protection. — `RiskHint` — Datenschutz — S — Cloud
150. Render-Service „suspended“ vs. „no permission“ unterscheiden. — `ClientRender.swift` — klare Ursache — S — Cloud
151. Teamdatei-Validierung in der App mit Zeilenhinweis (welches Feld falsch). — `TeamFile.swift` — schnell behoben — S — Cloud
152. CLI `deploys team lint` prüft auch die iPhone-Felder. — `lib/team.sh` — gleiche Prüfung — S — Cloud
153. Teamdatei-Signatur: optional nur Dateien vom Default-Branch mit geschütztem Branch akzeptieren (Branch-Protection lesen). — `TeamFile.swift` — keine Regeln aus Feature-Branches — M — Mac
154. Reine Logik: Branch-Schutz-Antwort deuten (required reviews ≥1). — neu — testbar — S — Cloud
155. Warnung, wenn Teamdatei kürzlich geändert (letzte 24 h) und von wem. — `ClientGitHub.swift` — Manipulation sichtbar — S — Mac
156. Doku: Beispiel `deploy-center.json` mit iPhone-Block (erfundene Namen). — `docs/TEAM.md` — kopierbar — S — Cloud
157. Test-Fixture: Teamdatei mit unbekannten Feldern bleibt gültig. — `ios/Tests` — vorwärtskompatibel — S — Cloud
158. Test-Fixture: Teamdatei mit falschen Typen → fail closed. — `ios/Tests` — sicher — S — Cloud
159. Rolle im Widget-Snapshot (Widget zeigt Schloss statt Deploy-Knopf). — `shared/DeploySnapshot.swift` — konsistent — S — Cloud
160. Kurzer Hilfe-Text je Rolle (was darf ich, wer gibt mehr Rechte). — `Roles.swift` (Texte) — Selbsthilfe — S — Cloud

## C. Freigaben und Vier-Augen-Prinzip auf dem iPhone

161. Vor jedem Produktions-Deploy vom iPhone dieselbe Freigabeprüfung wie `deploys deploy` (approvals). — neu `Approvals.swift` — schließt die größte Lücke — L — Cloud
162. Reine Logik: Freigaben zählen aus PR-Reviews (neueste je Person, APPROVED, nicht der Deployer). — `Approvals.swift` — gleiche Regel wie CLI — M — Cloud
163. Reine Logik: Label `deploy-approved-by:<login>` zählt nur, wenn `<login>` es selbst gesetzt hat (Issue-Events). — `Approvals.swift` — fälschungssicher wie CLI — M — Cloud
164. Reine Logik: `approvalsValidHours` (abgelaufene nennen, nicht zählen). — `Approvals.swift` — gleiche Regel — S — Cloud
165. Commit festnageln: geprüfter SHA ist der deployte (Vercel `gitSource.sha`, Render `commitId`). — `LiveDeploy.swift` — kein Wettlauf mit neuem Push — M — Mac
166. Gemeinsame Fixtures mit `tests/team-tests.sh` (Reviews, Events, erwartete Zählung). — `ios/Tests/fixtures/approvals` — CLI und iPhone gleich — M — Cloud
167. Ablehnungs-Text wie CLI: „Gefunden: keine. Eigene zählen nicht. Möglich: Review auf PR #42 …“. — `Approvals.swift` — gleiche Sprache — S — Cloud
168. Knopf „Freigabe anfragen“ öffnet den PR in GitHub (kein Schreiben aus der App). — `ProjectDetail.swift` — schneller Weg — S — Mac
169. Freigabe-Status je Projekt in der Zeile (Schloss mit 1/2). — `ProjectRow.swift` — sieht, was bereit ist — S — Mac
170. Filter `is:approved`, `is:needs-approval`. — `ListQuery.swift` — Freigaben abarbeiten — S — Cloud
171. Mitteilung „Freigabe erteilt, bereit zum Deploy“ (Hintergrundabruf). — `NotePlan.swift` — kein Nachschauen — S — Cloud
172. Mitteilung „Deine Freigabe wird gebraucht“ (Login ist angefragter Reviewer). — `ClientGitHub.swift` `requested_reviewers` — schnellere Freigaben — M — Mac
173. Liste „Wartet auf meine Freigabe“ als eigene Ansicht. — neu `ApprovalsView` — Freigeber-Arbeitsplatz — M — Mac
174. Reine Logik: welche PRs warten auf mich (requested_reviewers enthält Login oder Team des Logins). — `Approvals.swift` — testbar — S — Cloud
175. Freigeben aus der App: PR-Review „APPROVE“ schreiben (nur mit ausdrücklichem Tipp + Face ID, Token braucht Schreibrecht). — `ClientGitHub.swift` — Freigabe unterwegs — M — Mac
176. Hinweis: das iPhone-Token liest nur; Freigeben braucht ein eigenes Token mit `pull_requests:write`. — Doku, `SettingsView.swift` — Rechte getrennt — S — Cloud
177. Freigabe nur mit gesehenem Diff-Überblick (Dateizahl, Risiko) vor dem Knopf. — `Asks.swift` — kein Blind-Approve — S — Mac
178. Selbstfreigabe ausgeschlossen (Autor des PR = Login → Knopf aus). — `Approvals.swift` — Vier-Augen — S — Cloud
179. Freigabe-Kommentar Pflichtfeld (Teamdatei `approvalComment: true`). — Schema — Begründung für Audit — S — Cloud
180. Ablauf der Freigabe im Detail („gilt noch 5 h“). — `ProjectDetail.swift` — Timing — S — Mac
181. Reine Logik Restzeit einer Freigabe. — `Approvals.swift` — testbar — S — Cloud
182. Freigabe ungültig, wenn nach ihr neue Commits kamen (Teamdatei `dismissStale: true`). — `Approvals.swift` — kein Nachschieben — M — Cloud
183. CLI bekommt dasselbe `dismissStale`. — `lib/team.sh` — Gleichstand — M — Cloud
184. Freigabe-Pflicht nach Risiko: Migrationen brauchen 2, sonst 1 (`approvalsByRisk`). — Schema, `Approvals.swift`, `lib/team.sh` — Aufwand angemessen — M — Cloud
185. Freigabe von CODEOWNERS: nur Besitzer der geänderten Pfade zählen (`requireCodeOwner`). — `Approvals.swift`, `lib/team.sh` — fachlich richtige Freigabe — L — Cloud
186. Reine Logik CODEOWNERS-Muster-Abgleich (gitignore-artig, letzte Regel gewinnt). — neu `CodeOwners.swift` + bash — testbar — M — Cloud
187. Freigabe durch Team (`@org/team`) zählt über Team-Mitgliedschaft (API `teams/<t>/memberships/<u>`). — `Approvals.swift` — Teams statt Personen — M — Mac
188. Freigabe-Fenster: Deploy innerhalb X Minuten nach Freigabe, sonst neu fragen. — Schema — frische Freigabe — S — Cloud
189. Zwei Freigaben aus verschiedenen Teams (`approvalsFromTeams: 2`). — Schema — Trennung Dev/Ops — M — Cloud
190. Freigabe-Status im Widget (Zahl „2 bereit“). — `widgets/` — Überblick — S — Mac
191. Live Activity „wartet auf Freigabe“ nach Anfrage. — `ios/Common/DeployActivity.swift` — Fortschritt sichtbar — M — Mac
192. Freigabe-Anfrage teilen (Text wie `deploys team ask`), ohne Schlüssel. — `Approvals.swift` — Chat-Weg — S — Cloud
193. Prüfen, dass der Freigabe-Text keine Geheimnisse enthält (LogMask). — `LogMask.swift` — Sicherheit — S — Cloud
194. Freigabe vom Mac gespiegelt: Snapshot trägt `approvals: have/need`. — `shared/DeploySnapshot.swift` — kein doppelter Abruf — S — Cloud
195. Doku `docs/TEAM.md`: „Freigaben auf dem iPhone“. — Doku — klar — S — Cloud
196. Freigaben im Audit-Log (wer, wann, welcher SHA, Quelle). — `AuditLog.swift` — Nachweis — S — Cloud
197. Freigabe-Statistik: mittlere Wartezeit bis Freigabe je Projekt. — `InsightsLogic.swift` — Engpass sehen — S — Cloud
198. Freigabe-Statistik: wer gibt am meisten frei (nur Zahlen, Namen nur auf Wunsch). — `InsightsLogic.swift` — Last verteilen — S — Cloud
199. Hinweis „Freigeber im Urlaub“ — nicht machbar ohne Kalender; ⏭ später über Mac. — — — — Mac
200. Freigabe-Erinnerung nach 4 h ohne Reaktion (lokal). — `NotePlan.swift` — nichts bleibt liegen — S — Cloud
201. Eskalation: nach 8 h zweiter Freigeber vorgeschlagen (aus CODEOWNERS). — `Approvals.swift` — Fluss — M — Cloud
202. Abgelehnte Reviews (CHANGES_REQUESTED) sperren den Deploy-Knopf mit Hinweis. — `Approvals.swift` — kein Übergehen — S — Cloud
203. Gleiche Regel in CLI: CHANGES_REQUESTED eines Besitzers blockiert (optional `blockOnChangesRequested`). — `lib/team.sh` — Gleichstand — M — Cloud
204. Prüfstatus (Checks) grün als Teil der Freigabe (`requireChecks: true`). — `Approvals.swift`, `lib/team.sh` — kein roter Deploy — M — Cloud
205. Reine Logik Check-Runs → grün/rot/ausstehend (neutral, skipped zählen grün). — vorhanden `OpenPull.Checks`; Regel teilen — S — Cloud
206. Freigabe vor Rollback optional (`approvalsForRollback: 0` Standard). — Schema — Notfall schnell, aber steuerbar — S — Cloud
207. Freigabe für Abbruch nie nötig (Dokumentieren). — Doku — Notfall — S — Cloud
208. Freigabe-Prüfung offline: „Freigabe nicht prüfbar, offline“ → Deploy gesperrt. — `Approvals.swift` — fail closed — S — Cloud
209. Zeitstempel der Prüfung im Deploy-Dialog. — `Asks.swift` — frisch — S — Mac
210. Unterschiedliche Regeln Preview/Produktion (Previews frei). — `Approvals.swift` — wie CLI — S — Cloud
211. Render: welche Umgebung ist „Produktion“ (Teamdatei `production: true` je Service). — Schema — Render kennt kein Prod-Flag — S — Cloud
212. Hinweis, wenn Teamdatei Freigaben fordert, aber kein GitHub-Token da ist. — `Approvals.swift` — klar statt still — S — Cloud
213. Freigabe-Prüfung zeigt Quelle jeder Freigabe (Review/Label, Zeit). — `Approvals.swift` — Nachvollziehbar — S — Cloud
214. Prüfung (Python): Texte der Freigabe-Meldungen in CLI und App gleich (Schlüsselphrasen). — neu `scripts/check-approval-texts.py` — kein Auseinanderlaufen — S — Cloud
215. Freigabe für Gruppen-Deploys je Mitglied. — `LiveDeploy.swift` — wie CLI — S — Cloud
216. Freigabe für „Alle wartenden live stellen“: Liste der gesperrten am Anfang. — `Asks.swift` — keine halben Läufe — S — Mac
217. Teamdatei-Feld `phoneApprovals` (strenger fürs Handy). — Schema — Handy nur mit mehr Freigaben — S — Cloud
218. Freigabe per Mac-Brücke: Mac prüft, iPhone zeigt Ergebnis (wenn Mac online). — `PhoneLink` — weniger API-Last — L — Mac
219. Verweis „Warum gesperrt?“ öffnet Erklärseite mit Regel und Datei. — `ProjectDetail.swift` — Selbsthilfe — S — Mac
220. Freigabe-Prüfung zählt Bots nicht (`[bot]`-Logins). — `Approvals.swift`, `lib/team.sh` — keine Bot-Freigaben — S — Cloud
221. Freigaben nur von Org-Mitgliedern (`author_association` MEMBER/OWNER). — `Approvals.swift`, `lib/team.sh` — keine Fremden — S — Cloud
222. Test: Review eines Externen (CONTRIBUTOR) zählt nicht, wenn `membersOnly`. — Tests — Absicherung — S — Cloud
223. Test: Label von Dritten mit fremdem Namen zählt nicht. — Tests — Fälschung — S — Cloud
224. Test: gleiche Person mit zwei Reviews zählt einmal. — Tests — korrekt — S — Cloud
225. Test: APPROVED danach DISMISSED zählt nicht. — Tests — korrekt — S — Cloud
226. Test: Freigabe vor `approvalsValidHours` abgelaufen. — Tests — korrekt — S — Cloud
227. Test: Commit nicht im PR (Force-Push) → Freigabe zählt nicht. — Tests — korrekt — S — Cloud
228. Freigabe-Verlauf je Projekt (letzte 10 Deploys mit Freigebern). — `DeployHistory.swift` — Audit-Sicht — S — Mac
229. CSV-Export des Freigabe-Verlaufs. — Logik — Prüfer — S — Cloud
230. Doku SOC2 CC8.1: wie die Freigaben die Anforderung abdecken. — `docs/COMPLIANCE.md` (neu) — Audit-Vorbereitung — S — Cloud
231. Freigaben der GitHub-Environments zusätzlich respektieren (wenn Environment `production` Reviewer hat, App sagt „Freigabe in GitHub nötig“). — `EnvProtection.swift` — eine Wahrheit — M — Cloud
232. Vercel „Promote to Production“ als eigene Aktion mit Freigabeprüfung. — `ClientVercel.swift` — Staged-Promote-Flows — M — Mac
233. Reine Logik: Promote-Ziel = Preview-Deploy des freigegebenen SHA. — `Approvals.swift` — kein falscher Stand — S — Cloud
234. Deploy-Dialog zeigt „freigegeben von A, B“. — `Asks.swift` — Vertrauen — S — Mac
235. Freigabe bei Hotfix-Label verkürzt (`hotfixApprovals: 1`). — Schema — schnell im Notfall — S — Cloud
236. Freigabe-Regel pro Wochentag (Freitag 2). — Schema — Risiko am Wochenende — S — Cloud
237. Reine Logik Regel-Auswahl nach Zeit (Zeitzone der Teamdatei). — `Approvals.swift` — testbar — S — Cloud
238. Zeitzone der Teamdatei (`timeZone`), Standard UTC. — Schema, `lib/team.sh` — weltweite Teams — S — Cloud
239. Freigabe-Prüfung misst ihre API-Kosten (Aufrufe) und cached 2 min. — `Approvals.swift` — Rate-Limit schonen — S — Cloud
240. Hinweis bei Rate-Limit während Prüfung: gesperrt, nicht freigegeben. — `Approvals.swift` — fail closed — S — Cloud
241. Siri „Ist shop freigegeben?“ — `Intents.swift` — Sprachabfrage — S — Mac
242. Kurzbefehl-Aktion „Freigabe-Status“ für Automationen. — `Intents.swift` — Integration — S — Mac
243. Freigabe-Badge in Spotlight-Eintrag. — Spotlight — schnell sichtbar — S — Mac
244. iPad: Freigabe-Ansicht in zweiter Spalte neben Diff. — Views — Freigeber arbeiten am iPad — M — Mac
245. Freigabe-Ablehnung schreiben (REQUEST_CHANGES) mit Pflichttext. — `ClientGitHub.swift` — vollständiger Ablauf — M — Mac
246. Freigabe-Text-Vorlagen („LGTM, Migration geprüft“). — Settings — schneller — S — Mac
247. Freigabe nie über Mitteilungsaktion ohne App-Öffnung (Face ID in App). — `NotePlan.swift` — Sicherheit — S — Cloud
248. Freigabe-Prüfung als Teil der Diagnose (welche Regel, Ergebnis, ohne Namen). — `Diagnostics.swift` — Support — S — Cloud
249. CLI `deploys team ask --json` Feld `phone` (ob Handy deployen darf). — `lib/team.sh` — Gleichstand — S — Cloud
250. Doku: Ablaufdiagramm Freigabe → Deploy (Mermaid-frei, Text). — `docs/TEAM.md` — Verständnis — S — Cloud

## D. Audit-Log auf dem Gerät

251. Lokales Audit-Log: jede Aktion (Deploy, Rollback, Abbruch, Freigabe, Rolle, Schlüssel geändert, Export). — neu `ios/App/AuditLog.swift` — Nachweis vom Handy — M — Cloud
252. Format JSON Lines, Felder wie Team-Journal der CLI (`at`, `by`, `action`, `project`, `sha`, `result`, `source: "iphone"`). — `AuditLog.swift` — CLI kann es lesen — S — Cloud
253. Hash-Kette: jede Zeile trägt SHA-256 der vorigen (`prev`). — `AuditLog.swift` (CryptoKit-frei: eigene SHA-256 oder CommonCrypto) — Manipulation erkennbar — M — Cloud
254. Prüfung der Kette mit genauer Bruchstelle. — `AuditLog.verify` — Integrität — S — Cloud
255. CLI `deploys audit verify <datei>` prüft dieselbe Kette (bash + `shasum`). — neu `lib/x-audit.sh` — Prüfer am Mac — M — Cloud
256. Geheimnisse nie im Log: jeder Wert läuft durch `LogMask`. — `AuditLog.swift` — Regel — S — Cloud
257. Test: Token-förmige Strings werden im Audit-Log maskiert. — Tests — Absicherung — S — Cloud
258. Größenbegrenzung (z. B. 5 MB) mit Rotation in Dateien je Monat. — `AuditLog.swift` — Speicher — S — Cloud
259. Aufbewahrung einstellbar (90/365 Tage), per MDM erzwingbar. — `AuditLog.swift` — Compliance — S — Cloud
260. Rotation erhält die Kette über Dateigrenzen (erste Zeile verweist auf letzte der Vordatei). — `AuditLog.swift` — lückenlos — S — Cloud
261. Datei-Schutz `completeUnlessOpen`/`complete`. — `AuditLog.swift` — verschlüsselt im Ruhezustand — S — Mac
262. Audit-Log-Ansicht mit Filter (Aktion, Projekt, Zeitraum). — neu `AuditLogView` — Selbstprüfung — M — Mac
263. Export als JSONL und CSV (Teilen-Blatt, Face ID). — `AuditLog.swift` — Nachweis an Prüfer — S — Cloud
264. CSV mit fester Spaltenreihenfolge und Escaping (Komma, Anführungszeichen, Zeilenumbruch, führendes `=`). — `AuditLog.swift` — kein CSV-Injection — S — Cloud
265. Test CSV-Injection: `=cmd` wird zu `'=cmd`. — Tests — Sicherheit — S — Cloud
266. Export trägt Kopf mit Gerät-Hash (nicht Name), App-Version, Zeitraum, Kettenanfang. — `AuditLog.swift` — Herkunft — S — Cloud
267. Export signieren? ⏭ ohne Schlüsselverwaltung nicht sinnvoll; Hash-Kette reicht für Manipulationserkennung. — — — — —
268. Audit-Log in Einstellungsdatei nie enthalten. — `SettingsFile.swift` — Trennung — S — Cloud
269. „Gerät abgeben“ fragt, ob Audit-Log vorher exportiert werden soll. — `Wipe.swift` — kein Nachweisverlust — S — Mac
270. MDM kann Löschen des Audit-Logs verbieten (`auditLogLocked`). — `ManagedConfig.swift` — Compliance — S — Cloud
271. Eintrag für fehlgeschlagene Face-ID beim Deploy (Anzahl, nie biometrische Daten). — `AuditLog.swift` — Missbrauchsversuche — S — Cloud
272. Eintrag für abgelehnte Deploys (Freigabe fehlt, Rolle, Freeze) mit Grund. — `AuditLog.swift` — Nachweis der Kontrolle — S — Cloud
273. Eintrag für Break-Glass mit Grund. — `AuditLog.swift` — Nachweis — S — Cloud
274. Eintrag für Schlüssel hinzugefügt/entfernt (nur Anbieter + Fingerabdruck der letzten 4 Zeichen). — `AuditLog.swift` — Schlüsselverlauf — S — Cloud
275. Reine Logik Schlüssel-Fingerabdruck: SHA-256-Präfix (8 Hex), nie Klartext-Teile. — neu — sicherer als „letzte 4“ — S — Cloud
276. Eintrag für Einstellungsänderungen sicherheitsrelevanter Schalter (Sperre, strenger Schutz, Beobachter). — `AuditLog.swift` — Nachweis — S — Cloud
277. Eintrag für Import einer Einstellungsdatei. — `AuditLog.swift` — Nachweis — S — Cloud
278. Eintrag für Kopplung mit dem Mac (iCloud oder QR). — `AuditLog.swift` — Nachweis — S — Cloud
279. Eintrag für Diagnose-Export. — `AuditLog.swift` — Nachweis — S — Cloud
280. Zeit in UTC mit Offset der Gerätezeit. — `AuditLog.swift` — eindeutig — S — Cloud
281. Monotone Sequenznummer zusätzlich zur Zeit (Uhrzeit-Verstellung erkennbar). — `AuditLog.swift` — Integrität — S — Cloud
282. Hinweis, wenn Gerätezeit rückwärts sprang (Eintrag älter als vorheriger). — `AuditLog.verify` — Manipulation — S — Cloud
283. Akteur `by`: GitHub-Login des Tokens, sonst „device“. — `AuditLog.swift` — wer — S — Cloud
284. Audit-Log an Mac übergeben (Teilen → Mac legt in `~/.config/deploys/phone-audit/`). — Doku + CLI-Import — eine Sammelstelle — M — Cloud
285. CLI `deploys audit import <datei>`: prüft Kette, fügt in Team-Journal-Sicht ein (Quelle iphone). — `lib/x-audit.sh` — vereint — M — Cloud
286. CLI `deploys audit list [--since] [--json|--csv]` über Team-Journal + importierte iPhone-Logs. — `lib/x-audit.sh` — ein Bericht — M — Cloud
287. CLI `deploys audit export --from --to` für Prüfer (CSV, Kopf mit Zeitraum). — `lib/x-audit.sh` — Auditpaket — S — Cloud
288. Doku `docs/AUDIT.md` (en/de): was protokolliert wird, wo, wie lange, wie prüfen. — Doku — Prüfer — S — Cloud
289. Audit-Ereignis-Katalog als Tabelle (Name, Felder, Auslöser). — `docs/AUDIT.md` — vollständig — S — Cloud
290. Prüfung: Ereignisnamen in Swift und Doku gleich. — neu `scripts/check-audit-events.py` — kein Auseinanderlaufen — S — Cloud
291. Anbieter-Audit-Logs lesen: Vercel `/v1/events` (Team-Ereignisse) zeigen. — `ClientVercel.swift` — wer hat in der Web-Oberfläche was geändert — M — Mac
292. Reine Logik Vercel-Event-Typen → kurzer Text (deployment, env var, domain, member). — neu `ProviderAudit.swift` — lesbar — M — Cloud
293. Render-Audit-Logs (Enterprise-Endpunkt, wenn vorhanden) lesen. — `ClientRender.swift` — gleich — M — Mac
294. GitHub-Org-Audit-Log (`/orgs/<o>/audit-log`, Enterprise) für Deploy-relevante Ereignisse. — `ClientGitHub.swift` — Rechteänderungen sehen — M — Mac
295. Filter „sicherheitsrelevant“ in Anbieter-Ereignissen (Mitglied hinzu, Rolle, Token, Env-Variable). — `ProviderAudit.swift` — Wichtiges zuerst — S — Cloud
296. Mitteilung bei neuer sicherheitsrelevanter Anbieter-Änderung (opt-in). — `NotePlan.swift` — Frühwarnung — S — Cloud
297. Env-Variable geändert in Produktion → Mitteilung (Name, nicht Wert). — `EnvNames.swift` — Änderungskontrolle — S — Cloud
298. Domain hinzugefügt/entfernt → Mitteilung. — `ProviderAudit.swift` — Übernahme-Risiko — S — Cloud
299. Neues Team-Mitglied → Mitteilung für Admins. — `ProviderAudit.swift` — Zugangskontrolle — S — Cloud
300. Auto-Deploy wieder eingeschaltet (vom Guard bekannt) → Mitteilung. — Snapshot vom Mac — Policy — S — Cloud
301. Audit-Ansicht „Wer hat zuletzt deployt“ je Projekt aus Anbieter-Daten (`creator`). — `DeployHistory.swift` — Verantwortung — S — Mac
302. Deploys ohne Deploy Center (direkt im Dashboard) markieren. — `DeployHistory.swift` — Schatten-Deploys sehen — M — Cloud
303. Reine Logik: Deploy-Quelle erkennen (Vercel `source`: git, cli, api, import, redeploy). — `DeployInsight.swift` — Herkunft — S — Cloud
304. Bericht „Deploys außerhalb der Regel“ (ohne Freigabe in Projekten mit `approvals`). — `Approvals.swift` + Verlauf — Kontrolllücke — M — Cloud
305. CLI gleicher Bericht `deploys audit gaps`. — `lib/x-audit.sh` — Prüfer — M — Cloud
306. Audit-Log-Statistik (Ereignisse je Monat) in Insights. — `InsightsLogic.swift` — Überblick — S — Cloud
307. Audit-Log im Demo-Modus mit erfundenen Einträgen. — `DemoExtras.swift` — Vorführung — S — Cloud
308. Datenschutz: Audit-Log enthält keine Commit-Texte, nur SHA (Einstellung „Commit-Titel protokollieren“ aus). — `AuditLog.swift` — Datenminimierung — S — Cloud
309. Audit-Eintrag bei Rate-Limit-Sperre? ⏭ kein Sicherheitsbezug. — — — — —
310. Audit-Log-Prüfung beim Start (Kette ok?), Ergebnis in „Limits und Schlüssel“. — `AuditLog.swift` — Frühwarnung — S — Cloud
311. Kette bricht → Hinweis und neuer Kettenanfang mit Verweis auf Bruch. — `AuditLog.swift` — Weiterarbeiten möglich — S — Cloud
312. Test: eine Zeile verändert → verify nennt Zeile. — Tests — korrekt — S — Cloud
313. Test: Zeile gelöscht → verify erkennt. — Tests — korrekt — S — Cloud
314. Test: Rotation über drei Dateien bleibt gültig. — Tests — korrekt — S — Cloud
315. Test: CLI `audit verify` und Swift kommen zum selben Ergebnis (gemeinsame Fixture). — `tests/` + `ios/Tests` — Gleichstand — S — Cloud
316. Fixture-Datei mit gültiger Kette und eine mit Bruch. — `ios/Tests/fixtures/audit` — Tests — S — Cloud
317. Audit-Log-Felder versioniert (`v: 1`). — `AuditLog.swift` — vorwärtskompatibel — S — Cloud
318. Unbekannte Felder beim Lesen behalten. — `AuditLog.swift` — kompatibel — S — Cloud
319. Export nur mit Face ID. — `AuditLogView` — Datenabfluss — S — Mac
320. Export-Ereignis selbst im Log. — `AuditLog.swift` — vollständig — S — Cloud
321. Kurzbefehl „Audit-Log exportieren“ ⏭ (Export ohne Face ID wäre ein Abflussweg). — — — — —
322. Audit-Log Speicherort im App-Container, nicht im geteilten App-Group-Ordner. — `AuditLog.swift` — Widgets brauchen es nicht — S — Cloud
323. Doku-Abschnitt „Audit-Log und SOC 2 CC7.2“. — `docs/COMPLIANCE.md` — Prüfer — S — Cloud
324. Doku-Abschnitt „Audit-Log und ISO 27001 A.8.15 Protokollierung“. — `docs/COMPLIANCE.md` — Prüfer — S — Cloud
325. Ereignis „App aktualisiert“ (Version alt → neu). — `AuditLog.swift` — Änderungsverlauf der Software — S — Cloud
326. Ereignis „MDM-Konfiguration geändert“ (welche Schlüssel, nicht Werte bei geheimen). — `AuditLog.swift` — Nachweis — S — Cloud
327. Ereignis „Teamdatei geladen“ mit Commit-SHA der Datei. — `AuditLog.swift` — welche Regel galt — S — Cloud
328. Bei jedem Deploy die geltende Regelversion (SHA der Teamdatei) mitschreiben. — `AuditLog.swift` — Beweis der Regel — S — Cloud
329. Ereignis „Beobachter-Modus an/aus“. — `AuditLog.swift` — Nachweis — S — Cloud
330. Ereignis „Sperre aus“ (App-Sperre ausgeschaltet). — `AuditLog.swift` — Nachweis — S — Cloud
331. Audit-Log beim Löschen eines Kontos behalten. — `AuditLog.swift` — Nachweis bleibt — S — Cloud
332. Größe des Audit-Logs in „Daten dieser App“. — `AppDataView.swift` — Transparenz — S — Mac
333. Audit-Log-Ansicht Barrierefreiheit (Zeile als Satz). — Views — VoiceOver — S — Mac
334. Suchfeld im Audit-Log (Projekt, SHA). — Views — schnell — S — Mac
335. Kopieren einer Zeile (maskiert). — Views — Ticket — S — Mac
336. Export „nur dieses Projekt“. — `AuditLog.swift` — gezielter Nachweis — S — Cloud
337. CLI: `deploys audit summary --month` (Zahlen je Aktion, Abweisungen, Break-Glass). — `lib/x-audit.sh` — Monatsbericht — S — Cloud
338. CLI: `deploys audit` in `docs/CLI.md` und Hilfe. — Doku — Pflicht — S — Cloud
339. Man-Page-Eintrag. — `scripts/build-man.py` — Pflicht — S — Cloud
340. Shell-Vervollständigung für `audit`. — `lib/completion.sh` — Komfort — S — Cloud

## E. Managed App Configuration und MDM

341. Verwaltete Konfiguration lesen (`UserDefaults` `com.apple.configuration.managed`). — neu `ios/App/ManagedConfig.swift` — IT steuert zentral — M — Cloud
342. Reine Logik: Wörterbuch → typisierte Struktur mit Prüfung je Schlüssel (falsche Typen ignorieren, melden). — `ManagedConfig.swift` — robust — S — Cloud
343. Schlüssel `role` (viewer/deployer/admin). — `ManagedConfig.swift` — zentrale Rolle — S — Cloud
344. Schlüssel `requireAppLock` (Sperre beim Öffnen erzwingen). — `ManagedConfig.swift` — Policy — S — Cloud
345. Schlüssel `maxLockGraceMinutes`. — `ManagedConfig.swift` — Policy — S — Cloud
346. Schlüssel `biometricsOnly`. — `ManagedConfig.swift` — Policy — S — Cloud
347. Schlüssel `strictKeyProtection`. — `ManagedConfig.swift` — Policy — S — Cloud
348. Schlüssel `allowDeployFromPhone` (false: nur lesen). — `ManagedConfig.swift` — Policy — S — Cloud
349. Schlüssel `allowRollbackFromPhone`. — `ManagedConfig.swift` — Notfallweg — S — Cloud
350. Schlüssel `allowSettingsExport`. — `ManagedConfig.swift` — Datenabfluss — S — Cloud
351. Schlüssel `allowDiagnosticsShare`. — `ManagedConfig.swift` — Datenabfluss — S — Cloud
352. Schlüssel `allowShareSheet` (Teilen von Listen/Logs). — `ManagedConfig.swift` — Datenabfluss — S — Cloud
353. Schlüssel `hideProjectNames` (erzwingen). — `ManagedConfig.swift` — Datenschutz — S — Cloud
354. Schlüssel `allowSpotlight`. — `ManagedConfig.swift` — Datenschutz — S — Cloud
355. Schlüssel `allowWidgetsDetails` (Widgets nur Zahlen). — `ManagedConfig.swift` — Sperrbildschirm — S — Cloud
356. Schlüssel `allowLiveActivities`. — `ManagedConfig.swift` — Sperrbildschirm — S — Cloud
357. Schlüssel `notificationPreview` (none/counts/full). — `ManagedConfig.swift` — Sperrbildschirm — S — Cloud
358. Schlüssel `allowMacLink` (iCloud-Kopplung erlauben). — `ManagedConfig.swift` — keine Privat-Apple-ID-Brücke — S — Cloud
359. Schlüssel `allowQRLink`. — `ManagedConfig.swift` — Policy — S — Cloud
360. Schlüssel `allowedProviders` (Liste). — `ManagedConfig.swift` — nur freigegebene Anbieter — S — Cloud
361. Schlüssel `vercelTeamIds` (nur diese Teams). — `ManagedConfig.swift` — keine Privatprojekte — S — Cloud
362. Schlüssel `renderOwnerIds`. — `ManagedConfig.swift` — gleiche Begrenzung — S — Cloud
363. Schlüssel `githubOrgs` (nur Repos dieser Orgs). — `ManagedConfig.swift` — gleiche Begrenzung — S — Cloud
364. Schlüssel `teamFileRepo` (zentrale Teamdatei statt je Repo). — `ManagedConfig.swift` — eine Policy für alle — M — Cloud
365. Schlüssel `auditRetentionDays`. — `ManagedConfig.swift` — Compliance — S — Cloud
366. Schlüssel `auditLogLocked`. — `ManagedConfig.swift` — Compliance — S — Cloud
367. Schlüssel `supportEmail` / `supportURL` (Hilfe-Link der IT). — `ManagedConfig.swift` — Firmen-Support — S — Cloud
368. Schlüssel `organizationName` (Kopfzeile „Verwaltet von …“). — `ManagedConfig.swift` — Transparenz — S — Cloud
369. Schlüssel `keyMaxAgeDays` (Rotation erzwingen). — `ManagedConfig.swift` — Policy — S — Cloud
370. Schlüssel `requireFineGrainedGitHubToken`. — `ManagedConfig.swift` — Least Privilege — S — Cloud
371. Schlüssel `githubHost` (GHES), nur hier. — `ManagedConfig.swift` — Enterprise-Server — S — Cloud
372. Schlüssel `allowDemoMode`. — `ManagedConfig.swift` — Firmengeräte ohne Spielerei — S — Cloud
373. Schlüssel `workHours` (Deploys nur werktags 8–18). — `ManagedConfig.swift`, `WorkHours.swift` — Policy — S — Cloud
374. Schlüssel `maxBulkDeploy`. — `ManagedConfig.swift` — Schaden begrenzen — S — Cloud
375. Schlüssel `undoWindowMinSeconds` (Undo-Fenster erzwingen). — `ManagedConfig.swift` — Schutz vor Fehltipp — S — Cloud
376. Schlüssel `jailbreakPolicy` (warn/block). — `ManagedConfig.swift` — Gerätesicherheit — S — Cloud
377. Schlüssel `minimumOSVersion` (Warnung/Sperre unter X). — `ManagedConfig.swift` — gepatchte Geräte — S — Cloud
378. Reine Logik Versionsvergleich `17.4.1` vs `17.5`. — `ManagedConfig.swift` — testbar — S — Cloud
379. Schlüssel `screenshotProtection` (Inhalt bei Aufnahme verbergen). — `ManagedConfig.swift` — Datenabfluss — S — Cloud
380. Schlüssel `managedPasteboard` (Kopieren nur in verwaltete Apps; iOS regelt, App respektiert). — `ManagedConfig.swift` — Datenabfluss — S — Mac
381. Schlüssel `feedbackDisabled` (kein Feedback-Link). — `ManagedConfig.swift` — Policy — S — Cloud
382. Schlüssel `analyticsDisabled` (es gibt keine; Doku sagt es). — Doku — Klarheit — S — Cloud
383. Verwaltete Werte gewinnen gegen Nutzerwerte; Schalter in Einstellungen ausgegraut mit „Von deiner Organisation festgelegt“. — `SettingsView.swift` — klare UI — M — Mac
384. Reine Logik: effektiver Wert = MDM ?? Nutzer ?? Standard, plus Quelle. — `ManagedConfig.swift` — eine Stelle — S — Cloud
385. Test: MDM `requireAppLock=true` überschreibt Nutzer `false`. — Tests — korrekt — S — Cloud
386. Test: MDM falscher Typ (`"yes"` statt Bool) → ignoriert, Fehlerliste. — Tests — robust — S — Cloud
387. Beobachtung von Änderungen (`UserDefaults.didChangeNotification`) und sofort anwenden. — `ManagedConfig.swift` — live — S — Mac
388. Seite „Verwaltete Einstellungen“ listet alle aktiven Schlüssel und Werte (geheime ausgeblendet). — neu `ManagedView` — Transparenz für Nutzer — S — Mac
389. AppConfig-Spezifikation (XML, appconfig.org-Format) im Repo. — neu `ios/Config/managed-app-config.xml` — IT importiert in Intune/Jamf — M — Cloud
390. Prüfung (Python): Spezifikation und Swift-Schlüssel stimmen überein (Namen, Typen). — neu `ios/Tests/check-managed-config.py` — kein Auseinanderlaufen — S — Cloud
391. Doku `docs/MDM.md` (en/de): Schlüssel-Tabelle, Beispiele Jamf, Intune, Kandji, Mosyle (allgemein). — Doku — IT richtet ein — M — Cloud
392. Beispiel-Plist für verwaltete Konfiguration. — `docs/examples` — kopierbar — S — Cloud
393. Prüfung: Beispiel-Plist parst und nutzt nur bekannte Schlüssel. — `check-managed-config.py` — korrekt — S — Cloud
394. Verwaltete Schlüssel-Übergabe: MDM kann Token als „managed“ Wert setzen? — ⏭ Geheimnisse gehören nicht in AppConfig (lesbar für MDM-Admins, oft unverschlüsselt); Doku sagt das. — Doku — Sicherheit — S — Cloud
395. Stattdessen: Einrichtungs-Link `deploycenter://setup?team=…&providers=…` ohne Schlüssel. — `DeployCenterApp.swift` — schnelle Einrichtung — M — Mac
396. Reine Logik Einrichtungs-Link parsen (nur erlaubte Parameter, keine Schlüssel akzeptieren). — neu `SetupLink.swift` — sicher — S — Cloud
397. Test: Link mit `token=` wird abgelehnt mit Hinweis. — Tests — Sicherheit — S — Cloud
398. Managed-Feedback (`com.apple.feedback.managed`): Status an MDM melden (Schlüssel vorhanden ja/nein, Rolle, App-Version). — `ManagedConfig.swift` — IT sieht Compliance — M — Mac
399. Reine Logik Feedback-Wörterbuch (nur erlaubte, nicht geheime Felder). — `ManagedConfig.swift` — testbar — S — Cloud
400. Feedback-Feld `keyAgeDaysMax` (ältester Schlüssel). — Feedback — Rotation überwachen — S — Cloud
401. Feedback-Feld `auditChainOK`. — Feedback — Integrität — S — Cloud
402. Feedback-Feld `policyViolations` (Liste von Codes). — Feedback — Compliance — S — Cloud
403. Erkennen, ob Gerät verwaltet ist (verwaltete Konfiguration vorhanden). — `ManagedConfig.swift` — UI-Hinweis — S — Cloud
404. „Verwaltet von {organizationName}“-Zeile in Einstellungen. — `SettingsView.swift` — Transparenz — S — Mac
405. Supportlink der IT statt Projekt-Issues, wenn gesetzt. — `SettingsView.swift` — richtiger Ansprechpartner — S — Mac
406. Unbekannte MDM-Schlüssel in Diagnose nennen (nur Namen). — `Diagnostics.swift` — Tippfehler der IT finden — S — Cloud
407. Policy-Verstoß-Banner (z. B. Schlüssel älter als `keyMaxAgeDays`) mit Handlungsanweisung. — `ProjectList.swift` — Nutzer behebt — S — Mac
408. Reine Logik: Policy-Prüfung liefert Liste von Verstößen mit Code, Text, Schwere. — neu `PolicyCheck.swift` — testbar — M — Cloud
409. Verstoß-Schwere „block“ sperrt Deploy-Knöpfe. — `PolicyCheck.swift` — Durchsetzung — S — Cloud
410. Verstoß-Codes dokumentiert (`DC-P001` …). — `docs/MDM.md` — Support — S — Cloud
411. Prüfung: Codes in Swift und Doku gleich. — `check-managed-config.py` — Konsistenz — S — Cloud
412. MDM-Schlüssel für Sprache erzwingen? ⏭ iOS-Sprache je App reicht. — — — — —
413. Konfiguration `allowedDeployTargets` (nur Preview vom Handy). — `ManagedConfig.swift` — Policy — S — Cloud
414. Konfiguration `blockedProjects` (Muster, nie deployen vom Handy). — `ManagedConfig.swift` — Kritische Systeme schützen — S — Cloud
415. Konfiguration `readOnlyProjects` (Muster). — `ManagedConfig.swift` — gleich — S — Cloud
416. Reine Logik Muster wie Roles (`shop-*`). — `ManagedConfig.swift` — testbar — S — Cloud
417. Konfiguration `requireApprovals` (Mindestzahl unabhängig von Teamdatei). — `ManagedConfig.swift` — Firmenpolicy — S — Cloud
418. Konfiguration `freezeCalendar` (feste Freeze-Zeiträume, ISO-Daten). — `ManagedConfig.swift` — Jahresend-Freeze — S — Cloud
419. Reine Logik Freeze-Zeiträume (Zeitzone, Überlappung, ganztägig). — neu `Freeze.swift` — testbar — S — Cloud
420. Freeze-Banner in der Liste mit Ende. — `ProjectList.swift` — klar — S — Mac
421. Freeze vom Mac (`deploys freeze`) im Snapshot (`freezeUntil`). — `shared/DeploySnapshot.swift` — ein Freeze für alle — S — Cloud
422. Freeze-Ausnahme nur Break-Glass. — `Freeze.swift` — Notfall — S — Cloud
423. AppConfig für iPad-Mehrbenutzer (Shared iPad)? ⏭ Shared iPad nur für Bildung/Unternehmen mit verwalteten IDs; erst prüfen. — — — — Mac
424. Doku: Empfehlung Per-App-VPN nicht nötig (öffentliche APIs), aber möglich. — `docs/MDM.md` — Klarheit — S — Cloud
425. Doku: Domains für Firewall-Freigaben (die drei API-Hosts). — `docs/MDM.md` — Netzwerkteam — S — Cloud
426. Prüfung: Hostliste in Doku = `check-hosts.py` API-Liste. — `check-managed-config.py` — Konsistenz — S — Cloud
427. Doku: App über Apple Business Manager (Custom App) verteilen. — `docs/MDM.md` — Firmenverteilung — S — Cloud
428. Doku: Managed Open In (Logs teilen nur in verwaltete Apps). — `docs/MDM.md` — Datenabfluss — S — Cloud
429. Doku: Was passiert beim Entfernen der App durch MDM (Schlüsselbund-Einträge bleiben bis Gerät gelöscht? → beschreiben, Hinweis „Gerät abgeben“). — `docs/MDM.md` — Offboarding — S — Cloud
430. Test-Fixture verschiedener MDM-Profile (streng, locker, kaputt). — `ios/Tests/fixtures/managed` — Abdeckung — S — Cloud

## F. Gerätesicherheit und App-Härtung

431. Bildschirmaufnahme erkennen (`UIScreen.isCaptured`) und Projektnamen/Logs verdecken. — Views — kein Abfluss über Aufnahme — S — Mac
432. Screenshot-Hinweis: nach Screenshot fragen „Namen verbergen?“. — Views — Bewusstsein — S — Mac
433. Logs und Env-Namen in sicherem Feld (Inhalt bei Aufnahme schwarz). — `BuildLogView` — Datenabfluss — M — Mac
434. Jailbreak-Anzeichen prüfen (Schreibzugriff außerhalb Sandbox, bekannte Pfade) — nur Warnung. — neu `DeviceIntegrity.swift` — Risiko sichtbar — S — Mac
435. Reine Logik: Auswertung der Prüf-Ergebnisse → Stufe none/suspect. — `DeviceIntegrity.swift` — testbar — S — Cloud
436. Gerätecode nicht gesetzt (`LAContext.canEvaluatePolicy(.deviceOwnerAuthentication)` false) → Deploy sperren. — `LockGrace.swift` — ohne Code kein Schutz — S — Mac
437. Biometrie-Änderung erkennen (`evaluatedPolicyDomainState`) → Schlüssel neu bestätigen. — `Keychain.swift` — neuer Fingerabdruck = Risiko — M — Mac
438. Reine Logik: Domain-State-Vergleich und Folge (erneut bestätigen). — neu — testbar — S — Cloud
439. Schlüssel mit `SecAccessControl` `.biometryCurrentSet` (Option „streng+“). — `Keychain.swift` — Schlüssel nur mit aktueller Biometrie — M — Mac
440. Zwischenablage: kopierte Logs nach 2 Minuten löschen (`expirationDate`). — Views — kein Liegenlassen — S — Mac
441. Zwischenablage `localOnly` (kein Universal Clipboard). — Views — nicht auf andere Geräte — S — Mac
442. Prüfung (Python): jede `UIPasteboard`-Nutzung setzt `localOnly` und Ablauf. — neu `ios/Tests/check-pasteboard.py` — Regel — S — Cloud
443. Teilen-Blatt: Inhalte durch `LogMask` — Prüfung, dass jeder `ShareLink` maskierte Daten erhält. — `check-gates.py` — Regel — S — Cloud
444. Tastatur: Token-Felder `textContentType(.password)` und keine Autokorrektur/Vorschläge. — `SettingsView.swift` — Tastatur lernt keine Schlüssel — S — Mac
445. Prüfung: alle `SecureField`/Token-Felder ohne Autokorrektur. — `check-gates.py` — Regel — S — Cloud
446. Drittanbieter-Tastaturen in Token-Feldern verbieten (`shouldAllowExtensionPointIdentifier`). — `DeployCenterApp.swift` — Keylogger-Schutz — S — Mac
447. Netzwerk: nur TLS 1.2+, ATS ohne Ausnahmen (Prüfung Info.plist). — neu `ios/Tests/check-ats.py` — Regel — S — Cloud
448. Zertifikats-Pinning? ⏭ Anbieter wechseln Zertifikate ohne Ankündigung; Risiko des Ausfalls größer als Nutzen; Doku begründet. — Doku — Entscheidung festgehalten — S — Cloud
449. Erkennen eines Proxys mit eigener CA (Firmen-TLS-Inspektion) und Hinweis (nicht blockieren). — `Clients.swift` — Transparenz — M — Mac
450. Hintergrund-Schutzbild auch beim Teilen-Blatt und in Multitasking-Vorschau (vorhanden LockCover) – Prüfung für iPad Stage Manager. — Views — Datenschutz — S — Mac
451. Sperre nach Inaktivität im Vordergrund (5 min ohne Berührung). — `LockGrace.swift` — liegengelassenes Gerät — S — Mac
452. Reine Logik Inaktivitäts-Timer. — `LockGrace.swift` — testbar — S — Cloud
453. Deploy-Bestätigung mit „Halten zum Bestätigen“ statt Tipp (Option). — `Asks.swift` — kein Hosentaschen-Deploy — S — Mac
454. Face-ID-Begründungstexte nennen Projekt und Aktion („shop in Produktion deployen“). — `Asks.swift` — bewusste Bestätigung — S — Mac
455. Prüfung: jeder `authenticate(`-Aufruf hat einen Grundtext mit L(). — `check-gates.py` — Regel — S — Cloud
456. Kein Face ID → Gerätecode erlaubt nur, wenn nicht `biometricsOnly`. — vorhanden; Policy-Quelle MDM — S — Cloud
457. Fehlversuche bei Face ID im Audit-Log (siehe 271) und Sperre der Deploy-Knöpfe für 5 Minuten nach 3 Fehlschlägen. — `LockGrace.swift` — Missbrauch — S — Cloud
458. Speicher: Caches mit `NSFileProtectionComplete`, wenn strenger Schutz an. — `HistoryCache.swift` — Daten im Ruhezustand — S — Mac
459. Prüfung: jede Datei-Schreibstelle setzt eine Schutzklasse. — `check-gates.py` — Regel — S — Cloud
460. Widget-Daten (App Group) ohne Commit-Texte, wenn `allowWidgetsDetails` aus. — `PhoneStoreNotes.swift` — Sperrbildschirm — S — Cloud
461. Mitteilungen ohne Projektnamen, wenn „Namen verbergen“ (vorhanden?) – auf Mitteilungsvorschau-Policy ausweiten. — `NotePlan.swift` — Sperrbildschirm — S — Cloud
462. Live Activities ohne Namen bei Policy. — `ios/Common/DeployActivity.swift` — Sperrbildschirm — S — Mac
463. Spotlight-Index löschen, wenn Policy es verbietet (beim Wechsel). — `PhoneStore.swift` — Datenschutz — S — Mac
464. Siri-Antworten ohne Namen, wenn gesperrtes Gerät (`requiresAuthentication`). — `Intents.swift` — Datenschutz — S — Mac
465. App-Intents mit Deploy-Bezug nur bei entsperrtem Gerät. — `Intents.swift` — Sicherheit — S — Mac
466. Prüfung: Intents mit Daten haben `authenticationPolicy = .requiresAuthentication`. — `check-gates.py` — Regel — S — Cloud
467. Handoff-Aktivität ohne Projektnamen bei Policy. — `userActivity` — Datenschutz — S — Mac
468. Keine Projektnamen in `os_log` (privat markieren). — alle — Logs am Mac lesbar — S — Cloud
469. Prüfung: `Logger`/`os_log` Interpolationen mit `privacy: .private` außer Zahlen. — neu `ios/Tests/check-logging.py` — Regel — S — Cloud
470. Absturzberichte enthalten keine Schlüssel (kein Schlüssel in Fehlermeldungen). — `Clients.swift` — Sicherheit — S — Cloud
471. Test: Fehlertexte aus Clients durch LogMask (Token in URL-Fehlern). — Tests — Absicherung — S — Cloud
472. URL-Fehler enthalten keine Query-Parameter mit Schlüsseln (Clients nutzen Header; Prüfung). — `check-hosts.py` erweitern — Regel — S — Cloud
473. Prüfung: Authorization nur im Header, nie in URL. — `check-hosts.py` — Regel — S — Cloud
474. Schlüssel-Speicher: `kSecAttrSynchronizable` niemals true für eigene Schlüssel (Prüfung). — `check-gates.py` — keine iCloud-Kopie — S — Cloud
475. Kopplung vom Mac nur mit Bestätigung auf dem iPhone, Herkunft (Mac-Name) angezeigt. — `ConnectMac.swift` — kein stilles Übernehmen — S — Mac
476. QR-Code-Kopplung: einmalig (vorhanden `once`), Ablauf 60 s im Code prüfen. — `PhoneLink.swift` — Wiedereinspielen verhindern — S — Cloud
477. Reine Logik: QR abgelaufen, wenn `updated` > 60 s alt. — `PhoneLink.swift` — testbar — S — Cloud
478. QR-Kopplung zeigt Prüfwort (z. B. 4 Wörter aus Hash) auf Mac und iPhone zum Vergleich. — `PhoneLink.swift`, `ConnectMac.swift` — Schutz vor fremdem Code — M — Cloud
479. Reine Logik Prüfwort aus Hash (Wortliste fest, deutsch/englisch). — `PhoneLink.swift` — testbar — S — Cloud
480. Mac-Seite zeigt dasselbe Prüfwort (shared Code). — `shared/PhoneLink.swift` — Gleichstand — S — Mac
481. Schlüssel vom Mac überschreiben eigene nie ohne Nachfrage. — `PhoneStore.swift` — Kontrolle — S — Mac
482. App-Integrität: App Attest? ⏭ braucht Server. — — — — —
483. Debugger-Erkennung? ⏭ kaum Nutzen gegen gezielte Angriffe, stört Entwicklung. — — — — —
484. Sicherheits-Selbsttest-Seite: Gerätecode, Biometrie, strenger Schutz, Schlüsselalter, OS-Version, Jailbreak-Verdacht. — neu `SecurityCheckView` — Nutzer sieht Lage — M — Mac
485. Reine Logik Selbsttest → Ampel und Liste. — neu `SecurityCheck.swift` — testbar — S — Cloud
486. Selbsttest als Text teilbar (ohne Namen). — `SecurityCheck.swift` — an IT senden — S — Cloud
487. OS-Version veraltet (mehr als ein Hauptrelease oder bekannte Sicherheitsupdates fehlen nach X Tagen) → Hinweis. — `SecurityCheck.swift` — Patch-Stand — S — Cloud
488. Doku: Bedrohungsmodell iPhone (verlorenes Gerät, Schulterblick, Kopplung, Phishing-Link). — `docs/SECURITY-MODEL.md` — Transparenz — M — Cloud
489. Bedrohung „verlorenes Gerät“: Fernlöschen nur über MDM/„Wo ist?“, App-Schlüssel widerrufen bei Anbieter — Anleitung. — Doku — schnelle Reaktion — S — Cloud
490. Liste „Schlüssel widerrufen“ mit Links zu den Token-Seiten der drei Anbieter. — `SettingsView.swift` — Notfall — S — Mac
491. Deep-Link-Härtung: unbekannte Parameter ablehnen, Länge begrenzen. — `DeployCenterApp.swift` Logik — Phishing-Links — S — Cloud
492. Reine Logik Deep-Link-Parser mit Tests (unbekannte Hosts, Pfade). — neu `DeepLink.swift` — testbar — S — Cloud
493. Universal Links nur `deploycenter.app` (Prüfung Entitlements). — `ios/Config` — Regel — S — Cloud
494. Externe Links öffnen nur https und bekannte Hosts (check-hosts PAGES) — Laufzeitprüfung. — `Views.swift` — Phishing — S — Cloud
495. Reine Logik `SafeLink.allowed(url)`. — neu — testbar — S — Cloud
496. Commit-Nachrichten mit Links: nicht klickbar oder mit Warnung bei fremdem Host. — `PendingInfo.swift` — Phishing über Commits — S — Mac
497. Unicode-Täuschung in Projektnamen (Bidi-Steuerzeichen) entfernen. — `Project.swift` — Täuschung — S — Cloud
498. Reine Logik: Bidi- und unsichtbare Zeichen entfernen (U+202A–202E, U+2066–2069, U+200B). — neu `TextSafety.swift` — testbar — S — Cloud
499. Commit-Titel ebenfalls bereinigt anzeigen. — `PendingInfo.swift` — Täuschung — S — Cloud
500. Sicherheitsrelevante Einstellungen in einem eigenen Abschnitt „Sicherheit“ gebündelt. — `SettingsView.swift` — Übersicht — S — Mac

## G. Schlüssel und Tokens im Unternehmen (Keychain, KeyHealth, Clients)

501. GitHub-Token-Art erkennen (`ghp_` klassisch, `github_pat_` fein granular, `gho_` OAuth) und anzeigen. — `KeyHealth.swift` — Policy „nur fein granular“ prüfbar — S — Cloud
502. Reine Logik Token-Art aus Präfix (ohne den Rest zu speichern). — `KeyHealth.swift` — testbar — S — Cloud
503. Fein granulares Token: Ablaufdatum aus `github-authentication-token-expiration` (vorhanden) plus Warnung 14/7/1 Tage vorher. — `KeyHealth.swift`, `NotePlan.swift` — kein Ausfall am Montagmorgen — S — Cloud
504. Fein granulares Token: Repos ohne Zugriff erkennen (404 bei bekanntem Repo vom Mac-Snapshot). — `ClientGitHub.swift` — erklärt fehlende Daten — M — Mac
505. Klassisches Token mit `repo`-Scope → Hinweis „schreibt alles; fein granular nur lesen reicht“ (vorhanden für Schreib-Scopes) + Link zur Anleitung. — `SettingsView.swift` — Least Privilege — S — Mac
506. Vercel-Token-Bereich (Team vs. persönlich) aus `/v5/user/tokens/current` lesen, wenn erlaubt. — `ClientVercel.swift` — weiß, was das Token darf — M — Mac
507. Vercel-Token-Ablauf (`expiresAt`) anzeigen und warnen. — `KeyHealth.swift` — kein stiller Ausfall — S — Mac
508. Reine Logik Ablauf-Stufen (abgelaufen, < 7 Tage, < 30 Tage, ok). — `KeyHealth.swift` — testbar — S — Cloud
509. Render-Schlüssel: Alter aus eigener Notiz (Render nennt keinen Ablauf) – vorhanden; Policy `keyMaxAgeDays` anwenden. — `KeyHealth.swift` — Rotation — S — Cloud
510. Schlüssel-Rotation geführt: Schritt 1 neuen Schlüssel beim Anbieter erzeugen (Link), 2 einfügen und testen, 3 alten widerrufen (Link), Häkchen je Schritt. — neu `RotationGuide` — saubere Rotation — M — Mac
511. Reine Logik Rotations-Zustand (Schritte, gespeichert, abbrechbar). — neu `Rotation.swift` — testbar — S — Cloud
512. Nach Rotation: alter Fingerabdruck im Audit-Log als „ersetzt“. — `AuditLog.swift` — Nachweis — S — Cloud
513. Test vor dem Speichern: neuer Schlüssel muss `whoami` bestehen, sonst nicht ersetzen. — `SettingsView.swift` Logik — kein Aussperren — S — Cloud
514. Schlüssel gleicher Herkunft auf Mac und iPhone erkennen (gleicher Fingerabdruck) und empfehlen: eigener Schlüssel je Gerät. — `KeyHealth.swift` — Widerruf je Gerät möglich — S — Cloud
515. Token-Name-Vorschlag beim Anlegen („deploy-center-iphone-<Gerätetyp>-<Monat>“) zum Kopieren. — `SettingsView.swift` — Inventar beim Anbieter lesbar — S — Mac
516. Reine Logik Namensvorschlag ohne Personendaten (kein Gerätename, nur Modelltyp). — `Rotation.swift` — Datenschutz — S — Cloud
517. Empfohlene Rechte je Anbieter als Kopiertext (GitHub fein granular: Contents read, Pull requests read, Checks read, Metadata read). — `SettingsView.swift`, Doku — richtig eingerichtet — S — Cloud
518. Prüfung (Python): Rechte-Liste in Doku und App gleich. — `scripts/check-token-scopes.py` — Konsistenz — S — Cloud
519. Schlüssel nur im Arbeitsspeicher, solange nötig (`defer` Nullen von Data-Puffern, soweit Swift erlaubt). — `Keychain.swift` — weniger Spuren — S — Mac
520. Schlüssel nie in `UserDefaults` (Prüfung im Quelltext). — `check-gates.py` — Regel — S — Cloud
521. Schlüssel nie in Einstellungsdatei, Diagnose, Audit-Log (Test mit Fixture-Schlüssel). — Tests — Regel — S — Cloud
522. Einfüge-Erkennung: Zwischenablage nach Einfügen eines Schlüssels leeren (Angebot). — `SettingsView.swift` — kein Liegenlassen — S — Mac
523. Schlüssel-Anzeige nur maskiert mit „Zeigen“ hinter Face ID, 10 s. — `SettingsView.swift` — Schulterblick — S — Mac
524. Schlüssel-Feld erkennt Leerzeichen/Zeilenumbruch und entfernt sie (vorhanden TokenShape?) – plus Hinweis auf vertauschte Anbieter (Vercel-Token im Render-Feld). — `TokenShape` — weniger Fehler — S — Cloud
525. Reine Logik Anbieter-Erkennung aus Form (`rnd_` Render, `ghp_`/`github_pat_` GitHub, 24 Zeichen Vercel). — `TokenShape` — testbar — S — Cloud
526. Kompromittierungs-Verdacht: Knopf „Schlüssel könnte bekannt sein“ → löscht ihn, öffnet Widerruf-Seite, Audit-Eintrag. — `SettingsView.swift` — schnelle Reaktion — S — Mac
527. Secret-Scanning-Hinweis: GitHub meldet geleakte Tokens; Doku erklärt, was dann zu tun ist. — Doku — Vorbereitung — S — Cloud
528. Schlüssel-Inventar-Text (Anbieter, Art, Alter, Ablauf, Fingerabdruck) zum Teilen mit der IT. — `KeyHealth.swift` — Zugriffsprüfung (SOC2 CC6.2) — S — Cloud
529. Quartalsweise Erinnerung „Zugriffe prüfen“ (Liste der Schlüssel bestätigen). — `NotePlan.swift` — Access Review — S — Cloud
530. Reine Logik Access-Review-Fälligkeit (90 Tage seit letzter Bestätigung). — neu `AccessReview.swift` — testbar — S — Cloud
531. Access-Review-Bestätigung ins Audit-Log. — `AuditLog.swift` — Nachweis — S — Cloud
532. CLI `deploys keys review` am Mac: gleiche Fälligkeit, gleiche Liste. — neu `lib/x-keys-review.sh` — Mac und Handy gleich — M — Cloud
533. CLI zeigt Alter der Mac-Schlüssel (aus Keychain-Änderungsdatum, ohne Wert). — `lib/x-keys-review.sh` — Rotation am Mac — M — Cloud
534. Doku `docs/KEYS.md` (en/de): Schlüssel je Gerät, Rechte, Rotation, Widerruf. — Doku — zentrale Anleitung — M — Cloud
535. Schlüssel der Mac-Kopplung als „geliehen“ markiert; Policy kann geliehene verbieten (`allowLinkedKeys`). — `ManagedConfig.swift` — eigener Schlüssel je Gerät — S — Cloud
536. Hinweis bei gleichem Schlüssel auf vielen Geräten? ⏭ nicht feststellbar ohne Server. — — — — —
537. GitHub-App-Installation statt Token (kurzlebige Tokens)? ⏭ braucht Server für JWT; Doku begründet. — Doku — Entscheidung — S — Cloud
538. OAuth-Device-Flow für GitHub (kein Kopieren von Tokens). — neu `GitHubDeviceFlow.swift` — kein Token in der Zwischenablage — L — Mac
539. Reine Logik Device-Flow-Zustandsmaschine (Code, Intervall, slow_down, expired). — `GitHubDeviceFlow.swift` — testbar — M — Cloud
540. Device-Flow braucht eine OAuth-App-Client-ID (öffentlich) – Doku, wer sie besitzt, und MDM-Schlüssel `githubOAuthClientId` für eigene Firmen-App. — `ManagedConfig.swift`, Doku — Firmen nutzen eigene App — S — Cloud
541. Prüfung: Device-Flow spricht nur `github.com/login/device/code` und `/login/oauth/access_token` – Host-Liste ergänzen. — `check-hosts.py` — Regel — S — Cloud
542. Token-Widerruf beim Abmelden über API (GitHub OAuth `DELETE /applications/<id>/token` braucht Secret → ⏭; stattdessen Link). — Doku — ehrlich — S — Cloud
543. Vercel-OAuth („Sign in with Vercel“) für Integrationen? ⏭ braucht Integration mit Server-Redirect. — — — — —
544. Schlüssel-Sperre: falsches Token dreimal → Feld gesperrt 1 min (gegen Durchprobieren per Gerät). — `SettingsView.swift` — gering, aber sauber — S — Mac
545. Schlüssel-Anzeige in „Limits und Schlüssel“ mit Herkunft (getippt, vom Mac, QR) und Datum. — `KeyHealthView.swift` — Transparenz — S — Mac
546. Ablauf-Kalender: alle Schlüssel-Abläufe als .ics teilen. — neu `KeyCalendar.swift` — Erinnerung im Firmenkalender — S — Cloud
547. Reine Logik ICS-Erzeugung (RFC 5545, Zeilen falten, Escaping). — `KeyCalendar.swift` — testbar — S — Cloud
548. Hinweis, wenn Schlüssel kurz nach Mitarbeiter-Wechsel des Owners noch gilt? ⏭ App kennt keine HR-Daten. — — — — —
549. Token mit SSO-Pflicht ohne Autorisierung erkennen (`X-GitHub-SSO: required; url=…`) und Link zum Autorisieren zeigen. — `ClientGitHub.swift` — häufiger Firmen-Fehler — S — Mac
550. Reine Logik `X-GitHub-SSO`-Header parsen (required, partial-results, organizations=…). — neu `GitHubSSO.swift` — testbar — S — Cloud
551. Partielle Ergebnisse wegen SSO („2 Orgs ausgeblendet“) in der Fußzeile. — `ListExtras.swift` — keine stillen Lücken — S — Mac
552. SSO-Link nur öffnen, wenn Host `github.com` (SafeLink). — `GitHubSSO.swift` — Phishing — S — Cloud
553. Test: SSO-Header mit fremdem Host wird verworfen. — Tests — Sicherheit — S — Cloud
554. Vercel-SSO-Pflicht für Team (`saml.enforced`) erkennen und Hinweis „Token muss nach SSO neu erstellt werden“. — `ClientVercel.swift` — Firmenregel — S — Mac
555. Vercel-Fehler `saml_required`/`SAML_REQUIRED` übersetzen. — `FailureHint.swift` — klare Ursache — S — Cloud
556. Render-SSO-Fehler übersetzen (soweit API sie nennt). — `FailureHint.swift` — klare Ursache — S — Cloud
557. Schlüssel per AirDrop vom Kollegen? ⏭ nie: Schlüssel sind persönlich; Doku sagt es. — Doku — Regel — S — Cloud
558. Schlüssel-Import aus Datei? ⏭ zu leicht abfließend; nur Tippen, QR vom eigenen Mac, Device-Flow. — Doku — Regel — S — Cloud
559. Prüfung: kein Dokument-Import-Typ für Schlüssel in Info.plist. — `check-gates.py` — Regel — S — Cloud
560. Schlüsselbund-Zugriffsgruppe: eigene Gruppe statt Team-Gruppe (vorhanden) – Test, dass neue Schlüssel nie in die Team-Gruppe gehen. — `ios/Tests` — Regel — S — Cloud
561. Widgets lesen keine Schlüssel (Prüfung: kein `Keychain.get` in `widgets/`). — `check-gates.py` — weniger Angriffsfläche — S — Cloud
562. Extension-Daten ohne Schlüssel (App Group nur Snapshot). — Prüfung — Regel — S — Cloud
563. Schlüssel in Erinnerungen/Notizen erkannt? ⏭ außerhalb der App. — — — — —
564. Schlüssel-Test zeigt Antwortzeit je Anbieter (Netzwerkprobleme vs. Schlüsselprobleme). — `KeyHealth.swift` — Diagnose — S — Mac
565. Doku: Token je Umgebung trennen (Preview-Token, Prod-Token) und warum das bei Vercel nicht geht (Team-weit). — `docs/KEYS.md` — ehrlich — S — Cloud
566. GitHub-Token-Rate-Limit je Stunde in Bericht (Verbrauch über Zeit). — `KeyHealth.swift` — Planung — S — Cloud
567. Schlüssel-Zustand im Widget (Schloss-Symbol bei abgelaufenem Schlüssel). — `widgets/` — sofort sichtbar — S — Mac
568. Mitteilung „Schlüssel abgelaufen“ einmal, nicht bei jedem Abruf. — `NotePlan.swift` — keine Flut — S — Cloud
569. Fehlerseite „Schlüssel widerrufen?“ bei 401 nach vorher gültigem Schlüssel. — `FailureHint.swift` — schnelle Ursache — S — Cloud
570. Reine Logik: 401 nach Erfolg vs. 401 beim ersten Test unterscheiden. — `KeyHealth.swift` — testbar — S — Cloud
571. Schlüssel-Ablauf in der Admin-Feedback-Struktur (MDM). — `ManagedConfig.swift` — IT sieht es — S — Cloud
572. CLI `deploys keys age --json` für Inventar-Skripte. — `lib/x-keys-review.sh` — Automatisierung — S — Cloud
573. Doku: Anbieter-Seiten für Token-Verwaltung (Pfadbeschreibung ohne fremde Hosts im Code). — `docs/KEYS.md` — Hilfe — S — Cloud
574. Schlüssel-Felder per MDM sperren (`allowKeyEdit=false`) für vorkonfigurierte Geräte nach Einrichtung. — `ManagedConfig.swift` — kein Austausch durch Nutzer — S — Cloud
575. Test: `allowKeyEdit=false` verhindert Speichern, erlaubt Löschen (Notfall). — Tests — korrekt — S — Cloud
576. Hinweis, wenn Schlüssel ohne Face-ID-Bindung gespeichert (älter als strenger Schutz). — `KeyHealth.swift` — Migration — S — Cloud
577. Schlüssel-Neuschreiben beim Umschalten des strengen Schutzes protokollieren. — `AuditLog.swift` — Nachweis — S — Cloud
578. Doku-Abschnitt SOC2 CC6.1: logische Zugriffe, Schlüsselverwaltung. — `docs/COMPLIANCE.md` — Prüfer — S — Cloud
579. Doku: was bei Mitarbeiter-Austritt zu tun ist (Anbieter-Mitgliedschaft entfernen, Tokens erlöschen; Gerät abgeben). — `docs/KEYS.md` — Offboarding — S — Cloud
580. Offboarding-Checkliste in der App (Gerät abgeben) mit Abhaken. — `Wipe.swift` — vollständig — S — Mac

## H. Identität, SSO und Verzeichnisse

581. „Angemeldet als“ je Anbieter mit Login, E-Mail-Domain (nicht volle Adresse) und Team. — `AccountsView` — richtige Identität — S — Mac
582. Reine Logik E-Mail auf Domain kürzen. — `Accounts.swift` — Datenminimierung — S — Cloud
583. Policy `allowedEmailDomains`: Konto mit privater Adresse → Warnung/Sperre. — `ManagedConfig.swift` — nur Firmenidentitäten — S — Cloud
584. Test: `user@firma.example` erlaubt, `user@privat.example` gesperrt. — Tests — korrekt — S — Cloud
585. Identität gleich über Anbieter? (GitHub-Login ↔ Vercel-Benutzer) Zuordnung anzeigen. — `Accounts.swift` — Audit „wer ist wer“ — S — Cloud
586. Zuordnungstabelle `identities` in Teamdatei (GitHub-Login → Vercel-Benutzername → Render-E-Mail-Domain). — Schema — Auswertungen über Anbieter — M — Cloud
587. CLI liest `identities` für `by`-Feld im Journal (Vercel-Deploy von X = GitHub Y). — `lib/team.sh` — einheitliche Namen — M — Cloud
588. GitHub-Teams des Logins lesen (`/user/teams`) für Rollen aus Teamzugehörigkeit. — `ClientGitHub.swift` — Rollen per Verzeichnis — M — Mac
589. Teamdatei `roles: {"@org/release": "deployer", "@org/all": "viewer"}`. — Schema, `Roles.swift`, `lib/team.sh` — SCIM-gepflegte Teams steuern Rechte — M — Cloud
590. Reine Logik Rolle aus Teamzugehörigkeit (höchste passende Rolle, MDM begrenzt nach oben). — `Roles.swift` — testbar — S — Cloud
591. Cache der Teamzugehörigkeit 1 h, Ablauf sichtbar. — `HistoryCache.swift` — API schonen — S — Cloud
592. Hinweis, wenn Teamzugehörigkeit nicht lesbar (Token ohne `read:org`). — `Roles.swift` — fail closed + Erklärung — S — Cloud
593. CLI `deploys team whoami`: Login, Teams, effektive Rolle je Projekt. — `lib/team.sh` — Selbstauskunft — S — Cloud
594. App: „Meine Rolle je Projekt“ Liste. — Views — Selbstauskunft — S — Mac
595. Doku: SCIM/Directory-Sync des Anbieters steuert Mitgliedschaft; Deploy Center liest nur. — `docs/TEAM.md` — Rollen klar — S — Cloud
596. Vercel Access Groups lesen (`/v1/access-groups`) und je Projekt anzeigen. — `ClientVercel.swift` — wer darf hier — M — Mac
597. Reine Logik Access-Group-Antwort → Projekt → Gruppen. — `ProviderRole.swift` — testbar — S — Cloud
598. Render-Projekt-Umgebungen mit Schutz („protected environment“) lesen, wenn API es bietet. — `ClientRender.swift` — Schutz sichtbar — M — Mac
599. Mitglieder eines Vercel-Teams mit Rolle (nur Admins sehen, App zeigt nur Zahl je Rolle). — `ClientVercel.swift` — Überblick ohne Personendaten — S — Mac
600. Hinweis „zu viele Owner“ (mehr als 3 Owner im Team). — `ProviderRole.swift` — Least Privilege — S — Cloud
601. Hinweis „Mitglieder ohne 2FA“ (GitHub Org `filter=2fa_disabled`, nur Admins). — `ClientGitHub.swift` — Sicherheitslücke — M — Mac
602. Reine Logik Zählung ohne Namen. — `ProviderRole.swift` — Datenschutz — S — Cloud
603. Org-Einstellung „2FA erforderlich“ lesen und anzeigen. — `ClientGitHub.swift` — Compliance — S — Mac
604. Org-Einstellung „Basisrechte der Mitglieder“ (read/write/admin) anzeigen, Warnung bei write/admin. — `ClientGitHub.swift` — Least Privilege — S — Mac
605. Externe Mitarbeiter (outside collaborators) mit Zugriff auf Deploy-Repos zählen. — `ClientGitHub.swift` — Risiko — M — Mac
606. Sicherheits-Übersicht „Org-Hygiene“ (2FA, Basisrechte, Owner-Zahl, externe). — neu `OrgHygieneView` — Admin auf dem Sprung — M — Mac
607. Reine Logik Org-Hygiene-Bewertung mit Punkten. — neu `OrgHygiene.swift` — testbar — S — Cloud
608. CLI `deploys org-hygiene` (gh api) mit gleicher Bewertung. — neu `lib/x-org-hygiene.sh` — Mac und Handy gleich — M — Cloud
609. Fixtures für Org-Hygiene (JSON-Antworten erfunden). — `tests/fixtures` — Tests ohne Netz — S — Cloud
610. Doku zu Org-Hygiene mit Begründung je Punkt. — Doku — Verständnis — S — Cloud
611. Deploy-Schlüssel (Deploy Keys) der Repos zählen und Alter zeigen. — `ClientGitHub.swift` — vergessene Schlüssel — M — Mac
612. Repo-Webhooks zählen, unbekannte Ziele hervorheben (nur Hostnamen). — `ClientGitHub.swift` — Datenabfluss-Risiko — M — Mac
613. Reine Logik Webhook-Host-Liste gegen erlaubte (Teamdatei `allowedWebhookHosts`). — neu — testbar — S — Cloud
614. CLI `deploys repo-check` um Webhooks/Deploy-Keys erweitern (falls nicht vorhanden). — `lib/x-repo-check.sh` — gleich — S — Cloud
615. Installierte GitHub-Apps mit Repo-Zugriff zählen. — `ClientGitHub.swift` — Lieferketten-Risiko — S — Mac
616. Branch-Schutz des Produktionszweigs je Repo anzeigen (Reviews, Status-Checks, Force-Push verboten). — `ClientGitHub.swift` — Change-Kontrolle — M — Mac
617. Reine Logik Branch-Schutz-Bewertung (grün: ≥1 Review, Checks, kein Force-Push, Admins eingeschlossen). — neu `BranchProtection.swift` — testbar — S — Cloud
618. CLI `deploys branch-protection` existiert (x-branch-protection): gleiche Bewertung in Swift spiegeln, gemeinsame Fixtures. — `ios/Tests/fixtures` — Gleichstand — S — Cloud
619. Rulesets (neue GitHub-Regeln) zusätzlich zu Branch-Schutz lesen. — `ClientGitHub.swift` — moderne Repos — M — Mac
620. Reine Logik Ruleset-Antwort → gleiche Bewertung. — `BranchProtection.swift` — testbar — S — Cloud
621. Signierte Commits Pflicht? Anzeige, ob wartende Commits verifiziert sind (`verification.verified`). — `PendingInfo.swift` — Herkunft — S — Mac
622. Reine Logik Zählung unsignierter Commits im wartenden Stand. — `PendingInfo.swift` — testbar — S — Cloud
623. Teamdatei `requireSignedCommits`: Deploy-Sperre bei unsignierten. — Schema, `Approvals.swift`, `lib/team.sh` — Lieferkette — M — Cloud
624. Hinweis bei Commits von unbekannten Autoren (nicht Org-Mitglied). — `PendingInfo.swift` — Risiko — S — Mac
625. Commit-Autor vs. Committer unterschiedlich (Web-Merge ok, sonst Hinweis)? ⏭ zu viele Fehlalarme. — — — — —
626. Doku: SSO-Sitzungen gelten nicht für API-Tokens; was Firmen tun müssen. — `docs/KEYS.md` — Klarheit — S — Cloud
627. Identitäts-Wechsel erkennen (anderes Login als beim letzten Mal) → Hinweis + Audit. — `KeyHealth.swift` — Kontoverwechslung — S — Cloud
628. Login-Anzeige im Deploy-Dialog („als dev-one“). — `Asks.swift` — richtige Identität — S — Mac
629. „by“ im Audit-Log = Login zum Zeitpunkt der Aktion (nicht später nachgeschlagen). — `AuditLog.swift` — korrekt — S — Cloud
630. Teamdatei `phoneUsers` (nur diese Logins dürfen vom Handy deployen). — Schema — kleiner Kreis — S — Cloud
631. Test: Login nicht in `phoneUsers` → Beobachter. — Tests — korrekt — S — Cloud
632. Passkeys für App-Sperre? ⏭ Face ID/Gerätecode reichen; Passkeys gehören zu Websites. — — — — —
633. Mitglied gerade entfernt (403 nach Erfolg) → „Zugang entzogen?“-Hinweis und Daten-Cache leeren. — `KeyHealth.swift` — Offboarding wirkt sofort — S — Cloud
634. Reine Logik: Cache-Löschung bei Zugangsverlust je Konto. — `HistoryCache.swift` — testbar — S — Cloud
635. Doku: Managed Apple ID und iCloud-Keychain-Kopplung (verwaltete IDs haben ggf. kein iCloud Keychain) – Alternative QR. — `docs/MDM.md` — Firmengeräte — S — Cloud
636. Erkennen, dass iCloud Keychain nicht verfügbar ist, und QR anbieten. — `ConnectMac.swift` — Firmengeräte — S — Mac
637. Benutzer-Einschreibung (BYOD, User Enrollment): verwaltete App in getrenntem Volume – Doku, was das für Schlüssel heißt. — `docs/MDM.md` — BYOD — S — Cloud
638. Hinweis im BYOD-Fall: private Kopplung zum privaten Mac unterbinden (`allowMacLink=false` empfehlen). — Doku — Datentrennung — S — Cloud
639. Konto-Etikett aus Teamdatei (`displayName`) statt manuell. — Schema — einheitlich — S — Cloud
640. Org-Avatar? ⏭ Bildabruf von fremden Hosts (avatars.githubusercontent.com) verboten. — — — — —
641. Rollenanzeige je Projekt im Detail mit Quelle (Team @org/release). — `ProjectDetail.swift` — Transparenz — S — Mac
642. Notfall-Zugang (Break-Glass) nur für Rolle `admin` oder Team in `breakGlassTeams`. — Schema, `Roles.swift` — kontrolliert — S — Cloud
643. CLI `--force` ebenso an `breakGlassTeams` binden (optional). — `lib/team.sh` — Gleichstand — M — Cloud
644. Doku: Rollen-Matrix (Aktion × Rolle) als Tabelle. — `docs/TEAM.md` — Prüfer — S — Cloud
645. Prüfung: Rollen-Matrix in Doku = `Roles.swift`-Tabelle. — `scripts/check-roles.py` — Konsistenz — S — Cloud
646. Rollen-Matrix als JSON (`docs/roles.json`) als gemeinsame Quelle für CLI, App und Doku. — neu — eine Wahrheit — M — Cloud
647. Swift-Test liest `docs/roles.json` und vergleicht mit `Roles.swift`. — `ios/Tests` — Konsistenz — S — Cloud
648. Bash liest `docs/roles.json` mit jq für `deploys team whoami`. — `lib/team.sh` — Konsistenz — S — Cloud
649. Hinweis an Nutzer, wenn Rolle sich ändert („Du bist jetzt Beobachter für shop“). — `NotePlan.swift` — keine Verwirrung — S — Cloud
650. Rollenwechsel bei laufender Bestätigung (Deploy-Dialog offen) → Dialog schließen. — `Asks.swift` — keine Altrechte — S — Mac
651. Reine Logik Rechteprüfung unmittelbar vor dem POST (nicht nur beim Anzeigen). — `Roles.swift`/`LiveDeploy` — TOCTOU — S — Cloud
652. Test: Rechte entzogen zwischen Anzeige und Bestätigung → kein POST. — Tests — korrekt — S — Cloud
653. Doku `SECURITY-MODEL.md`: Rolle ist UI-Schranke, echte Grenze ist der Anbieter. — Doku — Ehrlichkeit — S — Cloud
654. Firmen-Kennzeichnung im App-Icon? ⏭ alternatives Icon für verwaltete Geräte (rotes Band) — kleine Hilfe, Mac. — Views — Unterscheidung privat/Firma — S — Mac
655. Verwaltete Geräte: Demo-Modus aus und Hinweis. — `ManagedConfig.swift` — Klarheit — S — Cloud
656. Konto-Beschränkung `githubOrgs`: Repos anderer Orgs werden nicht abgefragt (nicht nur ausgeblendet). — `ClientGitHub.swift` — weniger Daten — S — Mac
657. Reine Logik Repo-Filter nach Org (Groß/Klein egal). — `AccountScope.swift` — testbar — S — Cloud
658. Teamdatei in privatem Repo zentral (`teamFileRepo`) mit Fallback auf Repo-Datei? Regel: zentral gewinnt, Repo darf nur verschärfen. — `TeamFile.swift`, `lib/team.sh` — Firmenpolicy — M — Cloud
659. CLI-Unterstützung für `DEPLOYS_TEAM_FILE_REPO` (gleiches Prinzip). — `lib/team.sh` — Gleichstand — M — Cloud
660. Tests für zentrale + Repo-Datei-Zusammenführung (bash und Swift, gleiche Fixtures). — Tests — Gleichstand — M — Cloud

## I. Netzwerk und Datenfluss

661. Datenflussdiagramm als Text-Tabelle (Quelle, Ziel, Daten, Zweck, Schutz) für iPhone. — `docs/SECURITY-MODEL.md` — Datenschutz-Folgenabschätzung — S — Cloud
662. Prüfung: jede API-Route im Code steht in der Tabelle (Python sammelt Pfade aus `get(`/`post(`). — neu `ios/Tests/check-routes.py` — vollständige Doku — M — Cloud
663. Liste der Schreib-Aufrufe (POST/PATCH/DELETE) mit Ort und Bestätigung. — Doku + Prüfung — Audit „was kann die App ändern“ — S — Cloud
664. Prüfung: jeder Schreib-Aufruf liegt in einer Funktion, die Face ID verlangt (Aufrufgraph grob). — `check-gates.py` — Regel — M — Cloud
665. Netzwerk-Protokoll in der App (letzte 200 Aufrufe: Host, Pfad ohne IDs, Status, Dauer; keine Header). — neu `NetLog.swift` — Transparenz, Support — M — Cloud
666. Reine Logik Pfad-Normalisierung (IDs → `:id`). — `NetLog.swift` — Datenminimierung — S — Cloud
667. Netzwerk-Protokoll-Ansicht. — Views — Support — S — Mac
668. Netzwerk-Protokoll im Diagnose-Paket (normalisiert). — `Diagnostics.swift` — Support — S — Cloud
669. Datenmenge je Anbieter und Tag (Bytes) anzeigen. — `NetLog.swift` — Mobilfunk-Budget — S — Cloud
670. Nur WLAN für Hintergrundabruf (Option, MDM). — `KeepAlive.swift` — Kosten/Policy — S — Mac
671. Roaming: Hintergrundabruf aus (Option). — `KeepAlive.swift` — Kosten — S — Mac
672. Proxy-Erkennung (System-Proxy aktiv) im Diagnose-Text. — `Diagnostics.swift` — Support in Firmennetzen — S — Mac
673. Fehlertext bei TLS-Inspektion („Zertifikat einer Firmen-CA“). — `FailureHint.swift` — klare Ursache — S — Cloud
674. Zeitüberschreitungen je Anbieter konfigurierbar per MDM (langsame Firmen-Proxys). — `ManagedConfig.swift` — Stabilität — S — Cloud
675. Wiederholungen mit Backoff und Jitter (Lesen), nie automatisch für Schreib-Aufrufe. — `Clients.swift` — Robustheit ohne Doppel-Deploy — S — Cloud
676. Reine Logik Backoff (Grenzen, Retry-After-Header). — `Clients.swift` — testbar — S — Cloud
677. Test: POST wird nie automatisch wiederholt. — Tests — Regel — S — Cloud
678. `Retry-After` und `X-RateLimit-Reset` respektieren. — `Clients.swift` — fair — S — Cloud
679. User-Agent ohne Gerätedaten (nur „DeployCenter-iOS/<Version>“). — `Clients.swift` — Datenschutz — S — Cloud
680. Prüfung: User-Agent-Format. — `check-hosts.py` — Regel — S — Cloud
681. Kein Cookie-Speicher (ephemeral URLSession). — `Clients.swift` — keine Spuren — S — Cloud
682. Prüfung: URLSession-Konfiguration `ephemeral` oder Cache aus. — `check-gates.py` — Regel — S — Cloud
683. URL-Cache für API-Antworten aus (Daten liegen sonst unverschlüsselt im Cache-Ordner?) – eigener Cache mit Schutzklasse. — `HistoryCache.swift` — Datenschutz — S — Mac
684. Hintergrund-URLSession nicht für API (Daten in System-Daemons). — `KeepAlive.swift` — Datenschutz — S — Cloud
685. Doku: welche Daten über welches Netz (Mobilfunk, WLAN) gehen – Firmen-Policy. — Doku — Klarheit — S — Cloud
686. Doku: keine Telemetrie, kein Server von uns (bestätigt durch check-hosts). — `docs/SECURITY-MODEL.md` — Vertrauen — S — Cloud
687. Datenschutz-Etikett App Store (Data Not Collected) mit check-privacy gekoppelt (vorhanden) – Hinweis auf Doku. — Doku — Vertrauen — S — Cloud
688. Per-App-VPN-kompatibel (keine Sonderbehandlung nötig) – getestet beschreiben. — `docs/MDM.md` — IT-Fragen — S — Cloud
689. IPv6-only-Netze (Apple-Anforderung) – keine IP-Literale im Code (Prüfung). — `check-hosts.py` — Regel — S — Cloud
690. DNS-over-HTTPS-Profile per MDM unterstützt (nichts zu tun) – Doku. — `docs/MDM.md` — IT-Fragen — S — Cloud
691. Offline-Modus für Flugzeug: Cache mit Alter, keine Fehlerflut. — vorhanden Offline-Banner; Policy-Prüfungen offline fail closed. — S — Cloud
692. Datenresidenz: welche Anbieter-Regionen (Vercel/Render) – App ändert nichts, Doku verweist. — Doku — Fragen der Rechtsabteilung — S — Cloud
693. Export von Daten nur in verwaltete Apps (`Managed Open In`) – Hinweis in Teilen-Blatt? iOS regelt; App nutzt Standard-Teilen. — Doku — Datenabfluss — S — Cloud
694. Mitteilungen über APNs enthalten keine Daten von uns (lokale Mitteilungen) – Doku. — Doku — Datenschutz — S — Cloud
695. Live Activities ohne Push-Token (lokal aktualisiert) – Doku. — Doku — Datenschutz — S — Cloud
696. Prüfung: kein `registerForRemoteNotifications` im Code. — `check-gates.py` — Regel — S — Cloud
697. Netzwerkzugriff nur nach Einrichtung (vor dem ersten Schlüssel keinerlei Aufruf). — `PhoneStore.swift` — Datenschutz — S — Cloud
698. Test: ohne Schlüssel keine Client-Erzeugung. — Tests — Regel — S — Cloud
699. Statusseiten-Links (vorhanden) nur öffnen, nie abrufen. — Prüfung — Regel — S — Cloud
700. Doku: Firewall-Regeln für Mac-Seite (CLI-Hosts) getrennt von iPhone. — Doku — IT — S — Cloud
701. Abruf-Intervall per MDM begrenzen (mindestens 5 min im Vordergrund-Auto-Refresh). — `ManagedConfig.swift` — API-Kontingent des Teams — S — Cloud
702. Team-weites API-Kontingent schonen: Hinweis, wenn dieses Gerät > 30 % des Limits nutzt. — `KeyHealth.swift` — Fairness — S — Cloud
703. ETag-Nutzung für GitHub (vorhanden?) auch für Teamdatei und Org-Abfragen. — `ClientGitHub.swift` — Kontingent — S — Mac
704. Antwortgrößen begrenzen (z. B. 5 MB) gegen Speicher-Angriffe. — `Clients.swift` — Robustheit — S — Cloud
705. Reine Logik Größenprüfung vor JSON-Decodierung. — `Clients.swift` — testbar — S — Cloud
706. Test: übergroße Antwort → Fehler statt Absturz. — Tests — Robustheit — S — Cloud
707. Redirects nur auf denselben Host folgen (API). — `Clients.swift` — Schlüssel nicht umleiten — S — Cloud
708. Test: Redirect auf fremden Host wird nicht verfolgt (Delegate-Logik als reine Funktion). — Tests — Sicherheit — S — Cloud
709. Authorization-Header beim Redirect entfernen (falls doch). — `Clients.swift` — Sicherheit — S — Cloud
710. Log-Links (Vercel-Build-Log über API) nie mit Token in URL teilen. — `BuildLogView` — Sicherheit — S — Cloud
711. Preview-URLs teilen: Hinweis, wenn Preview geschützt/öffentlich. — `PreviewListView` — Datenschutz — S — Mac
712. Vercel-Share-Links (Protection Bypass) nie erzeugen, nur Hinweis. — Doku — Sicherheit — S — Cloud
713. Datenfluss Widgets ↔ App Group: nur Snapshot, Größe begrenzt (Prüfung). — `check-gates.py` — Regel — S — Cloud
714. Siri-Daten verlassen Gerät? Antworten lokal – Doku. — Doku — Datenschutz — S — Cloud
715. Spotlight-Index lokal, nicht in iCloud – Doku und `isEligibleForSearch` lokal. — Doku — Datenschutz — S — Cloud
716. Handoff überträgt nur Projekt-ID – Doku. — Doku — Datenschutz — S — Cloud
717. Prüfung (Python): `userInfo` von NSUserActivity enthält nur erlaubte Schlüssel. — `check-gates.py` — Regel — S — Cloud
718. Doku: iCloud-Keychain-Kopplung ist Ende-zu-Ende verschlüsselt (Apple), Firmen können sie verbieten. — `docs/MDM.md` — IT — S — Cloud
719. Kopplungs-Daten-Größe begrenzt und geprüft (PhoneLink decodiert nur bekannte Felder). — vorhanden; Test für Übergröße — S — Cloud
720. Doku: Netzwerk-Ausnahmen keine (ATS voll) – Prüfung check-ats. — Doku — Regel — S — Cloud
721. Tabelle „Daten auf dem Gerät“ (Art, Ort, Schutzklasse, Löschung). — `docs/SECURITY-MODEL.md` — DSFA — S — Cloud
722. Prüfung: Tabelle nennt jede `UserDefaults`-Taste (Python sammelt `forKey:`). — `scripts/check-device-data.py` — vollständig — M — Cloud
723. App-Group-Inhalt dokumentiert (Snapshot, Widget-Filter). — Doku — DSFA — S — Cloud
724. Daten-Löschfristen: Cache 30 Tage, Mitteilungsverlauf 30 Tage (vorhanden), Audit-Log nach Policy. — Doku — Speicherbegrenzung — S — Cloud
725. Reine Logik Löschfristen zentral (`Retention.swift`). — neu — testbar — S — Cloud
726. Löschung beim Start ausführen und im Audit-Log zählen. — `Retention.swift` — Nachweis — S — Cloud
727. Doku: Backups (iCloud-Backup enthält App-Daten außer ThisDeviceOnly-Schlüssel). — `docs/SECURITY-MODEL.md` — Klarheit — S — Cloud
728. Caches vom Backup ausschließen (`isExcludedFromBackup`). — `HistoryCache.swift` — weniger Kopien — S — Mac
729. Prüfung: Cache-Ordner gesetzt mit Backup-Ausschluss. — `check-gates.py` — Regel — S — Cloud
730. Audit-Log im Backup? Policy-Schalter (Standard: ja, damit Nachweis überlebt). — `AuditLog.swift` — Abwägung — S — Cloud
731. Doku: Gerätewechsel – was mitkommt (Einstellungen, Audit-Log über Backup), was nicht (Schlüssel). — `docs/IPHONE.md` — Erwartung — S — Cloud
732. Netzwerkfehler-Klassen in Diagnose (DNS, TLS, Zeitüberschreitung, HTTP). — `Diagnostics.swift` — Support — S — Cloud
733. Reine Logik URLError-Code → Klasse. — `FailureHint.swift` — testbar — S — Cloud
734. Doku Fehlersuche im Firmennetz (Proxy, TLS-Inspektion, Captive Portal). — `docs/TROUBLESHOOTING.md` — Selbsthilfe — S — Cloud
735. Captive-Portal-Erkennung (HTML statt JSON) → Hinweis „Anmeldung im WLAN nötig“. — `Clients.swift` — häufiger Fall — S — Cloud
736. Test: HTML-Antwort mit 200 → Captive-Portal-Fehler. — Tests — korrekt — S — Cloud
737. Kein Abruf, wenn „Datensparmodus“ aktiv (`constrainedNetworkAccess`), außer Vordergrund. — `KeepAlive.swift` — Nutzerwunsch — S — Mac
738. Doku: Datenverbrauch typisch (pro Abruf, pro Tag). — Doku — IT-Planung — S — Cloud
739. Zählung „Aufrufe pro Abruf“ in Diagnose. — `NetLog.swift` — Optimierung — S — Cloud
740. Ziel „höchstens N Aufrufe pro Abruf bei M Projekten“ als Test mit Fake-Backend. — Tests — Kontingent — M — Cloud

## J. Datenschutz (DSGVO) und Datenminimierung

741. Verzeichnis der Verarbeitungstätigkeiten (Art. 30) als Vorlage für Firmen, die die App einsetzen. — `docs/PRIVACY-ENTERPRISE.md` (neu, en/de) — Rechtsabteilung — M — Cloud
742. DSFA-Vorlage (Datenschutz-Folgenabschätzung) mit Risiken und Maßnahmen. — Doku — Rechtsabteilung — M — Cloud
743. Personenbezogene Daten in der App benennen: Commit-Autoren, Logins, E-Mail-Domains, Commit-Texte. — Doku — Transparenz — S — Cloud
744. Option „Autorennamen verbergen“ (nur Initialen). — `PendingInfo.swift` — Datenminimierung — S — Cloud
745. Reine Logik Initialen aus Namen (Unicode-sicher). — neu `Pseudonym.swift` — testbar — S — Cloud
746. Option „Commit-Texte nicht speichern“ (nur anzeigen, kein Cache). — `HistoryCache.swift` — Datenminimierung — S — Cloud
747. Pseudonymisierung in Exporten (Autoren → `Person 1`, stabil je Export). — `Pseudonym.swift` — Weitergabe an Dritte — S — Cloud
748. Test: gleiche Person → gleiches Pseudonym im Export, verschiedene Exporte → anderes Salz. — Tests — korrekt — S — Cloud
749. Auskunft (Art. 15): „Was weiß die App über mich?“ – Liste der lokal gespeicherten Daten. — neu `DataInventory.swift` — Betroffenenrechte — M — Cloud
750. Löschung (Art. 17): „Alles löschen“ (vorhanden teilweise) vollständig mit Bericht. — `Wipe.swift` — Betroffenenrechte — S — Cloud
751. Datenübertragbarkeit: Einstellungen + Notizen als JSON (vorhanden) – Notizen enthalten? prüfen und ergänzen. — `SettingsFile.swift` — Rechte — S — Cloud
752. Doku: App ist kein Auftragsverarbeiter (kein Server); Anbieter sind es. — Doku — Rechtsklarheit — S — Cloud
753. Notizen je Projekt: Hinweis, keine personenbezogenen Daten Dritter einzutragen. — `NoteSection` — Datenminimierung — S — Mac
754. Mitteilungsverlauf ohne Commit-Autoren. — `NoteInbox` — Datenminimierung — S — Cloud
755. Diagnose ohne Logins (vorhanden) – Test. — Tests — Absicherung — S — Cloud
756. Teilen von Build-Logs: Maskierung von E-Mail-Adressen zusätzlich zu Schlüsseln (Option). — `LogMask.swift` — Datenschutz — S — Cloud
757. Reine Logik E-Mail-Maskierung (`a***@domain`). — `LogMask.swift` — testbar — S — Cloud
758. CLI `af_mask` bekommt dieselbe Option (`--emails`), Fixture gemeinsam. — `deploys`, `ios/Tests/fixtures` — Gleichstand — M — Cloud
759. IP-Adressen in Logs maskieren (Option). — `LogMask.swift` + CLI — Datenschutz — S — Cloud
760. Test-Fixtures für E-Mail/IP-Maskierung (erfundene Werte, RFC 5737/2606-Adressen). — `ios/Tests/fixtures` — Tests — S — Cloud
761. Aufbewahrung des Verlaufs-Caches einstellbar (7/30/90 Tage). — `Retention.swift` — Speicherbegrenzung — S — Cloud
762. Datenschutzerklärung der App um Enterprise-Abschnitt ergänzen (MDM-Feedback, Audit-Log lokal). — `site/` Datenschutzseite — Transparenz — S — Cloud
763. Prüfung: Datenschutzseite erwähnt jede Datenart aus `DataInventory`. — `scripts/check-privacy-page.py` — Konsistenz — M — Cloud
764. Kinder-/Jugendschutz? ⏭ nicht relevant (Entwickler-Werkzeug). — — — — —
765. Einwilligung für Hintergrundabruf? ⏭ keine Datenübertragung an uns; iOS-Berechtigungen reichen. — — — — —
766. Datenschutz-Kurzinfo beim ersten Start (eine Karte, „bleibt auf dem Gerät“). — `SetupGuideView.swift` — Vertrauen — S — Mac
767. Text der Kurzinfo zentral, en/de. — `GuideCards.swift` — Pflege — S — Cloud
768. Mitarbeiterüberwachung vermeiden: Statistiken je Person standardmäßig aus (Betriebsrat). — `InsightsLogic.swift` — Mitbestimmung — S — Cloud
769. Doku-Hinweis Betriebsrat/Mitbestimmung (§ 87 BetrVG) zu Auswertungen je Person. — Doku — DE-Firmen — S — Cloud
770. Auswertungen je Person nur aggregiert ab 5 Personen (k-Anonymität). — `InsightsLogic.swift` — Datenschutz — S — Cloud
771. Reine Logik k-Schwelle. — `InsightsLogic.swift` — testbar — S — Cloud
772. CLI-Berichte (`digest --by-owner`) mit gleicher Schwelle optional. — `lib/digest.sh` — Gleichstand — S — Cloud
773. Löschung einzelner Mitteilungen im Verlauf. — `NoteInboxView` — Kontrolle — S — Mac
774. Export der Notizen löscht Formatierungen nicht – Test. — Tests — korrekt — S — Cloud
775. Spotlight-Index-Inhalt minimal (Name, Plattform; kein Commit-Text). — `PhoneStore.swift` — Datenschutz — S — Cloud
776. Prüfung Spotlight-Attribute. — `check-gates.py` — Regel — S — Cloud
777. App-Switcher-Schutz auch ohne Sperre (Option „immer verdecken“). — `LockCover` — Schulterblick — S — Mac
778. Bildschirm „Datenschutz“ in Einstellungen mit allen Schaltern gebündelt. — `SettingsView.swift` — Übersicht — S — Mac
779. Doku: Speicherorte und Verschlüsselung (Data Protection Klassen) in einfacher Sprache. — Doku — Vertrauen — S — Cloud
780. Datenschutz-Prüfliste für Release (neue Daten? Doku? Manifest?). — `docs/RELEASING.md` — Prozess — S — Cloud
781. Prüfung: neue `Codable`-Strukturen in Cache-Dateien sind in `DataInventory` gelistet. — `check-device-data.py` — vollständig — M — Cloud
782. Übermittlung in Drittländer: nur an Anbieter, die der Nutzer gewählt hat – Doku-Tabelle mit Sitz der Anbieter (allgemein). — Doku — Rechtsabteilung — S — Cloud
783. Anonymisierter Demo-Export für Support (Projektnamen ersetzt). — `DemoExtras.swift` — Support ohne Daten — S — Cloud
784. Test: Demo-Export enthält keinen echten Namen aus Fixture. — Tests — Absicherung — S — Cloud
785. Hinweis beim Teilen eines Screenshots im Demo-Modus? ⏭ iOS bietet keinen Haken. — — — — —
786. Doku: Rechtsgrundlage typischerweise berechtigtes Interesse (Art. 6 f) beim Firmeneinsatz – Vorlage, keine Rechtsberatung. — Doku — Hilfe — S — Cloud
787. Aufbewahrung des Team-Journals am Mac (`deploys retention`) auf iPhone-Audit-Imports ausdehnen. — `lib/x-retention.sh` — gleiche Fristen — S — Cloud
788. CLI `deploys retention` zeigt Audit-Import-Dateien. — `lib/x-retention.sh` — Überblick — S — Cloud
789. Löschprotokoll (wann wurde was gelöscht) im Audit-Log. — `AuditLog.swift` — Nachweis der Löschung — S — Cloud
790. Doku: Löschkonzept (Fristen je Datenart, Auslöser). — `docs/PRIVACY-ENTERPRISE.md` — DSGVO — S — Cloud
791. „Privat-Modus“ für Präsentationen: Namen, Autoren, Commit-Texte verborgen per Schnellschalter (Kontrollzentrum). — `widgets/WidgetControls.swift` — Meetings — M — Mac
792. Reine Logik Privat-Modus = Summe der Datenschutz-Schalter. — `ManagedConfig.swift`-Muster — testbar — S — Cloud
793. Bildschirmfreigabe (AirPlay) erkannt → Privat-Modus vorschlagen. — Views — Meetings — S — Mac
794. Prüfung: alle Stellen, die Projektnamen zeigen, nutzen `displayName(masked:)`. — `check-gates.py` — keine vergessene Stelle — M — Cloud
795. Doku: Screenshots für Tickets mit Demo-Modus. — Doku — Datenschutz — S — Cloud
796. Datenschutz-Status im Diagnose-Text (welche Schalter an). — `Diagnostics.swift` — Support — S — Cloud
797. Datenkategorie „Gesundheit“ etc. keine – App Store Fragebogen-Antworten dokumentiert. — `docs/APP-STORE.md` — Konsistenz — S — Cloud
798. Prüfung `check-appstore.py`: Privacy-Antworten passen zum Manifest. — Prüfung — Konsistenz — S — Cloud
799. Einwilligungsfreie Absturzberichte? Apple-eigene; Doku sagt, App sendet nichts. — Doku — Klarheit — S — Cloud
800. Kontakt Datenschutz (Projekt) und Hinweis, dass Firmen eigenen Kontakt per MDM `supportEmail` setzen. — Doku — Zuständigkeit — S — Cloud

## K. Compliance (SOC 2, ISO 27001, NIS2, EU-DORA)

801. `docs/COMPLIANCE.md` (en/de): wie Deploy Center bei Kontrollen hilft, ohne Zertifizierung zu versprechen. — Doku — Vertrieb und Prüfer — M — Cloud
802. Zuordnung SOC 2 CC6.1 (logischer Zugriff) → Rollen, Schlüssel je Gerät, Face ID. — Doku — Prüfer — S — Cloud
803. CC6.2 (Zugänge anlegen/entfernen) → Access Review, Offboarding. — Doku — Prüfer — S — Cloud
804. CC6.3 (Rollen, Least Privilege) → Rollenmatrix, Token-Rechte. — Doku — Prüfer — S — Cloud
805. CC6.6 (Schutz vor externen Bedrohungen) → Hosts, ATS, Deep-Link-Härtung. — Doku — Prüfer — S — Cloud
806. CC6.7 (Datenübertragung) → TLS, nur drei Hosts. — Doku — Prüfer — S — Cloud
807. CC6.8 (Schadsoftware/unautorisierte Software) → signierte Commits, Lieferkette. — Doku — Prüfer — S — Cloud
808. CC7.1 (Erkennung von Konfigurationsänderungen) → Anbieter-Audit, Env-Änderungen. — Doku — Prüfer — S — Cloud
809. CC7.2 (Überwachung) → Mitteilungen, Fehler, Audit-Log. — Doku — Prüfer — S — Cloud
810. CC7.3/7.4 (Vorfälle) → Incident-Abschnitt (O), Rollback. — Doku — Prüfer — S — Cloud
811. CC8.1 (Change Management) → Freigaben, Freeze, Journal. — Doku — Prüfer — S — Cloud
812. A1.2 (Verfügbarkeit) → Rollback vom Handy, Bereitschaft. — Doku — Prüfer — S — Cloud
813. ISO 27001:2022 A.5.15 Zugriffssteuerung, A.5.18 Zugriffsrechte, A.8.2 privilegierte Rechte → Zuordnung. — Doku — Prüfer — S — Cloud
814. A.8.15 Protokollierung, A.8.16 Überwachung → Audit-Log, NetLog. — Doku — Prüfer — S — Cloud
815. A.8.32 Änderungssteuerung → Freigaben, Freeze. — Doku — Prüfer — S — Cloud
816. A.8.25–8.28 sichere Entwicklung → Branch-Schutz, signierte Commits, Scans. — Doku — Prüfer — S — Cloud
817. NIS2 Art. 21 (Risikomanagement-Maßnahmen) → kurze Zuordnung. — Doku — EU-Firmen — S — Cloud
818. EU-DORA (Finanzsektor) IKT-Änderungsmanagement → Nachweise aus Journal/Audit. — Doku — Finanzkunden — S — Cloud
819. BSI IT-Grundschutz OPS.1.1.6 (Software-Tests und -Freigaben) → Zuordnung. — Doku — DE-Behörden — S — Cloud
820. Nachweis-Paket (Evidence) per CLI: `deploys compliance evidence --from --to` erzeugt Ordner mit Journal-CSV, Audit-CSV, Freigaben, Freeze-Liste, Teamdatei-Stand, Branch-Schutz. — neu `lib/x-compliance.sh` — Audit-Vorbereitung in Minuten — L — Cloud
821. Evidence-Paket mit Inhaltsverzeichnis (README.txt) und SHA-256 je Datei. — `lib/x-compliance.sh` — Integrität — S — Cloud
822. Evidence-Paket ohne Geheimnisse (Masken-Prüfung vor dem Schreiben). — `lib/x-compliance.sh` — Regel — S — Cloud
823. Evidence: Stichprobe „10 zufällige Produktions-Deploys mit Freigabe-Nachweis“. — `lib/x-compliance.sh` — typische Prüferfrage — M — Cloud
824. Reine Logik Stichprobe reproduzierbar (Seed im Bericht). — bash `awk srand(seed)` — nachvollziehbar — S — Cloud
825. Evidence: Liste Deploys ohne Freigabe trotz Pflicht (Ausnahmen) mit Begründung (Break-Glass). — `lib/x-compliance.sh` — Ausnahmenbericht — M — Cloud
826. Evidence: Zugriffsübersicht (Schlüssel, Alter, letzte Review). — `lib/x-compliance.sh` — CC6.2 — S — Cloud
827. Evidence: Freeze-Einhaltung (Deploys während Freeze). — `lib/x-compliance.sh` — CC8.1 — S — Cloud
828. Evidence: Rollback-Liste mit Dauer bis Wiederherstellung. — `lib/x-compliance.sh` — Verfügbarkeit — S — Cloud
829. Evidence: Branch-Schutz-Status je Repo zum Stichtag. — `lib/x-compliance.sh` — CC8.1 — S — Cloud
830. Evidence: Änderungen an der Teamdatei im Zeitraum (Commits). — `lib/x-compliance.sh` — Regeländerungen — S — Cloud
831. Evidence als ZIP? Nur `tar.gz` (vorhanden auf macOS) oder Ordner. — `lib/x-compliance.sh` — Werkzeug-frei — S — Cloud
832. Tests für `compliance evidence` mit Fixture-Journal. — `tests/compliance-tests.sh` — Absicherung — M — Cloud
833. iPhone: Evidence-Teil „vom Gerät“ (Audit-Export) mit gleicher Struktur. — `AuditLog.swift` — vollständig — S — Cloud
834. Kontrollen-Selbsttest `deploys compliance check`: listet erfüllte/fehlende Einstellungen (approvals gesetzt? Freeze? Branch-Schutz? Observer?). — `lib/x-compliance.sh` — Lückenliste — M — Cloud
835. Ausgabe mit Kontroll-IDs (CC8.1 …) und Empfehlung. — `lib/x-compliance.sh` — Prüfer — S — Cloud
836. `--json` für die Kontrollen-Prüfung. — `lib/x-compliance.sh` — GRC-Werkzeuge — S — Cloud
837. Exit-Code 1 bei fehlender Pflicht-Kontrolle (CI-Gate). — `lib/x-compliance.sh` — Automatisierung — S — Cloud
838. iPhone zeigt Kontrollen-Status (vom Mac-Snapshot oder eigene Teile). — Views — Überblick — M — Mac
839. Doku: Verantwortungsteilung (Shared Responsibility) App ↔ Anbieter ↔ Firma. — `docs/COMPLIANCE.md` — Klarheit — S — Cloud
840. Doku: Was die App nicht leistet (kein SIEM, kein zentrales Log). — Doku — Ehrlichkeit — S — Cloud
841. SIEM-Anbindung über Mac: `deploys audit list --json` → Splunk/Elastic per Datei-Forwarder (Doku). — Doku — Firmen-SIEM — S — Cloud
842. Ausgabeformat CEF/LEEF? ⏭ JSON reicht für moderne SIEM; Doku zeigt Feldzuordnung. — Doku — Integration — S — Cloud
843. Feldzuordnung zu Elastic Common Schema (event.action, user.name, …) dokumentiert. — Doku — SIEM — S — Cloud
844. CLI `deploys audit list --ecs` (Felder nach ECS benannt). — `lib/x-audit.sh` — direkt einlesbar — S — Cloud
845. Test ECS-Ausgabe gegen erwartete Fixture. — Tests — korrekt — S — Cloud
846. Doku: Aufbewahrung 1 Jahr für SOC 2 typisch, wie einstellen. — Doku — Prüfer — S — Cloud
847. Uhrzeit-Quelle: Hinweis auf NTP am Mac (Zeitstempel-Glaubwürdigkeit). — Doku — Prüfer — S — Cloud
848. Journal-Integrität am Mac: Hash-Kette auch für `team-journal.jsonl` (optional, neue Zeilen). — `lib/team.sh` — Manipulation erkennbar — M — Cloud
849. `deploys team journal --verify` prüft die Kette. — `lib/team.sh` — Integrität — S — Cloud
850. Tests der Journal-Kette (bash). — `tests/` — Absicherung — S — Cloud
851. Vier-Augen-Nachweis im Journal mit Review-IDs (dauerhaft referenzierbar). — `lib/team.sh` — Prüfer klickt nach — S — Cloud
852. Change-Ticket-Referenz im Journal (`--ticket ABC-123`). — `deploys`, `lib/team.sh` — ITSM-Verknüpfung — S — Cloud
853. Teamdatei `requireTicket: true` (Deploy ohne Ticketnummer abgelehnt). — Schema, `lib/team.sh` — Change-Prozess — S — Cloud
854. Reine Logik Ticket-Muster (`ticketPattern` Regex, Standard `[A-Z]+-[0-9]+`). — bash + Swift — testbar — S — Cloud
855. Ticket aus Commit/PR-Titel automatisch erkennen. — `lib/team.sh`, `PendingInfo.swift` — weniger Tipparbeit — S — Cloud
856. iPhone: Ticketfeld im Deploy-Dialog, wenn `requireTicket`. — `Asks.swift` — Prozess auch mobil — S — Mac
857. Ticket im Audit-Log. — `AuditLog.swift` — Nachweis — S — Cloud
858. Evidence-Bericht gruppiert nach Ticket. — `lib/x-compliance.sh` — Prüfer — S — Cloud
859. Doku-Vorlage „Change-Management-Richtlinie“ für kleine Teams (wer darf, Freigaben, Freeze, Notfall). — `docs/COMPLIANCE.md` — Startpunkt — M — Cloud
860. Doku-Vorlage „Zugriffsrichtlinie“ (Schlüssel je Gerät, Rotation, Review). — Doku — Startpunkt — S — Cloud
861. Doku-Vorlage „Notfall-Deploy-Richtlinie“ (Break-Glass, Nachbereitung 48 h). — Doku — Startpunkt — S — Cloud
862. Nachbereitung Break-Glass: Erinnerung nach 24 h „Nachbereitung offen“. — `NotePlan.swift`, CLI — Prozess — S — Cloud
863. CLI `deploys team journal --open-breakglass` (ohne Nachbereitung-Vermerk). — `lib/team.sh` — Prozess — S — Cloud
864. Vermerk `deploys team ack <id> "Nachbereitung …"`. — `lib/team.sh` — Prozess — S — Cloud
865. iPhone: Vermerk erfassen. — Views — mobil — S — Mac
866. Segregation of Duties-Bericht: wer hat eigenen Code deployt (Autor = Deployer) ohne Zweitfreigabe. — `lib/x-compliance.sh` — SoD — M — Cloud
867. Reine Logik SoD-Prüfung je Deploy (Autoren der Commits vs. by). — bash/jq — testbar — S — Cloud
868. iPhone-Hinweis beim Deploy eigener Commits („du bist Autor von 3 der 4 Commits“). — `Asks.swift` — Bewusstsein — S — Mac
869. Reine Logik Anteil eigener Commits. — `PendingInfo.swift` — testbar — S — Cloud
870. Doku: Kontrollen für kleine Teams (Ein-Personen-Team: Self-Review mit Wartezeit statt zweiter Person). — Doku — Realismus — S — Cloud
871. Teamdatei `cooldownMinutes` (Ein-Personen-Teams: Deploy erst 30 min nach letztem Commit). — Schema, `lib/team.sh`, `Approvals.swift` — Selbstkontrolle — S — Cloud
872. Compliance-Abzeichen auf der Website? ⏭ keine Zertifizierung, kein Abzeichen. — — — — —
873. Website-Seite „Für Teams und Unternehmen“ mit ehrlichen Aussagen und Links zu Doku. — `site/` — Vertrieb — M — Cloud
874. Prüfung: Website-Seite nennt keine Zertifizierung (Wortliste „SOC 2 certified“, „zertifiziert“). — `scripts/check-site.py` — Ehrlichkeit — S — Cloud
875. Sicherheitsfragebogen-Antworten (CAIQ-lite) als Doku. — `docs/SECURITY-QUESTIONNAIRE.md` — Einkaufsabteilungen — M — Cloud
876. SBOM der iPhone-App (keine Fremdbibliotheken – bestätigen; Liste der Apple-Frameworks). — Doku — Lieferkette — S — Cloud
877. Prüfung: keine Package-Abhängigkeiten im Xcode-Projekt (Python liest pbxproj). — `ios/Tests/check-deps.py` — Lieferkette — S — Cloud
878. Reproduzierbarkeit: Build-Einstellungen dokumentiert. — Doku — Lieferkette — S — Cloud
879. Sicherheitsrelevante Änderungen im Changelog markiert (`Security:`-Präfix). — `changes/README.md` — Prüfer — S — Cloud
880. Doku: Schwachstellen-Meldeweg (vorhanden SECURITY.md) – Reaktionszeiten nennen. — Doku — Einkauf — S — Cloud

## L. Change-Management, Freeze und Wartungsfenster

881. Freeze auf dem iPhone sichtbar und wirksam (Snapshot `freezeUntil`, Teamdatei `freeze`, MDM-Kalender). — `Freeze.swift` — gleiche Regel überall — M — Cloud
882. Reine Logik Freeze aus Teamdatei-Format der CLI (`lib/freeze.sh`) – gleiche Zeitfenster-Syntax. — `Freeze.swift` — Gleichstand — M — Cloud
883. Gemeinsame Freeze-Fixtures bash/Swift. — Tests — Gleichstand — S — Cloud
884. Deploy-Knopf im Freeze: gesperrt, Text „Freeze bis Mo 08:00 (Jahresende)“. — `ProjectDetail.swift` — klar — S — Mac
885. Freeze-Countdown im Widget. — `widgets/` — Planung — S — Mac
886. Freeze beginnt in 1 h → Mitteilung „noch eine Stunde zum Deployen“. — `NotePlan.swift` — Planung — S — Cloud
887. Freeze endet → Mitteilung mit Zahl wartender Projekte. — `NotePlan.swift` — Planung — S — Cloud
888. Wartungsfenster (Deploys nur Di/Do 10–12) aus Teamdatei `windows`. — `Freeze.swift`, `lib/team.sh` — kontrollierte Zeiten — M — Cloud
889. Nächstes Fenster anzeigen („nächstes Fenster Do 10:00“). — `Freeze.swift` — Planung — S — Cloud
890. Deploy außerhalb des Fensters nur Break-Glass. — `Freeze.swift` — Regel — S — Cloud
891. Kalender-Export der Fenster und Freezes (.ics). — `KeyCalendar.swift`-Logik — Team plant — S — Cloud
892. CLI `deploys freeze ics` (gleiche Ausgabe). — `lib/freeze.sh` — Gleichstand — S — Cloud
893. Feiertage je Land als Freeze-Vorlage (fest eingebaute Regeln für DE/AT/CH/US, berechnet, keine Datei aus dem Netz). — neu `Holidays.swift` + bash — weniger Pflege — M — Cloud
894. Reine Logik Osterdatum (Gauß) und abhängige Feiertage. — `Holidays.swift` — testbar — S — Cloud
895. bash-Version der Feiertagsberechnung (bash 3.2, awk). — `lib/freeze.sh` — Gleichstand — M — Cloud
896. Tests: Feiertage 2026–2030 DE gegen Tabelle. — Tests — korrekt — S — Cloud
897. Teamdatei `freeze: {holidays: "DE-BY"}` Bundesland-Kürzel. — Schema — regional — S — Cloud
898. Change-Kalender-Ansicht (Monat) mit Freezes, Fenstern, geplanten Deploys. — Insights Monatskalender erweitern — Planung — M — Mac
899. Geplante Deploys (vom Mac `deploy-at`) im Kalender. — Snapshot `nextScheduled` vorhanden – Liste statt eins. — S — Cloud
900. Snapshot `scheduled: [NextRun]` (optional). — `shared/DeploySnapshot.swift` — vollständig — S — Cloud
901. Geplanten Deploy vom Handy abbrechen (Mac führt aus; Handy schreibt Abbruchwunsch über Kopplung?) ⏭ keine Rückleitung zum Mac ohne Server. — — — — —
902. Change-Risiko-Klasse je Deploy (Standard/Normal/Notfall nach ITIL) aus Risiko-Hinweisen. — neu `ChangeClass.swift` — ITIL-Sprache — S — Cloud
903. Reine Logik: Migration oder > 50 Dateien → Normal; Hotfix-Label → Notfall; sonst Standard. — `ChangeClass.swift` — testbar — S — Cloud
904. Teamdatei `changeClasses` mit eigenen Schwellen. — Schema — anpassbar — S — Cloud
905. Normale Changes brauchen Freigabe, Standard-Changes nicht (`approvalsByClass`). — Schema, `Approvals.swift`, `lib/team.sh` — ITIL-konform — M — Cloud
906. Change-Klasse im Audit-Log und Journal. — `AuditLog.swift`, `lib/team.sh` — Nachweis — S — Cloud
907. CAB-Liste: wöchentliche Liste der Normal-Changes zum Teilen (Markdown). — neu `CabList.swift` + CLI `deploys cab` — Change Advisory Board — M — Cloud
908. CLI `deploys cab --week` mit wartenden Normal-Changes, Risiko, Freigabestand. — neu `lib/x-cab.sh` — Meeting-Vorbereitung — M — Cloud
909. Tests für `cab`. — `tests/` — Absicherung — S — Cloud
910. Rückfallplan-Pflicht (Teamdatei `requireRollbackPlan`): Rollback-Ziel muss existieren (vorheriger erfolgreicher Deploy). — `Approvals.swift`, `lib/team.sh` — Sicherheit — S — Cloud
911. Reine Logik Rollback-Ziel vorhanden und jünger als N Tage. — `HistoryInsight.swift` — testbar — S — Cloud
912. Post-Deploy-Prüfung Pflicht (`requireVerify`): nach Deploy „Prüfung bestätigt“-Knopf. — `ProjectDetail.swift` — Abschluss des Changes — S — Mac
913. Erinnerung „Deploy nicht bestätigt“ nach 30 min. — `NotePlan.swift` — Prozess — S — Cloud
914. Bestätigung ins Audit-Log. — `AuditLog.swift` — Nachweis — S — Cloud
915. CLI `deploys verify` (vorhanden) schreibt Bestätigung ins Journal – Gleichstand dokumentieren. — Doku — Konsistenz — S — Cloud
916. Freeze-Ausnahme je Projekt (`freezeExempt: true` für Doku-Seiten). — Schema — sinnvoll — S — Cloud
917. Freeze nur für Produktion, Previews frei (dokumentiert, getestet). — Tests — korrekt — S — Cloud
918. Freeze-Grund anzeigen (Text aus Teamdatei). — `Freeze.swift` — Verständnis — S — Cloud
919. Freeze-Quelle anzeigen (MDM, Team, Mac). — `Freeze.swift` — Verständnis — S — Cloud
920. Zeitzonen-Handling: Freeze in Teamzeit, Anzeige in Gerätezeit mit Hinweis bei Unterschied. — `Freeze.swift` — weltweite Teams — S — Cloud
921. Test: Freeze über Sommerzeitwechsel. — Tests — korrekt — S — Cloud
922. Release-Zug (Release Train): feste Termine, Projekte sammeln sich – Anzeige „nächster Zug Mi 14:00, 5 Projekte“. — neu `ReleaseTrain.swift` — planbare Releases — M — Cloud
923. CLI `deploys train` mit gleicher Logik. — neu `lib/x-train.sh` — Gleichstand — M — Cloud
924. Release-Zug startet nie selbst; zeigt nur, Knopf mit Face ID. — Regel — Sicherheit — S — Cloud
925. Teamdatei `train: {days: ["Wed"], time: "14:00"}`. — Schema — Konfiguration — S — Cloud
926. Change-Notiz automatisch (Commits, Risiko, Freigaben, Ticket) zum Teilen vor dem Deploy. — `Approvals.swift` + Notes — Kommunikation — S — Cloud
927. Change-Notiz-Vorlage per Teamdatei (`changeNoteTemplate` mit Platzhaltern). — Schema — Firmenformat — S — Cloud
928. Reine Logik Platzhalter-Ersetzung ({project}, {sha}, {ticket}, {approvers}) ohne Codeausführung. — neu `Template.swift` — sicher — S — Cloud
929. Test: unbekannter Platzhalter bleibt sichtbar, kein Absturz. — Tests — robust — S — Cloud
930. Kommunikation an Stakeholder: Text für Statusseite („Wartung 10–11 Uhr“) aus Fenster. — `Template.swift` — Kommunikation — S — Cloud
931. Change-Statistik: Anteil Notfall-Changes je Monat (Ziel < 10 %). — `InsightsLogic.swift` — Prozessreife — S — Cloud
932. Change-Fehlerquote (Change Failure Rate, DORA) je Klasse. — `InsightsLogic.swift` — DORA — S — Cloud
933. Änderungen an Produktions-Env-Variablen als eigener Change (Hinweis, wer, wann). — `EnvNames.swift` — Konfig-Changes sichtbar — S — Cloud
934. Domain-Änderungen als Change. — `ProviderAudit.swift` — sichtbar — S — Cloud
935. Auto-Deploy-Umschaltungen als Change (vom Guard). — Snapshot — sichtbar — S — Cloud
936. Change-Verlauf je Projekt vereint (Deploys, Env, Domains, Schalter). — neu `ChangeLog.swift` — ein Blick — M — Cloud
937. CLI `deploys changes <project>` vereint dieselben Quellen. — neu `lib/x-changes.sh` — Gleichstand — M — Cloud
938. Freeze-Verstöße als Mitteilung (Deploy während Freeze durch Dritte im Dashboard). — `NotePlan.swift` — Kontrolle — S — Cloud
939. Reine Logik: Deploy-Zeit ∈ Freeze und Quelle ≠ Break-Glass → Verstoß. — `Freeze.swift` — testbar — S — Cloud
940. Doku: Change-Management mit Deploy Center (Ablauf, Rollen, Belege). — `docs/CHANGE-MANAGEMENT.md` (neu, en/de) — Firmenprozess — M — Cloud

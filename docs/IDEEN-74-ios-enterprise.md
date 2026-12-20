# Ideen 74: iPhone/iPad-App für Unternehmen (Enterprise, Team, Sicherheit, Compliance)

Stand 19.12.2026, 1.530 Punkte. Bereich dieser Liste: Enterprise, Team, Admin, Sicherheit, Compliance, Audit, Rollen, mehrere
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

1. Mehrere Vercel-Teams je Schlüssel: Teamliste über `/v2/teams` lesen, alle Teams statt nur `vercelTeam` abfragen. — `ClientVercel.swift` — sieht alle Projekte eines Firmenkontos — M — Mac — ⏭ Mac: `Vercel.teamDetails`/`teamInfos` liest alle Teams mit Rolle und Plan (✅ Logik); den Abruf in `PhoneStore` auf alle Teams umzubauen braucht Xcode und ein Gerät
2. Reine Logik „Kontenliste“: Struktur `Account {provider, label, team, keyRef}` mit Codable und Grenzen (höchstens 20). — neu `ios/App/Accounts.swift` — Grundlage für mehrere Konten — S — Cloud — ✅ `Accounts.swift` (`Account`, `problems`)
3. Schlüsselname je Konto: `vercel.<id>` statt `vercel`, Migration des alten Eintrags (Tests mit Fake-Backend). — `Keychain.swift` — kein Datenverlust beim Umbau — M — Cloud — ✅ `Accounts.keyName`, `migrateLegacyKey` (Test mit Fake-Schlüsselbund)
4. Kontenumschalter oben in der Liste (Alle / Konto A / Konto B). — `ProjectList.swift` — Agenturen trennen Kunden — M — Mac — ⏭ Mac: SwiftUI-Umschalter, in der Cloud nicht baubar; Grundlage `Accounts`, `Accounts.inFocus`
5. Konto-Etikett frei wählbar („Kunde Nord“), mit Farbe. — `SettingsView.swift` — schnelle Unterscheidung — S — Mac — ⏭ Mac: SwiftUI-Einstellung; Farben mit Kontrastprüfung in `Accounts.palette`
6. Projektzeile zeigt das Konto-Etikett, wenn mehr als ein Konto da ist. — `ProjectRow.swift` — keine Verwechslung gleichnamiger Projekte — S — Mac — ⏭ Mac: SwiftUI-Zeile; Etikett über `Accounts.shown`
7. Projekt-ID schließt das Konto ein (`Vercel/<team>/<prj>`), damit Anheften und Stumm je Konto gelten. — `Project.swift` `id` — gleiche Namen in zwei Teams kollidieren nicht — S — Cloud — ⏭ der Schlüssel ist schon `Vercel/prj_…` bzw. `Render/srv-…`, die IDs der Anbieter sind über Teams hinweg eindeutig; Test A43 belegt es
8. Migration alter Pins/Stumm-Einträge auf die neue ID (eindeutig zuordenbar, sonst behalten). — `SettingsFile.swift` — Einstellungen bleiben — S — Cloud — ⏭ entfällt mit 7: Pins und Stumm sind schon an der eindeutigen Anbieter-ID
9. Render-Owner (Workspace) auswählbar: `/v1/owners` lesen, Filter je Owner. — `ClientRender.swift` — Firmen-Workspace getrennt vom privaten — M — Mac — ⏭ Mac: `Render.owners`/`ownerList` liest die Workspaces (✅ Logik); Auswahl und Filter sind SwiftUI
10. GitHub-Organisationen des Tokens auflisten (`/user/orgs`) und anzeigen, welche das Token sieht. — `ClientGitHub.swift` — erklärt fehlende Repos — S — Mac — ⏭ Mac: `GitHub.orgs` liest die Organisationen (✅ Logik, mit A11); die Anzeige ist SwiftUI
11. Reine Logik: welche Org fehlt für welches Repo (Repo-Besitzer ∉ sichtbare Orgs). — neu `AccountScope.swift` — klare Fehlermeldung statt leerer PR-Liste — S — Cloud — ✅ `AccountScope.missingOrgs`, `missingText`
12. Konto pausieren (nicht abfragen, Schlüssel bleibt). — `PhoneStore.swift` — Ruhe für Konten im Urlaub — S — Mac — ⏭ Mac: Schalter in `PhoneStore`; `Account.paused` und `Accounts.schedule` lassen pausierte Konten schon aus
13. Konto entfernen löscht genau dessen Schlüssel und Cache, sonst nichts. — `Keychain.swift`, `HistoryCache.swift` — sauberes Offboarding — S — Cloud — ✅ `Accounts.removal`
14. Reihenfolge der Konten (Ziehen), gemerkt. — `SettingsView.swift` — Hauptkonto zuerst — S — Mac — ⏭ Mac: Ziehen ist SwiftUI; die Reihenfolge ist die der Liste `[Account]`
15. Einstellungsdatei exportiert Kontenetiketten (nie Schlüssel). — `SettingsFile.swift` — Umzug aufs neue Gerät — S — Cloud — ✅ `Accounts.exportable` (Etiketten, keine Schlüssel)
16. Konten-Grenze: Hinweis, wenn zwei Schlüssel dasselbe Konto treffen (gleiche `whoami`). — `KeyHealth.swift` — keine doppelten Abrufe — S — Cloud — ✅ `Accounts.duplicates`
17. Je Konto eigener Rate-Limit-Zähler in „Limits und Schlüssel“. — `KeyHealthView.swift` — sieht, welches Konto drosselt — S — Mac — ⏭ Mac: Ansicht `KeyHealthView`; Zähler je Konto über `Accounts.healthLine`
18. Je Konto eigene Fehleranzeige in der Fußzeile („Konto B: Schlüssel abgelaufen“). — `ListExtras.swift` — Fehler nicht vermischt — S — Mac — ⏭ Mac: Fußzeile ist SwiftUI; Texte je Konto in `AccountScope.text`
19. Widgets filtern nach Konto (AppIntent-Parameter). — `widgets/FilteredWidget.swift` — Kunde A auf dem Home-Bildschirm — M — Mac — ⏭ Mac: AppIntent-Parameter im Widget braucht Xcode
20. DeploySnapshot bekommt optional `account` je Projekt (zuletzt, optional, alte Snapshots decodieren). — `shared/DeploySnapshot.swift` — Mac und iPhone sprechen dieselbe Sprache — S — Cloud — ✅ `DeploySnapshot.Project.account`
21. LinkedKeys vom Mac trägt mehrere Vercel-Teams (`vercelTeams: [String]?`, optional). — `shared/PhoneLink.swift` — Kopplung übernimmt alle Teams — S — Cloud — ✅ `LinkedKeys.vercelTeams`, `allVercelTeams`
22. QR-Kopplung mit mehreren Konten (Größe prüfen, sonst zwei Codes). — `ConnectMac.swift` — Agenturen koppeln in einem Schritt — M — Mac — ⏭ Mac: QR-Größe und Kamera brauchen ein Gerät; `LinkedKeys.vercelTeams` trägt die Teams (A21)
23. Siri: „Was wartet bei Kunde Nord?“ (Konto als Parameter). — `Intents.swift` — Sprachabfrage je Mandant — M — Mac — ⏭ Mac: Siri-Parameter braucht Xcode und ein Gerät
24. Spotlight-Einträge mit Konto-Etikett. — `Spotlight` in `PhoneStore` — findet das richtige Projekt — S — Mac — ⏭ Mac: Spotlight braucht CoreSpotlight auf dem Gerät
25. Fokus-Filter je Konto (Arbeit zeigt Firmenkonto, Privat das eigene). — `FocusFilter.swift` — Trennung Arbeit/Privat — M — Mac — ⏭ Mac: Fokus-Filter-Intent braucht Xcode; Logik `Accounts.inFocus` (A26)
26. Reine Logik Fokus-Filter → Kontenmenge. — `FocusFilter`-Logik auslagern — testbar — S — Cloud — ✅ `Accounts.inFocus`
27. Mitteilungen nennen das Konto, wenn mehr als eins. — `NotePlan.swift` — eindeutige Meldung — S — Cloud — ✅ `Accounts.notePrefix`
28. Morgenbericht je Konto gegliedert. — `MorningSummaryNote.swift` — Überblick je Kunde — S — Cloud — ✅ `Accounts.grouped`
29. Konto-Wechsel ohne Neuladen aller Konten (Cache je Konto). — `HistoryCache.swift` — schnell — M — Mac — ⏭ Mac: Cache je Konto in `PhoneStore`; Schlüssel `accountCache.<id>` ist in `Wipe` und `Accounts.removal` vorgesehen
30. Doku: „Mehrere Konten und Teams“ in `docs/IPHONE.md` (en/de). — Doku — klärt Grenzen — S — Cloud — ✅ `docs/IPHONE.md` „Accounts and teams“ (en/de)
31. Persönliches und Firmen-Konto getrennt sperren (Firmenkonto immer Face ID). — `LockGrace.swift` — strengere Regeln nur, wo nötig — M — Mac — ⏭ Mac: Sperre im App-Lebenszyklus; Regel `AccountLock` (A32)
32. Reine Logik: Sperr-Regel je Konto (strengste gewinnt bei „Alle“). — neu in `LockGrace.swift` — testbar — S — Cloud — ✅ `AccountLock.strictest` in `LockGrace.swift`
33. Team-Rolle je Vercel-Team anzeigen (OWNER/MEMBER/VIEWER aus `/v2/teams/<id>`). — `ClientVercel.swift` — weiß, ob Deploy überhaupt erlaubt ist — S — Mac — ⏭ Mac: `Vercel.TeamInfo.role` (✅ Logik); die Anzeige ist SwiftUI
34. Reine Logik: Vercel-Rolle → darf deployen? (VIEWER, BILLING nein). — neu `ProviderRole.swift` — Knopf ausblenden statt 403 — S — Cloud — ✅ `ProviderRole.swift`
35. Render-Rolle je Workspace (Admin/Developer/Viewer aus Owner-Mitgliedern, wenn lesbar). — `ClientRender.swift` — gleicher Nutzen — M — Mac — ⏭ die Render-API nennt die eigene Rolle im Workspace nicht verlässlich; `ProviderRole.renderMayDeploy` steht bereit, falls sie kommt
36. GitHub-Repo-Rechte (`permissions.push`) lesen, für PR-Aktionen. — `ClientGitHub.swift` — keine sinnlosen Knöpfe — S — Mac — ⏭ Mac: `GitHub.mayPush` (✅ Logik); Knöpfe ausblenden ist SwiftUI
37. Konten-Übersicht „Wer bin ich wo“ (Login, Team, Rolle je Anbieter) als Seite. — neu `AccountsView` — Selbstauskunft für Audits — M — Mac — ⏭ Mac: neue Seite in SwiftUI; Text `Accounts.whoAmI` (A38)
38. Text dieser Übersicht teilbar (ohne Schlüssel). — Logik in `Accounts.swift` — Nachweis an Admin — S — Cloud — ✅ `Accounts.whoAmI`
39. Warnung, wenn ein persönliches Token für ein Firmenteam genutzt wird (Token-Besitzer ≠ Team-Mitglied mit SSO). — `KeyHealth.swift` — Policy-Verstoß sichtbar — M — Mac — ⏭ Mac: SSO-Mitgliedschaft liest nur die Team-API mit Owner-Rechten; Hinweis über `AccountScope.vercel` (.sso)
40. Hobby-Konto erkannt (Vercel `plan`), Hinweis, dass Teamfunktionen fehlen. — `ClientVercel.swift` — erklärt fehlende Felder — S — Mac — ⏭ Mac: `Vercel.TeamInfo.hobby`, `hobbyNote` (✅ Logik); der Hinweis in der Ansicht ist SwiftUI
41. Konto-Gesundheit je Konto (Schlüsselalter, Limits, letzte Fehler) in einer Zeile. — `KeyHealth.swift` — Admin-Blick — S — Cloud — ✅ `Accounts.healthLine`
42. Demo-Modus mit drei Konten und gleichnamigen Projekten. — `DemoExtras.swift` — Screenshots und Tests der Trennung — S — Cloud — ✅ `DemoAccounts` in `DemoExtras.swift`
43. Test: zwei Teams, gleiches Projekt `shop`, Anheften nur eines. — `ios/Tests/list-tests.swift` — schützt vor ID-Kollision — S — Cloud — ✅ `ios/Tests/accounts-tests.swift`
44. Konto-Farbe mit Kontrastprüfung (Contrast.swift). — `Contrast.swift` — lesbar — S — Cloud — ✅ `Accounts.readable`, `palette`
45. Abruf-Reihenfolge: aktives Konto zuerst, andere danach. — `PhoneStore.swift` — schneller erster Blick — S — Mac — ⏭ Mac: Abruf in `PhoneStore`; Reihenfolge `Accounts.schedule` (A47)
46. Konto-Limit pro Abruflauf (höchstens N parallel), damit Rate-Limits nicht reißen. — `Clients.swift` — stabil bei 10 Konten — M — Mac — ⏭ Mac: Parallelität in `PhoneStore`; Runden `Accounts.schedule(parallel:)` (A47)
47. Reine Logik: Verteilung der Abrufe über Konten nach Restlimit. — neu — testbar — S — Cloud — ✅ `Accounts.schedule`
48. Firmen-Konto per MDM vorgegeben (Etikett, Team-ID), Nutzer tippt nur den Schlüssel. — siehe E — weniger Fehler bei der Einrichtung — M — Mac — ⏭ Mac: Einrichtung in SwiftUI; MDM-Schlüssel stehen in Abschnitt E
49. „Konto gehört der Firma“-Markierung: nicht exportierbar, nicht teilbar. — `SettingsFile.swift` — Datenabfluss verhindern — S — Cloud — ✅ `Account.company`, `Accounts.exportable`
50. Hinweis bei zwei Konten mit gleichem Etikett. — `Accounts.swift` — eindeutig — S — Cloud — ✅ `Accounts.problems`
51. Fehlende Team-ID bei Vercel-Team-Token erkennen (`403 team scope`) und Team-Auswahl anbieten. — `ClientVercel.swift` — Einrichtung ohne Rätsel — S — Mac — ✅ Team-Auswahl beim Schlüsseltest (`SettingsKeys.swift`, `Vercel.teams`), Ursache `AccountScope.vercel` (.team)
52. Reine Logik: Vercel-Fehlercodes `forbidden`, `team_unauthorized`, `sso_required` übersetzen. — `FailureHint.swift` — klare Ursache — S — Cloud — ✅ `AccountScope.vercel`, `text`
53. Render-Fehler `401`/`403` je Workspace unterscheiden. — `ClientRender.swift` — klare Ursache — S — Cloud — ✅ `AccountScope.render`
54. Liste „Projekte ohne Konto“ (Snapshot vom Mac, aber kein Schlüssel hier) mit Erklärung. — `PhoneStoreInfo.swift` — kein stilles Fehlen — S — Mac — ⏭ Mac: Liste in SwiftUI; `DeploySnapshot.Project.account` (A20) liefert die Daten
55. Konto-Wechsel per Kurzbefehl (App Intent „Konto anzeigen“). — `Intents.swift` — Automationen — S — Mac — ⏭ Mac: App Intent braucht Xcode
56. iPad: Konten als Abschnitte der Seitenleiste. — `ProjectList.swift` — Übersicht auf großem Schirm — M — Mac — ⏭ Mac: iPad-Seitenleiste ist SwiftUI
57. Bildschirmzeit/Arbeitszeit: Firmenkonto außerhalb der Arbeitszeit ausblenden (Einstellung). — `FocusFilter.swift` — Abschalten nach Feierabend — S — Mac — ⏭ Mac: Einstellung in SwiftUI; Zeitfenster `WorkHours` (A58)
58. Reine Logik Arbeitszeit-Fenster (über Mitternacht, Wochenende). — neu `WorkHours.swift` — testbar — S — Cloud — ✅ `WorkHours.swift`
59. Konto-Info im Diagnose-Text: Zahl der Konten je Anbieter, nie Namen. — `Diagnostics.swift` — Support ohne Daten — S — Cloud — ✅ `Accounts.diagnosis`
60. Abmelden aller Konten auf einmal („Gerät abgeben“) mit Face ID. — `SettingsView.swift` — Geräterückgabe — S — Mac — ⏭ Mac: Knopf mit Face ID in SwiftUI; Plan `Wipe.plan`, `Wipe.summary` (A61)
61. Reine Logik „Gerät abgeben“: Liste aller Schlüssel, Caches, Defaults, die gelöscht werden. — neu `Wipe.swift` — vollständig und testbar — S — Cloud — ✅ `Wipe.swift`
62. Prüfung, dass „Gerät abgeben“ alle bekannten UserDefaults-Schlüssel erfasst (Python liest Swift-Quelltext). — neu `ios/Tests/check-wipe.py` — nichts vergessen — S — Cloud — ✅ `ios/Tests/check-wipe.py` (in `ios/test.sh`)
63. Anzeige „Zuletzt benutzt“ je Konto. — `Accounts.swift` — ungenutzte Konten finden — S — Cloud — ✅ `Account.lastUsed`, `Accounts.lastUsedText`
64. Hinweis nach 60 Tagen ohne Nutzung: Konto entfernen? — `NotePlan.swift` — weniger herumliegende Schlüssel — S — Cloud — ✅ `Accounts.stale`, `staleNote`
65. GitHub Enterprise Server: eigener API-Host je Konto (nur per MDM freigegeben). — `ClientGitHub.swift`, `check-hosts.py` — Firmen mit GHES — L — Mac — ⏭ Mac, L: eigener API-Host im Client braucht Xcode und einen GHES-Testserver; Regel und Prüfung stehen (A66, A67)
66. Prüfung: GHES-Host nur aus verwalteter Konfiguration, nie aus Nutzereingabe. — `check-hosts.py` — keine Schlüssel an fremde Hosts — S — Cloud — ✅ `check-hosts.py`: `HostRule.validate` nur aus `ManagedConfig.swift`
67. Reine Logik: Host-Validierung (https, kein Port außer 443, keine IP, keine Benutzerinfo). — neu `HostRule.swift` — Schutz gegen Fehlkonfiguration — S — Cloud — ✅ `HostRule.swift`
68. Gleichzeitige Builds je Konto zählen (Vercel Concurrency) und anzeigen. — `ClientVercel.swift` — erklärt Warteschlange — M — Mac — ⏭ die Vercel-API nennt die gleichzeitigen Builds je Konto nicht; Schätzen aus Deploy-Listen wäre ungenau
69. Konto-Plan-Limits (Build-Minuten, Concurrency) anzeigen, soweit die API sie nennt. — `KeyHealth.swift` — Planung — M — Mac — ⏭ Plan-Limits (Build-Minuten, Concurrency) stehen in keiner öffentlichen API der Anbieter
70. Zwei Geräte, gleiche Konten: Hinweis, dass Pins nicht synchronisiert werden (Doku). — `docs/IPHONE.md` — Erwartung klar — S — Cloud — ✅ `docs/IPHONE.md`
71. Konten aus Einstellungsdatei-Import nie automatisch aktivieren, nur Etiketten. — `SettingsFile.apply` — kein Überraschungsabruf — S — Cloud — ✅ `Accounts.imported` (pausiert, ohne Schlüssel)
72. Zustand „Konto ohne Projekte“ mit Hinweis auf Rechte. — `ProjectList.swift` — kein leerer Bildschirm ohne Grund — S — Mac — ⏭ Mac: leerer Zustand ist SwiftUI; Ursache `AccountScope`
73. Kontoname im App-Umschalter-Schutzbild nicht zeigen. — `LockCover` — Datenschutz — S — Mac — ⏭ Mac: Schutzbild ist UIKit; es zeigt heute keine Namen (check-security.py)
74. Netlify/Fly-Konten nur lesend vorbereiten (Struktur, keine Hosts). — `Accounts.swift` — zukunftssicher — S — Cloud — ✅ `Accounts.later` (netlify, fly: nur lesen, kein Host)
75. Doku-Tabelle: welche Rolle welcher Anbieter für Lesen/Deployen braucht. — `docs/IPHONE.md` — Admin richtet minimal ein — S — Cloud — ✅ `docs/IPHONE.md` „Which role each host needs“
76. Kurzbefehl „Alle Konten prüfen“ (Schlüssel testen). — `Intents.swift` — Routine-Check — S — Mac — ⏭ Mac: App Intent braucht Xcode
77. Konten-Export als Liste für die IT (Anbieter, Etikett, Rolle, Alter; ohne Schlüssel). — `Accounts.swift` — Inventar — S — Cloud — ✅ `Accounts.inventory`
78. Konto-Etikett maskiert im Demo/Datenschutz-Modus. — `Accounts.swift` — Screenshots ohne Kundennamen — S — Cloud — ✅ `Accounts.shown(masked:)`
79. Abfrage nur der Projekte mit Zugriff (Vercel `projects?teamId`), nicht aller Teams, wenn MDM eingrenzt. — `ClientVercel.swift` — weniger Daten auf dem Gerät — M — Mac — ⏭ Mac: Abruf in `PhoneStore`; `ManagedConfig.vercelTeamIds` grenzt schon ein
80. Test: Kontenliste lehnt mehr als 20 Konten und leere Etiketten ab. — `ios/Tests` — Grenzen — S — Cloud — ✅ `ios/Tests/accounts-tests.swift`

## B. Rollen, Beobachter und Rechte auf dem iPhone

81. Beobachter-Modus auf dem iPhone: keine Deploy-, Rollback-, Abbruch-Knöpfe. — `SettingsView.swift`, `ProjectDetail.swift` — Leute, die nur schauen sollen — S — Mac — ⏭ Mac: Knöpfe ausblenden ist SwiftUI; das Gate `refusedByRole` in `PhoneStore` lehnt jeden Deploy, Rollback und Abbruch eines Beobachters schon ab
82. Reine Logik `Role {viewer, deployer, admin}` mit `may(_ action)`. — neu `ios/App/Roles.swift` — eine Stelle entscheidet — S — Cloud — ✅ `ios/App/Roles.swift` (`Roles.may`, `refusal`)
83. Aktionen-Liste als Enum (`deploy`, `rollback`, `cancel`, `promote`, `redeploy`, `bulkDeploy`, `exportData`). — `Roles.swift` — vollständig prüfbar — S — Cloud — ✅ `Roles.Action` (deploy, preview, rollback, cancel, promote, redeploy, bulkDeploy, exportData, changePolicy)
84. Test: Beobachter darf nichts davon, Deployer alles außer Policy ändern. — `ios/Tests` — Absicherung — S — Cloud — ✅ `ios/Tests/roles-tests.swift`
85. Beobachter-Schalter mit Face ID ausschalten, Einschalten ohne. — `SettingsView.swift` — wie beim Mac: Lockern braucht Bestätigung — S — Mac — ⏭ Mac: Schalter in SwiftUI; Regel `Roles.needsConfirmation` (lockern braucht Face ID)
86. Fußzeile „Beobachter“ wie auf dem Mac. — `ListExtras.swift` — sichtbarer Zustand — S — Mac — ⏭ Mac: Fußzeile ist SwiftUI; Text `Roles.header`
87. Beobachter aus `deploy-center.json` (`observers` enthält den GitHub-Login des Tokens). — neu `TeamFile.swift` — gleiche Regel wie CLI — M — Cloud — ✅ Beobachter-Regel in `TeamRules.isObserver`/`decide` (Bestand), Rolle über `Roles.fromTeam`
88. Reine Logik: `deploy-center.json` lesen (defaults, projects, observers, approvals, approvalsValidHours, freeze). — `TeamFile.swift` — iPhone kennt Teamregeln — M — Cloud — ✅ `TeamRules.parse` (Bestand), jetzt mit allen `iphone`-Feldern
89. Zusammenführung wie `lib/team.sh`: Plattform < Repo-Defaults < Projekt-Eintrag; lokal nur verschärfen. — `TeamFile.swift` — identisch zur CLI — M — Cloud — ✅ `TeamRules.rules(for:)` (Bestand); das iPhone hat keine lokale Teamdatei, verschärft wird über MDM und Rolle
90. Gemeinsame Test-Fixtures für CLI und iPhone (`tests/fixtures/team/*.json`, erwartete Ergebnisse). — `ios/Tests/fixtures` — beide Seiten gleich — S — Cloud — ✅ `ios/Tests/fixtures/team/*.json` (Bestand), `iphone-cases.json` um die neuen Felder ergänzt; CLI (`tests/ios-rule-tests.sh`) und Swift prüfen dieselben Fälle
91. Teamdatei über `api.github.com/repos/<r>/contents/deploy-center.json` laden (ETag, 10 min Cache). — `ClientGitHub.swift` — kein neuer Host — M — Mac — ⏭ Mac: Abruf in `PhoneStore` braucht Xcode; Cache `TeamFileCache` (B92) und Regeln `TeamRules` stehen
92. Teamdatei-Cache mit Ablauf und „veraltet“-Markierung. — `HistoryCache.swift` — offline sicher — S — Cloud — ✅ `TeamFileCache` in `EnvProtection.swift` (frisch 10 min, veraltet, nach 7 Tagen fail closed)
93. Teamdatei fehlerhaft → Deploy-Knopf gesperrt mit Erklärung (fail closed), Einstellung „lockern“ nur per MDM. — `TeamFile.swift` — kein stilles Umgehen — S — Cloud — ✅ `TeamRules.decide` (Code `file`, Bestand) und Test mit falschen Typen; lockern gibt es gar nicht
94. Anzeige der geltenden Teamregeln je Projekt im Detail („2 Freigaben nötig, Freeze Fr 14–Mo 8“). — `ProjectDetail.swift` — Transparenz — S — Mac — ⏭ Mac: Anzeige im Detail ist SwiftUI; Texte aus `TeamRules.says`, `Roles.header`
95. Quelle der Regel nennen (Repo-Datei, MDM, lokal). — `TeamFile.swift` — nachvollziehbar — S — Cloud — ✅ `Roles.Source`, `Effective.source`
96. Rolle aus MDM (`role=viewer`) gewinnt gegen lokale Einstellung. — `ManagedConfig.swift` (E) — zentral steuerbar — S — Cloud — ✅ `Roles.current`: MDM zuerst, bei gleicher Strenge genannt
97. Strengste Rolle gewinnt (MDM, Teamdatei, lokal). — `Roles.swift` — nur verschärfen — S — Cloud — ✅ `Roles.effective` (Schnittmenge der Rechte)
98. Siri und Kurzbefehle respektieren die Rolle (PrepareDeployIntent sagt „nur Beobachter“). — `Intents.swift` — keine Hintertür — S — Mac — ✅ jeder Kurzbefehl endet in `PhoneStore.deploy`, und dort fragt `refusedByRole` die Rolle; die Ablehnung nennt Rolle und Quelle
99. Mitteilungsaktion „Erneut deployen“ entfällt für Beobachter. — `NotePlan.swift` — keine Hintertür — S — Cloud — ✅ `Roles.noteActions`; die Mitteilungsaktion läuft zudem durch `refusedByRole`
100. Widget-Steuerelemente ohne Deploy-Aktion für Beobachter. — `widgets/WidgetControls.swift` — keine Hintertür — S — Mac — ✅ Widget-Steuerelemente öffnen nur die Frage der App, die durch `refusedByRole` geht; dazu `DeploySnapshot.role`/`widgetMayDeploy` (B159)
101. Deep-Link `deploycenter://deploy` prüft die Rolle (heute nur anzeigen; Regel festschreiben). — `DeployCenterApp.swift` — keine Hintertür — S — Mac — ✅ der Deep-Link zeigt nur an (check-security.py); jeder Deploy-Weg geht durch `refusedByRole` (`check-role-gates.py`)
102. Prüfung (Python): jede Stelle, die `deploy(`/`rollback(`/`cancelBuild(` aufruft, geht über `Roles.may`. — neu `ios/Tests/check-gates.py` — keine vergessene Stelle — M — Cloud — ✅ `ios/Tests/check-role-gates.py` (in `ios/test.sh`)
103. Rolle „Release-Manager“: darf Produktions-Deploys, andere nur Previews. — `Roles.swift` — feinere Trennung — S — Cloud — ✅ `Roles.Role.releaseManager`, `.developer` (nur Previews)
104. Projektbezogene Rollen (Deployer für `shop-*`, Beobachter sonst) mit Präfix-Muster wie `x-owners`. — `Roles.swift` — Team-Zuständigkeit — M — Cloud — ✅ `Roles.projectRole` (Muster wie `x-owners`)
105. Reine Logik Muster-Abgleich wie CLI: exakter Name > `platform:name` > längstes Präfix. — `Roles.swift` — gleiches Verhalten wie `owners` — S — Cloud — ✅ `Roles.projectRole` über `Owners.owner`: platform:name, Name, längstes Präfix; unbekannte Rolle = Beobachter
106. Besitzer (`owners.json` vom Mac) auf dem iPhone anzeigen. — Snapshot/Link — wer ist zuständig — S — Mac — ⏭ Mac: Anzeige ist SwiftUI; Feld `DeploySnapshot.Project.owner` (B107)
107. DeploySnapshot.Project bekommt optional `owner`. — `shared/DeploySnapshot.swift` — Weitergabe vom Mac — S — Cloud — ✅ `DeploySnapshot.Project.owner`
108. Filter `owner:team-web` in der Suche. — `ListQuery.swift` — eigene Projekte finden — S — Cloud — ✅ `ListSearch` `owner:` und `-owner:`
109. „Meine Projekte“ = Besitzer passt zum Login. — `ListQuery.swift` — Fokus — S — Cloud — ✅ `ListSearch` `owner:me`/`besitzer:ich`
110. Rolle in der Diagnose (nur Rollenname). — `Diagnostics.swift` — Support — S — Cloud — ✅ `Roles.diagnosis` (nur Rollen-Code und Quelle)
111. Rollenwechsel ins Audit-Log (D). — `AuditLog.swift` — nachvollziehbar — S — Cloud — ✅ `AuditLog.Event.roleChanged`, `Roles.auditDetail`; `deploys audit` liest es
112. Admin-PIN für Policy-Änderungen am Gerät (zusätzlich zu Face ID), optional per MDM. — `SettingsView.swift` — geteilte Geräte — M — Mac — ⏭ Mac: PIN-Eingabe ist SwiftUI; Logik `AdminPin` (B113, B114)
113. Reine Logik PIN-Prüfung mit Sperre nach 5 Fehlversuchen und wachsender Wartezeit. — neu `AdminPin.swift` — kein Durchprobieren — S — Cloud — ✅ `ios/App/AdminPin.swift` (5 Fehlversuche, 1/5/15/60 min)
114. PIN nur als gesalzener Hash im Schlüsselbund. — `Keychain.swift` — kein Klartext — S — Cloud — ✅ `AdminPin.stored`: gesalzener, gestreckter SHA-256, Eintrag `adminPin` (in `Wipe`)
115. Geteiltes Gerät (Bereitschafts-iPhone): Modus „Schicht“, Nutzer meldet sich mit eigenem Token an, Abmelden am Schichtende. — `Accounts.swift` — Bereitschaftsgeräte — L — Mac — ⏭ Mac, L: Schichtmodus mit An- und Abmelden braucht Xcode und ein Gerät; Schichtende `WorkHours` (B116)
116. Reine Logik Schichtende: automatische Abmeldung zu fester Zeit. — `WorkHours.swift` — kein vergessenes Abmelden — S — Cloud — ✅ `WorkHours.end`, `WorkHours.shiftOver`
117. Doku: Rollenmodell des iPhones und Verhältnis zu Anbieter-Rollen (Anbieter bleibt die echte Grenze). — `docs/IPHONE.md`, `docs/TEAM.md` — ehrliche Erwartung — S — Cloud — ✅ `docs/IPHONE.md` „Roles on the phone“ (en/de), `docs/TEAM.md`
118. Hinweis „Rolle hier ist keine Zugriffskontrolle; der Schlüssel kann mehr“ wie beim Mac. — `SettingsView.swift` — Ehrlichkeit — S — Mac — ⏭ Mac: Hinweis in den Einstellungen ist SwiftUI; Text `Roles.notAccessControl`, in der Doku schon
119. Empfehlung: Lese-Token für Beobachter (Vercel „read-only“ gibt es nicht → Hinweis auf Viewer-Rolle). — Doku — minimale Rechte — S — Cloud — ✅ `docs/IPHONE.md` (Viewer-Rolle, Vercel ohne Lese-Token)
120. Erkennen, dass der Schlüssel mehr darf als die Rolle braucht (Deployer-Token bei Beobachter). — `KeyHealth.swift` — Least Privilege — M — Mac — ⏭ Mac: Anzeige in „Limits und Schlüssel“; Rolle je Team aus `Vercel.teamDetails`, Hinweis `ProviderRole.excessHint`
121. Reine Logik: Rolle vs. Token-Rechte → Hinweis-Text. — `KeyHealth.swift` — testbar — S — Cloud — ✅ `ProviderRole.excessHint`
122. Teamdatei-Feld `iphone: {allowDeploy: false}` (neu, CLI ignoriert unbekannt). — `lib/team.sh` Doku, `TeamFile.swift` — Team sperrt Handy-Deploys — S — Cloud — ✅ Bestand (`iphone.allowDeploy`), jetzt mit `allowRollback`, `biometricsOnly`, `maxBulk`, `breakGlassPerDay`
123. CLI `deploys team show <project>` zeigt auch iPhone-Regeln. — `lib/team.sh` — eine Wahrheit — S — Cloud — ✅ `deploys team ask` (ein `team show` gibt es nicht) zeigt alle iPhone-Regeln, auch `--json`
124. Schema `docs/deploy-center.schema.json` um `iphone`-Block ergänzen. — Schema — Editor-Hilfe — S — Cloud — ✅ `docs/deploy-center.schema.json` `iphone` mit allen Feldern
125. Teamdatei-Feld `allowRollbackFromPhone`. — Schema, `TeamFile.swift` — Rollback als Notfallweg erlauben, Deploy nicht — S — Cloud — ✅ `iphone.allowRollback` (TeamRules, CLI, Schema, Fixture; Code `phone.rollback`)
126. Teamdatei-Feld `requireBiometricsOnly` (kein Gerätecode). — Schema — strengere Bestätigung — S — Cloud — ✅ `iphone.biometricsOnly` (TeamRules, CLI, Schema, Fixture)
127. Teamdatei-Feld `phoneMaxBulk` (höchstens N Projekte auf einmal). — Schema, `Roles.swift` — begrenzt Schaden — S — Cloud — ✅ `iphone.maxBulk` (TeamRules, CLI, Schema, Fixture)
128. Reine Logik Bulk-Grenze in `deployMany`. — `LiveDeploy.swift` → Logik — testbar — S — Cloud — ✅ `Roles.bulkLimit`, `Roles.refusal(.bulkDeploy)`; `PhoneStore.deployMany` fragt es
129. Teamdatei-Feld `phoneHours` (Deploys vom Handy nur in Arbeitszeit). — Schema, `WorkHours.swift` — nachts kein Daumen-Deploy — S — Cloud — ✅ Bestand (`iphone.hours`), Zeitfenster-Logik auch in `WorkHours`
130. Hinweis im Deploy-Dialog, welche Teamregel greift. — `Asks.swift` — keine Überraschung — S — Mac — ⏭ Mac: Hinweis im Deploy-Dialog (`Asks.swift`) ist SwiftUI; Gründe aus `TeamRules.decide`
131. Rolle „Notfall“: Rollback ja, Deploy nein. — `Roles.swift` — Bereitschaft — S — Cloud — ✅ `Roles.Role.emergency`
132. Break-Glass: Notfall-Deploy trotz Sperre mit Pflicht-Grund, ins Team-Journal und Audit-Log. — `Asks.swift`, `AuditLog.swift` — wie `--force` — M — Mac — ⏭ Mac: Dialog mit Pflichtgrund ist SwiftUI; Logik `BreakGlass`, Audit-Ereignis `deploy.breakglass`
133. Reine Logik Break-Glass-Grund (mind. 10 Zeichen, kein reiner Platzhalter wie „test“). — neu — sinnvolle Gründe — S — Cloud — ✅ `BreakGlass.problem`
134. Break-Glass erzeugt Ticket-Text zum Teilen (Commit, Grund, Zeit, wer). — Logik — Nachbereitung — S — Cloud — ✅ `BreakGlass.ticket`
135. Break-Glass nur n-mal pro Tag (Teamdatei). — Schema — kein Dauer-Umgehen — S — Cloud — ✅ `iphone.breakGlassPerDay`, `BreakGlass.allowed`/`usedToday`
136. CLI liest iPhone-Break-Glass aus Team-Journal-Exports (siehe D) in `deploys team journal`. — `lib/team.sh` — eine Liste — M — Cloud — ✅ `deploys audit list --action force` zeigt `deploy.breakglass` des iPhones neben den `--force`-Deploys
137. Rolle sichtbar im Kopf der Einstellungen („Rolle: Beobachter · aus MDM“). — `SettingsView.swift` — klar — S — Mac — ⏭ Mac: Kopf der Einstellungen ist SwiftUI; Text `Roles.header`
138. VoiceOver-Text für Rolle und Sperrgrund. — Views — barrierefrei — S — Mac — ⏭ Mac: VoiceOver-Labels sind SwiftUI; Text `Roles.spoken`
139. Leerer Zustand „Keine Projekte mit Deploy-Recht“ im Mehrfachauswahl-Modus. — `ListTools.swift` — klar — S — Mac — ⏭ Mac: leerer Zustand ist SwiftUI; Zählung `Roles.skippedText`
140. Mehrfachauswahl blendet Projekte ohne Recht aus und zählt sie. — `ListTools.swift` — keine halben Läufe — S — Cloud — ✅ `Roles.selectable` (zählt und begründet die ausgelassenen)
141. Reine Logik: Auswahl filtern nach `Roles.may` und Teamregeln, mit Begründung je Projekt. — `ListTools.swift` — testbar — S — Cloud — ✅ `Roles.selectable` mit Teamregel-Ablehnung je Projekt
142. Prüfung: kein neuer Deploy-Pfad ohne Test in `ios/Tests` (Python sucht Aufrufe). — `check-gates.py` — Regel erzwingen — S — Cloud — ✅ `check-role-gates.py`: jede Aktion, die `refusedByRole` nennt, braucht einen Test in `ios/Tests`
143. Doku-Abschnitt in `SECURITY-MODEL.md`: „iPhone und Teamregeln“. — Doku — Prüfer finden es — S — Cloud — ✅ `docs/SECURITY-MODEL.md` „The iPhone app and team rules“ (en/de)
144. GitHub-Environments lesen (`/repos/<r>/environments`): Required Reviewers anzeigen. — `ClientGitHub.swift` — GitHub-eigene Freigaben sichtbar — M — Mac — ⏭ Mac: Abruf in `ClientGitHub` und Anzeige; Deutung `EnvProtection.environment` (B145)
145. Reine Logik: Environment-Schutzregeln (reviewers, wait_timer, branch policy) → Text. — neu `EnvProtection.swift` — testbar — S — Cloud — ✅ `EnvProtection.environment`, `text`
146. Wartende GitHub-Deployments mit „Review pending“ als Zustand. — `ClientGitHub.swift` — sieht blockierte Deploys — M — Mac — ⏭ Mac: Abruf der Deployments und Zustand in der Liste; Deutung `EnvProtection.waitingForReview`
147. Vercel Deployment Protection (Passwort/SSO für Previews) anzeigen. — `ClientVercel.swift` — weiß, warum ein Preview-Link fragt — S — Mac — ⏭ Mac: Anzeige im Detail; Deutung `EnvProtection.vercel` (B148)
148. Reine Logik: Vercel `ssoProtection`/`passwordProtection` Felder deuten. — `ClientVercel.swift` Logik — testbar — S — Cloud — ✅ `EnvProtection.vercel`
149. Hinweis „Preview öffentlich“ als Risiko, wenn keine Protection. — `RiskHint` — Datenschutz — S — Cloud — ✅ `EnvProtection.previewRisk`
150. Render-Service „suspended“ vs. „no permission“ unterscheiden. — `ClientRender.swift` — klare Ursache — S — Cloud — ✅ `AccountScope.render` (`.suspended` gegen `.role`/`.workspace`)
151. Teamdatei-Validierung in der App mit Zeilenhinweis (welches Feld falsch). — `TeamFile.swift` — schnell behoben — S — Cloud — ✅ Bestand: Probleme nennen den Feldpfad (`projects.shop.iphone.maxBulk: …`), mit Test
152. CLI `deploys team lint` prüft auch die iPhone-Felder. — `lib/team.sh` — gleiche Prüfung — S — Cloud — ✅ `deploys team validate` (ein `team lint` gibt es nicht) prüft alle `iphone`-Felder; Test in `tests/team-tests.sh`
153. Teamdatei-Signatur: optional nur Dateien vom Default-Branch mit geschütztem Branch akzeptieren (Branch-Protection lesen). — `TeamFile.swift` — keine Regeln aus Feature-Branches — M — Mac — ⏭ Mac: Branch-Schutz lesen braucht `PhoneStore`; Regel `EnvProtection.fileTrusted` (B154)
154. Reine Logik: Branch-Schutz-Antwort deuten (required reviews ≥1). — neu — testbar — S — Cloud — ✅ `EnvProtection.requiredReviews`, `fileTrusted`
155. Warnung, wenn Teamdatei kürzlich geändert (letzte 24 h) und von wem. — `ClientGitHub.swift` — Manipulation sichtbar — S — Mac — ⏭ Mac: Abruf in `ClientGitHub`; Text `EnvProtection.recentChange`
156. Doku: Beispiel `deploy-center.json` mit iPhone-Block (erfundene Namen). — `docs/TEAM.md` — kopierbar — S — Cloud — ✅ `docs/TEAM.md` Beispiel mit `iphone`-Block (en/de)
157. Test-Fixture: Teamdatei mit unbekannten Feldern bleibt gültig. — `ios/Tests` — vorwärtskompatibel — S — Cloud — ✅ `roles-tests.swift`
158. Test-Fixture: Teamdatei mit falschen Typen → fail closed. — `ios/Tests` — sicher — S — Cloud — ✅ `roles-tests.swift` (fail closed)
159. Rolle im Widget-Snapshot (Widget zeigt Schloss statt Deploy-Knopf). — `shared/DeploySnapshot.swift` — konsistent — S — Cloud — ✅ `DeploySnapshot.role`, `widgetMayDeploy`
160. Kurzer Hilfe-Text je Rolle (was darf ich, wer gibt mehr Rechte). — `Roles.swift` (Texte) — Selbsthilfe — S — Cloud — ✅ `Roles.Role.help`

## C. Freigaben und Vier-Augen-Prinzip auf dem iPhone

Stand: ✅ heißt hier „Logik gebaut und getestet“ (CLI wirkt). In der iPhone-App wendet der Deploy-Knopf die Freigaben noch nicht an (161); das Einbinden in die Ansichten ist Mac-Arbeit.

161. Vor jedem Produktions-Deploy vom iPhone dieselbe Freigabeprüfung wie `deploys deploy` (approvals). — neu `Approvals.swift` — schließt die größte Lücke — L — Cloud — ⏭ Mac: die Prüfung ist fertig und getestet (`TeamRules.decide`, `ApprovalLock`, `ApprovalRules`), aber `PhoneStore.deploy` ruft sie noch nicht auf; das Einbinden braucht Xcode und ein Gerät. Bis dahin: `allowDeployFromPhone: false` (MDM), siehe `docs/COMPLIANCE.md`
162. Reine Logik: Freigaben zählen aus PR-Reviews (neueste je Person, APPROVED, nicht der Deployer). — `Approvals.swift` — gleiche Regel wie CLI — M — Cloud — ✅ `TeamRules.fromReviews`
163. Reine Logik: Label `deploy-approved-by:<login>` zählt nur, wenn `<login>` es selbst gesetzt hat (Issue-Events). — `Approvals.swift` — fälschungssicher wie CLI — M — Cloud — ✅ `TeamRules.fromLabels` (nur selbst gesetzte Labels)
164. Reine Logik: `approvalsValidHours` (abgelaufene nennen, nicht zählen). — `Approvals.swift` — gleiche Regel — S — Cloud — ✅ `TeamRules` mit `approvalsValidHours`
165. Commit festnageln: geprüfter SHA ist der deployte (Vercel `gitSource.sha`, Render `commitId`). — `LiveDeploy.swift` — kein Wettlauf mit neuem Push — M — Mac — ⏭ Mac: der Abgleich des geprüften SHA mit dem gestarteten Deploy gehört in `LiveDeploy`/`PhoneStore` (Xcode, Gerät); die CLI nagelt den SHA schon fest
166. Gemeinsame Fixtures mit `tests/team-tests.sh` (Reviews, Events, erwartete Zählung). — `ios/Tests/fixtures/approvals` — CLI und iPhone gleich — M — Cloud — ✅ `TeamRules.reviews(fromGitHub:)` liest dieselben Fixtures wie `tests/team-tests.sh` (`ios/Tests/approval-rules-tests.swift`)
167. Ablehnungs-Text wie CLI: „Gefunden: keine. Eigene zählen nicht. Möglich: Review auf PR #42 …“. — `Approvals.swift` — gleiche Sprache — S — Cloud — ✅ `ApprovalLock`, gleiche Schlüsselphrasen geprüft von `scripts/check-approval-texts.py`
168. Knopf „Freigabe anfragen“ öffnet den PR in GitHub (kein Schreiben aus der App). — `ProjectDetail.swift` — schneller Weg — S — Mac — ⏭ Mac: Knopf in SwiftUI; den Text und die Seite liefert `Approvals.AskShare` (✅ Logik)
169. Freigabe-Status je Projekt in der Zeile (Schloss mit 1/2). — `ProjectRow.swift` — sieht, was bereit ist — S — Mac — ⏭ Mac: SwiftUI-Zeile; Grundlage `ApprovalLock`
170. Filter `is:approved`, `is:needs-approval`. — `ListQuery.swift` — Freigaben abarbeiten — S — Cloud — ✅ `ListQuery` (`is:approved`, `is:needs-approval`)
171. Mitteilung „Freigabe erteilt, bereit zum Deploy“ (Hintergrundabruf). — `NotePlan.swift` — kein Nachschauen — S — Cloud — ✅ Logik `Approvals.becameReady` (einmal, nicht beim ersten Lesen)
172. Mitteilung „Deine Freigabe wird gebraucht“ (Login ist angefragter Reviewer). — `ClientGitHub.swift` `requested_reviewers` — schnellere Freigaben — M — Mac — ⏭ Mac: Abruf und Mitteilung brauchen das Gerät; die Auswahl ist `Approvals.waitingForMe` (174, ✅)
173. Liste „Wartet auf meine Freigabe“ als eigene Ansicht. — neu `ApprovalsView` — Freigeber-Arbeitsplatz — M — Mac — ⏭ Mac: eigene SwiftUI-Ansicht; Logik `Approvals.waitingForMe`
174. Reine Logik: welche PRs warten auf mich (requested_reviewers enthält Login oder Team des Logins). — `Approvals.swift` — testbar — S — Cloud — ✅ `Approvals.waitingForMe` (Login oder Team)
175. Freigeben aus der App: PR-Review „APPROVE“ schreiben (nur mit ausdrücklichem Tipp + Face ID, Token braucht Schreibrecht). — `ClientGitHub.swift` — Freigabe unterwegs — M — Mac — ⏭ Mac: Schreiben mit Face ID braucht ein Gerät; bis dahin freigeben in GitHub (Doku, 176)
176. Hinweis: das iPhone-Token liest nur; Freigeben braucht ein eigenes Token mit `pull_requests:write`. — Doku, `SettingsView.swift` — Rechte getrennt — S — Cloud — ✅ `docs/TEAM.md` „Approving from the iPhone“ (en/de)
177. Freigabe nur mit gesehenem Diff-Überblick (Dateizahl, Risiko) vor dem Knopf. — `Asks.swift` — kein Blind-Approve — S — Mac — ⏭ Mac: SwiftUI vor dem Knopf; Dateizahl und Risiko liefern `ChangeClass`/`Asks`
178. Selbstfreigabe ausgeschlossen (Autor des PR = Login → Knopf aus). — `Approvals.swift` — Vier-Augen — S — Cloud — ✅ `Approvals.canApprove`
179. Freigabe-Kommentar Pflichtfeld (Teamdatei `approvalComment: true`). — Schema — Begründung für Audit — S — Cloud — ✅ `approvalComment` (Schema, `lib/team.sh`, `TeamRules`)
180. Ablauf der Freigabe im Detail („gilt noch 5 h“). — `ProjectDetail.swift` — Timing — S — Mac — ⏭ Mac: Anzeige im Detail; die Restzeit rechnet `Approvals.remaining` (181, ✅)
181. Reine Logik Restzeit einer Freigabe. — `Approvals.swift` — testbar — S — Cloud — ✅ `Approvals.remaining`/`remainingText`
182. Freigabe ungültig, wenn nach ihr neue Commits kamen (Teamdatei `dismissStale: true`). — `Approvals.swift` — kein Nachschieben — M — Cloud — ✅ `dismissStale` in `TeamRules`
183. CLI bekommt dasselbe `dismissStale`. — `lib/team.sh` — Gleichstand — M — Cloud — ✅ `dismissStale` in `lib/team.sh`
184. Freigabe-Pflicht nach Risiko: Migrationen brauchen 2, sonst 1 (`approvalsByRisk`). — Schema, `Approvals.swift`, `lib/team.sh` — Aufwand angemessen — M — Cloud — ✅ als `sensitivePaths` (Pfad-Muster → mehr Freigaben) in `lib/teampolicy.sh` und `TeamPolicy.swift`
185. Freigabe von CODEOWNERS: nur Besitzer der geänderten Pfade zählen (`requireCodeOwner`). — `Approvals.swift`, `lib/team.sh` — fachlich richtige Freigabe — L — Cloud — ✅ CLI `requireCodeOwner` (`team_codeowner_only`, Ablehnung nennt Nicht-Besitzer), iPhone `TeamPolicy.codeOwnerCheck`
186. Reine Logik CODEOWNERS-Muster-Abgleich (gitignore-artig, letzte Regel gewinnt). — neu `CodeOwners.swift` + bash — testbar — M — Cloud — ✅ CLI `TEAM_CODEOWNERS_JQ` und Swift `TeamPolicy.owners`: letzte passende Zeile gewinnt (Tests)
187. Freigabe durch Team (`@org/team`) zählt über Team-Mitgliedschaft (API `teams/<t>/memberships/<u>`). — `Approvals.swift` — Teams statt Personen — M — Mac — ✅ CLI über `orgs/<o>/teams/<t>/memberships/<u>` (requireCodeOwner, approvalsFromGroups); auf dem iPhone ⏭ Mac: Abruf je Person braucht das Gerät
188. Freigabe-Fenster: Deploy innerhalb X Minuten nach Freigabe, sonst neu fragen. — Schema — frische Freigabe — S — Cloud — ⏭ `approvalsValidHours` deckt das ab (Stunden); ein Minutenfenster schützt nicht mehr, sondern lässt nur Deploys öfter scheitern
189. Zwei Freigaben aus verschiedenen Teams (`approvalsFromTeams: 2`). — Schema — Trennung Dev/Ops — M — Cloud — ✅ als `approvalsFromGroups` (CLI und `TeamRules`)
190. Freigabe-Status im Widget (Zahl „2 bereit“). — `widgets/` — Überblick — S — Mac — ⏭ Mac: Widget-Ansicht; Zahl aus dem Snapshot
191. Live Activity „wartet auf Freigabe“ nach Anfrage. — `ios/Common/DeployActivity.swift` — Fortschritt sichtbar — M — Mac — ⏭ Mac: Live Activity braucht Xcode und Gerät
192. Freigabe-Anfrage teilen (Text wie `deploys team ask`), ohne Schlüssel. — `Approvals.swift` — Chat-Weg — S — Cloud — ✅ `Approvals.AskShare`
193. Prüfen, dass der Freigabe-Text keine Geheimnisse enthält (LogMask). — `LogMask.swift` — Sicherheit — S — Cloud — ✅ `Approvals.AskShare` prüft mit `LogMask`
194. Freigabe vom Mac gespiegelt: Snapshot trägt `approvals: have/need`. — `shared/DeploySnapshot.swift` — kein doppelter Abruf — S — Cloud — ⏭ Mac: den Snapshot schreibt die Mac-App; das iPhone liest die Freigaben selbst (`TeamRules`)
195. Doku `docs/TEAM.md`: „Freigaben auf dem iPhone“. — Doku — klar — S — Cloud — ✅ `docs/TEAM.md` „Approving from the iPhone“ (en/de)
196. Freigaben im Audit-Log (wer, wann, welcher SHA, Quelle). — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditLog.approvalSeen` (Ereignis `approval.seen`: wer, wie, wann, SHA)
197. Freigabe-Statistik: mittlere Wartezeit bis Freigabe je Projekt. — `InsightsLogic.swift` — Engpass sehen — S — Cloud — ✅ `ApprovalStats`
198. Freigabe-Statistik: wer gibt am meisten frei (nur Zahlen, Namen nur auf Wunsch). — `InsightsLogic.swift` — Last verteilen — S — Cloud — ✅ `ApprovalStats` (Namen nur auf Wunsch)
199. Hinweis „Freigeber im Urlaub“ — nicht machbar ohne Kalender; ⏭ später über Mac. — — — — Mac
200. Freigabe-Erinnerung nach 4 h ohne Reaktion (lokal). — `NotePlan.swift` — nichts bleibt liegen — S — Cloud — ✅ Logik `Approvals.reminder` (nach 4 h, aus Ruhezeiten geschoben)
201. Eskalation: nach 8 h zweiter Freigeber vorgeschlagen (aus CODEOWNERS). — `Approvals.swift` — Fluss — M — Cloud — ✅ `TeamPolicy.escalation` (nach 8 h, CODEOWNERS, Personen zuerst)
202. Abgelehnte Reviews (CHANGES_REQUESTED) sperren den Deploy-Knopf mit Hinweis. — `Approvals.swift` — kein Übergehen — S — Cloud — ✅ `ApprovalLock` (CHANGES_REQUESTED)
203. Gleiche Regel in CLI: CHANGES_REQUESTED eines Besitzers blockiert (optional `blockOnChangesRequested`). — `lib/team.sh` — Gleichstand — M — Cloud — ✅ `blockOnChangesRequested`
204. Prüfstatus (Checks) grün als Teil der Freigabe (`requireChecks: true`). — `Approvals.swift`, `lib/team.sh` — kein roter Deploy — M — Cloud — ✅ als `requireGreenMain` (CLI und `TeamPolicy.swift`)
205. Reine Logik Check-Runs → grün/rot/ausstehend (neutral, skipped zählen grün). — vorhanden `OpenPull.Checks`; Regel teilen — S — Cloud — ✅ `OpenPull.Checks` und `TeamPolicy` (neutral/skipped grün)
206. Freigabe vor Rollback optional (`approvalsForRollback: 0` Standard). — Schema — Notfall schnell, aber steuerbar — S — Cloud — ✅ als `rollbackPolicy.approvals` (Standard 0, `Policy.swift`, `docs/POLICY.md`)
207. Freigabe für Abbruch nie nötig (Dokumentieren). — Doku — Notfall — S — Cloud — ✅ `docs/TEAM.md`: Abbrechen braucht nie eine Freigabe
208. Freigabe-Prüfung offline: „Freigabe nicht prüfbar, offline“ → Deploy gesperrt. — `Approvals.swift` — fail closed — S — Cloud — ✅ `ApprovalLock` (offline → gesperrt)
209. Zeitstempel der Prüfung im Deploy-Dialog. — `Asks.swift` — frisch — S — Mac — ⏭ Mac: Zeile im SwiftUI-Dialog
210. Unterschiedliche Regeln Preview/Produktion (Previews frei). — `Approvals.swift` — wie CLI — S — Cloud — ✅ `TeamRules` (Previews frei)
211. Render: welche Umgebung ist „Produktion“ (Teamdatei `production: true` je Service). — Schema — Render kennt kein Prod-Flag — S — Cloud — ✅ Schema, CLI und `TeamPolicy.readExtras`: `production` je Projekt
212. Hinweis, wenn Teamdatei Freigaben fordert, aber kein GitHub-Token da ist. — `Approvals.swift` — klar statt still — S — Cloud — ✅ `ApprovalLock`
213. Freigabe-Prüfung zeigt Quelle jeder Freigabe (Review/Label, Zeit). — `Approvals.swift` — Nachvollziehbar — S — Cloud — ✅ `ApprovalLock.sourceLine`
214. Prüfung (Python): Texte der Freigabe-Meldungen in CLI und App gleich (Schlüsselphrasen). — neu `scripts/check-approval-texts.py` — kein Auseinanderlaufen — S — Cloud — ✅ `scripts/check-approval-texts.py`
215. Freigabe für Gruppen-Deploys je Mitglied. — `LiveDeploy.swift` — wie CLI — S — Cloud — ✅ `Approvals.group` (gesperrte zuerst, nichts halb)
216. Freigabe für „Alle wartenden live stellen“: Liste der gesperrten am Anfang. — `Asks.swift` — keine halben Läufe — S — Mac — ⏭ Mac: SwiftUI-Dialog
217. Teamdatei-Feld `phoneApprovals` (strenger fürs Handy). — Schema — Handy nur mit mehr Freigaben — S — Cloud — ✅ als `iphone.approvals` (`TeamRules`)
218. Freigabe per Mac-Brücke: Mac prüft, iPhone zeigt Ergebnis (wenn Mac online). — `PhoneLink` — weniger API-Last — L — Mac — ⏭ Mac: PhoneLink braucht beide Geräte
219. Verweis „Warum gesperrt?“ öffnet Erklärseite mit Regel und Datei. — `ProjectDetail.swift` — Selbsthilfe — S — Mac — ⏭ Mac: SwiftUI-Erklärseite
220. Freigabe-Prüfung zählt Bots nicht (`[bot]`-Logins). — `Approvals.swift`, `lib/team.sh` — keine Bot-Freigaben — S — Cloud — ✅ Bots zählen nicht (CLI und `TeamRules`)
221. Freigaben nur von Org-Mitgliedern (`author_association` MEMBER/OWNER). — `Approvals.swift`, `lib/team.sh` — keine Fremden — S — Cloud — ✅ `membersOnly`
222. Test: Review eines Externen (CONTRIBUTOR) zählt nicht, wenn `membersOnly`. — Tests — Absicherung — S — Cloud — ✅ Test in `tests/team-tests.sh` und `ios/Tests`
223. Test: Label von Dritten mit fremdem Namen zählt nicht. — Tests — Fälschung — S — Cloud — ✅ Test `cccc333` in `tests/team-tests.sh` (Label für einen anderen zählt nicht)
224. Test: gleiche Person mit zwei Reviews zählt einmal. — Tests — korrekt — S — Cloud — ✅ Test
225. Test: APPROVED danach DISMISSED zählt nicht. — Tests — korrekt — S — Cloud — ✅ Test
226. Test: Freigabe vor `approvalsValidHours` abgelaufen. — Tests — korrekt — S — Cloud — ✅ Test (`approvalsValidHours`, tests/team-tests.sh)
227. Test: Commit nicht im PR (Force-Push) → Freigabe zählt nicht. — Tests — korrekt — S — Cloud — ✅ Test
228. Freigabe-Verlauf je Projekt (letzte 10 Deploys mit Freigebern). — `DeployHistory.swift` — Audit-Sicht — S — Mac — ⏭ Mac: SwiftUI-Verlauf; Zahlen aus `ApprovalStats`
229. CSV-Export des Freigabe-Verlaufs. — Logik — Prüfer — S — Cloud — ✅ `ApprovalStats.csv` und `deploys audit approvals --csv`
230. Doku SOC2 CC8.1: wie die Freigaben die Anforderung abdecken. — `docs/COMPLIANCE.md` (neu) — Audit-Vorbereitung — S — Cloud — ✅ `docs/COMPLIANCE.md` „Approvals and SOC 2 CC8.1“ (en/de)
231. Freigaben der GitHub-Environments zusätzlich respektieren (wenn Environment `production` Reviewer hat, App sagt „Freigabe in GitHub nötig“). — `EnvProtection.swift` — eine Wahrheit — M — Cloud — ✅ `EnvProtection` (Reviewer der GitHub-Environments, „waiting“)
232. Vercel „Promote to Production“ als eigene Aktion mit Freigabeprüfung. — `ClientVercel.swift` — Staged-Promote-Flows — M — Mac — ⏭ Mac: Aktion gegen Vercel mit Gerät
233. Reine Logik: Promote-Ziel = Preview-Deploy des freigegebenen SHA. — `Approvals.swift` — kein falscher Stand — S — Cloud — ✅ `Approvals.promoteTarget`
234. Deploy-Dialog zeigt „freigegeben von A, B“. — `Asks.swift` — Vertrauen — S — Mac — ⏭ Mac: SwiftUI-Dialog; Namen aus `ApprovalLock`
235. Freigabe bei Hotfix-Label verkürzt (`hotfixApprovals: 1`). — Schema — schnell im Notfall — S — Cloud — ✅ CLI `hotfixApprovals` (Label hotfix/emergency, nur weniger, Journal `hotfix`) und `TeamPolicy.hotfixNeed`
236. Freigabe-Regel pro Wochentag (Freitag 2). — Schema — Risiko am Wochenende — S — Cloud — ✅ `approvalsByDay`
237. Reine Logik Regel-Auswahl nach Zeit (Zeitzone der Teamdatei). — `Approvals.swift` — testbar — S — Cloud — ✅ `TeamRules` nach Zeitzone
238. Zeitzone der Teamdatei (`timeZone`), Standard UTC. — Schema, `lib/team.sh` — weltweite Teams — S — Cloud — ✅ `approvalsByDay.tz`
239. Freigabe-Prüfung misst ihre API-Kosten (Aufrufe) und cached 2 min. — `Approvals.swift` — Rate-Limit schonen — S — Cloud — ✅ `Approvals.CheckCache` (2 min, zählt Aufrufe)
240. Hinweis bei Rate-Limit während Prüfung: gesperrt, nicht freigegeben. — `Approvals.swift` — fail closed — S — Cloud — ✅ `ApprovalLock` (Rate-Limit → gesperrt)
241. Siri „Ist shop freigegeben?“ — `Intents.swift` — Sprachabfrage — S — Mac — ⏭ Mac: App Intents brauchen Xcode
242. Kurzbefehl-Aktion „Freigabe-Status“ für Automationen. — `Intents.swift` — Integration — S — Mac — ⏭ Mac: App Intents brauchen Xcode
243. Freigabe-Badge in Spotlight-Eintrag. — Spotlight — schnell sichtbar — S — Mac — ⏭ Mac: Spotlight braucht Gerät
244. iPad: Freigabe-Ansicht in zweiter Spalte neben Diff. — Views — Freigeber arbeiten am iPad — M — Mac — ⏭ Mac: iPad-Layout
245. Freigabe-Ablehnung schreiben (REQUEST_CHANGES) mit Pflichttext. — `ClientGitHub.swift` — vollständiger Ablauf — M — Mac — ⏭ Mac: Schreiben mit Face ID braucht Gerät
246. Freigabe-Text-Vorlagen („LGTM, Migration geprüft“). — Settings — schneller — S — Mac — ⏭ Mac: Einstellungs-UI
247. Freigabe nie über Mitteilungsaktion ohne App-Öffnung (Face ID in App). — `NotePlan.swift` — Sicherheit — S — Cloud — ✅ `ios/Tests/check-security.py`: Mitteilungsaktionen für Deploy/Rollback/Freigabe brauchen `.foreground` und `.authenticationRequired`
248. Freigabe-Prüfung als Teil der Diagnose (welche Regel, Ergebnis, ohne Namen). — `Diagnostics.swift` — Support — S — Cloud — ✅ `Approvals.diagnosticsLine` und `Diagnostics.Facts.approvals` (ohne Namen)
249. CLI `deploys team ask --json` Feld `phone` (ob Handy deployen darf). — `lib/team.sh` — Gleichstand — S — Cloud — ✅ `deploys team ask --json` Feld `phone`
250. Doku: Ablaufdiagramm Freigabe → Deploy (Mermaid-frei, Text). — `docs/TEAM.md` — Verständnis — S — Cloud — ✅ `docs/TEAM.md` Ablauf in Text

## D. Audit-Log auf dem Gerät

Stand: ✅ heißt hier „Eintrag und Logik gebaut und getestet“. Die App schreibt bisher nur Vorfälle und die Rotation; welche Ereignisse schon geschrieben werden, sagt die Spalte „Written now“ in `docs/AUDIT.md`. Die Aufrufe aus den Ansichten sind Mac-Arbeit.

251. Lokales Audit-Log: jede Aktion (Deploy, Rollback, Abbruch, Freigabe, Rolle, Schlüssel geändert, Export). — neu `ios/App/AuditLog.swift` — Nachweis vom Handy — M — Cloud — ✅ `AuditLog.swift`
252. Format JSON Lines, Felder wie Team-Journal der CLI (`at`, `by`, `action`, `project`, `sha`, `result`, `source: "iphone"`). — `AuditLog.swift` — CLI kann es lesen — S — Cloud — ✅ `AuditLog` (JSON Lines, `source`)
253. Hash-Kette: jede Zeile trägt SHA-256 der vorigen (`prev`). — `AuditLog.swift` (CryptoKit-frei: eigene SHA-256 oder CommonCrypto) — Manipulation erkennbar — M — Cloud — ✅ `AuditLog` mit `SHA256.swift`
254. Prüfung der Kette mit genauer Bruchstelle. — `AuditLog.verify` — Integrität — S — Cloud — ✅ `AuditLog.verify`
255. CLI `deploys audit verify <datei>` prüft dieselbe Kette (bash + `shasum`). — neu `lib/x-audit.sh` — Prüfer am Mac — M — Cloud — ✅ `deploys audit verify`
256. Geheimnisse nie im Log: jeder Wert läuft durch `LogMask`. — `AuditLog.swift` — Regel — S — Cloud — ✅ `AuditLog` über `LogMask`
257. Test: Token-förmige Strings werden im Audit-Log maskiert. — Tests — Absicherung — S — Cloud — ✅ Test in `ios/Tests/audit-tests.swift`
258. Größenbegrenzung (z. B. 5 MB) mit Rotation in Dateien je Monat. — `AuditLog.swift` — Speicher — S — Cloud — ✅ `AuditRotation`/`AuditTrail`: eine Datei je Monat, ab 5 MB ein neuer Teil
259. Aufbewahrung einstellbar (90/365 Tage), per MDM erzwingbar. — `AuditLog.swift` — Compliance — S — Cloud — ✅ `AuditRotation.keepDays` (90/365, MDM `auditRetentionDays` nur länger)
260. Rotation erhält die Kette über Dateigrenzen (erste Zeile verweist auf letzte der Vordatei). — `AuditLog.swift` — lückenlos — S — Cloud — ✅ `AuditRotation.prevLine`: die Kette läuft über Dateigrenzen
261. Datei-Schutz `completeUnlessOpen`/`complete`. — `AuditLog.swift` — verschlüsselt im Ruhezustand — S — Mac — ⏭ Mac: Datei-Schutz wirkt nur auf dem Gerät
262. Audit-Log-Ansicht mit Filter (Aktion, Projekt, Zeitraum). — neu `AuditLogView` — Selbstprüfung — M — Mac — ⏭ Mac: SwiftUI-Ansicht
263. Export als JSONL und CSV (Teilen-Blatt, Face ID). — `AuditLog.swift` — Nachweis an Prüfer — S — Cloud — ✅ `AuditLog` Export JSONL/CSV
264. CSV mit fester Spaltenreihenfolge und Escaping (Komma, Anführungszeichen, Zeilenumbruch, führendes `=`). — `AuditLog.swift` — kein CSV-Injection — S — Cloud — ✅ `AuditLog.csv`
265. Test CSV-Injection: `=cmd` wird zu `'=cmd`. — Tests — Sicherheit — S — Cloud — ✅ Test
266. Export trägt Kopf mit Gerät-Hash (nicht Name), App-Version, Zeitraum, Kettenanfang. — `AuditLog.swift` — Herkunft — S — Cloud — ✅ `AuditLog` Export-Kopf
267. Export signieren? ⏭ ohne Schlüsselverwaltung nicht sinnvoll; Hash-Kette reicht für Manipulationserkennung. — — — — —
268. Audit-Log in Einstellungsdatei nie enthalten. — `SettingsFile.swift` — Trennung — S — Cloud — ✅ Test in `ios/Tests/main.swift`: die Einstellungsdatei enthält nichts vom Audit-Log
269. „Gerät abgeben“ fragt, ob Audit-Log vorher exportiert werden soll. — `Wipe.swift` — kein Nachweisverlust — S — Mac — ⏭ Mac: Dialog in `Wipe` braucht Gerät
270. MDM kann Löschen des Audit-Logs verbieten (`auditLogLocked`). — `ManagedConfig.swift` — Compliance — S — Cloud — ✅ `auditLogLocked` in `ManagedConfig`, `AuditTrail.clear` verweigert dann
271. Eintrag für fehlgeschlagene Face-ID beim Deploy (Anzahl, nie biometrische Daten). — `AuditLog.swift` — Missbrauchsversuche — S — Cloud — ✅ `AuditLog`
272. Eintrag für abgelehnte Deploys (Freigabe fehlt, Rolle, Freeze) mit Grund. — `AuditLog.swift` — Nachweis der Kontrolle — S — Cloud — ✅ `AuditLog`
273. Eintrag für Break-Glass mit Grund. — `AuditLog.swift` — Nachweis — S — Cloud — ✅ Ereignis `deploy.breakglass` mit Grund (`BreakGlass`)
274. Eintrag für Schlüssel hinzugefügt/entfernt (nur Anbieter + Fingerabdruck der letzten 4 Zeichen). — `AuditLog.swift` — Schlüsselverlauf — S — Cloud — ✅ `KeyPolicy.fingerprint`
275. Reine Logik Schlüssel-Fingerabdruck: SHA-256-Präfix (8 Hex), nie Klartext-Teile. — neu — sicherer als „letzte 4“ — S — Cloud — ✅ `KeyPolicy.fingerprint` (12 Hex)
276. Eintrag für Einstellungsänderungen sicherheitsrelevanter Schalter (Sperre, strenger Schutz, Beobachter). — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditLog.lockChanged`/`observerChanged` (Sperre, strenger Schutz, Beobachter)
277. Eintrag für Import einer Einstellungsdatei. — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditLog`
278. Eintrag für Kopplung mit dem Mac (iCloud oder QR). — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditLog.macPaired` (Hash des Macs, nie der Name)
279. Eintrag für Diagnose-Export. — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditLog.diagnosticsExported`
280. Zeit in UTC mit Offset der Gerätezeit. — `AuditLog.swift` — eindeutig — S — Cloud — ✅ Feld `tz` (Abstand zu UTC) in jeder Zeile von `AuditTrail`
281. Monotone Sequenznummer zusätzlich zur Zeit (Uhrzeit-Verstellung erkennbar). — `AuditLog.swift` — Integrität — S — Cloud — ✅ `AuditLog` (`seq`)
282. Hinweis, wenn Gerätezeit rückwärts sprang (Eintrag älter als vorheriger). — `AuditLog.verify` — Manipulation — S — Cloud — ✅ `AuditLog.verify`
283. Akteur `by`: GitHub-Login des Tokens, sonst „device“. — `AuditLog.swift` — wer — S — Cloud — ✅ `AuditLog.actor`: Login, sonst `device`
284. Audit-Log an Mac übergeben (Teilen → Mac legt in `~/.config/deploys/phone-audit/`). — Doku + CLI-Import — eine Sammelstelle — M — Cloud — ✅ `deploys audit import` legt geprüfte Logs im Konfigurationsordner ab; Doku `docs/AUDIT.md`
285. CLI `deploys audit import <datei>`: prüft Kette, fügt in Team-Journal-Sicht ein (Quelle iphone). — `lib/x-audit.sh` — vereint — M — Cloud — ✅ `deploys audit import`
286. CLI `deploys audit list [--since] [--json|--csv]` über Team-Journal + importierte iPhone-Logs. — `lib/x-audit.sh` — ein Bericht — M — Cloud — ✅ `deploys audit list`
287. CLI `deploys audit export --from --to` für Prüfer (CSV, Kopf mit Zeitraum). — `lib/x-audit.sh` — Auditpaket — S — Cloud — ✅ `deploys audit export --from --to [--project]` (CSV mit Kopf)
288. Doku `docs/AUDIT.md` (en/de): was protokolliert wird, wo, wie lange, wie prüfen. — Doku — Prüfer — S — Cloud — ✅ `docs/AUDIT.md`
289. Audit-Ereignis-Katalog als Tabelle (Name, Felder, Auslöser). — `docs/AUDIT.md` — vollständig — S — Cloud — ✅ `docs/AUDIT.md`
290. Prüfung: Ereignisnamen in Swift und Doku gleich. — neu `scripts/check-audit-events.py` — kein Auseinanderlaufen — S — Cloud — ✅ `scripts/check-audit-events.py`
291. Anbieter-Audit-Logs lesen: Vercel `/v1/events` (Team-Ereignisse) zeigen. — `ClientVercel.swift` — wer hat in der Web-Oberfläche was geändert — M — Mac — ⏭ Mac: Abruf gegen Vercel mit Gerät
292. Reine Logik Vercel-Event-Typen → kurzer Text (deployment, env var, domain, member). — neu `ProviderAudit.swift` — lesbar — M — Cloud — ✅ `ProviderAudit` (Typen → kurze Zeile, maskiert)
293. Render-Audit-Logs (Enterprise-Endpunkt, wenn vorhanden) lesen. — `ClientRender.swift` — gleich — M — Mac — ⏭ Mac: Render-Enterprise-Endpunkt nicht ohne Konto prüfbar
294. GitHub-Org-Audit-Log (`/orgs/<o>/audit-log`, Enterprise) für Deploy-relevante Ereignisse. — `ClientGitHub.swift` — Rechteänderungen sehen — M — Mac — ⏭ Mac: Org-Audit-Log nur mit Enterprise-Konto prüfbar
295. Filter „sicherheitsrelevant“ in Anbieter-Ereignissen (Mitglied hinzu, Rolle, Token, Env-Variable). — `ProviderAudit.swift` — Wichtiges zuerst — S — Cloud — ✅ `ProviderAudit.securityRelevant`/`sorted`
296. Mitteilung bei neuer sicherheitsrelevanter Anbieter-Änderung (opt-in). — `NotePlan.swift` — Frühwarnung — S — Cloud — ✅ Logik `ProviderAudit.fresh`/`note` (opt-in)
297. Env-Variable geändert in Produktion → Mitteilung (Name, nicht Wert). — `EnvNames.swift` — Änderungskontrolle — S — Cloud — ✅ `ProviderAudit.note`: Produktions-Variable mit Namen, nie Wert
298. Domain hinzugefügt/entfernt → Mitteilung. — `ProviderAudit.swift` — Übernahme-Risiko — S — Cloud — ✅ `ProviderAudit.note` für Domains
299. Neues Team-Mitglied → Mitteilung für Admins. — `ProviderAudit.swift` — Zugangskontrolle — S — Cloud — ✅ `ProviderAudit.note` für Mitglieder, nur Admins
300. Auto-Deploy wieder eingeschaltet (vom Guard bekannt) → Mitteilung. — Snapshot vom Mac — Policy — S — Cloud — ⏭ Mac: der Snapshot kennt den Auto-Deploy-Zustand nicht; ihn zu schreiben ist Mac-App-Code
301. Audit-Ansicht „Wer hat zuletzt deployt“ je Projekt aus Anbieter-Daten (`creator`). — `DeployHistory.swift` — Verantwortung — S — Mac — ⏭ Mac: SwiftUI-Ansicht; `creator` steht in den Verlaufsdaten
302. Deploys ohne Deploy Center (direkt im Dashboard) markieren. — `DeployHistory.swift` — Schatten-Deploys sehen — M — Cloud — ✅ `DeploySource`
303. Reine Logik: Deploy-Quelle erkennen (Vercel `source`: git, cli, api, import, redeploy). — `DeployInsight.swift` — Herkunft — S — Cloud — ✅ `DeploySource`
304. Bericht „Deploys außerhalb der Regel“ (ohne Freigabe in Projekten mit `approvals`). — `Approvals.swift` + Verlauf — Kontrolllücke — M — Cloud — ✅ `ApprovalGaps`
305. CLI gleicher Bericht `deploys audit gaps`. — `lib/x-audit.sh` — Prüfer — M — Cloud — ✅ `deploys audit gaps`
306. Audit-Log-Statistik (Ereignisse je Monat) in Insights. — `InsightsLogic.swift` — Überblick — S — Cloud — ✅ `AuditExtras`
307. Audit-Log im Demo-Modus mit erfundenen Einträgen. — `DemoExtras.swift` — Vorführung — S — Cloud — ✅ `AuditExtras`
308. Datenschutz: Audit-Log enthält keine Commit-Texte, nur SHA (Einstellung „Commit-Titel protokollieren“ aus). — `AuditLog.swift` — Datenminimierung — S — Cloud — ✅ `AuditLog`
309. Audit-Eintrag bei Rate-Limit-Sperre? ⏭ kein Sicherheitsbezug. — — — — —
310. Audit-Log-Prüfung beim Start (Kette ok?), Ergebnis in „Limits und Schlüssel“. — `AuditLog.swift` — Frühwarnung — S — Cloud — ✅ `AuditExtras`
311. Kette bricht → Hinweis und neuer Kettenanfang mit Verweis auf Bruch. — `AuditLog.swift` — Weiterarbeiten möglich — S — Cloud — ✅ `AuditEvents`
312. Test: eine Zeile verändert → verify nennt Zeile. — Tests — korrekt — S — Cloud — ✅ Test
313. Test: Zeile gelöscht → verify erkennt. — Tests — korrekt — S — Cloud — ✅ Test
314. Test: Rotation über drei Dateien bleibt gültig. — Tests — korrekt — S — Cloud — ✅ Test in `ios/Tests/audit-rotation-tests.swift` (drei Monatsdateien, Kette hält, Bruch sichtbar)
315. Test: CLI `audit verify` und Swift kommen zum selben Ergebnis (gemeinsame Fixture). — `tests/` + `ios/Tests` — Gleichstand — S — Cloud — ✅ gemeinsame Fixture
316. Fixture-Datei mit gültiger Kette und eine mit Bruch. — `ios/Tests/fixtures/audit` — Tests — S — Cloud — ✅ Fixtures
317. Audit-Log-Felder versioniert (`v: 1`). — `AuditLog.swift` — vorwärtskompatibel — S — Cloud — ✅ `AuditLog` (`v: 1`)
318. Unbekannte Felder beim Lesen behalten. — `AuditLog.swift` — kompatibel — S — Cloud — ✅ `AuditLog`
319. Export nur mit Face ID. — `AuditLogView` — Datenabfluss — S — Mac — ⏭ Mac: Face ID nur auf dem Gerät
320. Export-Ereignis selbst im Log. — `AuditLog.swift` — vollständig — S — Cloud — ✅ `AuditLog`
321. Kurzbefehl „Audit-Log exportieren“ ⏭ (Export ohne Face ID wäre ein Abflussweg). — — — — —
322. Audit-Log Speicherort im App-Container, nicht im geteilten App-Group-Ordner. — `AuditLog.swift` — Widgets brauchen es nicht — S — Cloud — ✅ `AuditTrail` (Application Support im App-Container)
323. Doku-Abschnitt „Audit-Log und SOC 2 CC7.2“. — `docs/COMPLIANCE.md` — Prüfer — S — Cloud — ✅ `docs/COMPLIANCE.md` (en/de)
324. Doku-Abschnitt „Audit-Log und ISO 27001 A.8.15 Protokollierung“. — `docs/COMPLIANCE.md` — Prüfer — S — Cloud — ✅ `docs/COMPLIANCE.md` (en/de)
325. Ereignis „App aktualisiert“ (Version alt → neu). — `AuditLog.swift` — Änderungsverlauf der Software — S — Cloud — ✅ `AuditEvents`
326. Ereignis „MDM-Konfiguration geändert“ (welche Schlüssel, nicht Werte bei geheimen). — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditEvents`
327. Ereignis „Teamdatei geladen“ mit Commit-SHA der Datei. — `AuditLog.swift` — welche Regel galt — S — Cloud — ✅ `AuditEvents`
328. Bei jedem Deploy die geltende Regelversion (SHA der Teamdatei) mitschreiben. — `AuditLog.swift` — Beweis der Regel — S — Cloud — ✅ `AuditEvents`
329. Ereignis „Beobachter-Modus an/aus“. — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditEvents`
330. Ereignis „Sperre aus“ (App-Sperre ausgeschaltet). — `AuditLog.swift` — Nachweis — S — Cloud — ✅ `AuditEvents`
331. Audit-Log beim Löschen eines Kontos behalten. — `AuditLog.swift` — Nachweis bleibt — S — Cloud — ✅ Einträge tragen das Konto als Namen (`account`), nicht den Schlüssel: sie bleiben beim Löschen eines Kontos
332. Größe des Audit-Logs in „Daten dieser App“. — `AppDataView.swift` — Transparenz — S — Mac — ⏭ Mac: SwiftUI-Ansicht
333. Audit-Log-Ansicht Barrierefreiheit (Zeile als Satz). — Views — VoiceOver — S — Mac — ⏭ Mac: VoiceOver auf Gerät
334. Suchfeld im Audit-Log (Projekt, SHA). — Views — schnell — S — Mac — ⏭ Mac: SwiftUI
335. Kopieren einer Zeile (maskiert). — Views — Ticket — S — Mac — ⏭ Mac: SwiftUI
336. Export „nur dieses Projekt“. — `AuditLog.swift` — gezielter Nachweis — S — Cloud — ✅ `AuditExtras`
337. CLI: `deploys audit summary --month` (Zahlen je Aktion, Abweisungen, Break-Glass). — `lib/x-audit.sh` — Monatsbericht — S — Cloud — ✅ `deploys audit summary`
338. CLI: `deploys audit` in `docs/CLI.md` und Hilfe. — Doku — Pflicht — S — Cloud — ✅ `docs/CLI.md`
339. Man-Page-Eintrag. — `scripts/build-man.py` — Pflicht — S — Cloud — ✅ `man/deploys.1` Abschnitt AUDIT (`scripts/build-man.py`)
340. Shell-Vervollständigung für `audit`. — `lib/completion.sh` — Komfort — S — Cloud — ✅ `lib/completion.sh`

## E. Managed App Configuration und MDM

341. ✅ Verwaltete Konfiguration lesen (`UserDefaults` `com.apple.configuration.managed`). — neu `ios/App/ManagedConfig.swift` — IT steuert zentral — M — Cloud
342. ✅ Reine Logik: Wörterbuch → typisierte Struktur mit Prüfung je Schlüssel (falsche Typen ignorieren, melden). — `ManagedConfig.swift` — robust — S — Cloud
343. ✅ Schlüssel `role` (viewer/deployer/admin). — `ManagedConfig.swift` — zentrale Rolle — S — Cloud
344. ✅ Schlüssel `requireAppLock` (Sperre beim Öffnen erzwingen). — `ManagedConfig.swift` — Policy — S — Cloud
345. ✅ Schlüssel `maxLockGraceMinutes`. — `ManagedConfig.swift` — Policy — S — Cloud
346. ✅ Schlüssel `biometricsOnly`. — `ManagedConfig.swift` — Policy — S — Cloud
347. ✅ Schlüssel `strictKeyProtection`. — `ManagedConfig.swift` — Policy — S — Cloud
348. ✅ Schlüssel `allowDeployFromPhone` (false: nur lesen). — `ManagedConfig.swift` — Policy — S — Cloud
349. ✅ Schlüssel `allowRollbackFromPhone`. — `ManagedConfig.swift` — Notfallweg — S — Cloud
350. ✅ Schlüssel `allowSettingsExport`. — `ManagedConfig.swift` — Datenabfluss — S — Cloud
351. ✅ Schlüssel `allowDiagnosticsShare`. — `ManagedConfig.swift` — Datenabfluss — S — Cloud
352. ✅ Schlüssel `allowShareSheet` (Teilen von Listen/Logs). — `ManagedConfig.swift` — Datenabfluss — S — Cloud
353. ✅ Schlüssel `hideProjectNames` (erzwingen). — `ManagedConfig.swift` — Datenschutz — S — Cloud
354. ✅ Schlüssel `allowSpotlight`. — `ManagedConfig.swift` — Datenschutz — S — Cloud
355. ✅ Schlüssel `allowWidgetsDetails` (Widgets nur Zahlen). — `ManagedConfig.swift` — Sperrbildschirm — S — Cloud
356. ✅ Schlüssel `allowLiveActivities`. — `ManagedConfig.swift` — Sperrbildschirm — S — Cloud
357. ✅ Schlüssel `notificationPreview` (none/counts/full). — `ManagedConfig.swift` — Sperrbildschirm — S — Cloud
358. ✅ Schlüssel `allowMacLink` (iCloud-Kopplung erlauben). — `ManagedConfig.swift` — keine Privat-Apple-ID-Brücke — S — Cloud
359. ✅ Schlüssel `allowQRLink`. — `ManagedConfig.swift` — Policy — S — Cloud
360. ✅ Schlüssel `allowedProviders` (Liste). — `ManagedConfig.swift` — nur freigegebene Anbieter — S — Cloud
361. ✅ Schlüssel `vercelTeamIds` (nur diese Teams). — `ManagedConfig.swift` — keine Privatprojekte — S — Cloud
362. ✅ Schlüssel `renderOwnerIds`. — `ManagedConfig.swift` — gleiche Begrenzung — S — Cloud
363. ✅ Schlüssel `githubOrgs` (nur Repos dieser Orgs). — `ManagedConfig.swift` — gleiche Begrenzung — S — Cloud
364. ✅ Schlüssel `teamFileRepo` (zentrale Teamdatei statt je Repo). — `ManagedConfig.swift` — eine Policy für alle — M — Cloud
365. ✅ Schlüssel `auditRetentionDays`. — `ManagedConfig.swift` — Compliance — S — Cloud
366. ✅ Schlüssel `auditLogLocked`. — `ManagedConfig.swift` — Compliance — S — Cloud
367. ✅ Schlüssel `supportEmail` / `supportURL` (Hilfe-Link der IT). — `ManagedConfig.swift` — Firmen-Support — S — Cloud
368. ✅ Schlüssel `organizationName` (Kopfzeile „Verwaltet von …“). — `ManagedConfig.swift` — Transparenz — S — Cloud
369. ✅ Schlüssel `keyMaxAgeDays` (Rotation erzwingen). — `ManagedConfig.swift` — Policy — S — Cloud
370. ✅ Schlüssel `requireFineGrainedGitHubToken`. — `ManagedConfig.swift` — Least Privilege — S — Cloud
371. ⏭ Schlüssel `githubHost` (GHES), nur hier. — `ManagedConfig.swift` — Enterprise-Server — S — Cloud — ⏭ Die App spricht nur mit api.github.com (check-hosts.py); GitHub Enterprise Server bräuchte einen vierten, frei wählbaren Host und hebelt die Host-Regel aus.
372. ✅ Schlüssel `allowDemoMode`. — `ManagedConfig.swift` — Firmengeräte ohne Spielerei — S — Cloud
373. ✅ Schlüssel `workHours` (Deploys nur werktags 8–18). — `ManagedConfig.swift`, `WorkHours.swift` — Policy — S — Cloud
374. ✅ Schlüssel `maxBulkDeploy`. — `ManagedConfig.swift` — Schaden begrenzen — S — Cloud
375. ✅ Schlüssel `undoWindowMinSeconds` (Undo-Fenster erzwingen). — `ManagedConfig.swift` — Schutz vor Fehltipp — S — Cloud
376. ✅ Schlüssel `jailbreakPolicy` (warn/block). — `ManagedConfig.swift` — Gerätesicherheit — S — Cloud
377. ✅ Schlüssel `minimumOSVersion` (Warnung/Sperre unter X). — `ManagedConfig.swift` — gepatchte Geräte — S — Cloud
378. ✅ Reine Logik Versionsvergleich `17.4.1` vs `17.5`. — `ManagedConfig.swift` — testbar — S — Cloud
379. ✅ Schlüssel `screenshotProtection` (Inhalt bei Aufnahme verbergen). — `ManagedConfig.swift` — Datenabfluss — S — Cloud
380. ✅ Schlüssel `managedPasteboard` (Kopieren nur in verwaltete Apps; iOS regelt, App respektiert). — `ManagedConfig.swift` — Datenabfluss — S — Mac
381. ✅ Schlüssel `feedbackDisabled` (kein Feedback-Link). — `ManagedConfig.swift` — Policy — S — Cloud
382. ✅ Schlüssel `analyticsDisabled` (es gibt keine; Doku sagt es). — Doku — Klarheit — S — Cloud
383. ✅ Verwaltete Werte gewinnen gegen Nutzerwerte; Schalter in Einstellungen ausgegraut mit „Von deiner Organisation festgelegt“. — `SettingsView.swift` — klare UI — M — Mac
384. ✅ Reine Logik: effektiver Wert = MDM ?? Nutzer ?? Standard, plus Quelle. — `ManagedConfig.swift` — eine Stelle — S — Cloud
385. ✅ Test: MDM `requireAppLock=true` überschreibt Nutzer `false`. — Tests — korrekt — S — Cloud
386. ✅ Test: MDM falscher Typ (`"yes"` statt Bool) → ignoriert, Fehlerliste. — Tests — robust — S — Cloud
387. ✅ Beobachtung von Änderungen (`UserDefaults.didChangeNotification`) und sofort anwenden. — `ManagedConfig.swift` — live — S — Mac
388. ✅ Seite „Verwaltete Einstellungen“ listet alle aktiven Schlüssel und Werte (geheime ausgeblendet). — neu `ManagedView` — Transparenz für Nutzer — S — Mac
389. ✅ AppConfig-Spezifikation (XML, appconfig.org-Format) im Repo. — neu `ios/Config/managed-app-config.xml` — IT importiert in Intune/Jamf — M — Cloud
390. ✅ Prüfung (Python): Spezifikation und Swift-Schlüssel stimmen überein (Namen, Typen). — neu `ios/Tests/check-managed-config.py` — kein Auseinanderlaufen — S — Cloud
391. ✅ Doku `docs/MDM.md` (en/de): Schlüssel-Tabelle, Beispiele Jamf, Intune, Kandji, Mosyle (allgemein). — Doku — IT richtet ein — M — Cloud
392. ✅ Beispiel-Plist für verwaltete Konfiguration. — `docs/examples` — kopierbar — S — Cloud
393. ✅ Prüfung: Beispiel-Plist parst und nutzt nur bekannte Schlüssel. — `check-managed-config.py` — korrekt — S — Cloud
394. ✅ Verwaltete Schlüssel-Übergabe: MDM kann Token als „managed“ Wert setzen? — ⏭ Geheimnisse gehören nicht in AppConfig (lesbar für MDM-Admins, oft unverschlüsselt); Doku sagt das. — Doku — Sicherheit — S — Cloud
395. ✅ Stattdessen: Einrichtungs-Link `deploycenter://setup?team=…&providers=…` ohne Schlüssel. — `DeployCenterApp.swift` — schnelle Einrichtung — M — Mac
396. ✅ Reine Logik Einrichtungs-Link parsen (nur erlaubte Parameter, keine Schlüssel akzeptieren). — neu `SetupLink.swift` — sicher — S — Cloud
397. ✅ Test: Link mit `token=` wird abgelehnt mit Hinweis. — Tests — Sicherheit — S — Cloud
398. ✅ Managed-Feedback (`com.apple.feedback.managed`): Status an MDM melden (Schlüssel vorhanden ja/nein, Rolle, App-Version). — `ManagedConfig.swift` — IT sieht Compliance — M — Mac
399. ✅ Reine Logik Feedback-Wörterbuch (nur erlaubte, nicht geheime Felder). — `ManagedConfig.swift` — testbar — S — Cloud
400. ✅ Feedback-Feld `keyAgeDaysMax` (ältester Schlüssel). — Feedback — Rotation überwachen — S — Cloud
401. ✅ Feedback-Feld `auditChainOK`. — Feedback — Integrität — S — Cloud
402. ✅ Feedback-Feld `policyViolations` (Liste von Codes). — Feedback — Compliance — S — Cloud
403. ✅ Erkennen, ob Gerät verwaltet ist (verwaltete Konfiguration vorhanden). — `ManagedConfig.swift` — UI-Hinweis — S — Cloud
404. ✅ „Verwaltet von {organizationName}“-Zeile in Einstellungen. — `SettingsView.swift` — Transparenz — S — Mac
405. ✅ Supportlink der IT statt Projekt-Issues, wenn gesetzt. — `SettingsView.swift` — richtiger Ansprechpartner — S — Mac
406. ✅ Unbekannte MDM-Schlüssel in Diagnose nennen (nur Namen). — `Diagnostics.swift` — Tippfehler der IT finden — S — Cloud
407. ✅ Policy-Verstoß-Banner (z. B. Schlüssel älter als `keyMaxAgeDays`) mit Handlungsanweisung. — `ProjectList.swift` — Nutzer behebt — S — Mac
408. ✅ Reine Logik: Policy-Prüfung liefert Liste von Verstößen mit Code, Text, Schwere. — neu `PolicyCheck.swift` — testbar — M — Cloud
409. ✅ Verstoß-Schwere „block“ sperrt Deploy-Knöpfe. — `PolicyCheck.swift` — Durchsetzung — S — Cloud
410. ✅ Verstoß-Codes dokumentiert (`DC-P001` …). — `docs/MDM.md` — Support — S — Cloud
411. ✅ Prüfung: Codes in Swift und Doku gleich. — `check-managed-config.py` — Konsistenz — S — Cloud
412. MDM-Schlüssel für Sprache erzwingen? ⏭ iOS-Sprache je App reicht. — — — — —
413. ✅ Konfiguration `allowedDeployTargets` (nur Preview vom Handy). — `ManagedConfig.swift` — Policy — S — Cloud
414. ✅ Konfiguration `blockedProjects` (Muster, nie deployen vom Handy). — `ManagedConfig.swift` — Kritische Systeme schützen — S — Cloud
415. ✅ Konfiguration `readOnlyProjects` (Muster). — `ManagedConfig.swift` — gleich — S — Cloud
416. ✅ Reine Logik Muster wie Roles (`shop-*`). — `ManagedConfig.swift` — testbar — S — Cloud
417. ✅ Konfiguration `requireApprovals` (Mindestzahl unabhängig von Teamdatei). — `ManagedConfig.swift` — Firmenpolicy — S — Cloud
418. ✅ Konfiguration `freezeCalendar` (feste Freeze-Zeiträume, ISO-Daten). — `ManagedConfig.swift` — Jahresend-Freeze — S — Cloud
419. ✅ Reine Logik Freeze-Zeiträume (Zeitzone, Überlappung, ganztägig). — neu `Freeze.swift` — testbar — S — Cloud
420. ✅ Freeze-Banner in der Liste mit Ende. — `ProjectList.swift` — klar — S — Mac
421. ✅ Freeze vom Mac (`deploys freeze`) im Snapshot (`freezeUntil`). — `shared/DeploySnapshot.swift` — ein Freeze für alle — S — Cloud
422. ✅ Freeze-Ausnahme nur Break-Glass. — `Freeze.swift` — Notfall — S — Cloud
423. AppConfig für iPad-Mehrbenutzer (Shared iPad)? ⏭ Shared iPad nur für Bildung/Unternehmen mit verwalteten IDs; erst prüfen. — — — — Mac
424. ✅ Doku: Empfehlung Per-App-VPN nicht nötig (öffentliche APIs), aber möglich. — `docs/MDM.md` — Klarheit — S — Cloud
425. ✅ Doku: Domains für Firewall-Freigaben (die drei API-Hosts). — `docs/MDM.md` — Netzwerkteam — S — Cloud
426. ✅ Prüfung: Hostliste in Doku = `check-hosts.py` API-Liste. — `check-managed-config.py` — Konsistenz — S — Cloud
427. ✅ Doku: App über Apple Business Manager (Custom App) verteilen. — `docs/MDM.md` — Firmenverteilung — S — Cloud
428. ✅ Doku: Managed Open In (Logs teilen nur in verwaltete Apps). — `docs/MDM.md` — Datenabfluss — S — Cloud
429. ✅ Doku: Was passiert beim Entfernen der App durch MDM (Schlüsselbund-Einträge bleiben bis Gerät gelöscht? → beschreiben, Hinweis „Gerät abgeben“). — `docs/MDM.md` — Offboarding — S — Cloud
430. ✅ Test-Fixture verschiedener MDM-Profile (streng, locker, kaputt). — `ios/Tests/fixtures/managed` — Abdeckung — S — Cloud

## F. Gerätesicherheit und App-Härtung

431. ✅ Bildschirmaufnahme erkennen (`UIScreen.isCaptured`) und Projektnamen/Logs verdecken. — Views — kein Abfluss über Aufnahme — S — Mac
432. ✅ Screenshot-Hinweis: nach Screenshot fragen „Namen verbergen?“. — Views — Bewusstsein — S — Mac
433. ⏭ Logs und Env-Namen in sicherem Feld (Inhalt bei Aufnahme schwarz). — `BuildLogView` — Datenabfluss — M — Mac — ⏭ Aufnahme deckt CapturedCover schon ab; der Trick mit dem Layer eines sicheren Textfelds ist undokumentiertes Verhalten, das mit iOS-Versionen bricht
434. ✅ Jailbreak-Anzeichen prüfen (Schreibzugriff außerhalb Sandbox, bekannte Pfade) — nur Warnung. — neu `DeviceIntegrity.swift` — Risiko sichtbar — S — Mac
435. ✅ Reine Logik: Auswertung der Prüf-Ergebnisse → Stufe none/suspect. — `DeviceIntegrity.swift` — testbar — S — Cloud
436. ✅ Gerätecode nicht gesetzt (`LAContext.canEvaluatePolicy(.deviceOwnerAuthentication)` false) → Deploy sperren. — `LockGrace.swift` — ohne Code kein Schutz — S — Mac
437. ✅ Biometrie-Änderung erkennen (`evaluatedPolicyDomainState`) → Schlüssel neu bestätigen. — `Keychain.swift` — neuer Fingerabdruck = Risiko — M — Mac
438. ✅ Reine Logik: Domain-State-Vergleich und Folge (erneut bestätigen). — neu — testbar — S — Cloud
439. ⏭ Schlüssel mit `SecAccessControl` `.biometryCurrentSet` (Option „streng+“). — `Keychain.swift` — Schlüssel nur mit aktueller Biometrie — M — Mac — ⏭ BiometryState deckt neue Gesichter ab, ohne Schlüssel zu verlieren; mit .biometryCurrentSet würde ein neues Gesicht jeden Schlüssel unlesbar machen, und die Prüfung im Hintergrund könnte sie nicht mehr lesen
440. ✅ Zwischenablage: kopierte Logs nach 2 Minuten löschen (`expirationDate`). — Views — kein Liegenlassen — S — Mac
441. ✅ Zwischenablage `localOnly` (kein Universal Clipboard). — Views — nicht auf andere Geräte — S — Mac
442. ✅ Prüfung (Python): jede `UIPasteboard`-Nutzung setzt `localOnly` und Ablauf. — neu `ios/Tests/check-pasteboard.py` — Regel — S — Cloud
443. ✅ Teilen-Blatt: Inhalte durch `LogMask` — Prüfung, dass jeder `ShareLink` maskierte Daten erhält. — `check-gates.py` — Regel — S — Cloud
444. ✅ Tastatur: Token-Felder `textContentType(.password)` und keine Autokorrektur/Vorschläge. — `SettingsView.swift` — Tastatur lernt keine Schlüssel — S — Mac
445. ✅ Prüfung: alle `SecureField`/Token-Felder ohne Autokorrektur. — `check-gates.py` — Regel — S — Cloud
446. ✅ Drittanbieter-Tastaturen in Token-Feldern verbieten (`shouldAllowExtensionPointIdentifier`). — `DeployCenterApp.swift` — Keylogger-Schutz — S — Mac
447. ✅ Netzwerk: nur TLS 1.2+, ATS ohne Ausnahmen (Prüfung Info.plist). — neu `ios/Tests/check-ats.py` — Regel — S — Cloud
448. Zertifikats-Pinning? ⏭ Anbieter wechseln Zertifikate ohne Ankündigung; Risiko des Ausfalls größer als Nutzen; Doku begründet. — Doku — Entscheidung festgehalten — S — Cloud
449. ⏭ Erkennen eines Proxys mit eigener CA (Firmen-TLS-Inspektion) und Hinweis (nicht blockieren). — `Clients.swift` — Transparenz — M — Mac — ⏭ iOS sagt einer App nicht, ob ein Vertrauensanker aus einem Profil kommt, ohne die Kette jeder Anfrage selbst zu prüfen; ein falscher Verdacht würde verunsichern. SECURITY-MODEL nennt den Fall (Netzwerk)
450. ⏭ Hintergrund-Schutzbild auch beim Teilen-Blatt und in Multitasking-Vorschau (vorhanden LockCover) – Prüfung für iPad Stage Manager. — Views — Datenschutz — S — Mac — ⏭ das Teilen-Blatt gehört dem System und trägt kein Deckblatt der App; Sheets der App haben PrivacyCovers, Stage Manager prüft WindowProbe je Fenster — ein Test braucht ein iPad
451. ✅ Sperre nach Inaktivität im Vordergrund (5 min ohne Berührung). — `LockGrace.swift` — liegengelassenes Gerät — S — Mac
452. ✅ Reine Logik Inaktivitäts-Timer. — `LockGrace.swift` — testbar — S — Cloud
453. ⏭ Deploy-Bestätigung mit „Halten zum Bestätigen“ statt Tipp (Option). — `Asks.swift` — kein Hosentaschen-Deploy — S — Mac — ⏭ die Deploy-Frage ist ein Systemdialog mit Face ID danach; Face ID ist schon der bewusste zweite Schritt, ein Halte-Knopf davor brächte keinen Schutz
454. ✅ Face-ID-Begründungstexte nennen Projekt und Aktion („shop in Produktion deployen“). — `Asks.swift` — bewusste Bestätigung — S — Mac
455. ✅ Prüfung: jeder `authenticate(`-Aufruf hat einen Grundtext mit L(). — `check-gates.py` — Regel — S — Cloud
456. ✅ Kein Face ID → Gerätecode erlaubt nur, wenn nicht `biometricsOnly`. — vorhanden; Policy-Quelle MDM — S — Cloud
457. ✅ Fehlversuche bei Face ID im Audit-Log (siehe 271) und Sperre der Deploy-Knöpfe für 5 Minuten nach 3 Fehlschlägen. — `LockGrace.swift` — Missbrauch — S — Cloud
458. ✅ Speicher: Caches mit `NSFileProtectionComplete`, wenn strenger Schutz an. — `HistoryCache.swift` — Daten im Ruhezustand — S — Mac
459. ✅ Prüfung: jede Datei-Schreibstelle setzt eine Schutzklasse. — `check-gates.py` — Regel — S — Cloud
460. ✅ Widget-Daten (App Group) ohne Commit-Texte, wenn `allowWidgetsDetails` aus. — `PhoneStoreNotes.swift` — Sperrbildschirm — S — Cloud
461. ✅ Mitteilungen ohne Projektnamen, wenn „Namen verbergen“ (vorhanden?) – auf Mitteilungsvorschau-Policy ausweiten. — `NotePlan.swift` — Sperrbildschirm — S — Cloud
462. ✅ Live Activities ohne Namen bei Policy. — `ios/Common/DeployActivity.swift` — Sperrbildschirm — S — Mac
463. ✅ Spotlight-Index löschen, wenn Policy es verbietet (beim Wechsel). — `PhoneStore.swift` — Datenschutz — S — Mac
464. ✅ Siri-Antworten ohne Namen, wenn gesperrtes Gerät (`requiresAuthentication`). — `Intents.swift` — Datenschutz — S — Mac
465. ✅ App-Intents mit Deploy-Bezug nur bei entsperrtem Gerät. — `Intents.swift` — Sicherheit — S — Mac
466. ✅ Prüfung: Intents mit Daten haben `authenticationPolicy = .requiresAuthentication`. — `check-gates.py` — Regel — S — Cloud
467. ✅ Handoff-Aktivität ohne Projektnamen bei Policy. — `userActivity` — Datenschutz — S — Mac
468. ✅ Keine Projektnamen in `os_log` (privat markieren). — alle — Logs am Mac lesbar — S — Cloud
469. ✅ Prüfung: `Logger`/`os_log` Interpolationen mit `privacy: .private` außer Zahlen. — neu `ios/Tests/check-logging.py` — Regel — S — Cloud
470. ✅ Absturzberichte enthalten keine Schlüssel (kein Schlüssel in Fehlermeldungen). — `Clients.swift` — Sicherheit — S — Cloud
471. ✅ Test: Fehlertexte aus Clients durch LogMask (Token in URL-Fehlern). — Tests — Absicherung — S — Cloud
472. ✅ URL-Fehler enthalten keine Query-Parameter mit Schlüsseln (Clients nutzen Header; Prüfung). — `check-hosts.py` erweitern — Regel — S — Cloud
473. ✅ Prüfung: Authorization nur im Header, nie in URL. — `check-hosts.py` — Regel — S — Cloud
474. ✅ Schlüssel-Speicher: `kSecAttrSynchronizable` niemals true für eigene Schlüssel (Prüfung). — `check-gates.py` — keine iCloud-Kopie — S — Cloud
475. ✅ Kopplung vom Mac nur mit Bestätigung auf dem iPhone, Herkunft (Mac-Name) angezeigt. — `ConnectMac.swift` — kein stilles Übernehmen — S — Mac
476. ✅ QR-Code-Kopplung: einmalig (vorhanden `once`), Ablauf 60 s im Code prüfen. — `PhoneLink.swift` — Wiedereinspielen verhindern — S — Cloud
477. ✅ Reine Logik: QR abgelaufen, wenn `updated` > 60 s alt. — `PhoneLink.swift` — testbar — S — Cloud
478. ✅ QR-Kopplung zeigt Prüfwort (z. B. 4 Wörter aus Hash) auf Mac und iPhone zum Vergleich. — `PhoneLink.swift`, `ConnectMac.swift` — Schutz vor fremdem Code — M — Cloud
479. ✅ Reine Logik Prüfwort aus Hash (Wortliste fest, deutsch/englisch). — `PhoneLink.swift` — testbar — S — Cloud
480. ✅ Mac-Seite zeigt dasselbe Prüfwort (shared Code). — `shared/PhoneLink.swift` — Gleichstand — S — Mac
481. ✅ Schlüssel vom Mac überschreiben eigene nie ohne Nachfrage. — `PhoneStore.swift` — Kontrolle — S — Mac
482. App-Integrität: App Attest? ⏭ braucht Server. — — — — —
483. Debugger-Erkennung? ⏭ kaum Nutzen gegen gezielte Angriffe, stört Entwicklung. — — — — —
484. ✅ Sicherheits-Selbsttest-Seite: Gerätecode, Biometrie, strenger Schutz, Schlüsselalter, OS-Version, Jailbreak-Verdacht. — neu `SecurityCheckView` — Nutzer sieht Lage — M — Mac
485. ✅ Reine Logik Selbsttest → Ampel und Liste. — neu `SecurityCheck.swift` — testbar — S — Cloud
486. ✅ Selbsttest als Text teilbar (ohne Namen). — `SecurityCheck.swift` — an IT senden — S — Cloud
487. ✅ OS-Version veraltet (mehr als ein Hauptrelease oder bekannte Sicherheitsupdates fehlen nach X Tagen) → Hinweis. — `SecurityCheck.swift` — Patch-Stand — S — Cloud
488. ✅ Doku: Bedrohungsmodell iPhone (verlorenes Gerät, Schulterblick, Kopplung, Phishing-Link). — `docs/SECURITY-MODEL.md` — Transparenz — M — Cloud
489. ✅ Bedrohung „verlorenes Gerät“: Fernlöschen nur über MDM/„Wo ist?“, App-Schlüssel widerrufen bei Anbieter — Anleitung. — Doku — schnelle Reaktion — S — Cloud
490. ✅ Liste „Schlüssel widerrufen“ mit Links zu den Token-Seiten der drei Anbieter. — `SettingsView.swift` — Notfall — S — Mac
491. ✅ Deep-Link-Härtung: unbekannte Parameter ablehnen, Länge begrenzen. — `DeployCenterApp.swift` Logik — Phishing-Links — S — Cloud
492. ✅ Reine Logik Deep-Link-Parser mit Tests (unbekannte Hosts, Pfade). — neu `DeepLink.swift` — testbar — S — Cloud
493. ✅ Universal Links nur `deploycenter.app` (Prüfung Entitlements). — `ios/Config` — Regel — S — Cloud
494. ✅ Externe Links öffnen nur https und bekannte Hosts (check-hosts PAGES) — Laufzeitprüfung. — `Views.swift` — Phishing — S — Cloud
495. ✅ Reine Logik `SafeLink.allowed(url)`. — neu — testbar — S — Cloud
496. ✅ Commit-Nachrichten mit Links: nicht klickbar oder mit Warnung bei fremdem Host. — `PendingInfo.swift` — Phishing über Commits — S — Mac
497. ✅ Unicode-Täuschung in Projektnamen (Bidi-Steuerzeichen) entfernen. — `Project.swift` — Täuschung — S — Cloud
498. ✅ Reine Logik: Bidi- und unsichtbare Zeichen entfernen (U+202A–202E, U+2066–2069, U+200B). — neu `TextSafety.swift` — testbar — S — Cloud
499. ✅ Commit-Titel ebenfalls bereinigt anzeigen. — `PendingInfo.swift` — Täuschung — S — Cloud
500. ✅ Sicherheitsrelevante Einstellungen in einem eigenen Abschnitt „Sicherheit“ gebündelt. — `SettingsView.swift` — Übersicht — S — Mac

## G. Schlüssel und Tokens im Unternehmen (Keychain, KeyHealth, Clients)

501. ✅ GitHub-Token-Art erkennen (`ghp_` klassisch, `github_pat_` fein granular, `gho_` OAuth) und anzeigen. — `KeyHealth.swift` — Policy „nur fein granular“ prüfbar — S — Cloud — KeyPolicy.kind, MDM githubFineGrainedOnly
502. ✅ Reine Logik Token-Art aus Präfix (ohne den Rest zu speichern). — `KeyHealth.swift` — testbar — S — Cloud
503. ✅ Fein granulares Token: Ablaufdatum aus `github-authentication-token-expiration` (vorhanden) plus Warnung 14/7/1 Tage vorher. — `KeyHealth.swift`, `NotePlan.swift` — kein Ausfall am Montagmorgen — S — Cloud — KeyPolicy.warnStep/shouldNotify
504. ⏭ Fein granulares Token: Repos ohne Zugriff erkennen (404 bei bekanntem Repo vom Mac-Snapshot). — `ClientGitHub.swift` — erklärt fehlende Daten — M — Mac — Logik fehlt nicht, aber hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden; die Fußzeile nennt Orgs ohne Zugriff schon
505. ✅ Klassisches Token mit `repo`-Scope → Hinweis „schreibt alles; fein granular nur lesen reicht“ (vorhanden für Schreib-Scopes) + Link zur Anleitung. — `SettingsView.swift` — Least Privilege — S — Mac — schon da: SettingsKeys warnt bei Schreib-Scopes und verlinkt das Nur-Lese-Token
506. ⏭ Vercel-Token-Bereich (Team vs. persönlich) aus `/v5/user/tokens/current` lesen, wenn erlaubt. — `ClientVercel.swift` — weiß, was das Token darf — M — Mac — hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden (KeyPolicy.vercelScope steht)
507. ⏭ Vercel-Token-Ablauf (`expiresAt`) anzeigen und warnen. — `KeyHealth.swift` — kein stiller Ausfall — S — Mac — hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden (KeyPolicy.vercelExpiry steht); GitHub-Ablauf wird schon gezeigt
508. ✅ Reine Logik Ablauf-Stufen (abgelaufen, < 7 Tage, < 30 Tage, ok). — `KeyHealth.swift` — testbar — S — Cloud
509. ✅ Render-Schlüssel: Alter aus eigener Notiz (Render nennt keinen Ablauf) – vorhanden; Policy `keyMaxAgeDays` anwenden. — `KeyHealth.swift` — Rotation — S — Cloud — KeyPolicy.maxAge/tooOld
510. ✅ Schlüssel-Rotation geführt: Schritt 1 neuen Schlüssel beim Anbieter erzeugen (Link), 2 einfügen und testen, 3 alten widerrufen (Link), Häkchen je Schritt. — neu `RotationGuide` — saubere Rotation — M — Mac — KeyCareView (Limits und Schlüssel → Schlüsselpflege), KeyPolicy.Rotation
511. ✅ Reine Logik Rotations-Zustand (Schritte, gespeichert, abbrechbar). — neu `Rotation.swift` — testbar — S — Cloud — KeyPolicy.Rotation
512. ✅ Nach Rotation: alter Fingerabdruck im Audit-Log als „ersetzt“. — `AuditLog.swift` — Nachweis — S — Cloud — AuditLog key.replaced, Rotation.auditDetail
513. ✅ Test vor dem Speichern: neuer Schlüssel muss `whoami` bestehen, sonst nicht ersetzen. — `SettingsView.swift` Logik — kein Aussperren — S — Cloud — KeyPolicy.mayReplace, Rotation.pasted (nur Logik und Test; in der App noch nicht verdrahtet)
514. ✅ Schlüssel gleicher Herkunft auf Mac und iPhone erkennen (gleicher Fingerabdruck) und empfehlen: eigener Schlüssel je Gerät. — `KeyHealth.swift` — Widerruf je Gerät möglich — S — Cloud — KeyPolicy.fingerprint/sharedWithMac
515. ✅ Token-Name-Vorschlag beim Anlegen („deploy-center-iphone-<Gerätetyp>-<Monat>“) zum Kopieren. — `SettingsView.swift` — Inventar beim Anbieter lesbar — S — Mac — KeyCareView, KeyPolicy.suggestedName
516. ✅ Reine Logik Namensvorschlag ohne Personendaten (kein Gerätename, nur Modelltyp). — `Rotation.swift` — Datenschutz — S — Cloud — KeyPolicy.suggestedName
517. ✅ Empfohlene Rechte je Anbieter als Kopiertext (GitHub fein granular: Contents read, Pull requests read, Checks read, Metadata read). — `SettingsView.swift`, Doku — richtig eingerichtet — S — Cloud — KeyPolicy.recommendedScopes, docs/KEYS.md
518. ✅ Prüfung (Python): Rechte-Liste in Doku und App gleich. — `scripts/check-token-scopes.py` — Konsistenz — S — Cloud
519. ⏭ Schlüssel nur im Arbeitsspeicher, solange nötig (`defer` Nullen von Data-Puffern, soweit Swift erlaubt). — `Keychain.swift` — weniger Spuren — S — Mac — Swift-Strings sind unveränderlich und werden kopiert; Nullen von Puffern gäbe nur Scheinsicherheit
520. ✅ Schlüssel nie in `UserDefaults` (Prüfung im Quelltext). — `check-gates.py` — Regel — S — Cloud — check-security.py Regel 11
521. ✅ Schlüssel nie in Einstellungsdatei, Diagnose, Audit-Log (Test mit Fixture-Schlüssel). — Tests — Regel — S — Cloud — SettingsFile-Test, check-security (Diagnose), key-policy-tests (Audit)
522. ⏭ Einfüge-Erkennung: Zwischenablage nach Einfügen eines Schlüssels leeren (Angebot). — `SettingsView.swift` — kein Liegenlassen — S — Mac — iOS kann die Zwischenablage nicht gezielt leeren; Leeren löschte auch Fremdes. Device-Flow und QR vermeiden sie
523. ⏭ Schlüssel-Anzeige nur maskiert mit „Zeigen“ hinter Face ID, 10 s. — `SettingsView.swift` — Schulterblick — S — Mac — Schlüssel werden bewusst nie angezeigt (SecureField, bei Aufnahme verdeckt); nur Fingerabdruck in der Schlüsselpflege
524. ✅ Schlüssel-Feld erkennt Leerzeichen/Zeilenumbruch und entfernt sie (vorhanden TokenShape?) – plus Hinweis auf vertauschte Anbieter (Vercel-Token im Render-Feld). — `TokenShape` — weniger Fehler — S — Cloud — KeyPolicy.wrongField
525. ✅ Reine Logik Anbieter-Erkennung aus Form (`rnd_` Render, `ghp_`/`github_pat_` GitHub, 24 Zeichen Vercel). — `TokenShape` — testbar — S — Cloud — KeyPolicy.kind
526. ✅ Kompromittierungs-Verdacht: Knopf „Schlüssel könnte bekannt sein“ → löscht ihn, öffnet Widerruf-Seite, Audit-Eintrag. — `SettingsView.swift` — schnelle Reaktion — S — Mac — KeyCareView: löscht, öffnet die Widerruf-Seite
527. ✅ Secret-Scanning-Hinweis: GitHub meldet geleakte Tokens; Doku erklärt, was dann zu tun ist. — Doku — Vorbereitung — S — Cloud — docs/KEYS.md
528. ✅ Schlüssel-Inventar-Text (Anbieter, Art, Alter, Ablauf, Fingerabdruck) zum Teilen mit der IT. — `KeyHealth.swift` — Zugriffsprüfung (SOC2 CC6.2) — S — Cloud — KeyPolicy.inventory
529. ✅ Quartalsweise Erinnerung „Zugriffe prüfen“ (Liste der Schlüssel bestätigen). — `NotePlan.swift` — Access Review — S — Cloud — KeyCareView: Zugriffsprüfung mit Bestätigung und Erinnerung nach 90 Tagen (AccessReview)
530. ✅ Reine Logik Access-Review-Fälligkeit (90 Tage seit letzter Bestätigung). — neu `AccessReview.swift` — testbar — S — Cloud — AccessReview.swift
531. ✅ Access-Review-Bestätigung ins Audit-Log. — `AuditLog.swift` — Nachweis — S — Cloud — AuditLog access.reviewed
532. ✅ CLI `deploys keys review` am Mac: gleiche Fälligkeit, gleiche Liste. — neu `lib/x-keys-review.sh` — Mac und Handy gleich — M — Cloud — lib/x-keys.sh
533. ✅ CLI zeigt Alter der Mac-Schlüssel (aus Keychain-Änderungsdatum, ohne Wert). — `lib/x-keys-review.sh` — Rotation am Mac — M — Cloud — lib/x-keys.sh
534. ✅ Doku `docs/KEYS.md` (en/de): Schlüssel je Gerät, Rechte, Rotation, Widerruf. — Doku — zentrale Anleitung — M — Cloud
535. ✅ Schlüssel der Mac-Kopplung als „geliehen“ markiert; Policy kann geliehene verbieten (`allowLinkedKeys`). — `ManagedConfig.swift` — eigener Schlüssel je Gerät — S — Cloud — ManagedConfig allowLinkedKeys, refusal(.linkedKeys)
536. ⏭ Hinweis bei gleichem Schlüssel auf vielen Geräten? ⏭ nicht feststellbar ohne Server. — — — — —
537. ✅ GitHub-App-Installation statt Token (kurzlebige Tokens)? ⏭ braucht Server für JWT; Doku begründet. — Doku — Entscheidung — S — Cloud — Begründung in docs/KEYS.md
538. ⏭ OAuth-Device-Flow für GitHub (kein Kopieren von Tokens). — neu `GitHubDeviceFlow.swift` — kein Token in der Zwischenablage — L — Mac — Logik und Client stehen (DeviceFlow, ClientDeviceFlow); die Anmeldung braucht eine registrierte OAuth-App (MDM githubOAuthClientId) und einen Test am Gerät
539. ✅ Reine Logik Device-Flow-Zustandsmaschine (Code, Intervall, slow_down, expired). — `GitHubDeviceFlow.swift` — testbar — M — Cloud — DeviceFlow.swift
540. ✅ Device-Flow braucht eine OAuth-App-Client-ID (öffentlich) – Doku, wer sie besitzt, und MDM-Schlüssel `githubOAuthClientId` für eigene Firmen-App. — `ManagedConfig.swift`, Doku — Firmen nutzen eigene App — S — Cloud — ManagedConfig githubOAuthClientId, docs/KEYS.md
541. ✅ Prüfung: Device-Flow spricht nur `github.com/login/device/code` und `/login/oauth/access_token` – Host-Liste ergänzen. — `check-hosts.py` — Regel — S — Cloud — check-hosts.py, ClientDeviceFlow.swift
542. ✅ Token-Widerruf beim Abmelden über API (GitHub OAuth `DELETE /applications/<id>/token` braucht Secret → ⏭; stattdessen Link). — Doku — ehrlich — S — Cloud — Link und Begründung in docs/KEYS.md
543. ⏭ Vercel-OAuth („Sign in with Vercel“) für Integrationen? ⏭ braucht Integration mit Server-Redirect. — — — — —
544. ⏭ Schlüssel-Sperre: falsches Token dreimal → Feld gesperrt 1 min (gegen Durchprobieren per Gerät). — `SettingsView.swift` — gering, aber sauber — S — Mac — KeyPolicy.Attempts steht; das Feld in SettingsKeys ändern gerade mehrere Sitzungen, Verdrahtung mit Xcode-Test
545. ✅ Schlüssel-Anzeige in „Limits und Schlüssel“ mit Herkunft (getippt, vom Mac, QR) und Datum. — `KeyHealthView.swift` — Transparenz — S — Mac — KeyCareView: Herkunft (getippt/Mac), Alter, Fingerabdruck, Inventar kopieren
546. ✅ Ablauf-Kalender: alle Schlüssel-Abläufe als .ics teilen. — neu `KeyCalendar.swift` — Erinnerung im Firmenkalender — S — Cloud — KeyCareView: Enddaten als .ics teilen (KeyCalendar)
547. ✅ Reine Logik ICS-Erzeugung (RFC 5545, Zeilen falten, Escaping). — `KeyCalendar.swift` — testbar — S — Cloud — KeyCalendar.swift
548. ⏭ Hinweis, wenn Schlüssel kurz nach Mitarbeiter-Wechsel des Owners noch gilt? ⏭ App kennt keine HR-Daten. — — — — —
549. ⏭ Token mit SSO-Pflicht ohne Autorisierung erkennen (`X-GitHub-SSO: required; url=…`) und Link zum Autorisieren zeigen. — `ClientGitHub.swift` — häufiger Firmen-Fehler — S — Mac — GitHubSSO.parse/safeLink und FailureHint stehen; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
550. ✅ Reine Logik `X-GitHub-SSO`-Header parsen (required, partial-results, organizations=…). — neu `GitHubSSO.swift` — testbar — S — Cloud — GitHubSSO.swift
551. ⏭ Partielle Ergebnisse wegen SSO („2 Orgs ausgeblendet“) in der Fußzeile. — `ListExtras.swift` — keine stillen Lücken — S — Mac — GitHubSSO.partial steht; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
552. ✅ SSO-Link nur öffnen, wenn Host `github.com` (SafeLink). — `GitHubSSO.swift` — Phishing — S — Cloud — GitHubSSO.safeLink
553. ✅ Test: SSO-Header mit fremdem Host wird verworfen. — Tests — Sicherheit — S — Cloud
554. ⏭ Vercel-SSO-Pflicht für Team (`saml.enforced`) erkennen und Hinweis „Token muss nach SSO neu erstellt werden“. — `ClientVercel.swift` — Firmenregel — S — Mac — hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden; FailureHint nennt die SSO-Pflicht schon
555. ✅ Vercel-Fehler `saml_required`/`SAML_REQUIRED` übersetzen. — `FailureHint.swift` — klare Ursache — S — Cloud — FailureHint
556. ✅ Render-SSO-Fehler übersetzen (soweit API sie nennt). — `FailureHint.swift` — klare Ursache — S — Cloud — FailureHint (SSO required)
557. ✅ Schlüssel per AirDrop vom Kollegen? ⏭ nie: Schlüssel sind persönlich; Doku sagt es. — Doku — Regel — S — Cloud — docs/KEYS.md
558. ✅ Schlüssel-Import aus Datei? ⏭ zu leicht abfließend; nur Tippen, QR vom eigenen Mac, Device-Flow. — Doku — Regel — S — Cloud — docs/KEYS.md
559. ✅ Prüfung: kein Dokument-Import-Typ für Schlüssel in Info.plist. — `check-gates.py` — Regel — S — Cloud — check-security.py: kein Dokumenttyp in Info.plist
560. ✅ Schlüsselbund-Zugriffsgruppe: eigene Gruppe statt Team-Gruppe (vorhanden) – Test, dass neue Schlüssel nie in die Team-Gruppe gehen. — `ios/Tests` — Regel — S — Cloud — main.swift
561. ✅ Widgets lesen keine Schlüssel (Prüfung: kein `Keychain.get` in `widgets/`). — `check-gates.py` — weniger Angriffsfläche — S — Cloud — check-security.py
562. ✅ Extension-Daten ohne Schlüssel (App Group nur Snapshot). — Prüfung — Regel — S — Cloud — check-security.py, docs/KEYS.md
563. ⏭ Schlüssel in Erinnerungen/Notizen erkannt? ⏭ außerhalb der App. — — — — —
564. ⏭ Schlüssel-Test zeigt Antwortzeit je Anbieter (Netzwerkprobleme vs. Schlüsselprobleme). — `KeyHealth.swift` — Diagnose — S — Mac — KeyPolicy.diagnosis steht; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
565. ✅ Doku: Token je Umgebung trennen (Preview-Token, Prod-Token) und warum das bei Vercel nicht geht (Team-weit). — `docs/KEYS.md` — ehrlich — S — Cloud
566. ✅ GitHub-Token-Rate-Limit je Stunde in Bericht (Verbrauch über Zeit). — `KeyHealth.swift` — Planung — S — Cloud — KeyPolicy.usePerHour
567. ⏭ Schlüssel-Zustand im Widget (Schloss-Symbol bei abgelaufenem Schlüssel). — `widgets/` — sofort sichtbar — S — Mac — Widgets lesen keinen Schlüssel (Regel 11); ein Zustand für die App-Gruppe braucht Widget-Build mit Xcode
568. ✅ Mitteilung „Schlüssel abgelaufen“ einmal, nicht bei jedem Abruf. — `NotePlan.swift` — keine Flut — S — Cloud — KeyPolicy.shouldNotify (nur Logik und Test; in der App noch nicht verdrahtet)
569. ✅ Fehlerseite „Schlüssel widerrufen?“ bei 401 nach vorher gültigem Schlüssel. — `FailureHint.swift` — schnelle Ursache — S — Cloud — KeyPolicy.refusalText
570. ✅ Reine Logik: 401 nach Erfolg vs. 401 beim ersten Test unterscheiden. — `KeyHealth.swift` — testbar — S — Cloud — KeyPolicy.refusal
571. ✅ Schlüssel-Ablauf in der Admin-Feedback-Struktur (MDM). — `ManagedConfig.swift` — IT sieht es — S — Cloud — ManagedConfig.feedback keyEndsInDays
572. ✅ CLI `deploys keys age --json` für Inventar-Skripte. — `lib/x-keys-review.sh` — Automatisierung — S — Cloud — deploys keys age --json
573. ✅ Doku: Anbieter-Seiten für Token-Verwaltung (Pfadbeschreibung ohne fremde Hosts im Code). — `docs/KEYS.md` — Hilfe — S — Cloud
574. ✅ Schlüssel-Felder per MDM sperren (`allowKeyEdit=false`) für vorkonfigurierte Geräte nach Einrichtung. — `ManagedConfig.swift` — kein Austausch durch Nutzer — S — Cloud — ManagedConfig allowKeyEdit (nur Logik und Test; in der App noch nicht verdrahtet)
575. ✅ Test: `allowKeyEdit=false` verhindert Speichern, erlaubt Löschen (Notfall). — Tests — korrekt — S — Cloud
576. ✅ Hinweis, wenn Schlüssel ohne Face-ID-Bindung gespeichert (älter als strenger Schutz). — `KeyHealth.swift` — Migration — S — Cloud — KeyPolicy.needsRewrite (nur Logik und Test; in der App noch nicht verdrahtet)
577. ✅ Schlüssel-Neuschreiben beim Umschalten des strengen Schutzes protokollieren. — `AuditLog.swift` — Nachweis — S — Cloud — AuditLog key.rewritten (nur Logik und Test; in der App noch nicht verdrahtet)
578. ✅ Doku-Abschnitt SOC2 CC6.1: logische Zugriffe, Schlüsselverwaltung. — `docs/COMPLIANCE.md` — Prüfer — S — Cloud — in docs/KEYS.md (kein eigenes COMPLIANCE.md)
579. ✅ Doku: was bei Mitarbeiter-Austritt zu tun ist (Anbieter-Mitgliedschaft entfernen, Tokens erlöschen; Gerät abgeben). — `docs/KEYS.md` — Offboarding — S — Cloud
580. ✅ Offboarding-Checkliste in der App (Gerät abgeben) mit Abhaken. — `Wipe.swift` — vollständig — S — Mac — KeyCareView: Checkliste Gerät abgeben

## H. Identität, SSO und Verzeichnisse

581. ⏭ „Angemeldet als“ je Anbieter mit Login, E-Mail-Domain (nicht volle Adresse) und Team. — `AccountsView` — richtige Identität — S — Mac — AccountIdentity.text steht; der Login je Anbieter wird im Test nicht behalten, hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
582. ✅ Reine Logik E-Mail auf Domain kürzen. — `Accounts.swift` — Datenminimierung — S — Cloud — AccountIdentity.domain
583. ✅ Policy `allowedEmailDomains`: Konto mit privater Adresse → Warnung/Sperre. — `ManagedConfig.swift` — nur Firmenidentitäten — S — Cloud — ManagedConfig allowedEmailDomains, AccountIdentity.domainProblem
584. ✅ Test: `user@firma.example` erlaubt, `user@privat.example` gesperrt. — Tests — korrekt — S — Cloud — roles-tests.swift
585. ✅ Identität gleich über Anbieter? (GitHub-Login ↔ Vercel-Benutzer) Zuordnung anzeigen. — `Accounts.swift` — Audit „wer ist wer“ — S — Cloud — Roles.github(forVercel:), Roles.shown
586. ✅ Zuordnungstabelle `identities` in Teamdatei (GitHub-Login → Vercel-Benutzername → Render-E-Mail-Domain). — Schema — Auswertungen über Anbieter — M — Cloud — Schema, TEAM_VALIDATE, Roles.parse
587. ✅ CLI liest `identities` für `by`-Feld im Journal (Vercel-Deploy von X = GitHub Y). — `lib/team.sh` — einheitliche Namen — M — Cloud — deploys identity of / map
588. ⏭ GitHub-Teams des Logins lesen (`/user/teams`) für Rollen aus Teamzugehörigkeit. — `ClientGitHub.swift` — Rollen per Verzeichnis — M — Mac — die CLI liest /user/teams (deploys identity); hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
589. ✅ Teamdatei `roles: {"@org/release": "deployer", "@org/all": "viewer"}`. — Schema, `Roles.swift`, `lib/team.sh` — SCIM-gepflegte Teams steuern Rechte — M — Cloud — Roles.swift, Schema, lib/x-identity.sh
590. ✅ Reine Logik Rolle aus Teamzugehörigkeit (höchste passende Rolle, MDM begrenzt nach oben). — `Roles.swift` — testbar — S — Cloud — Roles.effective, gleiche Fixture wie die CLI
591. ✅ Cache der Teamzugehörigkeit 1 h, Ablauf sichtbar. — `HistoryCache.swift` — API schonen — S — Cloud — Roles.TeamCache; CLI behält Teams 1 h
592. ✅ Hinweis, wenn Teamzugehörigkeit nicht lesbar (Token ohne `read:org`). — `Roles.swift` — fail closed + Erklärung — S — Cloud — Roles.effective: Betrachter mit Begründung
593. ✅ CLI `deploys team whoami`: Login, Teams, effektive Rolle je Projekt. — `lib/team.sh` — Selbstauskunft — S — Cloud — deploys team whoami (lib/x-identity.sh)
594. ⏭ App: „Meine Rolle je Projekt“ Liste. — Views — Selbstauskunft — S — Mac — Rollen-Anzeige baut #2285 (Ideen 74 B), nicht doppelt
595. ✅ Doku: SCIM/Directory-Sync des Anbieters steuert Mitgliedschaft; Deploy Center liest nur. — `docs/TEAM.md` — Rollen klar — S — Cloud — docs/TEAM.md
596. ⏭ Vercel Access Groups lesen (`/v1/access-groups`) und je Projekt anzeigen. — `ClientVercel.swift` — wer darf hier — M — Mac — ProviderAccess.groupsByProject steht; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
597. ✅ Reine Logik Access-Group-Antwort → Projekt → Gruppen. — `ProviderRole.swift` — testbar — S — Cloud — ProviderAccess.groupsByProject
598. ⏭ Render-Projekt-Umgebungen mit Schutz („protected environment“) lesen, wenn API es bietet. — `ClientRender.swift` — Schutz sichtbar — M — Mac — Renders API nennt keinen Umgebungsschutz verlässlich; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
599. ⏭ Mitglieder eines Vercel-Teams mit Rolle (nur Admins sehen, App zeigt nur Zahl je Rolle). — `ClientVercel.swift` — Überblick ohne Personendaten — S — Mac — ProviderAccess.countByRole steht; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
600. ✅ Hinweis „zu viele Owner“ (mehr als 3 Owner im Team). — `ProviderRole.swift` — Least Privilege — S — Cloud — OrgHygiene (GitHub), ProviderAccess.tooManyOwners (Vercel)
601. ⏭ Hinweis „Mitglieder ohne 2FA“ (GitHub Org `filter=2fa_disabled`, nur Admins). — `ClientGitHub.swift` — Sicherheitslücke — M — Mac — OrgHygiene und deploys org-hygiene decken es ab; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
602. ✅ Reine Logik Zählung ohne Namen. — `ProviderRole.swift` — Datenschutz — S — Cloud — OrgHygiene, ProviderAccess.countByRole
603. ⏭ Org-Einstellung „2FA erforderlich“ lesen und anzeigen. — `ClientGitHub.swift` — Compliance — S — Mac — deploys org-hygiene zeigt es; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
604. ⏭ Org-Einstellung „Basisrechte der Mitglieder“ (read/write/admin) anzeigen, Warnung bei write/admin. — `ClientGitHub.swift` — Least Privilege — S — Mac — deploys org-hygiene zeigt es; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
605. ⏭ Externe Mitarbeiter (outside collaborators) mit Zugriff auf Deploy-Repos zählen. — `ClientGitHub.swift` — Risiko — M — Mac — deploys org-hygiene zählt sie; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
606. ⏭ Sicherheits-Übersicht „Org-Hygiene“ (2FA, Basisrechte, Owner-Zahl, externe). — neu `OrgHygieneView` — Admin auf dem Sprung — M — Mac — die Übersicht ist deploys org-hygiene; eine iPhone-Ansicht braucht hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
607. ✅ Reine Logik Org-Hygiene-Bewertung mit Punkten. — neu `OrgHygiene.swift` — testbar — S — Cloud — OrgHygiene.swift
608. ✅ CLI `deploys org-hygiene` (gh api) mit gleicher Bewertung. — neu `lib/x-org-hygiene.sh` — Mac und Handy gleich — M — Cloud — deploys org-hygiene
609. ✅ Fixtures für Org-Hygiene (JSON-Antworten erfunden). — `tests/fixtures` — Tests ohne Netz — S — Cloud — ios/Tests/fixtures/org-hygiene
610. ✅ Doku zu Org-Hygiene mit Begründung je Punkt. — Doku — Verständnis — S — Cloud — docs/TEAM.md (Warum jeder Punkt)
611. ⏭ Deploy-Schlüssel (Deploy Keys) der Repos zählen und Alter zeigen. — `ClientGitHub.swift` — vergessene Schlüssel — M — Mac — deploys repo-access zählt sie (ProviderAccess.deployKeys); hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
612. ⏭ Repo-Webhooks zählen, unbekannte Ziele hervorheben (nur Hostnamen). — `ClientGitHub.swift` — Datenabfluss-Risiko — M — Mac — deploys repo-access zeigt sie (ProviderAccess.foreignHosts); hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
613. ✅ Reine Logik Webhook-Host-Liste gegen erlaubte (Teamdatei `allowedWebhookHosts`). — neu — testbar — S — Cloud — ProviderAccess.foreignHosts, allowedWebhookHosts
614. ✅ CLI `deploys repo-check` um Webhooks/Deploy-Keys erweitern (falls nicht vorhanden). — `lib/x-repo-check.sh` — gleich — S — Cloud — als eigener Befehl deploys repo-access (Deploy-Schlüssel, Webhook-Hosts, Apps)
615. ⏭ Installierte GitHub-Apps mit Repo-Zugriff zählen. — `ClientGitHub.swift` — Lieferketten-Risiko — S — Mac — deploys repo-access zählt sie (ProviderAccess.appCounts); hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
616. ⏭ Branch-Schutz des Produktionszweigs je Repo anzeigen (Reviews, Status-Checks, Force-Push verboten). — `ClientGitHub.swift` — Change-Kontrolle — M — Mac — BranchProtection und deploys branch-protection decken es ab; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
617. ✅ Reine Logik Branch-Schutz-Bewertung (grün: ≥1 Review, Checks, kein Force-Push, Admins eingeschlossen). — neu `BranchProtection.swift` — testbar — S — Cloud — BranchProtection.swift
618. ✅ CLI `deploys branch-protection` existiert (x-branch-protection): gleiche Bewertung in Swift spiegeln, gemeinsame Fixtures. — `ios/Tests/fixtures` — Gleichstand — S — Cloud — ios/Tests/fixtures/branch-protection
619. ⏭ Rulesets (neue GitHub-Regeln) zusätzlich zu Branch-Schutz lesen. — `ClientGitHub.swift` — moderne Repos — M — Mac — hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden; die CLI prüft Branch-Schutz
620. ✅ Reine Logik Ruleset-Antwort → gleiche Bewertung. — `BranchProtection.swift` — testbar — S — Cloud — BranchProtection.swift liest rules/branches
621. ⏭ Signierte Commits Pflicht? Anzeige, ob wartende Commits verifiziert sind (`verification.verified`). — `PendingInfo.swift` — Herkunft — S — Mac — ProviderAccess.unsignedCount steht, die CLI sperrt (requireSignedCommits); hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
622. ✅ Reine Logik Zählung unsignierter Commits im wartenden Stand. — `PendingInfo.swift` — testbar — S — Cloud — ProviderAccess.unsignedCount
623. ✅ Teamdatei `requireSignedCommits`: Deploy-Sperre bei unsignierten. — Schema, `Approvals.swift`, `lib/team.sh` — Lieferkette — M — Cloud — Schema, ProviderAccess.signedRefusal, lib/team.sh über identity_signed_ok
624. ⏭ Hinweis bei Commits von unbekannten Autoren (nicht Org-Mitglied). — `PendingInfo.swift` — Risiko — S — Mac — ProviderAccess.outsideAuthors steht; hier kein swiftc, der Abruf muss gegen echte Antworten auf einem Mac mit Xcode geprüft werden
625. ⏭ Commit-Autor vs. Committer unterschiedlich (Web-Merge ok, sonst Hinweis)? ⏭ zu viele Fehlalarme. — — — — —
626. ✅ Doku: SSO-Sitzungen gelten nicht für API-Tokens; was Firmen tun müssen. — `docs/KEYS.md` — Klarheit — S — Cloud — docs/KEYS.md
627. ✅ Identitäts-Wechsel erkennen (anderes Login als beim letzten Mal) → Hinweis + Audit. — `KeyHealth.swift` — Kontoverwechslung — S — Cloud — AccountIdentity.changed, AuditLog identity.changed
628. ⏭ Login-Anzeige im Deploy-Dialog („als dev-one“). — `Asks.swift` — richtige Identität — S — Mac — Rollen und Login im Deploy-Dialog baut #2285 (Ideen 74 B), nicht doppelt
629. ✅ „by“ im Audit-Log = Login zum Zeitpunkt der Aktion (nicht später nachgeschlagen). — `AuditLog.swift` — korrekt — S — Cloud — AuditLog.Entry.by beim Schreiben
630. ✅ Teamdatei `phoneUsers` (nur diese Logins dürfen vom Handy deployen). — Schema — kleiner Kreis — S — Cloud — Roles.phoneAllowed
631. ✅ Test: Login nicht in `phoneUsers` → Beobachter. — Tests — korrekt — S — Cloud — roles-tests.swift
632. ⏭ Passkeys für App-Sperre? ⏭ Face ID/Gerätecode reichen; Passkeys gehören zu Websites. — — — — —
633. ✅ Mitglied gerade entfernt (403 nach Erfolg) → „Zugang entzogen?“-Hinweis und Daten-Cache leeren. — `KeyHealth.swift` — Offboarding wirkt sofort — S — Cloud — AccountIdentity.accessLost, AuditLog access.lost
634. ✅ Reine Logik: Cache-Löschung bei Zugangsverlust je Konto. — `HistoryCache.swift` — testbar — S — Cloud — AccountIdentity.cacheKeysToClear
635. ✅ Doku: Managed Apple ID und iCloud-Keychain-Kopplung (verwaltete IDs haben ggf. kein iCloud Keychain) – Alternative QR. — `docs/MDM.md` — Firmengeräte — S — Cloud — docs/IPHONE.md (Firmen-iPhones)
636. ⏭ Erkennen, dass iCloud Keychain nicht verfügbar ist, und QR anbieten. — `ConnectMac.swift` — Firmengeräte — S — Mac — iOS meldet nicht verlässlich, ob der iCloud-Schlüsselbund an ist; docs/IPHONE.md empfiehlt dafür den QR-Code
637. ✅ Benutzer-Einschreibung (BYOD, User Enrollment): verwaltete App in getrenntem Volume – Doku, was das für Schlüssel heißt. — `docs/MDM.md` — BYOD — S — Cloud — docs/IPHONE.md
638. ✅ Hinweis im BYOD-Fall: private Kopplung zum privaten Mac unterbinden (`allowMacLink=false` empfehlen). — Doku — Datentrennung — S — Cloud — docs/IPHONE.md
639. ✅ Konto-Etikett aus Teamdatei (`displayName`) statt manuell. — Schema — einheitlich — S — Cloud — identities.displayName, Roles.shown
640. ⏭ Org-Avatar? ⏭ Bildabruf von fremden Hosts (avatars.githubusercontent.com) verboten. — — — — —
641. ⏭ Rollenanzeige je Projekt im Detail mit Quelle (Team @org/release). — `ProjectDetail.swift` — Transparenz — S — Mac — Rollenanzeige je Projekt baut #2285 (Ideen 74 B), nicht doppelt
642. ✅ Notfall-Zugang (Break-Glass) nur für Rolle `admin` oder Team in `breakGlassTeams`. — Schema, `Roles.swift` — kontrolliert — S — Cloud — breakGlassTeams, Roles.mayBreakGlass
643. ✅ CLI `--force` ebenso an `breakGlassTeams` binden (optional). — `lib/team.sh` — Gleichstand — M — Cloud — identity_force_ok in team_gate
644. ✅ Doku: Rollen-Matrix (Aktion × Rolle) als Tabelle. — `docs/TEAM.md` — Prüfer — S — Cloud — docs/TEAM.md
645. ✅ Prüfung: Rollen-Matrix in Doku = `Roles.swift`-Tabelle. — `scripts/check-roles.py` — Konsistenz — S — Cloud — scripts/check-roles.py
646. Rollen-Matrix als JSON (`docs/roles.json`) als gemeinsame Quelle für CLI, App und Doku. — neu — eine Wahrheit — M — Cloud
647. Swift-Test liest `docs/roles.json` und vergleicht mit `Roles.swift`. — `ios/Tests` — Konsistenz — S — Cloud
648. Bash liest `docs/roles.json` mit jq für `deploys team whoami`. — `lib/team.sh` — Konsistenz — S — Cloud
649. Hinweis an Nutzer, wenn Rolle sich ändert („Du bist jetzt Beobachter für shop“). — `NotePlan.swift` — keine Verwirrung — S — Cloud
650. ✅ Rollenwechsel bei laufender Bestätigung (Deploy-Dialog offen) → Dialog schließen. — `Asks.swift` — keine Altrechte — S — Mac
651. Reine Logik Rechteprüfung unmittelbar vor dem POST (nicht nur beim Anzeigen). — `Roles.swift`/`LiveDeploy` — TOCTOU — S — Cloud
652. Test: Rechte entzogen zwischen Anzeige und Bestätigung → kein POST. — Tests — korrekt — S — Cloud
653. Doku `SECURITY-MODEL.md`: Rolle ist UI-Schranke, echte Grenze ist der Anbieter. — Doku — Ehrlichkeit — S — Cloud
654. Firmen-Kennzeichnung im App-Icon? ⏭ alternatives Icon für verwaltete Geräte (rotes Band) — kleine Hilfe, Mac. — Views — Unterscheidung privat/Firma — S — Mac
655. Verwaltete Geräte: Demo-Modus aus und Hinweis. — `ManagedConfig.swift` — Klarheit — S — Cloud
656. ✅ Konto-Beschränkung `githubOrgs`: Repos anderer Orgs werden nicht abgefragt (nicht nur ausgeblendet). — `ClientGitHub.swift` — weniger Daten — S — Mac
657. Reine Logik Repo-Filter nach Org (Groß/Klein egal). — `AccountScope.swift` — testbar — S — Cloud
658. Teamdatei in privatem Repo zentral (`teamFileRepo`) mit Fallback auf Repo-Datei? Regel: zentral gewinnt, Repo darf nur verschärfen. — `TeamFile.swift`, `lib/team.sh` — Firmenpolicy — M — Cloud
659. CLI-Unterstützung für `DEPLOYS_TEAM_FILE_REPO` (gleiches Prinzip). — `lib/team.sh` — Gleichstand — M — Cloud
660. Tests für zentrale + Repo-Datei-Zusammenführung (bash und Swift, gleiche Fixtures). — Tests — Gleichstand — M — Cloud

## I. Netzwerk und Datenfluss

661. ✅ Datenflussdiagramm als Text-Tabelle (Quelle, Ziel, Daten, Zweck, Schutz) für iPhone. — `docs/SECURITY-MODEL.md` — Datenschutz-Folgenabschätzung — S — Cloud — docs/IPHONE-DATA.md
662. ✅ Prüfung: jede API-Route im Code steht in der Tabelle (Python sammelt Pfade aus `get(`/`post(`). — neu `ios/Tests/check-routes.py` — vollständige Doku — M — Cloud — ios/Tests/check-gates.py (Regel routes)
663. ✅ Liste der Schreib-Aufrufe (POST/PATCH/DELETE) mit Ort und Bestätigung. — Doku + Prüfung — Audit „was kann die App ändern“ — S — Cloud — Tabelle in docs/IPHONE-DATA.md, Spalte „Asks first“
664. ✅ Prüfung: jeder Schreib-Aufruf liegt in einer Funktion, die Face ID verlangt (Aufrufgraph grob). — `check-gates.py` — Regel — M — Cloud — vorhanden: check-security.py Regel faceid
665. ✅ Netzwerk-Protokoll in der App (letzte 200 Aufrufe: Host, Pfad ohne IDs, Status, Dauer; keine Header). — neu `NetLog.swift` — Transparenz, Support — M — Cloud — NetLog.swift (200 Aufrufe im Speicher), in HTTP.send eingehängt
666. ✅ Reine Logik Pfad-Normalisierung (IDs → `:id`). — `NetLog.swift` — Datenminimierung — S — Cloud — NetLog.normalize (:id, :name, ohne Query)
667. ✅ Netzwerk-Protokoll-Ansicht. — Views — Support — S — Mac — AppData → Diagnose → „Netzwerk-Protokoll“ (NetLog.report)
668. ✅ Netzwerk-Protokoll im Diagnose-Paket (normalisiert). — `Diagnostics.swift` — Support — S — Cloud — Diagnostics.Facts.network = NetLog.report
669. ✅ Datenmenge je Anbieter und Tag (Bytes) anzeigen. — `NetLog.swift` — Mobilfunk-Budget — S — Cloud — NetLog.bytesPerHostAndDay, Zeile „Bytes <Tag>“ in der Diagnose
670. ✅ Nur WLAN für Hintergrundabruf (Option, MDM). — `KeepAlive.swift` — Kosten/Policy — S — Mac — Schalter „Hintergrund nur im WLAN“ (backgroundWifiOnly), NetGuard.backgroundAllowed
671. ⏭ Roaming: Hintergrundabruf aus (Option). — `KeepAlive.swift` — Kosten — S — Mac — iOS meldet Roaming nicht; teure Netze deckt „nur WLAN“ (isExpensive) ab
672. ✅ Proxy-Erkennung (System-Proxy aktiv) im Diagnose-Text. — `Diagnostics.swift` — Support in Firmennetzen — S — Mac — Diagnose-Zeile „Proxy on the device“ (NetGuard.proxyOn)
673. ✅ Fehlertext bei TLS-Inspektion („Zertifikat einer Firmen-CA“). — `FailureHint.swift` — klare Ursache — S — Cloud — NetGuard.tlsHint (-1202 → Firmen-Proxy mit TLS-Prüfung, Hosts genannt), in explain()
674. ✅ Zeitüberschreitungen je Anbieter konfigurierbar per MDM (langsame Firmen-Proxys). — `ManagedConfig.swift` — Stabilität — S — Cloud — MDM requestTimeoutSeconds (10–120) → HTTP.timeout
675. ✅ Wiederholungen mit Backoff und Jitter (Lesen), nie automatisch für Schreib-Aufrufe. — `Clients.swift` — Robustheit ohne Doppel-Deploy — S — Cloud — NetGuard.backoff mit Jitter; nur GET/HEAD
676. ✅ Reine Logik Backoff (Grenzen, Retry-After-Header). — `Clients.swift` — testbar — S — Cloud — NetGuard.backoff (Grenzen, Retry-After) getestet
677. ✅ Test: POST wird nie automatisch wiederholt. — Tests — Regel — S — Cloud — NetGuard.mayRetry getestet; check-gates verlangt es in Clients.swift
678. ✅ `Retry-After` und `X-RateLimit-Reset` respektieren. — `Clients.swift` — fair — S — Cloud — vorhanden (HTTP.retryAfter) und in NetGuard.backoff
679. ✅ User-Agent ohne Gerätedaten (nur „DeployCenter-iOS/<Version>“). — `Clients.swift` — Datenschutz — S — Cloud — vorhanden: Clients.swift
680. ✅ Prüfung: User-Agent-Format. — `check-hosts.py` — Regel — S — Cloud — check-gates.py
681. ✅ Kein Cookie-Speicher (ephemeral URLSession). — `Clients.swift` — keine Spuren — S — Cloud — vorhanden: ephemeral
682. ✅ Prüfung: URLSession-Konfiguration `ephemeral` oder Cache aus. — `check-gates.py` — Regel — S — Cloud — check-gates.py
683. ✅ URL-Cache für API-Antworten aus (Daten liegen sonst unverschlüsselt im Cache-Ordner?) – eigener Cache mit Schutzklasse. — `HistoryCache.swift` — Datenschutz — S — Mac — ephemeral ohne Disk-Cache; eigene Caches mit Schutzklasse (vorhanden)
684. ✅ Hintergrund-URLSession nicht für API (Daten in System-Daemons). — `KeepAlive.swift` — Datenschutz — S — Cloud — check-gates.py
685. ✅ Doku: welche Daten über welches Netz (Mobilfunk, WLAN) gehen – Firmen-Policy. — Doku — Klarheit — S — Cloud — docs/IPHONE-DATA.md
686. ✅ Doku: keine Telemetrie, kein Server von uns (bestätigt durch check-hosts). — `docs/SECURITY-MODEL.md` — Vertrauen — S — Cloud — docs/IPHONE-DATA.md
687. ✅ Datenschutz-Etikett App Store (Data Not Collected) mit check-privacy gekoppelt (vorhanden) – Hinweis auf Doku. — Doku — Vertrauen — S — Cloud — docs/PRIVACY-ENTERPRISE.md
688. ✅ Per-App-VPN-kompatibel (keine Sonderbehandlung nötig) – getestet beschreiben. — `docs/MDM.md` — IT-Fragen — S — Cloud — docs/IPHONE-DATA.md (statt MDM.md)
689. ✅ IPv6-only-Netze (Apple-Anforderung) – keine IP-Literale im Code (Prüfung). — `check-hosts.py` — Regel — S — Cloud — check-gates.py
690. ✅ DNS-over-HTTPS-Profile per MDM unterstützt (nichts zu tun) – Doku. — `docs/MDM.md` — IT-Fragen — S — Cloud — docs/IPHONE-DATA.md
691. ✅ Offline-Modus für Flugzeug: Cache mit Alter, keine Fehlerflut. — vorhanden Offline-Banner; Policy-Prüfungen offline fail closed. — S — Cloud — vorhanden: Offline-Banner, Liste aus Background.loadLast mit Alter
692. ✅ Datenresidenz: welche Anbieter-Regionen (Vercel/Render) – App ändert nichts, Doku verweist. — Doku — Fragen der Rechtsabteilung — S — Cloud — docs/IPHONE-DATA.md, PRIVACY-ENTERPRISE.md
693. ✅ Export von Daten nur in verwaltete Apps (`Managed Open In`) – Hinweis in Teilen-Blatt? iOS regelt; App nutzt Standard-Teilen. — Doku — Datenabfluss — S — Cloud — docs/IPHONE-DATA.md
694. ✅ Mitteilungen über APNs enthalten keine Daten von uns (lokale Mitteilungen) – Doku. — Doku — Datenschutz — S — Cloud — docs/IPHONE-DATA.md
695. ✅ Live Activities ohne Push-Token (lokal aktualisiert) – Doku. — Doku — Datenschutz — S — Cloud — docs/IPHONE-DATA.md
696. ✅ Prüfung: kein `registerForRemoteNotifications` im Code. — `check-gates.py` — Regel — S — Cloud — check-gates.py (auch pushType: nil)
697. ✅ Netzwerkzugriff nur nach Einrichtung (vor dem ersten Schlüssel keinerlei Aufruf). — `PhoneStore.swift` — Datenschutz — S — Cloud — vorhanden: loadVercel/loadRender enden ohne Schlüssel mit nil
698. ✅ Test: ohne Schlüssel keine Client-Erzeugung. — Tests — Regel — S — Cloud — check-gates-Regel: die Loader beginnen mit guard let … else { return nil }
699. ✅ Statusseiten-Links (vorhanden) nur öffnen, nie abrufen. — Prüfung — Regel — S — Cloud — check-gates.py
700. ✅ Doku: Firewall-Regeln für Mac-Seite (CLI-Hosts) getrennt von iPhone. — Doku — IT — S — Cloud — docs/IPHONE-DATA.md
701. ✅ Abruf-Intervall per MDM begrenzen (mindestens 5 min im Vordergrund-Auto-Refresh). — `ManagedConfig.swift` — API-Kontingent des Teams — S — Cloud — MDM minRefreshMinutes → NetGuard.refreshInterval in refreshOnReturn
702. ⏭ Team-weites API-Kontingent schonen: Hinweis, wenn dieses Gerät > 30 % des Limits nutzt. — `KeyHealth.swift` — Fairness — S — Cloud — Rate-Limits gelten je Schlüssel und Anbieter; den Anteil dieses Geräts am Team kann die App nicht messen
703. ✅ ETag-Nutzung für GitHub (vorhanden?) auch für Teamdatei und Org-Abfragen. — `ClientGitHub.swift` — Kontingent — S — Mac — vorhanden: ETags in Clients.swift; Teamdatei und Org kommen vom Mac-Snapshot, das iPhone fragt sie nicht ab
704. ✅ Antwortgrößen begrenzen (z. B. 5 MB) gegen Speicher-Angriffe. — `Clients.swift` — Robustheit — S — Cloud — NetGuard.maxBytes 8 MB (auch Content-Length) in HTTP.send
705. ✅ Reine Logik Größenprüfung vor JSON-Decodierung. — `Clients.swift` — testbar — S — Cloud — NetGuard.tooLarge
706. ✅ Test: übergroße Antwort → Fehler statt Absturz. — Tests — Robustheit — S — Cloud — privacy-net-tests.swift
707. ✅ Redirects nur auf denselben Host folgen (API). — `Clients.swift` — Schlüssel nicht umleiten — S — Cloud — RedirectGuard (URLSessionTaskDelegate) mit NetGuard.followRedirect
708. ✅ Test: Redirect auf fremden Host wird nicht verfolgt (Delegate-Logik als reine Funktion). — Tests — Sicherheit — S — Cloud — privacy-net-tests.swift
709. ✅ Authorization-Header beim Redirect entfernen (falls doch). — `Clients.swift` — Sicherheit — S — Cloud — NetGuard.redirectHeaders, RedirectGuard entfernt Authorization
710. ✅ Log-Links (Vercel-Build-Log über API) nie mit Token in URL teilen. — `BuildLogView` — Sicherheit — S — Cloud — check-gates-Regel: kein Token-Parameter in URLs in ios/App
711. ⏭ Preview-URLs teilen: Hinweis, wenn Preview geschützt/öffentlich. — `PreviewListView` — Datenschutz — S — Mac — Mac: den Schutzstatus einer Preview liefert die Listen-API nicht; ohne ihn wäre der Hinweis geraten
712. ✅ Vercel-Share-Links (Protection Bypass) nie erzeugen, nur Hinweis. — Doku — Sicherheit — S — Cloud — docs/IPHONE-DATA.md (App erzeugt nie Share-Links)
713. ✅ Datenfluss Widgets ↔ App Group: nur Snapshot, Größe begrenzt (Prüfung). — `check-gates.py` — Regel — S — Cloud — DeploySnapshot.maxBytes 2 MB beim Lesen; check-gates prüft es
714. ✅ Siri-Daten verlassen Gerät? Antworten lokal – Doku. — Doku — Datenschutz — S — Cloud — docs/IPHONE-DATA.md
715. ✅ Spotlight-Index lokal, nicht in iCloud – Doku und `isEligibleForSearch` lokal. — Doku — Datenschutz — S — Cloud — docs/IPHONE-DATA.md; Activities mit isEligibleForSearch = false (vorhanden)
716. ✅ Handoff überträgt nur Projekt-ID – Doku. — Doku — Datenschutz — S — Cloud — docs/IPHONE-DATA.md
717. ✅ Prüfung (Python): `userInfo` von NSUserActivity enthält nur erlaubte Schlüssel. — `check-gates.py` — Regel — S — Cloud — check-gates.py
718. ✅ Doku: iCloud-Keychain-Kopplung ist Ende-zu-Ende verschlüsselt (Apple), Firmen können sie verbieten. — `docs/MDM.md` — IT — S — Cloud — docs/IPHONE-DATA.md
719. ✅ Kopplungs-Daten-Größe begrenzt und geprüft (PhoneLink decodiert nur bekannte Felder). — vorhanden; Test für Übergröße — S — Cloud — PhoneLink.maxItemBytes (1 MB) vor jedem Decode; check-gates-Regel
720. ✅ Doku: Netzwerk-Ausnahmen keine (ATS voll) – Prüfung check-ats. — Doku — Regel — S — Cloud — docs/IPHONE-DATA.md; ATS-Prüfung vorhanden (check-security.py)
721. ✅ Tabelle „Daten auf dem Gerät“ (Art, Ort, Schutzklasse, Löschung). — `docs/SECURITY-MODEL.md` — DSFA — S — Cloud — docs/IPHONE-DATA.md
722. ✅ Prüfung: Tabelle nennt jede `UserDefaults`-Taste (Python sammelt `forKey:`). — `scripts/check-device-data.py` — vollständig — M — Cloud — scripts/check-device-data.py
723. ✅ App-Group-Inhalt dokumentiert (Snapshot, Widget-Filter). — Doku — DSFA — S — Cloud — docs/IPHONE-DATA.md
724. ✅ Daten-Löschfristen: Cache 30 Tage, Mitteilungsverlauf 30 Tage (vorhanden), Audit-Log nach Policy. — Doku — Speicherbegrenzung — S — Cloud — docs/IPHONE-DATA.md (Verlauf 30 Tage, 7/30/90, MDM retentionDays)
725. ✅ Reine Logik Löschfristen zentral (`Retention.swift`). — neu — testbar — S — Cloud — Retention.swift
726. ✅ Löschung beim Start ausführen und im Audit-Log zählen. — `Retention.swift` — Nachweis — S — Cloud — HistoryCache.prune beim Start (AppDelegate); Retention.Report.entry liefert den Audit-Eintrag data.deleted
727. ✅ Doku: Backups (iCloud-Backup enthält App-Daten außer ThisDeviceOnly-Schlüssel). — `docs/SECURITY-MODEL.md` — Klarheit — S — Cloud — docs/IPHONE-DATA.md
728. ✅ Caches vom Backup ausschließen (`isExcludedFromBackup`). — `HistoryCache.swift` — weniger Kopien — S — Mac — vorhanden: last-projects, failed-logs, snapshot
729. ✅ Prüfung: Cache-Ordner gesetzt mit Backup-Ausschluss. — `check-gates.py` — Regel — S — Cloud — check-gates.py (Regel backup)
730. ⏭ Audit-Log im Backup? Policy-Schalter (Standard: ja, damit Nachweis überlebt). — `AuditLog.swift` — Abwägung — S — Cloud — die App führt kein Audit-Log als Datei; Nachweise kommen aus dem Team-Journal des Macs
731. ✅ Doku: Gerätewechsel – was mitkommt (Einstellungen, Audit-Log über Backup), was nicht (Schlüssel). — `docs/IPHONE.md` — Erwartung — S — Cloud — docs/IPHONE-DATA.md (statt IPHONE.md)
732. ✅ Netzwerkfehler-Klassen in Diagnose (DNS, TLS, Zeitüberschreitung, HTTP). — `Diagnostics.swift` — Support — S — Cloud — NetLog.failuresByKind in der Diagnose
733. ✅ Reine Logik URLError-Code → Klasse. — `FailureHint.swift` — testbar — S — Cloud — NetGuard.kind(urlErrorCode:)
734. ✅ Doku Fehlersuche im Firmennetz (Proxy, TLS-Inspektion, Captive Portal). — `docs/TROUBLESHOOTING.md` — Selbsthilfe — S — Cloud — docs/TROUBLESHOOTING.md#iphone-in-a-company-network
735. ✅ Captive-Portal-Erkennung (HTML statt JSON) → Hinweis „Anmeldung im WLAN nötig“. — `Clients.swift` — häufiger Fall — S — Cloud — NetGuard.captivePortal in HTTP.send, Text „im WLAN anmelden“
736. ✅ Test: HTML-Antwort mit 200 → Captive-Portal-Fehler. — Tests — korrekt — S — Cloud — privacy-net-tests.swift
737. ✅ Kein Abruf, wenn „Datensparmodus“ aktiv (`constrainedNetworkAccess`), außer Vordergrund. — `KeepAlive.swift` — Nutzerwunsch — S — Mac — NetGuard.backgroundAllowed: kein Hintergrundabruf im Datensparmodus (isConstrained)
738. ✅ Doku: Datenverbrauch typisch (pro Abruf, pro Tag). — Doku — IT-Planung — S — Cloud — docs/IPHONE-DATA.md
739. ✅ Zählung „Aufrufe pro Abruf“ in Diagnose. — `NetLog.swift` — Optimierung — S — Cloud — NetLog.beginRefresh je Ladevorgang, „Calls per refresh“ in der Diagnose
740. ⏭ Ziel „höchstens N Aufrufe pro Abruf bei M Projekten“ als Test mit Fake-Backend. — Tests — Kontingent — M — Cloud — braucht das Fake-Backend von ios/test.sh auf einem Mac; die Zahl misst jetzt NetLog.callsPerRefresh in jeder Diagnose

## J. Datenschutz (DSGVO) und Datenminimierung

741. ✅ Verzeichnis der Verarbeitungstätigkeiten (Art. 30) als Vorlage für Firmen, die die App einsetzen. — `docs/PRIVACY-ENTERPRISE.md` (neu, en/de) — Rechtsabteilung — M — Cloud — docs/PRIVACY-ENTERPRISE.md
742. ✅ DSFA-Vorlage (Datenschutz-Folgenabschätzung) mit Risiken und Maßnahmen. — Doku — Rechtsabteilung — M — Cloud — docs/PRIVACY-ENTERPRISE.md
743. ✅ Personenbezogene Daten in der App benennen: Commit-Autoren, Logins, E-Mail-Domains, Commit-Texte. — Doku — Transparenz — S — Cloud — docs/PRIVACY-ENTERPRISE.md
744. ✅ Option „Autorennamen verbergen“ (nur Initialen). — `PendingInfo.swift` — Datenminimierung — S — Cloud — Schalter „Autoren als Initialen“ (hideAuthors), PrivacyMode.shownAuthor
745. ✅ Reine Logik Initialen aus Namen (Unicode-sicher). — neu `Pseudonym.swift` — testbar — S — Cloud — Pseudonym.initials (Graphem-sicher)
746. ⏭ Option „Commit-Texte nicht speichern“ (nur anzeigen, kein Cache). — `HistoryCache.swift` — Datenminimierung — S — Cloud — Commit-Texte stehen nur im Deploy-Verlauf; dessen Aufbewahrung (7/30/90 Tage, MDM retentionDays) und „Alles löschen“ decken das ab
747. ✅ Pseudonymisierung in Exporten (Autoren → `Person 1`, stabil je Export). — `Pseudonym.swift` — Weitergabe an Dritte — S — Cloud — Pseudonym.Map/rows (Person 1, je Export neues Salz)
748. ✅ Test: gleiche Person → gleiches Pseudonym im Export, verschiedene Exporte → anderes Salz. — Tests — korrekt — S — Cloud — privacy-net-tests.swift
749. ✅ Auskunft (Art. 15): „Was weiß die App über mich?“ – Liste der lokal gespeicherten Daten. — neu `DataInventory.swift` — Betroffenenrechte — M — Cloud — AppData → „Was diese App speichert“ (DataInventory.report)
750. ✅ Löschung (Art. 17): „Alles löschen“ (vorhanden teilweise) vollständig mit Bericht. — `Wipe.swift` — Betroffenenrechte — S — Cloud — „Alle Schlüssel entfernen“ meldet, was entfernt wurde (DataInventory.deletedText)
751. ✅ Datenübertragbarkeit: Einstellungen + Notizen als JSON (vorhanden) – Notizen enthalten? prüfen und ergänzen. — `SettingsFile.swift` — Rechte — S — Cloud — vorhanden: SettingsFile.projectNotes
752. ✅ Doku: App ist kein Auftragsverarbeiter (kein Server); Anbieter sind es. — Doku — Rechtsklarheit — S — Cloud — docs/PRIVACY-ENTERPRISE.md
753. ✅ Notizen je Projekt: Hinweis, keine personenbezogenen Daten Dritter einzutragen. — `NoteSection` — Datenminimierung — S — Mac — Hinweis in der Fußzeile von NoteSection
754. ✅ Mitteilungsverlauf ohne Commit-Autoren. — `NoteInbox` — Datenminimierung — S — Cloud — vorhanden: Mitteilungstexte nennen keine Autoren
755. ✅ Diagnose ohne Logins (vorhanden) – Test. — Tests — Absicherung — S — Cloud — Test in ios/Tests/privacy-net-tests.swift
756. ✅ Teilen von Build-Logs: Maskierung von E-Mail-Adressen zusätzlich zu Schlüsseln (Option). — `LogMask.swift` — Datenschutz — S — Cloud — LogMask maskiert E-Mails schon immer ([email], außer GitHub-No-Reply und git@)
757. ✅ Reine Logik E-Mail-Maskierung (`a***@domain`). — `LogMask.swift` — testbar — S — Cloud — LogMask-Regel E-Mail (statt a***@domain ganz [email], wie af_mask)
758. ✅ CLI `af_mask` bekommt dieselbe Option (`--emails`), Fixture gemeinsam. — `deploys`, `ios/Tests/fixtures` — Gleichstand — M — Cloud — af_mask maskiert E-Mails schon immer; gemeinsame Vorlage ios/Tests/fixtures/pii-in.txt/pii-out.txt (tests/x/mask-pii.sh)
759. ✅ IP-Adressen in Logs maskieren (Option). — `LogMask.swift` + CLI — Datenschutz — S — Cloud — LogMask.maskIPs (Einstellung, MDM maskIPs) und DEPLOYS_MASK_IPS; gemeinsame Vorlage pii-in/out
760. ✅ Test-Fixtures für E-Mail/IP-Maskierung (erfundene Werte, RFC 5737/2606-Adressen). — `ios/Tests/fixtures` — Tests — S — Cloud — ios/Tests/fixtures/pii-in.txt, pii-out.txt (RFC 5737/3849/2606)
761. ✅ Aufbewahrung des Verlaufs-Caches einstellbar (7/30/90 Tage). — `Retention.swift` — Speicherbegrenzung — S — Cloud — Einstellungen: Deploy-Verlauf behalten 7/30/90 Tage (historyRetentionDays)
762. ✅ Datenschutzerklärung der App um Enterprise-Abschnitt ergänzen (MDM-Feedback, Audit-Log lokal). — `site/` Datenschutzseite — Transparenz — S — Cloud — site/privacy.html, site/datenschutz.html
763. ✅ Prüfung: Datenschutzseite erwähnt jede Datenart aus `DataInventory`. — `scripts/check-privacy-page.py` — Konsistenz — M — Cloud — scripts/check-privacy-page.py (privacy.html und datenschutz.html nennen jede Art aus DataInventory)
764. Kinder-/Jugendschutz? ⏭ nicht relevant (Entwickler-Werkzeug). — — — — —
765. Einwilligung für Hintergrundabruf? ⏭ keine Datenübertragung an uns; iOS-Berechtigungen reichen. — — — — —
766. ✅ Datenschutz-Kurzinfo beim ersten Start (eine Karte, „bleibt auf dem Gerät“). — `SetupGuideView.swift` — Vertrauen — S — Mac — Karte im Verbindungsschritt der Einrichtung
767. ✅ Text der Kurzinfo zentral, en/de. — `GuideCards.swift` — Pflege — S — Cloud — DataInventory.shortInfo
768. ✅ Mitarbeiterüberwachung vermeiden: Statistiken je Person standardmäßig aus (Betriebsrat). — `InsightsLogic.swift` — Mitbestimmung — S — Cloud — es gibt keine Statistik je Person; Doku in PRIVACY-ENTERPRISE.md
769. ✅ Doku-Hinweis Betriebsrat/Mitbestimmung (§ 87 BetrVG) zu Auswertungen je Person. — Doku — DE-Firmen — S — Cloud — docs/PRIVACY-ENTERPRISE.md
770. ✅ Auswertungen je Person nur aggregiert ab 5 Personen (k-Anonymität). — `InsightsLogic.swift` — Datenschutz — S — Cloud — KAnon.perPerson (ab 5 Personen); die App zeigt bisher keine Zahlen je Person
771. ✅ Reine Logik k-Schwelle. — `InsightsLogic.swift` — testbar — S — Cloud — KAnon, getestet
772. ✅ CLI-Berichte (`digest --by-owner`) mit gleicher Schwelle optional. — `lib/digest.sh` — Gleichstand — S — Cloud — `deploys digest --by-owner --min-group 5` bzw. DEPLOYS_MIN_GROUP (owners_kgroup)
773. ✅ Löschung einzelner Mitteilungen im Verlauf. — `NoteInboxView` — Kontrolle — S — Mac — vorhanden: Wischen zum Löschen in NoteInboxView
774. ✅ Export der Notizen löscht Formatierungen nicht – Test. — Tests — korrekt — S — Cloud — Test in ios/Tests/main.swift („notes keep their formatting“)
775. ✅ Spotlight-Index-Inhalt minimal (Name, Plattform; kein Commit-Text). — `PhoneStore.swift` — Datenschutz — S — Cloud — vorhanden: Name, Plattform, Domain
776. ✅ Prüfung Spotlight-Attribute. — `check-gates.py` — Regel — S — Cloud — check-gates.py (Regel spotlight)
777. ✅ App-Switcher-Schutz auch ohne Sperre (Option „immer verdecken“). — `LockCover` — Schulterblick — S — Mac — Schalter „Im App-Umschalter immer verdecken“ (alwaysCover, PrivacyShield)
778. ✅ Bildschirm „Datenschutz“ in Einstellungen mit allen Schaltern gebündelt. — `SettingsView.swift` — Übersicht — S — Mac — Abschnitt „Schutz“ in den Einstellungen bündelt die Schalter
779. ✅ Doku: Speicherorte und Verschlüsselung (Data Protection Klassen) in einfacher Sprache. — Doku — Vertrauen — S — Cloud — docs/IPHONE-DATA.md
780. ✅ Datenschutz-Prüfliste für Release (neue Daten? Doku? Manifest?). — `docs/RELEASING.md` — Prozess — S — Cloud — docs/RELEASING.md
781. ✅ Prüfung: neue `Codable`-Strukturen in Cache-Dateien sind in `DataInventory` gelistet. — `check-device-data.py` — vollständig — M — Cloud — check-privacy-page.py: DataInventory.files = die Dateien, die der Code schreibt
782. ✅ Übermittlung in Drittländer: nur an Anbieter, die der Nutzer gewählt hat – Doku-Tabelle mit Sitz der Anbieter (allgemein). — Doku — Rechtsabteilung — S — Cloud — docs/PRIVACY-ENTERPRISE.md
783. ⏭ Anonymisierter Demo-Export für Support (Projektnamen ersetzt). — `DemoExtras.swift` — Support ohne Daten — S — Cloud — die Diagnose enthält schon keine Projektnamen (nur Anzahlen und Fehlerarten); Demo-Daten sind erfunden
784. ⏭ Test: Demo-Export enthält keinen echten Namen aus Fixture. — Tests — Absicherung — S — Cloud — folgt 783: kein eigener Demo-Export
785. Hinweis beim Teilen eines Screenshots im Demo-Modus? ⏭ iOS bietet keinen Haken. — — — — —
786. ✅ Doku: Rechtsgrundlage typischerweise berechtigtes Interesse (Art. 6 f) beim Firmeneinsatz – Vorlage, keine Rechtsberatung. — Doku — Hilfe — S — Cloud — docs/PRIVACY-ENTERPRISE.md
787. ✅ Aufbewahrung des Team-Journals am Mac (`deploys retention`) auf iPhone-Audit-Imports ausdehnen. — `lib/x-retention.sh` — gleiche Fristen — S — Cloud — `deploys audit retention [--days 365] --prune --yes` (in lib/x-audit.sh; `deploys retention` ist Vercels Aufbewahrung)
788. ✅ CLI `deploys retention` zeigt Audit-Import-Dateien. — `lib/x-retention.sh` — Überblick — S — Cloud — `deploys audit retention` listet die Importe mit Alter
789. ✅ Löschprotokoll (wann wurde was gelöscht) im Audit-Log. — `AuditLog.swift` — Nachweis der Löschung — S — Cloud — AuditLog-Ereignis data.deleted (Retention.Report.entry)
790. ✅ Doku: Löschkonzept (Fristen je Datenart, Auslöser). — `docs/PRIVACY-ENTERPRISE.md` — DSGVO — S — Cloud — docs/PRIVACY-ENTERPRISE.md
791. ⏭ „Privat-Modus“ für Präsentationen: Namen, Autoren, Commit-Texte verborgen per Schnellschalter (Kontrollzentrum). — `widgets/WidgetControls.swift` — Meetings — M — Mac — Mac: eine Kontrollzentrum-Steuerung braucht ein App Intent im Widget-Target und ein Gerät; Namen maskieren bleibt in den Einstellungen
792. ✅ Reine Logik Privat-Modus = Summe der Datenschutz-Schalter. — `ManagedConfig.swift`-Muster — testbar — S — Cloud — PrivacyMode (merged, effective, presentation)
793. ✅ Bildschirmfreigabe (AirPlay) erkannt → Privat-Modus vorschlagen. — Views — Meetings — S — Mac — vorhanden: CapturedCover (IDEEN-12 C41) verdeckt Namen bei Aufnahme und Spiegelung
794. ⏭ Prüfung: alle Stellen, die Projektnamen zeigen, nutzen `displayName(masked:)`. — `check-gates.py` — keine vergessene Stelle — M — Cloud — Namen laufen zentral über NameMask/shownName; eine Prüfung aller Text()-Stellen gäbe viele Fehlalarme
795. ✅ Doku: Screenshots für Tickets mit Demo-Modus. — Doku — Datenschutz — S — Cloud — docs/PRIVACY-ENTERPRISE.md
796. ✅ Datenschutz-Status im Diagnose-Text (welche Schalter an). — `Diagnostics.swift` — Support — S — Cloud — PrivacyMode.diagnosisLine in der Diagnose
797. ✅ Datenkategorie „Gesundheit“ etc. keine – App Store Fragebogen-Antworten dokumentiert. — `docs/APP-STORE.md` — Konsistenz — S — Cloud — vorhanden: docs/APP-STORE.md, check-hosts.py
798. ✅ Prüfung `check-appstore.py`: Privacy-Antworten passen zum Manifest. — Prüfung — Konsistenz — S — Cloud — scripts/check-appstore.py vergleicht „Data Not Collected“ mit PrivacyInfo.xcprivacy
799. ✅ Einwilligungsfreie Absturzberichte? Apple-eigene; Doku sagt, App sendet nichts. — Doku — Klarheit — S — Cloud — docs/PRIVACY-ENTERPRISE.md
800. ✅ Kontakt Datenschutz (Projekt) und Hinweis, dass Firmen eigenen Kontakt per MDM `supportEmail` setzen. — Doku — Zuständigkeit — S — Cloud — docs/PRIVACY-ENTERPRISE.md (MDM-Schlüssel heißt supportURL)

## K. Compliance (SOC 2, ISO 27001, NIS2, EU-DORA)

801. ✅ `docs/COMPLIANCE.md` (en/de): wie Deploy Center bei Kontrollen hilft, ohne Zertifizierung zu versprechen. — Doku — Vertrieb und Prüfer — M — Cloud — docs/COMPLIANCE.md
802. ✅ Zuordnung SOC 2 CC6.1 (logischer Zugriff) → Rollen, Schlüssel je Gerät, Face ID. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
803. ✅ CC6.2 (Zugänge anlegen/entfernen) → Access Review, Offboarding. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
804. ✅ CC6.3 (Rollen, Least Privilege) → Rollenmatrix, Token-Rechte. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
805. ✅ CC6.6 (Schutz vor externen Bedrohungen) → Hosts, ATS, Deep-Link-Härtung. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
806. ✅ CC6.7 (Datenübertragung) → TLS, nur drei Hosts. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
807. ✅ CC6.8 (Schadsoftware/unautorisierte Software) → signierte Commits, Lieferkette. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
808. ✅ CC7.1 (Erkennung von Konfigurationsänderungen) → Anbieter-Audit, Env-Änderungen. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
809. ✅ CC7.2 (Überwachung) → Mitteilungen, Fehler, Audit-Log. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
810. ✅ CC7.3/7.4 (Vorfälle) → Incident-Abschnitt (O), Rollback. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
811. ✅ CC8.1 (Change Management) → Freigaben, Freeze, Journal. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
812. ✅ A1.2 (Verfügbarkeit) → Rollback vom Handy, Bereitschaft. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
813. ✅ ISO 27001:2022 A.5.15 Zugriffssteuerung, A.5.18 Zugriffsrechte, A.8.2 privilegierte Rechte → Zuordnung. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
814. ✅ A.8.15 Protokollierung, A.8.16 Überwachung → Audit-Log, NetLog. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
815. ✅ A.8.32 Änderungssteuerung → Freigaben, Freeze. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
816. ✅ A.8.25–8.28 sichere Entwicklung → Branch-Schutz, signierte Commits, Scans. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
817. ✅ NIS2 Art. 21 (Risikomanagement-Maßnahmen) → kurze Zuordnung. — Doku — EU-Firmen — S — Cloud — docs/COMPLIANCE.md
818. ✅ EU-DORA (Finanzsektor) IKT-Änderungsmanagement → Nachweise aus Journal/Audit. — Doku — Finanzkunden — S — Cloud — docs/COMPLIANCE.md
819. ✅ BSI IT-Grundschutz OPS.1.1.6 (Software-Tests und -Freigaben) → Zuordnung. — Doku — DE-Behörden — S — Cloud — docs/COMPLIANCE.md
820. ✅ Nachweis-Paket (Evidence) per CLI: `deploys compliance evidence --from --to` erzeugt Ordner mit Journal-CSV, Audit-CSV, Freigaben, Freeze-Liste, Teamdatei-Stand, Branch-Schutz. — neu `lib/x-compliance.sh` — Audit-Vorbereitung in Minuten — L — Cloud — vorhanden: lib/x-compliance.sh
821. ✅ Evidence-Paket mit Inhaltsverzeichnis (README.txt) und SHA-256 je Datei. — `lib/x-compliance.sh` — Integrität — S — Cloud — vorhanden
822. ✅ Evidence-Paket ohne Geheimnisse (Masken-Prüfung vor dem Schreiben). — `lib/x-compliance.sh` — Regel — S — Cloud — vorhanden
823. ✅ Evidence: Stichprobe „10 zufällige Produktions-Deploys mit Freigabe-Nachweis“. — `lib/x-compliance.sh` — typische Prüferfrage — M — Cloud — vorhanden
824. ✅ Reine Logik Stichprobe reproduzierbar (Seed im Bericht). — bash `awk srand(seed)` — nachvollziehbar — S — Cloud — vorhanden (LCG mit Seed)
825. ✅ Evidence: Liste Deploys ohne Freigabe trotz Pflicht (Ausnahmen) mit Begründung (Break-Glass). — `lib/x-compliance.sh` — Ausnahmenbericht — M — Cloud — vorhanden (Kontrollen force und approved-deploys)
826. ✅ Evidence: Zugriffsübersicht (Schlüssel, Alter, letzte Review). — `lib/x-compliance.sh` — CC6.2 — S — Cloud — evidence: access-review.json (`deploys keys review --json`)
827. ✅ Evidence: Freeze-Einhaltung (Deploys während Freeze). — `lib/x-compliance.sh` — CC8.1 — S — Cloud — evidence: freeze-breaches.json
828. ✅ Evidence: Rollback-Liste mit Dauer bis Wiederherstellung. — `lib/x-compliance.sh` — Verfügbarkeit — S — Cloud — evidence: rollbacks.json mit minutesOut (change_rollbacks_from)
829. ⏭ Evidence: Branch-Schutz-Status je Repo zum Stichtag. — `lib/x-compliance.sh` — CC8.1 — S — Cloud — evidence bleibt ohne Netz (Read-only, kein GitHub); Stichtag-Status liefert `deploys branch-protection --json` getrennt
830. ⏭ Evidence: Änderungen an der Teamdatei im Zeitraum (Commits). — `lib/x-compliance.sh` — Regeländerungen — S — Cloud — evidence fragt GitHub nicht; team-config.json nennt Datei und Commit jeder Quelle, die Commit-Historie zeigt GitHub selbst
831. ✅ Evidence als ZIP? Nur `tar.gz` (vorhanden auf macOS) oder Ordner. — `lib/x-compliance.sh` — Werkzeug-frei — S — Cloud — `deploys compliance evidence --tar` (tar.gz, kein ZIP)
832. ✅ Tests für `compliance evidence` mit Fixture-Journal. — `tests/compliance-tests.sh` — Absicherung — M — Cloud — vorhanden: tests/x/compliance.sh
833. ⏭ iPhone: Evidence-Teil „vom Gerät“ (Audit-Export) mit gleicher Struktur. — `AuditLog.swift` — vollständig — S — Cloud — auf dem iPhone liegt kein Audit-Log; Evidence kommt vom Mac (deploys compliance evidence)
834. ✅ Kontrollen-Selbsttest `deploys compliance check`: listet erfüllte/fehlende Einstellungen (approvals gesetzt? Freeze? Branch-Schutz? Observer?). — `lib/x-compliance.sh` — Lückenliste — M — Cloud — vorhanden
835. ✅ Ausgabe mit Kontroll-IDs (CC8.1 …) und Empfehlung. — `lib/x-compliance.sh` — Prüfer — S — Cloud — vorhanden
836. ✅ `--json` für die Kontrollen-Prüfung. — `lib/x-compliance.sh` — GRC-Werkzeuge — S — Cloud — vorhanden
837. ✅ Exit-Code 1 bei fehlender Pflicht-Kontrolle (CI-Gate). — `lib/x-compliance.sh` — Automatisierung — S — Cloud — vorhanden
838. ⏭ iPhone zeigt Kontrollen-Status (vom Mac-Snapshot oder eigene Teile). — Views — Überblick — M — Mac — Mac: neue Ansicht, braucht Xcode und ein Gerät; den Status zeigt deploys compliance auf dem Mac
839. ✅ Doku: Verantwortungsteilung (Shared Responsibility) App ↔ Anbieter ↔ Firma. — `docs/COMPLIANCE.md` — Klarheit — S — Cloud — docs/COMPLIANCE.md
840. ✅ Doku: Was die App nicht leistet (kein SIEM, kein zentrales Log). — Doku — Ehrlichkeit — S — Cloud — docs/COMPLIANCE.md
841. ✅ SIEM-Anbindung über Mac: `deploys audit list --json` → Splunk/Elastic per Datei-Forwarder (Doku). — Doku — Firmen-SIEM — S — Cloud — docs/COMPLIANCE.md
842. Ausgabeformat CEF/LEEF? ⏭ JSON reicht für moderne SIEM; Doku zeigt Feldzuordnung. — Doku — Integration — S — Cloud
843. ✅ Feldzuordnung zu Elastic Common Schema (event.action, user.name, …) dokumentiert. — Doku — SIEM — S — Cloud — docs/COMPLIANCE.md
844. ✅ CLI `deploys audit list --ecs` (Felder nach ECS benannt). — `lib/x-audit.sh` — direkt einlesbar — S — Cloud — vorhanden: lib/x-audit.sh
845. ✅ Test ECS-Ausgabe gegen erwartete Fixture. — Tests — korrekt — S — Cloud — vorhanden: tests/x/audit.sh
846. ✅ Doku: Aufbewahrung 1 Jahr für SOC 2 typisch, wie einstellen. — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
847. ✅ Uhrzeit-Quelle: Hinweis auf NTP am Mac (Zeitstempel-Glaubwürdigkeit). — Doku — Prüfer — S — Cloud — docs/COMPLIANCE.md
848. ✅ Journal-Integrität am Mac: Hash-Kette auch für `team-journal.jsonl` (optional, neue Zeilen). — `lib/team.sh` — Manipulation erkennbar — M — Cloud — lib/x-change.sh change_seal: prevHash in jeder neuen Zeile
849. ✅ `deploys team journal --verify` prüft die Kette. — `lib/team.sh` — Integrität — S — Cloud — als `deploys change verify` (journal_verify_main auf team-journal.jsonl)
850. ✅ Tests der Journal-Kette (bash). — `tests/` — Absicherung — S — Cloud — tests/x/change.sh
851. ✅ Vier-Augen-Nachweis im Journal mit Review-IDs (dauerhaft referenzierbar). — `lib/team.sh` — Prüfer klickt nach — S — Cloud — vorhanden: approvals[] tragen user, via und url des Reviews
852. ✅ Change-Ticket-Referenz im Journal (`--ticket ABC-123`). — `deploys`, `lib/team.sh` — ITSM-Verknüpfung — S — Cloud — `--ticket OPS-123` / DEPLOYS_TICKET → Feld ticket im Team-Journal
853. ✅ Teamdatei `requireTicket: true` (Deploy ohne Ticketnummer abgelehnt). — Schema, `lib/team.sh` — Change-Prozess — S — Cloud — change_gate lehnt Produktions-Deploy ohne Ticket ab (--force mit Grund geht vorbei)
854. ✅ Reine Logik Ticket-Muster (`ticketPattern` Regex, Standard `[A-Z]+-[0-9]+`). — bash + Swift — testbar — S — Cloud — change_ticket_in (bash) wie policy_has_ticket/Policy.hasTicket; festes Muster statt frei wählbarer Regex (ReDoS)
855. ✅ Ticket aus Commit/PR-Titel automatisch erkennen. — `lib/team.sh`, `PendingInfo.swift` — weniger Tipparbeit — S — Cloud — change_gate liest Ticket aus Commit-Nachricht und --force-Grund
856. ⏭ iPhone: Ticketfeld im Deploy-Dialog, wenn `requireTicket`. — `Asks.swift` — Prozess auch mobil — S — Mac — Mac: der Bestätigungsdialog kann kein Textfeld, ein eigenes Sheet braucht ein Gerät; Ticket.find liest das Ticket aus dem Commit
857. ✅ Ticket im Audit-Log. — `AuditLog.swift` — Nachweis — S — Cloud — AuditLog.Entry.ticket → Feld ticket
858. ✅ Evidence-Bericht gruppiert nach Ticket. — `lib/x-compliance.sh` — Prüfer — S — Cloud — evidence: tickets.json; `deploys change tickets`
859. ✅ Doku-Vorlage „Change-Management-Richtlinie“ für kleine Teams (wer darf, Freigaben, Freeze, Notfall). — `docs/COMPLIANCE.md` — Startpunkt — M — Cloud — docs/COMPLIANCE.md
860. ✅ Doku-Vorlage „Zugriffsrichtlinie“ (Schlüssel je Gerät, Rotation, Review). — Doku — Startpunkt — S — Cloud — docs/COMPLIANCE.md
861. ✅ Doku-Vorlage „Notfall-Deploy-Richtlinie“ (Break-Glass, Nachbereitung 48 h). — Doku — Startpunkt — S — Cloud — docs/COMPLIANCE.md
862. ✅ Nachbereitung Break-Glass: Erinnerung nach 24 h „Nachbereitung offen“. — `NotePlan.swift`, CLI — Prozess — S — Cloud — CLI: deploys change breakglass (Exit 1); iPhone: Followup.due/reminder nach 24 h
863. ✅ CLI `deploys team journal --open-breakglass` (ohne Nachbereitung-Vermerk). — `lib/team.sh` — Prozess — S — Cloud — als `deploys change breakglass` (Exit 1 bei überfällig)
864. ✅ Vermerk `deploys team ack <id> "Nachbereitung …"`. — `lib/team.sh` — Prozess — S — Cloud — als `deploys change ack <id> "…"`
865. ⏭ iPhone: Vermerk erfassen. — Views — mobil — S — Mac — Mac: Eingabe-Ansicht braucht Xcode; Vermerk per deploys change ack auf dem Mac
866. ✅ Segregation of Duties-Bericht: wer hat eigenen Code deployt (Autor = Deployer) ohne Zweitfreigabe. — `lib/x-compliance.sh` — SoD — M — Cloud — `deploys change sod`
867. ✅ Reine Logik SoD-Prüfung je Deploy (Autoren der Commits vs. by). — bash/jq — testbar — S — Cloud — change_sod_from (rein, getestet)
868. ⏭ iPhone-Hinweis beim Deploy eigener Commits („du bist Autor von 3 der 4 Commits“). — `Asks.swift` — Bewusstsein — S — Mac — Mac: OwnCommits.hint ist gebaut; die Autoren der ausstehenden Commits lädt die Liste nicht, das braucht einen Abruf im Dialog und ein Gerät
869. ✅ Reine Logik Anteil eigener Commits. — `PendingInfo.swift` — testbar — S — Cloud — OwnCommits.share
870. ✅ Doku: Kontrollen für kleine Teams (Ein-Personen-Team: Self-Review mit Wartezeit statt zweiter Person). — Doku — Realismus — S — Cloud — docs/COMPLIANCE.md
871. ✅ Teamdatei `cooldownMinutes` (Ein-Personen-Teams: Deploy erst 30 min nach letztem Commit). — Schema, `lib/team.sh`, `Approvals.swift` — Selbstkontrolle — S — Cloud — deploy-center.json cooldownMinutes: CLI-Gate (lib/x-change.sh) und Cooldown.minutesLeft (Swift)
872. Compliance-Abzeichen auf der Website? ⏭ keine Zertifizierung, kein Abzeichen. — — — — —
873. ✅ Website-Seite „Für Teams und Unternehmen“ mit ehrlichen Aussagen und Links zu Doku. — `site/` — Vertrieb — M — Cloud — site/teams/, site/de/teams/
874. ✅ Prüfung: Website-Seite nennt keine Zertifizierung (Wortliste „SOC 2 certified“, „zertifiziert“). — `scripts/check-site.py` — Ehrlichkeit — S — Cloud — scripts/check-site.py
875. ✅ Sicherheitsfragebogen-Antworten (CAIQ-lite) als Doku. — `docs/SECURITY-QUESTIONNAIRE.md` — Einkaufsabteilungen — M — Cloud — docs/SECURITY-QUESTIONNAIRE.md
876. ✅ SBOM der iPhone-App (keine Fremdbibliotheken – bestätigen; Liste der Apple-Frameworks). — Doku — Lieferkette — S — Cloud — docs/SECURITY-QUESTIONNAIRE.md
877. ✅ Prüfung: keine Package-Abhängigkeiten im Xcode-Projekt (Python liest pbxproj). — `ios/Tests/check-deps.py` — Lieferkette — S — Cloud — ios/Tests/check-deps.py
878. ✅ Reproduzierbarkeit: Build-Einstellungen dokumentiert. — Doku — Lieferkette — S — Cloud — docs/SECURITY-QUESTIONNAIRE.md
879. ✅ Sicherheitsrelevante Änderungen im Changelog markiert (`Security:`-Präfix). — `changes/README.md` — Prüfer — S — Cloud — changes/README.md
880. ✅ Doku: Schwachstellen-Meldeweg (vorhanden SECURITY.md) – Reaktionszeiten nennen. — Doku — Einkauf — S — Cloud — docs/SECURITY-QUESTIONNAIRE.md

## L. Change-Management, Freeze und Wartungsfenster

881. ✅ Freeze auf dem iPhone sichtbar und wirksam (Snapshot `freezeUntil`, Teamdatei `freeze`, MDM-Kalender). — `Freeze.swift` — gleiche Regel überall — M — Cloud (TeamRules.swift, PhoneFeed.freeze, Morgenbericht)
882. ✅ Reine Logik Freeze aus Teamdatei-Format der CLI (`lib/freeze.sh`) – gleiche Zeitfenster-Syntax. — `Freeze.swift` — Gleichstand — M — Cloud (TeamRules.swift)
883. ✅ Gemeinsame Freeze-Fixtures bash/Swift. — Tests — Gleichstand — S — Cloud (ios/Tests/fixtures/team/time-cases.json)
884. ⏭ Deploy-Knopf im Freeze: gesperrt, Text „Freeze bis Mo 08:00 (Jahresende)“. — `ProjectDetail.swift` — klar — S — Mac — SwiftUI-Ansicht, braucht Xcode zum Bauen und Prüfen; die Logik dafür gibt es (TeamRules.activeFreeze, ChangeWindow.endText).
885. ⏭ Freeze-Countdown im Widget. — `widgets/` — Planung — S — Mac — Widget-Ansicht, braucht Xcode zum Bauen und Prüfen; die Logik dafür gibt es (ChangeWindow.endText).
886. ✅ Freeze beginnt in 1 h → Mitteilung „noch eine Stunde zum Deployen“. — `NotePlan.swift` — Planung — S — Cloud (ChangeWindow.startingSoon/noteStarting; Auslösen in der App braucht Xcode)
887. ✅ Freeze endet → Mitteilung mit Zahl wartender Projekte. — `NotePlan.swift` — Planung — S — Cloud (ChangeWindow.endedSince/noteEnded)
888. ✅ Wartungsfenster (Deploys nur Di/Do 10–12) aus Teamdatei `windows`. — `Freeze.swift`, `lib/team.sh` — kontrollierte Zeiten — M — Cloud (TeamRules.swift `window`)
889. ✅ Nächstes Fenster anzeigen („nächstes Fenster Do 10:00“). — `Freeze.swift` — Planung — S — Cloud (ChangeWindow.nextOpen/saysNext)
890. ✅ Deploy außerhalb des Fensters nur Break-Glass. — `Freeze.swift` — Regel — S — Cloud (TeamRules.decide, `--force` am Mac)
891. ✅ Kalender-Export der Fenster und Freezes (.ics). — `KeyCalendar.swift`-Logik — Team plant — S — Cloud (ChangeWindow.ics)
892. ✅ CLI `deploys freeze ics` (gleiche Ausgabe). — `lib/freeze.sh` — Gleichstand — S — Cloud (als `deploys calendar` vorhanden)
893. ✅ Feiertage je Land als Freeze-Vorlage (fest eingebaute Regeln für DE/AT/CH/US, berechnet, keine Datei aus dem Netz). — neu `Holidays.swift` + bash — weniger Pflege — M — Cloud (Holidays.swift, `deploys holidays`)
894. ✅ Reine Logik Osterdatum (Gauß) und abhängige Feiertage. — `Holidays.swift` — testbar — S — Cloud (Holidays.swift)
895. ✅ bash-Version der Feiertagsberechnung (bash 3.2, awk). — `lib/freeze.sh` — Gleichstand — M — Cloud (lib/x-holidays.sh)
896. ✅ Tests: Feiertage 2026–2030 DE gegen Tabelle. — Tests — korrekt — S — Cloud (ios/Tests/fixtures/holidays)
897. ⏭ Teamdatei `freeze: {holidays: "DE-BY"}` Bundesland-Kürzel. — Schema — regional — S — Cloud — Feiertage kommen über `deploys holidays --dates` in einen Freeze; ein eigener Schlüssel im Teamformat müsste jede ältere App- und CLI-Version gleich rechnen lassen.
898. ⏭ Change-Kalender-Ansicht (Monat) mit Freezes, Fenstern, geplanten Deploys. — Insights Monatskalender erweitern — Planung — M — Mac — SwiftUI-Monatsansicht, braucht Xcode; Daten gibt es (ChangeWindow.ics, DeploySnapshot.upcomingRuns).
899. ✅ Geplante Deploys (vom Mac `deploy-at`) im Kalender. — Snapshot `nextScheduled` vorhanden – Liste statt eins. — S — Cloud (DeploySnapshot.upcomingRuns)
900. ✅ Snapshot `scheduled: [NextRun]` (optional). — `shared/DeploySnapshot.swift` — vollständig — S — Cloud (DeploySnapshot.scheduled)
901. Geplanten Deploy vom Handy abbrechen (Mac führt aus; Handy schreibt Abbruchwunsch über Kopplung?) ⏭ keine Rückleitung zum Mac ohne Server. — — — — —
902. ✅ Change-Risiko-Klasse je Deploy (Standard/Normal/Notfall nach ITIL) aus Risiko-Hinweisen. — neu `ChangeClass.swift` — ITIL-Sprache — S — Cloud (ChangeClass.swift)
903. ✅ Reine Logik: Migration oder > 50 Dateien → Normal; Hotfix-Label → Notfall; sonst Standard. — `ChangeClass.swift` — testbar — S — Cloud (ChangeClass.swift)
904. ⏭ Teamdatei `changeClasses` mit eigenen Schwellen. — Schema — anpassbar — S — Cloud — Die Klassen-Regeln teilen sich `deploys cab` und ChangeClass.swift über eine gemeinsame Fixture; eigene Schwellen je Team ließen CLI, App und ältere Versionen unterschiedlich einordnen.
905. ⏭ Normale Changes brauchen Freigabe, Standard-Changes nicht (`approvalsByClass`). — Schema, `Approvals.swift`, `lib/team.sh` — ITIL-konform — M — Cloud — Die Klasse steht erst nach der Risiko-Analyse fest; das Gate müsste vor jedem Deploy das Netz fragen. Freigaben bleiben je Projekt (`approvals`).
906. ✅ Change-Klasse im Audit-Log und Journal. — `AuditLog.swift`, `lib/team.sh` — Nachweis — S — Cloud (AuditLog.changeClass; `deploys change-log` liest `changeClass` aus dem Journal)
907. ✅ CAB-Liste: wöchentliche Liste der Normal-Changes zum Teilen (Markdown). — neu `CabList.swift` + CLI `deploys cab` — Change Advisory Board — M — Cloud (`deploys cab --markdown`)
908. ✅ CLI `deploys cab --week` mit wartenden Normal-Changes, Risiko, Freigabestand. — neu `lib/x-cab.sh` — Meeting-Vorbereitung — M — Cloud (lib/x-cab.sh)
909. ✅ Tests für `cab`. — `tests/` — Absicherung — S — Cloud (fixtures/change-class)
910. ✅ Rückfallplan-Pflicht (Teamdatei `requireRollbackPlan`): Rollback-Ziel muss existieren (vorheriger erfolgreicher Deploy). — `Approvals.swift`, `lib/team.sh` — Sicherheit — S — Cloud (`requireRollbackPlan` in lib/team.sh)
911. ✅ Reine Logik Rollback-Ziel vorhanden und jünger als N Tage. — `HistoryInsight.swift` — testbar — S — Cloud (TeamRules.rollbackMissing, gegen tests/fixtures/team/files/acme/freeze)
912. ⏭ Post-Deploy-Prüfung Pflicht (`requireVerify`): nach Deploy „Prüfung bestätigt“-Knopf. — `ProjectDetail.swift` — Abschluss des Changes — S — Mac — Knopf in ProjectDetail braucht Xcode; Audit-Ereignis `deploy.verified` und die Erinnerung (ChangeLog.unverified) gibt es.
913. ✅ Erinnerung „Deploy nicht bestätigt“ nach 30 min. — `NotePlan.swift` — Prozess — S — Cloud (ChangeLog.unverified/reminder)
914. ✅ Bestätigung ins Audit-Log. — `AuditLog.swift` — Nachweis — S — Cloud (AuditLog `deploy.verified`)
915. ✅ CLI `deploys verify` (vorhanden) schreibt Bestätigung ins Journal – Gleichstand dokumentieren. — Doku — Konsistenz — S — Cloud (docs/CHANGE-MANAGEMENT.md)
916. ✅ Freeze-Ausnahme je Projekt (`freezeExempt: true` für Doku-Seiten). — Schema — sinnvoll — S — Cloud (`freezeExempt`)
917. ✅ Freeze nur für Produktion, Previews frei (dokumentiert, getestet). — Tests — korrekt — S — Cloud (FreezeBreach, Freigaben nur Produktion)
918. ✅ Freeze-Grund anzeigen (Text aus Teamdatei). — `Freeze.swift` — Verständnis — S — Cloud (TeamRules.decide nennt den Grund)
919. ✅ Freeze-Quelle anzeigen (MDM, Team, Mac). — `Freeze.swift` — Verständnis — S — Cloud (ChangeWindow.Source)
920. ✅ Zeitzonen-Handling: Freeze in Teamzeit, Anzeige in Gerätezeit mit Hinweis bei Unterschied. — `Freeze.swift` — weltweite Teams — S — Cloud (ChangeWindow.zoneHint/endText)
921. ✅ Test: Freeze über Sommerzeitwechsel. — Tests — korrekt — S — Cloud (time-cases „summer time in Berlin“)
922. ✅ Release-Zug (Release Train): feste Termine, Projekte sammeln sich – Anzeige „nächster Zug Mi 14:00, 5 Projekte“. — neu `ReleaseTrain.swift` — planbare Releases — M — Cloud (ReleaseTrain.swift)
923. ✅ CLI `deploys train` mit gleicher Logik. — neu `lib/x-train.sh` — Gleichstand — M — Cloud (`deploys release-train`)
924. ✅ Release-Zug startet nie selbst; zeigt nur, Knopf mit Face ID. — Regel — Sicherheit — S — Cloud (ReleaseTrain zeigt nur)
925. ✅ Teamdatei `train: {days: ["Wed"], time: "14:00"}`. — Schema — Konfiguration — S — Cloud (`releaseTrain` (Format days/at/tz))
926. ✅ Change-Notiz automatisch (Commits, Risiko, Freigaben, Ticket) zum Teilen vor dem Deploy. — `Approvals.swift` + Notes — Kommunikation — S — Cloud (ChangeNote.note)
927. ✅ Change-Notiz-Vorlage per Teamdatei (`changeNoteTemplate` mit Platzhaltern). — Schema — Firmenformat — S — Cloud (`changeNoteTemplate` in deploy-center.json)
928. ✅ Reine Logik Platzhalter-Ersetzung ({project}, {sha}, {ticket}, {approvers}) ohne Codeausführung. — neu `Template.swift` — sicher — S — Cloud (ChangeNote.fill)
929. ✅ Test: unbekannter Platzhalter bleibt sichtbar, kein Absturz. — Tests — robust — S — Cloud (ios/Tests/change-window-tests.swift)
930. ✅ Kommunikation an Stakeholder: Text für Statusseite („Wartung 10–11 Uhr“) aus Fenster. — `Template.swift` — Kommunikation — S — Cloud (ChangeNote.maintenance)
931. ✅ Change-Statistik: Anteil Notfall-Changes je Monat (Ziel < 10 %). — `InsightsLogic.swift` — Prozessreife — S — Cloud (ChangeLog.months/says)
932. ✅ Change-Fehlerquote (Change Failure Rate, DORA) je Klasse. — `InsightsLogic.swift` — DORA — S — Cloud (ChangeLog.Month.failureRate)
933. ✅ Änderungen an Produktions-Env-Variablen als eigener Change (Hinweis, wer, wann). — `EnvNames.swift` — Konfig-Changes sichtbar — S — Cloud (ChangeLog.envChange)
934. ✅ Domain-Änderungen als Change. — `ProviderAudit.swift` — sichtbar — S — Cloud (ChangeLog.domainChange)
935. ✅ Auto-Deploy-Umschaltungen als Change (vom Guard). — Snapshot — sichtbar — S — Cloud (ChangeLog.autoDeployChange)
936. ✅ Change-Verlauf je Projekt vereint (Deploys, Env, Domains, Schalter). — neu `ChangeLog.swift` — ein Blick — M — Cloud (ChangeLog.merged)
937. ✅ CLI `deploys changes <project>` vereint dieselben Quellen. — neu `lib/x-changes.sh` — Gleichstand — M — Cloud (als `deploys change-log` (lib/x-change-log.sh), da `changed` schon existiert)
938. ✅ Freeze-Verstöße als Mitteilung (Deploy während Freeze durch Dritte im Dashboard). — `NotePlan.swift` — Kontrolle — S — Cloud (ChangeWindow.noteBreach aus FreezeBreach)
939. ✅ Reine Logik: Deploy-Zeit ∈ Freeze und Quelle ≠ Break-Glass → Verstoß. — `Freeze.swift` — testbar — S — Cloud (FreezeBreach.swift)
940. ✅ Doku: Change-Management mit Deploy Center (Ablauf, Rollen, Belege). — `docs/CHANGE-MANAGEMENT.md` (neu, en/de) — Firmenprozess — M — Cloud (docs/CHANGE-MANAGEMENT.md (en/de))

## M. Kosten, Budgets und Kostenstellen

941. ✅ Kosten auf dem iPhone über den Mac-Snapshot: `costs: {days7, days30, currency}` (optional). — `shared/DeploySnapshot.swift` — iPhone kennt Kosten ohne neuen Host — S — Cloud (über den Phone-Feed statt Snapshot: `costs` 7 Tage, `days30`, `currency`)
942. ✅ Kosten je Projekt (Top 5) im Snapshot (`topCosts`). — `shared/DeploySnapshot.swift` — teure Projekte sehen — S — Cloud (Phone-Feed `costs.top` (5))
943. ⏭ Kosten-Karte in Insights: 7/30 Tage, Trend gegen Vormonat. — `InsightsView.swift` — Überblick — S — Mac — SwiftUI-Karte braucht Xcode; Zahlen und Trend liefert CostLogic, FeedWords zeigt sie als Zeile.
944. ✅ Reine Logik Trend (Prozent, Pfeil, „neu“ bei 0 → x). — `InsightsLogic.swift` — testbar — S — Cloud (CostLogic.trend/week)
945. ✅ Kostenstellen (vom Mac `cost-centers.json`) im Snapshot je Projekt. — `shared/DeploySnapshot.swift` — Zuordnung mobil — S — Cloud (`costs.top[].center`, `costs.centers` (cost-centers.json))
946. ✅ Filter `center:marketing` in der Suche. — `ListQuery.swift` — Kostenstellen-Blick — S — Cloud (ListSearch `center:`/`kostenstelle:`)
947. ⏭ Kosten je Kostenstelle als Liste. — Views — Controller — S — Mac — SwiftUI-Liste braucht Xcode; Daten liefert CostLogic.centers/centerReport.
948. ✅ Budget je Kostenstelle (vom Mac `team-budget`) mit Verbrauch in Prozent. — Snapshot, Views — Steuerung — S — Cloud (`budget.lines` (Projekt- und Team-Linien mit Prozent))
949. ✅ Mitteilung bei 80 %/100 % Budget (einmal je Monat und Stufe). — `NotePlan.swift` — Frühwarnung (ersetzt ⏭ 72-D77 über Snapshot) — S — Cloud (FeedNotes über CostLogic.budgetNoteId)
950. ✅ Reine Logik Budget-Stufen mit Monatswechsel. — `NotePlan.swift` — testbar — S — Cloud (CostLogic.budgetStep/budgetNoteId (50/80/100, je Monat))
951. ✅ Prognose Monatsende (linear aus bisherigen Tagen). — `InsightsLogic.swift` — Vorausschau — S — Cloud (CostLogic.forecast)
952. ✅ CLI `deploys forecast` (vorhanden) – gleiche Formel in Swift mit gemeinsamer Fixture. — Tests — Gleichstand — S — Cloud (ios/Tests/fixtures/cost-forecast, tests/x/cost-forecast.sh)
953. ✅ Kosten pro Deploy (Durchschnitt) je Projekt. — `InsightsLogic.swift` — Effizienz — S — Cloud (CostLogic.perDeploy)
954. ✅ Kosten fehlgeschlagener Builds (`x-fail-cost`) im Snapshot. — Snapshot — Verschwendung sichtbar — S — Cloud (`costs.failedMinutes/failedUsd`, je Projekt `failedUsd`)
955. ✅ „Teuerster Fehler diese Woche“ in Insights. — `InsightsLogic.swift` — gezielt beheben — S — Cloud (CostLogic.dearestFailure, FeedWords)
956. ⏭ Ersparnis (Ledger) auf dem iPhone über Snapshot (`saving` vorhanden) – Monat, Jahr, seit Beginn. — Views — Nutzen belegen (löst 72-A29) — S — Mac — SwiftUI-Ansicht braucht Xcode; die Ersparnis steht schon als Zeile im Feed (FeedWords).
957. ⏭ Kosten-Zeile in der Kopfzeile optional („Builds 7 Tage $12“) – löst 72-A30 über Snapshot. — `ListExtras.swift` — Überblick — S — Mac — Kopfzeile ist SwiftUI und braucht Xcode; die Zeile „Builds, 7 Tage“ steht in FeedWords.
958. ✅ Währung aus Snapshot, Formatierung je Gerätesprache. — Views — korrekt — S — Cloud (CostLogic.money)
959. ✅ Kostenanzeige per Rolle/MDM ausblendbar (`showCosts`). — `ManagedConfig.swift` — nicht jeder soll Kosten sehen — S — Cloud (ManagedConfig `showCosts`)
960. ⏭ Kosten im Widget (Mittel: 7-Tage-Kosten). — `widgets/` — Überblick — S — Mac — Widget braucht Xcode; die 7-Tage-Kosten stehen im Feed.
961. ✅ Kosten im Morgenbericht (gestern). — `MorningSummaryNote.swift` — Routine — S — Cloud (CostLogic.yesterday in MorningSummaryNote)
962. ✅ Kosten-Export CSV (Projekt, Kostenstelle, Zeitraum, Betrag). — Logik — Controlling — S — Cloud (CostLogic.csv)
963. ✅ Kostenstellen-Bericht monatlich als Text zum Teilen. — Logik — Controlling — S — Cloud (CostLogic.centerReport)
964. ⏭ CLI `deploys cost-centers --month 2026-11 --csv` (Monat statt Tage). — `lib/x-cost-centers.sh` — Abrechnung — S — Cloud — `deploys costs` liest höchstens 90 Tage und Kosten je Projekt nur der letzten 7 Tage; eine Monatsabrechnung kommt aus der Rechnung des Hosts.
965. ✅ Kostenumlage: Anteil je Kostenstelle in Prozent. — `lib/x-cost-centers.sh` — Weiterverrechnung — S — Cloud (CostLogic.centers; CLI `share`)
966. ✅ Kostenumlage nach Deploys statt Kosten (Option, für Render ohne Kostenangabe). — `lib/x-cost-centers.sh` — fair — M — Cloud (`deploys cost-centers --by deploys`)
967. ⏭ Render-Kosten schätzen aus Instanztyp × Laufzeit (Preistabelle im Repo, datiert). — neu `lib/x-render-cost.sh` — Render-Kunden — M — Cloud — Render rechnet je Instanz und Monat, nicht je Build; eine Preistabelle im öffentlichen Repo wäre eine Schätzung, die schnell veraltet.
968. ⏭ Preistabelle mit Stand-Datum und Hinweis „Schätzung“. — Daten — Ehrlichkeit — S — Cloud — entfällt mit 967.
969. ⏭ Prüfung: Preistabelle älter als 180 Tage → Warnung im Check. — `scripts/check-*.py` — aktuell halten — S — Cloud — entfällt mit 967.
970. ⏭ Spend-Management von Vercel (Limit, pausiert?) lesen und anzeigen. — `ClientVercel.swift` — Pausierung verstehen — M — Mac — braucht Vercels Billing-API mit Team-Rechten am Mac/iPhone und Xcode; die Textlogik ist da (CostLogic.spendStatus).
971. ✅ Reine Logik Spend-Status → Text („pausiert ab $X“). — `ProviderRole.swift`-Muster — testbar — S — Cloud (CostLogic.spendStatus)
972. ⏭ Build-Minuten-Verbrauch (soweit API) je Konto. — `KeyHealth.swift` — Planung — M — Mac — Build-Minuten je Konto gibt es nur über Billing-APIs mit Admin-Rechten; der Feed hat die Minuten aus dem Journal.
973. ⏭ Kosten durch Doppel-Builds (`x-double-builds`) im Snapshot. — Snapshot — Verschwendung — S — Cloud — `deploys double-builds` zeigt sie am Mac; ohne Preis (Render) wäre im Feed nur eine Zahl ohne Kosten.
974. ✅ Empfehlungen zum Sparen (Auto-Deploy aus, Ignored Build Step) als Karte. — Insights — Handlung — S — Cloud (CostLogic.tips)
975. ✅ Kosten-Anomalie: Tag > 3× Median → Mitteilung. — `NotePlan.swift` — Frühwarnung — S — Cloud (FeedNotes `cost-spike`)
976. ✅ Reine Logik Anomalie (Median der letzten 14 Tage, mindestens 3 Werte). — `InsightsLogic.swift` — testbar — S — Cloud (CostLogic.spike)
977. ⏭ CLI `deploys spikes` (vorhanden) mit gleicher Regel – Fixture teilen. — Tests — Gleichstand — S — Cloud — `deploys spikes` zählt Builds je Projekt, die App prüft Kosten je Tag; gleicher Faktor 3, aber andere Größe, daher keine gemeinsame Fixture.
978. Kosten je Team-Mitglied? ⏭ Überwachungsrisiko; nur je Projekt/Kostenstelle. — — — — —
979. ⏭ Kosten je PR (`x-cost-per-pr`) im Detail. — Snapshot — Verständnis — S — Cloud — Kosten je PR brauchen die PR-Zuordnung je Projekt; der Feed bleibt klein, `deploys cost-per-pr` zeigt es am Mac.
980. ⏭ Kosten seit letztem Deploy (wie viel kosteten die Previews). — Snapshot — Verständnis — S — Cloud — braucht Previews je Projekt seit dem letzten Live-Deploy; das liest die App nicht, der Feed bleibt klein.
981. ✅ Rechnungs-Monatsende-Erinnerung (Admin): „Kosten prüfen“. — `NotePlan.swift` — Routine — S — Cloud (FeedNotes `month-end` (nur Admins))
982. ✅ Doku `docs/COSTS-TEAM.md`? In `SAVINGS.md` ergänzt (Kostenstellen, Budgets, iPhone). — Doku — Pflege an einer Stelle — S — Cloud (SAVINGS.md „Cost centers, budgets and the iPhone“)
983. ✅ Kosten in Agentur-Rechnungen: Export je Konto/Kunde. — `lib/x-cost-centers.sh` — Agenturen — S — Cloud (über `deploys cost-centers --csv` mit einer Kostenstelle je Kunde)
984. ✅ Kosten-Schwellwert pro Projekt (`x-project-budget`) auf dem iPhone als Ampel. — Snapshot — Steuerung — S — Cloud (CostLogic.light, FeedWords)
985. Budgetüberschreitung sperrt Deploy? ⏭ zu hart; nur Hinweis im Dialog. — `Asks.swift` — Bewusstsein — S — Mac
986. ⏭ Hinweis im Deploy-Dialog „Budget zu 95 % verbraucht“. — `Asks.swift` — Bewusstsein — S — Mac — Deploy-Dialog braucht Xcode; der Text ist da (CostLogic.budgetHint).
987. ✅ Kosten-Daten-Alter („Stand vom Mac vor 3 h“). — Views — Ehrlichkeit — S — Cloud (CostLogic.age)
988. ✅ Test: Snapshot ohne Kostenfelder decodiert (ältere Macs). — Tests — kompatibel — S — Cloud (cost-tests.swift)
989. ✅ Test: negative oder NaN-Kosten werden verworfen. — Tests — robust — S — Cloud (CostLogic.clean)
990. CO₂-Schätzung? ⏭ keine belastbaren Daten der Anbieter. — — — — —

## N. Berichte

991. ✅ Wochenbericht auf dem iPhone (Deploys, Fehler, Wiederherstellung, Wartezeit, Kosten) als Text/Markdown teilen. — neu `WeeklyReport.swift` — Team-Update in Sekunden — M — Cloud (WeeklyReport.text (Logik; Ansicht folgt))
992. ✅ Monatsbericht mit Vergleich Vormonat. — `WeeklyReport.swift` — Management — S — Cloud (Kind .month, Spanne davor)
993. ✅ Quartalsbericht (DORA-Kennzahlen, Trend). — `WeeklyReport.swift` — Management — S — Cloud (Kind .quarter mit DORA)
994. ✅ Reine Logik DORA aus Verlauf (Häufigkeit, Lead Time, Fehlerquote, MTTR) über alle Projekte. — `InsightsLogic.swift` — vorhanden je Projekt; aggregiert — S — Cloud (WeeklyReport.dora)
995. ✅ DORA-Leistungsklasse (Elite/High/Medium/Low) nach öffentlicher Einteilung, mit Hinweis „Schätzung“. — `InsightsLogic.swift` — Einordnung — S — Cloud (WeeklyReport.bands, „(estimate)“)
996. ✅ CLI `deploys dora` (vorhanden) – gleiche Schwellen, gemeinsame Fixture. — Tests — Gleichstand — S — Cloud (DORA_BANDS in lib/x-dora.sh, ios/Tests/fixtures/dora-bands, tests/x/dora-bands.sh)
997. ✅ Bericht je Kostenstelle/Besitzer. — `WeeklyReport.swift` — Verantwortung — S — Cloud (WeeklyReport.groups .owner/.center)
998. ✅ Bericht je Konto/Kunde (Agenturen). — `WeeklyReport.swift` — Kundenbericht — S — Cloud (WeeklyReport.groups .account)
999. ✅ Bericht-Vorlagen (kurz, Management, technisch). — `WeeklyReport.swift` — passend für Leser — S — Cloud (WeeklyReport.Template short/management/technical)
1000. ⏭ Bericht als PDF (iOS `UIGraphicsPDFRenderer`). — Views — anhängbar — M — Mac — PDF-Ansicht braucht Xcode (UIGraphicsPDFRenderer); der Text ist Markdown.
1001. ✅ Bericht als CSV-Anhang (Rohdaten). — `WeeklyReport.swift` — weiterrechnen — S — Cloud (WeeklyReport.csv)
1002. ✅ Bericht ohne Projektnamen (Datenschutz-Modus) – Platzhalter „Projekt A“. — `Pseudonym.swift` — weitergeben — S — Cloud (WeeklyReport.pseudonyms)
1003. ⏭ Geplanter Bericht: Freitag 16 Uhr Mitteilung „Wochenbericht bereit“. — `NotePlan.swift` — Routine — S — Cloud — Die Mitteilung braucht einen Schalter in den Einstellungen (Xcode); Zeitpunkt und Text gibt es (ReportExtras.nextReady/readyNote).
1004. ⏭ Berichtszeitraum frei wählbar. — Views — flexibel — S — Mac — Auswahl-Ansicht braucht Xcode; die Logik nimmt beliebige Tage (Options.days).
1005. ✅ Kennzahl „Wartezeit bis live“ (Merge → Produktion) je Projekt. — `InsightsLogic.swift` — Durchfluss — S — Cloud (Durchlaufzeit Merge → live in WeeklyReport.dora)
1006. ✅ Kennzahl „Zeit im Status wartet“ Summe. — `InsightsLogic.swift` — Stau sichtbar — S — Cloud (ReportExtras.waiting)
1007. ✅ Kennzahl „Anteil Deploys außerhalb Arbeitszeit“. — `InsightsLogic.swift` — Belastung — S — Cloud (Numbers.outsideHours)
1008. ✅ Kennzahl „Freigabe-Wartezeit“ (C197) im Bericht. — `WeeklyReport.swift` — Engpass — S — Cloud (ReportExtras.approvalWait)
1009. ✅ Kennzahl „Break-Glass-Anzahl“. — `WeeklyReport.swift` — Prozessreife — S — Cloud (Numbers.forced)
1010. ✅ Kennzahl „Rollbacks“ mit Gründen (Fehlerklasse). — `WeeklyReport.swift` — Qualität — S — Cloud (Numbers.rollbacks; Ursachen der Fehlschläge unter 1011)
1011. ✅ Kennzahl „Fehlerklassen-Verteilung“ (`error_kind`). — `WeeklyReport.swift` — Ursachen — S — Cloud (Numbers.errorKinds)
1012. ✅ Kennzahl „Build-Dauer p50/p90“ je Projekt. — `InsightsLogic.swift` — Leistung — S — Cloud (Numbers.buildP50/buildP90)
1013. ✅ Reine Logik Perzentile (nächster Rang, leere Liste). — `InsightsLogic.swift` — testbar — S — Cloud (WeeklyReport.percentile)
1014. ⏭ Bericht-Diagramme als SwiftUI Charts (Mac-Teil), Daten aus reiner Logik. — Views — lesbar — M — Mac — SwiftUI Charts am Mac, braucht Xcode.
1015. ✅ Textbericht mit Sparklines aus Blockzeichen (▁▂▃▅▇) für Chat. — `WeeklyReport.swift` — ohne Bild — S — Cloud (WeeklyReport.sparkline/perDay)
1016. ✅ Reine Logik Sparkline-Zeichen. — `WeeklyReport.swift` — testbar — S — Cloud (WeeklyReport.sparkline)
1017. ✅ CLI `deploys report` (vorhanden) – Wochenformat identisch zur App (Abschnitte, Reihenfolge). — Doku/Tests — Gleichstand — S — Cloud (WeeklyReport.sections: erste sieben = deploys report)
1018. ✅ Prüfung: Abschnittsüberschriften CLI/App gleich. — `scripts/check-report-sections.py` — Konsistenz — S — Cloud (scripts/check-report-sections.py, in precheck)
1019. Bericht an Statuspage/Changelog? ⏭ eigener Bereich (Integrationen). — — — — —
1020. ⏭ SLA-Bericht: Verfügbarkeit nach `deploys slo` (vom Mac) im Snapshot. — Snapshot — Kundenberichte — S — Cloud — `deploys slo` läuft am Mac; im Phone-Feed fehlt ein SLO-Teil, die Fehlerbudget-Logik ist da (ReportExtras.errorBudget).
1021. ⏭ Fehlerbudget-Anzeige (SLO 99,9 %, verbraucht 40 %). — Insights — Steuerung — S — Cloud — Insights-Ansicht braucht Xcode; Logik: ReportExtras.errorBudget/says.
1022. ✅ Reine Logik Fehlerbudget (Minuten erlaubt/verbraucht). — `InsightsLogic.swift` — testbar — S — Cloud (ReportExtras.errorBudget)
1023. ✅ Bericht „Was ging diese Woche live“ für Nicht-Techniker (PR-Titel, keine SHAs). — `WeeklyReport.swift` — Produktteam — S — Cloud (WeeklyReport.wentLive/plain)
1024. ✅ Release-Notes je Woche gesammelt. — `WeeklyReport.swift` — Kommunikation — S — Cloud (WeeklyReport.releaseNotes)
1025. ⏭ Bericht-Versand per Mail-Entwurf (`mailto:`/MFMailCompose) ohne Server. — Views — einfach — S — Mac — Mail-Entwurf (MFMailCompose) braucht Xcode; Empfänger per MDM gibt es (`reportRecipients`).
1026. ✅ Empfängerliste per MDM (`reportRecipients`). — `ManagedConfig.swift` — Firmenstandard — S — Cloud (ManagedConfig `reportRecipients`)
1027. ✅ Bericht trägt „erzeugt auf iPhone, Stand …, Quelle API/Mac“. — `WeeklyReport.swift` — Herkunft — S — Cloud (WeeklyReport.footer)
1028. ✅ Bericht-Vergleich zweier Zeiträume nebeneinander. — `WeeklyReport.swift` — Wirkung von Maßnahmen — S — Cloud (Spanne davor im Text „(before: …)“)
1029. ✅ Jahresbericht (Wrapped für Teams, ohne Personen-Rangliste). — `InsightsLogic.swift` — Rückblick — S — Cloud (ReportExtras.year (keine Personen))
1030. ✅ Bericht „Projekte ohne Deploy seit 90 Tagen“ (Aufräumkandidaten). — `WeeklyReport.swift` — Kosten/Angriffsfläche — S — Cloud (ReportExtras.hygiene .stale)
1031. ✅ Bericht „Projekte ohne Besitzer“. — `WeeklyReport.swift` — Verantwortung — S — Cloud (.noOwner)
1032. ✅ Bericht „Projekte ohne Freigaberegel“ (Produktion ohne approvals). — `WeeklyReport.swift` — Compliance-Lücke — S — Cloud (.unguarded)
1033. ✅ Bericht „Projekte ohne Branch-Schutz“. — `WeeklyReport.swift` — Compliance-Lücke — S — Cloud (.unprotected)
1034. ✅ Bericht „Schlüssel bald ablaufend“. — `WeeklyReport.swift` — Betrieb — S — Cloud (keysExpiring (14 Tage))
1035. ✅ Bericht „Previews älter als 30 Tage öffentlich“. — `WeeklyReport.swift` — Datenschutz — S — Cloud (.oldPreviews)
1036. ✅ Hygiene-Bericht als Sammelpunkt (1030–1035) mit Punktzahl. — `WeeklyReport.swift` — ein Blick — S — Cloud (ReportExtras.hygiene score wie project-hygiene)
1037. ✅ CLI `deploys hygiene` gleicher Inhalt. — neu `lib/x-hygiene.sh` — Gleichstand — M — Cloud (als `deploys project-hygiene` (gleiche Punktzahl; Branch-Schutz, Previews und Schlüssel nur am iPhone, da sie Host-APIs brauchen))
1038. ✅ Tests für Hygiene-Regeln (bash/Swift). — Tests — Absicherung — S — Cloud (report-tests.swift, tests/x/project-hygiene.sh)
1039. ⏭ Bericht-Kennzahlen im Widget (groß): DORA-Vier. — `widgets/` — Team-Bildschirm — S — Mac — Widget braucht Xcode.
1040. ⏭ iPad-Dashboard-Modus (Vollbild, automatisch aktualisiert, Wandmonitor). — Views — Team-Monitor — M — Mac — iPad-Ansicht braucht Xcode.
1041. ⏭ Dashboard-Modus sperrt Aktionen (nur Anzeige) und Bildschirmsperre aus (Guided Access empfohlen). — Views — sicher im Flur — S — Mac — entfällt mit 1040.
1042. ⏭ Dashboard ohne Namen (Datenschutz im Flur) per Schalter. — Views — Datenschutz — S — Mac — entfällt mit 1040.
1043. ✅ Bericht-Zeitzone fest (Teamzeit) statt Gerätezeit. — `WeeklyReport.swift` — gleiche Zahlen für alle — S — Cloud (Zeitzone des Teams statt Gerätezeit)
1044. ✅ Test: Bericht über Monatsgrenze und Sommerzeit. — Tests — korrekt — S — Cloud (report-tests: Sommerzeit und Monatsgrenze in Berlin)
1045. ✅ Test: leerer Zeitraum → „keine Deploys“ statt Division durch 0. — Tests — robust — S — Cloud (leerer Zeitraum: „No deploys in this time.“, keine Division durch 0)
1046. ✅ Bericht-Kopf mit Filtern (welche Konten, Projekte). — `WeeklyReport.swift` — nachvollziehbar — S — Cloud (Options.filters im Kopf)
1047. ⏭ Bericht als Kurzbefehl-Ausgabe (Text) für Automationen. — `Intents.swift` — Integration — S — Mac — Kurzbefehl (App Intent) braucht Xcode; der Text ist WeeklyReport.text.
1048. ⏭ Siri „Wie lief die Woche?“ (gesprochene Zusammenfassung). — `Spoken.swift` — bequem — S — Cloud — Siri-Intent braucht Xcode; der Satz ist ReportExtras.spoken.
1049. ✅ Reine Logik gesprochener Wochensatz. — `Spoken.swift` — testbar — S — Cloud (ReportExtras.spoken)
1050. ✅ Doku `docs/REPORTS.md`? In `JOURNAL.md` „Berichte“ erweitern (iPhone-Teil). — Doku — eine Stelle — S — Cloud (JOURNAL.md „Reports on the iPhone“)

## O. Bereitschaft und Vorfälle (Incident)

1051. ✅ Bereitschaft vom Mac (`deploys oncall`) im Snapshot (`oncall: {name, until}`), Name maskierbar. — `shared/DeploySnapshot.swift` — löst 72-H120 — S — Cloud (im Phone-Feed statt Snapshot: `oncall.until`)
1052. ✅ Anzeige „Bereitschaft: dev-two bis Mo 08:00“ in der Kopfzeile. — `ListExtras.swift` — wer ist dran — S — Mac
1053. ✅ „Ich habe Bereitschaft“-Modus: Mitteilungen zeitkritisch? (braucht Time-Sensitive-Berechtigung → Mac). — `NotePlan.swift` — Bereitschaft hört es — S — Mac (zeitkritisch nur bei Bereitschaft (Entitlement gesetzt, Gerät prüft))
1054. ✅ Bereitschafts-Modus hebt Ruhezeiten für Prod-Fehler auf. — `NoteRules.swift` — kein verpasster Ausfall — S — Cloud
1055. ✅ Reine Logik Ruhezeit-Ausnahme bei Bereitschaft. — `NoteRules.swift` — testbar — S — Cloud
1056. ✅ Vorfall starten: „Incident“-Knopf am fehlgeschlagenen Projekt → Vorfall-Notiz mit Zeit, Projekt, letzter guter Deploy. — neu `Incident.swift` — strukturiert — M — Cloud
1057. ✅ Vorfall-Zeitachse (Ereignisse: erkannt, Rollback, behoben) automatisch aus Aktionen. — `Incident.swift` — Nachbereitung — M — Cloud
1058. ✅ Vorfall-Notizen manuell ergänzen. — Views — vollständig — S — Mac
1059. ✅ Vorfall beenden → Zusammenfassung (Dauer, Auswirkung, Ursache-Vermutung) zum Teilen. — `Incident.swift` — Post-Mortem-Start — S — Cloud
1060. ✅ CLI `deploys incident` (vorhanden) – Format teilen, gemeinsame Felder. — Doku/Tests — Gleichstand — S — Cloud (gleiche Überschriften, Test)
1061. ✅ Vorfall ins Audit-Log. — `AuditLog.swift` — Nachweis — S — Cloud
1062. ✅ Vorfall-Vorlage für Post-Mortem (Markdown, blameless). — `Template.swift` — Kultur — S — Cloud
1063. ✅ Schnell-Rollback aus Mitteilung → App öffnet Rollback-Dialog (Face ID). — `NotePlan.swift` — Minuten sparen — S — Cloud
1064. ✅ „Letzter guter Stand“ hervorgehoben im Verlauf. — `DeployHistory.swift` — schnelle Wahl — S — Mac
1065. ✅ Reine Logik letzter guter Deploy (READY, nicht der aktuelle, nicht älter als Policy). — `HistoryInsight.swift` — testbar — S — Cloud
1066. ✅ Vorfall-Status im Widget (rot, Dauer). — `widgets/` — sichtbar — S — Mac (Widget „Ausfälle“)
1067. ⏭ Live Activity für offenen Vorfall (Dauer läuft). — `DeployActivity.swift` — im Blick — M — Mac — eine zweite Live Activity braucht eigene ActivityAttributes und Gerätetests; der offene Vorfall steht im Widget und oben in der Liste
1068. ✅ Anbieter-Ausfall vs. eigener Fehler unterscheiden (Statusseiten-Banner vorhanden) – im Vorfall vermerken. — `Incident.swift` — richtige Ursache — S — Cloud (als Schalter im Vorfall (die App liest keine Statusseiten))
1069. ✅ PagerDuty/Opsgenie-Link je Projekt (Teamdatei `incidentUrl`), nur öffnen. — Schema, Views — Weg zum Werkzeug — S — Cloud
1070. ✅ Prüfung: `incidentUrl` nur https; Host-Liste per MDM `allowedLinkHosts`. — `SafeLink` — Phishing — S — Cloud
1071. ✅ Eskalations-Text kopieren („shop seit 25 min down, Rollback läuft“). — `Incident.swift` — Kommunikation — S — Cloud
1072. ✅ Statusseiten-Text-Vorschlag (Kunde): „Wir untersuchen …“, en/de. — `Template.swift` — Kommunikation — S — Cloud (im Vorfall statt `Template.swift`)
1073. ✅ Vorfall-Statistik (MTTA/MTTR) in Bericht. — `WeeklyReport.swift` — Reife — S — Cloud (in Insights (30 Tage))
1074. ✅ MTTA = Zeit bis „Incident gestartet“ nach Fehler-Mitteilung. — `Incident.swift` — Kennzahl — S — Cloud
1075. ✅ Vorfall-Übergabe an nächste Bereitschaft (Handover vorhanden) inkl. offener Vorfälle. — `Handover` — Kontinuität — S — Cloud
1076. ✅ Offene Vorfälle älter als 24 h → Erinnerung. — `NotePlan.swift` — Abschluss — S — Cloud
1077. ✅ Vorfall-Schweregrad (SEV1–4) mit Definition aus Teamdatei. — Schema, `Incident.swift` — Sprache des Teams — S — Cloud
1078. ✅ Freeze automatisch bei SEV1 vorschlagen (nur Vorschlag). — `Incident.swift` — Stabilisieren — S — Cloud (nur Hinweis)
1079. ✅ Doku `docs/INCIDENTS.md`? In `TEAM.md` „Vorfälle“ (iPhone + CLI). — Doku — Prozess — S — Cloud (in `TEAM.md` „Incidents“)
1080. ✅ Health-Check der Live-URL (72-B45 ⏭) bleibt ⏭; stattdessen Mac-Ergebnis `deploys health` im Snapshot. — Snapshot — Verfügbarkeit sichtbar — S — Cloud (im Phone-Feed (`health`))

## P. Integrationen (Chat, ITSM, Tickets) ohne neuen Server

1081. Teilen an Slack/Teams über das iOS-Teilen-Blatt (Text, keine API). — Views — einfach — S — Mac ✅ „Zusammenfassung in einen Chat teilen“ im Vorfall (Teilen-Blatt, Slack/Teams)
1082. Text-Formate für Slack (mrkdwn) und Teams (Markdown) wählbar. — neu `ChatFormat.swift` — schön im Chat — S — Cloud ✅ `ios/App/ChatFormat.swift`
1083. Reine Logik Formatwandlung (Fett, Links, Listen, Escaping von `<`, `&`). — `ChatFormat.swift` — testbar — S — Cloud ✅ getestet in `ios/Tests/integration-tests.swift`
1084. Jira-Ticket-Links aus Commits erkennen und öffnen (Basis-URL per MDM `ticketBaseUrl`). — `PendingInfo.swift` — Kontext — S — Cloud ✅ `ios/App/TicketLinks.swift`, MDM `ticketBaseUrl`, im Commit-Menü
1085. Reine Logik Ticket-Link-Bau (nur https, Host aus MDM). — `Template.swift` — sicher — S — Cloud ✅ nur https, Host aus MDM (`TicketLinks.base`)
1086. ServiceNow-Change-Nummern (`CHG0012345`) erkennen. — `ChangeClass.swift` — ITSM — S — Cloud ✅ `CHG0012345` mit MDM `changeBaseUrl`
1087. Linear/GitHub-Issue-Verweise (`#123`) zu Links. — `PendingInfo.swift` — Kontext — S — Cloud ✅ `#123` → Issue im Repo des Commits
1088. Prüfung check-hosts: Ticket-Hosts nur aus MDM, nie fest im Code. — `check-hosts.py` — Regel — S — Cloud ✅ `ios/Tests/check-hosts.py`: keine Tracker-Hosts im Code, `TicketLinks.base` nur aus ManagedConfig
1089. Kurzbefehle-Aktionen für Automationen der Firma (Status als JSON-Text). — `Intents.swift` — Integration — S — Mac ✅ Kurzbefehl „Deploy-Stand als JSON“ (`StatusJSONIntent`)
1090. Reine Logik Status-JSON (stabiles Schema, Version). — neu `StatusExport.swift` — Automationen verlassen sich darauf — S — Cloud ✅ `ios/App/StatusExport.swift`, Version 1
1091. Schema-Datei für Status-JSON im Repo. — `docs/` — dokumentiert — S — Cloud ✅ `docs/status-export.schema.json`
1092. Prüfung: Swift-Ausgabe passt zum Schema (Fixture). — Tests — Konsistenz — S — Cloud ✅ Test prüft die Schlüssel gegen das Schema
1093. Mac-Integration `integrations/notify` (vorhanden) – iPhone-Ereignisse über Audit-Import zusätzlich posten. — `integrations/notify` — eine Chat-Spur — M — Cloud ⏭ watch.sh folgt dem Journal mit eigener Marke; iPhone-Ereignisse teilt die App selbst über das Teilen-Blatt (1081), ein zweiter Lesezeiger fürs Audit wäre doppelte Buchführung
1094. Webhook vom Handy? ⏭ neuer Host je Firma = Schlüsselabfluss-Risiko; nur über Mac. — — — — —
1095. Teilen-Text mit Prüfsumme der Zahlen (Empfänger erkennt Bearbeitung grob)? ⏭ ohne Signatur wertlos; stattdessen Export-Hash im Kopf (266). — — — — —
1096. Kalender-Einträge für geplante Deploys (EventKit, nur auf Wunsch). — Views — Planung — M — Mac ⏭ EventKit braucht Kalender-Berechtigung und Gerätetests; Fenster und Freezes gibt es schon als Kalender-Datei (`deploys calendar`, .ics), die jeder Kalender abonniert
1097. Erinnerungen-App: „Freigabe geben“ als Erinnerung (EventKit). — Views — Arbeitsliste — S — Mac ⏭ EventKit-Erinnerungen brauchen Berechtigung und Gerätetests; offene Freigaben zeigt die App selbst und die Action im PR (1108)
1098. Shortcuts-Beispiele in Doku (Firmen-Automation: jeden Morgen Bericht in Teams teilen). — `docs/IPHONE.md` — Inspiration — S — Cloud ✅ `docs/IPHONE.md` Kurzbefehl 6 (Stand jeden Morgen in den Firmen-Chat)
1099. ✅ Datadog/Sentry-Link je Projekt (Teamdatei `monitoringUrl`). — Schema, Views — schneller Kontext — S — Cloud
1100. ✅ Grafana-Link je Projekt (`dashboardUrl`). — Schema — Kontext — S — Cloud
1101. ✅ Runbook-Link je Projekt (`runbookUrl`) im Fehlerfall prominent. — Schema, `FailureHint` — schnelle Hilfe — S — Cloud (im Vorfall-Abschnitt zuerst)
1102. ✅ Teamdatei-Links validieren (https, Länge). — `TeamFile.swift`, `lib/team.sh` — sicher — S — Cloud
1103. ✅ Links-Abschnitt im Detail („Runbook, Monitoring, Incident“). — `ProjectDetail.swift` — ein Ort — S — Mac (im Abschnitt „Vorfall“/„Team-Links“)
1104. ✅ CLI `deploys open <project> runbook` öffnet dieselben Links. — `deploys` — Gleichstand — S — Cloud
1105. ✅ Doku: Teamdatei-Links. — `docs/TEAM.md` — Konfiguration — S — Cloud
1106. MCP-Server: Audit-Ereignisse lesbar (`audit_list` Tool, nur lesen). — `integrations/mcp` — Agenten fragen „wer hat deployt“ — M — Cloud ✅ MCP `deploys_audit_list`
1107. MCP-Server: Freigabe-Status-Tool (`approval_status`). — `integrations/mcp` — Agenten bereiten vor — M — Cloud ✅ MCP `deploys_approval_status`
1108. GitHub-Action: Freigabe-Prüfung als Job (`deploys team ask --json` → Kommentar). — `integrations/action` — sichtbar im PR — M — Cloud ✅ `integrations/action/examples/team-approval.yml`
1109. Statuspage-Integration (vorhanden) – Wartungsfenster aus Teamdatei ankündigen (Text erzeugen, Mac postet). — `integrations/statuspage` — Kommunikation — M — Cloud ⏭ die Statusseite kündigt Wartungsfenster schon aus `statuspage.json` (`maintenance`) an; die Teamdatei kennt nur Freeze und Fenster, eine zweite Quelle wäre doppelt
1110. VS-Code-Erweiterung zeigt Freeze/Freigabe (über CLI JSON). — `integrations/vscode` — Entwickler sehen Regeln — M — Cloud ⏭ Freeze zeigt die Erweiterung schon (`deploys status`/`freeze --json`); Freigaben stehen im PR-Kommentar (1108) und über MCP `deploys_approval_status` im Editor-Agenten

## Q. Verteilung im Unternehmen (Apple Business Manager, Versionen)

1111. ✅ Doku: Custom App über Apple Business Manager (privat für eine Firma) – wann sinnvoll. — `docs/MDM.md` — Firmenverteilung — S — Cloud (MDM.md, Verteilung)
1112. ✅ Doku: Volumenlizenz (VPP) der öffentlichen App, Zuweisung per MDM. — `docs/MDM.md` — Verteilung — S — Cloud (MDM.md, Verteilung)
1113. ✅ Mindestversion per MDM (`minimumAppVersion`): ältere App zeigt „Update nötig“ und sperrt Deploys. — `ManagedConfig.swift` — Sicherheitsfixes durchsetzen — S — Cloud (DC-P001, war schon da)
1114. ✅ Reine Logik App-Versionsvergleich (Marketing-Version, Build). — `ManagedConfig.swift` — testbar — S — Cloud (`ManagedConfig.version`, auch „1.2.3 (45)“; distribution-tests)
1115. ✅ „Was ist neu“ für Admins: sicherheitsrelevante Änderungen markiert. — Insights „Was ist neu“ — Admin-Info — S — Cloud (`WhatsNew.isSecurity`, Schild in Insights; whatsnew-security-tests)
1116. ✅ App-Version und Build im Diagnose-Text (vorhanden?) und MDM-Feedback. — `Diagnostics.swift` — Inventar — S — Cloud (Diagnose hatte den Build schon; MDM-Feedback `appBuild`)
1117. ✅ TestFlight-Kanal für Firmen-Pilotgruppen – Doku. — Doku — Pilotierung — S — Cloud (MDM.md)
1118. ✅ Rückwärtskompatibilität der Einstellungen bei Downgrade (neuere Datei → Hinweis vorhanden `newer`). — vorhanden; Test — S — Cloud (Test „settings file: a newer version“ in ios/Tests/main.swift)
1119. ⏭ Konfigurationsprofil-Beispiel (mobileconfig) nur mit AppConfig-Teil (keine Zertifikate). — `docs/examples` — IT-Start — S — Cloud — iOS nimmt die App-Konfiguration per MDM-Befehl, nicht als .mobileconfig-Profil; das Beispiel ist `docs/examples/managed-app-config.plist` (ohne Zertifikate)
1120. ✅ Prüfung: Beispielprofil plist-gültig, keine Geheimnisse. — `check-managed-config.py` — korrekt — S — Cloud (check-managed-config.py: keine Schlüssel-Werte in Beispielen)
1121. ✅ Lokalisierte Admin-Doku (en/de) für MDM. — Doku — DACH-IT — S — Cloud (MDM.md und MDM.de.md)
1122. ✅ Hinweis in App Store-Beschreibung „unterstützt Managed App Configuration“. — `ios/AppStore` — Auffindbar — S — Cloud (ios/AppStore en/de, „FOR COMPANIES“)
1123. ✅ check-appstore.py: Textlänge nach Ergänzung. — Prüfung — korrekt — S — Cloud (check-appstore.py prüft Länge und den Satz)
1124. ✅ Supportzeitraum je iOS-Version dokumentieren (welche iOS-Versionen unterstützt). — Doku — IT-Planung — S — Cloud (MDM.md: iOS 18 und neuer)
1125. ✅ Sicherheits-Update-Hinweis: Admin-Mitteilung über Release-Notes (Website-Feed, kein App-Abruf). — `site/` — Information — S — Cloud (MDM.md verlinkt den Feed)
1126. ✅ RSS/Atom-Feed nur für sicherheitsrelevante Releases. — `site/` — IT abonniert — S — Cloud (`site/security.xml` aus CHANGELOG.md, build-docs.py)
1127. ✅ Prüfung: Feed gültig (check-site). — Prüfung — korrekt — S — Cloud (check-site.py)
1128. ✅ App-Konfiguration „Kiosk/Dashboard“ für Team-iPads (Single App Mode) – Doku. — `docs/MDM.md` — Wandmonitor — S — Cloud (MDM.md, Wandmonitor)
1129. Shared iPad? ⏭ (siehe 423). — — — — —
1130. ✅ Erkennung „App läuft im Single App Mode“ (`UIAccessibility.isGuidedAccessEnabled`) → Dashboard-Modus vorschlagen. — Views — Komfort — S — Mac (`GuidedAccessHint`, WallModeOffer in der Liste, Bildschirm bleibt an)

## R. Mehrere Mandanten, Agenturen und Kunden

1131. ✅ Mandanten-Ansicht: Projekte gruppiert nach Konto/Kunde mit Summenzeile. — `ListMore.swift` — Agenturen — M — Mac (`ClientOverview` über der Liste, TenantViews.swift)
1132. ✅ Reine Logik Gruppierung nach Konto mit Zählern. — `ListMore.swift` — testbar — S — Cloud (`Tenants.groups`, tenants-tests)
1133. ✅ Kunden-Etikett je Projekt (lokal, wenn Konto mehrere Kunden enthält). — `Accounts.swift` — feine Trennung — S — Cloud („Kunde …“ im Projektmenü, sonst die Kostenstelle vom Mac)
1134. ✅ Filter `client:nord`. — `ListQuery.swift` — schnell — S — Cloud (`client:`/`kunde:`, auch `-client:`)
1135. ✅ Kundenbericht ohne andere Kunden (strikt gefiltert, Test). — `WeeklyReport.swift` — keine Fremddaten — S — Cloud (`Tenants.report`/`only`: ohne Konto, Kostenstelle und andere Projekte)
1136. ✅ Test: Bericht für Kunde A enthält keinen Namen von Kunde B. — Tests — Datentrennung — S — Cloud (tenants-tests)
1137. ✅ Screenshot-Modus „nur Kunde A“ (alle anderen ausgeblendet). — Views — Kundentermine — S — Mac (ein Kunde gefiltert: die Übersicht mit anderen Kunden verschwindet)
1138. ✅ Kundenspezifische Freeze-Zeiten (Teamdatei je Repo). — `Freeze.swift` — passt — S — Cloud (vorhanden: `freeze` in der Teamdatei des Kunden-Repos; TEAM.md „Agencies and clients“)
1139. ✅ Kundenspezifische Freigeber (Kunde gibt frei). — `Approvals.swift` — Agentur-Abläufe — S — Cloud (vorhanden: Freigaben sind Reviews im Kunden-Repo, `approvals` je Projekt; TEAM.md)
1140. ✅ Kunden-Kontakt-Link (Teamdatei `contactUrl`). — Schema — schneller Kontakt — S — Cloud
1141. ✅ Mandanten-Wechsel mit Face ID (Option für sensible Kunden). — `LockGrace.swift` — Schutz — S — Mac (Kunde gedrückt halten: „Erst nach Face ID zeigen“)
1142. ✅ Kostenaufstellung je Kunde (aus Kostenstellen). — `lib/x-cost-centers.sh` — Abrechnung — S — Cloud (Kostenstelle = Kunde: `deploys cost-centers`, das iPhone nimmt sie als Kunden)
1143. ✅ Kunden-Archiv: Konto „beendet“, nur noch Audit, keine Abrufe. — `Accounts.swift` — Vertragsende — S — Cloud (`Account.ended`, `Tenants.reads`; Logik, die iPhone-Kontenseite fehlt noch)
1144. ✅ Daten eines beendeten Kunden löschen (mit Bericht). — `Wipe.swift` — Vertragspflicht — S — Cloud (`Tenants.removal`/`removalReport`; Audit bleibt)
1145. ✅ Hinweis, wenn Projekt in zwei Kundenkonten gleich heißt. — `Accounts.swift` — Verwechslung — S — Cloud (`Tenants.sameNames`, Hinweis in der Übersicht)
1146. ⏭ Mandanten-Farben im Widget. — `widgets/` — Überblick — S — Mac — die Widgets lesen nur den Snapshot der App Group; Kunden-Etiketten sind iPhone-lokal und die Widgets zeigen Summen, keine Kundenzeilen. Kundenfarben dort bräuchten ein eigenes Widget
1147. ✅ Agentur-Übersicht „Kunden mit Fehlern“ als oberste Zeile. — Views — Priorität — S — Mac („Kunden mit Fehlern“ als oberste Zeile)
1148. ✅ Doku: Deploy Center für Agenturen (Konten, Berichte, Datentrennung). — `docs/` neu oder `TEAM.md` — Zielgruppe — M — Cloud (TEAM.md/TEAM.de.md „Agencies and clients“, IPHONE.md)
1149. CLI: `deploys --account <label>` (Mac-Konten) – Gleichstand? ⏭ Mac nutzt CLI-Logins; eigener Umbau. — — — — —
1150. Snapshot je Konto getrennt? ⏭ ein Snapshot mit Kontofeld reicht (A20). — — — — —

## S. Admin-Policy, Durchsetzung und Prüfungen

1151. ✅ (`ios/App/Policy.swift` (`Policy.decide`, `facts` + `combine`)) Policy-Engine: eine Funktion `Policy.decide(action, project, context) -> Decision{allowed, reasons, source}`. — neu `ios/App/Policy.swift` — eine Stelle für Rolle, Freeze, Freigabe, MDM, Arbeitszeit — M — Cloud
1152. ✅ (alle Gründe in `Decision.reasons`) Entscheidungsgründe als Liste (alle, nicht nur der erste). — `Policy.swift` — vollständige Erklärung — S — Cloud
1153. ✅ (`Policy.order`, docs/POLICY.md) Reihenfolge der Prüfungen fest und dokumentiert (Gerät → MDM → Rolle → Projektliste → Freeze → Fenster → Freigabe → Ticket). — `Policy.swift`, Doku — nachvollziehbar — S — Cloud
1154. ✅ (`Policy.auditEntry` (`policy.refused` mit Codes und Version)) Policy-Entscheidung im Audit-Log bei jeder Ablehnung. — `AuditLog.swift` — Nachweis — S — Cloud
1155. ⏭ (Mac: SwiftUI-Ansicht braucht Xcode; die Logik (`Policy.decide`, `Policy.explain`) steht bereit) Policy-Simulation: „Was wäre, wenn ich jetzt shop deploye?“ ohne Aktion. — Views — Selbsthilfe — S — Mac
1156. ✅ (tests/fixtures/shared/policy-table.json (63 Fälle), ios/Tests/policy-tests.swift) Policy-Tabelle-Tests (Entscheidungstabelle als Fixture mit 50 Fällen). — `ios/Tests/fixtures/policy` — Absicherung — M — Cloud
1157. ✅ (`deploys policy decide` beantwortet dieselbe Tabelle (tests/ios-rule-tests.sh)) Gleiche Entscheidungstabelle gegen CLI (`deploys policy explain <project> --json`). — neu `lib/x-policy.sh` — Gleichstand — L — Cloud
1158. ✅ (`deploys policy explain <project> [--json]` (lib/x-policy.sh)) CLI `deploys policy explain` zeigt dieselben Gründe. — `lib/x-policy.sh` — Mac-Nutzer — M — Cloud
1159. ✅ (scripts/check-policy-codes.py (Swift, bash, docs/POLICY*.md)) Prüfung: Policy-Gründe-Codes in Swift, bash und Doku gleich. — `scripts/check-policy-codes.py` — Konsistenz — S — Cloud
1160. ✅ (`Policy.codes` (21 Codes)) Gründe-Codes stabil (`role.viewer`, `freeze.active`, `approval.missing`, `mdm.deploy.off`, `hours.outside`, `ticket.missing`, `device.passcode`). — `Policy.swift` — Support — S — Cloud
1161. ✅ (`facts.failed` → `check.failed`, Test über alle Stufen) Fail-closed-Grundsatz als Test: jeder Fehler in einer Prüfung → nicht erlaubt. — Tests — Sicherheit — S — Cloud
1162. ✅ (`Decision.version` (SHA-256 der Fakten)) Policy-Version im Audit-Log (Hash aller Eingaben). — `Policy.swift` — Beweis — S — Cloud
1163. ⏭ (Mac: SwiftUI-Ansicht braucht Xcode; `Policy.describe` liefert den Inhalt mit Quellen) Admin-Ansicht „Geltende Policy“ (zusammengeführt, mit Quellen). — Views — Transparenz — M — Mac
1164. ✅ (`Policy.describe` (ohne Logins)) Text der geltenden Policy teilen. — `Policy.swift` — an IT — S — Cloud
1165. ✅ (`Policy.drift`) Policy-Drift: Gerät weicht von Teamdatei ab (lokal verschärft) – anzeigen. — `Policy.swift` — Klarheit — S — Cloud
1166. ✅ (`ios/App/AdminChecklist.swift`) Admin-Prüfliste „Firmenstart“ (MDM gesetzt? Teamdatei? Rollen? Freigaben? Audit?). — neu `AdminChecklist.swift` — Einführung — S — Cloud
1167. ✅ (`deploys team doctor`: Default-Branch, Schutz, CODEOWNERS, Freigaben, Beobachter) CLI `deploys team doctor` prüft Teamdatei, Branch-Schutz, Observer, Freigaben je Repo. — `lib/team.sh` — Einführung — M — Cloud
1168. ✅ (`deploys team doctor --json`) `team doctor --json`. — `lib/team.sh` — Automatisierung — S — Cloud
1169. ✅ (tests/team-tests.sh) Tests für `team doctor`. — `tests/` — Absicherung — S — Cloud
1170. ✅ (Beschreibungen für alle Felder in docs/deploy-center.schema.json) Teamdatei-Schema mit Beschreibungen in en (Editor zeigt Hilfe). — `docs/deploy-center.schema.json` — Komfort — S — Cloud
1171. ✅ (scripts/check-team-schema.py) Prüfung: jedes Schema-Feld in `docs/TEAM.md` erwähnt. — `scripts/check-team-schema.py` — Doku vollständig — S — Cloud
1172. ✅ (scripts/check-team-schema.py (ganze JSON-Blöcke aus TEAM/POLICY)) Prüfung: Beispiele in `docs/TEAM.md` (JSON-Blöcke) validieren gegen Schema. — `check-team-schema.py` — korrekte Beispiele — M — Cloud
1173. ✅ (scripts/check-schema.py (schon da), von check-team-schema.py genutzt) Schema-Validator ohne Fremdpaket (eigener Mini-Validator für genutzte Teilmenge). — Python — keine Abhängigkeit — M — Cloud
1174. ✅ (`deploys team init --strict`) Teamdatei-Generator `deploys team init --strict` (Vorlage mit Freigaben, Freeze, Rollen). — `lib/team.sh` — schneller Start — S — Cloud
1175. ✅ (`deploys policy template small|regulated|agency` (= `team init --template`)) Vorlagen „klein“, „regulierte Branche“, „Agentur“. — `lib/team.sh` — passend — S — Cloud
1176. ✅ (`deploys policy diff <alt> <neu>`) Teamdatei-Änderungs-Vorschau: was ändert sich für welches Projekt (diff der effektiven Regeln). — `lib/x-policy.sh` — sichere Änderung — M — Cloud
1177. ✅ (integrations/action/examples/team-lint.yml (validate + diff in der Job-Zusammenfassung)) GitHub-Action prüft Teamdatei-Änderungen im PR (`team lint`). — `integrations/action` — kaputte Regeln verhindern — S — Cloud
1178. ✅ (docs/TEAM.md „Protect the file: CODEOWNERS“) CODEOWNERS-Empfehlung für `deploy-center.json` (Admins). — Doku — Regeln geschützt — S — Cloud
1179. ✅ (`AdminChecklist.warning` / `owners` (Logik; Anzeige braucht den Mac)) App warnt, wenn Teamdatei nicht durch CODEOWNERS geschützt ist. — `TeamFile.swift` — Härtung — S — Cloud
1180. ✅ (Teamdatei wird nur vom Default-Branch gelesen; `team doctor` nennt ihn) CLI `deploys team doctor` prüft auch, ob die Teamdatei auf dem Default-Branch liegt (nicht nur in einem Zweig). — `lib/team.sh` — Regel wirkt wirklich — S — Cloud
1181. ✅ (`exceptions` in Schema, `team validate`, `Policy.extras`, CLI) Policy-Ausnahmen mit Ablaufdatum (`exceptions: [{project, rule, until, reason}]`). — Schema, `Policy.swift`, `lib/team.sh` — kontrollierte Ausnahmen — M — Cloud
1182. ✅ (`Policy.expiring`, `deploys policy exceptions` („ends soon“)) Ablaufende Ausnahmen → Erinnerung 7 Tage vorher. — `NotePlan.swift`, CLI — keine Dauer-Ausnahmen — S — Cloud
1183. ✅ (`Policy.reportLines`, `deploys policy exceptions`) Ausnahmen im Bericht. — `WeeklyReport.swift` — Transparenz — S — Cloud
1184. ✅ (ohne Grund ungültig (Swift, jq, Schema)) Ausnahmen ohne Grund ungültig. — `Policy.swift` — Disziplin — S — Cloud
1185. ✅ (Test „an ended exception does not count“) Test: abgelaufene Ausnahme greift nicht. — Tests — korrekt — S — Cloud
1186. ✅ (`previewPolicy`) Policy für Previews getrennt (`previewPolicy`). — Schema — Previews frei, Prod streng — S — Cloud
1187. ✅ (`rollbackPolicy`) Policy für Rollback getrennt (`rollbackPolicy`). — Schema — Notfall — S — Cloud
1188. ✅ (docs/POLICY.md „Cancel is always allowed“) Policy für Abbruch (immer erlaubt, dokumentiert). — Doku — klar — S — Cloud
1189. ✅ (`bulkPolicy`) Policy für Massenaktionen (`bulkPolicy`). — Schema — Schaden begrenzen — S — Cloud
1190. ✅ (Test: eine Entscheidung < 50 ms, 500 Projekte) Policy-Prüfungen messen (Dauer) – Ziel < 50 ms ohne Netz. — Tests — flüssig — S — Cloud

## T. Doku und Website für Unternehmen

1191. `docs/ENTERPRISE.md` (en/de): Überblick, was es gibt, was nicht, Links zu MDM, TEAM, AUDIT, COMPLIANCE, KEYS. — Doku — Einstieg — M — Cloud — ✅ `docs/ENTERPRISE.md` und `ENTERPRISE.de.md`
1192. In `scripts/build-docs.py` `PAGES` aufnehmen. — Build — auf der Website — S — Cloud — ✅ `enterprise` in `PAGES`, Sitemap und llms.txt
1193. Website-Seite „Teams“ (site/teams/) mit ehrlichen Aussagen. — `site/` — Vertrieb — M — Cloud — ✅ gab es schon (`site/teams/`, en/de); verlinkt jetzt ENTERPRISE
1194. JSON-LD und Titel für die Seite (check-site). — `site/` — SEO — S — Cloud — ✅ gab es schon (JSON-LD und Titel, check-site)
1195. FAQ-Einträge: „Kann ich die App per MDM verteilen?“, „Gibt es SSO?“, „Wo liegen Daten?“, „Gibt es ein zentrales Audit-Log?“. — `docs/FAQ.md` (+de) — Fragen vorweg — S — Cloud — ✅ vier Fragen in `FAQ.md` und `FAQ.de.md`
1196. Glossar: MDM, AppConfig, Break-Glass, Freeze, CAB, SoD. — `docs/GLOSSARY.md` (+de) — Begriffe — S — Cloud — ✅ MDM, AppConfig, Break glass, CAB, SoD in `GLOSSARY.md` (+de); Freeze gab es
1197. Sicherheitsfragebogen-Antworten (875) verlinken. — Doku — Einkauf — S — Cloud — ✅ aus ENTERPRISE verlinkt (`SECURITY-QUESTIONNAIRE.md`)
1198. Architektur-Diagramm iPhone ↔ Anbieter ↔ Mac (Text/ASCII). — `docs/ARCHITECTURE.md` — Verständnis — S — Cloud — ✅ Textbild in `ARCHITECTURE.md` (+de)
1199. Bedrohungsmodell (488) verlinkt aus SECURITY.md. — Doku — Prüfer — S — Cloud — ✅ das Bedrohungsmodell steht in `SECURITY.md#threat-model`; ENTERPRISE verlinkt es, check-links prüft das
1200. Rollen-Matrix (644) in ENTERPRISE.md. — Doku — Überblick — S — Cloud — ✅ Kurzfassung in ENTERPRISE, die eine Tabelle bleibt in `TEAM.md` (mit der App abgeglichen)
1201. „Einführung in 30 Minuten“-Anleitung für Team-Admins. — Doku — schneller Start — S — Cloud — ✅ ENTERPRISE „Rolling it out in 30 minutes“
1202. Checkliste vor Produktion (Teamdatei, Branch-Schutz, Freigaben, MDM, Audit-Export). — Doku — vollständig — S — Cloud — ✅ ENTERPRISE „Before production“
1203. Doku-Seite „Datenfluss“ (661). — Doku — DSFA — S — Cloud — ✅ gab es schon (`docs/IPHONE-DATA.md`)
1204. Prüfung: ENTERPRISE.md verlinkt alle Enterprise-Seiten (Liste im Check). — `check-links.py` — vollständig — S — Cloud — ✅ `check-links.py` `enterprise_hub` (`ENTERPRISE_PAGES`)
1205. Changelog-Abschnitt „Für Admins“ (Fragmente mit `Admin:`). — `changes/README.md` — Admin liest gezielt — S — Cloud — ✅ `changes/README.md`: `Admin:`
1206. Release-Notes-Seite filtert `Admin:`/`Security:`. — `site/` — gezielt — S — Cloud — ✅ Filter Alle/Admin/Security auf der Changelog-Seite (`scripts/docs-assets/docs.js`)
1207. Doku: Unterschiede iPhone vs. Mac bei Teamregeln (Tabelle). — `docs/TEAM.md` — Klarheit — S — Cloud — ✅ in Paket S (`TEAM.md` „iPhone and Mac: who reads what“)
1208. Doku: bekannte Grenzen (kein Server, keine zentrale Verwaltung, kein SAML in der App). — `docs/ENTERPRISE.md` — Ehrlichkeit — S — Cloud — ✅ ENTERPRISE „Known limits“
1209. Doku: Roadmap-Verweis auf diese Ideenliste. — Doku — Transparenz — S — Cloud — ✅ ENTERPRISE „What comes next“
1210. Website: Seite in Sitemap (check-site). — `site/` — Auffindbar — S — Cloud — ✅ Sitemap (enterprise, dazu mdm)

## U. Tests und Qualitätssicherung der Enterprise-Logik

1211. Testdatei `ios/Tests/enterprise-tests.swift` für alle neuen reinen Logiken. — Tests — Ordnung — S — Cloud — ✅ `ios/Tests/enterprise-tests.swift` (Paket V/W), dazu `fuzz-tests.swift`
1212. `ios/test.sh` um neue Dateien ergänzen. — Build — läuft am Mac — S — Cloud — ✅ `ios/test.sh` listet alle neuen Dateien
1213. Linux-Lauf der reinen Logik (swiftc auf Linux, ohne Security/UIKit) als `ios/Tests/linux.sh`. — Tests — Cloud kann prüfen — M — Cloud — ✅ das ist `ios/Tests/team-rules.sh` (swiftc auf Linux, nur Foundation); kein zweiter Name nötig
1214. Reine Logik frei von `Security`/`UIKit`/`CryptoKit` halten (Prüfung importiert nur Foundation). — `check-gates.py` — Linux-tauglich — S — Cloud — ✅ gab es schon: `scripts/check-ios-pure.py` (nur Foundation) und `ios/Tests/check-gates.py`
1215. SHA-256 in reinem Swift (für Audit-Kette, Linux-tauglich) mit Testvektoren (NIST). — neu `SHA256.swift` — keine Abhängigkeit — M — Cloud — ✅ gab es schon (`ios/App/SHA256.swift`)
1216. Testvektoren: "", "abc", 448-Bit-Nachricht, 1 Mio. „a“. — Tests — korrekt — S — Cloud — ✅ gab es schon (`audit-tests.swift`: "", abc, 448 Bit, 1 Mio. a)
1217. Mutationstests (vorhanden `mutate.sh`) für Policy- und Freigabe-Logik. — `ios/Tests/mutate.sh` — Tests taugen — M — Cloud — ✅ `ios/Tests/mutate-policy.sh`: 10 Mutanten von `Policy.swift`, alle getötet
1218. Property-Tests (zufällige Teamdateien) mit festem Seed. — Tests — Robustheit — M — Cloud — ✅ `fuzz-tests.swift` (SplitMix64, fester Seed): zufällige Teamdateien und Fakten; fand eine Reihenfolge der Probleme, die von Lauf zu Lauf wechselte (behoben)
1219. Fuzzing der Teamdatei-Leselogik (zufällige Bytes → kein Absturz). — Tests — Robustheit — S — Cloud — ✅ `fuzz-tests.swift`: zufällige Bytes und kaputte Kopien → Problem, kein Absturz
1220. Fuzzing der Deep-Link-Logik. — Tests — Robustheit — S — Cloud — ✅ `fuzz-tests.swift`: der Einrichtungslink (`deploycenter://setup`); `AppLink` braucht `PhoneProject` und läuft nur am Mac
1221. Fuzzing der MDM-Leselogik. — Tests — Robustheit — S — Cloud — ✅ `fuzz-tests.swift`: `ManagedConfig.read` mit Werten jeden Typs
1222. Gemeinsame Fixtures-Ordner `tests/fixtures/shared/` für bash und Swift. — Tests — Gleichstand — S — Cloud — ✅ gab es schon (`tests/fixtures/shared/`)
1223. Prüfung: jede Fixture wird von mindestens einem Test genutzt. — `scripts/check-fixtures.py` — keine toten Dateien — S — Cloud — ✅ `scripts/check-tests.py` (fand `phonefeed-future.json` ungenutzt, jetzt getestet)
1224. Tests laufen ohne Netz (Prüfung: keine URLSession in Tests). — `check-gates.py` — Regel — S — Cloud — ✅ `scripts/check-tests.py`: URLSession nur mit Stub (`protocolClasses`), nie `URLSession.shared`
1225. Testabdeckung grob messen (Funktionen mit Test-Aufruf / alle). — Skript — Lücken sehen — M — Cloud — ✅ `scripts/check-tests.py --coverage [--list]`: 90 % der Funktionen der reinen Dateien werden von einem Test aufgerufen
1226. Snapshot-Tests der Policy-Texte (en/de) gegen Datei. — Tests — Textänderungen bewusst — S — Cloud — ✅ die Texte stehen in `docs/POLICY(.de).md`, `check-policy-codes.py` vergleicht sie mit `Policy.swift` und dem CLI
1227. Prüfung: neue Enterprise-Texte haben keine Platzhalter-Übersetzung (Deutsch = Englisch). — `scripts/check-strings.py` — echte Übersetzung — S — Cloud — ✅ gab es schon: `check-strings.py` (mehr als drei Wörter gleich = fehlt Deutsch), dazu `check-policy-codes.py` je Code
1228. Tests für Zeitzonen (UTC, Europe/Berlin, America/Los_Angeles, Asia/Kolkata mit halber Stunde). — Tests — weltweit korrekt — S — Cloud — ✅ `fuzz-tests.swift`: UTC, Europe/Berlin, America/Los_Angeles (Sommerzeit), Asia/Kolkata (halbe Stunde)
1229. Tests für Schaltjahr und 29. Februar in Fristen. — Tests — korrekt — S — Cloud — ✅ `fuzz-tests.swift`; fand: 2027-02-29 wurde als 1. März gelesen (Swift und CLI), jetzt kein Tag (fail closed)
1230. Tests mit 500 Projekten (Leistung der Policy-Entscheidung). — Tests — skaliert — S — Cloud — ✅ `policy-tests.swift` und `fuzz-tests.swift` (500 Entscheidungen)
1231. Demo-Modus „Unternehmen“: MDM-Policy, Rollen, Freeze, Freigaben sichtbar (für Screenshots). — `DemoExtras.swift` — Vorführung — M — Cloud — ✅ `ios/App/DemoEnterprise.swift` (MDM, Teamdatei, Entscheidungen); anzeigen im Demo-Modus braucht Xcode
1232. Prüfung: Demo-Daten nutzen nur erfundene Namen (Liste verbotener Muster). — `scripts/check-public.sh` vorhanden – Demo-Dateien einschließen — S — Cloud — ✅ Test: Demo-Firma nur unter example.com, keine E-Mail; `check-public.sh` prüft alle Dateien
1233. UI-Tests (Mac) für gesperrte Knöpfe je Rolle. — Xcode — Absicherung — M — Mac — ⏭ Mac: UI-Tests brauchen Xcode; die Rollen-Matrix prüft `check-roles.py`
1234. Barrierefreiheit der Policy-Hinweise (VoiceOver liest Grund). — Views — inklusiv — S — Mac — ⏭ Mac: braucht Xcode und die Ansicht; der Grund steht als Text in jeder Entscheidung (`Policy.explain`)
1235. Dynamic Type für Audit-Ansicht. — Views — inklusiv — S — Mac — ⏭ Mac: braucht Xcode und die Ansicht; Dynamic Type
1236. Fehlerseiten haben „Was tun?“ und „Wen fragen?“ (Support aus MDM). — Texte — Selbsthilfe — S — Cloud — ✅ jeder Code hat „Was tun“ (en/de); „Wen fragen“ ist `organizationName`/`supportURL` aus dem MDM (docs/MDM.md)
1237. Prüfung: jede Policy-Ablehnung hat Text en/de und Handlung. — `check-policy-codes.py` — vollständig — S — Cloud — ✅ gab es schon (`check-policy-codes.py`), jetzt 22 Codes
1238. Leistung: Audit-Log-Schreiben asynchron, nie im Hauptthread blockierend. — `AuditLog.swift` — flüssig — S — Mac — ⏭ Mac: Threads und Messung brauchen Xcode und ein Gerät
1239. Absturzsicherheit: Audit-Log-Schreibfehler blockiert nie den Deploy? Entscheidung: blockiert (fail closed) mit Hinweis, per MDM lockerbar. — `AuditLog.swift` — Nachweispflicht — S — Cloud — ✅ entschieden: blockiert (`device.audit`), Abbrechen geht; per MDM nicht lockerbar, weil verwaltete Werte nur verschärfen (docs/POLICY.md)
1240. Test der Entscheidung 1239. — Tests — korrekt — S — Cloud — ✅ vier Fälle in `policy-table.json`, Swift und CLI

## V. Widgets, Sperrbildschirm und Mitteilungen im Unternehmen

1241. Sperrbildschirm-Widgets zeigen bei Policy nur Zahlen. — `widgets/` — Datenschutz — S — Mac — ⏭ Mac: braucht Xcode und ein Gerät; Logik `DeploySnapshot.lockScreen()` (nur Zahlen) ✅
1242. Reine Logik Widget-Inhalt nach Policy (Namen, Commits, Kosten). — `shared/` neu `WidgetPolicy.swift` — testbar — S — Cloud — ✅ `shared/DeploySnapshotTeam.swift` (`WidgetPolicy`, `forWidgets`)
1243. Widget-Snapshot trägt Policy-Flags (`redacted`). — `shared/DeploySnapshot.swift` — Widgets ohne MDM-Zugriff — S — Cloud — ✅ `widgetPolicy` im Snapshot mit `redacted`
1244. Widget zeigt „Verwaltet“ dezent bei MDM. — `widgets/` — Transparenz — S — Mac — ⏭ Mac: braucht Xcode und ein Gerät; `WidgetPolicy.managed` steht im Snapshot ✅
1245. Mitteilungs-Vorschau-Policy (none/counts/full) zentral (357). — `NotePlan.swift` — Datenschutz — S — Cloud — ✅ `NoteEnterprise.text(kind:count:project:mode:)` mit MDM-Vorgabe
1246. Test: `counts` → „1 Fehler“ ohne Projektnamen. — Tests — korrekt — S — Cloud — ✅ `enterprise-tests.swift`
1247. Mitteilungs-Kategorien Enterprise: Freigabe, Policy, Schlüssel, Budget, Freeze – einzeln abschaltbar. — `NotePlan.swift` — keine Flut — S — Cloud — ✅ `NoteEnterprise.Category`, je Kategorie abschaltbar (`offKey`)
1248. Einstellung je Kategorie im Mitteilungsverlauf-Filter. — `NoteInboxView` — Überblick — S — Mac — ⏭ Mac: braucht Xcode und ein Gerät; Kategorien und `offKey` ✅
1249. Zusammenfassung der Admin-Mitteilungen einmal täglich statt einzeln (Option). — `NotePlan.swift` — Ruhe — S — Cloud — ✅ `NoteEnterprise.route(daily:off:)` und `digestText`
1250. Reine Logik Bündelung nach Kategorie und Tag. — `NotePlan.swift` — testbar — S — Cloud — ✅ `NoteEnterprise.bundle(calendar:)`
1251. Kurzbefehl „Bereitschaft übernehmen“ setzt den Bereitschafts-Modus für eine Schicht (lokal, ohne Server). — `Intents.swift` — schneller Wechsel — S — Mac — ⏭ Mac: braucht Xcode und ein Gerät; App Intent; nur lokal, keine Logik nötig
1252. Mitteilung beim Ende der eigenen Bereitschaft mit offenen Vorfällen zur Übergabe. — `NotePlan.swift` — saubere Übergabe — S — Cloud — ✅ `NoteEnterprise.handover`
1253. StandBy-Ansicht ohne Namen nachts (Teamzimmer). — `widgets/` — Datenschutz — S — Mac — ⏭ Mac: braucht Xcode und ein Gerät; `lockScreen()`/`forWidgets` liefern die namenlose Fassung ✅
1254. Widget-Konfiguration per MDM vorbelegen? ⏭ iOS erlaubt das nicht. — — — — —
1255. Mitteilung „Policy geändert“ beim Wechsel der MDM-Konfiguration (einmal). — `NotePlan.swift` — Transparenz — S — Cloud — ✅ `NoteEnterprise.fingerprint`/`policyChanged` (einmal je Änderung)
1256. Mitteilungen eines beendeten Kundenkontos verstummen automatisch (R1143). — `NoteRules.swift` — keine Altlasten — S — Cloud — ✅ `NoteEnterprise.silenced`
1257. Badge zählt nur eigene Projekte (Besitzer) – Option. — `PhoneStoreNotes.swift` — Fokus — S — Cloud — ✅ `NoteEnterprise.badge(me:ownOnly:waiting:)`
1258. Reine Logik Badge-Zahl nach Besitzer-Filter. — `NoteRules.swift` — testbar — S — Cloud — ✅ `NoteEnterprise.badge`, getestet
1259. Mitteilungen in Bereitschaftszeiten lauter (Ton-Auswahl) – Mac. — Views — Bereitschaft — S — Mac — ⏭ Mac: braucht Xcode und ein Gerät; Ton-Auswahl ist UI
1260. Mitteilungstexte für Enterprise en/de mit check-strings. — Texte — Pflicht — S — Cloud — ✅ alle Texte `L(…)`, check-strings sauber

## W. Mac-Brücke für Team-Daten (Snapshot, PhoneLink)

1261. Snapshot-Version 2 mit optionalem Block `team` (Rolle, Freeze, Fenster, Bereitschaft, Budgets), alte Leser ignorieren ihn. — `shared/DeploySnapshot.swift` — ein Weg für Teamdaten — M — Cloud — ✅ `DeploySnapshot.version = 2`, `team` und `widgetPolicy` optional
1262. Test: Snapshot v2 decodiert in v1-Leser (Widgets älterer Version). — Tests — kompatibel — S — Cloud — ✅ `enterprise-tests.swift`
1263. Test: Snapshot v1 decodiert in v2-Leser mit `team == nil`. — Tests — kompatibel — S — Cloud — ✅ `enterprise-tests.swift`
1264. Größe des Snapshots begrenzen (z. B. 64 KB), Projekte kappen statt Teamblock. — `shared/DeploySnapshot.swift` — App-Group-Grenzen — S — Cloud — ✅ `DeploySnapshot.capped(maxBytes:)`, 64 KB
1265. Snapshot-Alter je Block (`team.at`), damit veraltete Teamregeln erkannt werden. — `shared/DeploySnapshot.swift` — Ehrlichkeit — S — Cloud — ✅ `team.at`, `Team.fresh(at:)`
1266. iPhone nutzt Mac-Teamregeln nur, wenn jünger als 1 h, sonst eigene Abfrage oder fail closed. — `Policy.swift` — sicher — S — Cloud — ✅ `TeamSync.pick` (Mac-Block höchstens 1 h, sonst iPhone oder fail closed)
1267. Mac schreibt Freigabe-Stand je wartendem Projekt (`approvals: {have, need, pr}`). — Mac `app/` + shared — weniger API-Last am Handy — M — Mac — ⏭ Mac: Schreiber in `app/` braucht Xcode; Feld `team.approvals` ✅
1268. Mac schreibt Besitzer und Kostenstelle je Projekt. — Mac + shared — Zuordnung mobil — S — Mac — ⏭ Mac: Schreiber in `app/` braucht Xcode; Feld `team.owners` ✅
1269. Mac schreibt Ersparnis- und Kostenblock (941). — Mac + shared — Kosten mobil — S — Mac — ⏭ Mac: Schreiber in `app/` braucht Xcode; Felder `savedMonth`/`spentMonth` ✅
1270. Mac schreibt Hygiene-Punktzahl (1036). — Mac + shared — Überblick mobil — S — Mac — ⏭ Mac: Schreiber in `app/` braucht Xcode; Feld `team.hygiene` ✅
1271. Kopplungs-Item (LinkedKeys) trägt keine Teamdaten (nur Schlüssel); Teamdaten über Snapshot-Datei in iCloud? ⏭ braucht iCloud-Container; erst über App Group lokal (Mac-Widgets) – für iPhone: eigener Abruf. — Doku — Entscheidung — S — Cloud
1272. iPhone-eigener Abruf der Teamdatei als Hauptweg; Mac-Snapshot nur Ergänzung. — `TeamFile.swift` — unabhängig vom Mac — S — Cloud — ✅ `TeamSync.pick` bevorzugt den eigenen Abruf; Doku in `IPHONE-DATA.md`
1273. Unterschied Mac-Regel vs. iPhone-Regel anzeigen (unterschiedliche Stände). — `Policy.swift` — Klarheit — S — Cloud — ✅ `TeamSync.differences`
1274. Mac-CLI exportiert Teamregeln als JSON (`deploys policy export --json`) für Tests und Vergleich. — `lib/x-policy.sh` — Gleichstand prüfbar — M — Cloud — ✅ `deploys policy export --json` und `deploys policy rules`
1275. Vergleichstest: Swift-Ergebnis = CLI-Ergebnis für gemeinsame Fixture-Repos. — Tests — Gleichstand — M — Cloud — ✅ `tests/ios-rule-tests.sh` vergleicht `Policy.export` mit `deploys policy rules` (`tests/fixtures/shared/team-file.json`)
1276. Audit-Import am Mac über geteilten Ordner (Dateien-App → iCloud Drive „Deploy Center/Audit“)? Nur Doku-Weg, App schreibt nur auf Wunsch. — Doku — Sammelstelle — S — Cloud — ✅ Doku-Weg in `docs/COMPLIANCE.md`; die App schreibt nichts von selbst in iCloud
1277. Mac-App zeigt importierte iPhone-Audit-Einträge in der Team-Journal-Ansicht. — `app/` — ein Blick — M — Mac — ⏭ Mac: Ansicht in `app/` braucht Xcode; `deploys audit imports` listet sie ✅
1278. CLI `deploys audit import` erkennt Duplikate (gleiche Kette, erneut importiert). — `lib/x-audit.sh` — sauber — S — Cloud — ✅ gab es schon (`audit import` überspringt dieselbe Kette, nimmt bei gewachsener nur das Neue)
1279. Import prüft Gerät-Hash und listet Geräte. — `lib/x-audit.sh` — Inventar — S — Cloud — ✅ `AuditLog.deviceHash`, `deploys audit imports` listet Geräte
1280. Doku: Ablauf „Audit vom iPhone zum Mac“ in `docs/AUDIT.md`. — Doku — Anleitung — S — Cloud — ✅ in `docs/COMPLIANCE.md` („The iPhone's audit log on the Mac“) statt eigener AUDIT.md

## X. Lieferkette und Repository-Sicherheit (lesend, mobil sichtbar)

1281. ⏭ (Netzabruf im Client, nur mit Xcode testbar; Zählung `SupplyChain.count` liegt bereit) Dependabot-/Security-Alerts je Repo zählen (`/repos/<r>/dependabot/alerts?state=open`) und vor dem Deploy zeigen. — `ClientGitHub.swift` — bekannte Lücken vor dem Live-Gang — M — Mac
1282. ✅ (`SupplyChain.count`) Reine Logik Alert-Schwere zählen (critical/high/medium/low). — neu `SecurityAlerts.swift` — testbar — S — Cloud
1283. ✅ (CLI `lib/teampolicy.sh`, App `TeamPolicy.swift`) Teamdatei `blockOnCriticalAlerts`: Deploy gesperrt bei offenem kritischem Alert, der im wartenden Stand nicht behoben ist. — Schema, `Policy.swift`, `lib/team.sh` — Lieferkette — M — Cloud
1284. ⏭ (`deploys vulns` fragt GitHub schon nach Schwere gefiltert; gleiche Wörter wie `SupplyChain.count`) CLI `deploys vulns` (vorhanden) – gleiche Zählung, Fixture teilen. — Tests — Gleichstand — S — Cloud
1285. ⏭ (Netzabruf im Client, nur mit Xcode testbar; Feld `Alerts.secrets` liegt bereit) Secret-Scanning-Alerts zählen (`/secret-scanning/alerts`) – nur Zahl, nie Inhalt. — `ClientGitHub.swift` — Leak sichtbar — S — Mac
1286. ⏭ (Netzabruf im Client, nur mit Xcode testbar; Feld `Alerts.code` liegt bereit) Code-Scanning-Alerts zählen. — `ClientGitHub.swift` — Qualität — S — Mac
1287. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Text `SupplyChain.line`) Sicherheits-Zeile im Detail („2 kritisch, 1 Geheimnis offen“). — `ProjectDetail.swift` — Blick vor Deploy — S — Mac
1288. ⏭ (ListQuery nur mit Xcode testbar; Prädikat `SupplyChain.matchesVulnerable`) Filter `is:vulnerable`. — `ListQuery.swift` — Liste abarbeiten — S — Cloud
1289. ✅ (`SupplyChain.newCritical`; Einbau in NotePlan mit Xcode) Mitteilung neuer kritischer Alert (einmal). — `NotePlan.swift` — schnell reagieren — S — Cloud
1290. ✅ (`SupplyChain.hints`) Wartende Commits ändern Lockfiles → Hinweis „Abhängigkeiten geändert“. — `RiskHint` — Lieferketten-Risiko — S — Cloud
1291. ✅ (`SupplyChain.isLockfile`) Reine Logik Lockfile-Erkennung (package-lock, yarn.lock, pnpm-lock, Gemfile.lock, poetry.lock, go.sum, Cargo.lock). — `RiskHint` — testbar — S — Cloud
1292. ✅ (`SupplyChain.hints`) Wartende Commits ändern CI-Workflows → Hinweis „Pipeline geändert“. — `RiskHint` — Angriffsweg — S — Cloud
1293. ✅ (`SupplyChain.hints`) Wartende Commits ändern `deploy-center.json` → Hinweis „Teamregeln geändert“. — `RiskHint` — Manipulation — S — Cloud
1294. ✅ (`SupplyChain.hints`) Wartende Commits ändern `CODEOWNERS` → Hinweis. — `RiskHint` — Manipulation — S — Cloud
1295. ✅ (`SupplyChain.hints`) Wartende Commits ändern `vercel.json`/`render.yaml` (Build-Befehl) → Hinweis. — `RiskHint` — Konfig-Change — S — Cloud
1296. ✅ (CLI und `TeamPolicy.evaluate`) Teamdatei `sensitivePaths` mit eigenen Mustern → zusätzliche Freigabe. — Schema, `Approvals.swift`, `lib/team.sh` — fachlich — M — Cloud
1297. ✅ (`TeamPolicy.globPattern`, Fixture geteilt mit bash) Reine Logik Pfadmuster (glob, `**`). — `CodeOwners.swift` wiederverwenden — testbar — S — Cloud
1298. ⏭ (Snapshot-Format: eigene Abstimmung mit dem Mac-Feed (check-phone-feed)) Actions-Pinning-Status (vorhanden `x-actions-audit`) im Snapshot. — Snapshot — Lieferkette mobil — S — Cloud
1299. ⏭ (Snapshot-Format: eigene Abstimmung mit dem Mac-Feed (check-phone-feed)) Workflow-Rechte `permissions: write-all` als Warnung (vom Mac-Ergebnis). — Snapshot — Härtung — S — Cloud
1300. ✅ (Schema `sbomUrl`, in `deploys changes`) SBOM-Verweis je Projekt (Teamdatei `sbomUrl`). — Schema — Nachweis — S — Cloud
1301. ⏭ (Netzabruf im Client, nur mit Xcode testbar; Auswertung `SupplyChain.attested`) Provenance/Attestations (GitHub `attestations`) lesen und anzeigen, ob der Build attestiert ist. — `ClientGitHub.swift` — SLSA — M — Mac
1302. ✅ (`SupplyChain.attested`) Reine Logik Attestations-Antwort → ja/nein/unbekannt. — neu — testbar — S — Cloud
1303. ✅ (docs/COMPLIANCE.md „Supply chain (SLSA)“) Doku: SLSA-Stufen und was Deploy Center zeigt. — `docs/COMPLIANCE.md` — Einordnung — S — Cloud
1304. ✅ (`SupplyChain.skipsCI`) Commits mit `[skip ci]` im wartenden Stand → Hinweis (ungeprüft). — `RiskHint` — Qualität — S — Cloud
1305. ✅ (`SupplyChain.forcePushSuspected`, Text; Anzeige mit Xcode) Force-Push auf Produktionszweig erkannt (Vergleich mit letztem bekannten Stand) → Warnung. — `PendingInfo.swift` — Manipulation — M — Cloud
1306. ✅ (`SupplyChain.forcePushSuspected`) Reine Logik: letzter deployter SHA nicht Vorfahr des Kopfes → Force-Push-Verdacht. — `PendingInfo.swift` (compare `status: diverged`) — testbar — S — Cloud
1307. ⏭ (`deploys` ist an der Größengrenze, und `status` bräuchte einen GitHub-Abruf je Projekt) CLI gleicher Hinweis in `deploys status`. — `deploys` — Gleichstand — S — Cloud
1308. ⏭ (Netzabruf im Client, nur mit Xcode testbar) Tags signiert? Anzeige bei Release-Tags. — `ClientGitHub.swift` — Herkunft — S — Mac
1309. ✅ (`SupplyChain.authors`) Bot-Commits (Dependabot, Renovate) zählen getrennt. — `PendingInfo.swift` — Einordnung — S — Cloud
1310. ✅ (`SupplyChain.botsOnlyLine`) Hinweis „nur Bot-Änderungen“ → niedriges Risiko, aber Lockfiles geändert. — `RiskHint` — differenziert — S — Cloud

## Y. Admin-Überblick auf iPad und iPhone

1311. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Kacheln `AdminSummary.tiles`) Admin-Tab (nur Rolle admin): Teamregeln, Hygiene, Schlüssel-Inventar, Audit, Org-Hygiene. — neu `AdminView` — eine Stelle — L — Mac
1312. ✅ (`AdminSummary.tiles`) Reine Logik Admin-Kacheln (Zahlen und Ampeln) aus vorhandenen Logiken. — neu `AdminSummary.swift` — testbar — S — Cloud
1313. ✅ (`AdminSummary`) Admin-Kachel „Projekte ohne Regeln“. — `AdminSummary.swift` — Lücken — S — Cloud
1314. ✅ (`AdminSummary`) Admin-Kachel „Ausnahmen laufen ab“. — `AdminSummary.swift` — Pflege — S — Cloud
1315. ✅ (`AdminSummary`) Admin-Kachel „Break-Glass offen“. — `AdminSummary.swift` — Nachbereitung — S — Cloud
1316. ✅ (`AdminSummary`) Admin-Kachel „Schlüssel älter als Policy“. — `AdminSummary.swift` — Rotation — S — Cloud
1317. ✅ (`AdminSummary`) Admin-Kachel „Freigaben warten länger als 1 Tag“. — `AdminSummary.swift` — Fluss — S — Cloud
1318. ✅ (`AdminSummary`) Admin-Kachel „Deploys außerhalb Regeln (7 Tage)“. — `AdminSummary.swift` — Kontrolle — S — Cloud
1319. ✅ (`AdminSummary`) Admin-Kachel „Org-Hygiene-Punkte“. — `AdminSummary.swift` — Sicherheit — S — Cloud
1320. ✅ (`AdminSummary.report`) Admin-Bericht als Text teilen. — `AdminSummary.swift` — Management — S — Cloud
1321. ⏭ (den Admin-Tab gibt es noch nicht (1311); der MDM-Schlüssel kommt mit ihm) Admin-Tab per MDM ausblendbar. — `ManagedConfig.swift` — schlank — S — Cloud
1322. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) iPad: Admin-Tab mit Drei-Spalten (Kachel → Liste → Detail). — Views — Arbeitsplatz — M — Mac
1323. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Tastaturkürzel im Admin-Tab (⌘⇧A). — `Shortcuts.swift` — schnell — S — Mac
1324. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; `Tile.asOf` liegt bereit) Admin-Tab Daten-Aktualität je Kachel. — Views — Ehrlichkeit — S — Mac
1325. ✅ (`AdminSummary.demo`) Admin-Tab Demo-Daten. — `DemoExtras.swift` — Vorführung — S — Cloud
1326. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Leerer Admin-Zustand mit Einstiegs-Checkliste (1166). — Views — Einführung — S — Mac
1327. ✅ (`AdminSummary`) Admin-Kachel „Repos ohne Teamdatei“ (aus Snapshot-Repos). — `AdminSummary.swift` — Abdeckung — S — Cloud
1328. ✅ (`AdminSummary`) Admin-Kachel „Mitglieder ohne 2FA“ (601). — `AdminSummary.swift` — Sicherheit — S — Cloud
1329. ✅ (`AdminSummary`) Admin-Kachel „Kosten über Budget“. — `AdminSummary.swift` — Finanzen — S — Cloud
1330. ✅ (`AdminSummary`) Admin-Kachel „Offene kritische Alerts“. — `AdminSummary.swift` — Lieferkette — S — Cloud

## Z. CLI-Ergänzungen für Team und Enterprise (bash 3.2, Mac und CI)

1331. ✅ (vorhanden: lib/x-audit.sh) `deploys audit` (Unterbefehle list/export/verify/import/summary/gaps) als eine Datei `lib/x-audit.sh`. — CLI — Audit am Mac — L — Cloud
1332. ✅ (vorhanden) `deploys audit list --by <login>` Filter. — CLI — Prüferfrage — S — Cloud
1333. ✅ (vorhanden) `deploys audit list --project <name>` Filter. — CLI — Prüferfrage — S — Cloud
1334. ✅ (vorhanden) `deploys audit list --action deploy,rollback`. — CLI — Prüferfrage — S — Cloud
1335. ✅ (vorhanden) `deploys audit list --source iphone|mac|ci|mcp`. — CLI — Herkunft — S — Cloud
1336. ✅ (vorhanden) `deploys audit export --csv` mit CSV-Injection-Schutz wie iPhone. — CLI — sicher — S — Cloud
1337. ✅ (vorhanden in den CLI-Suiten) Tests `tests/audit-tests.sh` (Fixture-Journal, Kette, CSV). — Tests — Absicherung — M — Cloud
1338. ✅ (vorhanden) Suite in `tests/suites.txt` eintragen. — Tests — läuft mit — S — Cloud
1339. ✅ (vorhanden) `docs/CLI.md` + `.de.md` Abschnitt `audit`. — Doku — Pflicht — S — Cloud
1340. ✅ (vorhanden) `x-command:`-Kopfzeile für `audit` (Hilfe automatisch). — CLI — Pflicht — S — Cloud
1341. ✅ (vorhanden: lib/x-compliance.sh) `deploys compliance check|evidence` (`lib/x-compliance.sh`). — CLI — Prüfer — L — Cloud
1342. ✅ (vorhanden: deploys keys review) `deploys keys review` (532). — CLI — Access Review — M — Cloud
1343. ✅ (vorhanden: lib/x-policy.sh, IDEEN-74 S) `deploys policy explain|export` (1157, 1274). — CLI — Gleichstand — L — Cloud
1344. ✅ (doctor, whoami, init --strict vorhanden; `team ack` in lib/teampolicy.sh) `deploys team doctor|whoami|init --strict|ack` (1167, 593, 1174, 864). — CLI — Admin — M — Cloud
1345. ✅ (vorhanden: lib/x-cab.sh) `deploys cab` (908). — CLI — CAB — M — Cloud
1346. ✅ (als `deploys release-train` vorhanden) `deploys train` (923). — CLI — Release-Zug — M — Cloud
1347. ✅ (lib/x-hygiene.sh) `deploys hygiene` (1037). — CLI — Überblick — M — Cloud
1348. ✅ (vorhanden) `deploys org-hygiene` (608). — CLI — Sicherheit — M — Cloud
1349. ✅ (lib/x-changes.sh) `deploys changes <project>` (937). — CLI — Change-Verlauf — M — Cloud
1350. ✅ (lib/freeze.sh) `deploys freeze ics` (892). — CLI — Kalender — S — Cloud
1351. ✅ (nur `team ack` schreibt (Team-Journal)) Alle neuen Befehle nur lesend, außer `team ack` und `audit import` (lokale Dateien). — Regel — Sicherheit — S — Cloud
1352. ✅ Alle neuen Befehle mit `--json`. — CLI — Automatisierung — S — Cloud
1353. ✅ Alle neuen Befehle in `lib/completion.sh`. — CLI — Komfort — S — Cloud
1354. ✅ Alle neuen Befehle in Man-Page (`scripts/build-man.py`). — CLI — Pflicht — S — Cloud
1355. ✅ (lesende Befehle sind im Beobachter-Modus erlaubt; tests/commands/reads.txt) Observer-Modus: neue Befehle erlaubt (lesen). — `lib/team.sh` Liste — korrekt — S — Cloud
1356. ✅ (vorhanden: importierte Einträge haben source iphone) `DEPLOYS_SOURCE=iphone` für importierte Einträge. — CLI — Herkunft — S — Cloud
1357. ✅ Journal-Zeile `by` immer gesetzt (Fallback „unknown“), Test. — CLI — Vollständigkeit — S — Cloud
1358. ✅ (Feld `policy`: SHA-256 der Projektregeln, 16 Zeichen) Journal-Feld `policy` (Hash der geltenden Regeln) bei Deploys. — `lib/team.sh` — Beweis — M — Cloud
1359. ✅ (`DEPLOYS_CHANGE_CLASS`) Journal-Feld `class` (Change-Klasse). — `lib/team.sh` — ITIL — S — Cloud
1360. ✅ (`DEPLOYS_TICKET`) Journal-Feld `ticket`. — `lib/team.sh` — ITSM — S — Cloud

## Nachträge: Querschnitt und Feinheiten

1361. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Text `TeamDaily.when`) Zeit-Anzeige in Audit/Freigabe immer absolut + relativ („14:02 · vor 5 min“). — Views — eindeutig — S — Mac
1362. ✅ (`TeamDaily.when`) Reine Logik Zeitformat en/de mit Zeitzonenkürzel bei Abweichung von Teamzeit. — neu — testbar — S — Cloud
1363. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Teamzeit vs. Gerätezeit-Hinweis global einmalig („Team: Europe/Berlin“). — Views — Klarheit — S — Mac
1364. ⏭ (Spoken.swift nur mit Xcode testbar; Gründe als Text in `TeamPolicy.Refusal`) Policy-Gründe in Siri gesprochen („Freeze bis Montag“). — `Spoken.swift` — Sprachnutzer — S — Cloud
1365. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Policy-Gründe in Kurzbefehl-Fehlern. — `Intents.swift` — Automationen — S — Mac
1366. ⏭ (NotePlan nur mit Xcode testbar; Prüfung `TeamDaily.action` liegt bereit) Policy-Grund in Mitteilungsaktion „Erneut deployen“ (vor dem Öffnen prüfen, Aktion ausblenden). — `NotePlan.swift` — keine Sackgasse — S — Cloud
1367. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Gesperrte Knöpfe nicht verstecken, sondern mit Schloss und Grund (Transparenz), außer Rolle viewer. — Views — Verständnis — S — Mac
1368. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Grund-Text maximal 2 Zeilen, Details auf Tipp. — Views — lesbar — S — Mac
1369. ✅ (Gründe in `TeamPolicy` als Sätze) Sprachregel: „gesperrt, weil …“ statt Fachcodes. — Texte — verständlich — S — Cloud
1370. ✅ (vorhanden: `Policy.Code` trennt Code und Text) Codes nur in Diagnose und Audit. — Texte — Support — S — Cloud
1371. ✅ (`TeamPolicy.Inputs` ohne Netz) Freigabe- und Freeze-Logik ohne Netz testbar über Fake-Clients (Protokolle). — Tests — Absicherung — S — Cloud
1372. ⏭ (ein Fake-GitHub-Client braucht die Netz-Schicht (Xcode)) Fake-GitHub für Reviews, Events, Teams, Contents in Tests. — `ios/Tests` — wiederverwendbar — M — Cloud
1373. ✅ (`tests/fixtures/shared/team-policy-paths.json`) Fake-Antworten aus Fixture-Dateien (JSON), nicht Strings im Code. — Tests — lesbar — S — Cloud
1374. ⏭ (eine Wortliste erkennt echte Namen nicht sicher; der Push-Hook prüft persönliche Daten) Prüfung, dass Fixtures keine echten Logins/Orgs enthalten (Wortliste erlaubter erfundener Namen). — `scripts/check-public.sh` — Regel — S — Cloud
1375. ✅ (in den neuen Tests) Erfundene Namen fest: `acme`, `dev-one`, `dev-two`, `shop-web`, `team-web` (wie Doku). — Tests — einheitlich — S — Cloud
1376. ✅ (in den neuen Doku-Abschnitten) Doku-Beispiele nutzen dieselben Namen. — Doku — einheitlich — S — Cloud
1377. ⏭ (nichts zu bauen: die Teamdatei ist reines JSON, die Doku erklärt Felder im Text) Policy-Dateien (MDM, Teamdatei) mit Kommentaren? JSON ohne Kommentare; Doku-Beispiele kommentiert daneben. — Doku — korrekt — S — Cloud
1378. ✅ (`TeamFileText.problem`) Fehler beim Lesen der Teamdatei nennt Zeile/Spalte (JSONSerialization-Fehler auswerten). — `TeamFile.swift` — schnell behoben — S — Cloud
1379. ✅ (vorhanden: team validate nennt Datei und jq-Grund) bash: `jq`-Fehler beim Lesen der Teamdatei mit Datei und Grund. — `lib/team.sh` — schnell behoben — S — Cloud
1380. ✅ (`TeamFileText.maxBytes`) Teamdatei-Größe begrenzt (256 KB) bash/Swift. — beide — Robustheit — S — Cloud
1381. ✅ (`TeamFileText.clean`) Teamdatei mit BOM oder CRLF akzeptieren. — beide — Windows-Editoren — S — Cloud
1382. ✅ (vorhanden: `TeamRules.fileNames`) Teamdatei-Name `.deploy-center.json` ebenso (wie CLI). — `TeamFile.swift` — Gleichstand — S — Cloud
1383. ✅ (`TeamFileText.searchPaths`/`pick` (App)) Teamdatei aus Unterordner (Monorepo, `apps/shop/deploy-center.json`) je Projekt `rootDirectory`. — beide — Monorepos — M — Cloud
1384. ✅ (`TeamFileText.searchPaths`) Reine Logik Suchpfad (Projektordner, dann Repo-Wurzel). — beide — testbar — S — Cloud
1385. ⏭ (Netzabruf im Client, nur mit Xcode testbar; Suchpfad nimmt `rootDirectory`) Vercel `rootDirectory` als Projektordner nutzen. — `ClientVercel.swift` — Monorepos — S — Cloud
1386. ⏭ (Netzabruf im Client, nur mit Xcode testbar; Suchpfad nimmt `rootDir`) Render `rootDir` als Projektordner nutzen. — `ClientRender.swift` — Monorepos — S — Cloud
1387. ✅ (`TeamFileText.touching`) Freigabe in Monorepos: nur Commits, die den Projektordner berühren, zählen als wartend. — `PendingInfo.swift` — richtige Freigabe — M — Cloud
1388. ✅ (`TeamFileText.touching`) Reine Logik Pfad-Präfix-Filter der Commits. — `PendingInfo.swift` — testbar — S — Cloud
1389. ⏭ (die CLI liest die Teamdatei aus der Repo-Wurzel; Unterordner wären ein eigenes Paket in lib/team.sh) CLI gleiches Verhalten (vorhanden? prüfen; sonst ergänzen). — `lib/team.sh` — Gleichstand — M — Cloud
1390. ⏭ (eigene Schema-Erweiterung; `requireStaging`/`lockWhileBuilding` nennen schon die Umgebung) Teamregeln je Umgebung (Preview, Staging, Production) statt nur Prod. — Schema — feiner — M — Cloud
1391. ⏭ (Netzabruf im Client, nur mit Xcode testbar) Vercel Custom Environments (Staging) erkennen und Regeln zuordnen. — `ClientVercel.swift` — moderne Vercel-Teams — M — Mac
1392. ✅ (`TeamDaily.env`) Reine Logik Umgebung → Regel-Block. — `Policy.swift` — testbar — S — Cloud
1393. ✅ (`TeamDaily.env(prPreview:)`) Render-Preview-Umgebungen (PR-Previews) als Preview behandeln. — `ClientRender.swift` — korrekt — S — Cloud
1394. ⏭ (Freigaben hängen am Commit, nicht an der Umgebung; Trennung bräuchte ein neues Freigabe-Format) Freigaben gelten je Umgebung getrennt. — `Approvals.swift` — korrekt — S — Cloud
1395. ✅ (CLI und `TeamPolicy`) Promotion Staging → Prod nur, wenn Staging-Deploy desselben SHA erfolgreich war (`requireStaging`). — Schema, `Policy.swift`, `lib/team.sh` — gestufter Release — M — Cloud
1396. ✅ (`TeamPolicy.stagingProof`) Reine Logik Staging-Nachweis (gleicher SHA, READY, nicht älter als N h). — `Policy.swift` — testbar — S — Cloud
1397. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Text `TeamPolicy.stagingLine`) Hinweis im Detail „Auf Staging seit 2 h, ohne Fehler“. — `ProjectDetail.swift` — Vertrauen — S — Mac
1398. ✅ (CLI und `TeamPolicy`) Bake-Time: Prod erst X min nach Staging (`bakeMinutes`). — Schema — Stabilität — S — Cloud
1399. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; `Result.recheckAt`) Bake-Countdown im Detail. — Views — Planung — S — Mac
1400. ✅ (lib/teampolicy.sh) CLI `deploys deploy` respektiert `requireStaging`/`bakeMinutes`. — `lib/team.sh` — Gleichstand — M — Cloud
1401. ⏭ (Netzabruf im Client, nur mit Xcode testbar; Text `TeamDaily.rolling`) Canary-Hinweis: Vercel Rolling Releases (Prozent) anzeigen, wenn aktiv. — `ClientVercel.swift` — Zustand verstehen — M — Mac
1402. ✅ (`TeamDaily.rolling`) Reine Logik Rolling-Release-Stufe → Text. — neu — testbar — S — Cloud
1403. ⏭ (Schreib-Aufruf mit Face ID: Xcode) Rolling-Release vorantreiben/abbrechen nur mit Face ID (Schreib-Aufruf) – Policy greift. — `ClientVercel.swift` — sicher — M — Mac
1404. ✅ (docs/SAFE-DEPLOY.md „Staged releases“) Doku: gestufte Releases mit Deploy Center. — `docs/SAFE-DEPLOY.md` — Anleitung — S — Cloud
1405. ✅ (CLI und `TeamPolicy`) Policy `maxDeploysPerDay` je Projekt (gegen Hektik). — Schema — Stabilität — S — Cloud
1406. ✅ (CLI und `TeamPolicy`) Policy `minMinutesBetweenDeploys`. — Schema — Stabilität — S — Cloud
1407. ✅ (`TeamPolicy.counts`) Reine Logik Zähler aus Verlauf. — `Policy.swift` — testbar — S — Cloud
1408. ✅ (lib/teampolicy.sh) CLI gleiche Regeln. — `lib/team.sh` — Gleichstand — M — Cloud
1409. ✅ (CLI und `TeamPolicy`) Policy `noDeployAfterFailureMinutes` (nach Fehlschlag kurze Pause, außer Rollback). — Schema — Besonnenheit — S — Cloud
1410. ✅ (CLI und `TeamPolicy`) Policy `requireGreenMain` (letzter Commit auf Default-Branch grün). — Schema — Qualität — S — Cloud
1411. ✅ (CLI und `TeamPolicy`) Policy `requireNoOpenIncident` (kein offener SEV1/2). — Schema — Stabilität — S — Cloud
1412. ✅ (vorhanden: unbekannte Schlüssel in `team validate`) Policy-Feld unbekannt → Warnung in `team lint`, App ignoriert, Audit vermerkt. — beide — vorwärtskompatibel — S — Cloud
1413. ✅ (als `version`) Policy-Version `policyVersion: 1` in Teamdatei. — Schema — Migration — S — Cloud
1414. ✅ (`TeamPolicy.evaluate`) Höhere Policy-Version als App kennt → fail closed mit „App aktualisieren“. — `Policy.swift` — sicher — S — Cloud
1415. ✅ (lib/teampolicy.sh) CLI gleiche Regel. — `lib/team.sh` — Gleichstand — S — Cloud
1416. ✅ (Swift- und bash-Test) Test: `policyVersion: 99` → gesperrt. — Tests — korrekt — S — Cloud
1417. ✅ (docs/TEAM.md „Version of the rules“) Doku: Migrationshinweise je Policy-Version. — `docs/TEAM.md` — Pflege — S — Cloud
1418. ⏭ (solange es nur Version 1 gibt, bringt eine Höchstversion per MDM nichts) MDM `policyVersionMax` für kontrollierte Einführung. — `ManagedConfig.swift` — IT steuert — S — Cloud
1419. ⏭ (eigenes Skript (M); Hilfe steht in docs/TEAM.md) Policy-Erklärung je Feld als Hilfe-Text (aus Schema-Beschreibungen erzeugt). — Skript — eine Quelle — M — Cloud
1420. ⏭ (das Schema hat englische Beschreibungen; deutsche Texte stehen in docs/TEAM.de.md) Prüfung: jede Schema-Beschreibung hat en/de. — `check-team-schema.py` — zweisprachig — S — Cloud
1421. ⏭ (eigenes Paket für `team lint`) Sicherheits-Hinweise bei riskanten Einstellungen (approvals 0 in Prod, Freeze aus über Jahresende). — `team lint`, App — Beratung — S — Cloud
1422. ⏭ (vorhanden ähnlich: `team init --strict` und `policy template regulated`) Empfehlungsstufe „regulierte Branche“ prüft strengere Mindestwerte. — `team doctor --profile regulated` — Orientierung — S — Cloud
1423. ⏭ (vorhanden ähnlich: `policy template`) Profil-Definitionen als JSON im Repo. — `docs/` — pflegbar — S — Cloud
1424. ⏭ (Profil-Erfüllung braucht 1423 als Datei) App zeigt Profil-Erfüllung („erfüllt 7 von 9 Punkten von ‚reguliert‘“). — `PolicyCheck.swift` — Ziel sichtbar — S — Cloud
1425. ⏭ (Profil-Erfüllung braucht 1423 als Datei) Profil per MDM gesetzt (`complianceProfile`). — `ManagedConfig.swift` — Firmenziel — S — Cloud
1426. ⏭ (Profil-Erfüllung braucht 1423 als Datei) Doku der Profile. — Doku — Transparenz — S — Cloud
1427. ⏭ (Profil-Erfüllung braucht 1423 als Datei) Hinweis: Profile sind Empfehlungen, keine Zertifizierung. — Doku — Ehrlichkeit — S — Cloud
1428. ⏭ (Profil-Erfüllung braucht 1423 als Datei) Bericht „Profil-Erfüllung über Zeit“ (monatlich). — `WeeklyReport.swift` — Fortschritt — S — Cloud
1429. ⏭ (vorhanden ähnlich: `deploys policy`) CLI `deploys compliance check --profile`. — CLI — Gleichstand — S — Cloud
1430. ⏭ (Profil-Erfüllung braucht 1423 als Datei) Tests der Profile (bash/Swift). — Tests — Absicherung — S — Cloud
1431. ⏭ (das Audit-Log wird als Ganzes gekürzt (AuditTrail, keep)) Datenhaltung bei Policy-Ablehnungen begrenzt (letzte 500). — `AuditLog.swift` — Speicher — S — Cloud
1432. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Policy-Prüfung beim Öffnen des Details vorab (Knopf-Zustand sofort richtig). — `ProjectDetail.swift` — flüssig — S — Mac
1433. ⏭ (die Entscheidung ist rein und billig; ein Cache wäre nur eine Fehlerquelle) Policy-Ergebnis gecacht 30 s, invalidiert bei Teamdatei-, MDM-, Zeitfenster-Wechsel. — `Policy.swift` — Leistung — S — Cloud
1434. ✅ (`TeamPolicy.Result.recheckAt`) Reine Logik nächster Zeitpunkt, an dem sich die Entscheidung ändert (Freeze-Ende, Fenster-Beginn). — `Policy.swift` — genaue Neuprüfung — S — Cloud
1435. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Timer im Detail, der zum Änderungszeitpunkt neu prüft. — Views — korrekt — S — Mac
1436. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Policy-Debug-Ansicht (Eingaben, Zwischenschritte) hinter Entwickler-Schalter. — Views — Support — S — Mac
1437. ⏭ (hängt an der Debug-Ansicht (1436); `Policy.describe` liegt bereit) Debug-Text teilbar (ohne Namen). — `Policy.swift` — Support — S — Cloud
1438. ⏭ (hängt an der Debug-Ansicht (1436)) Entwickler-Schalter per MDM gesperrt. — `ManagedConfig.swift` — Firmengeräte — S — Cloud
1439. ✅ (`TeamFileText.pick`) Unterstützung für mehrere Teamdateien in einem Repo verboten (eindeutig) – Fehler bei beiden Namen. — beide — eindeutig — S — Cloud
1440. ✅ (Swift-Test) Test: beide Dateinamen vorhanden → Fehler, fail closed. — Tests — korrekt — S — Cloud

## Nachträge: Konten, Freigaben und Audit im Alltag

1441. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Sortierung `TeamDaily.sorted`) Freigabe-Liste sortiert nach Alter und Risiko. — `ApprovalsView` — wichtiges zuerst — S — Mac
1442. ✅ (`TeamDaily.sorted`) Reine Logik Sortierung (Risiko × Alter). — `Approvals.swift` — testbar — S — Cloud
1443. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Freigabe-Liste zeigt Change-Klasse. — Views — Einordnung — S — Mac
1444. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Freigabe-Liste filtert „nur meine Kunden/Teams“. — Views — Fokus — S — Mac
1445. ⏭ (PhoneStoreNotes nur mit Xcode testbar) Freigabe-Zähler als Badge (Option statt Fehler-Zähler). — `PhoneStoreNotes.swift` — Freigeber-Fokus — S — Cloud
1446. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Freigabe-Widget (klein): Zahl offener Anfragen an mich. — `widgets/` — Überblick — S — Mac
1447. Freigabe aus Widget? ⏭ Schreib-Aktion nur in der App mit Face ID. — — — — —
1448. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Kurzbefehl „Meine Freigaben“ (Liste als Text). — `Intents.swift` — Automationen — S — Mac
1449. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Audit-Ansicht „Heute“ als Standard. — `AuditLogView` — schnell — S — Mac
1450. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Audit-Ansicht gruppiert nach Tag (wie Verlauf). — Views — lesbar — S — Mac
1451. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Audit-Eintrag antippen → Projekt öffnen. — Views — Navigation — S — Mac
1452. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Audit-Eintrag mit Policy-Gründen aufklappbar. — Views — Details — S — Mac
1453. ✅ (`AuditLog.Entry.account`) Konto-Etikett im Audit-Eintrag. — `AuditLog.swift` — Mandanten — S — Cloud
1454. ✅ (`AuditLog.only(account:)`) Audit-Export je Konto (Kunde erhält nur seine Einträge). — `AuditLog.swift` — Datentrennung — S — Cloud
1455. ✅ (Swift-Test) Test: Export Konto A enthält keine Einträge Konto B. — Tests — korrekt — S — Cloud
1456. ✅ (nur das Etikett, nie ein Schlüsselbezug) Konto-Löschung behält Audit-Einträge mit Etikett, nicht mit Schlüsselbezug. — `AuditLog.swift` — Nachweis — S — Cloud
1457. ✅ (`AuditLog.relabeled`) Konto-Etikett geändert → Audit vermerkt alt/neu. — `AuditLog.swift` — Nachvollziehbar — S — Cloud
1458. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Konto-Einrichtung geführt (Anbieter wählen, Rolle prüfen, Testabruf, Etikett) – Assistent. — `SetupGuideView.swift` — weniger Fehler — M — Mac
1459. ⏭ (SetupPlan.swift nur mit Xcode testbar) Reine Logik Einrichtungs-Schritte mit Zustand (vorhanden SetupPlan) für weitere Konten erweitern. — `SetupPlan.swift` — testbar — S — Cloud
1460. ⏭ (SetupPlan.swift nur mit Xcode testbar) Einrichtung prüft Policy (erlaubte Anbieter/Teams) vor dem Speichern. — `SetupPlan.swift` — keine verbotenen Konten — S — Cloud
1461. ⏭ (SetupPlan.swift nur mit Xcode testbar) Test: Vercel-Team nicht in `vercelTeamIds` → Speichern abgelehnt mit Grund. — Tests — korrekt — S — Cloud
1462. ✅ (vorhanden: SetupLink.swift) Einrichtung per Link (395) füllt Anbieter und Team vor. — `SetupLink.swift` — schnell — S — Cloud
1463. ✅ (vorhanden: `deploys phone-setup-link`) Link-Erzeugung am Mac (`deploys phone-setup-link`), ohne Schlüssel. — neu CLI — IT verteilt Links — S — Cloud
1464. ✅ (vorhanden: qrencode-Hinweis) QR für den Einrichtungs-Link (CLI gibt Text aus, QR über vorhandenes Mac-Werkzeug). — Doku — schnell — S — Cloud
1465. ✅ (vorhanden: tests/x/phone-setup-link.sh) Test bash: Link enthält nie `token`. — Tests — Regel — S — Cloud
1466. ✅ (docs/TEAM.md „Approvals: five typical cases“) Freigabe-Logik-Dokument mit Beispielen (5 typische Fälle). — `docs/TEAM.md` — Verständnis — S — Cloud
1467. ✅ (CLI und `TeamPolicy`) Freigaben bei Revert-Commits (Rückgängig eines freigegebenen Deploys) – optional ohne Freigabe (`revertsNeedApproval: false`). — Schema — schneller Rückweg — S — Cloud
1468. ✅ (`TeamPolicy.isRevert`, `team_is_revert`, geteilte Fixture) Reine Logik Revert-Erkennung („Revert "…"“, `This reverts commit <sha>`). — beide — testbar — S — Cloud
1469. ✅ (docs/TEAM.md, docs/SAFE-DEPLOY.md) Rollback vs. Revert in Doku erklärt (Plattform-Rollback ohne Code). — Doku — Klarheit — S — Cloud
1470. ✅ (`TeamPolicy.approvalWaived`) Freigabe-Pflicht ausgesetzt während SEV1 für Rollbacks (immer) und Reverts (Option). — `Policy.swift` — Notfall — S — Cloud

## Nachträge: Sicherheit im Detail

1471. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Deploy-Dialog zeigt Ziel-Umgebung groß und farbig (Prod rot). — `Asks.swift` — kein Verwechseln — S — Mac
1472. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Vergleich `TeamDaily.confirms`) Prod-Deploy verlangt Eintippen des Projektnamens (Option/MDM `typeToConfirm`). — `Asks.swift` — bewusst — S — Mac
1473. ✅ (`TeamDaily.confirms`) Reine Logik Vergleich (Groß/Klein egal, Leerzeichen getrimmt). — `Asks`-Logik — testbar — S — Cloud
1474. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; `TeamDaily.confirms(count:)`) Massen-Deploy verlangt Eintippen der Anzahl. — `Asks.swift` — bewusst — S — Mac
1475. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Doppelte Bestätigung bei Deploy außerhalb Arbeitszeit. — `Asks.swift` — bewusst — S — Mac
1476. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Text `TeamDaily.someoneElse`) Abbruch eines Builds anderer Personen: Hinweis „gestartet von dev-two“. — `Asks.swift` — Rücksicht — S — Mac
1477. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Text `TeamDaily.someoneElse`) Rollback anderer Personen-Deploys: gleicher Hinweis. — `Asks.swift` — Rücksicht — S — Mac
1478. Kein Deploy während Gespräch (CallKit aktiv)? ⏭ geringer Nutzen. — — — — —
1479. ✅ (docs/IPHONE.md „Policy and security“) Kein Deploy bei Akku < 5 %? Hinweis statt Sperre (Bestätigung kann abbrechen, Deploy läuft serverseitig weiter). — Doku — Klarheit — S — Cloud
1480. ✅ (Ereignis `deploy.unclear`) Netzwerkabbruch während POST: Ergebnis prüfen (vorhanden `deployMayHaveStarted`) + Audit „unklar“. — `AuditLog.swift` — ehrlicher Nachweis — S — Cloud
1481. ✅ (`AuditLog.clarifying`) Audit-Ergebnis „unklar“ wird nach Klärung ergänzt (zweiter Eintrag mit Verweis). — `AuditLog.swift` — vollständig — S — Cloud
1482. ✅ (`AuditLog.Entry.attempt`) Idempotenz-Schlüssel je Deploy-Versuch im Audit (lokal erzeugt). — `AuditLog.swift` — Zuordnung — S — Cloud
1483. ✅ (`TeamDaily.action`; Einbau mit Xcode) Schutz vor Wiedereinspielen alter Mitteilungsaktionen (Aktion trägt SHA; neuer SHA → nicht ausführen, nur öffnen). — `NotePlan.swift` — kein veralteter Deploy — S — Cloud
1484. ✅ (Swift-Test) Test: Mitteilung für SHA a, Projekt jetzt bei b → keine Deploy-Aktion. — Tests — korrekt — S — Cloud
1485. ✅ (`TeamDaily.action`; Einbau mit Xcode) Deep-Link mit SHA ebenso geprüft. — `DeepLink.swift` — korrekt — S — Cloud
1486. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Handoff mit veraltetem Zustand → nur öffnen. — Views — korrekt — S — Mac
1487. ⏭ (Schlüsselbund: nur mit Xcode testbar) Schlüsselbund-Zugriff im Hintergrund nur ohne strengen Schutz; mit strengem Schutz Hintergrundabruf aus und erklärt (vorhanden Text) – Policy-Abgleich. — `KeepAlive.swift` — konsistent — S — Cloud
1488. ⏭ (Schlüsselbund: nur mit Xcode testbar) Prüfung: Hintergrund-Code liest keine Schlüssel, wenn `strict` gesetzt. — Tests — Regel — S — Cloud
1489. ✅ (ClientVercel liest keine E-Mail mehr) Kein Speichern von Antworten mit personenbezogenen Feldern, die nicht gebraucht werden (Vercel `creator.email` verwerfen). — `ClientVercel.swift` — Datenminimierung — S — Cloud
1490. ✅ (accounts-tests, check-gates) Test: decodierte Strukturen enthalten keine E-Mail-Felder. — Tests — Regel — S — Cloud
1491. ✅ (ClientGitHub liest keine E-Mail (check-gates)) GitHub-Antworten: `author.email` verwerfen (nur Login/Name). — `ClientGitHub.swift` — Datenminimierung — S — Cloud
1492. ✅ (ClientRender liest keine E-Mail mehr) Render-Antworten: Besitzer-E-Mail verwerfen. — `ClientRender.swift` — Datenminimierung — S — Cloud
1493. ✅ (ios/Tests/check-gates.py Regel 10) Prüfung (Python): `"email"` als Decodier-Schlüssel nur an erlaubten Stellen. — `check-gates.py` — Regel — S — Cloud
1494. ⏭ (App-Store-Texte pflegt der Release (scripts/bump.sh)) Sicherheits-Changelog der iPhone-App (Abschnitt in What's New). — `ios/AppStore` — Transparenz — S — Cloud
1495. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Sicherheitskontakt in der App (SECURITY.md-Weg) für Firmenkunden. — Views — Meldeweg — S — Mac
1496. ✅ (docs/SECURITY-MODEL.md „iPhone defaults“) Sicherheitsrelevante Defaults dokumentiert (was ist ab Werk an/aus). — `docs/SECURITY-MODEL.md` — Prüfer — S — Cloud
1497. ✅ (scripts/check-defaults.py) Prüfung: Default-Tabelle in Doku = Swift-Defaults (Python liest `register(defaults:)`/Standardwerte). — `scripts/check-defaults.py` — Konsistenz — M — Cloud
1498. ⏭ („verwaltet“ ist nur auf dem Gerät lesbar: Xcode) „Sicher ab Werk“-Ziel: strenger Schutz für neue Installationen auf verwalteten Geräten automatisch. — `ManagedConfig.swift` — Härtung — S — Cloud
1499. ⏭ (SecurityCheck-Anzeige: Xcode) Sicherheits-Selbsttest bei jedem App-Update einmal (Hinweis bei Verschlechterung). — `SecurityCheck.swift` — Regression sehen — S — Cloud
1500. ⏭ (MDM-Feedback: nur auf dem Gerät) Sicherheits-Selbsttest-Ergebnis im MDM-Feedback. — `ManagedConfig.swift` — IT sieht Lage — S — Cloud
1501. ✅ (docs/IPHONE.md „Policy and security“) Policy und Sicherheit als eigenes Kapitel in `docs/IPHONE.md` mit Verweis auf ENTERPRISE.md. — Doku — auffindbar — S — Cloud
1502. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session) Kurze „Für Admins“-Karte beim ersten Start auf verwalteten Geräten. — `GuideCards.swift` — Orientierung — S — Mac
1503. ⏭ (hängt an der Karte (1502)) Text dieser Karte en/de. — `GuideCards.swift` — Pflicht — S — Cloud
1504. ⏭ (Diagnostics.swift nur mit Xcode testbar) Audit, Policy und MDM im Diagnose-Paket als je eine Zeile Zusammenfassung. — `Diagnostics.swift` — Support — S — Cloud
1505. ⏭ (Diagnostics.swift nur mit Xcode testbar) Diagnose nennt Teamdatei-SHA (gekürzt), nie Inhalt. — `Diagnostics.swift` — Support — S — Cloud

## Nachträge: Team-Alltag

1506. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; Gruppierung `TeamDaily.byStarter`) „Wer arbeitet gerade woran“: laufende Builds mit Starter (`creator`) in einer Liste. — `RecentDeploysView.swift` — Absprache im Team — S — Mac
1507. ✅ (`TeamDaily.byStarter`) Reine Logik Gruppierung laufender Builds nach Starter. — `DeployInsight.swift` — testbar — S — Cloud
1508. ⏭ (SwiftUI/Xcode: bleibt für die lokale iOS-Session; `TeamDaily.conflict`) Hinweis „dev-two deployt gerade dasselbe Projekt“ im Deploy-Dialog. — `Asks.swift` — keine Doppel-Deploys im Team — S — Mac
1509. ✅ (`TeamDaily.conflict`) Reine Logik Konflikt: laufender Build desselben Projekts von anderer Person. — `Policy.swift` — testbar — S — Cloud
1510. ✅ (CLI und `TeamPolicy`) Teamdatei `lockWhileBuilding: true` (kein zweiter Prod-Deploy, solange einer läuft). — Schema, `Policy.swift`, `lib/team.sh` — Ordnung — S — Cloud
1511. ✅ (`TeamDaily.reservation`) Deploy-Reservierung („ich deploye shop in 10 min“) als Notiz im Team-Chat-Text. — `Template.swift` — Absprache — S — Cloud
1512. ✅ (`TeamDaily.handoverLines`) Übergabe-Notiz (vorhanden) nennt offene Freigaben und Ausnahmen. — `Handover` — vollständige Übergabe — S — Cloud
1513. ✅ (`TeamDaily.handoverLines`) Übergabe-Notiz nennt laufenden Freeze und nächstes Fenster. — `Handover` — Planung — S — Cloud
1514. ✅ (`TeamDaily.morningLine`) Morgenbericht nennt „wartet auf deine Freigabe: 2“. — `MorningSummaryNote.swift` — Routine — S — Cloud
1515. ✅ (`TeamDaily.eveningLine`) Abendbericht nennt Break-Glass des Tages. — `EveningSummaryNote` — Transparenz — S — Cloud
1516. ✅ (`TeamDaily.mondayCard`) Wochenstart-Karte für Admins (Montag): Ausnahmen, Schlüssel, Hygiene. — `NotePlan.swift` — Routine — S — Cloud
1517. ✅ (Schema, lib/team.sh (als Freeze des ganzen Tags)) Teamdatei `quietDays` (z. B. Firmenfeier) als Freeze-Kurzform. — Schema — einfach — S — Cloud
1518. ✅ (`TeamDaily.newSince`) Neue Projekte (vom Anbieter, unbekannt) → Hinweis „ohne Besitzer und Regeln“. — `PhoneStoreInfo.swift` — Wildwuchs — S — Cloud
1519. ✅ (`TeamDaily.newSince`) Reine Logik „neu seit letztem Abruf“ je Konto. — `PhoneStoreInfo.swift` — testbar — S — Cloud
1520. ⏭ (`deploys new-projects` vergleicht mit seiner eigenen Liste; eine geteilte Fixture brächte wenig) CLI `deploys new-projects` (vorhanden) – gleiche Regel, Fixture teilen. — Tests — Gleichstand — S — Cloud
1521. ✅ (`TeamDaily.gone` (nur Angebot)) Archivierte/gelöschte Projekte beim Anbieter → Pins/Notizen/Regeln aufräumen (Angebot). — `SettingsFile.swift` — sauber — S — Cloud
1522. ✅ (`TeamDaily.renamed`/`carried`) Projekt umbenannt beim Anbieter (gleiche ID) → Regeln folgen der ID, nicht dem Namen. — `Project.swift` — robust — S — Cloud
1523. ✅ (Swift-Test) Test: Umbenennung behält Pin und Rolle. — Tests — korrekt — S — Cloud
1524. ✅ (App: `TeamDaily.entryKey`; die CLI liest weiter Namen) Teamdatei-Einträge per Projekt-ID statt Name möglich (`vercel:prj_…`). — Schema, beide — eindeutig — S — Cloud
1525. ⏭ (die CLI kennt Konten nur je Anbieter-Login; `TeamDaily.ambiguous` liegt bereit) Hinweis in `team lint`: Name mehrdeutig über Konten → ID nutzen. — `lib/team.sh` — eindeutig — S — Cloud
1526. ✅ (`TeamDaily.contact`) Team-Kontakt je Projekt im Fehlerfall („Ansprechpartner: team-web“) aus Besitzern. — `FailureHint` — schnelle Hilfe — S — Cloud
1527. ✅ (Schema `escalation`, in `deploys changes`) Eskalationskette je Projekt (`escalation: ["team-web", "platform"]`) als Text. — Schema — Klarheit im Notfall — S — Cloud
1528. ⏭ (Incident.swift hat schon `escalation`; die Kette aus der Teamdatei bräuchte TeamSync (Xcode)) Vorfall-Vorlage füllt Eskalationskette ein. — `Incident.swift` — schnell — S — Cloud
1529. ✅ (`TeamDaily.roleChanges`) Rollen- und Besitzer-Änderungen der Teamdatei als Mitteilung an Betroffene (Login in Diff). — `NotePlan.swift` — Transparenz — S — Cloud
1530. ✅ (docs/TEAM.md „A day with Deploy Center“) Doku: Team-Alltag mit Deploy Center (Morgens, Freigaben, Freeze, Übergabe). — `docs/TEAM.md` — Praxis — S — Cloud

## Umsetzungsplan

Reihenfolge der Cloud-Pakete (je ein PR, Logik mit Tests, keine UI):

1. `docs/ENTERPRISE.md`, `docs/MDM.md`, `docs/AUDIT.md`, `docs/COMPLIANCE.md`, `docs/KEYS.md` (en/de) mit Rollenmatrix und Datenfluss. — ⏭ Mac: `Vercel.teamDetails`/`teamInfos` liest alle Teams mit Rolle und Plan (✅ Logik); den Abruf in `PhoneStore` auf alle Teams umzubauen braucht Xcode und ein Gerät
2. `ios/Config/managed-app-config.xml` + `ios/Tests/check-managed-config.py` + `ManagedConfig.swift` (reine Logik). — ✅ `Accounts.swift` (`Account`, `problems`)
3. `Roles.swift`, `Policy.swift`, `Freeze.swift`, `WorkHours.swift` (reine Logik) mit Tests in `ios/Tests/enterprise-tests.swift`. — ✅ `Accounts.keyName`, `migrateLegacyKey` (Test mit Fake-Schlüsselbund)
4. `TeamFile.swift` + `Approvals.swift` mit gemeinsamen Fixtures zur CLI. — ⏭ Mac: SwiftUI-Umschalter, in der Cloud nicht baubar; Grundlage `Accounts`, `Accounts.inFocus`
5. `AuditLog.swift` + `SHA256.swift` + `lib/x-audit.sh` (gleiche Kette, gleiche Fixtures). — ⏭ Mac: SwiftUI-Einstellung; Farben mit Kontrastprüfung in `Accounts.palette`
6. CLI: `deploys compliance`, `deploys keys review`, `deploys team doctor|whoami`, `deploys cab`, `deploys hygiene`. — ⏭ Mac: SwiftUI-Zeile; Etikett über `Accounts.shown`
7. Prüfungen: `check-gates.py`, `check-logging.py`, `check-pasteboard.py`, `check-ats.py`, `check-device-data.py`. — ⏭ der Schlüssel ist schon `Vercel/prj_…` bzw. `Render/srv-…`, die IDs der Anbieter sind über Teams hinweg eindeutig; Test A43 belegt es

Die „Mac“-Punkte (SwiftUI-Ansichten, Xcode-Ziel, Geräte-APIs) bleiben für die lokale iOS-Session; die Logik dafür
liegt dann schon getestet bereit.

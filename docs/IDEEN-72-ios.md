# Ideen 72: iPhone/iPad-App (ios/, widgets/, shared/)

Stand 18.12.2026. Grundlage: ios/App (57 Dateien, ~8.800 Zeilen), docs/IDEEN-15-status-ios.md, IDEEN-34-markt.md.
Markt-Vergleich: Vercel-App/Dashboard, Render-Dashboard, Netlify, GitHub Mobile, Expo/EAS, Codemagic, Bitrise, Sentry, Datadog, PagerDuty, Railway, Fly.io.
Regel bleibt: nichts startet einen Build, Deploy oder Rollback ohne ausdrücklichen Tipp (Face ID). Keine echten Projektnamen.
Vor jedem Punkt in origin/main suchen, ob es ihn schon gibt (dann ✅ mit Verweis).

## A. Übersicht und Liste (ProjectList, ProjectRow, ListTools, ListExtras, Summary)
1. ✅ (Kopfzeile ListHeadline; ⏭ Deploy-Zähler heute: die App liest keine Deploy-Zahlen je Tag) Kopfzeile wie die Mac-App: „15 warten · 1 Fehler · 324 Deploys heute (262 fehlgeschlagen)“.
2. ✅ (Chips Fehler/Wartet/Läuft vorhanden; Migration/Risiko als `is:migration`, `is:risky`) Filter-Chips Fehler / Wartet / Läuft / Migration / Risiko / Plattform mit Zähler (wie Mac).
3. ✅ (ListMore.swift RepoGroups, Menü „Nach Repository gruppieren“, Zustand gemerkt) Gruppierung nach Repo („3 Projekte · 5 Commits wartet“), auf-/zuklappbar, Zustand gemerkt.
4. ✅ (SameChanges) „Gleiche Änderungen wie oben“ bei Projekten aus demselben Repo.
5. ✅ (ListQuery.swift) Suchsyntax `is:failed platform:render repo:x` wie Mac, mit Vorschlägen beim Tippen.
6. ✅ (ListSort oldest/deployed) Sortierung „Wartet zuerst / Älteste Änderung / Name / Zuletzt deployt“.
7. ✅ (Menü „Nur geänderte“) „Nur geänderte“-Schalter.
8. ✅ (vorhanden: „Projekte auswählen …“ mit Face-ID-Bestätigung) Mehrfachauswahl mit Häkchen + Leiste „Live stellen: N“ (Face ID, Bestätigung mit Liste).
9. ✅ (Anheften, Deployen vorhanden; Logs/Öffnen im Kontextmenü) Swipe-Aktionen: Anheften, Stumm, Logs, Seite öffnen.
10. ✅ (vorhanden: Pins) Angeheftete Projekte oben.
11. ✅ (SnoozeLength: 1 Stunde / bis morgen / 1 Woche) Projekt stumm schalten (keine Hinweise) mit Ablaufzeit.
12. ✅ (Zurücksetzen-Knopf) Leerer Zustand je Filter mit passendem Hinweis und „Filter zurücksetzen“.
13. ✅ (vorhanden: Fußzeile mit Stand und Fehlern) Pull-to-refresh zeigt „Stand vor X s“ und Fehler je Anbieter getrennt.
14. ✅ (Alter des Caches im Banner) Offline-Banner mit Alter des Caches.
15. ✅ (SkeletonRows) Skeleton-Zeilen beim ersten Laden statt Spinner.
16. ✅ (Buchstaben-Avatar mit festen Farben; ⏭ Favicon-Abruf: die App spricht nur mit den drei Anbieter-Hosts, check-hosts.py) Projekt-Icons (Favicon der Domain, gecacht, Fallback Buchstabe in Farbe).
17. ✅ (DomainChip in der Zeile) Domain als Link-Chip in der Zeile.
18. ⏭ (die Render-API nennt keine Build-Schritte) Fortschrittsbalken „2/4“ für laufende Render-Builds.
19. ✅ (noGitSource, grauer Zustand) „Kann hier nicht deployt werden (keine Git-Quelle)“ als grauer Zustand.
20. ✅ (Menü „Zeilengröße“) Kompakte und ausführliche Zeilendichte (Einstellung).
21. ⏭ (NavigationSplitView ist schon da; Gruppen-Seitenleiste braucht eine eigene Designrunde) iPad: Seitenleiste mit Gruppen, Dreispalten-Layout.
22. ✅ (vorhanden: Shortcuts.swift) iPad: Tastaturkürzel (⌘R neu laden, ⌘F Suche, ⌘1–4 Filter).
23. ⏭ (mehrere Fenster brauchen UISceneSession-Support, riskant für den Deploy-Ablauf) iPad: Mehrere Fenster (Projekt in neuem Fenster öffnen).
24. ⏭ (Kontextmenü mit Aktionen vorhanden; eine Vorschau-Ansicht fehlt, kleiner Nutzen) Kontextmenü mit Vorschau (Peek) auf eine Zeile.
25. ✅ (vorhanden: AdaptiveLayout bis AX5) Dynamic Type bis AX5 ohne abgeschnittene Zeilen.
26. ✅ (vorhanden: kombiniert + Rotor) VoiceOver: Zeile liest „Name, wartet, 5 Commits, Vercel“ als ein Satz; Rotor für Filter.
27. ✅ (vorhanden: updateBadge) Zähler-Badge auf dem App-Icon = Anzahl Fehler (abschaltbar).
28. ⏭ (kein Deploy-Verlauf für alle Projekte auf dem Gerät) Sparkline „Deploys pro Tag“ im Kopf.
29. ⏭ (Ledger gibt es nur auf dem Mac) „Ersparnis seit …“-Zeile wie Mac (Ledger).
30. ⏭ (Kosten liegen nur auf dem Mac) Kosten-Zeile „Builds 7 Tage $X“.

## B. Projekt-Detail (ProjectDetail, DeployHistory, DeployTimeline, RecentDeploys)
31. Commit-Liste der wartenden Änderungen mit Autor, Zeit, Nachricht. ✅ `PendingInfo`
32. PR-Liste je Projekt (Titel, Größe, Alter), Link zu GitHub. ✅ Pull requests (`PullListView`)
33. Diff-Statistik (+/−, Dateien) der wartenden Commits. ✅ `PendingInfo`
34. Risiko-Hinweis (Migrationen, env-Änderungen, große Diffs) wie `deploys risk`. ✅ #2120 (`RiskHint`, Titel statt Dateiliste)
35. Release-Notes-Vorschau (`deploys notes`) vor dem Deploy. ✅ Release-Notes teilen im Detail, jetzt mit Risiko-Hinweisen
36. Build-Log-Ansicht: Suche, Sprung zum ersten Fehler, Zeilennummern, Kopieren, Teilen (maskiert). ✅ Suche, Sprung zum Fehler, Teilen maskiert (`BuildLogView`)
37. Log-Live-Folgen mit Auto-Scroll und Pause. ✅ Schalter „Folgen“ im Build-Log (alle 6 s, solange der Build läuft)
38. Fehlerklasse (`error_kind`) mit Erklärung und nächstem Schritt. ✅ `FailureHint`
39. Zeitachse: Queue / Build / Deploy-Dauer je Deploy als Balken. ⏭ Queue-Zeit liefern die Anbieter-Antworten der App nicht
40. Vergleich „dieser Build vs. Median“ (langsamer/schneller). ✅ #2120 (`BuildCompare`)
41. Rollback-Vorschau: was würde zurückgerollt (Commits), Face ID. ✅ `rollbackTarget`, Face ID
42. Domains, TLS-Ablauf, DNS-Status des Projekts. ⏭ Domain-Link vorhanden; TLS-Ablauf und DNS bräuchten eine Verbindung zur Domain selbst, die die App nicht aufbaut (`check-hosts.py`)
43. Env-Variablen-Namen (nie Werte), Alter, Unterschiede Preview/Prod. ✅ `EnvNames` (nur Namen)
44. Preview-Links der letzten PRs. ✅ `PreviewListView`
45. Health-Check der Live-URL (Status, Antwortzeit) mit Verlauf. ⏭ die App spricht nur mit den API-Hosts (`check-hosts.py`)
46. Notizen je Projekt (vorhanden: Notes) mit Markdown und Checklisten. ✅ `NoteSection`
47. „Warum nicht live?“-Erklärung (`why_not_live`). ✅ `whyNotLive`
48. Freeze-Fenster anzeigen und vor Deploy warnen. ⏭ Freeze-Fenster liegen nur in der Mac-Konfiguration
49. Secrets-Scan der wartenden Commits vor Deploy anzeigen. ⏭ ohne Diff-Dateien nur Titel, das wäre unzuverlässig
50. Verlauf filtern nach Status/Zeitraum, Export als CSV. ✅ #2120 (Filter und CSV)
51. Teilen-Link „Deploy-Status“ als Bild (ohne Geheimnisse). ✅ `StatusCard` (nur Name, Stand, Zeit, Anzahl; kein Commit-Text, kein Link)
52. Dauer-Statistik (DORA: Häufigkeit, Lead Time, Fehlerquote, MTTR) je Projekt. ✅ #2120 (`DeployStats`, aus den letzten 15 Deploys)

## C. Deploy-Ablauf und Sicherheit (Asks, LiveDeploy, LockGrace, Keychain)
53. Deploy-Bestätigung zeigt Plan (was startet, welcher Commit, geschätzte Dauer/Kosten). ✅ `deploySummary` mit üblicher Bauzeit und Risiko
54. Gestaffeltes „Go live: N“ mit Reihenfolge und Abbruch bei erstem Fehler. ✅ `deployMany`
55. Abbrechen eines laufenden Builds (Face ID). ✅ `cancelBuild` mit Face ID
56. Deploy genau eines SHA (wie `--sha`) mit Auswahl aus Commits. ⏭ ohne Testkonto nicht prüfbar, ob der Anbieter einen beliebigen SHA aus der Liste baut; das Deployen eines falschen Stands wäre schlimmer als die Lücke
57. Live Activity für mehrere gleichzeitige Builds (zusammengefasst). ✅ `Batch` in `PhoneStore`
58. Dynamic Island: Phase + Restzeit-Schätzung (`eta`). ✅ „noch etwa …“ im Status des laufenden Builds (`HistoryInsight.remaining`); die Live Activity bleibt wie sie ist
59. Haptik bei Erfolg/Fehler (vorhanden) – einstellbar. ✅ #2122 (Schalter)
60. Face-ID-Kulanzzeit einstellbar (LockGrace). ✅ `LockGrace` (0/1/5 Min.)
61. Undo-Fenster 5 s vor dem wirklichen Start. ✅ #2122 (`UndoWindow`, standardmäßig aus)
62. Doppeltipp-Schutz und Idempotenz beim Deploy-POST. ✅ `running[key]`-Sperre vor Face ID
63. Bei Timeout: „läuft vielleicht schon“ prüfen (vorhanden) – auch für Render. ✅ `deployMayHaveStarted` (Vercel und Render)
64. Rate-Limit-Anzeige je Anbieter. ✅ `KeyHealth` (Limits aus den Antwort-Headern)
65. Token-Ablauf/Rechte prüfen und vorwarnen. ✅ `KeyHealth` (GitHub-Token-Ablauf aus dem Header; Vercel und Render nennen keinen Ablauf: ⏭ dort)
66. Mehrere Konten/Teams je Anbieter, Umschalter. ⏭ eine Kennung je Anbieter im Schlüsselbund; mehrere Konten wären ein eigener Umbau von `TokenKey`
67. Schlüssel-Rotation-Erinnerung. ✅ `KeyHealth` (Alter, Hinweis nach 90 Tagen)
68. App-Sperre beim Wechsel in den Hintergrund (vorhanden: LockCover) – Datenschutz-Bildschirm im App-Umschalter. ✅ `LockCover`

## D. Benachrichtigungen und Hintergrund (KeepAlive, MorningSummaryNote, FocusFilter)
69. Push bei fehlgeschlagenem Build (Hintergrundabruf), gruppiert je Projekt. — ✅ vorhanden (notifyChanges, je Projekt gruppiert)
70. Aktionen in der Mitteilung: „Logs“, „Erneut deployen“ (Face ID beim Öffnen). — ✅ „Log ansehen“ vorhanden, „Erneut mit Face ID deployen“ neu
71. Ruhezeiten / Fokus-Filter je Projektgruppe. — ⏭ iOS kennt keine Projektgruppen; Fokus-Filter und Ruhezeiten gelten global
72. Morgen- und Abendbericht (vorhanden Morgen) + Abend wie `deploys evening`. — ✅ Abendbericht (EveningSummaryNote)
73. Zeitkritische Mitteilung nur bei Prod-Fehler. — ⏭ braucht die Time-Sensitive-Berechtigung (Provisionierung, nicht ohne Signierung machbar)
74. Zusammenfassung „heute live gegangen“. — ✅ „Heute live“ im Abendbericht
75. Hinweis „PR wartet seit > 24 h“. — ✅ Hinweis „wartet seit über einem Tag“ (StaleWaiting, einmal je Tag)
76. Hinweis TLS/Domain läuft bald ab. — ⏭ iOS liest keine Zertifikate/Domain-Ablauf; nur über den Mac
77. Hinweis Kostenbudget überschritten. — ⏭ iOS kennt keine Kosten; nur über den Mac
78. Mitteilungs-Verlauf in der App (Inbox) mit gelesen/ungelesen. — ✅ Mitteilungsverlauf (NoteInboxView)

## E. Widgets, Siri, Kurzbefehle, Watch (widgets/, Intents, SiriExtras)
79. Sperrbildschirm-Widget: Fehler-Zähler. — ✅ vorhanden (ProblemsWidget, accessoryCircular)
80. Mittleres Widget: 4 Projekte mit Status, interaktiv (Neu laden). — ✅ vorhanden (DeployWidget medium, Neu laden über Steuerelement)
81. Großes Widget: Wartende Liste + Sparkline. — ✅ vorhanden (große Liste, Verlauf im Backlog-Widget)
82. Widget-Konfiguration: Projekte auswählen (AppIntentConfiguration). — ✅ Plattform, nur Fehler und neu: Name enthält (FilterIntent)
83. Control-Center-Steuerelement „Deploy Center neu laden“. — ✅ vorhanden (RefreshControl)
84. Action Button: Kurzbefehl „Was wartet?“. — ✅ vorhanden (WaitingIntent als Kurzbefehl)
85. Siri: „Ist X live?“ (vorhanden) + „Was ist fehlgeschlagen?“ mit gesprochener Ursache. — ✅ Siri nennt die wahrscheinliche Ursache (CauseMemo)
86. Kurzbefehl „Projekt deployen“ mit Bestätigung in der App. — ✅ vorhanden (PrepareDeployIntent, Bestätigung in der App)
87. Spotlight-Indexierung der Projekte. — ✅ vorhanden (Spotlight.index)
88. Apple-Watch-Komplikation mit Fehlerzahl (eigenes Ziel, später). — ⏭ braucht ein neues Xcode-Ziel mit Signierung
89. StandBy-Ansicht. — ✅ Widgets mit containerBackground, StandBy nutzt sie
90. Handoff zwischen iPhone und Mac (gleiches Projekt offen). — ✅ vorhanden (userActivity Handoff, Mac empfängt)

## F. Verbindung zum Mac und Daten (ConnectMac, SettingsFile, AppDataView, PhoneStore)
91. ✅ (vorhanden: ConnectMac „Schlüssel vom …“) QR-Kopplung mit Mac (vorhanden) – Status „zuletzt synchronisiert“.
92. ✅ (vorhanden: SettingsFile/AppDataView) Einstellungen exportieren/importieren (ohne Schlüssel).
93. ⏭ (braucht iCloud-Berechtigung und Entitlement; die Einstellungsdatei F92 deckt den Umzug ab) iCloud-Sync von Anheften/Stumm/Notizen (optional).
94. ✅ (vorhanden: AppDataView) Cache-Größe anzeigen, leeren.
95. ✅ (Diagnostics.swift, Teilen in AppDataView) Diagnose-Paket (maskiert) zum Teilen.
96. ✅ (vorhanden: Demo.swift/DemoExtras.swift) Demo-Modus erweitern (alle Zustände sichtbar).
97. ✅ (vorhanden: SetupGuideView) Erstes Öffnen: Einrichtungsassistent mit Token-Prüfung je Schritt.
98. ✅ (vorhanden: TokenShape) Token-Formular erkennt falsche Formen (vorhanden TokenShape) – zeigt Beispiel.
99. ⏭ (Netlify/Fly/Railway brauchen neue API-Hosts und Prüfregeln; eigener Auftrag) Weitere Anbieter wie Mac: Netlify, Fly, Railway (nur lesen zuerst).
100. ⏭ (braucht eine Mac-Brücke, die es noch nicht gibt) Claude-Sessions-Übersicht (wie „Claude: 38 done“) lesend über Mac-Brücke.

## G. Qualität, Tests, Leistung
101. PhoneStore.swift (65 KB) in Module aufteilen (Loader, Deploy, Cache, Filter). — ✅ Verlauf/Logs in PhoneStoreHistory.swift, Widget/Mitteilungen in PhoneStoreNotes.swift
102. Clients.swift (57 KB) je Anbieter aufteilen. — ✅ ClientVercel/ClientRender/ClientGitHub.swift
103. Tests für jede neue reine Logik in ios/Tests/main.swift. — ✅ laufend: jede neue Logik hat Tests
104. Parallele Abrufe je Anbieter mit TaskGroup und Abbruch.
105. ETag/If-None-Match-Caching wo die APIs es können.
106. Bildcache für Icons mit Größenlimit.
107. Startzeit messen (Signposts), Ziel < 400 ms bis Liste aus Cache. — ✅ StartTimer (Signpost launch-to-list)
108. Speicher bei 200 Projekten prüfen (Demo mit vielen Projekten).
109. Snapshot-Tests aller Hauptansichten (smoke.sh) in hell/dunkel.
110. Lokalisierung: alle Texte in L(en, de), check-strings grün.
111. Barrierefreiheit-Audit (Kontrast 4,5:1, Tap-Ziele 44 pt) für alle neuen Ansichten.
112. Fehlertexte einheitlich über FailureHint.
113. Absturzsichere JSON-Decodierung (unbekannte Felder/Zustände).
114. App-Store-Texte und Screenshots aktualisieren (AppStore/, check-appstore.py).
115. Datenschutz-Manifest bei neuen APIs ergänzen (check-privacy.py). — ✅ geprüft: ios/test.sh (check-privacy) grün, keine neuen Required-Reason-APIs

## H. Neue kreative Funktionen
116. „Ruhemodus-Ampel“: ein Blick, ob heute deployt werden kann (Freeze, Fehler, Kosten). — ✅ Insights: Ampel
117. Deploy-Kalender (wann wurde was live) als Monatsansicht. — ✅ Insights: Monatskalender
118. Streak/Wrapped wie `deploys wrapped` (Jahresrückblick). — ✅ Insights: Rückblick (Serie, Fehlerquote)
119. Team-Übergabe-Notiz (`handover`) erstellen und teilen. — ✅ Übergabe-Notiz teilen
120. Bereitschaft (`oncall`) anzeigen. — ⏭ Bereitschaft liegt nur auf dem Mac
121. Ausfälle der Anbieter (Vercel/Render-Status) als Banner. — ✅ Statusseiten-Links bei Ausfall vorhanden (PhoneHealthCard)
122. „Was ist neu“ nach App-Update. — ✅ Abschnitt „Was ist neu“ in Insights
123. Tipps-Karte (`deploys tips`) rotierend. — ✅ Tipp des Tages in Insights
124. Vergleich zweier Deploys (Commits dazwischen). — ⏭ braucht Vergleichs-API je Anbieter (eigene Aufgabe)
125. Projekt-Gesundheitsnote A–F aus Fehlerquote, Dauer, Alter der Abhängigkeiten. — ✅ Note A–F (HealthGrade) in der Zustandskarte

## Nachträge (Liste/Verbindung)
Alle umgesetzt:
- N1 `is:pinned`, `is:waiting` usw. als Suchbegriffe (ListQuery.swift).
- N2 `is:risky` und `is:migration` aus den Commit-Titeln.
- N3 `is:stale`: wartende Änderung älter als 7 Tage (PendingAge).
- N4 Letzte Suchen als Vorschläge bei leerem Suchfeld, fünf, ohne Duplikate (RecentSearches), löschbar unter „Daten dieser App“.
- N5 Liste als Markdown teilen (ListMarkdown).
- N6 Leerer Suchzustand nennt die Suche und die Syntax (QueryDescription).
- N7 Zusammenfassung der ausgeblendeten Projekte „2 ausgeblendet, das nächste kommt um 18:00“ (Snooze.summary).
- N8 „Stand“ in der Fußzeile färbt sich nach einer Stunde warnend (Freshness).
- N9 Kopfzeile als Überschrift für VoiceOver.
- N10 Alle/aufklappen und zuklappen für Repo-Gruppen.
- N11 Offline-Banner nennt das Alter der Liste.
- N12 Skeleton-Zeilen statt Spinner.
- N13 Diagnose-Text zum Teilen ohne Namen und Schlüssel.
- N14 Cache-Größe in „Daten dieser App“.
- N15 Avatar-Farben mit Kontrast für weiße Buchstaben.
- N16 Domain-Chip bereinigt Schema, „www.“ und Schrägstrich.

(Hier ergänzen die Sessions A+F eigene Funde.)

## Nachträge (Mitteilungen/Widgets/Qualität)
126. Verlauf nach Tagen gruppieren — ✅ NoteInbox.byDay
127. Verlauf nur Fehler zeigen — ✅ Auswahl „Alle / Fehler“
128. Verlauf leeren und alle als gelesen markieren — ✅ Menü in der Ansicht
129. Verlauf behält nur 30 Tage — ✅ NoteInbox.prune
130. Ungelesene Zahl am Verlauf in den Einstellungen — ✅
131. Erinnerung, wenn ein Projekt nach 2 h noch fehlschlägt (einmal je Deploy) — ✅ FailureReminder
132. Aktion „Eine Stunde stumm“ an Fehler-Mitteilungen — ✅ MuteHour
133. Ampel: nachts gelb — ✅ DayLight.night
134. Rückblick: häufigster Wochentag — ✅ Review.busiestWeekday
135. Rückblick: typische Dauer eines Fehlers bis zur Behebung — ✅ Recovery.typical
136. Rückblick: Fehleranteil je Anbieter — ✅ Recovery.rates
137. Übergabe-Notiz nennt die wahrscheinliche Ursache — ✅
138. G113: Tests für unbekannte Felder, falsche Typen und Zeilen ohne ID (Vercel, Render) — ✅
139. G111: Tap-Ziele 44 pt und Kontrastfarben der neuen Ansichten geprüft — ✅ (Color.*Text, minHeight 44)
140. Widget-Konfiguration: nur wartende Projekte — ✅ FilterIntent.onlyWaiting
141. Morgen- und Abendbericht schweigen innerhalb der Ruhezeiten — ✅ SummaryRules
142. Rückblick als Text teilen (nur Zahlen, keine Projektnamen) — ✅ Review.Stats.text

## Nachträge (Detail/Deploy)

Eigene Ideen dieser Session, alle umgesetzt (Logik in `HistoryInsight.swift`, `KeyHealth.swift`, Tests in `ios/Tests/detail.swift`).

N1. ✅ Serie: „3 in Folge ohne Fehler“ im Verlauf.
N2. ✅ Serie: „2 Fehlschläge in Folge“, rot.
N3. ✅ Schnellster und langsamster Build im Verlauf.
N4. ✅ Wochentag mit den meisten Deploys.
N5. ✅ Verlauf durchsuchen (Commit-Titel, SHA, Status).
N6. ✅ Verlauf nach Tagen gegliedert.
N7. ✅ Bauzeit je Verlaufszeile.
N8. ✅ Zurückrollen: „N neuere Deploys bleiben zurück“.
N9. ✅ Zurückrollen auf einen Deploy über 30 Tage: Hinweis auf Datenbank und Schnittstellen.
N10. ✅ Deploy-Frage: Hinweis am Freitagnachmittag und am Wochenende.
N11. ✅ Laufender Build: „noch etwa 2 min“ oder „dauert länger als üblich“.
N12. ✅ Build-Log: Zahl der Fehler- und Warnzeilen.
N13. ✅ Variablen: in den letzten 7 Tagen geänderte Namen hervorgehoben.
N14. ✅ Wartende Commits: wie viele Autoren, die ersten drei genannt.
N15. ✅ Risiko-Hinweis „große Änderung“ (50 Dateien oder 2000 Zeilen).
N16. ✅ Seite „Limits und Schlüssel“ (Alter der Schlüssel, Aufrufe übrig).
N17. ✅ Rückgängig-Fenster und Vibrations-Schalter (Einstellungen).

## Offen für Mac (Brücke)

Die CLI-Seite steht: `deploys phone-feed [--refresh] --json` (lib/x-phone-feed.sh, Tests tests/x/phone-feed.sh, Golden-Dateien `ios/Tests/fixtures/phonefeed-v1.json` und `phonefeed-future.json`). Format `deploy-center-phone-feed`, Version 1; jeder Teil ist optional, unbekannt = null, nie 0. Offen ist die Swift-Seite (braucht Xcode/`swiftc`, lokale iOS-Session):

- [ ] `shared/PhoneFeed.swift` (nur Foundation): `struct PhoneFeed: Codable, Equatable` mit `format`, `version`, `at` und den optionalen Teilen `deploys` (day, total, live, failed, perDay, failedPerDay), `costs` (days, builds, minutes, usd?, complete, priced), `freeze` (configured, closedNow?, reason?, changesAt?, nextReason?, rules[days?, dates?, from, to, reason?, projects?]), `oncall` (name, since?, swap), `budget` (configured, monthlyUsd?, spentUsd?, percent?, over?, lines[kind, name, monthlyUsd, projectedUsd?, percent?, warning], linesTotal, asOf?), `savings` (since?, skipped, usd?, complete, asOf?), `domains` (problems, total, list[host, kind, daysLeft?, state], asOf?), `claude` (running, waiting, done, stopped, open, cloudOpen?, cloudDone?, asOf?), `secrets` (scanned, found, projects[platform, name, id?, found?, files, partial], asOf?). `kind` und `state` als String, nicht als Enum (neue Werte dürfen nicht brechen). `read(data:)` wie `DeploySnapshot.readOutcome`: falsches `format` → nicht unseres, höhere `version`, die nicht dekodiert → „Mac-App ist neuer“.
- [ ] `PhoneLink`: drittes Schlüsselbund-Element `phonefeed` (wie `autopilot`: eigenes Element, `writePhoneFeed`/`readPhoneFeed`, in `remove()` mitlöschen).
- [ ] Mac-App: alle 10 Minuten `deploys phone-feed --refresh --json` im Hintergrund (nur bei eingeschaltetem iPhone-Link, nicht im Demo-Modus), schreiben nur bei Änderung, unverändert spätestens nach einer Stunde (wie `AutopilotPhone.due`).
- [ ] iOS-Tests (`ios/Tests/main.swift`): `phonefeed-v1.json` dekodiert vollständig, `phonefeed-future.json` (Version 2, unbekannte Felder, unbekannte `kind`/`state`) dekodiert ohne Fehler, fehlende Teile sind nil.
- [ ] iOS-Anzeige: A1 Kopfzeile „N Deploys heute (M fehlgeschlagen)“ aus `deploys`; A28 Sparkline aus `perDay`/`failedPerDay`; A29 „Ersparnis seit …“ aus `savings`; A30 „Builds 7 Tage $X“ aus `costs` (bei `complete == false` mit „mind.“); B48/H116 Freeze: Banner „Deploy-Fenster zu: <reason>“ und Warnung in der Deploy-Bestätigung, wenn `closedNow`; zur Deploy-Zeit gilt `closedNow`, bis `changesAt` erreicht ist, danach das Gegenteil (so stimmt die Warnung auch mit einem älteren Feed); offen mit `changesAt` in weniger als 2 h: „Fenster schließt um … (<nextReason>)“; D76/B42 Hinweis bei `domains.problems > 0`; D77 Hinweis bei `budget.over` und je Eintrag in `budget.lines` („atlas: Prognose 142 % der Linie“, `warning` over/near); H120 „Bereitschaft: <name>“ in Insights; F100 Claude-Zahlen in Insights. Überall „Stand“ aus `asOf` bzw. `at` zeigen; älter als zwei Stunden: als veraltet markieren.
- [ ] B49 Secrets-Scan der wartenden Commits: CLI-Teil `secrets` steht (stündlich, je wartendem Projekt Zahl und Dateinamen, nie die Zeile; `found` null = nicht lesbar). iOS: im Projekt-Detail und in der Deploy-Bestätigung „N Zeilen sehen wie ein Geheimnis aus (Datei …)“, Zuordnung über `id` = Provider-Kennung des Projekts; `partial` = „nicht alles geprüft“.

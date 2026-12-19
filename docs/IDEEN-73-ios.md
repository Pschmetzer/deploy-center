# Ideen 73: iPhone/iPad-App, zweite Runde (ios/, widgets/, shared/)

Stand 19.12.2026. Grundlage: ios/App (74 Dateien), widgets/ (14), shared/ (9), [IDEEN-72-ios.md](IDEEN-72-ios.md) (gebaut/übersprungen),
[IDEEN-34-markt.md](IDEEN-34-markt.md). Kein Punkt wiederholt einen aus 72; wo einer auf einem ⏭ aus 72 aufbaut, steht die Nummer dabei.

Regeln wie immer: nichts startet einen Build, Deploy oder Rollback ohne ausdrücklichen Tipp und Face ID; keine echten
Projektnamen; Texte `L("English", "Deutsch")`.

**Markierung:** `Cloud` = ohne Xcode machbar (Doku, Website, App-Store-Texte, CLI, Python-Prüfungen, reine Foundation-Logik
in `shared/`), `Mac` = braucht Xcode, einen Simulator oder ein Gerät. Aufwand S (< 1 h), M (halber Tag), L (mehr).
Status: ✅ gebaut (mit Ort), ⏭ übersprungen (mit Grund), sonst offen.

## Markt-Analyse (Dezember 2026)

Quellen: die Suchtreffer unten. apps.apple.com war aus der Arbeitsumgebung nicht abrufbar; Bewertungen stehen nur, wo ein
Treffer sie nannte. „nicht bestätigt“ heißt: nicht gefunden, nicht: gibt es nicht.

| App | Mobil | Bewertung | Häufige Beschwerden | Neu 2026 |
| --- | --- | --- | --- | --- |
| Vercel | keine Deploy-App; nur v0 (KI-Builder) | v0: zu wenige | – | v0 für iOS ([Blog](https://vercel.com/blog/how-we-built-the-v0-ios-app)) |
| Vercel, Dritt-Apps | Rev (Redeploy, Promote, Rollback, Cancel, Logs, Token nur auf dem Gerät), Vercelios (Live Activity, Widgets) | Rev 4,5 (ein Storefront) | nicht bestätigt | [Rev](https://apps.apple.com/us/app/rev-for-vercel/id6740740427), [Vercelios](https://apps.apple.com/us/app/vercelios/id6468935725) |
| Render | keine offizielle; RenDeploy (Neustart, Logs, Deploy) | 5,0 bei 1 | – | [RenDeploy](https://apps.apple.com/app/id6747311096) |
| Netlify | keine offizielle; Netli.fyi: Live-Logs, Live Activity, Widgets mit Redeploy-Knopf, Push im Abo | 4,5 bei 38 (Pressekit) | nicht bestätigt | [Widgets und Push](https://netli.fyi/blog/netlifyi-widgets-deploy-notifications-pro) |
| GitHub Mobile | PRs, Reviews, Merge, Copilot-Sessions mit Logs | 4,8 bei ~28.000 (US) | Absturz im Benachrichtigungs-Tab, Push nur aufs iPad, Links kapern die App, „Zurück“ führt nicht zurück | Copilot-Tab, „Fix with Copilot“ ([Changelog](https://github.blog/changelog/2026-07-17-github-mobile-fix-pull-request-comments-with-copilot-cloud-agent)) |
| Expo / EAS | Expo Services App: Builds, Updates, Submissions, Logs, Artefakte; iPad-Seitenleiste | nicht bestätigt | – | Widgets und Live Activities angekündigt ([Changelog](https://expo.dev/changelog/expo-services-app)) |
| Codemagic | keine offizielle; Mails, Slack | – | – | [Integrationen](https://codemagic.io/integrations) |
| Bitrise | keine offizielle gefunden | – | – | [Changelog](https://bitrise.io/changelog) |
| Railway | offizielle App seit 19.06.2026: Deploy, Rollback, Live-Logs, Metriken, Push, Agent; Anmeldung per QR | nicht bestätigt | – | [Changelog](https://railway.com/changelog/2026-06-19-railway-mobile-app-for-ios) |
| Fly.io | nur mobiltaugliches Web-Dashboard | – | – | [Changelog](https://fly.io/changelog/dashboard-copy-buttons-mobile.md) |
| Sentry | keine Alarm-App gefunden | – | – | [Blog](https://blog.sentry.io/mobile) |
| Datadog | Widgets (SLO, Incidents, On-Call), Watch-Aktionen | 4,3 bei 289 (US) | SSO-Schleifen, „zeigt nur an“, keine Logs, iPad-Seitenleiste entfernt | [Widgets](https://docs.datadoghq.com/mobile/widgets/) |
| PagerDuty | Incidents, Critical Alerts, On-Call-Widget | nicht bestätigt | Töne wirken nicht, Push fehlt, Swipe löst versehentlich, Wunsch nach Watch | [Einstellungen](https://support.pagerduty.com/docs/mobile-app-settings) |
| Better Stack | Incident als Live Activity, Bestätigen aus der Mitteilung | nicht bestätigt | – | [Changelog](https://betterstack.com/changelog/native-mobile-apps/) |
| incident.io | Critical Alerts, Emergency Bypass (iOS 26) | nicht bestätigt | – | [Doku](https://docs.incident.io/on-call/ios-notifications) |
| Grafana | On-Call, Alarme | nicht bestätigt | Alarmtöne zu leise | [Doku](https://grafana.com/docs/grafana-cloud/platform/mobile-app/irm/) |

**Trends.** Live Activities sind bei Deploy-Apps Standard geworden (Netli.fyi, Vercelios, Better Stack); seit iOS 18 gibt es
Broadcast-Push über Kanäle ([WWDC24](https://developer.apple.com/videos/play/wwdc2024/10069)). Interaktive Widgets mit
Redeploy-Knopf (Netli.fyi) und On-Call-Widgets (Datadog, PagerDuty). Steuerelemente und interaktive Snippets über App
Intents ([WWDC25](https://developer.apple.com/videos/play/wwdc2025/275)). KI-Agenten in der App (Copilot, Railway Agent).
Zustellung und Fokus-Konflikte sind die häufigste Beschwerde; „Token nur auf dem Gerät“ ist ein Verkaufsargument.

**Was daraus folgt.** Deploy Center ist die einzige App, die Vercel, Render und GitHub zusammen zeigt, ohne eigenen Server.
Die Lücken gegenüber dem Markt: Daten, die nur der Mac hat (Zähler, Kosten, Freeze, TLS, Bereitschaft, Claude), eine
Zustellprüfung für Mitteilungen, und Aktionen, die nicht aus Versehen auslösen. Daher Abschnitt A zuerst.

## A. Was der Mac dem iPhone mitgibt (Phone-Feed, baut auf 72: A1, A29, A30, B42, B48, D76, D77, H120, F100)

1. [Cloud·M] ✅ (`lib/x-phone-feed.sh`, #2150; #2146 war eine Parallelfassung und kam ohne eigene Änderung auf main) `deploys phone-feed --json`: ein versioniertes JSON mit allem, was das iPhone bisher nicht hat. Ort: `lib/x-phone-feed.sh`. Nutzen: eine Quelle für die Mac-App.
2. [Cloud·S] ✅ (phone-feed `deploys.total/live/failed`, Tag `deploys.day`) Deploys heute (live, fehlgeschlagen, gesamt) aus dem Journal, lokaler Tag. Ort: phone-feed. Nutzen: 72-A1 „324 Deploys heute“.
3. [Cloud·S] ✅ (phone-feed `deploys.perDay`/`failedPerDay`, 14 Tage) Tageszahlen für eine Sparkline. Ort: phone-feed. Nutzen: 72-A28.
4. [Cloud·S] ✅ (phone-feed `costs` (Build-Minuten und Kosten von 7 Tagen) und `savings` (aus `deploys ledger`, mit `--refresh`)) Ersparnis seit dem Abschalten und Build-Kosten. Ort: phone-feed. Nutzen: 72-A29/A30.
5. [Cloud·S] ✅ (phone-feed `freeze`: closedNow, reason, changesAt, nextReason, rules) Feld `freeze`: aktiv ja/nein, Grund, wann es sich ändert. Ort: phone-feed aus `window.json`. Nutzen: 72-B48.
6. [Cloud·S] ✅ (phone-feed `domains` (aus `deploys domains` und `domains-expiry`, mit `--refresh`)) Domains mit Zertifikats- und Registrierungsablauf (`list[host, kind, daysLeft, state]`). Ort: phone-feed. Nutzen: 72-D76.
7. [Cloud·S] ✅ (phone-feed `oncall`: name, since, swap) Feld `oncall`: wer heute dran ist. Ort: phone-feed aus `x-oncall.sh`. Nutzen: 72-H120.
8. [Cloud·S] ✅ (phone-feed `claude` (aus `deploys desktop-sessions --json`, mit `--refresh`)) Feld `claude`: laufend, wartet, fertig, gestoppt, offen. Ort: phone-feed. Nutzen: 72-F100.
9. [Cloud·S] ✅ (`format`/`version`, Golden-Dateien `ios/Tests/fixtures/phonefeed-v1.json` und `phonefeed-future.json`) Ein älteres iPhone liest, was es kennt; ein neues Feld ist immer optional, ein Bruch erhöht `version`. Ort: phone-feed, Fixtures.
10. [Cloud·S] ✅ (null-Regel, Test in `tests/x/phone-feed.sh`) Unbekannt ist `null`, nie 0 (wie `Today`). Ort: phone-feed. Nutzen: kein falsches „0 Kosten“.
11. [Cloud·S] ✅ (ohne Optionen nur lokal; Netz nur mit `--refresh`) Nur lokale Dateien lesen, keine Anbieter-Abrufe. Ort: phone-feed. Nutzen: schnell genug für jeden Takt der Mac-App.
12. [Cloud·S] ⏭ (kein `--mask`: das iPhone verbirgt Namen selbst, „Projektnamen verbergen“ in den Einstellungen) Namen maskieren. Offen nur für den Demo-Modus der Mac-App: dann keinen Feed senden (siehe IDEEN-72 „Offen für Mac (Brücke)“).
13. [Cloud·S] ✅ (`scripts/check-phone-feed.py`, in `scripts/precheck.sh`) Prüfung, dass das Swift-Modell nur Felder liest, die die CLI sendet; `--unread` nennt, was das Modell noch nicht liest. Ort: `scripts/check-phone-feed.py`. Nutzen: kein stilles Auseinanderlaufen.
14. [Cloud·S] ✅ (`shared/PhoneFeed.swift`, #2162) Swift-Modell `PhoneFeed` (Foundation, alles optional) in `shared/`. Nutzen: Mac und iPhone teilen es.
15. [Mac·M] Mac-App ruft phone-feed alle 10 min und legt es ins Keychain-Item `autopilot` (neues optionales Feld `feed`). Ort: `app/AutopilotSnapshot.swift`, `shared/PhoneLink.swift`. — ✅ app/PhoneFeedPhone.swift, PhoneLink.writeFeed (Item „phonefeed“)
16. [Mac·M] iPhone zeigt Zähler, Kosten, Freeze, TLS, Bereitschaft, Claude in der Kopfzeile und in Insights. Ort: `ios/App/ListExtras.swift`, `InsightsView.swift`. — ✅ FeedCard auf der Liste (ios/App/FeedViews.swift); Insights noch offen
17. [Mac·S] Deploy-Frage warnt im Freeze-Fenster (Text aus `freeze.reason`). Ort: `ios/App/Asks.swift`.
18. [Mac·S] Mitteilung „Zertifikat läuft in 7 Tagen ab“ aus dem Feed, einmal je Domain und Woche. Ort: `PhoneStoreNotes.swift`.
19. [Cloud·S] ✅ (`deploys phone-feed status` nennt `bytes`; Test in `tests/x/phone-feed.sh`: Golden-Feed unter 4000 Bytes) Größenlimit: Feed unter 4 KB (Keychain-Items synchronisieren schlecht, wenn sie groß sind). Ort: phone-feed, Test.
20. [Cloud·S] ✅ (`docs/CLI.md` „phone-feed“, Liste in IDEEN-72 „Offen für Mac (Brücke)“; Beispiel: die Golden-Datei) Doku des Formats mit Beispiel und Versionsregel.

## B. Liste und Übersicht

21. [Mac·S] Kopfzeile „N Deploys heute (M fehlgeschlagen)“ aus dem Feed. Ort: `ListExtras.swift` ListHeadline. — ✅ FeedWords: „N Deploys heute, M fehlgeschlagen“
22. [Mac·S] Sparkline „Deploys pro Tag“ im Kopf aus `deploys.week`. Ort: `ListExtras.swift`. — ✅ Sparkline in der FeedCard
23. [Mac·S] Ersparnis-Zeile „seit … gespart“ aus `cost`. Ort: `ListExtras.swift`. — ✅ FeedWords: Ersparnis-Zeile
24. [Mac·S] Freeze-Banner über der Liste mit Grund und Ende. Ort: `ProjectList.swift`. — ✅ FeedWords: Sperrzeile mit Grund (nur Text, kein eigenes Banner)
25. [Mac·S] Chip „Bereitschaft: <Name>“ (maskiert bei Namen verbergen). Ort: `ListExtras.swift`. — ✅ FeedWords: Bereitschaft, bei verborgenen Namen weggelassen
26. [Cloud·S] ⏭ (das iPhone kennt den Freeze nur für alle Projekte (`freeze.closedNow`); `rules[].projects` aus dem Feed liest es noch nicht, ein Filter zeigte alle oder keins) Suchbegriff `is:frozen` in der Syntax (Logik). Ort: `ios/App/ListQuery.swift`. Nutzen: wie Mac.
27. [Mac·M] Swipe-Aktionen abschaltbar (Lehre aus PagerDuty: versehentliches Auslösen). Ort: `ProjectRow.swift`, Einstellung.
28. [Mac·S] Langer Druck auf die Kopfzeile kopiert die Zusammenfassung als Text. Ort: `ListExtras.swift`.
29. [Mac·M] „Seit dem letzten Öffnen neu“-Trenner in der Liste. Ort: `ProjectList.swift`, `ListMore.swift`.
30. [Cloud·S] Logik „neu seit“: Vergleich zweier Listen-Schnappschüsse (rein). Ort: `ios/App/ListMore.swift`.
31. [Mac·S] Leerer Zustand „Alles live“ mit Zeit seit dem letzten Fehler. Ort: `ProjectList.swift`.
32. [Mac·M] Filter „nur Produktion mit Domain“. Ort: `ListQuery.swift`, Chips.
33. [Mac·S] Zeile zeigt „autofix arbeitet“ (Feld `autofix` gibt es im Snapshot schon). Ort: `ProjectRow.swift`.
34. [Mac·S] Zeile zeigt Risiko-Punkt aus `autopilot.risks`. Ort: `ProjectRow.swift`.
35. [Mac·M] Projekt-Notiz als Symbol in der Zeile, wenn eine offen ist. Ort: `ProjectRow.swift`, `Notes`.
36. [Mac·S] Pull-to-refresh nennt, welcher Anbieter langsam war. Ort: `ProjectList.swift`.
37. [Cloud·S] Reihenfolge „Fehler, dann Freeze, dann wartend“ als reine Sortierregel mit Test. Ort: `ListTools.swift`.
38. [Mac·M] Schnellfilter per Wischen über die Chips. Ort: `ListExtras.swift`.
39. [Mac·S] VoiceOver-Ansage, wenn ein Fehler neu dazukommt (`AccessibilityNotification.Announcement`). Ort: `PhoneStore.swift`.
40. [Mac·S] Liste merkt Scroll-Position beim Wechsel ins Detail und zurück (iPhone). Ort: `ProjectList.swift`.

## C. Projekt-Detail

41. [Mac·S] TLS-Ablauf der Domain im Detail aus dem Feed (72-B42 ⏭ jetzt über den Mac). Ort: `ProjectDetail.swift`.
42. [Mac·S] Freeze-Hinweis im Detail über dem Deploy-Knopf. Ort: `ProjectDetail.swift`.
43. [Mac·M] Incident-Zeitachse: Deploy → Fehler → Rollback → grün. Ort: `DeployTimeline.swift`.
44. [Cloud·S] Logik dafür: Zeitachse aus Verlaufseinträgen (rein, testbar). Ort: `ios/App/DeployTimeline.swift`.
45. [Mac·S] Badge „schon zurückgerollt“ an einem fehlgeschlagenen Deploy. Ort: `DeployHistory.swift`.
46. [Mac·M] Commits zwischen live und dem gewählten Verlaufseintrag (GitHub compare, nur lesen). Ort: `ClientGitHub.swift`. Nutzen: 72-H124.
47. [Mac·S] „Zuletzt grün“ mit Zeit und Commit oben im Verlauf. Ort: `DeployHistory.swift`. — ✅ „Zuletzt grün“ im Verlauf (HistoryTrend.lastGreen)
48. [Mac·S] Build-Log: Zeilen falten (Abhängigkeiten installieren). Ort: `DeployHistory.swift` BuildLogView.
49. [Cloud·S] ✅ (`LogSections` in `ios/App/HistoryInsight.swift`, Tests in `ios/Tests/main.swift`; das Falten (48) folgt auf dem Mac) Logik: Log-Abschnitte erkennen (install, build, deploy) aus Zeilenmustern. Ort: `ios/App/HistoryInsight.swift`.
50. [Mac·S] Fehlerzeile hervorheben mit Erklärung aus `FailureHint`. Ort: `DeployHistory.swift`.
51. [Mac·M] Kosten dieses Projekts im Monat (aus dem Feed, wenn der Mac es kennt). Ort: `ProjectDetail.swift`.
52. [Mac·S] Domain-Liste mit DNS-Status aus dem Feed (Mac prüft, iPhone zeigt). Ort: `ProjectDetail.swift`.
53. [Mac·S] Bauzeit-Trend der letzten 15 Deploys als Mini-Diagramm. Ort: `HistoryInsight.swift`, `DeployHistory.swift`. — ✅ Bauzeit-Richtung schneller/langsamer im Verlauf (HistoryTrend); kein Mini-Diagramm
54. [Mac·S] „Wer hat zuletzt deployt“ (Ersteller des Deploys, wenn der Anbieter ihn nennt). Ort: `ClientVercel.swift`.
55. [Mac·M] PR-Vorschau öffnet die Vorschau-URL im In-App-Browser (SFSafariViewController, keine Cookies der App). Ort: `PreviewListView`.
56. [Mac·S] Teilen des Status-Bilds mit Dunkel-Variante. Ort: `StatusCard.swift`.
57. [Mac·S] Detail zeigt „im Freeze-Fenster deployt“ an Verlaufseinträgen. Ort: `DeployHistory.swift`.
58. [Cloud·S] ✅ (`PhoneFeed.closed(at:)` in `shared/PhoneFeed.swift`: bekannt bis zur nächsten Änderung des Fensters, sonst nil; Tests in `ios/Tests/main.swift`) Logik: liegt ein Zeitpunkt in einem Freeze-Fenster (aus Feed-Daten). Ort: `shared/DeploySnapshotPhoneFeed.swift`.
59. [Mac·S] Detail-Kopf zeigt die Gesundheitsnote mit Erklärung beim Tippen. Ort: `HealthViews.swift`.
60. [Mac·S] Notiz-Vorlage „Post-Mortem“ nach einem Rollback. Ort: `NoteSection`.

## D. Deploy-Ablauf und Sicherheit

61. [Mac·S] Deploy-Frage nennt Freeze und Bereitschaft („Bereitschaft heute: A“). Ort: `Asks.swift`.
62. [Mac·M] Deploy nur, wenn der Mac es erlaubt (Feed-Feld `deployAllowed`, z. B. Beobachter-Modus). Ort: `PhoneStore.deploy`.
63. [Cloud·S] ✅ (`pf_readonly` in `lib/x-phone-feed.sh`: `readonly: {on, by}`; `PhoneFeed.ReadOnly`; das Sperren auf dem iPhone ist 62 (Mac)) Feed-Feld `readonly` (Mac im Beobachter-Modus). Ort: phone-feed.
64. [Mac·S] Face ID mit `LAContext.localizedFallbackTitle` leer bei „Nur Biometrie“. Ort: `PhoneStore.authenticate`.
65. [Mac·S] `LAContext.evaluatedPolicyDomainState` merken: neue Gesichter/Finger → Schlüssel erneut bestätigen. Ort: `PhoneStore.swift`, `Keychain.swift`.
66. [Mac·M] Schlüssel mit `SecAccessControl(.biometryCurrentSet)` als Option „Schlüssel nur mit Face ID“. Ort: `Keychain.swift`.
67. [Mac·S] Rollback-Frage zeigt „im Freeze-Fenster“ deutlich rot. Ort: `Asks.swift`.
68. [Mac·S] Abbrechen-Frage nennt die bisherige Bauzeit. Ort: `Asks.swift`.
69. [Mac·M] Protokoll „vom iPhone gestartet“ in den Mac-Journal (über Deploy-Metadaten, kein Server). Ort: `ClientVercel.deployBody` (meta-Feld).
70. [Cloud·S] ⏭ (braucht erst 69: das iPhone schreibt noch kein `source` in die Deploy-Metadaten) CLI zeigt in `deploys journal` Deploys mit `source: iphone` (meta). Ort: `lib/x-journal-tail.sh`.
71. [Mac·S] Gesperrte Aktion bei laufendem Anruf (Kein Deploy während CallKit aktiv). Ort: `PhoneStore.swift`.
72. [Mac·S] Doppel-Bestätigung bei mehr als 5 Projekten auf einmal. Ort: `deployMany`. — ✅ BatchGuard: zweite Face-ID-Frage über 5 Projekte (PhoneStore.deployMany)
73. [Mac·S] Rückgängig-Fenster zeigt Countdown in der Dynamic Island. Ort: `UndoWait.swift`, `LiveDeploy.swift`.
74. [Mac·S] Fehlertext bei 403 nennt den fehlenden Scope des Schlüssels. Ort: `Clients.swift`. — ⏭ teilweise: ScopeHint (Guards.swift) fertig, APIError kennt den Anbieter nicht; offen
75. [Cloud·S] ✅ (`docs/IPHONE.md` „What each key is used for“) Tabelle der nötigen Rechte je Aktion in der Doku. Ort: `docs/IPHONE.md`.
76. [Mac·S] Biometrie-Sperre nach drei Fehlversuchen für 1 min in der App. Ort: `PhoneStore.authenticate`. — ✅ AuthLockout (ios/App/Guards.swift, PhoneStore.authenticate)
77. [Mac·S] Hinweis, wenn das Gerät keinen Code hat (vor dem ersten Deploy, nicht erst beim Tipp). Ort: `SetupGuideView.swift`.
78. [Mac·M] Promote einer fertigen Vercel-Vorschau zu Produktion (Face ID). Ort: `ClientVercel.swift`.
79. [Mac·S] „Erneut deployen“ für den letzten fehlgeschlagenen Commit (Face ID). Ort: `ProjectDetail.swift`.
80. [Cloud·S] Sicherheitsregel: jede neue schreibende Client-Methode steht in der Liste von `check-security.py`. Ort: `ios/Tests/check-security.py`. ✅ (Regel 1 und 2)

## E. Mitteilungen

81. [Mac·M] Zustell-Selbsttest „Test-Mitteilung senden“ mit Diagnose (Erlaubnis, Fokus, Zusammenfassung). Ort: `SettingsView.swift`, `Notes.swift`.
82. [Cloud·S] Logik: Diagnose aus `UNNotificationSettings`-Werten als reine Funktion (Aufzählung als Text). Ort: `ios/App/NoteRules.swift`.
83. [Mac·S] Hinweis, wenn Mitteilungen in der geplanten Zusammenfassung landen (`scheduledDeliverySetting`). Ort: `Notes.swift`.
84. [Mac·S] Freeze-Beginn und -Ende als passive Mitteilung. Ort: `PhoneStoreNotes.swift`.
85. [Mac·S] TLS-Ablauf in 14/7/1 Tagen. Ort: `PhoneStoreNotes.swift` (Feed).
86. [Mac·S] Kosten über Budget (aus dem Feed). Ort: `PhoneStoreNotes.swift`. Nutzen: 72-D77.
87. [Mac·S] Claude-Session wartet seit 30 min auf dich (aus dem Feed). Ort: `PhoneStoreNotes.swift`.
88. [Mac·S] Mitteilungs-Aktion „Gesehen“ (setzt gelesen in der Inbox, ohne App zu öffnen). Ort: `Notes.swift` Kategorien.
89. [Mac·S] Eigene Töne je Art (Fehler/Info), wählbar. Ort: `Notes.swift`. Lehre aus Grafana.
90. [Cloud·S] Regel: Fehler einer Produktions-Domain → `.timeSensitive`, nur wenn die Berechtigung da ist (Logik). Ort: `ios/App/NotePlan.swift`. Nutzen: 72-D73 vorbereitet.
91. [Mac·S] Mitteilung nennt bei „Namen verbergen“ nur die Zahl („2 Projekte fehlgeschlagen“). Ort: `Notes.swift`.
92. [Mac·S] Inbox-Eintrag öffnet das Projekt direkt. Ort: `NoteInboxView.swift`.
93. [Mac·S] Inbox durchsuchen. Ort: `NoteInboxView.swift`. — ✅ Suche im Mitteilungsverlauf (NoteInboxView)
94. [Cloud·S] ✅ (schon da: `NoteInbox.searched`, Test in `ios/Tests/main.swift` „inbox: search“) Inbox-Suche als reine Funktion mit Test. Ort: `ios/App/NoteExtras.swift`.
95. [Mac·S] Abendbericht nennt Kosten des Tages (Feed). Ort: `MorningSummaryNote.swift`.
96. [Mac·S] Morgenbericht nennt Bereitschaft und Freeze des Tages. Ort: `MorningSummaryNote.swift`.
97. [Cloud·S] ✅ (`MorningSummary.text(…, closed:)`: „Deploys gesperrt“, wenn etwas wartet; Bereitschaft bleibt draußen, weil ein Name keine Rolle ist. Anschluss in `MorningSummaryNote` (Mac)) Morgenbericht-Text mit Bereitschaft/Freeze (rein, Zahlen und Rollen, keine Projektnamen). Ort: `ios/App/NoteRules.swift`.
98. [Mac·S] Stumm für die Dauer eines Fokus „Schlafen“ automatisch. Ort: `FocusFilter.swift`.
99. [Mac·S] Gruppierung „Zusammenfassung“: drei Fehler in 5 min → eine Mitteilung. Ort: `NotePlan.swift`.
100. [Cloud·S] Logik für die Bündelung (Fenster, Zähler). Ort: `ios/App/NotePlan.swift`.

## F. Live Activities und Dynamic Island

101. [Mac·M] Live Activity per Push starten, wenn der Mac einen Deploy beginnt (push-to-start). ⏭ braucht APNs und einen Server; Deploy Center hat keinen.
102. [Mac·S] Phase als Fortschrittsring (Warteschlange, Build, Deploy) in der kompakten Ansicht. Ort: `widgets/LiveActivityWidget.swift`.
103. [Mac·S] Restzeit aus `HistoryInsight.remaining` in der Live Activity. Ort: `LiveDeploy.swift`.
104. [Mac·S] Ende-Zustand „live“ bleibt 15 min, „fehlgeschlagen“ 1 h mit Knopf „Log“. Ort: `LiveDeploy.swift`.
105. [Mac·S] Rollback-Activity in Orange statt Blau. Ort: `LiveActivityWidget.swift`.
106. [Mac·S] Live Activity zeigt die Zahl der Commits, die live gehen. Ort: `DeployActivity.swift`.
107. [Mac·S] ✅ (schon da: `LiveDeploy.content` setzt `staleDate` 90 s nach jeder Aktualisierung, `DeployActivity.staleAfter`) Stale-Date setzen, damit eine hängende Activity nicht ewig läuft. Ort: `LiveDeploy.swift`.
108. [Cloud·S] ⏭ (absichtlich nicht: das Stale-Date heißt „die App verfolgt nicht mehr“ und kommt 90 s nach der letzten Aktualisierung; aus der Bauzeit × 3 bliebe eine nicht mehr verfolgte Activity länger frisch) Logik: Stale-Date aus üblicher Bauzeit × 3 (rein). Ort: `ios/App/HistoryInsight.swift`.
109. [Mac·M] Incident-Activity: ein Fehler in Produktion bleibt als Activity, bis er grün ist (wie Better Stack). Ort: `LiveDeploy.swift`.
110. [Mac·S] Smart-Stack-Relevanz der Activity bei Fehler höher. Ort: `LiveDeploy.swift`.
111. [Mac·S] Activity auf dem iPad und Mac (iOS-App auf Apple-Silicon-Mac). Ort: Prüfung im Simulator.
112. [Mac·S] Activity zeigt bei „Namen verbergen“ keinen Domain-Link (gibt es) und keinen Commit-Titel. Ort: `LiveDeploy.swift`.
113. [Mac·S] Knopf „Folgen beenden“ in der Activity. Ort: `ios/Common`.
114. [Mac·S] ✅ (schon da: `LiveDeploy.batchWords`, „3 von 7 live“) Gebündelte Activity zeigt „3 von 5 live“. Ort: `PhoneStore` Batch.
115. [Cloud·S] ✅ (`ActivityWords.batch` in `ios/App/NoteRules.swift`, Test in `ios/Tests/main.swift`) Text „3 von 5 live“ als reine Funktion mit Test. Ort: `shared/Words.swift`.

## G. Widgets, Steuerelemente, StandBy

116. [Mac·S] Widget „Heute“ auf dem iPhone mit Zählern aus dem Feed. Ort: `widgets/TodayWidget.swift`.
117. [Mac·S] Sperrbildschirm-Widget „Freeze bis 18:00“. Ort: `widgets/ProblemWidgets.swift`.
118. [Mac·S] Sperrbildschirm-Widget „TLS: 6 Tage“. Ort: neues Widget.
119. [Mac·S] Widget „Bereitschaft“ (wer, bis wann). Ort: neues Widget, Lehre aus PagerDuty/Datadog.
120. [Mac·S] Widget „Ersparnis diesen Monat“. Ort: `widgets/SystemViews.swift`.
121. [Mac·M] Widget „Claude-Sessions“ für das iPhone aus dem Feed (gibt es auf dem Mac). Ort: `widgets/ClaudeStateWidget.swift`.
122. [Mac·S] Steuerelement „Was ist fehlgeschlagen?“ öffnet den ersten Fehler. Ort: `widgets/MoreControls.swift`.
123. [Mac·S] Steuerelement „Freeze-Status“ (nur Anzeige). Ort: `widgets/MoreControls.swift`.
124. [Mac·S] StandBy: große Ampel mit Nachtmodus (rot getönt). Ort: `widgets/SystemViews.swift`.
125. [Mac·S] Widget-Fehlerzustand nennt den Grund (`ReadProblem`) in einem Wort. Ort: `widgets/WidgetCommon.swift`.
126. [Mac·S] Widget zeigt „Stand vor X min“ ausgegraut ab 30 min. Ort: `WidgetCommon.swift`.
127. [Cloud·S] Logik: wann eine Zahl als veraltet gilt, je Widget-Art (rein). Ort: `shared/WidgetRefresh.swift`.
128. [Mac·S] Widget-Konfiguration „nur Projekte mit Domain“. Ort: `widgets/FilteredWidget.swift`.
129. [Mac·S] Interaktiver Knopf „Als gelesen“ im Fehler-Widget. Ort: `widgets/ProblemWidgets.swift`.
130. [Mac·S] Accessory-Rectangular mit Sparkline der Woche. Ort: `widgets/BacklogWidget.swift`.
131. [Mac·S] Widget-Vorschau in der Galerie mit Demo-Daten aus `DeploySnapshotSample`. Ort: `shared/DeploySnapshotSample.swift`.
132. [Cloud·S] Beispiel-Snapshot um Feed-Felder ergänzen (Galerie, Tests). Ort: `shared/DeploySnapshotSample.swift`.
133. [Mac·S] Tönung (tinted Home Screen, iOS 18) für alle Widgets prüfen: `widgetAccentable`. Ort: widgets/.
134. [Mac·S] Steuerelement-Symbol je Zustand (grün/rot). Ort: `widgets/WidgetControls.swift`.
135. [Mac·S] Widget-Links öffnen die richtige Spalte auf dem iPad. Ort: `Views.swift`.

## H. Siri, Kurzbefehle, Apple Intelligence, Spotlight

136. [Mac·S] Intent „Ist heute Freeze?“ (liest den Feed). Ort: `SiriExtras.swift`.
137. [Mac·S] Intent „Wer hat Bereitschaft?“. Ort: `SiriExtras.swift`.
138. [Mac·S] Intent „Wie viele Deploys heute?“. Ort: `Intents.swift`.
139. [Mac·S] Intent „Was kostet es diesen Monat?“. Ort: `Intents.swift`.
140. [Mac·M] Interaktives Snippet (iOS 26 `SnippetIntent`) für „Was ist fehlgeschlagen?“ mit Knopf „Log öffnen“. Ort: `Intents.swift`.
141. [Mac·M] App-Entity `ProjectEntity` mit `IndexedEntity` für Spotlight und Apple Intelligence. Ort: `Intents.swift`.
142. [Mac·S] Kurzbefehl-Ausgabe als strukturierte Werte (Anzahl, Namen) für Automationen. Ort: `Intents.swift`.
143. [Mac·S] Kurzbefehl-Automation „wenn ich ins Büro komme: Was wartet?“ als Vorlage in der Doku. Ort: `docs/IPHONE.md` (Text Cloud).
144. [Cloud·S] ✅ (`docs/IPHONE.md` „Shortcut ideas“ 1–5) Doku: Kurzbefehl-Rezepte (Morgenroutine, Fokus, NFC-Tag). Ort: `docs/IPHONE.md`.
145. [Mac·S] Siri-Antworten mit maskierten Namen bei „Namen verbergen“. Ort: `Spoken.swift`.
146. [Cloud·S] ✅ (`Spoken.feedNotes`, Tests in `ios/Tests/main.swift`; Siri sagt es, sobald `WaitingIntent` es anhängt (Mac)) Gesprochene Sätze für Freeze/Bereitschaft/Zähler (rein, beide Sprachen). Ort: `ios/App/Spoken.swift`.
147. [Mac·S] Neue App-Shortcut-Phrasen in `AppShortcuts.xcstrings` + `check-shortcuts.py`. Ort: `ios/App/AppShortcuts.xcstrings`.
148. [Mac·M] Visual Intelligence: Screenshot eines Build-Logs → passende Erklärung (App Intent). ⏭ noch keine stabile API für Drittanbieter-Text.
149. [Mac·S] Spotlight: Projekte mit Status im Untertitel. Ort: `Spotlight.index`.
150. [Mac·S] Fokus-Filter „nur Produktion“. Ort: `FocusFilter.swift`.

## I. Watch und andere Geräte

151. [Mac·L] watchOS-Ziel mit Komplikation „Fehler“ aus der App Group. ⏭ wie 72-E88: neues Ziel mit Signierung.
152. [Mac·M] Smart-Stack-Widget auf der Watch über das iPhone-Widget (watchOS 11 relevante Widgets). Ort: widgets/.
153. [Mac·S] Mitteilungs-Aktionen funktionieren auf der Watch (Kategorien ohne Foreground für „Gesehen“). Ort: `Notes.swift`.
154. [Mac·M] iOS-App auf Apple-Silicon-Macs freigeben oder bewusst sperren. Ort: Projekt-Einstellungen.
155. [Mac·M] visionOS-Kompatibilität (iPad-App im Fenster) prüfen. Ort: Projekt-Einstellungen.
156. [Cloud·S] ✅ (`docs/FAQ*.md` „Gibt es eine Apple-Watch-App?“) Doku: welche Geräte unterstützt werden und warum keine Watch-App. Ort: `docs/IPHONE.md`, FAQ.
157. [Mac·S] CarPlay: bewusst keine Funktion (Doku). Ort: `docs/IPHONE.md`.
158. [Mac·S] Handoff vom iPhone zum iPad mit Scroll-Position. Ort: `Views.swift`.

## J. iPad

159. [Mac·M] Seitenleiste bleibt (Lehre aus Datadog: entfernte Seitenleiste ist eine Hauptbeschwerde). Ort: `Views.swift`.
160. [Mac·M] Drei Spalten: Liste / Detail / Log. Ort: `Views.swift`. Nutzen: 72-A21.
161. [Mac·S] Tastaturkürzel ⌘L Log, ⌘⇧D Deploy-Frage (Face ID bleibt). Ort: `Shortcuts.swift`.
162. [Mac·S] Zeiger-Hover zeigt die Commit-Nachricht. Ort: `ProjectRow.swift`.
163. [Mac·S] Drag & Drop eines Projekts in Notizen (Text, maskiert). Ort: `ProjectRow.swift`.
164. [Mac·M] Wandanzeige (Vollbild) wie Mac (IDEEN-34 #17) für ein iPad an der Wand. Ort: neue Ansicht.
165. [Mac·S] Stage Manager: Mindestgröße der Fenster. Ort: `AdaptiveLayout.swift`.
166. [Cloud·S] Logik der Spaltenwahl nach Breite (rein, mit Test). Ort: `ios/App/AdaptiveLayout.swift`.
167. [Mac·S] Externe Tastatur: Pfeile wählen die Zeile. Ort: `ProjectList.swift`.
168. [Mac·S] Apple Pencil: nichts (bewusst), Doku. Ort: `docs/IPHONE.md`.

## K. Datenschutz und Sicherheit (aus dem Review unten)

169. [Cloud·S] Statische Prüfung `ios/Tests/check-security.py` mit zehn Regeln. ✅ `ios/Tests/check-security.py`, in `tests/ios-rule-tests.sh` und `ios/test.sh`
170. [Cloud·S] Mutationstests, die zeigen, dass jede Regel anschlägt. ✅ `ios/Tests/check-security-mutants.py`
171. [Cloud·S] Regel: ändernde Anfragen nur in den Clients. ✅ Regel 1
172. [Cloud·S] Regel: Face ID vor jeder ändernden Client-Methode, auch bei `authenticated: true`. ✅ Regel 2
173. [Cloud·S] Regel: Deep Links starten nichts. ✅ Regel 3
174. [Cloud·S] Regel: Deploy/Rollback/Abbrechen-Intents öffnen die App und brauchen das entsperrte Gerät. ✅ Regel 4
175. [Cloud·S] Regel: Schlüssel nur `…ThisDeviceOnly`. ✅ Regel 5
176. [Cloud·S] Regel: Sperrbildschirm ohne Namen bei „Beim Öffnen entsperren“; Berichte nur Zahlen. ✅ Regel 6
177. [Cloud·S] Regel: Widgets markieren Namen `.privacySensitive()`. ✅ Regel 7
178. [Cloud·S] Regel: kein `print`/`NSLog`, kein Schlüssel im `Logger`. ✅ Regel 8
179. [Cloud·S] Regel: Log nur maskiert teilen, Kopie nur lokal und befristet; Diagnose liest keine Schlüssel. ✅ Regel 9
180. [Cloud·S] Regel: keine ATS-Ausnahmen, Face-ID-Text gesetzt, nur bekannte Entitlements. ✅ Regel 10
181. [Cloud·S] `check-ios-pure.py`: reine `extension PhoneStore`-Dateien ausnehmen (sie brauchen UIKit). ✅ `scripts/check-ios-pure.py` (machte `tests/ios-rule-tests.sh` auf main rot)
182. [Mac·S] Steuerelement-Titel „Projekt wählen“ zeigt einen Namen auf dem Sperrbildschirm; Option „Namen verbergen“ auch dort beachten. Ort: `widgets/MoreControls.swift`.
183. [Mac·S] Kopierte Live-SHA und Commit-SHA ebenfalls `.localOnly` (heute Universal Clipboard). Ort: `ProjectList.swift:315`, `DeployHistory.swift:309`.
184. [Cloud·S] Regel dafür ergänzen, sobald 183 gebaut ist (Mutant vorbereiten). Ort: `check-security.py`.
185. [Mac·S] `ShareLink` der Projektliste als Markdown bei „Namen verbergen“ ausblenden (wie der Domain-Link). Ort: `ProjectList.swift:225`.
186. [Mac·S] App-Umschalter-Abdeckung auch ohne „Beim Öffnen entsperren“ optional. Ort: `Overlays.swift`.
187. [Mac·S] Bildschirmaufnahme erkennen (`UIScreen.isCaptured`) und Log-Ansicht verdecken. Ort: `DeployHistory.swift`.
188. [Mac·S] QR-Scan: `once`-Kennung merken und doppelte Codes ablehnen (Feld gibt es). Ort: `ConnectMac.swift`.
189. [Cloud·S] ✅ (`ios/Tests/check-qr-rules.py`, in `tests/ios-rule-tests.sh`) Test der QR-Regeln (Alter, Zukunft, Version) als Python-Spiegel der Swift-Regeln. Ort: `ios/Tests/`.
190. [Mac·S] Datenschutz-Manifest: Begründung für `UserDefaults` mit App-Group (1C8F.1) prüfen. Ort: `PrivacyInfo.xcprivacy`.

## L. Qualität und Prüfungen

191. [Cloud·S] ✅ (`tests/x/phone-feed.sh`) `tests/phone-feed.sh`: Fixture-Tests für `deploys phone-feed` (Felder, null statt 0, Größe, Maske). Ort: tests/.
192. [Cloud·S] ✅ (`scripts/check-phone-feed.py`) `scripts/check-phone-feed.py`: Swift-Modell ↔ JSON-Schema ↔ CLI-Ausgabe. Ort: scripts/.
193. [Cloud·S] ✅ (`ios/Tests/fixtures/phone-feed-v1.json`) Fixture `ios/Tests/fixtures/phone-feed-v1.json` für die Swift-Tests auf dem Mac. Ort: ios/Tests/fixtures.
194. [Mac·S] Swift-Test: ein Feed mit unbekannten Feldern und `version: 9` decodiert. Ort: `ios/Tests/main.swift`.
195. [Cloud·S] ✅ (über `tests/ios-rule-tests.sh` (in `ci-local.sh` als geänderte Suite)) `check-security.py` in `scripts/ci-local.sh` aufnehmen (über ios-rule-tests). Ort: ci-local.
196. [Mac·M] Leistung: Liste mit 500 Projekten unter 16 ms je Bild (Instruments). Ort: Demo.
197. [Mac·S] Snapshot-Tests der neuen Feed-Ansichten (smoke.sh). Ort: `ios/smoke.sh`.
198. [Cloud·S] ✅ (`scripts/check-appstore.py` BUILT) `check-appstore.py`: Feed-Funktionen in den Store-Texten nur nennen, wenn gebaut (Liste der Begriffe). Ort: scripts.
199. [Mac·S] Absturz-Schutz: Feed-Decodierung im Widget mit Zeitlimit. Ort: widgets.
200. [Cloud·S] ✅ (`ios/README*.md` (#2142)) Doku-Abschnitt „Sicherheitsregeln des iPhone-Codes“ für Beitragende. Ort: `ios/README.md` (+ .de).

## M. Doku, Website, App Store

201. [Cloud·S] ✅ (`ios/README*.md` (#2142)) `ios/README.md`/`.de.md`: neue Prüfungen und wie man sie lokal laufen lässt. Ort: ios/README*.
202. [Cloud·S] ✅ (`docs/WIDGETS-IOS*.md`) `docs/WIDGETS-IOS.md`/`.de.md`: Abschnitt „Der Phone-Feed“ (Format, Version, null-Regel, Größe). Ort: docs.
203. [Cloud·S] ✅ (`docs/IPHONE*.md` „Was der Mac beisteuert“) `docs/IPHONE.md`/`.de.md`: Abschnitt „Was der Mac mitgibt“. Ort: docs.
204. [Cloud·S] ✅ (`docs/CLI*.md`) `docs/CLI.md`/`.de.md`: `deploys phone-feed`. Ort: docs.
205. [Cloud·S] ✅ (Leitfaden EN/DE, Abschnitt 6) Website-Leitfaden „Deploy from iPhone“: Abschnitt Sicherheit (Face ID, Sperrbildschirm, keine Server). Ort: `site/guides/`.
206. [Cloud·S] ✅ (`ios/AppStore/en.md`, `de.md`) App-Store-Text: Satz zu Freeze, TLS, Bereitschaft vom Mac (erst wenn die iOS-Seite gebaut ist). Ort: `ios/AppStore/en.md`, `de.md`.
207. [Cloud·S] ✅ (`ios/AppStore/*.md`; dabei korrigiert: die Live-Aktivität nennt mit „Beim Öffnen entsperren“ kein Projekt) App-Store-Text: „Keys stay on this device, Face ID before every change“ deutlicher. Ort: `ios/AppStore/*.md`.
208. [Cloud·S] Vergleichsseite iPhone-Apps (Rev, Vercelios, Netli.fyi, RenDeploy) sachlich, ohne fremde Marken als eigene. Ort: `site/compare/`.
209. [Cloud·S] ✅ (`docs/FAQ*.md`) FAQ: „Warum keine Push-Live-Activity?“ (kein Server). Ort: `docs/FAQ.md`.
210. [Cloud·S] ✅ (`docs/FAQ*.md`) FAQ: „Was sieht man auf dem Sperrbildschirm?“. Ort: `docs/FAQ.md`.
211. [Cloud·S] ✅ (`SECURITY.md` „On the iPhone itself“) `SECURITY.md`: Abschnitt iPhone-App (Schlüssel, Face ID, Mitteilungen). Ort: SECURITY*.md.
212. [Cloud·S] ✅ (`site/privacy.html`, `site/datenschutz.html` (Sperrbildschirm genauer; Feed folgt mit der Mac-Seite)) Datenschutzseite: Phone-Feed bleibt in iCloud Keychain, kein Server. Ort: `site/privacy.html`, `site/datenschutz.html`.
213. [Cloud·S] ✅ (schon da: `site/llms.txt` verlinkt /docs/iphone/ und den iPhone-Guide) `llms.txt`: iPhone-Seite verlinken. Ort: `site/llms.txt`.
214. [Cloud·S] ✅ (`docs/GLOSSARY*.md`: „Beim Öffnen entsperren“, „Nur Face ID oder Touch ID“) Glossar: Freeze-Fenster, Phone-Feed, Bereitschaft. Ort: `docs/GLOSSARY*.md`.

## N. Barrierefreiheit und Sprache

215. [Mac·S] Feed-Zahlen mit `accessibilityLabel` als ganzer Satz. Ort: `ListExtras.swift`.
216. [Cloud·S] ✅ (schon da: `ios/App/FeedWords.swift`, Plural, fehlender Teil gibt keine Zeile; Tests in `ios/Tests/main.swift`) Texte für Feed-Werte in beiden Sprachen als reine Funktionen (Plural, null = „unbekannt“). Ort: `shared/DeploySnapshotPhoneFeed.swift`.
217. [Mac·S] Kontrast des Freeze-Banners 4,5:1 (Contrast.swift). Ort: `Contrast.swift`.
218. [Mac·S] Reduzierte Bewegung: keine Sparkline-Animation. Ort: `ListExtras.swift`.
219. [Mac·S] Sprachsteuerung: Namen der Knöpfe eindeutig („Deploy Projekt A“). Ort: `ProjectRow.swift`.
220. [Cloud·S] ✅ (schon abgedeckt: `shared/` steht in der Standardliste, `w(`/`L(` werden geprüft; `shared/` hat keine eigenen Textpaare) `check-strings.py` deckt `shared/` mit `text(en, de)`-Paaren ab (prüfen, ergänzen). Ort: scripts.

## Sicherheits- und Datenschutz-Review des iOS-Codes (19.12.2026)

Gelesen: `Keychain.swift`, `LogMask.swift`, `Notes.swift`, `MorningSummaryNote.swift`, `LiveDeploy.swift`, `Views.swift` (Deep Links),
`PhoneStore.swift` (authenticate, deploy, cancelBuild, rollback, serviceAction, setAutoDeploy), `Intents.swift`, `SiriExtras.swift`,
`ios/Common/CancelBuildIntent.swift`, `DeployHistory.swift`, `Diagnostics.swift`, `ConnectMac.swift`, `shared/PhoneLink.swift`,
`widgets/*`, `PrivacyInfo.xcprivacy`, `Info.plist`, Entitlements.

| Bereich | Befund | Bewertung |
| --- | --- | --- |
| Keychain | Schlüssel `AfterFirstUnlockThisDeviceOnly`, „Strenger Schutz“ `WhenUnlockedThisDeviceOnly`; eigene Gruppe statt Team-Gruppe, Umzug alter Einträge; „gesperrt“ ≠ „fehlt“ | gut; Idee 65/66 (Biometrie-gebundene Schlüssel) |
| LogMask | Logs, PR-Titel, Branches, Commit-Texte laufen durch `LogMask.mask`; ein nicht maskierbares Log wird nicht gezeigt | gut |
| Teilen | Log maskiert, Kopie `.localOnly` und 10 min; Status-Bild ohne Commit-Text; Diagnose ohne Namen und Schlüssel | gut; SHA-Kopien gehen über Universal Clipboard (183), Markdown-Liste trotz „Namen verbergen“ (185) |
| Sperrbildschirm | Mitteilungen ohne Namen bei „Beim Öffnen entsperren“ oder maskierten Namen; Berichte nur Zahlen; Widgets `.privacySensitive()`; Live Activity „Ein Deploy“ | gut; Steuerelement-Titel (182) |
| Deep Links | `deploycenter://deploy` öffnet nur die Frage; settings/reload harmlos; Schema geprüft | gut |
| Face ID | vor deploy, deployMany, cancelBuild, rollback, serviceAction, setAutoDeploy, Schlüssel löschen, Namen exportieren; „Nur Biometrie“ | gut; Live-Activity-Abbrechen öffnet die App und fragt dort |
| Intents | lesende Intents `.requiresAuthentication`; Abbrechen `.requiresLocalDeviceAuthentication` + App öffnen; Deploy-Kurzbefehl öffnet nur die Frage | gut |
| Hosts | Schlüssel nur an drei API-Hosts (`check-hosts.py`) | gut |
| Manifest | kein Tracking, keine gesammelten Daten; UserDefaults CA92.1, FileTimestamp C617.1 | gut; 190 prüfen |
| Logs | nur zwei `Logger`-Zeilen ohne Daten; kein `print` | gut |
| Prüfskript | `tests/ios-rule-tests.sh` war auf main rot (`check-ios-pure.py`: zwei `extension PhoneStore`-Dateien) | ✅ behoben (181) |

Alles „gut“ ist jetzt durch `ios/Tests/check-security.py` festgehalten, damit es so bleibt.

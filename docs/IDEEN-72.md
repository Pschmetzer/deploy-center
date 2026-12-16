# Deploy Center: 1006 Verbesserungsideen (16.12.2026)

Die Nummern sind fest (Lücken sind Absicht). Geschrieben gegen einen 76 Commits älteren Stand: vor dem Bauen jede Idee gegen `main` prüfen.

Format: [Kategorie][Aufwand S/M/L] Titel — Begründung (Datei:Zeile). Von sechs Agenten aus dem Code gesammelt; nur die Stichproben unten sind nachgeprüft. Nicht jede Datei wurde vollständig gelesen.

Mindestens 38 Ideen sind als schon früher in docs/IDEEN-* vorgeschlagen markiert (nicht gebaut); weitere Überschneidungen mit diesem Backlog sind möglich.

## Zuerst anpacken
1. Fenstertitel verständlicher machen: heute sind alle 14 Deploy-Versuche gescheitert.
2. Proxy-/Zertifikats-Variablen fehlen in app/Tool.swift (nachgeprüft).
3. file_lock gibt auf und die Aufrufer schreiben trotzdem (deploys:376).
4. Koyeb u. a.: große API-Antworten als jq-Argument (koyeb.sh:80; Stelle gesehen, Fehler nicht nachgestellt).
5. QR-Gültigkeit: Code 90 s, Doku "fünf Minuten" (nachgeprüft).
6. Focus-Regel läuft ab, Demo-Modus bleibt evtl. an (FocusFilter.swift).
7. Mac-Widgets zeigen nach App-Ende alte Zahlen.
8. marketing/FACTS.md nennt eine alte Version.

# 1. Hauptfenster (Screenshot)


## Hauptfenster (aus deinem Screenshot)
1. [UX][S] "14 deployed today (14 failed, 100 %)" ist missverständlich — "14 Versuche, alle fehlgeschlagen" schreiben (MainWindow.swift:251-253, JournalStats.swift:27)
2. [UX][S] Drei Fehlerzahlen nebeneinander ("6 failed", "14 failed", "5 errors") — eine Definition oder klar beschriften
3. [UX][S] "16 projects wait" gegen Filter "Waiting 18" — Zählweise angleichen oder erklären
4. [UX][S] Zusammenfassung "68 merged PRs not live · $3…" ist abgeschnitten — Breite priorisieren oder Betrag in eigene Kachel
5. [UX][S] "Disk: 278.2 GB free" bricht zweizeilig um — einzeilig "278 GB frei"
6. [UX][S] Platte, Aufräumen, Awake, Claude, Mac-Last und Kosten in einer Zeile mit dem Deploy-Status — Systemwerkzeuge in eine einklappbare zweite Leiste oder ins Menü
7. [UX][M] Vier Kopfzeilen (Titel, Toolbar, Banner, Status, Filter) vor dem ersten Projekt — Kompaktmodus mit zwei Zeilen
8. [UX][S] Orange Fehlermeldung auf blauer Auswahlzeile ist schwer lesbar — bei Auswahl weiße Schrift mit Symbol
9. [UX][S] Lange Meldung "Ended without a PR · No code change: …" endet in "…" — Klick klappt den ganzen Text samt Log-Ausschnitt auf
10. [UX][M] "Ended without a PR" sagt nicht, was zu tun ist — Knöpfe "Erneut versuchen", "Sitzung öffnen", "Als erledigt markieren"
11. [UX][S] "Fix with Claude" fehlt in der Zeile Web-Projekt, steht aber bei Projekt C — gleiche Aktionen für gleiche Zustände
12. [Feature][S] Bundle-Budget-Fehler (282 kB bei 256 kB Grenze) als eigene Fehlerart mit Größenvergleich zum letzten grünen Build
13. [UX][S] "going live · 2:55 (usually ~4 min)" als Fortschrittsbalken in der Zeile, rot wenn deutlich über üblich
14. [UX][S] "Cannot be deployed here" belegt dauerhaft eine große Zeile — einklappen oder ans Gruppenende mit "Ausblenden"
15. [UX][S] Gruppenkopf "Tick 1 failed · Tick 2 waiting" sieht wie Text aus — als Buttons mit Rahmen zeigen
16. [UX][M] "Same changes as above" — Geschwisterprojekte zu einer Zeile mit zwei Plattform-Chips zusammenfassen
17. [Feature][M] "Fix merged – deploy now": Sammelknopf oben "Alle reparierten deployen (n)" mit Bestätigung
18. [UX][S] Provider-Störung ("Vercel: Minor Service Outage") — betroffene Zeilen markieren und im Go-live-Dialog warnen
19. [UX][S] Banner "Problem at the provider" nach dem Schließen als kleines Symbol im Vercel-Tab behalten
20. [UX][S] Fußzeile "queue: about 2 min left" anklickbar machen — Warteschlange mit Reihenfolge, Entfernen und Umsortieren
21. [UX][S] "Stop all …" sagt nicht, was stoppt — "Alle Deploys stoppen" mit Anzahl
22. [UX][S] Deaktivierter "Go live"-Knopf — Tooltip und Vorschlag "Alle 16 wartenden anhaken"
23. [UX][S] Knopf "Check" mit Käfer-Symbol ist unklar — Beschriftung nach Funktion
24. [UX][S] "ChatGPT · Claude" mit Globus sieht wie ein Sprachfilter aus — Name "KI-Fenster"
25. [UX][S] "Speed 1 open · 4 merged/h" erklärt nicht, was Speed tut — Popover mit "merged nur, deployt nie" und letzten Merges
26. [UX][S] "migration"-Warnung ohne Inhalt — Hover listet die Migrationsdateien, Klick zeigt den Diff
27. [UX][S] Gruppenkopf "oldest 2 days" um Ampelfarbe ergänzen, sortierbar nach ältestem Warten
28. [Feature][M] Gruppen-Knopf "Repo deployen" in richtiger Reihenfolge (Backend, dann Web) mit einer Bestätigung
29. [UX][S] Kreis-Checkbox deaktivierter Zeilen kaum unterscheidbar — anderes Symbol
30. [UX][S] Projekt-Icon nur mit Buchstabe (S, B, A, C) — Favicon der Domain laden, Buchstabe als Ersatz
31. [UX][S] Info-Knopf je Zeile ganz rechts weit weg vom Namen — Zeilenklick öffnet Seitenleiste
32. [UX][S] "Awake: Unlimited" — Restzeit oder Grund zeigen, warum der Mac wach bleibt
33. [UX][S] Kosten "$6.48 / 7 Tage" mit Pfeil zur Vorwoche

# 2. Mac-App, Dateien A–L


## Bugs und Randfälle
34. [Bug][S] Focus-Regel läuft ab, Demo-Modus bleibt an — `current()` gibt nach 24 h nil zurück, ruft aber `applyMask(false)` nie auf; der vom Focus gesetzte `demoMode` hängt dann fest (FocusFilter.swift:37, :51)
35. [Bug][S] NudgeSetting überschreibt nudge.json komplett — schreibt nur `{"enabled":…}` und verliert fremde Schlüssel; Schreibfehler werden mit `try?` verschluckt, anders als bei IdleHoursSetting (DesktopSessions.swift:264)
36. [Bug][S] CloudCleaner-Journal: ObjC-Exception bei voller Platte — `seekToEndOfFile`/`write` statt der werfenden Varianten, das Journal.swift schon korrigiert hat (CloudCleaner.swift:288)
37. [Bug][S] Docker-Volumes über `/usr/bin/env docker` — Dock-gestartete App hat kein Homebrew-PATH, Meldung "Docker nicht erreichbar" ist dann falsch; `Tool.searchPath`/ClaudeEnv.find nutzen (DiskSpace.swift:615, :624)
38. [Bug][S] "Log kopieren" maskiert nur Secrets — im Demo-Modus gehen echte Projektnamen, Home-Pfad und IPs in die Zwischenablage; `Demo.scrub` + `maskPlaces` wie beim Claude-Prompt (DetailViews.swift:123)
39. [Bug][S] Journal-Diff-Link nur für GitHub — `split("/").count == 2` schließt GitLab-Repos aus, obwohl `GitHost.web` sie kann (Journal.swift:493)
40. [Bug][S] DatePicker für den Tages-Deploy startet bei jeder Minutenänderung einen `schedule daily`-Aufruf — Debounce oder "Übernehmen"-Knopf (BackgroundJobs.swift:179)
41. [Bug][S] KeepAwake.run liest stdout, dann stderr nacheinander — füllt stderr die Pipe, hängt der Prozess; `Tool.exec` mit beiden Pipes nutzen (KeepAwake.swift:216)
42. [Bug][S] Download-Modus: Ordner-Pakete (.crdownload/.download) wachsen nicht in `size` — "Wach halten solange Download" endet nach 2 min fälschlich (KeepAwake.swift:166)
43. [Bug][S] DeployWindowConfig verwirft Nicht-String-Einträge in `dates`/`days`/`from`/`to` beim Speichern still — eine von Hand geschriebene Zahl geht verloren (DeployWindowConfig.swift:86)
44. [Bug][S] DoneToday öffnet `openUrl` aus JSON ohne Schema-Prüfung (DesktopSessions.open prüft `claude`) — gleiche Prüfung ziehen (DoneToday.swift:127)
45. [Bug][S] Popup aus dem Claude-Browser öffnet jede Fremd-URL per `NSWorkspace.open`, auch `file:` oder App-Schemata — erst `SafeLink.ok` (ClaudeBrowser.swift:97)
46. [Bug][S] Deep-Link-Prompt `claude://code/new?q=` kann bei langem Prompt die URL-Grenze sprengen — Fallback: in Zwischenablage legen und Claude öffnen (DesktopSessionsBadge.swift:96)
47. [EdgeCase][S] Sitzung fehlt in einem Scan kurz → `seen ∩ live` vergisst sie, beim Wiederauftauchen kommt die Meldung erneut; zwei Scans Karenz (DesktopSessions.swift:236)
48. [EdgeCase][S] Stepper "Leerlauf-Stunden" bis 48, obwohl CLI mehr kann; ein Wert über 48 aus der Datei wird beim nächsten Klick auf 48 gedeckelt (DesktopSessions.swift:295, :313)
49. [EdgeCase][S] Lesefehler löscht den letzten Stand (Sitzungen, lokale Sitzungen) — Menü flackert; letzten Stand mit "Stand von …" behalten (DesktopSessions.swift:198, LocalSessions.swift:214)
50. [EdgeCase][S] `uiLocale` ist fest `de_DE`/`en_US` — Schweizer/Österreicher bekommen deutsche Zahlenformate, Geld in `en_US` ohne Region (Controls.swift:12)
51. [EdgeCase][S] Cleanup sichert nur `.env*` im Worktree-Wurzelordner, nicht `apps/*/.env` in Monorepos (DiskClean.swift:54)
52. [EdgeCase][S] Plan-Zeitstempel in `clean-backup/<ISO>` kollidiert bei zwei Läufen in einer Sekunde nicht, aber ein Abbruch lässt halbe Ordner liegen; Abschlussmarker schreiben (DiskClean.swift:41)
53. [EdgeCase][S] Alter Plan (>2 min) wird neu berechnet und der Klick geht verloren — bei identischem Plan direkt weitermachen (DiskSpace.swift:507)
54. [EdgeCase][S] Login-Shell-Suche nach `node`/`claude` (`-lc`) lädt .zshrc und kann 3 s blockieren, Ergebnis wird nicht gemerkt — pro Start cachen (ClaudeConnect.swift:264)
55. [EdgeCase][S] E-Mail-Regel maskiert auch `git@github.com` in Build-Logs und macht Clone-Fehler unleserbar — `git@`/noreply ausnehmen (LogTools.swift:66)
56. [EdgeCase][S] Log-Regel `auth`/`key` mit `[:=]` trifft harmlose Zeilen wie "auth: 200" — erzeugt `[HIDDEN]` im Claude-Prompt und verdeckt die Fehlerursache (LogTools.swift:60)
57. [EdgeCase][S] Notiz zum Journaleintrag wird still auf 500 Zeichen gekürzt — Zähler im Eingabefeld (Journal.swift:253)
58. [EdgeCase][S] "Mehr laden" endet bei 2000 Zeilen, gilt aber für alle Hosts — Hinweis "Rest im Dashboard" mit Knopf (DetailViews.swift:265)

## Sicherheit und Secrets

## Performance (Main-Thread, Polling, Prozess-Spawns)
72. [Perf][M] AppQuit startet `ps` (2×), `launchctl list` und CGWindowList; `Tool.swift` hat schon `proc_listpids` — Speicher/Eltern per libproc statt Prozess-Spawn (AppQuit.swift:95, :115, :164)
73. [Perf][S] AppQuit liest alle 30 s `perf.json` neu, auch wenn nichts geändert — nach mtime cachen (AppQuit.swift:248)
74. [Perf][S] LocalSessionModels liest jede Minute 256 KB Tail je Sitzung — nach Größe/mtime der Datei cachen (LocalSessions.swift:94)
75. [Perf][M] `Journal.load` liest die ganze Datei als String und die Archive; ETA-Sheet, AwaySummary, AppIntents rufen es oft — Cache nach Stempel (Journal.swift:280, DeployConfirmSheet.swift:113, AwaySummary.swift:25)
76. [Perf][S] Guard lädt nach jeder Aktion alle Plattformen vollständig neu — nur die betroffene (Guard.swift:177)
77. [Perf][S] Guard-Status wird jede Minute gelesen, solange Einstellungen offen sind, auch im Hintergrund — `NSApp.isActive` prüfen (Guard.swift:89)
78. [Perf][S] InfoCenter pollt alle 5 min auch im Hintergrund — PollPace (InfoCenter.swift:74)
79. [Perf][S] Cooling: `append` und Trim (12 000 Zeilen lesen/schreiben) laufen auf dem Main-Actor — Hintergrund-Queue (Cooling.swift:25, :38)
80. [Perf][S] DiskModel-Timer (60 s) läuft immer, ohne PollPace und ohne Invalidate (DiskSpace.swift:413)
81. [Perf][M] 20 langsame Disk-Prüfungen laufen nacheinander (je bis 900 s) — 2 parallel, Abbrechen je Kategorie (DiskSpace.swift:465, :473)
82. [Perf][S] Logo-Download hängt Byte für Byte an `Data` (bis 1 MB) — `URLSession.data` mit Limit oder Chunk (Logos.swift:205)
83. [Perf][S] Desktop-Config wird auf dem Main-Thread gelesen, `~/.claude.json` detached — beides detached (ClaudeConnect.swift:406, :419)
84. [Perf][S] ETA-Median wird bei jedem Öffnen des Bestätigungsdialogs neu aus 5000 Journalzeilen gebildet — im Store cachen (DeployConfirmSheet.swift:112)
85. [Perf][S] Claude-Browser hält alle WKWebViews nach Schließen des Fensters (`views`) — beim Schließen freigeben (ClaudeBrowser.swift:20, :40)
86. [Perf][S] `planDeploy` ruft `deploy-at` pro Projekt nacheinander (120 s Timeout) — parallel mit Gesamtfortschritt (DeployConfirmExtras.swift:28)

## Fehlerbehandlung
87. [Fehler][S] `Lossy` hält den Fehlertext, zeigt ihn aber nirgends — "n Einträge nicht lesbar" in Log und Oberfläche (Decoding.swift:7)
88. [Fehler][S] `NudgeSetting`, `CleanBackup` und `CloudCleaner.save` schlucken Schreibfehler mit `try?` — sichtbare Meldung wie bei `QuitApps.save` (DesktopSessions.swift:265, DiskClean.swift:53, CloudCleaner.swift:280)
89. [Fehler][S] Backup-Fehler beim Worktree-Löschen (`PrivateFile.write` schlägt fehl) ändern nichts — vor dem Löschen warnen, wenn Sicherung nicht klappte (DiskClean.swift:184)
90. [Fehler][S] ClaudeBridge entfernt kaputte Anfragen still — Antwort mit Fehlertext in die outbox schreiben, damit `deploys claude` nicht ins Timeout läuft (ClaudeBrowser.swift:203)
91. [Fehler][S] CloudCleaner-Scan merkt nur "Seite nicht lesbar", nicht warum (Sprache, neues Layout) — Hinweis mit Link auf cloud-cleaner-scan.json in der Oberfläche (CloudCleaner.swift:182)
92. [Fehler][S] `ClaudeFiles.write` verliert xattr/Besitzer der Konfig beim Rename — Warnung oder Besitz übernehmen (ClaudeConnect.swift:224)
93. [Fehler][S] Fehler im Keychain-Add nach `Accounts.add` lassen keine Spur im Dialog, wenn nur der Name falsch ist — getrennte Meldungen für Name, Schlüssel, Duplikat (Accounts.swift:77, :213)
94. [Fehler][S] GuardStatus zeigt "nie" bei fehlgeschlagenem Lesen und bei echtem "nie" gleich — Unterschied sichtbar machen (Guard.swift:225)

## UX und Bedienung
95. [UX][S] "Heute Abend 18:00" ist fest verdrahtet — Uhrzeit wählbar, Datum optional (`planDeploy` kann es schon) (DeployConfirmExtras.swift:9, :17)
96. [UX][S] 500-ms-Schlaf wartet auf das Schließen des Sheets — `onDismiss` benutzen statt Zeitraten (DeployConfirmExtras.swift:25)
97. [UX][S] Autofix zeigt nur die letzten 10 Übergaben — "Alle zeigen" (Autofix.swift:134)
98. [UX][S] Autoship-Läufe auf 20 gekürzt — "Mehr" (AutoshipSettings.swift:240)
99. [UX][S] Menü zeigt nur 12/8/8 Zeilen (geändert/fehlgeschlagen/laufend) ohne Hinweis auf den Rest — "+ n weitere" mit Sprung ins Fenster (App.swift:972, :995, :1038)
100. [UX][S] ClaudeQuestions schneidet bei 25 Projekten ab, ohne dies im Prompt zu sagen — "…und n weitere" (ClaudeQuestions.swift:15)
101. [UX][S] LocalSessions: "Speicher je Sitzung" 30, Kandidaten 15 — Projektregel "keine Caps": alle zeigen (LocalSessions.swift:141, :271)
102. [UX][S] ChatGPT-Übergabe liest 40 Threads / 300 Nachrichten — Suche und "ältere laden", Hinweis wenn gekürzt (ChatGPTHandover.swift:149, :156)
103. [UX][S] Benachrichtigungsgrenzen 6/h und 30/Tag für gestoppte Sitzungen sind fest und widersprechen "keine Limits" — zusammenfassen statt verwerfen ("3 weitere gestoppt") (DesktopSessions.swift:143, :243)
104. [UX][S] KeepAwake registriert beim ersten Einschalten still "Beim Anmelden öffnen" — vorher fragen (KeepAwake.swift:137)
105. [UX][M] "Auch zugeklappt wach" bleibt nach App-Ende aktiv — Erinnerung beim Beenden und Statuspunkt in der Menüleiste (KeepAwake.swift:185)
106. [UX][S] FirstStart schaltet Auto-Deploy nur für ein Projekt je Durchlauf aus — Mehrfachauswahl mit Vorschau der gesparten Builds (FirstStart.swift:~120)
107. [UX][S] Account-Wechsel nur in den Einstellungen — Konto-Umschalter in der Befehlspalette/Menüleiste (Accounts.swift:154, CommandPalette.swift:~100)
108. [UX][S] Log-Fenster: Suchfeld im Log fehlt (nur "Nur Fehler") — ⌘F mit Treffern springen (DetailViews.swift:116)
109. [UX][S] Log-Fenster pollt nur bei aktivem Build — Auto-Scroll ans Ende mit "Folgen"-Schalter (DetailViews.swift:221)
110. [UX][S] Bei Fehlermeldung "Build nochmal" fehlt die Wahl "ohne Cache" im Dialog (nur über rebuildJob) (DetailViews.swift:160)
111. [UX][S] Befehlspalette zeigt höchstens 60 Treffer — Hinweis "n weitere, Suche verfeinern" sichtbar halten (CommandPalette.swift:260)
112. [UX][S] ListKeys: über 25 ⌥⌘-Kürzel — eine suchbare Kurzbefehl-Übersicht im Hilfemenü (ListKeys.swift:1)
113. [UX][S] Cooling-Pad-Schalter wird vergessen — Erinnerung, wenn der Schalter >8 h unverändert ist und die Temperatur springt (Cooling.swift:144)
114. [UX][S] Cooling-Vergleich als CSV/Bild exportieren (Cooling.swift:128)
115. [UX][S] Währung der Kosten nur USD/EUR — GBP, CHF, JPY ergänzen (CostsSheet.swift:115)
116. [UX][S] BackgroundJobs: unbekannter Job zeigt englischen `what` auf Deutsch-Mac — deutscher Fallback aus dem Skript (BackgroundJobs.swift:58)
117. [UX][S] DesktopSessions-Dialog "Sitzungen beenden" nennt nur 12 Namen — scrollbare Vollliste (DesktopSessions.swift:108)
118. [UX][S] Guard-"Neu einrichten" erscheint erst nach 90 min — Schwelle zeigen und früher anbieten, wenn launchd-Job fehlt (Guard.swift:53)
119. [UX][S] Toast nach "Kopiert" fehlt in KeepAwake/Accounts-Dialogen: einheitliche Rückmeldung per `Store.show` (Controls.swift:86)

## Barrierefreiheit
120. [A11y][S] Zustand nur per Farbe: Claude-Browser "angemeldet" in `Color.green` (Kontrast <4,5:1), andere Stellen nutzen `Color.good` (ClaudeBrowser.swift:140, CloudCleaner.swift:498, DesktopSessionsBadge.swift:127)
121. [A11y][S] Fehlertexte in `.red` statt `Color.dangerText` (DesktopSessions.swift:321, KeepAwake.swift:244)
122. [A11y][S] Auto-Archiv-Status grün/rot ohne Text oder Symbol (DesktopSessionsBadge.swift:138)
123. [A11y][S] Festgrößen-Schrift `.system(size:)` ignoriert Dynamic Type (DiskMap.swift, DiskSpace.swift (3×), HistoryExtras.swift, Logos.swift)
124. [A11y][S] Plattenstand-Ampel (grün/orange/rot) braucht ein Textsignal "knapp/kritisch" (DiskSpace.swift:401)
125. [A11y][S] Fenster `DesktopSessionsBadge`, `FirstStart`: viele Buttons mit nur 1 Accessibility-Eintrag — Icon-Buttons prüfen (DesktopSessionsBadge.swift, FirstStart.swift)
126. [A11y][S] KeepAwake-Pill: Menü-Items "Neue Sitzung starten:" ist `Text` statt Überschrift (KeepAwake.swift:304)
127. [A11y][S] Bestätigungsliste im Deploy-Sheet fix auf 20 pt/Zeile — mit Dynamic Type abgeschnitten (DeployConfirmSheet.swift:62)
128. [A11y][S] Kosten-/Disk-Diagramme ohne `accessibilityChartDescriptor`/Audio Graph (CoolingChart.swift, DiskMap.swift, DetailViews.swift Charts-Import)
129. [A11y][M] Lint "Icon-only Button ohne accessibilityLabel" im Textcheck (`scripts/check-strings.py`) — Confirm.swift, KeepAwake.swift, FirstStart.swift fielen beim Zählen auf

## Aufräumen und Doppelungen
130. [Aufräumen][S] Konfig-Pfadberechnung (`DEPLOYS_CONFIG` oder `~/.config/deploys`) steht in 5+ Dateien — einmal in `QuitApps.configDir` (DesktopSessions.swift:253, :274, DeployWindowConfig.swift:28)
131. [Aufräumen][S] Vier ähnliche Schleifen "Task + sleep + PollPace" — ein `Poller`-Helfer (DesktopSessions.swift:152, LocalSessions.swift:193, DoneToday.swift:42, Cooling.swift:173)
132. [Aufräumen][S] Mehrfach "alte Datei sichern, Hash-Stempel" (Accounts, Autoship, DeployWindow) — gemeinsames `ConfigStore` mit Prüfsumme und Warnung bei fremder Änderung (AutoshipSettings.swift:91, DeployWindowConfig.swift:120)
133. [Aufräumen][S] Titel aller Hintergrundjobs im Swift-Code gespiegelt — Skript liefert `title_de` (BackgroundJobs.swift:29)
134. [Aufräumen][S] `NSAlert`-Muster (Sicherer Standard = Return, destruktiv zweiter Button) 12× kopiert — `SafeAlert`-Helfer (Confirm.swift, DesktopSessions.swift:168, LocalSessions.swift:222, BackgroundJobs.swift:212)
135. [Aufräumen][S] `Task.sleep`-Warteschleifen für Fensterbereitschaft (IntentStore.windowOpen) — NotificationCenter/Continuation (AppIntents.swift:64)
136. [Aufräumen][S] Plugin-Befehle mit festem Repo-Namen im Code — aus `Updater.repo` ableiten (ClaudeConnect.swift:123)
137. [Aufräumen][S] ClaudeBrowser, CloudCleaner und AppBrowser haben drei WKWebView-Delegates mit Teil-Duplikaten (Host-Whitelists) — eine `WebPolicy` (ClaudeBrowser.swift:83, CloudCleaner.swift:387, AppBrowser.swift:~262)
138. [Aufräumen][S] ListKeys-Kopf nennt ⌥⌘P und ⌥⌘L doppelt — Kommentar vs. Tastenkarte abgleichen (ListKeys.swift:100, :130)
139. [Aufräumen][S] `AlertGate`-Observer pro Alert registriert und entfernt — in einer Klasse kapseln (Confirm.swift:85, :127)

## Fehlende Tests
140. [Test][S] KeepAwake (Ablauf `.date`, `.download`, `.app`) ohne Test — `finished()` als reine Funktion testen (KeepAwake.swift:159)
141. [Test][S] NudgeSetting, IdleHoursSetting ohne Test — Schlüssel bleiben erhalten, Schreibfehler wird gemeldet (DesktopSessions.swift:251, :272)
142. [Test][M] CloudCleaner/HiddenPage ohne Test — Scan-JSON-Decoder, `clean()` mit Fake-Seite (nur "would-archive", `minHours`) (CloudCleaner.swift:238)
143. [Test][S] DeployLater.next (Mitternacht, Zeitumstellung) ohne Test (DeployConfirmExtras.swift:10)
144. [Test][S] LogoCache.allowed/resolvesPublic (IPv6-Mapped, 100.64/10) ohne Test (Logos.swift:125, :140)
145. [Test][S] FocusRule: Ablauf + `applyMask`-Rücksetzung (siehe Bug) (FocusFilter.swift:35)
146. [Test][S] ClaudeBridge: Anfrage-ID-Regex, busy, kaputte Datei (ClaudeBrowser.swift:198)
147. [Test][S] Journal.csv: Formel-Präfix `'`, Zeilenumbruch, `usd_estimate` (Journal.swift:327)
148. [Test][S] Kurzbefehl-Eindeutigkeit: kein ⌥⌘-Kürzel doppelt belegt (ListKeys.swift, MainWindow.swift)
149. [Test][S] Dynamic-Type-Smoke: Snapshot-Test der Bestätigungsdialoge bei großer Schrift (DeployConfirmSheet.swift)
150. [Test][S] AppQuit.helpers/family: ps-Zeilen mit Leerzeichen im Pfad, Zeilen mit Fehlerzeile (AppQuit.swift:122)

## Neue Funktionen für Nutzer
151. [Feature][S] Mac wach halten, solange ein Deploy läuft (automatischer `.app`/`Deploy`-Modus) — Sitzung endet mit dem Build (KeepAwake.swift:90, App.swift:684)
152. [Feature][S] Bei Akku unter X % Wach-Sitzung automatisch beenden und melden (KeepAwake.swift:143)
153. [Feature][M] Deploy-Fenster: Zeitzone und Projektfilter (`tz`, `projects`) im Editor statt nur als unbekannte Schlüssel (DeployWindowConfig.swift:18)
154. [Feature][M] Deploy-Fenster: Feiertage/freie Tage als Vorlage (Land wählen) (DeployWindowSettings.swift)
155. [Feature][M] Geplante Deploys als Kalendereintrag (ICS/EventKit) anzeigen (DeployConfirmExtras.swift:20)
156. [Feature][S] Geplante Deploys in der App listen, ändern, abbrechen (`deploy-at --list`) (DeployConfirmExtras.swift:30)
157. [Feature][S] ETA mit Bandbreite (P25–P75) statt Median (DeployETA.swift, DeployConfirmSheet.swift:35)
158. [Feature][S] Gesundheits-Alarm, wenn der Wert eines Projekts in einer Woche >15 Punkte fällt (HealthScore.swift:46)
159. [Feature][S] Log-Fenster: Fehler-Fingerprint mit "gleicher Fehler wie vor 3 Tagen" (ErrorPatterns.swift, DetailViews.swift:198)
160. [Feature][S] Log speichern als Datei (maskiert) und per Teilen-Menü (DetailViews.swift:122)
161. [Feature][M] Autoship-Testfeld: Commit-Titel eintippen und gegen den echten jq-Pfad prüfen (AutoshipSettings.swift:28)
162. [Feature][S] Claude-Probe: zusätzlich `tools/list` zählen und Namen zeigen, damit Verbindungsprobleme erkennbar sind (ClaudeProbe.swift:8)
163. [Feature][M] Mehrere Claude-Konten: Archiv-Zeitplan je Konto (nur nachts) (CloudCleaner.swift:82)
164. [Feature][S] CloudCleaner: Mindestalter je Konto und "diese Sitzung nie archivieren"-Liste (CloudCleaner.swift:61, :242)
165. [Feature][S] Info-Center: Export als Markdown/CSV und Filter nach Schweregrad (InfoCenter.swift:70)
166. [Feature][S] Papierkorb leeren mit Bestätigung aus dem Disk-Dialog (DiskSpace.swift:553)
167. [Feature][S] Disk: Docker-Volume-Löschen mit Größe je Volume und "alle ungenutzten" in einer Bestätigung (DiskSpace.swift:555)
168. [Feature][S] DeepLinks erweitern: `deploycenter://guard`, `autofix`, `settings?tab=` (nur ansehen) (DeepLink.swift:18)
169. [Feature][S] Shortcut "Wochenbericht als Text" (nicht nur PDF) und "Letztes Deploy-Ergebnis" (AppIntents.swift:179)
170. [Feature][M] Fokus-Filter mit Zeitplan "nur bis X Uhr" statt 24-h-Ablauf (FocusFilter.swift:20)
171. [Feature][S] Fokus-Filter: eigene Regel für Autofix-/Guard-Meldungen (FocusFilter.swift:27)
172. [Feature][S] Deploy-Erinnerungen ("Vor dem Deploy") projektübergreifend per Vorlage und beim Rollback anzeigen (DeployConfirmExtras.swift:44)
173. [Feature][M] Rollback-Bestätigung zeigt Einbußen: welche PRs und Migrationen verschwinden (Confirm.swift:141)
174. [Feature][S] Erst-Start: Beispielprojekt-Modus auch im Gesundheitsfenster zeigen (FirstStart.swift:~110)
175. [Feature][S] Keychain-Konten: "Schlüssel testen" je Konto vor dem Wechsel (Accounts.swift:99)
176. [Feature][S] Konten: Ablaufdatum oder Alter des Schlüssels je Konto anzeigen (TokenAge ist da, Accounts.swift:107)
177. [Feature][M] Desktop-Sitzungen: gestoppte Sitzungen nach Limit-Reset automatisch zur Wiederaufnahme vormerken (nur Hinweis, kein Start) (DesktopSessions.swift:211)
178. [Feature][S] LocalSessions: "Bündeln" als Prompt für Claude kopieren (LocalSessions.swift:266)
179. [Feature][S] LogSearch (Log über alle fehlgeschlagenen Projekte) mit Regex und Zeitfenster (LogSearch.swift:19)
180. [Feature][S] Journal: Filter nach Zeitraum per Datumswähler und nach Autor/Quelle (`source`) (Journal.swift:384)
181. [Feature][S] Journal: Archiv-Monate einzeln laden statt alle (Journal.swift:301)
182. [Feature][S] Cooling: Minuten-Auswahl und Mindestprobenzahl einstellbar (Cooling.swift:84)
183. [Feature][M] Menüleisten-Schnellaktionen: "Log des fehlgeschlagenen Projekts" und "Wartende deployen …" mit Tastenkürzel (App.swift:972)

# 3. Mac-App M–Z, Widgets, shared


## Bugs und Randfälle
184. [Bug][S] Widget „Nächster Deploy" springt nicht um — Die Timeline hat keinen Eintrag zum Zeitpunkt `nextScheduled.at`; `Text(r.at, style: .relative)` zählt danach hoch („vor 5 Min" sieht wie „in 5 Min" aus), bis der Fallback-Reload (bis 30 Min) kommt. Eintrag bei `at` ergänzen, dann greift `upcomingRun`; danach statt „Kein Deploy geplant" besser „Zuletzt 02:00, live" (widgets/NextDeployWidget.swift:56, widgets/DeployWidget.swift:28-34)
185. [Bug][M] Mac-Widgets zeigen nach beendeter App für immer alte Zahlen — `isStale` ist auf dem Mac immer false, weil nur bei Änderung geschrieben wird; Quit am Freitag, Widget zeigt am Montag „3 warten" ohne Warnung. Feld `validUntil` (jetzt + 2 Refresh-Intervalle) bei jedem Lauf schreiben ohne Widget-Reload; Widget markiert „veraltet" danach; gilt auch für „Mac-Last" und „Heute" (zeigen 15 Min.-alte Messwerte als aktuell) (widgets/WidgetCommon.swift:65-71, widgets/MacLoadWidget.swift:25-31, app/Snapshot.swift:30-55)
186. [Bug][S] Snapshot kennt nur den Tages-Zeitplan — `nextScheduled` liest nur `schedule.json`/Daily-LaunchAgent; „Heute Nacht" (`deployLater`) und Deploy-Fenster fehlen im Widget (app/Snapshot.swift:95-104, app/DeployConfirmExtras.swift:17)
187. [Bug][S] Relief: `ps` und Lock-Spin laufen auf dem MainActor — `ReliefCenter.run` (sync Process, kein Timeout, readDataToEndOfFile) und `ReliefLock.acquire` (bis zu 80×25 ms = 2 s `usleep`) blockieren die UI genau dann, wenn der Mac überlastet ist (app/ReliefView.swift:14,23,246-251, app/Relief.swift:350-352,398)
188. [Bug][S] `SinceGreen.changed` kann hängen — `terminate()` nach 5 s ist nur SIGTERM; bei totem Netzlaufwerk bleibt `readDataToEndOfFile` blockiert, der Task-Thread hängt. `Tool.exec` (killTree, Timeout, gefilterte Umgebung) nutzen, `GIT_OPTIONAL_LOCKS=0` setzen (app/SinceGreen.swift:21-37)
189. [Bug][S] `friendlyError`: 403 heißt immer „Anmeldung abgelehnt, neu verbinden" — Ein 403 durch fehlende Team-Rechte oder SAML ist keine abgelaufene Anmeldung; Nutzer verbindet umsonst neu. 5xx/502/503 (Anbieter-Störung) werden gar nicht erkannt und fallen auf Rohtext (app/MainWindow.swift:1396-1403)
190. [Bug][S] Reihenfolge kann auf einem Tab wandern — Auf einem einzelnen Tab bleiben „others" in API-Reihenfolge (nur unter „Alle" nach Name sortiert); ändert der Anbieter die Reihenfolge, springen Zeilen nach einem Reload. Immer nach Name sortieren (app/MainWindow.swift:307)
191. [Bug][S] Shift-Klick kann nur anhaken, nie abhaken — Bereich über bereits angehakte Zeilen lässt sie an; Shift-Klick auf eine angehakte Zeile sollte den Bereich abhaken (app/MainWindow.swift:377-381)
192. [Bug][S] Doppelklick tickt zweimal — `onTapGesture` (Tick) und `simultaneousGesture(count: 2)` laufen zusammen: zwei Store-Änderungen, Flackern, Haken kurz weg. Erst Doppel, dann Einzel mit Verzögerung oder Doppelklick nur Details (app/Row.swift:254-256)
193. [Bug][S] Deploy-Fenster-Prüfung scheitert still — `deployWindow()` liefert bei Skriptfehler nil und der Deploy läuft ohne Hinweis weiter (das Skript lehnt zwar selbst ab, die Zeile zeigt dann nur „fehlgeschlagen"); „Fenster nicht prüfbar" melden (app/Store.swift:1757-1759, app/MainWindow.swift:1180)
194. [Bug][S] `prs run`-Bestätigung nennt nur Konflikte — Gemergt werden auch „bereit"-PRs, die Liste (`report.conflicts`, 10 Stück) zeigt sie nicht, nur die Zahl; Nutzer bestätigt blind. Namen der bereiten PRs mit auflisten (app/PullRequests.swift:196-204)
195. [Bug][S] Clipboard-Token-Fang nimmt jeden `sk-ant-`-Schlüssel — Wer in den 5 Minuten einen anderen Anthropic-Schlüssel kopiert, speichert ihn als Routine-Token ohne Rückfrage. Vor dem Speichern „…abcd speichern?" zeigen (app/ScheduledTasks.swift:718-722)
196. [Bug][S] Demo-Modus leakt Label im Alert — Startdienste-Zeilen sind maskiert, der Bestätigungsdialog nennt `i.label` im Klartext (Bildschirmfreigabe) (app/Startup.swift:62-72)
197. [Bug][S] Settings-Export erst offen, dann `chmod` — `data.write(.atomic)` legt die Datei mit Umask (0644) an, dann 0600; ebenso Tasks-Export. `PrivateFile.write` nutzen (app/SettingsTransfer.swift:126-127, app/ScheduledTasks.swift:484)
198. [Bug][S] Spotlight löscht und baut den ganzen Index bei jeder Zähler-Änderung neu — Der Untertitel enthält „3 wartend", jede Änderung wirft den Index weg (kurz leer). Nur geänderte Einträge ersetzen (app/Spotlight.swift:30-52)
199. [Bug][S] Tool-Fehler loggt alle Argumente — `Log.write("deploys \(args…)")` schreibt Nachrichtentexte an Sitzungen (`control send <id> <text>`) und `--force <Grund>` im Klartext ins Log (nur `maskSecrets`, keine Privatsphäre-Kürzung). Bei `send` Text durch Länge ersetzen (app/Tool.swift:307,322,332)
200. [Bug][S] Sitzungs-Nachricht steht in `argv` — `control send <id> <Text>` zeigt den Text in `ps`; Schlüssel-ähnlicher Text wird zwar abgefragt, ändert nichts daran. CLI `--stdin`/`-` ergänzen, App nutzt `Tool.run(stdin:)` (app/SessionControl.swift:1467-1470, lib/x-control.sh:562-565)
201. [Bug][S] Nachricht genau `--stop` wird zum Stop — Das CLI wertet jedes Argument `--stop` als Flag; eine Nachricht, die so heißt, stoppt die Sitzung (lib/x-control.sh:562-566)
202. [Bug][S] `SessionControlStore.refresh` ohne Reihenfolge-Schutz — Timer-Loop, ⌘R, `act(reread:)` und `sendAll` rufen parallel; eine ältere, langsamere Antwort überschreibt eine neuere. Generationszähler wie bei `Store.load` (app/SessionControl.swift:1337-1343)
203. [Bug][S] Kind-Prozess-Umgebung ohne Firmen-Zertifikate — `NODE_EXTRA_CA_CERTS`, `SSL_CERT_FILE`, `CURL_CA_BUNDLE`, `REQUESTS_CA_BUNDLE`, `ALL_PROXY`/`all_proxy` fehlen in der Allowlist; hinter Zscaler & Co. scheitern `vercel` und `curl` nur in der App, im Terminal geht es (app/Tool.swift:273-277)
204. [Bug][S] Quiet Hours nur in vollen Stunden — Ruhezeit 22:30–7:15 oder „nur Wochenende" ist nicht einstellbar; `quiet(hour:)` kennt nur ganze Stunden (app/Notify.swift:206-209, 120)
205. [Bug][S] Auto-Retry der Listen endet still — Nach 5 Versuchen (bis ~400 s) gibt es keinen weiteren Hinweis außer dem Banner; beim nächsten 15-Min-Lauf geht es wieder los, aber die Zeit bis dahin sieht der Nutzer nicht. „nächster Versuch um 14:20" im Banner (app/Store.swift:1065-1084, app/MainWindow.swift:1434-1463)

## Fehlerbehandlung
206. [Fehler][S] Trigger-Banner zeigt höchstens 6, „und N weitere" ohne Weg dahin — kein Aufklappen; die Liste sind echte Build-Kosten-Auslöser (app/MainWindow.swift:1078,1087)
207. [Fehler][S] Ausschalten-Dialog nennt nur 12 Projekte — Rest „und N weitere"; wer 40 Auto-Deploys hat, bestätigt blind. Alle zeigen (scrollbar) (app/MainWindow.swift:800-801)
208. [Fehler][S] `readCache` schluckt Decode-Fehler — Ein kaputter Cache (Formatwechsel) heißt nur „kein Cache"; Datei bleibt liegen und wird jedes Mal erneut gelesen. Löschen + ins Log (app/Store.swift:692-701)
209. [Fehler][S] Ablehnung von `settings import` ohne Rollback — Skript-Import klappt, App-Optionen werden danach gesetzt; bricht der zweite Schritt, ist der Zustand halb importiert. Zuerst App-Optionen validieren (app/SettingsTransfer.swift:158-170)
210. [Fehler][S] Langer `prs run` nicht abbrechbar — Timeout 3600 s, `busy` ohne Stop-Knopf; Task-Abbruch würde den Prozessbaum beenden (Tool.run unterstützt es) (app/PullRequests.swift:215-218)
211. [Fehler][S] Snapshot-Schreibfehler setzt nur `lastSnapshot = nil` — Kein Hinweis in der App, dass Widgets nicht mehr aktualisiert werden (Platte voll, Container weg); kleine Zeile in Einstellungen → Widgets (app/Snapshot.swift:52-55)
212. [Fehler][S] `Tool.json` zeigt nur „Unerwartete Antwort … Details im Log" — Der Anfang der Antwort steht nur im Log; Knopf „Antwort kopieren" im Fehlerdialog erleichtert Fehlerberichte (app/Tool.swift:493-503)
213. [Fehler][S] Fehlertext bei `Tool.run` kürzt auf 300 Zeichen — `shorten` behält das Ende; die Ursache steht bei Vercel oft am Anfang. „Anfang und Ende" behalten (app/Tool.swift:514-516)
214. [Fehler][S] `Notify.add` loggt nur beim Throw — Wird die Berechtigung in macOS verweigert (`authorized()` false), verschwindet die Meldung ohne Spur, auch nicht im Fehlerprotokoll. Einmal pro Sitzung „Mitteilungen sind aus" ins Banner (app/Notify.swift:229-232)
215. [Fehler][S] Nachricht an Sitzung scheitert → Text bleibt als Entwurf, aber `message` verschwindet nach 15 s — Fehlerursache nicht mehr nachlesbar; in die Fehler-Liste der Fußleiste/„Letzte Meldungen" schreiben (app/SessionControl.swift:1220-1229)
216. [Fehler][S] `friendlyError` ohne Test für Deutsch/Englisch-Muster mit Teilwörtern — z. B. „code 4013" ist abgedeckt, „status 5xx" nicht (app/MainWindow.swift:1382-1404)
217. [Fehler][S] Offline-Erkennung nur `NWPathMonitor` — VPN verbunden, aber DNS tot zählt als online; Fehlerbanner sagt „Keine Verbindung zu X?" erst nach Timeout (240 s). Kurzer Vorab-Check (HEAD auf api.vercel.com, 3 s) vor dem langen Lauf (app/Store.swift:1088-1119)

## Performance (Main-Thread, Polling, Prozess-Spawns)
218. [Perf][M] `visible` wird in einem Render 8–10× neu berechnet — Filter + Sortierung + `SearchFilter.matches` + `SearchJournal.recent()` bei jedem Zugriff: Kopf (860), Inhalt (1508), Tasten (1659/1756), More-Menü (2214/2228/2241), Footer (2123 über `shownRows`). Einmal pro `itemsVersion`/Suchbegriff cachen (app/MainWindow.swift:270-312)
219. [Perf][S] `RepoGroup.groups(visible)` 5× pro Render — Liste (1639), expandTicked (395), releaseHiddenCursor (1842), toggleCollapsed (2046), More-Menü (2228) (app/MainWindow.swift:395,1639,1842,2046,2228)
220. [Perf][L] Ein einziges `Store: ObservableObject` — Jede Änderung (Haken, Toast, `busyMessage`, Sekundentakt eines laufenden Deploys) rendert `ContentView` komplett; Store in Teil-Objekte (Liste, Queue, Banner, Messages) aufteilen (app/Store.swift:10, app/MainWindow.swift:35)
221. [Perf][M] `Row` ist nicht Equatable und hat ~35 Parameter inkl. Closures — SwiftUI kann Zeilen nicht überspringen; Wert-Struct `RowModel: Equatable` + `.equatable()` (früher angeregt, IDEEN-11 Nr. 41) (app/Row.swift:6, app/MainWindow.swift:2056-2079)
222. [Perf][S] `TimelineView(.everyMinute)` um die ganze `List` — Jede Minute wird die komplette Liste neu gebaut; nur die „vor X Min"-Texte brauchen ihn (kleiner Wrapper-View je Zeit-Text) (app/MainWindow.swift:1635)
223. [Perf][S] `Journal.lastEndedNow()` im Body — Alle 5 s `stamp()` (stat), bei Änderung wird das ganze Journal auf dem Main-Thread geparst; Cache im Hintergrund füllen (app/Row.swift:306-308, app/Journal.swift:367-374)
224. [Perf][S] `UserDefaults.didChangeNotification` feuert bei jedem Schreiben — Sitzungs-Timer schreiben alle 5–20 s (`seen`-Listen), Handler läuft jedes Mal; nur bei Wertänderung schreiben (app/SessionControl.swift:1380,1399, app/Store.swift:803-809)
225. [Perf][M] Pro laufendem Deploy ein `bash`-Prozess alle 6–15 s — `follow` startet `deploys <p> status` (6 s in den ersten 2 Min, danach 15 s); bei 8 parallelen Builds 30–80 Prozesse/Minute. Ein Aufruf `deploys status --active --json` für alle (app/Store.swift:2198-2215,2246-2251, app/StoreTypes.swift:59-63)
226. [Perf][M] Sechs getrennte Timer/Poller — PRsWatch (300 s), ClaudeAccountWatch (120 s), SessionsWatch (60 s), StatusAlerts (120 s/600 s), Speed (30 s), SpeedLive (2 s), Store-Loop (60 s), jeder mit eigener PollPace-Logik. Ein `PollCenter` mit Registrierung, gemeinsamer Pause/Drosselung und Sleep-Behandlung (app/PullRequests.swift:118,363, app/Sessions.swift:97, app/StatusAlerts.swift:74, app/Speed.swift:149, app/SpeedLive.swift:169)
227. [Perf][S] Claude-Konto-Cache per `bash` alle 2 Min — `prs claude --json --cached` liest nur eine Datei; direkt in Swift lesen spart ~720 Prozesse/Tag (app/PullRequests.swift:363-377)
228. [Perf][S] StatusAlerts startet 2 CLI-Läufe alle 10 Min — `guard status` und `nightly status` sind Dateizustände; Dateien per `DispatchSource` beobachten (app/StatusAlerts.swift:74-90)
229. [Perf][M] Prozess-Spawns sichtbar machen — Zähler „Hintergrundläufe pro Minute" (nach Befehl) im Leistungsfenster; Entwickler und Nutzer sehen, was Akku frisst (app/Tool.swift:209, app/PollPace.swift)
230. [Perf][S] Fenster offen → Sitzungsliste alle 5 s per CLI — 12 Prozesse/Minute, auch ohne Änderung; Backoff (5→10→20 s) bei unveränderter Antwort, oder `~/.claude/projects` per FSEvents (app/SessionControl.swift:1046,1326-1335)
231. [Perf][S] `writeSnapshot` läuft auf dem Main-Thread — `makeSnapshot` (alle Items, `Demo.scrub` über alle Items für 10 Nachrichten), `nextScheduled` liest `schedule.json` synchron, `DiskModel.poll()`; schedule-Datei nach mtime cachen, Scrub nur wenn Demo an (app/Snapshot.swift:20-45,95-104)
232. [Perf][S] `SearchFilter.matches` liest `staleDays` pro Zeile aus UserDefaults — bei 300 Projekten und `is:stale` 300 Lesezugriffe pro Tastendruck (app/SearchFilter.swift:12-14)
233. [Perf][S] `hiddenHits` baut `SearchQuery` pro ausgeblendetem Projekt neu — in der Leer-Ansicht (app/MainWindow.swift:1582-1583)
234. [Perf][S] `Tool.run` startet für jede Statusabfrage `/bin/bash script` — bash + jq + curl; für reine Dateileser (`config --json`, `guard status`, `nightly status`) eine Swift-Leseroutine (app/Tool.swift:286-300)
235. [Perf][S] `Log.append` öffnet die Datei pro Zeile — Handle offen halten, nach 64 KB prüfen (app/Tool.swift:581-598)
236. [Perf][S] `durations` schreibt das ganze Dictionary bei jedem Eintrag — `UserDefaults.set(newValue)` für alle Projekte nach jedem Build; Debounce (app/Store.swift:2023-2026)
237. [Perf][S] `Costs`-Dictionary pro Render neu — `Dictionary(store.costs.projects…)` bei jedem Body der Liste (app/MainWindow.swift:1630)

## UX / Bedienung Hauptfenster
238. [UX][S] Stand immer sichtbar — „Stand 14:05 · vor 3 Min" nur als Tooltip am Neu-laden-Knopf; `PollStamp` zeigt sich nur im Sparmodus. Kleine graue Zeitangabe in der Fußleiste, rot nach 2× Intervall (app/MainWindow.swift:909-918, app/PollStamp.swift:33)
239. [UX][M] Fußleiste überfüllt — Bis zu 13 Elemente in einer HStack (Zähler, Sets, Queue, Hidden-Ticks, Freeze, Throttle, Stamp, Kosten, „+N auf Render", Claude-Konto, Stopp, Mehr, Go-live) bei Mindestbreite 680; `ViewThatFits` mit zweiter Zeile oder Überlauf-Menü (app/MainWindow.swift:2106-2183, 443)
240. [UX][S] Kopfzeile überfüllt — Tabs, Konto-Tags, DEMO, Merge-Zähler, Speed, Check-Menü, ChatGPT·Claude, Suche, Hilfe, Typo-Hinweis, Treffer, Filter, Neu laden; mehr in das Falt-Menü (app/MainWindow.swift:812-890)
241. [UX][S] „ChatGPT · Claude"-Knopf lässt sich nicht ausblenden — Kein Deploy-Bezug, nimmt Platz im Kopf; Schalter in Einstellungen oder ins Mehr-Menü (app/MainWindow.swift:830-841)
242. [UX][S] Go-live-Knopf nennt nur die Anzahl — „3 live schalten": Plattform-Aufteilung und Kosten stehen im Footer davor/daneben; im Tooltip „2 Vercel, 1 Render · ≈ $0.40" (app/MainWindow.swift:2166-2181)
243. [UX][S] Toast beim Einzel-Deploy ohne Abbrechen — Bei ≥2 Zeilen gibt es „Alle abbrechen", bei einer nur „in der Zeile abbrechen"; auch hier Undo-Knopf im Toast (app/Store.swift:1851-1861)
244. [UX][S] „Fehlgeschlagene anhaken" nur je Repo — Global fehlt im Mehr-Menü (es gibt „gemergte Fixes anhaken"); Retry aller roten Zeilen in einem Schritt (app/MainWindow.swift:2001-2007, 2214-2220)
245. [UX][S] Sortierung „älteste Wartezeit zuerst" fehlt — `oldestPendingAt` liegt vor und wird für `is:stale` genutzt; als Sortierung anbieten (app/MainWindow.swift:317-323)
246. [UX][S] Suchoperatoren ohne Verneinung — `-is:auto`, `-platform:render`, `!is:pinned`; ohne sie lässt sich „alle außer …" nicht ausdrücken (app/SearchFilter.swift:9-40, app/SavedSearches.swift)
247. [UX][S] Fehlende Operatoren — `is:paused`, `is:staged` (Vercel „Build nicht live"), `is:unread`, `age:>3d`, `cost:>5`; die Daten sind in `Item` (app/Model.swift:316-376, app/SearchFilter.swift)
248. [UX][S] Gespeicherte Suche ist nur Text — Kein Name, kein Tastenkürzel (⌘⌥1…9) und nicht als Tab-Ansicht anpinnbar (app/MainWindow.swift:1969-1978)
249. [UX][S] Typo-Hinweis „Meintest du …" ersetzt per `replacingOccurrences` alle Vorkommen — „is:faild is:faild" oder Teilstrings in Namen werden mit ersetzt (app/MainWindow.swift:852-857)
250. [UX][S] Leerer Zustand „Alles ist live" ohne Zeitpunkt — Wann wurde zuletzt gelesen? „Stand 14:05" unter die Überschrift (app/MainWindow.swift:1589-1593)
251. [UX][S] Banner schließen nur für die Sitzung — GitHub-Hinweis (`githubHintClosed`) kommt nach jedem Start wieder; „Nicht mehr zeigen" mit Wiederkehr nach 7 Tagen (app/MainWindow.swift:959,1220)
252. [UX][M] Mehrfachauswahl per Rahmen/⌘-Klick fehlt — Nur Haken, Shift-Bereich und ⌘A; ⌘-Klick auf Zeile als Auswahl-Toggle ist Mac-Standard und fehlt (app/MainWindow.swift:374-388)
253. [UX][S] Deploy-Reihenfolge nicht sichtbar — Ticks haben keine Nummer; bei Backend/Frontend-Regel (QueueBlock) sieht man erst im Dialog, wer zuerst läuft. Nummer im Haken-Kreis oder in der Bestätigung (app/QueueBlock.swift, app/MainWindow.swift:2056)
254. [UX][S] „Zeigen" bei versteckten Ticks leert die Suche — Erzwingt Kontextverlust; besser Auswahl-Popover (Liste mit Abhaken) statt Suche zu löschen (app/MainWindow.swift:2125)
255. [UX][S] Drag & Drop fehlt — Zeile in die Fußleiste ziehen = anhaken, Projekt auf „Heute Nacht" = einplanen; Pins per Ziehen sortieren (app/MainWindow.swift:2051-2086)
256. [UX][S] Notiz-Alert hat nur ein Feld — Mehrzeilige Notizen/Links lassen sich nicht eintragen; Sheet mit `TextEditor` (app/MainWindow.swift:698-704)
257. [UX][S] Budget-Alert ohne Währung/Beispiel — „USD" als Platzhalter, „1.500"/„1,5" wird geparst, aber der Dialog sagt es nicht; Beispiel „z. B. 25 oder 1.500,50" (app/MainWindow.swift:683-697)
258. [UX][S] Pause-Banner: nur „Fortsetzen" — „Um 1 Std. verlängern" und „Bis morgen" fehlen (app/PauseBanner.swift:17-18)
259. [UX][S] Toast „Suche geleert" mit Undo, aber „Nur Änderungen" ohne — `showWaiting` setzt Filter ohne Undo, wenn die Suche leer war (app/MainWindow.swift:1325-1333)

## Barrierefreiheit
260. [A11y][M] Rotor „Fehlgeschlagen/Wartend/Laufend" für die Liste — `accessibilityRotor` fehlt komplett; VoiceOver-Nutzer müssen alle Zeilen durchlaufen (früher angeregt, IDEEN-11 Nr. 88) (app/MainWindow.swift:1638)
261. [A11y][S] 29 versteckte Buttons als Tastaturkürzel sind für VoiceOver unsichtbar — `accessibilityHidden(true)`; stattdessen echte `.commands`-Menüeinträge (Menü „Zeile"), damit Kürzel auch auffindbar sind (app/MainWindow.swift:1674-1746, 2186-2202)
262. [A11y][S] Go-live-Knopf ohne `accessibilityHint` zum Grund des Deaktivierens — `.help` hilft VoiceOver nicht; Hint „Zuerst Projekte anhaken" (app/MainWindow.swift:2179-2181)
263. [A11y][S] Banner sind lose HStacks — Kein `accessibilityElement(children: .combine)` und keine Überschrift; VoiceOver liest Symbol, Text und Knöpfe einzeln (app/MainWindow.swift:1074-1114,1190-1241,1437-1461)
264. [A11y][S] `ProgressView` im Footer-Button ohne Label — `startingDeploy` zeigt Spinner + Text, VoiceOver bekommt „Fortschritt"; `accessibilityLabel("Deploy startet")` (app/MainWindow.swift:2173)
265. [A11y][S] `DEMO`-Kapsel nur Farbe+Text im Kopf, aber Tooltip der einzige Hinweis, wie man es ausschaltet — Hint ergänzen (app/MainWindow.swift:819-824)
266. [A11y][S] Farbkodierung Banner (rot/orange/grau) — `Differentiate without color`: Symbole unterscheiden sich, aber Hintergrundstärke trägt Bedeutung; zusätzlich Text „Warnung:" in der Beschreibung (app/MainWindow.swift:1002-1009)
267. [A11y][S] Widget-Farben: `Color.blue`/`red` für Status ohne Dark-Mode-/Kontrast-Variante — Nur Text nutzt `warnText/goodText`; `StatusLine` nimmt reines `.blue` und `.red` (widgets/WidgetCommon.swift:136-140)
268. [A11y][S] Meldungen-Popover: `.focusable()` je Zeile ohne `accessibilityElement`-Zusammenfassung — Uhrzeit, Symbol und Text getrennt (app/MessagesPopover.swift:23-25,47-60)
269. [A11y][S] Reduzierte Bewegung: `TimelineView`/`contentTransition(.numericText())` im Widget animiert immer — `accessibilityReduceMotion` im Widget nicht beachtet (widgets/WidgetCommon.swift:123)

## Doppelungen / Aufräumen
270. [Doppel][S] Banner-Styling 9× kopiert — `.padding(.horizontal,12).padding(.vertical,6).background(ground(...))`; ein `BannerStyle`-Modifier (app/MainWindow.swift:416,1095,1114,1203,1223,1239,1461,1479,1502)
271. [Doppel][S] Kopier-Toasts 8× mit gleichem Aufbau — `Pasteboard.copy` + `Toast(text: plural(...) + " copied")`; Helfer `copied(count:noun:)` (app/MainWindow.swift:1790-1925, 2244-2266)
272. [Doppel][S] UserDefaults-Schlüssel als String-Literale — `"sessionNotifications"` allein 6× in SessionControl, `"neutralNotifications"` in Notify/Snapshot/…; Konstanten in `Prefs` (app/SessionControl.swift:1254,1381,1400,1417,1433,1448, app/Notify.swift:32,47, app/Snapshot.swift:73)
273. [Doppel][S] Auth-Fehler-Erkennung an zwei Orten — `Store.isAuthFailure` und `Connection.needsReconnect` / `friendlyError` (401/403) haben eigene Listen; eine Funktion (app/StorePure.swift:55-60, app/MainWindow.swift:1396-1399)
274. [Doppel][S] `Widget`-Texte „Demo"/„Deploy Center" 4× als Literale — in Header, MacLoad, Today; als `Words`-Eigenschaft (widgets/WidgetCommon.swift:96, widgets/MacLoadWidget.swift:116, widgets/TodayWidget.swift:66)
275. [Doppel][S] `Words("Deploy ", "Deploy ")` mit gleichem Text — Sinnlos als Paar (widgets/NextDeployWidget.swift:46)

## Große Dateien aufteilen
276. [Split][M] SessionControl.swift (2395 Zeilen) — `SessionControlText` (Z. 108–1209, reine Textfunktionen) in `SessionControlText.swift`, Store in `SessionControlStore.swift`, View in `SessionControlView.swift` (app/SessionControl.swift:108-1209)
277. [Split][M] MainWindow.swift (2287) — Tastenaktionen (1755-1930) in `ListKeyActions.swift`, Footer (2106-2204) in `MainFooter.swift`, Header (812-891) in `MainHeader.swift`, Notices (944-1116) in `MainNotices.swift` (app/MainWindow.swift:944-2204)
278. [Split][M] Store.swift (2364) — Deploy-Pipeline (`enqueue`, `pump`, `deploy`, `follow`, `ended`, 1738-2294) in `StoreDeploy.swift`, Rollback in `StoreRollback.swift` (app/Store.swift:1738-2294)
279. [Split][S] ContentView hat ~45 `@State`/`@AppStorage` — Deploy-Bestätigungskette (`confirming`, `confirmedAll`, `confirmedKeys`, `confirmedItem`, `retryJob`, `previewAfterConfirm`, `frozenRun`, `freezeReason`, `askingWhy`) in ein `DeployFlow`-Objekt, testbar (app/MainWindow.swift:52-111)
280. [Split][S] ScheduledTasks.swift (1043) — Editor, Presets, Routine-Einrichtung getrennt (app/ScheduledTasks.swift:419-777)

## Tests
281. [Test][M] Deploy-Bestätigungskette ungetestet — `startDeploy`/`deployOne`/`retryRow` liegen im View; nach Extraktion (`DeployFlow`) mit `Tool.testRunner` prüfen: Fenster zu → Grund → `force`, Owner-Check Nein → nichts startet (app/MainWindow.swift:1141-1186,1865-1875)
282. [Test][S] `parseBudget` Grenzfälle: „1.000", „1.00", „0,5", „1,234,567.89", „１２" (Vollbreite) — nur ASCII zugelassen, aber „1.234" bleibt Tausender (app/MainWindow.swift:1120-1138)
283. [Test][S] Widget-Timeline pure testen — `WidgetRefresh` hat Tests; ergänzen: Eintrag bei `nextScheduled.at`, Mitternachts-Eintrag, `validUntil` (shared/WidgetRefresh.swift:25-36)
284. [Test][S] `merge`/`keepsState` Rollback-Fälle: Zeile `.done` + neuer Commit, `.failed` + `anyFailure` anderswo erfolgreich (app/Store.swift:1140-1193)
285. [Test][S] `Notify.quiet`/`repeatWait` über Mitternacht und DST-Wechsel (app/Notify.swift:158-209)
286. [Test][M] Smoke-UI-Test mit Beispieldaten — „Sample"-Fenster (SampleTour) per XCUITest/Accessibility-Snapshot starten, Tab-Wechsel, Suche, Haken, Go-live-Knopf deaktiviert/aktiviert; heute nur swiftc-Unit-Tests (tests/app-tests.sh:20-30)
287. [Test][S] `ToolGate` Fairness/Patience mit Fake-Uhr (app/ToolGate.swift:8-40)
288. [Test][S] `SinceGreen.lastGreen`/`changed` mit temporärem Git-Repo (fixture) (app/SinceGreen.swift:8-37)
289. [Test][S] `Spotlight.entries`-Diff, sobald auf inkrementell umgestellt (app/Spotlight.swift:19-24)
290. [Test][S] `SettingsTransfer.fits` Typ-Grenzen: Bool vs. 1/0, Double vs. Int (app/SettingsTransfer.swift:65-71)

## Sicherheit / Secrets

## Neue Funktionen
297. [Feature][L] Weitere Anbieter in der App — Die CLI kennt Netlify, Fly, Railway u. a., die App zeigt „kommt bald" (`Platform` = nur Vercel/Render, `Platform.allCases` in `autoRefresh`); generische `ProviderRow`-Pipeline mit `deploys <id> json` (app/MainWindow.swift:1529-1542, app/Store.swift:1240, app/Model.swift:9)
298. [Feature][M] Rollback-Vorschau — Vor „Live zurückrollen …" zeigt der Dialog nur einen Satz; Ziel-Deploy (Commit, Zeit, Autor) und was verloren geht (die wartenden Commits) anzeigen (app/MainWindow.swift:788-795, app/Pins.swift)
299. [Feature][S] Bekannt-gut-Marker als Rollback-Ziel — `Remember the live commit as known good` (RowMenu 135) existiert; im Rollback-Dialog als Vorauswahl nutzen (app/RowMenu.swift:135, app/MainWindow.swift:793)
300. [Feature][M] Deploy-Gruppen als Knopf in der Fußleiste — „Als Deploy-Gruppe speichern" gibt es nur im Kontextmenü des Repo-Kopfs; Gruppenliste neben Tick-Sets (app/MainWindow.swift:2033, app/ListExtras.swift)
301. [Feature][M] Pro Projekt „Freeze bis …" — Einzelnes Projekt für N Stunden sperren (Zeile zeigt Schloss, Go-live lehnt ab); `holdRule` kennt Regeln aus der Datei, aber kein Klick im Menü (app/StoreWait.swift:15, app/RowMenu.swift:148-170)
302. [Feature][S] „Seit dem letzten Deploy"-Diff im Bestätigungsdialog — Dateizahl, Migrationen, Env-Änderungen (Risk liefert Dateien) als eine Zeile je Projekt (app/MainWindow.swift:631-646, app/SearchFilter.swift:46)
303. [Feature][M] Nach dem Deploy: Screenshot-Vergleich — `SiteShot.swift` kann Screenshots; vorher/nachher als Paar im Detail (app/StoreSiteCheck.swift:1-40)
304. [Feature][S] „Zuletzt live" Zeitleiste je Projekt — Mini-Sparkline der letzten 10 Builds (Dauer, Erfolg) in der Zeile; Daten liegen in `durations` (nur Dauer) + Journal (app/Store.swift:2020-2057, app/Row.swift)
305. [Feature][S] Menüleisten-Zähler „Kosten heute" — Es gibt waiting/failed/backlog/disk; Kosten der Woche fehlen (app/MenuBarSummary.swift:34-55)
306. [Feature][S] Globale Hotkey „Go live" öffnet Fenster mit vorausgewählten wartenden Projekten (nie Start ohne Dialog) — Palette `⌥⌘K` existiert; Aktion „Wartende prüfen" als eigener Hotkey (app/MainWindow.swift:1694, app/CommandPalette.swift)
307. [Feature][M] Geteilte Fehler-Kurzfassung — „Fehler als Ticket kopieren" (Projekt, Commit, erste Fehlerzeile, Log-Link, maskiert) existiert für Fehler; erweitern um letzte 3 Deploys (app/MainWindow.swift:2262-2266, app/Row.swift:510)
308. [Feature][S] Widget „Fehlgeschlagen" zeigt Autofix-Status — `autofix` im Snapshot ist da; Chip „Claude arbeitet" im Problem-Widget (shared/DeploySnapshot.swift:25, widgets/ProblemWidgets.swift)
309. [Feature][S] Widget-Tap öffnet Projekt direkt im Log — `link(p)` führt zur Auswahl; für `failed` direkt `deploycenter://log?key=` (widgets/WidgetCommon.swift:46-52, app/Notify.swift:322)
310. [Feature][M] Undo-Fenster pro Projekt einstellbar — `undoSeconds` global (Standard 8); kritische Projekte länger (Critical-Flag existiert) (app/Store.swift:1799, app/Store.swift:263)
311. [Feature][M] Suchfeld mit Autovervollständigung für Operatoren — Operatorliste existiert (`SearchQuery.operators`) und der Typo-Hinweis; Popover mit Vorschlägen beim Tippen von `is:` (app/SavedSearches.swift:~60, app/MainWindow.swift:842-857)
312. [Feature][S] Export der Hauptliste als CSV — Markdown gibt es (`ListMarkdown`), CSV für Tabellen/Reports fehlt (app/MainWindow.swift:2251-2255)
313. [Feature][S] „Neu seit gestern"-Markierung — `SeenHeads.isNew` markiert seit letztem Hinsehen; Filter `is:unread` + Tastenkürzel „nächste ungesehene" (app/MainWindow.swift:2078, app/Store.swift)
314. [Doppel][S] Bestehende Obergrenzen prüfen — Meldungen 200 (`Timing.messageLimit`), Bauzeiten je Projekt 5, Prüfpfade 5, Sammel-Meldung 50, gespeicherte Suchen 12; AGENTS.md sagt „keine Limits einführen": mindestens in den Einstellungen sichtbar machen oder aufheben (app/Timing.swift:11, app/Store.swift:2056, app/StoreTypes.swift:70, app/Notify.swift:132)
315. [Test][S] Regel „Texte DE+EN" für widgets/ — `scripts/check-strings.py` prüft `L(en, de)`; Widgets nutzen `Words`/`galleryWords(en, de)`: sicherstellen, dass auch dort Paare geprüft werden (widgets/DeployWidget.swift:72, shared/Words.swift:23)
316. [Perf][S] `Store.maxParallel`/`undoSeconds` lesen bei jedem Zugriff aus UserDefaults — beide in Footer/pump/Queue-Text gerufen (app/Store.swift:1736,1799)
317. [Doppel][S] `noticeWeight` ist toter Code — Die Hinweise werden in fester Reihenfolge angehängt, die Gewichtungsfunktion wird nirgends gerufen; entweder die Banner danach sortieren (Alarm vor Warnung vor Info, auch innerhalb der Anbieter) oder löschen (app/MainWindow.swift:979-985)
318. [UX][S] Ein Schalter für zwei Dinge — `@AppStorage("compactRows")` macht die Zeilen enger UND verschiebt die Tabs in die Fenster-Toolbar (`compactHeader`); wer nur enge Zeilen will, bekommt auch den Tab-Umbau. Zwei Schalter oder Text in den Einstellungen anpassen (app/MainWindow.swift:811, app/Row.swift:63)
319. [Fehler][S] „Abbrechen" erkennt den eigenen Zustand am Text — `state == .running(L("cancelling", …))` bricht still, sobald jemand den Wortlaut ändert; eigener RunState `.cancelling` (app/Store.swift:1995,2002)
320. [Bug][S] Gemeinsame Regel vergleicht Commits nur auf Gleichheit — `DeployRule.changed` nutzt `l != h`; die App kennt für 7- gegen 40-stellige Hashes `Item.sameCommit` (Präfix). Liefert eine Quelle die kurze Form, meldet die iPhone-App „Änderungen" bei einem aktuellen Projekt (shared/DeployRule.swift:30, app/Model.swift:409-412, ios/App/Project.swift:90)
321. [Doppel][S] Zustandslisten dreifach — `DeployRule.buildingStates/failedStates`, `DeployState.known` der App und die Fälle in `Store.ended`/`journalLate` pflegen eigene Listen; `canceled` steht in `failedStates`, wird aber in `failed()` gleich wieder ausgenommen (shared/DeployRule.swift:8-9,22-25, app/Store.swift:975-978,2260-2286)
322. [Feature][S] „Heute Nacht"-Liste — `deployLater` legt mit `deploy-at` einen geplanten Lauf an; im Hauptfenster gibt es keine Liste der geplanten Deploys mit Abbrechen/Verschieben (nur der Daily-Plan im Widget) (app/MainWindow.swift:660-663, app/Snapshot.swift:95-104)
323. [Feature][S] Stumm je Projekt aus dem Zeilenmenü — Der Focus-Filter kann Projekte wählen, aber nur in den Einstellungen; „Meldungen für dieses Projekt aus" im Kontextmenü (app/RowMenu.swift:148-170, app/Notify.swift:148-151)
325. [Doppel][S] Mehrere von Hand gebaute `Process`-Aufrufe neben `Tool.exec` — `ReliefCenter.run` und `SinceGreen.changed` in diesem Teil (ohne Timeout/killTree/Env-Filter), weitere in anderen Dateien; alle auf `Tool.exec` (app/ReliefView.swift:246, app/SinceGreen.swift:21, app/Tool.swift:396)

# 4. CLI (deploys, lib)


## Bugs und Fehlerbehandlung
326. [Bug][S] Tippfehler-Vorschlag kennt keine x-Befehle — `deploys flakey` und `deploys dns-chek` geben kein "Did you mean" (geprüft), nur Case-Labels, Provider, help und version sind Kandidaten; `x_*_main`-Funktionen (`declare -F`) mit einspeisen (deploys:4963-4965)
327. [Bug][S] gh_etag teilt `$f.out` und `$f.out.e` zwischen parallelen Läufen (App-Refresh plus CLI, `status --watch` plus `changed`) — zwei Prozesse überschreiben dieselbe Datei, ein halber Body kann samt ETag in `.body` landen und bleibt bis zum nächsten Push stehen → `$$` in den Dateinamen (lib/ghcache.sh:16-24)
328. [Bug][S] file_lock gibt nach 5 s auf und der Aufrufer schreibt trotzdem (nur beim Journal gewollt) — bei snooze, ignore, star, deploy-at, rules gehen Updates verloren → für Konfigdateien "busy" melden und Exit 1 (deploys:376-383, 12 Aufrufer mit `file_lock … && l=1`)
329. [Bug][S] selfupdate_newer vergleicht mit `[ "$x" -gt "$y" ]` — "1.4.0-beta" oder "2rc1" gibt "integer expression expected" und verschluckt den Vergleich → numerischen Präfix ziehen (lib/selfupdate.sh:15-24)
330. [Bug][S] CI-Filter (Vercel, Netlify, Cloudflare Pages, Render, `DEPLOYS_CI_IGNORE`) gilt nur für `statuses`, nicht für `check_runs` — ein roter Plattform-Check-Run ("Cloudflare Pages", Netlify "Header rules") macht CI rot (Verdacht) → Filter auch auf `.name` und `.app.slug` der Check-Runs (deploys:1243-1247)
331. [Bug][S] watch_stop_all beendet nur zwei Prozessebenen (`pgrep -P` einmal verschachtelt) — vercel-CLI → node → natives Programm bleibt bei Ctrl-C von `watch a --and b` liegen → rekursiv wie `disk_kill_tree` (lib/verify.sh:19-26, lib/disk.sh:190)
332. [Bug][S] Direkte `trap … EXIT` ersetzen den zentralen trap_add-Stapel (`_exit_traps`) — Aufräumer des Aufrufers (z. B. mktemp -d aus all_json) laufen dann nicht (Verdacht, meist nur Hygiene) → trap_fn/trap_add (lib/disk.sh:196,533, lib/diskcompress.sh:79, lib/diskdedupe.sh:108, lib/diskschedule.sh:70, lib/x-worktree-deps.sh:53, lib/autofixlocal.sh:99)
333. [Bug][S] http_call baut den INT/TERM-Trap als Text mit Dateinamen in Einzelquotes — ein TMPDIR mit `'` bricht den Handler, ein Leerzeichen wird nur durch die Quotes gerettet → trap_fn mit Wörtern (lib/http.sh:130-134)
334. [Bug][S] http_trace rechnet Millisekunden aus ganzen Sekunden (`date +%s`), "~3000 ms" ist also gerundet, und nur der letzte Versuch wird gezeigt — curl `-w '%{time_total}'` und eine Zeile je Versuch (lib/http.sh:84-91,139)
335. [Bug][S] Zwei Listen von Optionen mit Wert weichen ab (`--grep`, `--body`, `--header`, `--method`, `--match` nur oben) — `verify web --match --help` liest --help als Flag → eine Variable VALUE_FLAGS (deploys:690 und `args_has` deploys:3107)
336. [Bug][S] `die` leitet Exit 2 aus dem Text ab (`Usage:*|Unknown option*|Unknown command*`), `die_json` den Fehlercode aus Wörtern (`*[Tt]oken*|*401*|*403*` wird "auth") — eine Meldung wie "token usage over budget" wird "auth" → `die_usage`, `die_auth`, `die_conflict` mit festem Code (deploys:432-437, lib/cliout.sh:12-20)
337. [Bug][S] Bei `deploy` und `deploy-changed` gibt `die_json` nie JSON aus (Absicht, weil schon Starts auf stdout stehen) — Skripte sehen bei Fehler stdout leer oder halb → Fehlerobjekt als letzte JSON-Zeile mit `started:[…]` oder auf stderr (lib/cliout.sh:12-15)
338. [Bug][S] An ~74 Stellen steht `x | head -n 1` unter `set -o pipefail` — schreibt `x` nach dem Ende von `head` weiter, endet die Pipeline mit 141 und `v="$(…)"` scheitert unter `set -e` (Verdacht, nur bei großer Ausgabe) → Hilfsfunktion `first_line`, die den Rest mitliest (`sed -n 1p`) (lib/insights.sh:399, lib/team.sh:148, lib/diskworktrees.sh:187)
339. [Bug][S] `ignore` legt `ignored.json` mit `echo '[]' > "$f"` an (nicht atomar) und erzeugt `tmp` vor der Typo-Prüfung — `atomic_write`, `tmp` erst nach der Prüfung (deploys:3870,3886-3890)
340. [Bug][M] `logs --follow` liest jedes Mal nur die letzten `n` (80) Zeilen — bei einem Build mit mehr neuen Zeilen zwischen zwei Abfragen gehen Zeilen verloren ("some lines may be missing") → beim Folgen ein größeres Fenster (n×10) holen oder den Cursor der Plattform (Vercel events `since`, Render `startTime`) (deploys:3818, deploys:1494)

## bash 3.2 und Portabilität
341. [Bash32][S] `check-bash32.py` ist statisch: ein dynamischer Test lädt jede `lib/x-*.sh` und ruft `deploys <x> --help` unter `/bin/bash` 3.2 mit `set -u` (Schleife über `deploys more --json`) — fängt Laufzeitfehler, die die Regex-Regeln nicht kennen (scripts/check-bash32.py:1-40)
342. [Bash32][S] Regeln ergänzen: `${var:offset:length}` mit negativer Länge ist erfasst — aber `printf -v arr[i]`, `${!prefix@}`, `declare -p` mit Ausgabeformat, `[[ $a =~ "$re" ]]` (quotiertes Regex verhält sich in 3.1 und 3.2 anders), `read -a` mit leerem Input unter `set -u` fehlen (scripts/check-bash32.py:25-47)
343. [Bash32][S] Leere Arrays unter `set -u` — 84 `"${arr[@]}"` ohne `${arr[@]+…}`-Schutz; die meisten sind sicher (nie leer), aber ein Linter-Check "Array kann leer sein" (Zuweisung `=()` ohne Append im selben Block) fehlt (lib/clean.sh:112,139,197; lib/diskworktrees.sh:249)
344. [Linux][M] Schlüssel unter Linux — `key_of` fällt nur auf `security` zurück; `secret-tool lookup` / `pass` / `DEPLOYS_KEY_STORE` fehlen, `doctor` meldet aber "ok secret-tool" (deploys:792, deploys:3753; schon in docs/IDEEN-15.md #132 notiert, offen)
345. [Linux][M] `schedule`, `deploy-at`, `prs schedule`, `guard schedule` drucken unter Linux nur eine cron-Zeile — `systemctl --user` Service plus Timer erzeugen und mit `job_off` entfernen (deploys:1887-1899)

## Performance
346. [Perf][S] `deploys completion zsh` braucht gemessen 2,1 s (0,5 s user, 0,8 s sys) — 16× `declare -F | sed` je Provider plus drei grep/sed über `$SELF`; `completion install` schreibt aber `eval "$(deploys completion zsh)"` in `.zshrc`, also +2 s je neues Terminal → statische Datei in `$CONFIG_DIR/completions/` (Schlüssel Version + Providerliste) und `source` der Datei (lib/completion.sh:15-16,37,152-164)
347. [Perf][S] `--version`, `--help`, `help`, `exit-codes`, `completion` laden vorher 60 Libs, 148 x-Dateien und 16 Provider (gemessen 0,2-0,35 s, `bench.sh`: 2× jq, 1× sed) — Fast-Path vor dem Sourcen für `-v/--version/-h/--help` (VERSION lesen, Kopf mit sed) (deploys:591-677,3081-3098)
348. [Perf][M] x-Dateien lazy laden — nur `lib/x-<befehl>.sh` des gewählten Befehls sourcen (alle 148 kosten ≈ 35 ms je Start, die App startet `deploys` mehrmals pro Minute); `more`/`completion` laden alle; der Test "Funktion in zwei Dateien" bleibt (deploys:598)
349. [Perf][M] Nur aktivierte Provider sourcen (16 Dateien, 7900 Zeilen ≈ 55 ms) — `enabled_providers` braucht nur `<p>_meta` → kleine `providers/<p>.meta`-Zeile oder Index, die volle Datei erst beim Aufruf (deploys:659-677,726-748)
350. [Perf][S] `enabled_providers` startet beim Start jq nur wegen `.enabled[]` (bench: `--version` = 2× jq) — mit `read`/Glob-Parsing der einfachen Liste, jq nur bei ungewöhnlichem JSON (deploys:732)
351. [Perf][S] `meta_str`, `key_of`, `key_of_env`, `key_env_names`, `keychain_broken` starten je 3-5 Prozesse (`_meta | grep -Eo | sed | grep -o`) und laufen je Provider in `active_providers` bei jedem `lookup` und in `all_json` — Ergebnis je (Provider, Feld) in Variablen `_META_<p>_<field>` merken (`printf -v`, bash 3.2 ok) (deploys:764-835,755-761)
352. [Perf][M] `key_of` führt `<NAME>_CMD` (z. B. `op read`) bei jedem Aufruf neu aus — die sequentiellen `render_call`-Wege (Seitenweise Liste, `watch` alle 6 s, deploy, logs) rufen ihn je Request (nur die parallele Listenabfrage nutzt eine Schlüsseldatei) → Ergebnis je Lauf merken (Variable bzw. 0600-Datei mit trap_fn) (deploys:781-791, providers/render.sh:72,351-353)
353. [Perf][M] Sechs Provider haben eine eigene curl-Schleife statt `http_call` — kein HTTP-Date-Retry-After, kein `--debug`-Trace, keine INT/TERM-Aufräumung der Temp-Dateien, Render deckelt bei 30 s → auf `http_call` umstellen, ≈ 150 Zeilen weniger (render.sh:61-97, cloudflare.sh:152, coolify.sh:136, digitalocean.sh:117, heroku.sh:72, netlify.sh:140)
354. [Perf][L] Vercel startet für JEDEN Aufruf `vercel api` (Node-Start, geschätzt 0,3-0,6 s, `vercel_api_raw` bis zu 3×) — mit VERCEL_TOKEN oder Keychain-Token direkt `http_call` gegen api.vercel.com (geschätzt 50 ms, Retry/Trace/Masking geteilt), CLI nur als Fallback (providers/vercel.sh:92-150)
355. [Perf][M] `lookup` ohne Treffer in `names.json` fragt alle aktiven Provider nacheinander (`( ${p}_has )` sequentiell, je Vercel geschätzt 0,4 s) — parallel als Hintergrundjobs mit Tempdateien (deploys:872-878)
356. [Perf][S] `lookup` ruft bei jedem Aufruf `jq` auf `names.json` und `sort -u | while … is_enabled` — Namen-Cache im Prozess (`ENABLED_KEY`-Muster) (deploys:853-857)
357. [Perf][S] `with_ci_preview` startet vier `ci_of` und wartet auf die ganze Gruppe (Barriere statt gleitendem Fenster) — ein langsames Repo bremst drei andere → `xargs_par -P 4` (deploys:1530-1536)
358. [Perf][M] CI-Verdikt je (Repo, Sha) kurz merken — `ci_of` macht 2-3 paginierte Aufrufe, `plan` und danach `deploy-changed --when-green` fragen dasselbe zweimal; abgeschlossenes grün/rot ohne laufende Checks 10 min ablegen (deploys:1282-1298)
359. [Perf][M] `open_prs_of` holt bis zu 100 PR-Objekte je Repo nur zum Zählen — ein GraphQL mit Aliassen (`pullRequests(states:OPEN){totalCount nodes{isDraft author{__typename}}}`), 40 Repos je Aufruf, wie schon `x-merges` (deploys:1002-1035, lib/x-merges.sh:51)
360. [Perf][S] `journal_add` startet je Zeile ≈ 9 Prozesse (tail, shasum, cut, 2× perl für af_mask, 3× `$(…)`, jq) — ein perl für Name+Detail, Hash der letzten Zeile in `$f.head` merken statt `tail | shasum` (deploys:1437-1464)
361. [Perf][S] `vuri` startet je URL ein jq (`@uri`) und wird in vercel.sh 6× je Befehl gerufen — reine Bash-Prozentkodierung (providers/vercel.sh:90)
362. [Perf][S] all_json ohne neue Prozesse — je Provider startet ein neues `$SELF` (neu parsen ≈ 0,2 s) statt `( provider_json "$p" )` in einer Subshell; schon in docs/IDEEN-11.md #440 notiert, offen (deploys:1161)
363. [Perf][S] `with_heads` ruft bei jedem Lauf `find … -mtime +7 -delete`, `tmp_sweep` ein `find` — einmal pro Tag über eine Stempeldatei (deploys:1097,343-351)
364. [Perf][S] `now_parts` = `date | tr` (zwei Prozesse) bei jedem `freeze_check` — `date '+%a'` plus `case` für Kleinbuchstaben (deploys:1348-1352)
365. [Perf][M] `all_json` hat keinen kurzen Cache — 38 x-Prüfbefehle rufen es einzeln, `changed`, `plan`, `status` und `morning` je neu → opt-in `DEPLOYS_SNAPSHOT_TTL=30` mit Datei plus Lock, von der App und `site-check`-Läufen nutzbar (deploys:1151-1173)
366. [Perf][S] `echo "$list" | jq …` 196× in `deploys` (with_heads allein 6 Durchläufe über die Gesamtliste, deploys:1083-1135) — ein jq-Programm mit `--slurpfile`, spart ≈ 5 Starts je Aufruf (deploys:1083-1135)
367. [Perf][S] `date +%s` an 198 Stellen als eigener Prozess — `printf '%(%s)T'` wenn bash ≥ 4.2 (Version prüfen, 3.2 behält `date`) (deploys:365,909)
368. [Perf][S] `with_heads` fragt `rate_limit` (`github_budget`) bei jedem Lauf — ein Aufruf ohne Budgetwirkung, aber ≈ 0,3 s → Antwort 60 s in `$CONFIG_DIR/etag` halten (deploys:1093-1095,1206)
369. [Perf][M] `bench.sh` mit N=60 zeigt `list --json` mit 83 jq-Starts (≈ 1,4 je Projekt) — die Pro-Projekt-jq in `provider_json`/`remember_names` zu je einem Lauf bündeln (scripts/bench.sh:1-12, deploys:1142-1146)
370. [Perf][S] `limit_run` startet je `gh api`/`vercel api` ein perl (≈ 8 ms) — für Aufrufe, die ohnehin curl benutzen, `--max-time`; perl nur für gh/vercel (deploys:397-406)

## Secrets-Hygiene

## Einheitliche Flags, Exit-Codes, JSON
380. [Flags][S] Globales `--quiet` gilt in Wahrheit nur für `watch` (einzige Leser: verify.sh:78); Fortschritt auf stderr in `ci_wait`, `follow`, `plan`, `deploy-changed` ignoriert es — eine Funktion `say()` (stderr, respektiert DEPLOYS_QUIET) (deploys:1322)
381. [Flags][S] Opt-in "strikter Modus" — `DEPLOYS_REQUIRE_YES=1` oder Datei `strict-yes`, dann starten `deploy`, `rollback`, `cancel`, `promote`, `vercel unpause` ohne `--yes` nur den Plan (heute starten sie sofort, nur `deploy-changed` verlangt `--yes`; passt zu AGENTS.md für Agenten-Läufe) (deploys:3300,3157-3165, lib/confirm.sh:6)
382. [Flags][S] `--exit-zero` gibt es nur bei manchen Prüfbefehlen (actions-audit, branch-protection, ci-health, domains-expiry) und `--strict` bei anderen — globales `--exit-zero` plus `DEPLOYS_EXIT_ZERO=1` für alle Prüfbefehle (lib/x-actions-audit.sh, lib/x-ci-health.sh)
383. [Flags][M] Format-Optionen gemischt — `--json`, `--csv` (control history, cost-centers), `--markdown`/`--md` (ci-health, deploy-diff), `--format csv|json` (export, digest, notes, savings) → ein Parser `--format text|json|ndjson|csv|markdown` mit Alias-Flags (deploys:684-701, lib/export.sh:20)
384. [Flags][S] `--json` ersatzweise `DEPLOYS_JSON=1` (für Skripte, die Befehle durchreichen) — plus `--no-json` zum Überschreiben (deploys:681,689)
385. [Flags][S] Zeitoptionen uneinheitlich — `--days 90`, `--since 1d`, `--hours 24`, `--min-age 1d`, `--within 30m`; `duration_s` kennt nur `s m h d` (keine Wochen, kein `1h30m`) → ein Parser für alle, `--days N` als Alias von `--since Nd` (deploys:1211-1216)
386. [Flags][S] Auswahloptionen heißen `--only`, `--project`, `--repo`, `--folder`, `--platform` je nach Befehl — Aliase `--project` und `--only` überall gleich, `--platform` immer Provider-ID (deploys:684-701)
387. [Flags][S] Zahlenoptionen prüft jeder Befehl von Hand (`case *[!0-9]*)`, ~40 Stellen mit unterschiedlichen Meldungen) — Helfer `need_int <flag> <wert> [min]` (deploys:3802)
388. [Flags][S] Globales `--jq '<filter>'` (wie `gh --jq`) — filtert die JSON-Ausgabe ohne extra Pipe, praktisch für Shortcuts, Raycast und MCP (deploys:684-701)
389. [Flags][S] Globales `--out <datei>` — schreibt das Ergebnis atomar (`atomic_write`, 0600) statt `> datei`, das bei Fehler die alte Datei leer macht (`export`, `calendar` haben es, andere nicht) (deploys:443-447)
390. [JSON][S] 13 x-Befehle ohne `--json` — ack, attack-mode, comment-live, comments, joblock, maintenance, purge, render-job, render-scale, support, tag-live, traffic, vercel-budget (geprüft per grep) (lib/x-ack.sh, lib/x-purge.sh)
391. [JSON][M] JSON-Schemas: `docs/schemas/<befehl>.schema.json` für jeden `--json`-Befehl — `deploys schema <befehl>` und ein Contract-Test (tests/contract-json.sh deckt nur die App-Aufrufe ab)
392. [JSON][S] Feste Fehler-Codes im JSON (`usage`, `auth`, `not_found`, `network`, `rate_limit`, `conflict`, `readonly`, `frozen`, `damaged_file`) in docs/CLI.md — heute nur `error|usage|auth` (lib/cliout.sh:17-19)
393. [JSON][S] NDJSON-Modus für lange Listen (`journal search`, `timeline`, `export`) — Zeile für Zeile streamen, damit `jq -c` und Skripte ohne Ganz-Puffer arbeiten (docs/IDEEN-15.md #67 nennt nur export)
394. [JSON][S] `--json` für `--version` baut JSON mit printf ohne Escape (`"$(deploys_version)"`), bei einem Versionstext mit `"` wäre es ungültig — `jq -nc --arg` (deploys:3090-3096)
395. [JSON][S] Schlüsselnamen uneinheitlich: `headSha`, `lastSha`, `latestSha`, `liveSha`, `mergedSha` — Namensliste in docs/CLI.md und ein Test, der neue Felder gegen die Liste prüft (deploys:1050-1058,1123-1134)
396. [ExitCodes][M] Exit-Codes je Befehl heterogen (watch 3/4, verify 0-3, ci 0-2, autofix 2-6, self-update 10, window 0-2) — `deploys exit-codes --json` maschinenlesbar plus Konstanten `EX_*` an einer Stelle (deploys:427-441, `deploys exit-codes`)
397. [JSON][S] `deploy-changed --yes --json` um eine Schlusszeile mit Zählern `started`/`failed`/`skipped` ergänzen — damit Skripte "teilweise gestartet" ohne Textsuche erkennen (deploys:53,4361)
398. [ExitCodes][S] `--exit-code` bei `ci --json` ist "immer 0, außer --exit-code" — dieselbe Regel für alle Prüfbefehle (doctor, certs, creds, secrets) dokumentieren und als Tabelle testen (deploys exit-codes, deploys:427-441)

## Hilfetexte
399. [Hilfe][S] `deploys --help` und die Man-Seite nennen die 94 von 148 x-Befehle nicht (dns-check, purge, tag-live, tls-check … geprüft: 0 Treffer in `--help`) — am Ende "Weitere Befehle (deploys more): …" mit Namen in Gruppen (deploys:2-250, lib/help.sh)
400. [Hilfe][S] `<befehl> --help` zeigt nur die Syntaxzeile; Beispiele, Exit-Codes und JSON-Felder fehlen — optionale `# example:`/`# exit:`/`# json:`-Zeilen in der x-Datei und im Kopf (deploys:3111-3120)
401. [Hilfe][S] `deploys help <thema>` — `help env` (Umgebungsvariablen), `help files` (Konfigdateien, deploys:240-257), `help exit-codes`, `help json` statt alles in einem 250-Zeilen-Kopf (lib/help.sh:1-15)
402. [Hilfe][S] Übersicht ohne Befehl nennt `setup`, `more`, `tips`, `where` nicht — erste Schritte als vierte Zeile ("Start: setup | doctor --text | tips") (lib/help.sh; lib/help.sh:6-12)
403. [Hilfe][S] Fehlertext bei falscher Option zeigt die Usage-Zeile, aber nicht "deploys <cmd> --help" — jede Usage-Meldung endet mit "More: deploys <cmd> --help" (z. B. deploys:3308) (deploys:3308)
404. [Hilfe][M] CLI-Meldungen sind nur Englisch (die App ist zweisprachig) — `DEPLOYS_LANG=de` für Fehler und Hinweise, Texte in `lib/i18n.sh`, `scripts/check-strings.py` prüft Paare auch für bash (AGENTS.md "English and German")
405. [Hilfe][S] `deploys more` sortiert alphabetisch — Kategorien (Prüfen, Kosten, Sicherheit, Sessions, Plattform) aus einem 4. Feld der x-command-Zeile würden es nutzbar machen (lib/x-more.sh)

## Shell-Completion
406. [Completion][M] `flags_table`/`subs_table` von Hand (≈ 60 von ~330 Befehlen), x-Befehle ohne Flags → aus den Kopfzeilen `#   deploys <cmd> […]` und den `# x-command:`-Zeilen erzeugen; Test — jede genannte Option kommt vor (lib/completion.sh:43-150)
407. [Completion][S] Werte vervollständigen — `--platform` → Provider, `--only`/`--exclude` → Projektnamen, `--format` → csv|json|markdown, `--type` → cdn|data, `--by` → weekday|hour (lib/completion.sh:115-150)
408. [Completion][S] Completion als statische Dateien ausliefern — Homebrew/Release erzeugt `_deploys`, bash- und fish-Datei statt `eval` zur Laufzeit (scripts/homebrew-formula.sh)
409. [Completion][S] `completion uninstall` — heute gibt es nur `install`, die Zeile muss von Hand aus der rc-Datei (lib/completion.sh:6-29)
410. [Completion][S] Projektnamen kommen aus `$CONFIG_DIR/names`, das nur ein `list`/`changed` füllt; ein neues Projekt fehlt bis dahin — Hintergrund-Refresh bei Tab nach 10 min (`names` älter als TTL) (lib/completion.sh:154-156; ähnlich docs/IDEEN-15.md #77)
411. [Completion][S] zsh mit Beschreibungen — `_describe` aus der `# x-command:`-Zusammenfassung statt nur Namen (lib/completion.sh:160-170)

## Man-Seite und Doku
412. [Man][M] `man/deploys.1` entsteht nur aus `deploys --help` — Abschnitt "EXTRA COMMANDS" aus `deploys more --json` (148 x-Befehle, 94 fehlen) erzeugen (scripts/build-man.py:1-40)
413. [Man][M] Eine Man-Seite je Befehlsgruppe (`deploys-deploy(1)`, `deploys-journal(1)`, `deploys-disk(1)`) aus den Kopfzeilen — wie `git-<cmd>(1)` (scripts/build-man.py)
414. [Doku][S] docs/CLI.md nennt calendar, changelog, claude, cost-centers, joblock, lint, prsusage, support, whatsnew nicht (grep "deploys <name>" ohne Treffer) — `scripts/check-cli-docs.py` auch für `x-command`-Befehle verlangen (scripts/check-cli-docs.py:26-35)
415. [Doku][S] README-CLI.md/.de: Abschnitt "Startzeit und Geschwindigkeit" mit den `bench.sh`-Zahlen (Start, Anzahl API-Aufrufe je Befehl) und `DEPLOYS_PARALLEL` — `DEPLOYS_CLI_TIMEOUT`, `DEPLOYS_FOLLOW_EVERY` (README-CLI.md, scripts/bench.sh:1-12)
416. [Doku][S] Seite "Exit-Codes und JSON-Fehler" — Tabelle und Fehler-Codes an einem Ort, aus der Hilfe verlinkt (docs/CLI.md, deploys:427-441)

## Tests
417. [Test][M] `tests/all.sh` läuft 81 Suiten nacheinander — `--jobs N` mit eigenem `DEPLOYS_CONFIG`/TMPDIR je Suite, Ergebnisse in der Reihenfolge der Liste ausgeben (tests/all.sh:1-35)
418. [Test][S] Schleife über `deploys more --json` — jeder x-Befehl mit `--bogus-flag` muss Exit 2 und eine "Unknown option"-Zeile liefern, mit `--help` Exit 0 (stichprobenhaft an 40 Befehlen geprüft, alle sauber; automatisieren) (lib/x-more.sh)
419. [Test][S] Exit-Code-Matrix: jeder Befehl ohne Argument — Exit ∈ {0, 2}, nie 1 oder eine bash-Fehlermeldung ("line N: 2: project") (deploys:3124-3149)
420. [Test][S] Namen mit Leerzeichen — Anführungszeichen, `--`, Emoji und Umlaut durch `deploy --dry-run`, `watch`, `ignore`, `star`, `snooze` schicken (safe_name/safe_arg deploys:3035-3050 haben eigene Regeln je Befehl) (deploys:3035-3050)
421. [Test][S] Nach `http_call` müssen die INT/TERM-Traps des Aufrufers wiederhergestellt sein (`trap -p` vorher/nachher) — auch nach einem Fehler-`die` (lib/http.sh:130-168)
422. [Test][S] Golden-Test der JSON-Felder von `changed --json`, `status --json`, `plan --json` gegen `shared/DeploySnapshot.swift` (App-Modelle) — der Contract-Test deckt guard/autofix/config/window ab, nicht die Hauptlisten (tests/contract-json.sh:49)
423. [Test][S] DST-Tabelle für `deployat_parse` — `snooze_epoch`, `window_json` (25- und 23-Stunden-Tage, `tz` ändert sich mitten im Fenster) als Datentest statt Einzelfälle (lib/x-deploy-at.sh:30-45, deploys:1333-1344)

## Features
424. [Feature][M] `deploys self-update --yes`: Tarball laden, SHA-256 gegen `checksums.txt` prüfen, atomar austauschen (bei Homebrew/App nur den Befehl nennen) — heute nur `--check` (lib/selfupdate.sh:1-8)
425. [Feature][S] Hooks für `rollback`, `cancel`, `promote` (`pre-rollback`, `post-rollback`, `on-cancel`) — `hook_run` kennt nur pre-deploy, post-deploy, on-failure (geprüft), ein Rollback läuft ohne Hook (deploys:1502-1507,3263-3269, lib/risk.sh:84)
426. [Feature][S] Hook `on-live`/`on-ready`: nach dem Ende von `watch`/`follow` (Phase ready) — `post-deploy` läuft direkt nach dem Start, nicht wenn die Seite live ist (lib/risk.sh:84, lib/verify.sh)
427. [Feature][S] Hooks mit bereinigter Umgebung — `hook_run` vererbt alle Schlüssel (RENDER_API_KEY, VERCEL_TOKEN, `_CMD`) an Skripte → `env -i PATH HOME USER DEPLOYS_*` oder `env -u` der keyEnv-Namen der Provider (lib/risk.sh:106)
428. [Feature][M] Weitere Git-Hosts: Gitea/Forgejo/Codeberg und Bitbucket gelten als `unknown` (`noRepo`, "git host not supported") — Compare-/Status-API von Gitea ist nahezu gleich → githost-Adapter (lib/githost.sh:55-90, docs/GITHOSTS.md)
429. [Feature][S] `deploys alias <name> <befehl…>` — eigene Kurzbefehle und Projektlisten in `aliases.json` (`deploys alias morning-web "watch web --and api"`), mit Completion (deploys:3277-3282, lib/completion.sh)
430. [Feature][S] `deploys cache ls|clear [name]` — Größe und Alter von `etag/`, `names.json`, `render-names.json`, `team-cache/`, Provider-Caches anzeigen und gezielt löschen, statt von Hand in `~/.config/deploys` (deploys:1097, lib/ghcache.sh, providers/render.sh:101-125)
431. [Feature][M] `--timing`: je Aufruf Dauer pro Phase (Start, Provider-Listen, GitHub-Köpfe, CI, jq), Anzahl API-Aufrufe und Subprozesse — baut auf `DEPLOYS_HTTP_TRACE` und `bench.sh` auf; macht Langsamkeiten für Nutzer sichtbar (lib/http.sh:84-91, scripts/bench.sh)
432. [Feature][S] `doctor --net`: Latenz zu api.github.com und jedem aktiven Provider, aktive Proxys (`HTTPS_PROXY`, `NO_PROXY`), CA-Datei (`SSL_CERT_FILE`), DNS-Zeit — für Firmennetze und VPN-Probleme (deploys:3700-3760)
433. [Feature][S] `deploys notify-test` — schickt eine Testnachricht durch `desktop_notify` und `DEPLOYS_NOTIFY_CMD` und zeigt Exit-Code und Dauer (geprüft: gibt es nicht) (lib/cliout.sh:44-66)
434. [Feature][M] Konten-Profile: `--profile work` oder `DEPLOYS_PROFILE` wechselt `CONFIG_DIR` — Keychain-Service (`deploy-center-render@work`) und `gh`-Konto gemeinsam (heute nur `DEPLOYS_CONFIG` und ein Konto je Provider) (deploys:263-281, deploys:792)
435. [Feature][M] `deploys run <datei>` — eine Befehlsliste (eine je Zeile) mit gemeinsamem Lock, Abbruch beim ersten Fehler und einem JSON-Gesamtergebnis; Starts brauchen weiter `--yes` je Zeile (deploys:3277)
436. [Feature][S] `doctor --fix` räumt verwaiste Sperrdateien (`*.lock`, `locks/`, `*.stale.*`) auf und nennt sie vorher — `deploys lock` meint nur Projektsperren (deploys:362-384,901-912, lib/fixes.sh)
437. [Feature][S] `deploys history` kann `--failed`; fehlt — `--result rollback|forced`, `--since 7d`, `--platform`, ebenso für `export` (deploys:53, lib/export.sh:20-23; export-Teil in docs/IDEEN-15.md #67)
438. [Feature][S] `deploys why <project>` bei Fehlschlag um Fehlerart (`error-kind`) — die letzten maskierten Log-Zeilen und den Link zum Build ergänzen, statt nur den Befehl zu nennen (lib/x-why.sh, lib/x-error-kind.sh)
439. [Feature][S] `deploys rollback <project> --to-verified` — zurück auf den letzten Deploy, dessen `verify` laut Journal bestanden hat (deploys:38,3263-3269, lib/verify.sh)
440. [Feature][S] `--force` Starts im Fenster melden — Benachrichtigung über `af_notify` und Zeile im `digest` ("3 forced starts, Gründe …"), heute nur ein Journaleintrag (deploys:1412-1417)
441. [Feature][S] `prompt --format tmux|starship` — `deploys prompt` gibt Text und `--json`; Farbcodes und Konfig-Schnipsel fehlen (lib/x-prompt.sh)
442. [Feature][M] Neue Provider mit "Auto-Deploy aus": Azure Static Web Apps, Google Cloud Run, AWS App Runner, Supabase/Convex Hosting — Vertrag in docs/PROVIDERS.md, je Provider ≈ 300 Zeilen wie `providers/deno.sh` (docs/PROVIDERS.md, providers/deno.sh:1)
443. [Feature][S] `where --json` und `version --json` um `bashVersion`, `perl`, `gitVersion`, `ghVersion`, `curlVersion` ergänzen — `support` hat sie schon, die App und der MCP-Server lesen aber `where` (lib/x-support.sh:28, lib/cliout.sh:84-95)

## Struktur und Wartung
444. [Struktur][L] `deploys` hat 4976 Zeilen, der Befehls-`case` ist ein Block — jeder Zweig als `lib/cmd-<name>.sh` mit `x_<name>_main`, wie die x-Dateien; erlaubt Lazy-Loading und senkt die Größendecke (deploys:3277-4970; scripts/check-size.sh)
445. [Struktur][S] `. file ||. file ||. file` steht an über 40 Stellen (macOS-Lesefehler) — ein Helfer `load_lib <pfad>` (deploys:580-624,3231, deploys:1517-1520)
446. [Struktur][S] `xargs_par` und `par_fn` sind dreifach vorhanden — nur `lib/standalone.sh` (existiert) einbinden (deploys:291-299, lib/http.sh:35-47, providers/render.sh:11)
447. [Struktur][S] Gemeinsame Globale (`json`, `args`, `forced`, `frozen`, `WRITING`, `list`) werden von Libs per `${json:-0}` gelesen, ohne Vertrag — Datei `lib/CONTRACT.md` oder Kommentarblock mit Liste, und ein Test, der neue Globale meldet (lib/cliout.sh:12,38)
448. [Struktur][S] `x-command:`-Kopfzeile bekommt Felder `writes: yes|no` und `json: yes|no`; der Dispatcher ruft `require_write` automatisch für `writes: yes` — heute ruft jede der 23 schreibenden x-Dateien es selbst (ein Vergessen umgeht den Beobachtermodus lautlos) (lib/x-purge.sh:25, deploys:4959)
449. [Struktur][S] Funktionsnamen-Duplikat-Test auch für Variablen (`CI_RULE`, `HEAD_JQ`, `ROOT_DEF` sind globale jq-Programme) — Präfixe `DC_` und ein Test, der doppelte Zuweisungen findet (deploys:948-949,1240)
450. [Struktur][S] jq-Programme als Dateien (`lib/jq/ci.jq`, `risk.jq`, `window.jq`) statt Shell-Strings mit Quote-Zwängen — `jq -f` plus `jq --arg`; testbar mit `jq -n` und Fixtures (deploys:1050,1240,1333, lib/risk.sh:100)
451. [Struktur][S] Mehrfache Sperrvarianten (`file_lock`, `job_lock`, `start_lock`, `ad_lock`, `sc_lock`, `af_lock`, `sc_repo_lock`) — eine Implementierung mit Timeout/Stale-Parametern (deploys:376,901,2025,2253,2295,2594)

## Sicherheit und Sicherheitsnetze
452. [Safety][S] `deploys lock <project> --until <zeit>` und `unlock` existieren; fehlt — `lock --reason` im JSON von `plan`/`changed` sichtbar machen, damit Agenten nicht erst beim Start scheitern (lib/locks.sh, deploys:1387)
453. [Safety][S] `deploy` ohne `--wait` prüft nach dem Start nicht, ob die Plattform den Build wirklich angenommen hat (`3 = id unknown` nur mit `--wait`) — immer kurz auf die Start-ID warten und im JSON `confirmed:true|false` melden (deploys:3364-3380)
454. [Safety][S] `rollback` nennt das Ziel vor dem Start nur mit `--dry-run`; ohne `--yes` startet es sofort (wie `deploy`) — Standard-Zeile "rolling back web: <alt> -> <neu>" auf stderr vor dem Aufruf, damit Skriptprotokolle das Ziel enthalten (deploys:3263-3269)
455. [Safety][S] doctor prüft die Journal-Kette — `journal verify` läuft nur auf Zuruf, `doctor --text` sieht nur, ob `shasum` da ist (deploys:3754, lib/insights.sh:396)
456. [Safety][S] `window.json` mit `tz` unbekannt gibt nur eine Warnung, und das Fenster gilt dann in UTC — ein unbekannter Zeitzonenname sollte `deploy` verweigern (`die`), sonst öffnet ein Tippfehler ein geschlossenes Fenster zur falschen Zeit (deploys:1372-1374)

# 5. Anbieter, Skripte, Build, Release


## Fehler und Robustheit in den Providern
457. [Bug][S] Koyeb: `--argjson a "$all"` wächst je Seite; ab ~128 KiB je Argument (Linux, Docker, Action) "Argument list too long" — Seiten wie Heroku/Firebase in eine Datei und `jq -s` (koyeb.sh:80)
458. [Bug][S] Deno Deploy: gleiche Falle bei `$a + .` über alle Projektseiten (deno.sh:109)
459. [Bug][S] Northflank: Seiten und Projekt-Dienste werden per `--argjson a "$all"` zusammengesetzt, bei vielen Diensten über der Argumentgrenze (northflank.sh:64, 107)
460. [Bug][S] Railway: Projektseiten und Dienste je Projekt über `--argjson a "$all" --argjson b "$d"` — bei 50 Projekten mit Diensten mehrere hundert KB im Argument (railway.sh:117, 132)
461. [Bug][S] GitHub Pages: der Rückgriff auf 30 Runs (je ~5 KB mit `head_commit`/`repository`) geht als `--argjson r "$run"` an jq, ~150 KB, Linux-Fehler nur dort wo es am meisten hilft (CI, Docker) (ghpages.sh:149-154)
462. [Bug][S] Fly.io: `--argjson ms "$ms"` mit allen Machines einer App (Apps mit vielen Machines, config je ~3 KB) (fly.sh:125)
463. [Test][S] Lint-Regel "kein `--argjson X "$var"` mit Variable aus einer API-Antwort in providers/ und lib/" (wie das bash-3.2-Muster in tests/providers/vercel.sh), damit der Fehler in den sechs Dateien nicht zurückkommt (tests/providers/contract.sh)
464. [Test][M] Contract-Fixture "große Antwort": je Provider eine Liste über 300 KB (generiert beim Testlauf, nicht eingecheckt), die Listen, `changed` und `history` ohne Argumentfehler lesen müssen (tests/providers/contract.sh)
465. [Bug][S] Fly.io: `machines/{id}/wait?timeout=60` und curl `--max-time 60` enden gleichzeitig; ein langsamer Start wird als "000, kein Antwort" gelesen und GET wird wiederholt — `HTTP_MAX_TIME=75` für diesen Aufruf (fly.sh:190)
466. [Bug][M] Fly.io: eine App, deren Machines alle per Autostop "stopped" sind (auf Fly normal), erscheint als `paused:true, deployable:false`, und "Deploy" lehnt ab ("no running machine"); `POST /machines/{id}/start` für gestoppte Machines anbieten und nicht "paused" nennen (fly.sh:141, 180)
467. [Anbieter][S] Fly.io: vor dem Neustart `GET /machines/{id}/leases` lesen; hält ein laufendes `fly deploy` die Lease, nicht dazwischen neu starten (fly.sh:185) (API prüfen)
468. [Anbieter][M] Fly.io: Rollback über frühere Machine-Versionen (`GET /apps/{app}/machines/{id}/versions`, `POST /machines/{id}` mit altem Image) statt "cannot roll back from here" (fly.sh:159) (API prüfen)
469. [Feature][S] Fly.io: Image-Tag/Digest der Machine als `lastMsg` neben `release v…`, damit "was läuft" ohne Dashboard sichtbar ist (fly.sh:147)
470. [Bug][S] Render: bei einem Fehler wird der ganze Antwortkörper in die Meldung gedruckt (eine HTML-Seite eines Proxys, mehrere KB); auf 200 Zeichen kürzen wie Netlify/Heroku (render.sh:91)
471. [Bug][S] Render: `render_wait` kappt Retry-After still auf 30 s, `http_call` bricht ab 60 s mit Meldung ab, Heroku ab 60 s; ein Retry-After von 45 s wird auf 30 s verkürzt und läuft in den nächsten 429 — dieselbe Regel wie `http_call` (render.sh:55-56)
472. [API][S] Railway: `Retry-After` und `X-RateLimit-*` werden nicht gelesen, fester Wartewert 2/4 s; Header mit `-D` lesen und wie `http_call` warten, über 60 s melden (railway.sh:58)
473. [API][S] Railway/Heroku/Netlify/Render/Cloudflare: eigener curl ohne `--compressed` und ohne `-A deploy-center-cli` (http.sh setzt beides): größere Antworten, Host kann die Aufrufe nicht zuordnen (railway.sh:56, heroku.sh:55, netlify.sh:121, render.sh:67, cloudflare.sh:153)
475. [API][M] Backoff `try*2` ohne Jitter bei 5xx in allen eigenen Schleifen; vier parallele Listenleser wiederholen im Gleichschritt — `RANDOM`-Jitter wie in `http_call` für 429 (netlify.sh:145, render.sh:81, heroku.sh:79, cloudflare.sh:156, coolify.sh:141, digitalocean.sh:122)
476. [API][M] Adaptive Parallelität: bekommt ein Worker einen 429, `parallel_limit` für den Rest der Liste halbieren (Datei-Flag im Listen-Tempdir); heute läuft jeder weiter mit 4 (lib/http.sh:parallel_limit)
477. [API][M] Seitenobergrenzen (20 Seiten, Netlify/Render 100) durch Wiederholungs-/Cursor-Erkennung ersetzen, wie Deno es schon tut: widerspricht der Regel "keine Caps" und ist uneinheitlich — Railway liefert eine Teilliste mit Warnung, Koyeb/Deno/Firebase/Heroku/Northflank brechen mit Fehler ab, Netlify/Render liefern still Teilliste (koyeb.sh:82, deno.sh:111, firebase.sh:99, heroku.sh:121, northflank.sh:19, railway.sh:115-122, netlify.sh:182, render.sh:111)
478. [Bug][S] Netlify/Render/Railway: wird die Seitengrenze erreicht, endet die Liste mit Exit 0 — Zeilen fehlen, `changed` meldet "alles live" für Projekte, die nie gelesen wurden; mindestens `fetchWarn` oder Exit 1 (netlify.sh:182, render.sh:111, railway.sh:122)
479. [Bug][M] Railway: Umgebungen und Service-Instanzen nur erste Seite gelesen ("cut"-Warnung); ein Dienst in mehr als der ersten Umgebung zeigt die falsche Phase — nachladen wie die Dienste (railway.sh:~140, RAILWAY_LIST_Q)
480. [Anbieter][M] Railway: Project-Access-Token (Header `Project-Access-Token`) neben dem Account-Token zulassen: ein Token nur für ein Projekt, CI-tauglich, kleinerer Schaden bei Leck (railway.sh:key, railway_gql) (API prüfen)
483. [Bug][M] Coolify: der Pin einer Version (`git_commit_sha`) lebt nur in einem trap; bei SIGKILL, Absturz oder Stromausfall bleibt die App für immer auf dem Commit gepinnt und baut jeden späteren Push alt — Pin vorher in eine Statusdatei schreiben, `doctor` meldet "pinned open", `coolify unpin` stellt zurück (Muster `togglesOpen` aus Cloudflare) (coolify.sh:~391-430)
484. [Bug][S] Vercel: `vercel_transient` erkennt `5xx`/`429` als jede Zahl im Fehlertext (`dpl_ab503cd` trifft nicht, `error 5000 ms`/`port 5432` schon); nur `HTTP`/`status`-Kontext (vercel.sh:121)
485. [Feature][M] Vercel: optional direkter REST-Pfad über `http_call`, wenn ein Token bekannt ist (VERCEL_TOKEN/Keychain): kein Node-Start je Aufruf (~0,5 s mal Dutzende Aufrufe je Liste), echte `Retry-After`-Header, `doctor` mit `rateLimit`/`expiresAt` (heute "left out") (vercel.sh:101-115, docs/PROVIDERS.md:99)
486. [Anbieter][S] Vercel: Deployment Checks anzeigen (`GET /v1/deployments/{id}/checks`): ein Deploy "ready", dessen Pflicht-Check rot ist, wird heute nicht erkannt (vercel.sh:status) (API prüfen)
487. [Feature][M] Doppelstart-Schutz am Host: `start_lock` gilt nur auf diesem Mac; vor dem POST den neuesten Deploy lesen und bei `building|queued` desselben Commits ablehnen (`--force` überschreibt) — sonst startet CI + Mac doppelt (render.sh:372, digitalocean.sh:397, netlify.sh:496, koyeb.sh:161, northflank.sh:204)
488. [Feature][M] Unbekannte Host-Zustände sammeln: ein `phase:null` wegen neuem Statuswort (Koyeb `STASHED`, Railway `NEEDS_APPROVAL` …) fällt heute nur auf; Rohwort in `~/.config/deploys/unknown-states.log` (ohne Namen/Schlüssel) und im `doctor` zeigen (koyeb.sh:57-64, railway.sh:RAILWAY_JQ, northflank.sh:82)

## Anbieter: Lücken im Vertrag, die die API schließen kann
489. [Anbieter][M] Netlify `--preview`: Build-Hook akzeptiert `?trigger_branch=<branch>&trigger_title=…` → Branch-Deploy statt "cannot deploy a preview" (netlify.sh:451-452)
490. [Anbieter][S] Netlify: `logs:false` — mindestens `error_message` und `summary.messages` des Deploys als Kurz-Log liefern, das Voll-Log über die Log-Endpunkte prüfen (netlify.sh:641, meta caps) (API prüfen)
491. [Anbieter][S] Netlify: `deploys netlify lock|unlock <site>` (veröffentlichten Deploy sperren = "Stop auto publishing", fängt Push-Builds ohne netlify.toml-Regel ab; heute nur Warnung bei `locked`) (netlify.sh:488) (API prüfen)
492. [Anbieter][S] Netlify: `DEPLOYS_NETLIFY_ACCOUNT=<slug>` begrenzt die Liste auf ein Team (`/{account_slug}/sites`); `/sites?filter=all` liest sonst jede Seite aller Teams (netlify.sh:176)
493. [Anbieter][M] Cloudflare Pages: `retry` eines fehlgeschlagenen/abgebrochenen Deployments (`POST …/deployments/{id}/retry`) und damit Redeploy für Direct-Upload-Projekte, die heute mit "deploy it with wrangler" abgelehnt werden (cloudflare.sh:405, 508) (API prüfen)
494. [Bug][S] Cloudflare Pages: Rollback-Ziel sucht nur in den letzten 25 Produktions-Deployments; liegen 25 neuere kaputte davor, "no earlier good deployment" — weiterblättern (cloudflare.sh:525)
495. [Anbieter][M] DigitalOcean: Laufzeit- und Deploy-Logs (`type=RUN|RUN_RESTARTED|DEPLOY`) wie Render `--runtime`; `logs` kennt nur BUILD (digitalocean.sh:520-560)
496. [Bug][S] DigitalOcean: Rollback prüft nur 20 Deployments und davon 5 Kandidaten; findet es keinen, sagt die Meldung "no earlier deployment" statt "innerhalb der letzten 5" — weiterblättern oder Grenze nennen (digitalocean.sh:473, 484)
497. [Anbieter][M] Koyeb: `--sha`/`--no-cache` über den Redeploy-Körper (`sha`, `use_cache:false`, `deployment_group`), dann `caps.sha:true` (koyeb.sh:152-153, 163) (API prüfen)
498. [Anbieter][S] Koyeb: `cancel` (`POST /deployments/{id}/cancel`) statt "cannot cancel" (koyeb.sh:141) (API prüfen)
499. [Anbieter][M] Koyeb: Build-/Laufzeit-Log über die Log-Abfrage-API statt Verweis auf die Koyeb-CLI (koyeb.sh:143) (API prüfen)
500. [Anbieter][S] Koyeb: Pause/Resume des Dienstes (`/services/{id}/pause|resume`), analog Render `restart|resume` (koyeb.sh:129) (API prüfen)
501. [Anbieter][M] Koyeb: Rollback als Redeploy mit dem Commit des vorigen aktiven Deployments (`definition.git.sha`) (koyeb.sh:142) (API prüfen)
502. [Anbieter][M] Northflank: Rollback als Release eines früheren erfolgreichen Builds (Build-ID im Deployment setzen), `northflank_live_build` kennt ihn schon (northflank.sh:126, 186) (API prüfen)
503. [Anbieter][M] Northflank: Abbruch eines laufenden Builds und Build-Log (`cancel`/`logs` sind `false`) (northflank.sh:185, 187) (API prüfen)
504. [Anbieter][L] Heroku: echter Commit-Deploy über Builds-API (`POST /apps/{app}/builds` mit `source_blob` = GitHub-Archiv-URL) → `--sha` und `--no-cache` ohne CLI; heute nur Dyno-Neustart (heroku.sh meta caps, docs/PROVIDERS.md:247) (API prüfen)
505. [Anbieter][S] Heroku: `Retry-After`-Obergrenze 60 s wie überall, aber der Doctor zeigt `resetAt:null`; `RateLimit-Remaining` bei <10% als Warnung im Doctor (heroku.sh:46-50)
506. [Anbieter][M] GitHub Pages: Seiten im Modus "Deploy from branch" (ohne Workflow) über `POST /repos/{o}/{r}/pages/builds` und `GET …/pages/builds/latest`; heute nur Workflow-Seiten (ghpages.sh:188-221) (API prüfen)
507. [Anbieter][S] GitHub Pages: Rollback durch `POST /actions/runs/{id}/rerun` eines älteren grünen Laufs plus `_rollback_target` für `rollback --dry-run` (ghpages.sh:184)
508. [Anbieter][M] GitHub Pages: Log über `GET /actions/runs/{id}/jobs` und `…/jobs/{id}/logs` (302 auf signierte URL; wie DigitalOcean nur https, ohne Token folgen) (ghpages.sh:185)
509. [Anbieter][S] GitHub Pages: `workflow_dispatch`-Eingaben (`--input key=value`) mitgeben, z. B. `environment`; Dispatch sendet nur `ref` (ghpages.sh:206)
510. [Bug][S] GitHub Pages: nach dem Dispatch wird nur 6 x 3 s auf den neuen Run gewartet; bei ausgelasteten Runnern erscheint er später → "accepted but not listed", `watch` hat keine ID; steigende Wartezeit (3, 3, 5, 8, 10 s) (ghpages.sh:208-212)
511. [Anbieter][M] GitHub Pages: live-Commit aus der Deployments-API der Umgebung `github-pages` lesen statt "neuester erfolgreicher Run" — ein grüner Lauf ohne Deploy-Job gilt heute als live (ghpages.sh:168-176)
512. [Anbieter][M] Amplify: mehrere Regionen (`DEPLOYS_AMPLIFY_REGIONS=eu-west-1,us-east-1`) in einer Liste; heute genau eine `AWS_REGION` (amplify.sh:77-79)
513. [Anbieter][S] Deno Deploy: v1-API gegen das neue Deno Deploy prüfen und `_meta` entsprechend kennzeichnen; die Produktions-Branch-Schätzung (`main`/`master`) braucht dann kein `deno.json` mehr (deno.sh:18, 70-80) (API prüfen)
514. [Anbieter][S] Render und Vercel: `rateLimit` im Doctor (Render sendet `Ratelimit-*`-Header; Vercel über den REST-Pfad), sonst bleibt die Tabelle "left out" (docs/PROVIDERS.md:99, render.sh:519) (API prüfen)
515. [Anbieter][L] Google Cloud Run: Redeploy der letzten Revision/Traffic zurück per Run Admin API v2, Token über `gcloud auth print-access-token` wie Firebase (`_CMD`) (offen: IDEEN-17 #11)
516. [Anbieter][L] Cloudflare Workers (Workers Builds/Versions): Version zurückrollen und Build-Status lesen, `account`-Logik von cloudflare.sh wiederverwenden (offen: IDEEN-17 #11)
517. [Anbieter][M] Azure Static Web Apps und beliebige GitHub-Workflow-Deploys: `ghpages` zu einem allgemeinen Provider `workflow` verallgemeinern (Name, Repo, Workflow, Ref), `ghpages` bleibt Alias (ghpages.sh, offen: IDEEN-6 #365)
518. [Anbieter][M] Scalingo (REST `POST /apps/{app}/deployments`, Token-Tausch gegen Bearer) mit `_history` und Rollback (offen: IDEEN-17 #11)
519. [Anbieter][M] Dokploy (Self-Hosted wie Coolify, `x-api-key`, `application.deploy`/`redeploy`) auf dem Coolify-Gerüst (coolify.sh:105-171, offen: IDEEN-15 #91)
520. [Anbieter][M] Clever Cloud (REST + OAuth1 Token) mit Redeploy und Deployment-Liste (offen: IDEEN-17 #11)
521. [Feature][M] Mehrere Konten je Provider (`deploys providers account add netlify work` → Keychain `deploy-center-netlify-work`, Liste liest alle); Cloudflare/Amplify haben Profile, Netlify/Render/Fly/Heroku nur einen Schlüssel (key_of in deploys, docs/PROVIDERS.md:258-264)
522. [Feature][S] Schlüsselalter: beim `set-key` das Datum der Keychain-Änderung (`security … -g` zeigt `mdat`) lesen; Doctor warnt ab 90 Tagen, wo die API kein `expiresAt` liefert (alle `_doctor`, docs/PROVIDERS.md:89-99)
523. [Feature][M] `deploys providers matrix`: Fähigkeiten-Tabelle aus `_meta.caps` erzeugen und in docs/PROVIDERS.md einsetzen lassen (check-docs), damit die Handlisten (Zeile 5, 60, 243-252) nicht auseinanderlaufen
524. [Feature][M] `deploys <p> selftest` (nur lesend) für jeden Provider: ruft `_json`, `_latest`, `_history` gegen das echte Konto und meldet Feldformen, die `contract.sh` erwartet — früher API-Drift-Alarm als `phase:null` (cloudflare.sh:615 als Vorbild)

## Skripte, Duplikate, Aufräumen
525. [Skript][L] `lib/provider-common.sh`: `*_key`, `*_call`, `*_valid`, `*_set_key`, `*_doctor`-Grundgerüst und das Seiten-Lesen stehen in Fly, Koyeb, Deno, Northflank, Firebase und GitHub Pages fast wörtlich je ~80 Zeilen; ein Gerüst halbiert die Dateien und `new-provider.sh` erzeugt es (koyeb.sh:24-51, northflank.sh:27-53, fly.sh:27-65, ghpages.sh:33-60)
526. [Skript][S] `scripts/new-provider.sh` erzeugt keine Stubs für `_cli_status`, `_history`, `_rollback_target`, `_setup_hint`, `_url --dashboard` und keinen `http_call`-Rumpf; neue Provider starten ohne die Muster der letzten zehn (new-provider.sh:30-40)
527. [Skript][S] `security -i add-generic-password … -w %s` ohne Anführungszeichen (Koyeb, Northflank, GitHub Pages, Deno) vs. mit (Fly): ein Token mit `#` oder `;` könnte abgeschnitten gespeichert werden und "works" melden — Zeichen im Test prüfen und eine gemeinsame `keychain_put <service>` verwenden (koyeb.sh:228, fly.sh:259, ghpages.sh:329)
528. [Skript][S] `scripts/sparkle.sh`: `curl --retry 3` ohne `--retry-all-errors` wiederholt keine Verbindungsabbrüche; release.sh nutzt es (sparkle.sh:26, release.sh:409)
529. [Skript][S] `scripts/precheck.sh`: neun unabhängige Schritte laufen nacheinander (~2 min); parallel starten und gesammelt ausgeben (precheck.sh:15-24)
530. [Skript][M] `tests/all.sh --jobs N`: Suiten laufen sequenziell (jeweils mit eigener `isolate.sh`-Umgebung); je Suite eigenes TMPDIR/CONFIG, Ausgabe gepuffert (all.sh:78-86)
531. [Skript][S] `tests/all.sh --changed`: Kommentar nennt `tests/fixtures` als Auslöser aller Suiten, der `case` nur `tests/lib/*`; Fixture-Änderung läuft nur über suites-map — beides angleichen (all.sh:39-45)
532. [Skript][S] `examples/telegram-waiting-bot.sh`: `--data-binary "${2:-{\}}"` ist genau der bash-3.2-Fall aus docs/PROVIDERS.md:203 (ergibt `{\}`); mit eigener Zeile setzen (telegram-waiting-bot.sh:57)
533. [Webhook][S] Telegram-Bot: bei 429 `parameters.retry_after` lesen statt festem `sleep 10`; `curl -f` verschluckt den Fehlertext (telegram-waiting-bot.sh:57, 62)

## CI-lokal-Gate
534. [CI-lokal][S] `ci-local.sh` prüft die Website im "committed state" (HEAD-Worktree); ein schmutziger Baum in site/ oder docs/ gibt grün ohne Prüfung — Warnung "n Dateien nicht committet, nicht geprüft" (ci-local.sh:19-29)
535. [CI-lokal][S] `ci-local.sh` zeigt Dauer je Schritt und einen Gesamtstand (`ci-step-times.py` gibt es nur für CI) (ci-local.sh:12-15)
536. [CI-lokal][M] `ci-mac-needed.sh` auch lokal nutzen: `ci-local.sh` überspringt Swift-/Mac-Suiten, wenn nur Markdown/Site geändert ist (ci-mac-needed.sh:6-20)
537. [Test][M] Chaos-Modi in `tests/lib/fake-curl.sh` (bisher `401|503|down`): `html200` (Proxyseite mit 200), `truncated` (abgeschnittenes JSON), `ratelimit120` (429 mit Retry-After 120), `slow`; jeder Provider muss dabei mit klarer Meldung enden und nichts schreiben (docs/PROVIDERS.md:302-303)
538. [Test][M] `scripts/record-fixture.sh <provider> <GET-Pfad>`: ruft eine echte Leseabfrage auf, ersetzt Namen/IDs/Domains durch alpha/beta/example und schreibt die Fixture-Datei — löst "braucht ein Konto, um gegen echte Antworten zu prüfen" (IDEEN-17 #8, #11) (docs/PROVIDERS.md:299-301)
539. [Test][S] Test für Seitenfolge je Provider mit zwei Fixture-Seiten und einer Wiederholungsseite (Host ignoriert `page`) — nur Deno hat die Schleifenerkennung (deno.sh:106-110, tests/providers/*.sh)

## Build und Release
540. [Release][S] Entitlement-Prüfung (`get-task-allow` & Co.) und Hardened-Runtime-Prüfung erst nach der Notarisierung (bis zu einer Stunde Wartezeit); vor dem Einreichen prüfen (release.sh:322-331 → vor 274)
541. [Release][S] Vor dem Hochladen die fertige Zip entpacken und `codesign --verify --strict --deep`, `lipo -archs`, `stapler validate` prüfen; heute erst nach Upload im Entwurf (release.sh:335, 394)
542. [Release][M] `notarytool submit` einmal ohne Wiederholung: bricht das Netz beim Hochladen, liegt noch keine `notarize.state`; erst `notarytool history` nach gleicher Prüfsumme fragen, dann einreichen (release.sh:276)
543. [Release][M] `release.sh --verify-feed`: nach dem Merge den Appcast von https://deploycenter.app/appcast.xml laden, neueste Version vergleichen, das Enclosure laden, Länge und EdDSA mit `sign_update --verify`, `stapler validate` prüfen — heute endet das Skript mit Merge-Anleitung und niemand prüft den Live-Feed (release.sh:433-465)
544. [Release][M] Zurückziehen eines schlechten Releases: `appcast.py --remove <version>` und `release.sh --yank vX.Y.Z` (Release auf Entwurf, Eintrag aus dem Feed); es gibt nur Hinzufügen, `--keep` und Ersetzen (appcast.py:112-120)
545. [Release][S] `appcast.py --zip` prüft `LSMinimumSystemVersion`, aber nicht, dass `--length` der echten Dateigröße entspricht und `--url` den Dateinamen der Zip trägt (appcast.py:75-90)
546. [Release][M] `CFBundleVersion` und `sparkle:version` sind die Marketing-Version `x.y.z`; ein Hotfix ohne neue Nummer (neu notarisiert, gleiche Version) wird von Sparkle nie angeboten — fortlaufende Build-Nummer (`git rev-list --count`) als `sparkle:version` (build.sh:281-282, appcast.py:103)
547. [Release][M] `appcast.py`: `sparkle:phasedRolloutInterval`, `sparkle:criticalUpdate`, `sparkle:channel` (Beta), `minimumAutoupdateVersion` (offen: IDEEN-11 #739, IDEEN-6 #659) (appcast.py:101-115)
548. [Release][M] Reproduzierbarkeit: `YEAR` aus `date` und Zip-Zeitstempel machen zwei Builds desselben Commits verschieden; `SOURCE_DATE_EPOCH` aus dem Commit, Zeitstempel in `build/` normalisieren, dazu `scripts/repro-check.sh` (zweimal bauen, CDHash und Zip-Inhalt vergleichen) (build.sh:58, 395; offen: IDEEN-11 #742)
549. [Release][S] Werkzeugkette festhalten: `dist/build-info.json` mit Commit, `swiftc -version`, Xcode-Build, macOS-SDK, Sparkle-Version/-SHA, `npm ls --omit=dev`; Grundlage für jede Reproduzierbarkeit (build.sh:50, release.sh:337)
550. [Release][S] `build.sh` löscht die vorige App sofort (`rm -rf "$BUILD"`) und baut dann; scheitert der Bau, ist auch die letzte gute weg — in `build/.new-$$` bauen und tauschen wie `--install` (build.sh:93-94, 409-418)
551. [Release][S] Nach dem Bau `otool -L` auf alle Mach-O: kein Pfad nach /usr/local, /opt/homebrew oder Xcode; `Sparkle.framework`-Version gegen `SPARKLE_VERSION` (build.sh:183-187, sparkle.sh:10)
552. [Release][S] `npm audit --omit=dev --audit-level=high` für die MCP-Pakete im Release-Lauf (der Server liegt in jeder App) (build.sh:74, release.sh:266)
553. [Release][S] Release-Text nennt `brew install pschmetzer/tap/deploys` fest, der Tap-Name wird zehn Zeilen später aus `TAP_REPO` abgeleitet; bei anderem `RELEASE_REPO` stimmt der Text nicht (release.sh:364, 445)
554. [Release][S] `release.sh --finish --open-pr`: Branch, Commit und `gh pr create` für Appcast und Homebrew-Tap als bestätigter Schritt statt Befehle zum Abtippen (release.sh:459-481)
555. [Release][M] SBOM (`sbom.spdx.json`) und Signatur von `checksums.txt` (minisign/cosign) neben der Prüfsumme, in `install.sh` und `deploys self-update` prüfen (offen: IDEEN-15 #110, IDEEN-11 #737) (package-cli.sh:84-88)
556. [Release][S] CLI-Tarball aus dem Arbeitsbaum (`--ref` leer) ist nicht deterministisch (`tar -cf` ohne Sortierung/mtime); `--sort=name --mtime` oder immer über `git archive` (package-cli.sh:78-79)
557. [Release][S] dSYM/Symbole: `build.sh` kompiliert ohne `-g`, damit lassen sich Absturzberichte nach dem Release nicht symbolisieren; `-g` plus `dsymutil` nach `dist/` (offen: IDEEN-15 #106) (build.sh:139)
558. [Build][M] `build.sh --strict`: Swift-Warnungen als Fehler (`-warnings-as-errors`), im `ci-local --full` und im Release; heute sieht niemand neue Warnungen (build.sh:139)

## Webhooks, Status, Integrationen
559. [Webhook][M] `hooks.d` kennt `pre-deploy`, `post-deploy` (beim Start) und `on-failure` (nur wenn der Start scheitert); neu `post-ready` und `on-build-failed` aus `watch`, wenn der Host fertig/rot meldet (docs/CLI.md:504-526)
560. [Webhook][S] `examples/post-deploy-github-deployment.sh` setzt nur `in_progress`; ohne `post-ready` bleibt die GitHub-Deployment-Karte für immer "in progress" — mit dem neuen Hook `success`/`failure` nachsetzen (post-deploy-github-deployment.sh:22-27)
561. [Webhook][M] Eingehende Webhooks: `deploys serve` (lokal, Token, 127.0.0.1) nimmt Vercel/Render/Netlify/GitHub-Ereignisse mit Signaturprüfung (HMAC) an und ersetzt das 6-s-Polling von `watch` (offen: IDEEN-11 #504)
562. [Webhook][S] `notify.sh`: Format `custom` und Webhook-Ziele mit HMAC-SHA256-Kopf (`X-Deploys-Signature`) signieren, damit Empfänger die Herkunft prüfen können (integrations/notify/notify.sh:37)
563. [Webhook][M] Instatus/Statuspage.io/Better Stack: Komponentenstatus bei fehlgeschlagenem Build setzen (read-only-Statusseite gibt es, Push an fremde Statusdienste nicht) (integrations/statuspage/statuspage.sh)
564. [Webhook][S] Beispiele `post-deploy-sentry-release.sh` (`sentry-cli releases deploys new`) und `post-deploy-grafana-annotation.sh` (HTTP-API) neben den zehn bestehenden (examples/, offen: IDEEN-6 #952)
565. [Webhook][S] Docker-Scheduler führt Jobs nacheinander aus (`cur_job`); ein langer `statuspage`-Lauf (bis 600 s) verschiebt `notify`; je Job ein Hintergrundprozess mit eigener Sperre (integrations/docker/scheduler.sh:161-173)
566. [Webhook][S] Heartbeat `DEPLOYS_PING_URL` meldet nur Erfolg; bei Fehler eines Jobs `<url>/fail` (Healthchecks.io-Konvention) (integrations/docker/scheduler.sh:30)

## Doku und Man
567. [Doku][S] docs/PROVIDERS.md:243-252 "Hosts whose API cannot build" nennt Koyeb `cancel`, `rollback`, `logs` als verweigert; nach Umsetzung der Koyeb-Ideen die Tabelle und `man/deploys.1` neu erzeugen (`scripts/build-man.py`)
568. [Doku][S] Jede Provider-Seite (docs/providers/<p>.md) bekommt "Was die API könnte und wir nicht tun" mit Verweis auf diese Ideenliste, damit Beitragende wissen, wo eine Lücke Absicht ist (docs/PROVIDERS.md:237-256)
569. [Doku][S] docs/PROVIDERS.md nennt Railway "own curl code", aber auch Netlify, Render und Cloudflare-Formulare haben einen; Abschnitt "HTTP calls" ehrlich auflisten (PROVIDERS.md:113-123)

# 6. iPhone, Website, Doku, Tests


## A. Fehler und Widersprüche (zuerst, belegt)
570. [Doku][S] QR-Gültigkeit stimmt nicht — App/PhoneLink lehnen nach 90 s ab (shared/PhoneLink.swift:150), Doku sagt "fünf Minuten" in docs/IPHONE.md:18 und :106, docs/WIDGETS-IOS.md:207, jeweils auch .de.md; "60 Sekunden" sichtbar, dazu 90 s in ConnectMac.swift:94 vereinheitlichen
571. [Doku][S] marketing/FACTS.md ist veraltet — nennt 0.11.0 und "Tag nicht erstellt" (FACTS.md:5,11), VERSION ist 0.17.1; alle Marketing-Texte ziehen daraus Zahlen; Versionszeile per scripts/check-release.py gegen VERSION prüfen
572. [Doku][S] iPhone-Status widersprüchlich — README.md:95/165 und site/index.html:578, site/llms.txt:9, docs/FAQ.md:76 sagen "auf dem Weg in den App Store", ios/AppStore/whatsnew.en.md schon "1.1"; eine Quelle (Statusdatei) und ein Check, der Texte angleicht
573. [Doku][S] docs/IPHONE.md:25 nennt "letzte 15 Deploys" als feste Zahl — im Code ein Default-Parameter (ios/App/Clients.swift:521); Zahl aus einer Konstante in die Doku ziehen oder weglassen
574. [SEO][S] sitemap.xml: alle 499 URLs haben dasselbe lastmod (2026-12-14, site/sitemap.xml:3ff.) — Google ignoriert dann lastmod; lastmod aus dem Git-Datum der Quelldatei je Seite (scripts/build-docs.py / indexnow-urls.py)
575. [SEO][M] Alle 162 Guides/Blog/Vergleiche teilen dasselbe og:image (img/og.png, site/guides/*/index.html:27) — je Seite ein generiertes OG-Bild (Titel, Icon) per Skript aus dem Titel, damit Links in Slack/X unterscheidbar sind
576. [Web][S] site.webmanifest:10 hat `display: browser` — kein PWA-Nutzen; `standalone` plus `shortcuts` (Rechner, Guides) oder Manifest ganz weglassen
577. [Test][M] Suite-Namen nach Entstehungsrunde statt Thema (tests/round8-tests.sh, round9, round12, welle10, cli-r33 … cli-r43, tests/x/ideen15-b1.swift, backlog-g-notify.swift) — nach Thema umbenennen und in suites-map.txt gruppieren; wer ein Verhalten ändert, findet sonst den Test nicht
578. [Test][S] tests/control-tests.sh:155-161 prüft per `pgrep -f "sleep 600; true"` — trifft bei parallelen Läufen fremde Prozesse und hängt an festen `sleep 1.5/0.5` (:43,:160); Marker mit eindeutiger PID-Datei statt pgrep -f und Warten auf Bedingung statt Schlaf

## B. iOS: Benachrichtigungen und "Push"
579. [iOS][L] Optionales selbst gehostetes Relay für echte Pushs [IDEEN-11 #551] — kleiner Worker nimmt Vercel/Render-Webhooks, schickt APNs; ohne "Server von uns" und löst die 20-min-Untergrenze (DeployCenterApp.swift:113) und iOS' freie Hintergrundlaufzeit
580. [iOS][M] Live Activity per Push aktualisieren — `pushType: nil` (LiveDeploy.swift:26,36) heißt: Aktivität steht, sobald die App suspendiert wird; mit `.token` plus Relay (oder Mac als Sender) bliebe sie bis "live" aktuell
581. [iOS][S] "Zeitkritisch" für fehlgeschlagene Produktions-Builds als Option — Notes.swift:57 kennt nur .active/.passive; `.timeSensitive` hinter eigenem Schalter in Einstellungen, damit rote Builds den Fokus durchbrechen
582. [iOS][M] Ursache in der Fehler-Benachrichtigung — Note sagt nur "X fehlgeschlagen" (PhoneStore.swift:1000ff.); im Hintergrundbudget (22 s, DeployCenterApp.swift:121) die erste Fehlerzeile + FailureHint.hint lesen und als zweite Zeile anhängen (maskiert, nur wenn "Namen verbergen" aus)
583. [iOS][S] Aktion "Log ansehen" statt nur Öffnen/Heute stumm (Notes.swift:14-24) — springt direkt zur Fehlerzeile im Build-Log
584. [iOS][S] Aktion "Dieses Projekt stumm" an der Mitteilung — heute nur "Heute stumm" für alles (Notes.swift:16); Einzelstummschaltung ist nur in den Einstellungen
585. [iOS][M] Fokus-Filter (SetFocusFilterIntent) [IDEEN-11 #546] — im Fokus "Arbeit" Hinweise, in "Frei" nur rote Builds; die Mac-App hat es schon (app/FocusFilter.swift, tests/x/focus-filter.swift)
586. [iOS][S] Zusammenfassung zu fester Uhrzeit statt Dauerbeschuss — "Morgens: 3 warten, 1 fehlgeschlagen" als geplante lokale Notiz (UNCalendarNotificationTrigger), Mac hat `deploys morning`
587. [iOS][S] Ruhezeiten auf dem iPhone — Quiet Hours der CLI (`quiet-hours`) als Zeitfenster in Einstellungen, in dem notifyChanges (PhoneStore.swift:992) nichts postet außer rote Builds
588. [iOS][S] Hintergrundintervall adaptiv — fest +20 min (DeployCenterApp.swift:113) auch nachts; tagsüber 15 min, nachts/ohne Änderung länger, bei laufenden Builds so früh wie iOS erlaubt [IDEEN-15 #34 teils]
589. [iOS][M] Meldung "Build seit 30 Minuten in der Warteschlange" — Vercel-Queue-Alarm lokal erkennen (Status QUEUED/INITIALIZING zu lange) und einmal melden

## C. iOS: Live Activities und Dynamic Island
590. [iOS][S] Live Activity für Fremd-Builds automatisch bei App-Öffnen/Hintergrundlauf [IDEEN-11 #584 teils] — ein laufender Build einer Push-Kette bekommt heute nur über "Verfolgen" eine Aktivität
591. [iOS][M] Live Activity auf der Apple Watch (Smart Stack) — `supplementalActivityFamilies([.small])` in widgets/LiveActivityWidget.swift:18ff. liefert die Aktivität ohne eigene Watch-App [IDEEN-11 #582]
592. [iOS][S] ETA in der Live Activity — Mac hat `deploys eta` (tests/x/deploy-eta.swift); iPhone zeigt nur Uhr/Fortschritt; Median der letzten 5 Builds aus HistoryCache als "ca. 40 s"
593. [iOS][S] `AlertConfiguration` bei Ende — LiveDeploy.swift:72 beendet mit staleDate, aber ohne Alert; ein fehlgeschlagener Build soll die Aktivität kurz aufleuchten lassen und Ton geben
594. [iOS][S] Live Activity für Rollbacks farblich/wortlich anders (rollback-Flag ist da, LiveDeploy.swift:24) — dazu Symbol und "Zurückgerollt auf <sha>" im Endzustand
595. [iOS][M] Mehrere gleichzeitige Aktivitäten bündeln — iOS erlaubt wenige; ab der zweiten Aktivität automatisch die Batch-Aktivität (startBatch, LiveDeploy.swift:33) nutzen statt Fehler zu schlucken (`try?` schluckt Request-Fehler)
596. [iOS][S] Fehler von `Activity.request` anzeigen — `try?` (LiveDeploy.swift:26) verschweigt, wenn Live Activities in iOS aus sind; in Einstellungen "Live Activities sind in iOS ausgeschaltet" mit Link in die iOS-Einstellungen

## D. iOS: Widgets, Steuerelemente, StandBy
597. [iOS][M] Projekt-Widget mit wählbarem Projekt (AppIntentConfiguration mit EntityQuery) — FilterIntent (FilteredWidget.swift:16) filtert nur Plattform/Fehler; ein Widget "Atlas: live seit 2 h, 3 warten" je Projekt
598. [iOS][S] StandBy/Nachtmodus — `widgetRenderingMode` wird nirgends geprüft [IDEEN-11 #591 teils]; in .accented/vibrant rot nur über Form/Symbol, nicht Farbe (widgets/DeployWidget.swift:52)
599. [iOS][M] Interaktives Widget "Neu laden" — Button-Intent im Widget (AppIntent mit Button), liest die Liste im Widget-Prozess ohne App zu öffnen; heute aktualisiert nur App/Hintergrund (PhoneStore.swift:963-975)
600. [iOS][S] Widget-Timeline mit Relevanz — `TimelineEntryRelevance` für Smart Stack: rotes Projekt/laufender Build schiebt das Widget nach oben (widgets/ProblemWidgets.swift:14)
601. [iOS][S] Lock-Screen-Widget "Zeit seit letztem Deploy" (accessoryCircular, Gauge) — NextDeployWidget kennt nur .accessoryInline (NextDeployWidget.swift:18)
602. [iOS][S] Steuerelement "Alle laden + Live Activity zeigen" — Controls (MoreControls.swift:51) können Refresh, aber nicht "Folge dem Build von Projekt X"
603. [iOS][S] Steuerelement für Aktionstaste mit Bestätigungs-Intent "Letzten Fehler anzeigen" — öffnet direkt das Log des zuletzt roten Projekts
604. [iOS][M] Widget "Sparkline der Deploys der Woche" — Tage mit Deploys/Fehlern aus HistoryCache; liefert die "Woche in Zahlen" auch ohne Mac
605. [iOS][S] Einheitliche Barrierefreiheit der Widgets — `accessibilityLabel` je Zeile (Wort statt "3●") in widgets/SystemViews.swift prüfen; scripts/check-a11y.py gilt nur für die Website

## E. iOS: Siri, Kurzbefehle, Spotlight
606. [iOS][M] Intent "Jetzt neu lesen und sagen" — Intents lesen nur den letzten Stand (Intents.swift:3-4, Spoken.last()); `RefreshAndAskIntent` mit Netzlesen und 10-s-Limit für Automationen
607. [iOS][S] Intent "Ist <Projekt> live?" mit AppEntity-Parameter und Wert (Bool/Text) für Kurzbefehle — OpenProjectIntent (:83) öffnet nur die App
608. [iOS][S] Intents geben strukturierte Werte zurück — WaitingIntent liefert Int (:15ff.), FailuresIntent und LiveTodayIntent nur Text (:33, :47); Liste der Projektnamen/Anzahl für "Wenn Fehler > 0, dann …"
609. [iOS][M] Intent "Build verfolgen" (startet Live Activity für den laufenden Build) — `LiveActivityIntent` ohne Deploy, ohne Face ID
610. [iOS][S] Snippet-View für Siri-Antworten (`ShowsSnippetView`) — heute nur Text; kleine Karte mit Zeilen und Farben
611. [iOS][S] Kurzbefehle-Galerie: fertige Beispiele in docs/IPHONE.md (Automation "Wenn ich nach Hause komme: Fehler vorlesen", "Jeden Morgen 8:00 Wartendes")
612. [iOS][S] Siri-Vorschläge/Spenden — `IntentDonationManager` nach "Deploy vorbereitet"; Vorschläge im Sperrbildschirm zur Tageszeit, in der der Nutzer meist deployt
613. [iOS][S] Intent "Deploy-Fenster / Freeze fragen" — liest `freeze`-Zustand aus dem Mac-Autopilot (AutopilotCard.swift) und sagt "Freitag-Sperre bis Montag"

## F. iOS: Apple Watch, iPad, Mac, Vision
614. [iOS][L] Watch-Komplikation und -App (Zahl wartender PRs, rote Builds, Freigabe mit Bestätigung) [IDEEN-6 #520/#888, IDEEN-9 #62 bewusst nicht] — erst Smart-Stack-Live-Activity und Widget-Familien (accessoryCorner/Circular) ohne Watch-Target prüfen; WatchConnectivity nur für Schlüssel nicht nötig, Snapshot-Datei genügt
615. [iOS][M] iPad: Mehrspaltige Übersicht mit Pointer-Hover und Kontextmenüs — Views.swift hat NavigationSplitView; Hover-Effekte, `.keyboardShortcut`s und "Drag & Drop eines Projekts in Notizen/Mail" fehlen [IDEEN-… Drag teils]
616. [iOS][M] "Designed for iPad" auf dem Mac / Mac Catalyst prüfen — iOS-App würde auf Apple-Silicon-Macs laufen; Schlüssel-Handoff per iCloud existiert, Mac-App hat aber alles; nur sinnvoll als Test der Layout-Regeln
617. [iOS][S] Handoff Mac ↔ iPhone (NSUserActivity "Projekt X ansehen") [IDEEN-… 2 Treffer] — Mac-Detail auf dem Dock, iPhone-Detail öffnet dasselbe Projekt
618. [iOS][S] Stage-Manager-Fenster je Projekt (WindowGroup mit Projektschlüssel) — "openKey" wird im Store geteilt [IDEEN-15 #14 Bug-Variante]

## G. iOS: Hosts, Funktionen, Daten
619. [iOS][L] Weitere Hosts auf dem iPhone — ProviderKind kennt nur Vercel und Render (ios/App/Project.swift:5); Netlify und Cloudflare Pages (Mac hat 16 Anbieter, providers/) mit je eigenem Client und Schlüsselfeld
620. [iOS][M] Zeitplan/Deploy-Fenster respektieren — Mac-Regel "Deploy-Fenster/Freeze" (docs/SAFE-DEPLOY.md) auf dem iPhone beim Bestätigen anzeigen: "Freitag nach 16 Uhr: wirklich?" nur Warnung, kein Limit
621. [iOS][M] Risiko-Hinweis vor dem Deploy — `deploys risk` der CLI; auf dem iPhone aus den wartenden Commit-Titeln (pendingTitles, Demo.swift:19) einfache Hinweise: Migration, .env, Lockfile
622. [iOS][M] Vorschau-URL/Preview-Deploys sehen und teilen — Vercel-Previews der wartenden PR-Branches mit Link (Preview-Liste fehlt in ProjectDetail.swift)
623. [iOS][S] Pull-Request-Liste je Projekt — nur Anzahl (openPRs, Demo.swift:19); Titel, Autor, CI-Status der wartenden PRs, Link zu GitHub
624. [iOS][S] Eigene Notizen je Projekt (z. B. "nicht freitags") — lokal, mit Hinweis beim Deploy-Dialog; `deploys notes` existiert in der CLI
625. [iOS][S] Einstellungen exportieren/importieren ohne Schlüssel (Pins, Stummschaltung, Filter) — iCloud-KeyValueStore für Pins [IDEEN-… 2 Treffer] oder Datei; heute gehen Pins "mit Alle Schlüssel entfernen" verloren
626. [iOS][S] Pins zwischen iPhone und iPad synchronisieren — NSUbiquitousKeyValueStore wird nirgends genutzt (0 Treffer); Pins und stumme Projekte sind pro Gerät
627. [iOS][S] Sortierung wählbar — Liste folgt festen Gruppen (Project.swift DeployRule); "nach Name / zuletzt aktiv / meistes Wartendes" im Menü
628. [iOS][S] Mehrfachauswahl für "Heute ausblenden/Pinnen/Deployen" — heute nur Einzelzeilen und "Alle deployen"
629. [iOS][M] Offline-Ansicht des letzten Build-Logs — Log wird beim Öffnen geladen (DeployHistory.swift); letzte Fehlerlogs maskiert und gekürzt lokal ablegen (Datenschutzklasse wie HistoryCache)
630. [iOS][S] Teilen der Zusammenfassung "Heute" als Text/Bild — ShareLink existiert nur für den Fehler (DeployHistory.swift:170); Wochenbericht-Karte wie `deploys savings-card --svg`
631. [iOS][M] Kosten-Seite auf dem iPhone — Vercel-Usage-API (Build-Minuten, Ausgaben) und Ersparnis; heute kommt Ersparnis nur vom Mac (PhoneStore.swift:949-952)
632. [iOS][S] "Neuer Deploy seit ich hinsah" Marker — "Seit deinem letzten Besuch: 2 neu live, 1 rot" als Kopf der Liste (lastSeenAt)
633. [iOS][S] Zweiter Faktor für Rollback ("Zwei-Personen-Regel" des Teammodus) anzeigen — Mac hat sie; iPhone soll den Hinweis "braucht zweite Freigabe" nennen statt zu scheitern

## H. iOS: Onboarding, Lokalisierung, Barrierefreiheit
634. [Onboarding][M] Geführter Einstieg statt eines Begrüßungsbildschirms — Overlays.swift:78 listet vier Knöpfe; Schrittfolge: Mac verbinden (Passwörter in iCloud prüfen) → Test der Verbindung → Widgets hinzufügen → Benachrichtigungen; mit Fortschritt
635. [Onboarding][S] "Token-Berechtigung prüfen" vor dem Speichern — Vercel-Token ohne Team-Scope scheitert erst beim Laden [IDEEN-15 #13 teils]; Test-Knopf zeigt Konto/Team schon nach Eingabe, mit Fehlertext statt 403
636. [Onboarding][S] TipKit-Hinweise — Wischen für Pin/Deploy, Langdruck-Menü, Widgets (0 Treffer in IDEEN/Code); je ein Tipp, einmal, abschaltbar
637. [Onboarding][S] Widget-Hinweis nach erster Verbindung — "Füge das Widget hinzu" mit Bildschirmanleitung; Widgets zeigen sonst ohne App-Start nichts
638. [Onboarding][S] Demo-Rundgang — Demo (Demo.swift) mit 6 Projekten hat keine Anleitung "tippe auf Atlas, das Log zeigt den Fehler"; Karte mit 3 Schritten im Demo-Modus
639. [Lokalisierung][M] Weitere Sprachen: Französisch, Spanisch, Japanisch — Localizable.xcstrings hat nur en/de (ios/App/Localizable.xcstrings:2); App-Texte kommen aus `L("EN","DE")`, also ist ein Wechsel auf echte String-Kataloge pro Sprache nötig
640. [Lokalisierung][M] `L("EN","DE")`-Muster durch String Catalogs ersetzen — Übersetzer können ohne Swift arbeiten; scripts/export-strings.py/import-strings.py existieren, CONTRIBUTING.md:141 beschreibt es
641. [Lokalisierung][S] Zahlen/Datum/Relativzeit nach Gerätesprache statt App-Sprache wählbar — App-Sprache vs. Region (z. B. Deutsch + 12-Stunden-Uhr); heute alles aus `appLanguage`
642. [Lokalisierung][S] App-Store-Texte in Französisch/Spanisch für Auffindbarkeit — ios/AppStore/ hat nur en.md/de.md; Keywords (en.md:52) je Markt
643. [A11y][S] Reduzierte Bewegung für Fortschritt/Live-Activity — `accessibilityReduceMotion` kommt in ios/App nirgends vor (0 Treffer); `withAnimation` (DeployHistory.swift:168) und Fortschrittsbalken prüfen
644. [A11y][S] Voice-Control-Namen und Rotor — Zeilenaktionen sind VoiceOver-Aktionen; `accessibilityInputLabels` für "Deploy Atlas" und Rotor "Nur Fehler"
645. [A11y][S] Hoher-Kontrast- und Farbenblind-Modus — Farben (Contrast.swift) erfüllen 4,5:1; zusätzlich nie Farbe allein: Symbol/Wort je Zustand (Widgets: nur .widgetAccentable)
646. [A11y][S] Tastaturbedienung auf dem iPad vollständig — ⌘R/⌘D/⌘, vorhanden (DeployCenterApp.swift:20); fehlt: ⌘F Suche, ⌘1–4 Filter, ⌘[ zurück, ⌘P Pin; Menü "Tastaturkürzel" in Einstellungen
647. [iOS][S] Haptik je Ergebnis (Erfolg/Fehler/Warnung) — `.sensoryFeedback` nur bei Meldungen (Views.swift:178); Deploy-Start, Face-ID-OK, Rollback getrennt

## I. iOS: Sicherheit und Datenschutz
648. [Datenschutz][S] Datenschutz-Manifest und App-Store-Datenschutzangaben je Release automatisch gegen Code prüfen — ios/Tests/check-privacy.py prüft Required-Reason-APIs; zusätzlich: jede `URLSession`-Zieldomain gegen eine Whitelist (vercel/render/github) in Tests
649. [Datenschutz][S] Schlüssel-Zugriff "nur bei entsperrtem Gerät" als Option — Keychain.swift:35 nutzt AfterFirstUnlock (Widgets/Hintergrund brauchen das); Schalter "Strenger Schutz" schaltet Hintergrund bewusst ab [IDEEN-15 #43]
650. [Datenschutz][S] Bildschirmaufnahme-/Screenshot-Hinweis im Log — Log ist maskiert (LogMask.swift); bei `isCaptured` Namen schon verborgen (Overlays.swift), zusätzlich Teilen-Blatt-Warnung wenn Nutzer nicht-maskiert kopiert
651. [Datenschutz][S] LogMask um neuere Token-Formate erweitern [IDEEN-15 #44] — vcp_/vci_/vca_/vcr_, GitHub `github_pat_`, Render `rnd_`, Stripe `rk_`; Fixtures ios/Tests/fixtures/mask-in.txt erweitern und mit scripts/check-secrets.py abgleichen
652. [Datenschutz][S] "Daten dieser App" Seite in den Einstellungen — zeigt, was lokal liegt (Verlauf-Cache, Snapshot, Pins) mit "Cache leeren"; Datenschutz-Doku docs/SECURITY-MODEL.md:24 nennt es nur in Prosa

## J. Website: SEO und Struktur
654. [SEO][S] `lastmod` pro Seite (s. A) plus `<xhtml:link rel="alternate" hreflang>` in der Sitemap — heute 0 xhtml:link (site/sitemap.xml); Sitemap-Alternates helfen bei 134+134 gespiegelten Guides
655. [SEO][S] BreadcrumbList nur auf einer Beispielseite geprüft (site/guides/save-build-minutes/index.html: 1 Treffer) — für alle Guides, Vergleiche, Blog und DE-Pfade erzwingen in scripts/check-site.py
656. [SEO][S] Pro Seite `dateModified` aus Git statt Build-Datum — in JSON-LD; sichtbar "Zuletzt geprüft: 2026-12-14" auf Guides, die Befehle enthalten
657. [SEO][M] Eigene Seite "Was ist neu" / Changelog auf der Website [IDEEN-… 1 Treffer] — aus CHANGELOG.md generiert (RSS/Atom), je Version eine Anker-URL; heute nur GitHub-Releases
658. [SEO][S] Roadmap-Seite aus dem README (README.md:160-170 "Not planned"/Checkliste) — mit Begründung "warum nicht", verlinkbar
659. [SEO][M] Vergleichsseiten zu Wettbewerbern im Namen: "Vercel Deploy Hooks vs Deploy Center", "Netlify Build Hooks", "Cloudflare Pages Direct Upload", "GitHub Environments mit Reviewer-Freigabe", "Vercel Spend Management" besteht (compare/) — bestehende neun Seiten decken Tools, nicht Hosts
660. [SEO][M] Vergleich "Jenkins/CircleCI/GitLab CI Gating vs Deploy Center" und "Argo CD/Flux" für Kubernetes-Leser — compare/ hat nur GitHub Actions und Vercel/Render-Gating
661. [SEO][S] FAQ-Seite als eigene URL mit allen 13 Fragen (site/index.html:45, FAQPage nur im Home-JSON-LD) — Antwortboxen für lange Suchanfragen; FAQ bleibt dort, jede Frage ein Anker
662. [SEO][S] Vergleichsseiten im Sitemap-Bündel mit `priority` nicht nötig, aber interne Links: Von jedem Guide "Verwandte Anleitungen" automatisch aus Tags (heute Handpflege, site/guides/*/index.html Fußbereich)
663. [SEO][S] SoftwareApplication-Schema für die iPhone-App (applicationCategory "DeveloperApplication", operatingSystem iOS) und `MobileApplication`, sobald im Store — Home hat zwei SoftwareApplication (site/index.html:43), keine Store-URL
664. [SEO][S] `llms.txt` ist 57,9 KB (site/llms.txt) — Kurzfassung `llms.txt` (unter 10 KB) plus `llms-full.txt`; Agenten laden die kurze zuerst
665. [SEO][S] `rel="me"`/Autorenseite für E-E-A-T — Impressum nennt die Person; Autor-Markup (Person) auf Blogposts mit Link zu GitHub-Profil
666. [SEO][S] Interne Suchseite crawlbar machen — /docs/search-index.json ist per robots.txt gesperrt (site/robots.txt:4), Suche nur per JS; `SearchAction` im WebSite-Schema ergänzen, wenn es eine URL `/search/?q=` gibt
667. [SEO][M] Tote Ankerlinks und `#`-Ziele je Sprache prüfen — scripts/check-links.py prüft Dateien; Anker (#faq-iphone) und Überschrift-IDs in DE/EN synchron halten
668. [SEO][S] Hreflang auch für Blog-Index und Presse — Home hat es (index.html:15-17); stichprobenartig alle Paare in check-site.py (Rückverweise gegenseitig)

## K. Website: Barrierefreiheit, Performance, Sprache
669. [A11y][S] Sprachwechsel-Link mit `hreflang`/`lang` besteht (index.html:65); fehlend: automatischer Hinweis "Diese Seite gibt es auf Deutsch" nach `Accept-Language`, ohne Weiterleitung, als dezente Zeile (JS in home.js)
670. [A11y][S] Fokus-Reihenfolge der Mockups — Mockup-`figure role="img"` (index.html:405) hat gute Texte; Screenshot-Mockups als Tabellen/Listen alternativ für Screenreader
671. [A11y][S] `prefers-contrast: more` und erzwungene Farben (forced-colors) für den Rechner und die Tabellen — Tokens haben dunkel/hell (tokens.css), kein `forced-colors`-Test
672. [A11y][S] Rechner ohne JavaScript — `<noscript>` fehlt im Rechner (site/vercel-build-cost-calculator/index.html: 0 noscript); statische Beispieltabelle mit 3 Szenarien
673. [Web][S] Responsive Bilder: `srcset`/AVIF — img/*.webp (app-dark-1800: 98 KB) und og.png 140 KB als PNG; AVIF-Varianten, `<picture>`, `fetchpriority="high"` für das Hero-Bild (index.html:445-450 sind lazy, Hero nicht geprüft)
674. [Web][S] Speculation Rules für Prefetch der Guides — Navigation innerhalb der Site (Home → Guides → Rechner); View Transitions sind schon an (home.css:401)
675. [Web][S] Seitengewicht pro Seite budgetieren — index.html 76 KB HTML, home.css 33 KB; `deploys page-weight` (CLI) auf die eigene Site in Test: Warnung statt Limit, Ausgabe in scripts/check-site.py
676. [Web][S] Kritisches CSS inline + `css/home.css` async? 33 KB CSS blockieren (index.html:47-48); Messung mit tests/site/smoke.mjs und LCP-Log
677. [Web][S] Dark-/Light-Bilder: `<picture>` mit `prefers-color-scheme` besteht für Widgets (index.html:447), App-Screenshots per `data-light/dark`-JS (index.html:448) — ohne JS falsches Bild; reines `<picture>` für alle
678. [Web][S] Print-Stylesheet für Anleitungen (Befehle ausdruckbar, Link-URLs sichtbar) — nur Home hat @media print (home.css:399)
679. [i18n][M] Dritte Sprache der Website (Französisch/Spanisch) für die 10 meistgesuchten Guides — i18n-Gerüst mit hreflang vorhanden; Übersetzungen per Review, nicht per Maschine
680. [i18n][S] Sprachumschalter behält die gleiche Seite — Links `/guides/x/` ↔ `/de/anleitungen/y/` stimmen per Paarliste; Test, dass jeder Umschalter auf die Entsprechung zeigt, nicht auf die Startseite (check-site.py)
681. [i18n][S] Datums- und Zahlenformate im Rechner nach `lang` (calculator.js:6-7 hat `locale`), aber Währung nur "$" — Euro-Option für DE-Leser (Vercel rechnet in USD, aber Haushaltsrechnung in €)
682. [Web][S] Cookie-/Tracking-freie Zähl-Alternative dokumentieren — Site hat kein Analytics; für Wirkung der Guides ein selbstgehostetes, cookieloses Zählpixel optional (nur wenn gewollt; sonst Suchkonsolen-Daten in docs)
683. [Web][S] 404-Seite lernt aus der Suche (404.html:`did-you-mean`) — vorhanden; zusätzlich "Zuletzt gesucht" aus dem Search-Index und Link zu /guides/

## L. Website: Demo, Vergleich, Inhalte
684. [Demo][L] Interaktive Browser-Demo der Mac-App — statisches Mockup (index.html: Hero) ersetzen durch klickbaren Demo-Modus (HTML/JS, Demo-Daten wie ios/App/Demo.swift); kein Backend, nichts verlässt die Seite, CSP bleibt (404.html:5 `default-src 'self'`)
685. [Demo][M] Rechner → "Schalte es ab"-Skript — Ergebnis des Rechners (js/calculator.js) erzeugt je Host die passenden Befehle (`deploys off <projekt>`), mit Hinweis "nur Vorschau, nichts wird gestartet"
686. [Demo][M] Terminal-Demo (asciinema-ähnlich, selbst gehostet als reines HTML) für `deploys changed`, `deploys plan` und `deploys status`; reduzierte Bewegung respektieren
687. [Demo][S] Screenshots mit Demo-Daten für iPhone und Widgets in mehreren Größen und Sprachen — site/img hat 1 iPhone-Bild (iphone-list.webp); Detail, Log mit Fehlerhinweis, Live Activity; ios/AppStore/screenshots/ existieren schon
688. [Inhalt][M] Selbstbewertung "Lohnt es sich für mich?" — Rechner (vercel-build-cost-calculator) plus Render, Netlify, Cloudflare getrennt; heute Vercel im Vordergrund (calculator Zeile 175, 240 nur Hinweis)
689. [Inhalt][S] Seite "Sicherheit und Datenschutz in einem Blick" für Entscheider — fasst SECURITY-MODEL.md, "no telemetry", Schlüssel im Schlüsselbund, Auto-Deploy bleibt aus zusammen (eine Seite statt 5 Dokumente)
690. [Inhalt][S] "Für Teams" Landingpage — Teammodus (docs/TEAM.md), Zwei-Personen-Regel, Beobachtermodus; heute nur Abschnitte auf Home
691. [Inhalt][S] "Für Agenturen" Seite — Kostenstellen (`deploys cost-centers` in changes/), Ersparnis-Bericht pro Kunde als CSV
692. [Inhalt][M] Fallstudie-Vorlage "Meine Zahl" — GitHub-Vorlage show-your-number.yml existiert (.github/DISCUSSION_TEMPLATE); gesammelte Zahlen (anonymisiert, mit Erlaubnis) als Seite
693. [Inhalt][S] Glossar-Seiten je Begriff (Ignored Build Step, Instant Rollback, Build Minute) mit eigener URL und Definitions-Schema (DefinedTerm) — docs/GLOSSARY.md ist eine Seite
694. [Inhalt][S] Mehr Hosts in Guides — Cloudflare Pages, Netlify, Fly.io Guides bestehen teils; "Auto-Deploy abschalten bei Railway/Koyeb/Northflank" als je ein Guide, passend zu providers/

## M. Doku: Lücken und Ordnung
695. [Doku][M] docs/IDEEN-*.md (92 Dateien, deutsch, je ~750 Zeilen) in `docs/ideas/` oder `docs/archiv/` verschieben — liegen im öffentlichen Doku-Ordner neben echten Anleitungen; Links (check-links.py) und Statusdateien (IDEEN-15-status-*.md) mitziehen
696. [Doku][S] docs/IDEEN-PRIVAT.md ist gitignored (.gitignore:3) — nur Dateiname-Check; zusätzlich pre-commit/ci-local prüfen, dass kein Dateiinhalt mit "Privat – nicht veröffentlichen" getrackt ist
697. [Doku][S] Eine Seite "Was kann die iPhone-App nicht" — Hosts (nur Vercel/Render), keine Push, keine Watch; docs/FAQ.md:76 sagt es in einem Satz; als Tabelle mit Begründung
698. [Doku][S] docs/IPHONE.md Fehlertabelle (Zeile ~104ff.) — fehlen: Live Activities aus, Hintergrundaktualisierung aus, Stromsparmodus, Widget zeigt nichts/alt; Settings zeigen Hinweis schon (DeployCenterApp.swift:116-120)
699. [Doku][S] CONTRIBUTING.md ist 168 Zeilen mit englischem Hauptteil — deutsche Kurzfassung CONTRIBUTING.de.md (Gegenstück zu README.de.md) für Erstbeitragende
700. [Doku][S] SECURITY.md/SUPPORT.md nur Englisch — security.txt wirbt mit Preferred-Languages en, de (site/.well-known/security.txt:3); SECURITY.de.md
701. [Doku][S] CODE_OF_CONDUCT.md nur 1 KB — Kontakt für Meldungen und Verfahren ergänzen (Meldeweg ohne private Adresse: Advisory/Discussions)
702. [Doku][S] docs/APP-STORE.md, RELEASING.md, IDEAS.md ohne .de-Gegenstück (Maintainer-Doku) — in check-docs.py als "intern" kennzeichnen, damit keine Lücke gemeldet wird oder übersetzen
703. [Doku][S] README.md:35 Bildunterschrift "The author's real build bill: $99" — echte Zahlen sind ok, aber Datum und Zeitraum festhalten, sonst veraltet (FACTS.md:"55 projects: 35 on Vercel, 20 on Render")
704. [Doku][M] Doku-Seite "Architektur in 10 Minuten" mit Diagramm (Mac-App, CLI, Anbieter, Schlüsselbund, iPhone, Widgets, MCP) — Lücke zwischen README und WIDGETS-IOS.md (24 KB) und CLI.md (127 KB)
705. [Doku][S] docs/CLI.md ist 127 KB (docs/CLI.md) — Aufteilen nach Themen (Deploy, Kosten, Claude, Platte, Sessions) mit eigener Seite je Block; Suche und Ladezeit auf der Website
706. [Doku][S] Befehlsindex mit "Was will ich?"-Einstieg — ~hundert `deploys`-Befehle; Tabelle "Ich will … → Befehl" als Startseite von CLI.md; deploys tips existiert (MCP: deploys_tips)
707. [Doku][S] Versionshinweise "seit Version X" bei Funktionen (z. B. iPhone-Pins, Live Activity) — Nutzer älterer Builds finden Zeile nicht; `changes/*.md`-Konvention um "since" erweitern
708. [Doku][S] Tote Links in Docs automatisch melden — wöchentlicher Link-Check erzeugt ein Issue (changes: "Dead links"), Ergebnisse der letzten Läufe als Tabelle in docs/ (heute nur Issue)
709. [Doku][S] Lesbarkeit: Englisch/Deutsch Glossar-Abgleich — docs/GLOSSARY.md vs .de: Begriffe wie "Live Activity", "Ersparnis" einheitlich; scripts/check-strings.py prüft nur Interpolationen (check-strings.py:23)
710. [Doku][S] Anleitung "Deploy Center auf einem neuen Mac einrichten" — Settings export/backup (changes: `settings backup`) plus Schlüssel-Neuanlage; Gegenstück zu UNINSTALL.md

## N. Tests: Lücken und Flakiness
711. [Test][L] iOS-UI-Tests/Snapshot-Tests — ios/Tests/main.swift (734 Zeilen) testet nur Logik ohne UIKit (ios/test.sh:5, eigener `check`-Harness, kein XCTest); Views, Intents (Intents.swift), Widgets (widgets/*.swift), LiveDeploy sind ungetestet; smoke.sh macht Screenshots ohne Vergleich
712. [Test][M] Screenshot-Vergleich für ios/smoke.sh — Bilder je Gerät/Größe/Dunkelmodus gegen Referenz mit Toleranz (nicht im Repo mit echten Namen: Demo-Daten); Abweichung zeigt Diff-Bild
713. [Test][M] Widget-Timeline-Tests — Entry-Berechnung (`getTimeline`, FilteredProvider FilteredWidget.swift:23) als reine Funktion testen: leerer Snapshot, zukünftiger Snapshot (fixtures/snapshot-future.json), Sprache
714. [Test][M] Intents-Tests — Spoken.* ist getestet; `AppShortcutsProvider`-Phrasen laufen durch scripts/check-shortcuts.py; Ausführung von perform() mit Fake-Store (Auth-Policy, "Nichts gelesen"-Fehler) fehlt
715. [Test][S] Hintergrundlauf-Test — Background.run (DeployCenterApp.swift:121) mit Zeitbudget und Abbruch (taskGroup) nur durch Review geprüft; Fake-Store mit langsamem Client und Prüfung "ersetzt nichts bei Cancel"
716. [Test][S] Lokalisierungstest für iOS — scripts/check-strings.py prüft L("EN","DE")-Paare; Localizable.xcstrings/InfoPlist.xcstrings/AppShortcuts.xcstrings gegen Quelltext auf fehlende Schlüssel prüfen
717. [Test][S] Flaky-Check regelmäßig und sichtbar — scripts/flaky-check.sh gibt Verlauf in --history; Zusammenfassung "flaky seit n Wochen" in docs/ oder im nightly-tests-Bericht
718. [Test][M] tests/all.sh läuft Suiten nacheinander (tests/all.sh:79 `for s in`) — parallele Suiten in isolierten Temp-HOMEs (isolate.sh existiert) senken die ~Minuten-Laufzeit; Reihenfolge der Ausgabe erhalten
719. [Test][S] Suite-Laufzeit-Budget als Warnung — Zusammenfassung zeigt Zeit je Suite; Warnung, wenn eine Suite 2× länger als ihr Median wird (kein Abbruch)
720. [Test][M] Mutationstest für die Deploy-Regel — DeployRule (ios/App/Project.swift) und shared/DeployRule: kleine Mutationen (Vergleich drehen) müssen Tests brechen; Skript ohne Fremdwerkzeug
721. [Test][M] Property-/Zufallstests für LogMask — Schlüsselformen zufällig in Text einbetten; kein Schlüssel darf überleben (ios/Tests/mask-tests.swift, 74 Zeilen); das CLI-Gegenstück (tests/mask/) mit denselben Fixtures abgleichen (run.sh macht Vergleich schon)
722. [Test][S] Test, dass `site/`-Vorlagen keine echten Namen enthalten — scripts/check-public.sh nutzt private-words nur lokal ("CI has no such file"); generische Muster-Liste im Repo (z. B. Domains, die nicht example/test/localhost sind) als CI-Prüfung für site/ und docs/
723. [Test][S] Link-Check für externe Links mit Zwischenspeicher — scripts/external-links-allow.txt als Allowlist; Ergebnis cachen (ETag) und Warnung statt Abbruch bei Netzfehler
724. [Test][S] Barrierefreiheits-Test der Rechner-Eingaben mit Tastatur — Playwright (tests/site/smoke.mjs): Tab-Reihenfolge, Pfeiltasten am Regler, Fokus-Ring sichtbar bei 200 % Zoom
725. [Test][S] Test für Sitemap-Konsistenz — jede Seite in sitemap.xml existiert, jede indexierbare Seite steht drin, hreflang-Paare gegenseitig; check-site.py prüft Titel/Canonical/JSON-LD, nicht das Paar

## O. Marketing, Onboarding, neue Funktionen
726. [Marketing][S] marketing/ ist deutsch/englisch gemischt (launch-plan.md deutsch, FACTS.md englisch) und enthält Plattformtexte — Datei "STATUS.md" mit Stand je Kanal (geplant/gepostet/Link), damit keine doppelten Beiträge
727. [Marketing][S] Pressekit als ZIP — site/press hat Text, Fakten, Logo, Screenshots (press/index.html #logo, #screens): ein Download "Pressekit.zip" mit Logo (SVG/PNG), 3 Screenshots, Faktenblatt; Prüfsumme wie bei Downloads
728. [Marketing][S] Social-Karten aus Guides — `scripts/make-icon.swift` zeigt Muster; OG-Bilder je Guide (s. A) zugleich als Karussell-Vorlage
729. [Marketing][M] Video: 60 s Demo, selbst gehostet (WebM/MP4 mit Untertiteln DE/EN) — marketing/video-scripts.md hat Skripte, auf der Website kein Video (VideoObject 1 Treffer in IDEEN)
730. [Marketing][S] "Teile deine Zahl"-Karte (Rechner → SVG/PNG) — `deploys savings-card --svg` besteht; Rechner (calculator.js:`share`) soll dieselbe Karte als Bild erzeugen
731. [Feature][M] "Erster Deploy in 5 Minuten"-Assistent in der Mac-App aus docs/FIRST-START.md — Haken-Liste mit Prüfung (Schlüssel da, Auto-Deploy aus, Test-Deploy als Trockenlauf)
732. [Feature][M] Nutzerfeedback ohne Konto — "Rückmeldung senden" in der iPhone-App öffnet ein vorbefülltes GitHub-Issue (besteht: "Report a problem", docs/IPHONE.md:87); dazu "Zahl melden" (wrong-number.yml) direkt aus Rechner und App
733. [Feature][M] Anbieterübergreifende Gesamtkosten-Übersicht auf dem iPhone und Website-Rechner mit denselben Annahmen — heute Rechner auf der Website, Ersparnis vom Mac; eine Formel in shared/ (JS/Swift gespiegelt, Test gegen dieselben Fixtures)
734. [Feature][S] "Woche in Zahlen"-Karte als Teilen-Bild auf dem iPhone — Mac-Wochenbericht (index.html:405) als Gegenstück, offline aus HistoryCache
735. [Feature][M] Lokale "Deploy-Erinnerung": "3 Commits warten seit 2 Tagen" als geplante lokale Notiz — Mac hat Wartezeit-Alarme (oldestPendingAt, Demo.swift:19); iPhone zeigt Alter nur in der Liste
736. [Feature][M] ntfy/Slack-Empfang auf dem iPhone — Mac sendet Zusammenfassungen (changes: notify, ntfy); die App kann ein ntfy-Thema abonnieren und als Push-Ersatz nutzen, ohne eigenen Server
737. [Feature][S] Menüpunkt "Teilen mit dem Team" — deploy-center.json-Vorlage (docs/TEAM.md) aus der Mac-App per ShareLink/Mail an Kollegen

## P. Datenschutz im öffentlichen Repo
739. [Datenschutz][S] Screenshots (docs/images/*.png, ios/AppStore/screenshots/*.png, marketing/raw/*.png) per EXIF/Text-Check — echte Namen im Bild sind nicht greppbar; Demo-Modus erzwingen und ein Skript, das die Screenshot-Dateien gegen eine Liste der Demo-Namen (Atlas, Cedar …) validiert
740. [Datenschutz][S] README.md:25 "The author's real build bill: $99 in 7 days" und "149 PRs" — echte Zahlen, aber keine Namen; in FACTS.md als bewusst öffentlich markieren, damit niemand sie später für Kunden-Daten hält
741. [Datenschutz][S] Beispiele und Tests nur mit example.com/test-Domains erzwingen — scripts/check-public.sh prüft Muster (Team-IDs, Pfade); eine Regel "Domains in Beispielen nur example.*/.test/.invalid" für docs/*.md und tests/fixtures/
742. [Datenschutz][S] `marketing/` — Reddit-/X-Texte nennen echte Zahlen und Kanäle; keine Personennamen aus Threads (marketing/answer-templates.md): Vorlagen mit Platzhaltern statt realen Nutzernamen prüfen
743. [Datenschutz][S] site/4747785d1fcf908f9504c58a9a66de5a.txt (IndexNow-Schlüssel, 33 B) ist öffentlich gewollt — in docs vermerken, dass das kein Geheimnis ist (scripts/check-secrets.py soll es nicht als Fund melden)
744. [Test][S] Contract-Test Doku ↔ Code für Zahlen — Werte wie 90 s, 20 min aus Konstanten (shared/PhoneLink.swift:150, ios/App/DeployCenterApp.swift:113) gegen docs/IPHONE.md prüfen; hätte den QR-Fehler gefunden

# 7. Neue Features


## Deploy-Reihenfolge und Abhängigkeiten
745. [Deploy-Ablauf][L] Abhängigkeitsgraph pro Repo-Gruppe — zeigt visuell, welches Projekt vor welchem live gehen muss (DB, API, Web, Worker) statt fester Backend-vor-Frontend-Regel.
746. [Deploy-Ablauf][M] Eigene "A vor B"-Regeln per Drag-Verbindung — Nutzer zieht einen Pfeil zwischen zwei Projekten und die Go-live-Reihenfolge folgt ihm.
747. [Deploy-Ablauf][M] Zwischen-Gesundheitscheck zwischen Stufen — nach A wird B erst freigegeben, wenn A eine Probe-URL grün beantwortet.
748. [Deploy-Ablauf][S] Ein-Klick "Wellen" im Go-live-Dialog — Projekte werden in Wellen (z. B. intern, dann Kunden) per Klick nacheinander gestartet, jede Welle mit eigener Bestätigung.
749. [Deploy-Ablauf][M] Abbruch-Kaskade — scheitert ein Projekt in der Reihenfolge, zeigt die App sofort, welche nachfolgenden Projekte jetzt nicht mehr sinnvoll deployt werden sollten.
750. [Deploy-Ablauf][M] Gekoppelte Releases — mehrere Repos werden als ein "Release" benannt und gemeinsam geplant, bestätigt und im Verlauf abgelegt.
751. [Deploy-Ablauf][S] "Nur betroffene Projekte" im Monorepo — Dateipfade der wartenden Commits bestimmen, welche Projekte wirklich neu gebaut werden müssen.
752. [Deploy-Ablauf][M] Build-Überspringen-Hinweis — erkennt Commits, die nur Doku/Tests ändern, und schlägt vor, sie als "kein Deploy nötig" abzuhaken.
753. [Deploy-Ablauf][S] Doku-only-Commits automatisch als "erledigt ohne Deploy" markieren — wartende Zähler zeigen nur Commits, die Nutzer-sichtbar sind.
754. [Deploy-Ablauf][M] Deploy-Warteschlange mit Neuordnen per Drag & Drop — der Nutzer legt die Reihenfolge vor dem Klick fest und sieht Restzeit je Schritt.
755. [Deploy-Ablauf][M] Teil-Go-live — nur ausgewählte Commits/PRs eines Projekts live bringen (Cherry-pick-Branch bauen), der Rest bleibt wartend.
756. [Deploy-Ablauf][L] Release-Zug — mehrere wartende PRs bündeln, gemeinsam in einem Zug bestätigen und bei Fehler genau den schuldigen PR herausnehmen.
757. [Deploy-Ablauf][M] Bisect-Assistent für Fehlschläge — halbiert die wartenden Commits per Preview-Builds, bis der Auslöser eines Fehlers gefunden ist.
758. [Deploy-Ablauf][S] "Vor dem Deploy erinnern" — eigene Pflichtfragen pro Projekt ("Migration gelaufen?"), die im Bestätigungsdialog abgehakt werden.
759. [Deploy-Ablauf][M] Deploy-Notizzettel — freie Notiz am Deploy, die in Verlauf, Digest und Release-Notes landet.
760. [Deploy-Ablauf][M] Zwei-Schritt-Go-live — Stufe 1 Preview ansehen und freigeben, Stufe 2 erst auf Klick Produktion, in einem Dialog.
761. [Deploy-Ablauf][M] Vorgeplanter Klick — Nutzer legt Uhrzeit fest, die App erinnert und hält den Dialog bereit, deployt aber nur nach seinem Klick.
762. [Deploy-Ablauf][S] "Gleichen Stand wie gestern" — Schnellauswahl, die alle Projekte wählt, die gestern deployt wurden.
763. [Deploy-Ablauf][M] Deploy-Vorlagen — benannte Kombinationen (z. B. "Freitag-Paket") aus Projekten, Reihenfolge und Checks, per Klick geladen.
764. [Deploy-Ablauf][S] Letzte Auswahl merken je Repo — der Go-live-Dialog setzt die Häkchen wie beim letzten Mal.

## Rollback, Canary, Sicherheit beim Live-Gehen
765. [Rollback][L] Rollback-Assistent — fragt nach Symptom, zeigt die letzten guten Deploys mit Diff und rollt den gewählten per Klick zurück.
766. [Rollback][M] Rollback-Vorschau mit Datenbank-Warnung — zeigt, ob zwischen aktuellem und Ziel-Deploy Migrationen liegen, bevor zurückgerollt wird.
767. [Rollback][S] "Letzter guter Deploy" als markierter Anker — jeder Deploy mit grünem Gesundheitscheck bekommt einen Anker, Rollback zielt darauf.
768. [Rollback][M] Rollback-Probelauf — prüft, ob das Ziel-Build noch existiert, Env-Variablen passen und Domains zuweisbar sind, ohne etwas zu ändern.
769. [Rollback][M] Automatische Rollback-Empfehlung — nach Fehlerrate-Anstieg erscheint ein Banner "Zurückrollen?", ausgeführt wird nur per Klick.
770. [Canary][L] Canary-Assistent für Hosts mit Traffic-Splitting — Prozentstufen 5/25/100 werden einzeln per Klick weitergeschaltet, mit Fehlerrate-Anzeige je Stufe.
771. [Canary][M] Beobachtungsphase nach dem Go-live — 15 Minuten Fehler- und Latenzkurve vor/nach dem Deploy in einem Fenster, mit Ein-Klick-Rollback.
772. [Canary][M] Vorher/Nachher-Vergleich — Fehlerrate, Antwortzeit und Seitengewicht der letzten 30 Minuten gegen die 30 davor.
773. [Canary][S] Karenz-Knopf "Rückgängig in 60 s" — direkt nach dem Klick ist ein deutlich sichtbarer Abbruch/Rollback verfügbar.
774. [Canary][M] Blau-Grün-Ansicht — zeigt alten und neuen Deploy parallel mit Links, bevor der Alias umgehängt wird.
775. [Sicherheit][S] Namen-tippen-Bestätigung für kritische Projekte — für als "kritisch" markierte Projekte muss der Name getippt werden.
776. [Sicherheit][S] Gedrückt-halten-Bestätigung — Go-live-Button muss 1 Sekunde gehalten werden, schützt vor Fehlklicks.
777. [Sicherheit][M] Zweitfreigabe per iPhone — ein zweiter Nutzer bestätigt kritische Deploys mit Face ID, ohne Server.
778. [Sicherheit][M] Blast-Radius-Anzeige — zeigt vor dem Deploy, wie viele Domains, Cron-Jobs und Kunden am Projekt hängen.
779. [Sicherheit][M] Risiko-Ampel mit Begründung — kombiniert Größe, Migrationen, Tageszeit und Testlage zu einer erklärten Ampel im Dialog.
780. [Sicherheit][S] "Heute schon dreimal rollback" Warnung — bremst nicht, weist aber auf unruhigen Tag hin.
781. [Sicherheit][M] Secret-Leak-Prüfung an der Deploy-Schwelle — zeigt neue Schlüssel in wartenden Diffs direkt im Dialog an.
782. [Sicherheit][S] Produktions-Banner — rote Umrandung des Fensters, solange ein Produktions-Dialog offen ist.
783. [Sicherheit][M] Sperrliste für Dateien — Commits, die bestimmte Pfade (z. B. `infra/`) ändern, brauchen eine extra Bestätigung.

## Verlauf, Zeitreise, Anomalien
784. [Verlauf][L] Zeitreise-Schieber — ein Regler über alle Projekte zeigt, was zu einem früheren Zeitpunkt live war und was wartete.
785. [Verlauf][M] "Was war Dienstag live?" — Abfrage per Datum liefert Commit, Deploy und Env-Stand je Projekt.
786. [Verlauf][M] Tagesansicht als Zeitleiste — alle Deploys, Fehler, Rollbacks und Claude-Sessions eines Tages auf einer Achse.
787. [Verlauf][S] Verlauf-Export als Markdown für Wochenbericht — ein Klick, fertig zum Einfügen.
788. [Verlauf][M] Vergleich "diese Woche gegen letzte" — Deploys, Fehlschläge, Dauer und Kosten nebeneinander.
789. [Anomalie][M] Anomalie-Erkennung für Build-Zeiten — meldet, wenn ein Build deutlich länger als sein eigener Normalwert braucht.
790. [Anomalie][M] Anomalie-Erkennung für Kosten — ungewöhnlicher Tagesverbrauch einzelner Projekte wird hervorgehoben, ohne Deckel.
791. [Anomalie][M] Anomalie bei Fehlerrate nach Deploy — erkennt Sprünge gegenüber dem Mittel der letzten Woche.
792. [Anomalie][M] Ungewöhnliche Deploy-Uhrzeit — "Dieses Projekt wird sonst nie nachts deployt" als freundlicher Hinweis.
793. [Anomalie][S] Auffällige Commit-Größe — hebt einen Commit hervor, der zehnmal größer als der Median ist.
794. [Anomalie][M] Stille-Projekte-Erkennung — Projekte ohne Traffic seit Tagen werden als "evtl. kaputt" gezeigt.
795. [Verlauf][M] Deploy-Fingerabdruck — kurzer Hash aus Commit, Env-Stand und Config zum schnellen Vergleich zweier Deploys.
796. [Verlauf][M] Env-Verlauf — wann wurde welche Variable geändert (nur Namen, keine Werte) und welcher Deploy folgte.
797. [Verlauf][S] Verlauf nach Person filtern — im Team sieht man, wer was deployt hat.
798. [Verlauf][M] Wiederholung eines früheren Deploys — "Nochmal wie am 3. März" öffnet den Dialog mit damaligen Einstellungen.
799. [Verlauf][L] Kausalitäts-Ansicht — verknüpft Fehlerspitzen mit dem nächstliegenden Deploy, Commit und Env-Änderung.
800. [Verlauf][S] Notiz an vergangenen Deploys — nachträgliche Anmerkungen ("war der Fehler X") bleiben im Verlauf.
801. [Verlauf][M] Jahresrückblick pro Projekt — Deploys, Ausfälle, Kosten und längste Ruhephase als schöne Karte.

## Release-Notes und Kommunikation
802. [Release-Notes][M] Release-Notes-Generator aus gemergten PRs — Claude fasst wartende PRs in verständliche Notizen DE+EN zusammen.
803. [Release-Notes][S] Notizen für Kunden und für Team getrennt — gleiche PRs, zwei Tonlagen (technisch, sachlich).
804. [Release-Notes][M] Automatischer GitHub-Release-Entwurf nach Deploy — Entwurf mit Tag, veröffentlicht erst nach Klick.
805. [Release-Notes][M] Semver-Vorschlag aus Commit-Titeln — Konventionelle Commits ergeben einen Versionsvorschlag, der Nutzer bestätigt.
806. [Release-Notes][S] "Notizen in Zwischenablage" nach jedem Go-live — ein Klick im Abschlussdialog.
807. [Kommunikation][M] Kunden-Hinweis-Entwurf — bei Wartungsfenster schlägt die App einen Text für Statuspage oder Mail vor.
808. [Kommunikation][M] Slack-/Teams-Nachricht vorformuliert — Vorschau der Nachricht, gesendet wird erst nach Klick.
809. [Kommunikation][S] Eigene Nachrichtenvorlagen mit Platzhaltern — {projekt}, {commits}, {dauer} werden eingesetzt.
810. [Kommunikation][M] Mini-Status-Seite aus den eigenen Daten — statische Seite mit "alles läuft / gerade Deploy", von der App erzeugt.
811. [Kommunikation][S] Änderungsprotokoll pro Projekt als RSS — Kollegen abonnieren, was live ging.
812. [Kommunikation][M] Übergabe-Notiz am Feierabend — Claude schreibt zusammen, was offen ist, was wartet und was fehlschlug.
813. [Kommunikation][S] Wochenbericht per Klick — PDF/Markdown mit Deploys, Kosten und Fehlerzahlen.

## Kosten
814. [Kosten][M] Kosten-Warnungen als Hinweis, nicht als Sperre — Benachrichtigung bei Prognose über Wunschwert, kein Deckel.
815. [Kosten][M] Kostenursache pro Projekt — zeigt, ob Builds, Bandbreite oder Funktionen den Anstieg verursachen.
816. [Kosten][M] Kosten pro Deploy — jeder Build zeigt Minuten und Euro, sortierbar nach teuerster.
817. [Kosten][S] Teure Builds markieren — Builds, die länger als das Doppelte des Mittels dauern, tragen ein Symbol.
818. [Kosten][M] Was-wäre-wenn-Rechner — "Wenn ich Builds bündele statt einzeln deploye" mit Euro-Ersparnis.
819. [Kosten][S] Kosten auf Kunden verteilen — Projekte einem Kunden zuordnen, CSV für Rechnung.
820. [Kosten][M] Währungsumrechnung mit Tageskurs — Dollar-Kosten werden in Euro angezeigt, Kurs wählbar.
821. [Kosten][M] Kosten-Kalender — Heatmap pro Tag, Klick öffnet die Ursachen.
822. [Kosten][S] Kostenanteil im Zeilen-Tooltip — Projektzeile zeigt Monatskosten bis jetzt.
823. [Kosten][M] Doppelt bezahlte Dienste finden — erkennt Projekte, die auf zwei Hosts parallel laufen.
824. [Kosten][M] Tarif-Empfehlung — erkennt, ob ein anderer Tarif bei gleicher Nutzung günstiger wäre.
825. [Kosten][S] Pausierte Projekte hervorheben — Projekte, die Geld kosten, aber seit 30 Tagen keinen Besucher sahen.
826. [Kosten][M] Kosten der Claude-Sessions neben Hosting — ein gemeinsamer Monatsüberblick Hosting + KI.
827. [Kosten][S] Kosten pro PR im Deploy-Dialog — vorab sehen, wie teuer der Build dieser Änderung etwa wird.
828. [Kosten][M] Jahreshochrechnung — Linie mit Unsicherheitsband für Jahresende.

## Hauptfenster, Gruppierung, Komfort
829. [UI][M] Smart-Gruppierung nach Kunde/Thema — erkennt Zusammengehöriges aus Namen, Domains und Owner und schlägt Gruppen vor.
830. [UI][S] Eigene Ordner in der Liste — Repos in Ordner ziehen und zusammenklappen.
831. [UI][S] Fokus-Modus — blendet alles aus, was nicht wartet oder fehlschlägt.
832. [UI][S] "Nur heute geändert"-Filter — zeigt nur Projekte mit Aktivität in den letzten 24 Stunden.
833. [UI][S] Kompaktzeile mit Mini-Sparkline — Deploy-Dauer der letzten zehn Builds hinter jedem Projekt.
834. [UI][M] Kanban-Ansicht — Spalten Wartet / Läuft / Live / Fehlgeschlagen, Karten per Drag zwischen Aktionen.
835. [UI][M] Karten- statt Listenansicht für viele Projekte — größere Kacheln mit Screenshot der Seite.
836. [UI][M] Mehrfachauswahl per Rahmen ziehen — schnell zehn Projekte markieren.
837. [UI][S] Zwischenüberschriften nach Tageszeit — "Heute", "Gestern", "Älter" in der Wartenliste.
838. [UI][S] Projekt-Farben aus Favicon — automatisch statt manuell wählen.
839. [UI][M] Zweites Fenster pro Repo — Detailansicht frei neben der Hauptliste.
840. [UI][S] Stummschalten pro Projekt für einen Tag — Snooze-Knopf in jeder Zeile.
841. [UI][M] "Heute-Ansicht" als erster Bildschirm — Was muss ich jetzt tun? in 5 Zeilen.
842. [UI][S] Anpinnbare Notizen an Projekten — Hinweise wie "erst nach 18 Uhr deployen" sind sichtbar.
843. [UI][M] Dichte-Regler — stufenlos zwischen kompakt und luftig.
844. [UI][S] Zuletzt benutzte Projekte oben — optionale Sortierung nach Nutzung.
845. [UI][M] Gesundheits-Radar — kreisförmige Übersicht aller Projekte, ein Blick genügt.
846. [UI][S] Vorschau beim Überfahren — Hover zeigt die letzten drei Commits und den Build-Status.
847. [UI][M] Verknüpfte Projekte hervorheben — beim Auswählen leuchten Gegenstücke in anderen Repos auf.
848. [UI][S] Leerer Zustand mit Mehrwert — "Nichts wartet" zeigt die nächste sinnvolle Aufgabe statt Leere.
849. [UI][M] Rückgängig für Sortierung und Gruppen — Cmd+Z für Ansichtsänderungen.
850. [UI][S] Eigene Spalten wählbar — Dauer, Kosten, Autor, Letztes Deploy ein- und ausblenden.
851. [UI][M] Diff-Vorschau inline in der Liste — wartende Commits ausklappbar mit farbigem Diff.
852. [UI][S] Projekt-Icon-Badge bei Fehler — rote Ecke auf dem Logo statt eigene Spalte.

## Tastatur, Menüleiste, System
853. [Tastatur][M] Vollständige Tastaturbedienung — j/k, Leertaste markiert, Enter öffnet Go-live-Dialog.
854. [Tastatur][S] Tastenkürzel pro Projekt — Ziffern 1–9 springen zu angepinnten Projekten.
855. [Tastatur][S] Tastaturhilfe per ? — eingeblendete Kürzelkarte im Kontext.
856. [Tastatur][M] Eigene Kürzel zuweisbar — jede Aktion bekommt ein wählbares Tastenkürzel.
857. [Tastatur][S] Vim-Modus optional — hjkl, gg, G wie gewohnt.
858. [Menüleiste][M] Reiner Menüleisten-Modus — kein Dock-Icon, Hauptfenster erst per Klick.
859. [Menüleiste][M] Mini-Dialog in der Menüleiste — Go-live eines Projekts direkt aus dem Popover.
860. [Menüleiste][S] Menüleisten-Zahl wählbar — Wartende, Fehler oder laufende Builds.
861. [Menüleiste][S] Menüleisten-Farbpunkt je Zustand — grün, gelb, rot ohne Zahl.
862. [Menüleiste][M] Ticker-Modus — scrollender Kurztext "api: Build 62 %" im Menüleistenplatz.
863. [System][M] Kurzbefehle-Aktionen erweitern — "Deploy Projekt X" mit Rückfrage, "Wie viele warten?".
864. [System][M] Siri-Sätze auf Deutsch und Englisch — "Was wartet bei Deploy Center?" gesprochen.
865. [System][L] Sprachsteuerung für Go-live — "Deploy api" mit gesprochener Bestätigung und Klick-Pflicht.
866. [System][S] Fokus-Filter des Mac — im Fokus "Arbeit" nur Arbeitsprojekte zeigen.
867. [System][M] Control-Center-Schalter — Knopf für "Deploy-Fenster pausieren".
868. [System][M] Sperrbildschirm-Widget — Anzahl Wartender und Fehler ohne Entsperren.
869. [System][M] StandBy-Ansicht auf iPhone — Wanduhr mit Status aller Projekte.
870. [System][S] Dock-Badge konfigurierbar — Zahl der Fehlschläge statt aller Wartenden.
871. [System][M] Schnellzugriff per Finder-Dienst — Rechtsklick auf Ordner → "Im Deploy Center zeigen".
872. [System][S] Drag & Drop — Ordner auf das Dock-Icon öffnet das Projekt oder bietet Hinzufügen an.
873. [System][M] Quick-Look-Vorschau für Journal-Dateien — Leertaste im Finder zeigt hübsches Verlaufsblatt.
874. [System][S] AppleScript-Wörterbuch — Automator/Skripte lesen Status ohne CLI.
875. [System][M] Stream-Deck-Plugin — Tasten für Wartend, Fehler und Deploy mit Doppeldruck.
876. [System][M] Hammerspoon/Alfred-Workflow — Vorlagen zum Download.
877. [System][S] Menü "Dienste" — markierten Projektnamen irgendwo in macOS im Deploy Center öffnen.
878. [System][M] Handoff Mac ↔ iPhone — angefangenen Deploy-Dialog auf dem anderen Gerät fortsetzen.
879. [System][L] Apple-Watch-App — Status, Benachrichtigung, Rollback mit Doppelbestätigung am Handgelenk.
880. [System][M] Live Activity für laufende Deploys — Fortschritt auf Sperrbildschirm und Dynamic Island.
881. [System][S] Siri-Vorschläge nach Gewohnheit — "Freitag 16 Uhr: Wartende anzeigen?"

## Benachrichtigungen
882. [Benachrichtigung][M] Benachrichtigungen mit Aktionen — "Rollback" und "Log öffnen" direkt aus der Mitteilung.
883. [Benachrichtigung][M] Ruhige Zusammenfassung statt Einzelmeldungen — bündelt Meldungen eines Zeitraums auf einen Block.
884. [Benachrichtigung][S] Eigene Klangthemen je Ereignis — Erfolg, Fehler und Warnung bekommen unterscheidbare Töne.
885. [Benachrichtigung][M] Eskalationsstufen — erst Mitteilung, dann Ton, dann iPhone, wenn nicht reagiert wurde.
886. [Benachrichtigung][S] "Erinnere mich in 1 Stunde" — jede Meldung hat Snooze.
887. [Benachrichtigung][M] Wichtigkeit nach Projekt — Kunden-Projekte laut, Spielwiese leise.
888. [Benachrichtigung][S] Meldung nur bei Wechsel — nicht bei jedem Fehlschlag, sondern wenn von grün auf rot.
889. [Benachrichtigung][M] Telegram-/ntfy-Zustellung mit Vorlage — frei formulierbare Texte DE+EN.
890. [Benachrichtigung][M] Wochenend-Wächter — am Wochenende nur Meldungen zu Produktions-Fehlern.
891. [Benachrichtigung][S] "Alles erledigt"-Meldung — wenn die Wartenliste leer ist, kurze Bestätigung.

## Claude, Sessions, Autofix
892. [Claude][M] Session-Zeitleiste — zeigt, wann welche Claude-Sessions liefen, fertig wurden oder hingen.
893. [Claude][M] Session pro Projekt verknüpft — in der Projektzeile steht, welche Session daran arbeitet.
894. [Claude][M] Session-Kosten je Projekt — Tokens und Euro pro Repo und pro Aufgabe.
895. [Claude][S] "Fertig-Sound" für Sessions — Ton, wenn eine lange Session wartet oder endet.
896. [Claude][M] Ähnliche-Fehler-Gedächtnis — Autofix erinnert sich an frühere Lösungen für gleiche Fehlermeldungen.
897. [Claude][M] Autofix-Vorschau vor dem PR — Diff ansehen, bevor der PR geöffnet wird.
898. [Claude][S] Autofix-Erfolgsquote pro Fehlerart — zeigt, wo Autofix taugt und wo nicht.
899. [Claude][M] Fehlerlog-Clustering — gruppiert viele Fehlschläge nach Ursache statt chronologisch.
900. [Claude][M] "Erkläre diese Zahl" — Rechtsklick auf Wartend, Kosten, Dauer liefert Herleitung in Klartext.
901. [Claude][M] Claude als Deploy-Pate — fasst vor dem Klick Risiken und Reihenfolge in drei Sätzen zusammen.
902. [Claude][L] Postmortem-Entwurf — nach einem Ausfall schreibt Claude Ablauf, Ursache und Lehren aus Journal und Logs.
903. [Claude][M] Runbook-Bausteine — wiederkehrende Fehler bekommen hinterlegte Schritte, die bei Treffern erscheinen.
904. [Claude][M] Session-Übergabe an anderen Mac — laufende Aufgabe als Datei exportieren und dort fortsetzen.
905. [Claude][S] Session-Prompt-Vorlagen aus Wartendem — "Prüfe diese PRs auf Konflikte" mit einem Klick.
906. [Claude][M] Idle-Sessions mit Zusammenfassung — beim Beenden steht eine Zeile, was zuletzt getan wurde.
907. [Claude][M] Mehrere Sessions parallel pro Repo koordinieren — warnt, wenn zwei am selben Branch arbeiten.

## Speed-Modus und PRs
908. [Speed][M] Merge-Reihenfolge-Optimierer — schlägt vor, PRs mit wenigen Konflikten zuerst zu mergen.
909. [Speed][M] Konfliktvorhersage — warnt, welche zwei PRs sich beim Mergen in die Quere kommen.
910. [Speed][S] Speed-Modus-Fortschrittsring — Menüleiste zeigt, wie viele PRs noch durch sind.
911. [Speed][M] Pause und Weiter im Speed-Modus — Stapel anhalten, später ohne Verlust fortsetzen.
912. [Speed][M] Gestapelte PRs erkennen — Reihenfolge anhand der Basis-Branches automatisch ableiten.
913. [Speed][S] Bot-PRs getrennt sammeln — Dependabot und Renovate in einem eigenen Stapel.
914. [Speed][M] PR-Revert per Klick — ein gemergter PR lässt sich als Revert-PR vorbereiten.
915. [Speed][M] PR-Alter hervorheben — PRs, die länger als eine Woche warten, erscheinen oben.
916. [Speed][S] PR-Beschreibung aus Commits — fehlende Beschreibung wird per Claude ergänzt.

## Disk-Cleaner und Mac-Pflege
917. [Disk][M] Zeitplan nach Füllstand — Aufräumvorschlag erscheint erst unter 20 GB frei.
918. [Disk][M] Wiederherstellbar aufräumen — gelöschte Caches landen 7 Tage in einem Papierkorb der App.
919. [Disk][S] Aufräumen-Vorschau mit Sicherheitsstufe — grün sicher, gelb nachbaubar, rot einmalig.
920. [Disk][M] Disk-Verlauf als Kurve — zeigt, was seit Wochen am meisten wächst.
921. [Disk][S] Worktree-Zombies melden — Worktrees ohne offene Session sind schnell auffindbar.
922. [Disk][M] Build-Cache pro Projekt wählbar — einzeln behalten oder verwerfen.
923. [Disk][S] Xcode-/Simulator-Reste — alte Simulatoren und DerivedData mit Größe auflisten.
924. [Disk][M] Docker-Reste pro Projekt — Images und Volumes einem Repo zuordnen.
925. [Disk][S] Aufräumbericht als Karte — "Diese Woche 12 GB frei gemacht" im Wochenrückblick.

## Team
926. [Team][M] Wer deployt gerade? — Live-Hinweis, wenn Kollege denselben Projekt-Dialog öffnet, ohne Server per Git-Datei.
927. [Team][M] Übergabe an Vertretung — eine Notiz und die offenen Deploys wandern an die Vertretung.
928. [Team][S] Rollen im Team — Beobachter dürfen nur ansehen, Deployer dürfen klicken.
929. [Team][M] Team-Wochenvergleich anonymisiert — Deploys, Fehlerquote, Lead Time ohne Namen.
930. [Team][M] Bereitschaftsplan-Anzeige — wer ist heute On-call, im Hauptfenster oben.
931. [Team][M] Gemeinsame Notizen im Repo — Hinweise an Projekten liegen in deploy-center.json.
932. [Team][S] Zeitzonen-Anzeige im Team — zeigt, ob die Vertretung gerade wach ist.
933. [Team][M] Teamkalender für Deploy-Fenster — Feiertage und Urlaube verschieben Empfehlungen.

## Monitoring und Prüfungen
934. [Prüfung][M] Synthetischer Klickpfad — kurzer Browser-Test (Startseite → Login-Seite) nach jedem Deploy.
935. [Prüfung][M] Screenshot-Vergleich vor/nach Deploy — Pixel-Differenz der Startseite als Warnung.
936. [Prüfung][S] Core-Web-Vitals im Dialog — letzte Messwerte als Ampel.
937. [Prüfung][M] Kaltstart-Messung — zeigt, wie lange die erste Antwort nach Deploy dauert.
938. [Prüfung][S] Zertifikat-/Domain-Ablaufkarte — alle Fristen in einer Zeitleiste, nächste zuerst.
939. [Prüfung][M] Cron-Drift-Prüfung — meldet, wenn Crons nach Deploy nicht mehr laufen.
940. [Prüfung][M] Env-Parität Preview/Prod — zeigt Variablen, die nur in einer Umgebung fehlen.
941. [Prüfung][S] Abhängigkeits-Hinweis vor dem Deploy — veraltete Pakete mit bekannter Lücke im Dialog.
942. [Prüfung][M] Lizenz-Check — neue Pakete mit kritischer Lizenz werden angezeigt.
943. [Prüfung][M] SBOM-Export — Paketliste pro Deploy als Datei.
944. [Prüfung][S] Feature-Flag-Hinweis — erkennt Flags, die im Deploy erstmals aktiv werden.
945. [Prüfung][M] Datenbank-Migrationsvorschau — zeigt SQL-Dateien im wartenden Stand mit Warnung bei DROP.
946. [Prüfung][M] Link-Check nur auf geänderten Seiten — schneller als der volle Lauf.
947. [Prüfung][M] Statische Wetterlage — Fremdausfälle (Vercel, GitHub) im Kopf der App anzeigen, damit Fehlschläge richtig gedeutet werden.

## Onboarding, Lernen, Barrierefreiheit
948. [Lernen][S] Geführte Tour pro Funktion — kleine Hinweise beim ersten Benutzen.
949. [Lernen][S] Fachbegriffe im Text erklärbar — Wort antippen zeigt Glossar-Eintrag.
950. [Lernen][M] Übungsmodus mit Demo-Projekten — gefahrlos Go-live, Rollback und Autofix ausprobieren.
951. [Lernen][S] Tipp des Tages passend zur Nutzung — zeigt ungenutzte Funktionen.
952. [Barrierefreiheit][M] Vollständige VoiceOver-Beschriftung für alle Aktionen — jede Schaltfläche liest sinnvoll vor.
953. [Barrierefreiheit][S] Farbenblind-Modus mit Symbolen — Zustände zusätzlich durch Form.
954. [Barrierefreiheit][S] Hoher Kontrast und große Schrift — folgt Systemeinstellung.
955. [Barrierefreiheit][M] Sprachausgabe der Zusammenfassung — "Heute warten 3 Projekte" vorlesen lassen.
956. [Spaß][S] Konfetti nach erfolgreichem Go-live (abschaltbar) — kleine Belohnung.
957. [Spaß][S] Streak "Tage ohne Fehlschlag" — freundliche Serie, ohne Druck.
958. [Spaß][S] Pomodoro-Fokus mit stummen Meldungen — während des Fokus nur Fehler laut.

## Plattform und Integrationen
959. [Integration][M] Eingehende Webhooks als Auslöser für Hinweise — Drittdienste melden "bitte prüfen", Deploy bleibt Klick.
960. [Integration][M] Sentry-/Datadog-Fehlerzahl im Dialog — Fehler vor/nach Deploy als Zahl.
961. [Integration][M] Linear-/Jira-Tickets zu wartenden PRs — Ticketstatus neben jedem Commit.
962. [Integration][M] PagerDuty-Notiz bei Rollback — Vorfall erhält automatisch den Verlaufseintrag.
963. [Integration][S] Notion-/Markdown-Export des Verlaufs — Ablage im eigenen Wissensspeicher.
964. [Integration][M] ChatOps per Slack-Befehl — "/deploys wartet" antwortet, deployt aber nie ohne Klick in der App.
965. [Integration][M] Bitbucket und Gitea als Quelle — schließt die offene Roadmap-Zeile.
966. [Integration][M] iCloud-Sync der Einstellungen — Filter, Pins und Regeln auf allen Macs gleich.
967. [Integration][S] Teilen-Menü am Deploy-Ergebnis — AirDrop/Mail/Nachrichten mit Kurzbericht.
968. [Integration][M] Kalender-Einträge für Deploys — ics-Export wann was live ging.
969. [Integration][M] URL-Schema-Erweiterung — deploycenter://project/api/deploy öffnet nur den Dialog, deployt nie selbst.
970. [Integration][L] Plugin-Schnittstelle für eigene Prüfungen — Skripte melden Ampel und Text, die App zeigt sie im Dialog.
971. [Integration][S] Wetter/Netz-Status-Hinweis — bei VPN oder Offline wird der Go-live-Button erklärt statt stumm.

## Zusätzliche Feature-Ideen (nicht gegen den Code geprüft)

972. [Idee][S] Morgenkarte "Was ist seit gestern Abend passiert" mit je einem Knopf pro offener Entscheidung
973. [Idee][S] Ein-Satz-Status je Projekt in Alltagssprache ("alt, weil der letzte Build rot war")
974. [Idee][S] "Warum ist diese Zahl so?" per Klick auf jede Kennzahl im Kopf
975. [Idee][S] Wartende Änderungen je Projekt als "für Nutzer sichtbar" oder "intern" sortieren
976. [Idee][S] Feierabend-Ansicht: nur, was heute noch live muss
977. [Idee][S] Projekt-Notizzettel "vor dem Deploy beachten", im Bestätigungsdialog eingeblendet
978. [Idee][S] Gesundheits-Link je Zeile: nach "Live" mit einem Klick die wichtigste Seite öffnen
979. [Idee][S] Vorher/Nachher-Screenshot der Startseite nach einem Deploy
980. [Idee][S] Fehlerkarte "Hatten wir schon" mit dem damaligen Fix-PR
981. [Idee][S] Gemeinsame Ursache erkennen: ein Banner statt fünf gleicher Fehlermeldungen
982. [Idee][S] Zeitgewinn anzeigen: wie viele Builds seit Auto-Deploy-Aus gespart wurden, direkt im Gruppenkopf
983. [Idee][S] Projekte anpinnen, die immer oben stehen
984. [Idee][S] "Seit du zuletzt hier warst"-Trennlinie in der Liste
985. [Idee][S] Rückgängig-Fenster nach "Dismiss" einer Meldung
986. [Idee][S] Alle Aktionen einer Zeile auch im Rechtsklick-Menü mit Tastenkürzel daneben
987. [Idee][S] Fehlertext per Klick ins Deutsche erklären lassen
988. [Idee][S] Lernmodus: erste Woche kurze Erklärung neben jedem neuen Symbol
989. [Idee][S] Einstellung "Nur das Nötigste": blendet Disk, Awake, Kosten und Claude-Anzeigen aus
990. [Idee][S] Dock-Badge wahlweise für Fehler oder Wartende
991. [Idee][S] Unterschiedliche Töne für "live" und "fehlgeschlagen", abschaltbar
992. [Idee][S] Fortschritt der Warteschlange im Dock-Symbol
993. [Idee][S] Wöchentliche Projekt-Aufräumfrage: seit Monaten unverändert, ausblenden?
994. [Idee][S] Nicht deploybare Projekte mit Schritt-für-Schritt-Hilfe, die Git-Quelle zu verbinden
995. [Idee][S] Release-Text für Endkunden je Projekt aus den wartenden Änderungen
996. [Idee][S] Teilbarer Statuslink als Bild (ohne Namen im Demo-Modus) für Team-Chats
997. [Idee][S] Vergleich "was ist auf Web live, was auf API" mit Warnung bei Versionsabstand
998. [Idee][S] Merker "diesen Commit nie deployen" mit Begründung
999. [Idee][S] Stichwort-Markierung von Commits ("wartet auf Kunde"), sichtbar in der Zeile
1000. [Idee][S] Tagesziel-Ansicht: alle wartenden Projekte als Checkliste nacheinander durchklicken
1001. [Idee][S] Störung beim Anbieter vorbei: Hinweis "jetzt erneut versuchen" mit Knopf
1002. [Idee][S] Ruhige Zusammenfassung statt Einzelmeldungen, wenn viele Deploys gleichzeitig enden
1003. [Idee][S] Export der Deploy-Historie eines Projekts als Kundennachweis (PDF)
1004. [Idee][S] Such-Vorschläge als Chips unter dem Suchfeld (is:failed, platform:render)
1005. [Idee][S] Dauer-Prognose für "alle deployen" vor der Bestätigung
1006. [Idee][S] Fehlgeschlagene Deploys gesammelt erneut starten, mit einer Bestätigung je Projekt

# Deploy Center – Ideen, Runde 18

Aus dem Code von `origin/main` gelesen (5 parallele Durchgänge: Mac-App, CLI, Provider, iPhone/Widgets, Integrationen/Website/CI), gegen IDEEN-2 bis 17 und CHANGELOG abgeglichen. Die Zahl liegt bei rund 350, nicht bei 1000: 17 Runden haben das Naheliegende schon abgedeckt, und hier steht nur, was zum Code passt. Mit „(prüfen)“ markierte Punkte sind Vermutungen.

## Zuerst anpacken (echte Fehler, klein)

- `lib/schedule.sh:28` akzeptiert Stunden 24–29 (nightly.sh prüft richtig)
- `scripts/new-provider.sh:66` setzt `set -uo` und schaltet `-e` ab
- `docs/WIDGETS-IOS.md`: QR-Gültigkeit „5 Minuten“ vs. Code 2 Minuten vs. Changelog 90 s
- `docs/providers/render.md:44` vs. `render.sh:461`: Argumente von status/cancel stimmen nicht
- `app/MainWindow.swift`: `whyMissing` nie true, `noticeWeight` toter Code, ⌘A/Shift-Bereich haken versteckte Zeilen an
- MCP `scrub()` entfernt keine Unsichtbar-/Tag-Zeichen (U+E0000): Prompt-Injection; JSON-Tools ohne `untrusted`-Rahmen
- `config import`: jq-Filter aus Dateikey gebaut, Pfad ungeprüft (`deploys:3290,3301`)
- Koyeb `lastSha` ist die Deployment-ID; GH Pages `cancel` meldet zu früh „canceled“; Heroku `watch` sieht „ready“ vor den Dynos
- Mac-App/Widget: `String(format:"%.1f")` zeigt auf Deutsch Dezimalpunkt; iPhone-Widget Ersparnis fest USD
- iPhone: `BGContinuedProcessingTask` nennt Projektnamen; `HistoryCache` in UserDefaults landet im Backup

## Neue Funktionen mit dem größten Nutzen

- Mac-App: Gruppierung wählbar, Alters-Marke „wartet seit 12 Tagen“, Dauer-Schätzung in der Bestätigung, Last-Grund direkt in der Pille
- iPhone: Freeze/Allowlist des Macs respektieren, Rückkanal ans Mac-Journal, Mitteilungen je Ereignis, Deploy ohne Build-Cache
- Provider: gemeinsame Felder (`lastTook`, `lastBy`, `region`, `plan`), Env-Diff für alle Anbieter, `rollback --dry-run` als Vertragsfunktion, gemeinsame 429-Abkühlzeit
- MCP: `npx deploys-mcp`/Registry, `resource_link`, `resources/subscribe`, Toolset „core“ gegen Kontextkosten
- CI: macOS-Minuten sparen (PRs nur Linux), Sharding, Scorecard/CodeQL/zizmor, Provenance + SBOM
- Neue Anbieter: Appwrite Sites, Webflow, Firebase App Hosting, AWS App Runner, Stormkit, Upsun, Qovery, Zerops

## Mac-App (53 Punkte)

Zeilengenau im Code gesehen: 1-3, 8-11. Alles andere vor Umsetzung gegenprüfen.

1. [Bug] `noticeWeight` ist toter Code; Hinweise in fester Reihenfolge, ein Info-Hinweis kann „Auto-Deploy an“ (kostet Geld) falten. Nach Dringlichkeit sortieren – MainWindow.swift:877-899 – S
2. [Bug] `whyMissing` wird nie true, „Ohne Grund kein Deploy“ unerreichbar; leerer Grund zeigt nur Toast. Sheet mit deaktiviertem Knopf – MainWindow.swift:173,733-751 – S
3. [Bug] Shift-Bereich und ⌘A arbeiten auf `visible` inkl. zugeklappter Gruppen; unsichtbare Zeilen werden angehakt – MainWindow.swift:441-446,1727 – S
4. [UX] „N ausgewählt“ zählt versteckte Haken; „(2 nicht sichtbar)“ + Link – MainWindow.swift:1737-1741 – S
5. [Bug] `waitingSubtitle` zählt Fehler auch bei ausgeblendeten Projekten/Plattformen (prüfen) – MainWindow.swift:335-341 – S
6. [Bug] Release-Notes/Ship-Check-Cache nutzt `latestSha` statt Branch-Head; bis 30 Min. alte Antwort (prüfen) – ClaudeAI.swift:443,107 – S
7. [Bug] Claude-Antwort: Anzeige maskiert im Demo-Modus, Kopieren/Teilen liefert echte Namen – ClaudeAI.swift:401,423,425 – S
8. [Bug] Einmal-Aufgabe: Datum in der Vergangenheit speicherbar; Minuten-Picker nur 5er-Schritte (02:07 zeigt leer) – ScheduledTasks.swift:470-505 – S
9. [Bug] Aufgabe/Prompt-Baustein löschen ohne Rückfrage und Undo – ScheduledTasks.swift:177,209-224 – S
10. [Race] `fetchToken` beobachtet Zwischenablage bis 5 Min. weiter, auch nach Schließen (prüfen) – ScheduledTasks.swift:389-417 – S
11. [Bug] Eigentümerprüfung bei kritischen Projekten uneinheitlich (Footer fragt, Zeilenmenü/Palette/Details nicht) – MainWindow.swift:1079 vs. 1098; App.swift:919 – S
12. [Bug] Tick-Gedächtnis hakt nach Neustart Projekte an, deren Stand sich geändert hat; Haken bei geänderter Head-SHA verfallen lassen – Store.swift:901, SelectionMemory.swift:15-29 – M
13. [UX] Ersparnis-Zeile ohne „Stand von …“ wenn Neuladen fehlschlägt – Savings.swift:256-267,441-444 – S
14. [Perf] `Store.items.didSet` speichert SelectionMemory ~15× pro `set()`; bündeln – Store.swift:11-13,1135-1175 – S
15. [Perf] Menüleisten-Label baut bei jeder Änderung Filter + NSImage; cachen – App.swift:715-733 – S
16. [Perf] Hover-Popover startet je Zeile `deploys details`, auch bei knappem GitHub-Budget/Energiesparen – Row.swift:155-165, WaitingHover.swift:28-35 – S
17. [Perf] Palette: `paletteFold` je Eintrag und Taste; vorberechnen – CommandPalette.swift:20-60,243-247 – S
18. [Perf] Timeout-`asyncAfter` von `Tool.run` hängt bis 240 s; WorkItem abbrechen (prüfen) – Tool.swift:325-330 – S
19. [Perf] `moreMenu` rechnet bei jedem Body, auch geschlossen – MainWindow.swift:1802,1815-1828 – S
20. [UX] Bis zu fünf Leisten vor der Liste bei Mindesthöhe 540; Ersparnis in Zusammenfassung, Chips neben Suche – MainWindow.swift:454-465 – M
21. [UX] Last-Pille sagt nur „ausgelastet“; ab gelb ersten Grund inline („· Swap 3,2 GB“) – PerfGuard.swift:277-292 – S
22. [A11y] Pillen-Punkt immer Kreis, nur Farbe; Form je Stufe – PerfGuard.swift:206-213 – S
23. [UX] Pille steckt in `summaryBar`: verschwindet evtl. bei nur Render ohne Wartende (prüfen) – MainWindow.swift:1168-1192 – S
24. [UX] Plattform-Chip wechselt nur zyklisch; ab 3 Anbietern Menü – QuickFilters.swift:141-148 – S
25. [UX] Suchfeld ohne ×-Knopf – MainWindow.swift:787-791 – S
26. [Feature] Suchverlauf (↑ im Feld) – MainWindow.swift:787,1489-1515 – S
27. [Feature] Sortierung „Älteste Wartende zuerst“ + Alters-Marke („wartet seit 12 Tagen“) – Row.swift:274-276, MainWindow.swift:410-418 – S
28. [Feature] Gruppierung wählbar (Repo/Plattform/Status/keine) – MainWindow.swift:401-402 – M
29. [Feature] „Alte Wartende anhaken“ (> N Tage) im More-Menü – MainWindow.swift:1794-1834 – S
30. [UX] Bestätigungssheet kürzt auf 12 Zeilen trotz ScrollView; bei 40 Projekten blind – MainWindow.swift:63-67, DeployConfirmSheet.swift:23-28 – S
31. [Feature] Bestätigung/Footer mit geschätzter Dauer („etwa 6 Min bei 3 parallel“); `usualMinutes`, `maxParallel`, `queueETA` existieren – Store.swift:188,1449,1502 – S
32. [UX] Zeilen-Kontextmenü ohne Anhaken/Abhaken – MainWindow.swift:1601-1716 – S
33. [Feature] Deeplink `deploycenter://deploy?project=` öffnet nur die Bestätigung – App.swift:652-662 – S
34. [Feature] Mitteilungs-Aktionen „Nochmal“ und „Mit Claude beheben“ bei Fehlschlag – Notify.swift:213-224 – S
35. [Feature] Menüleiste: laufende Deploys mit Laufzeit/üblicher Dauer – App.swift:844-849 – S
36. [A11y] VoiceOver hört neue Auswahlsumme nicht – MainWindow.swift:1740 – S
37. [A11y] Trefferzahl der Suche nicht angesagt – MainWindow.swift:793-798 – S
38. [A11y] `ErrorText` meldet bei jedem onAppear erneut (prüfen) – Controls.swift:102-110 – S
39. [A11y] Toast mit Undo: Ansage nennt Aktion nicht (prüfen) – MainWindow.swift:511-515 – S
40. [A11y] Kosten-Balken > 2× Schnitt nur durch Orange; Muster/Beschriftung – CostsSheet.swift:220,258-260 – S
41. [i18n] `String(format: "%.1f")` zeigt auf Deutsch Dezimalpunkt (~12 Stellen); `decimal()` existiert (Controls.swift:30) – PerfGuard.swift:78,309-310, PerfCharts.swift:55,63, CostsSheet.swift:120, WeeklyCompare.swift:31-43, DiskClean.swift:25, DiskSpace.swift:37 – S
42. [i18n] Wochentag-Kürzel per `.prefix(2)` mehrdeutig (Tu/Th); `shortWeekdaySymbols` – ScheduledTasks.swift:312,511 – S
43. [UX] „Stop all“ pro Tab bricht Deploys aller Plattformen ab; Zahl/Plattformen nennen – MainWindow.swift:1760-1762,643-647 – S
44. [UX] Projektfenster mit nicht mehr geladenem Projekt: „Neu laden“/„Im Hauptfenster zeigen“ – App.swift:918-925 – S
45. [Test] `DeployConfirm.message` (12er-Grenze) ohne Test – MainWindow.swift:63-67 – S
46. [Test] `noticeLook`, `triggerName`, `TasksSettings.*Text` ohne Test – MainWindow.swift:916,1051; ScheduledTasks.swift:309-337 – S
47. [Test] Konsistenz `QuickFilter.failed.count` vs. `is:failed` – QuickFilters.swift:93, MainWindow.swift:361 – S
48. [Test] `Journal.appendNow` mit Skript-Lock (Stale-Lock) – Journal.swift:68-86 – M
49. [Test] Shift-Bereich/⌘A mit zugeklappten Gruppen – MainWindow.swift:438-449 – S
50. [Refactor] `visible` als reine Funktion in eigene Datei – MainWindow.swift:351-407 – M
51. [Refactor] `SearchQuery`/`SavedSearches`/Operator-Kette → Operator-Tabelle – MainWindow.swift:1887-1927 – S
52. [Refactor] Store.swift (2371 Z.): Seitenwächter (1983-2290), Rollback-Countdown (2280-2352), Toast/Messages (1222-1335) als Extensions auslagern – M
53. [Refactor] ~10 Alerts mit `Binding(get:set:)` → `.alert(item:)` – MainWindow.swift:651-771 – S

## CLI und lib (54 Punkte)

- 1 jq-Filter aus Dateikey gebaut + Pfadtraversal beim config import (deploys:3290,3301) – S, Sicherheit
- 2 for cf in $(jq keys) zerlegt Namen (deploys:3290) – S
- 3 PID-Wiederverwendung/kill-Race, pkill -P nur Kinder (deploys:2242, lib/disk.sh:183) – M
- 4 disk_measure: rm -rf tmp ohne trap (lib/disk.sh:167,193) – S
- 5 mktemp ohne trap an ~20 Stellen -> Helfer tmp_file/tmp_dir – M
- 6 Test: alle Temp-Dateien Modus 600 – S
- 7 mkdir-Lock ohne Stale-Handling (lib/stranded.sh:331, lib/autoship.sh:191) – M
- 8 REPOS-Datei nicht atomar anlegen (deploys:200) – S
- 9 config .bak nicht atomar (deploys:3300) – S
- 10/11 keyEnv-Parse dreifach, 3 Prozesse je Provider (deploys:646,657,706) – S
- 12 deploys (4600 Zeilen) in lib/cmd-*.sh aufteilen – L
- 13 zentrale Befehlstabelle -> Completion/Hilfe/man/Typo-Vorschlag – M
- 14 deploys <befehl> --help je Befehl – M
- 15 Test: jeder Befehl in Completion/Hilfe/CLI.md/man – S
- 16 man-Seiten pro Befehl – M
- 17 CLI-Texte auch Deutsch (DEPLOYS_LANG=de) – L
- 18 Provider-Listen parallel (deploys:749,1027,2424) – M
- 19 jq in Schleife (lib/plan.sh:55, lib/rules.sh:61) – S
- 20 gh api Cache-Wrapper – S
- 21 Schluesselbund-Secret pro Prozess cachen – S
- 22 sed "s#^$HOME#~#" bricht bei Sonderzeichen (lib/disk.sh) – S
- 23 mtime() dupliziert (localsessions:45, desktopsessions:192, perf:208) – S
- 24 curl_url_cfg doppelt (amplify.sh:49, digitalocean.sh:24) – S
- 25 mktemp-Override BSD/GNU (deploys:257) – S
- 26 gitlab_api: perl alarm fehlt -> Haenger (lib/githost.sh:122) – S
- 27 --exit-code fuer status/changed – S
- 28 --json konsistent (price, budget, providers enable ...) – M
- 29 --fields/--jq Ausgabefilter – M
- 30 config diff – S
- 31 config .bak rotieren / restore – S
- 32 Import-Whitelist, Test mit ../x – S
- 33 Fuzz-Tests Parser – S
- 34 lib/schedule.sh:28 akzeptiert Stunde 24-29 – S (echter Bug)
- 35 Reset-Zeit ohne Zeitzone (deploys:963) – S
- 36 CI: echten /bin/bash 3.2 – S
- 37/38 new-provider.sh:66 set -uo entfernt -e – S (echter Bug)
- 39 release.sh VERSION validieren/quoten (371,381) – S
- 40 release/build: keine Passwoerter auf Kommandozeile pruefen – S
- 41 reproduzierbare Tarballs + SHA256SUMS – S
- 42 doctor: Schluessel-Alter warnen – S
- 43 watch --exec/--notify – S
- 44 journal prune – M
- 45 Startzeit: 28 libs lazy laden (deploys:473) – M
- 46 require jq/gh/curl mit brew-Hinweis – S
- 47 Ctrl-C bei deploy --wait: Hinweis dass Deploy weiterlaeuft – S
- 48 Tests unter deutscher Locale – S
- 49 tests/all.sh Timeout je Suite – S
- 50 atomic_jq Helfer (15x kopiert) – M
- 51 Completion Namen mit Sonderzeichen – S
- 52 eval in _exit_traps: %q-Audit – S
- 53 Tests mit Leerzeichen/Umlauten in TMPDIR/DEPLOYS_CONFIG – S
- 54 report --weekly --md – S

## Provider (77 Punkte)

- Vercel: 1 Gruppierung per Deployment-name statt projectId (vercel.sh:383-460) bricht nach Umbenennung; 2 kein forceNew; 3 --no-cache per Env/withCache=0; 4 rollback druckt fest READY; 5 ungeprueftes $p/$d in URL-Pfaden (460,483,520,577); 6 previews nur 50 neueste inkl. Prod; 7 deploy --preview --ref; 8 Runtime-Logs; 9 Doctor Token-Ablauf/Team/Rate-Limit; 11 vercel_transient greift auf jede Zahl 5xx; 12 meta.deployedBy; 13 Felder lastTook/lastBy/lastRef/region; 14 dashboard-Slug cachen; 66 402/403 Fehlertexte; 67 Protection-Bypass-Hinweis
- Render: 10 Doctor prueft Key nicht; 15 Doku-Bug status/cancel Argumente (render.md:44 vs render.sh:461); 16 pausierte Dienste -> klare Meldung; 17 rollback nur 20 Deploys + String-Interpolation; 18 rollback Pipe verschluckt API-Fehler; 19 region/plan/numInstances; 20 lastTook; 21 Workspace waehlen; 22 render-owners.json ohne Lock; 23 Fehlertexte 402/409/400/5xx; 24 Retry-After Datumsformat; 25 Jitter; 27 Blueprint-Auto-Sync Warnung; 28 logs --level/--since; 68 Wait-Takt je Diensttyp
- Alle: 26 gemeinsame 429-Abkuehlzeit (lib/http.sh); 29 env-diff nur Vercel; 30 gemeinsame Felder lastTook/lastBy/region/plan; 31 lastMsg einzeilig (deno, northflank, firebase, heroku, do, hook); 32 tokenOk vs keyOk vereinheitlichen; 33/34 Vertrags-/Fehlerpfad-Tests; 35 Testluecken vercel/render; 36 Vercel-Fixtures; 37 ungepruefte IDs (do, netlify, render); 50 serielle N+1-Schleifen (fly, deno, heroku, firebase, northflank, ghpages); 57 ETag; 58 history fuer 8 Anbieter; 62 Cloudflare per_page; 63 curl --compressed; 64 _meta.rateLimit; 65 deploys <p> ping; 77 _rollback_plan als Vertragsfunktion
- Einzelne Anbieter: Netlify 38 Poll-Ende liefert id:null, 39 deploy_time; Railway 40 kein Retry bei query, 41 --sha, 42 nur 20 Deployments; Koyeb 43 lastSha ist Deployment-ID (Bug), 44 url null, 45 sha/use_cache; Deno 46 Redeploy kann Preview/fehlgeschlagenes live setzen (Bug, prüfen); Fly 47 Maschinen ohne Health-Wait, 48 Felder, 49 mehrere Orgs; Heroku 51 Release schon succeeded -> watch sieht ready zu frueh, 52 Formation, 53 Token-Ablauf; GH Pages 54 logs, 55 rollback, 56 cancel meldet zu frueh canceled; Firebase 59 Preview-Kanaele; Hook 60 Retry vor Trigger, 61 caps; 75/76 Doku/Tests
- Neue Anbieter: 69 Appwrite Sites, 70 Shopify Oxygen, 71 Webflow, 72 Stormkit/Upsun/Qovery/Zerops, 73 Firebase App Hosting, 74 AWS App Runner/Beanstalk

## iPhone, Widgets (78 Punkte)

- Sicherheit/Datenschutz: 1 BGContinuedProcessingTask-Titel nennt Projektnamen (PhoneStore.swift:742); 2 HistoryCache in UserDefaults -> Backup (HistoryCache.swift:10); 3 deploycenter://deploy?key= ohne Herkunftshinweis (Views.swift:118); 4 Handy ignoriert Freeze/Owner-Check/Allowlist des Macs (PhoneLink.swift:12); 5 iPhone-Deploys fehlen im Mac-Journal; 6 iPad Mehrfachfenster Cover; 7 Vercel-Token-Ablauf vorab; 8 Render-Key-Warnung; 9 Clipboard ohne localOnly/Ablauf (ProjectList ~140)
- Bugs/Fehler: 10 Live-Activity-Limit still (LiveDeploy.swift:26); 11 N Polling-Schleifen bei deployMany; 12 mehrere Vercel-Teams (Clients.swift:375); 13 adaptives Background-Intervall; 14 "Build ungewoehnlich lang" fehlt; 15 toter accessoryInline-Zweig (DeployWidget:588); 16 widgetURL nur Small (DeployWidget:511,335); 17 Lock-Screen zeigt bei veraltet gruenen Haken (461); 18 WaitingControl ohne Grund; 19 Promote-Hinweis; 20 Statusseite-Knopf bei 5xx; 21 Anbieter 24h nicht lesbar Meldung; 22 follow-Limit fix 20 min
- Widgets: 23 OutagesWidget Lock Screen; 24 ProblemsWidget inline; 25 interaktive Widgets; 26 NSSupportsLiveActivitiesFrequentUpdates; 27 Ring in Dynamic Island; 28 nextScheduled aufs iPhone; 29 Control ohne App oeffnen; 30 Control "Fehlgeschlagen"; 31 Reload-Takt nur bei platziertem Widget; 32 Fehlergrund im Widget
- Intents: 33 FailuresIntent ReturnsValue; 34 EntityStringQuery; 35 Projektstatus-Intent; 36 Donations; 37 Intent "Jetzt aktualisieren"; 38 ShortcutsLink; 39 Spotlight-Items
- Mitteilungen: 41 Projekt stumm 7 Tage; 42 Aktion "Log ansehen"; 43 Schalter je Ereignis; 44 Morgen-Sammelmeldung; 45 Badge Fehler statt PRs; 46 Hinweis bei verweigerter Freigabe
- iPad: 47 Spaltenbreite; 48 Pfeiltasten; 49 Hover; 50 Menueleiste; 51 dritte Spalte
- A11y/Lokal.: 52 Rotor; 53 differentiateWithoutColor; 54 Summary tippbar; 55 Statuswechsel ansagen; 56 Timer-Sprache gemischt; 57 In-App-Sprachwahl; 58 Plural-Pruefung; 59 Icon dunkel/tinted
- Perf: 60/61 Filter in body; 62 isExpensive; 63 Spotlight O(n)
- Sync: 64 Rueckkanal iPhone->Mac; 65 Waehrung fest USD (DeployWidget:64); 66 Handoff Mac nimmt Aktivitaet nicht an
- Features: 67 Link einfuegen; 68 Suche nach SHA/PR-Titel; 69 lokales Anheften; 70 Build-Dauer-Diagramm; 71 Deploy ohne Build-Cache; 72 Doku "Warum nicht"
- Tests/CI/Doku: 73 follow/deploy-Schleife testbar machen; 74 DeployActivity Decode-Test; 75 Notes-Test; 76 CI Xcode 26 fuer iOS-26-Zweige; 77 WIDGETS-IOS.md QR-Gueltigkeit 5 min vs Code 2 min vs Changelog 90 s (Doku-Bug); 78 App-Store-Screenshots Widgets/Live Activity

## Integrationen, Website, CI, Community (85 Punkte)

- A Website: 1 hreflang Startseiten EN/DE (site/index.html:14, de/index.html:10); 2 check-site hreflang fuer alle Seiten; 3 20 von 40 Guides ohne DE; 4 Blog-Post previews-are-for-people ohne DE; 5 Parity-Warnung in CI; 6 DE-404; 7 Related-Artikel automatisch; 8 Lesezeit; 9 forced-colors/prefers-contrast fehlen; 10 axe/pa11y; 11 Lighthouse CI; 12 AVIF; 13 fetchpriority LCP; 14 rel=me/sameAs; 15 llms-full.txt; 16 CSP nur Meta; 17 Referrer-Policy fehlt; 18 dateModified aus git; 20 Site-Suche; 21 Copy-Buttons Guides; 22 Demo-Modus + Terminalaufnahme; 23 VERIFY.md verlinken
- B MCP: 24-30 neue Tools (prs, morning, secrets, budget, outages, hooks, metrics); 31 resource_link; 32 tools/list_changed; 33 resources/subscribe; 34 sampling fuer explain-failure; 35 JSON-Tools tragen Freitext ohne untrusted-Rahmen (server.mjs:360,615); 36 scrub() entfernt keine Zero-Width/Tag-Zeichen (U+E0000) (server.mjs:362) -> Prompt-Injection; 37 Injection-Test je Tool; 38 SECRET_RULES erweitern (vcp_, sbp_, lin_api_, ntn_, SK...); 39 Rate-Limit Reads/min; 40 deploys_cancel; 41 npm/server.json/Registry; 42 .mcpb-Bundle; 43 Node-Matrix; 44 Contract-Test Tool-Beschreibungen; 45 DEPLOYS_MCP_TOOLSET=core
- C CI: 46 CI-Schritte vs suites.txt manuell dupliziert; 47 PRs nur Linux (macOS-Minuten teuer); 48 all.sh --changed in PRs; 49 Matrix-Sharding; 50 Monolith-Suiten teilen (script-tests 152KB); 51 Testdateien nach Funktion benennen; 52 flaky-check auf PRs; 53 TZ/LANG-Laeufe; 54 kcov; 55 Positiv/Negativ je SECRET_RULE; 56 Fuzz NAME_RE; 57 badge svg Test; 58 Statusseite Screenshot; 59 Action-Test; 60 dependabot directories+swift; 61 zizmor; 62 Scorecard; 63 CodeQL; 64 Provenance+SBOM; 65 Release-Check-Workflow; 66 Release-Notes aus CHANGELOG; 67 Appcast-Rollback; 68 wiederverwendbare Workflows
- D Community: 69 CODEOWNERS Luecken (mcp, hooks, claude-code, SECURITY); 70 Issue-Template Integrationen; 71 PR-Template MCP-Zeile; 72 SUPPORT.md/GOVERNANCE.md; 73 SECURITY/CONTRIBUTING DE; 74 stale-Bot; 75 labeler; 76 Discussions Integrations; 77 zweite Meldeadresse; 78 Schweregrad-Zielzeiten; 79 Prompt-Injection-Abschnitt in SECURITY-MODEL
- E Integrationen: 80 Buildkite/Azure Pipelines; 81 Fastlane; 82 Devcontainer-Feature; 83 pre-commit-Hook; 84 Check-Run-App; 85 Neovim/Zed/JetBrains

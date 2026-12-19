# Ideen 74: iPhone/iPad-App – Oberfläche, Bedienbarkeit, Flows, Barrierefreiheit, iPad

Stand 19.12.2026. Jede Ansicht in `ios/App` (jede `struct …: View` und die Modifier `DeployQuestions`, `LogFromNote`) wurde Zeile für Zeile durchgegangen,
je Zustand: leer, lädt, Fehler, offline, viele Daten, lange Namen, Dunkelmodus, großer Text (bis AX5), VoiceOver, Querformat, iPad, Split View/Slide Over,
Stage Manager, Hardware-Tastatur. Abgeglichen mit `docs/IDEEN-72-ios.md` (A–H und alle Nachträge): was dort erledigt oder übersprungen ist, fehlt hier.
`docs/IDEEN-73-ios.md` lag beim Schreiben noch nicht auf `main`; Doppeltes zu Runde 73 wird beim Umsetzen gestrichen (dann ⏭ mit Verweis).

Regeln wie immer: nichts startet einen Build, Deploy, Rollback oder Abbruch ohne ausdrücklichen Tipp und Face ID. Keine echten Projektnamen
(Beispiele heißen `shop-web`, `api-core`). Neue Texte immer als Paar `L("English", "Deutsch")`.

**Format je Punkt:** `Datei:Zeile` — was zu tun ist. Nutzen. · Aufwand **S** (< 30 min), **M** (1–2 h), **L** (mehr) · **Cloud** (ohne Xcode machbar:
Text in einem bestehenden `L()`-Paar, Doku oder reine Logik in einer Datei, die `ios/test.sh` übersetzt, mit Test) oder **Mac** (SwiftUI-Code, Layout,
Barrierefreiheits-Modifier, braucht Simulator oder Gerät; bleibt für die lokale iOS-Session). Zeilen beziehen sich auf `main` vom 19.12.2026.

**Umfang:** 1876 Punkte, davon 428 Cloud und 1448 Mac. Erledigt: 19 (✅).

## Fehler, die beim Durchgehen auffielen (zuerst erledigt)

- ✅ Rückgängig-Fenster verlor Deploys: `undoKey` hielt nur ein Projekt, „Alle deployen“ startete mit eingeschaltetem Fenster nur das letzte; jetzt `undoKeys` (Liste), die Leiste nennt alle wartenden.
- ✅ Sperre: ⌘, und ⌘D sowie `deploycenter://settings` öffneten Einstellungen bzw. die Deploy-Frage über dem Sperrbildschirm.
- ✅ Vibration am Ende eines Deploys beachtete den Schalter „Vibration“ nicht.
- ✅ Mitteilungen aus / Einstellungen importiert: nur der Morgenbericht wurde neu geplant, der Abendbericht blieb.
- ✅ „Zwischenspeicher leeren“ ließ die gespeicherten Fehler-Logs liegen; die Fußzeile behauptete „kein Log-Text“.
- ✅ Grammatik: „seit vor 3 Stunden“, „Live seit vor …“, „1 Commits warten“, „1 neuere Deploys“, „1 Fehlerzeilen“, „vor 1 Tagen“, „in 1 Tagen“, „Github“, „Eine dem Gerätecode-Frage“.
- ✅ Notiz-Fußzeile „Bleibt auf diesem Gerät“ verschwieg den Einstellungs-Export.
- Offen (Mac): VoiceOver liest die Liste hinter Sperr- und Aufnahme-Abdeckung (D, `Views.swift:208`); Sheets liegen über beiden Abdeckungen; Toasts und Fragen erscheinen in jedem Fenster (Stage Manager).
- Offen (Mac): „Projekte auswählen“ zählt aktuelle Projekte als deploybar (A, `ListExtras.swift:106`); pausierte und nie deployte Projekte bekommen das grüne Häkchen (`ProjectRow.swift:69`).
- Offen: getippte, nicht gesicherte Schlüssel gehen beim Zurückkommen aus einer Unterseite verloren (`SettingsView.swift:317`); „Schlüssel auf diesem iPhone löschen“ fragt nicht nach Face ID (`ConnectMac.swift:98`).

## A. Liste, Zeilen, Auswahl (ProjectList, ProjectRow, ListExtras, ListTools, ListMore, ListQuery)


### ProjectList (ios/App/ProjectList.swift)

1. `ios/App/ProjectList.swift:40` — Beim Tipp auf „Erneut versuchen“ im leeren Zustand springt die Ansicht wegen `!store.loading` von EmptyState auf die Liste mit Skeleton und zurück (Flackern); stattdessen EmptyState stehen lassen und im Knopf einen ProgressView zeigen. Nutzen: kein Springen zwischen zwei Bildschirmen. · M · Mac
2. `ios/App/ProjectList.swift:41` — EmptyState hat kein Pull-to-Refresh (ContentUnavailableView liegt nicht in einer ScrollView); in `ScrollView { … }.refreshable { await store.refreshByHand() }` einbetten. Nutzen: dieselbe Geste wie in der Liste funktioniert auch im leeren Zustand. · S · Mac
3. `ios/App/ProjectList.swift:51` — Offline-Text kürzen, er belegt bei AX5 einen halben Bildschirm: EN „Offline · read \(…). Deploying and rolling back are off.“ / DE „Offline · Stand \(…). Deployen und Zurückrollen sind aus.“. Nutzen: Liste bleibt bei großem Text sichtbar. · S · Cloud
4. `ios/App/ProjectList.swift:50` — Wechsel auf offline/online für VoiceOver ansagen (`AccessibilityNotification.Announcement` bei `onChange(of: store.offline)`), EN „Offline. Deploying is off.“ / DE „Offline. Deployen ist aus.“ und EN „Back online.“ / DE „Wieder online.“. Nutzen: blinde Nutzer merken, warum Deploy-Aktionen verschwinden. · S · Mac
5. `ios/App/ProjectList.swift:53` — Offline-Banner nur in `.secondary` und Fußnote: Symbol `wifi.slash` in `Color.warningText` färben und Zeile als `.listRowBackground` leicht hinterlegen. Nutzen: der Zustand fällt beim Blick auf die Liste auf. · S · Mac
6. `ios/App/ProjectList.swift:50` — Offline-Banner ohne Aktion: Knopf EN „Check again“ / DE „Erneut prüfen“ daneben, der `store.reload()` anstößt. Nutzen: Nutzer muss nicht erst ziehen. · S · Mac
7. `ios/App/ProjectList.swift:55` — „Seit deinem letzten Besuch: 1 rot“ ist nicht antippbar; Tipp setzt die Suche auf `is:failed` bzw. zeigt die neu live gegangenen. Nutzen: vom Hinweis direkt zu den betroffenen Projekten. · M · Mac
8. `ios/App/ProjectList.swift:59` — Schließen-Knopf (xmark) ist nur ein Symbol mit `.plain`-Stil, Tap-Ziel unter 44 pt; `.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())`. Nutzen: trifft man auch mit dem Daumen. · S · Mac
9. `ios/App/ProjectList.swift:56` — HStack „Seit deinem letzten Besuch“ als ein VoiceOver-Element mit `.accessibilityAction(named: "Ausblenden")` statt zwei getrennter Elemente. Nutzen: ein Wisch weniger, Aktion über Rotor. · S · Mac
10. `ios/App/ProjectList.swift:59` — Ausblenden des Hinweises ohne Animation; `withAnimation` (bei `reduceMotion` ohne). Nutzen: Liste springt nicht. · S · Mac
11. `ios/App/ProjectList.swift:63` — Kopfzeile (ListHeadline) und Summary darunter sagen dieselben Zahlen zweimal; für VoiceOver Summary als Container mit Label EN „Summary“ / DE „Übersicht“ gruppieren (`.accessibilityElement(children: .contain)`), damit man den Block überspringen kann. Nutzen: kürzerer Weg zur Liste. · S · Mac
12. `ios/App/ProjectList.swift:63` — Kopfzeile im iPhone-Querformat ausblenden, wenn die Summary-Zahlen in einer Reihe stehen (gleiche Information, wenig Höhe). Nutzen: im Querformat ist mehr als eine Zeile Liste sichtbar. · S · Mac
13. `ios/App/ProjectList.swift:66` — „Nur geänderte“ ist an, aber nirgends in der Liste sichtbar (nur im Menü); analog zum Scope-Knopf eine Zeile EN „Only changed projects are shown · Show all“ / DE „Nur geänderte Projekte sichtbar · Alle zeigen“. Nutzen: niemand sucht ein „verschwundenes“ Projekt. · S · Mac
14. `ios/App/ProjectList.swift:67` — „Alle Projekte zeigen“ nennt den aktiven Filter nicht; Label EN „Filter: Failed · Show all“ / DE „Filter: Fehler · Alle zeigen“ (Titel aus dem Scope). Nutzen: man sieht, warum nur 2 Projekte da sind. · S · Mac
15. `ios/App/ProjectList.swift:20` — `Scope` hat keinen Titel; `var title` mit denselben Wörtern wie die Scope-Leiste ergänzen, damit Knopf, Leiste und VoiceOver gleich heißen. Nutzen: eine Quelle für die Wörter. · S · Mac
16. `ios/App/ProjectList.swift:69` — PhoneHealthCard, GuideCards und AutopilotCard stehen alle im ersten Abschnitt und schieben auf dem iPhone SE das erste Projekt unter die Falz; GuideCards in einen eigenen, einklappbaren Abschnitt nach den Projekten verschieben. Nutzen: Projekte zuerst. · M · Mac
17. `ios/App/ProjectList.swift:72` — `store.projects.filter` läuft pro Body-Auswertung sechsmal (Z. 72, 78, 110, 150, 165, 196); einmal am Anfang von `list` vorberechnen. Nutzen: flüssiges Scrollen bei 200 Projekten. · M · Mac
18. `ios/App/ProjectList.swift:73` — „Alle N wartenden deployen …“ verschwindet offline ganz; stattdessen deaktiviert mit Fußnote EN „Off while offline“ / DE „Aus, solange offline“ zeigen. Nutzen: die Funktion bleibt auffindbar. · S · Mac
19. `ios/App/ProjectList.swift:72` — „Alle wartenden deployen“ ignoriert Scope und Suche (bei Scope „Render“ startet es auch Vercel-Projekte); nur die sichtbaren wartenden nehmen und im Label nennen: EN „Deploy all 2 waiting on Render …“ / DE „Alle 2 wartenden auf Render deployen …“. Nutzen: tut, was man sieht. · M · Mac
20. `ios/App/ProjectList.swift:72` — `ready` nimmt nur `group == .waiting`; Projekte mit „noch nie deployt“ zählen dazu, aber das Label sagt „wartend“. Im Bestätigungsdialog „noch nie deployt“ getrennt nennen. Nutzen: kein Überraschungs-Erstdeploy. · S · Mac
21. `ios/App/ProjectList.swift:75` — „Alle … deployen“ sieht aus wie jede andere Zeile; `.buttonStyle(.borderedProminent)` bzw. `.tint(.accentColor)` und volle Breite. Nutzen: Hauptaktion des Bildschirms wird erkennbar. · S · Mac
22. `ios/App/ProjectList.swift:73` — Ab 2 Projekten erst sichtbar; bei genau einem wartenden Projekt Knopf EN „Deploy \(name) …“ / DE „\(name) deployen …“ zeigen. Nutzen: der häufigste Fall bekommt auch eine Abkürzung. · S · Mac
23. `ios/App/ProjectList.swift:79` — Auto-Deploy-Hinweis ist nur Text; antippbar machen und die Suche auf `is:auto` setzen (siehe ListQuery). Nutzen: man sieht, welche Projekte bei jedem Push kosten. · S · Mac
24. `ios/App/ProjectList.swift:81` — Text kürzen: EN „1 project builds on every push (auto-deploy or Git connected).“ / DE „1 Projekt baut bei jedem Push (Auto-Deploy oder Git verbunden).“ — „can build“ verwässert die Warnung. Nutzen: klarer, kürzer bei AX5. · S · Cloud
25. `ios/App/ProjectList.swift:82` — Plural-Text analog: EN „\(auto) projects build on every push (auto-deploy or Git connected).“ / DE „\(auto) Projekte bauen bei jedem Push (Auto-Deploy oder Git verbunden).“. Nutzen: einheitlich mit dem Singular. · S · Cloud
26. `ios/App/ProjectList.swift:85` — Auto-Deploy-Hinweis bei jeder Öffnung; ausblendbar machen (x, gemerkt bis sich die Zahl ändert). Nutzen: weniger Lärm für Leute, die es bewusst so wollen. · M · Mac
27. `ios/App/ProjectList.swift:88` — Fußzeile „Stand vor 5 Minuten“ ist nicht antippbar; Tipp lädt neu (für Nutzer ohne Ziehgeste, Switch Control). Nutzen: zweiter Weg zum Aktualisieren. · S · Mac
28. `ios/App/ProjectList.swift:93` — Veralteter Stand nur über Farbe erkennbar; bei `.veryOld` Text ergänzen EN „ (old)“ / DE „ (alt)“. Nutzen: auch für Farbenblinde und VoiceOver. · S · Mac
29. `ios/App/ProjectList.swift:90` — TimelineView läuft alle 30 s auch bei Stand > 1 h; `.periodic(by: 60)` reicht ab „vor einer Stunde“. Nutzen: weniger Neuzeichnen. · S · Mac
30. `ios/App/ProjectList.swift:92` — Im Demo-Modus steht „Demodaten“ nur klein in der Fußzeile unten; ein Banner oben EN „Demo data · nothing is deployed“ / DE „Demodaten · nichts wird deployt“. Nutzen: Screenshots/Vorführung verwechselt niemand mit echten Daten. · S · Mac
31. `ios/App/ProjectList.swift:99` — Fehlerzeilen in der Fußzeile haben keine Aktion; je Zeile Kontextmenü EN „Copy“ / DE „Kopieren“ und Knopf „Erneut versuchen“. Nutzen: Fehlermeldung landet ohne Abtippen im Ticket. · S · Mac
32. `ios/App/ProjectList.swift:99` — Fehler im Footer sind bei 200 Projekten unter der ganzen Liste vergraben; den ersten Fehler zusätzlich oben im ersten Abschnitt als rote Zeile mit „Mehr“ zeigen. Nutzen: Fehler werden gesehen. · M · Mac
33. `ios/App/ProjectList.swift:101` — EN „Shown as last read: vercel“ ist unklar; EN „Could not read \(…) just now; showing the last state.“ / DE „\(…) gerade nicht lesbar; zeige den letzten Stand.“ (Textteile in den bestehenden L-Aufrufen). Nutzen: man versteht, dass die Daten alt sind. · S · Cloud
34. `ios/App/ProjectList.swift:101` — Anbieter in `stale` erscheinen als `rawValue`; die Projekte dieses Anbieters in der Zeile mit einem Uhr-Symbol markieren. Nutzen: man weiß, welche Zeilen alt sind. · M · Mac
35. `ios/App/ProjectList.swift:103` — „Schlüssel prüfen“ steht klein im Footer unter allen Projekten; als gelbe Karte oben im ersten Abschnitt zeigen. Nutzen: ein abgelehnter Schlüssel ist der wichtigste Zustand. · S · Mac
36. `ios/App/ProjectList.swift:110` — Eine Suche zeigt auch ausgeblendete Projekte, die Zeile verrät das aber nicht; in `row()` ein `moon.zzz`-Symbol und für VoiceOver EN „hidden until 18:00“ / DE „ausgeblendet bis 18:00“ ergänzen. Nutzen: kein Rätseln, warum es sonst fehlt. · S · Mac
37. `ios/App/ProjectList.swift:113` — Abschnitt „Angeheftet“ ohne Anzahl; Header EN „Pinned (3)“ / DE „Angeheftet (3)“. Nutzen: Überblick bei langen Listen. · S · Mac
38. `ios/App/ProjectList.swift:113` — Angeheftete Projekte lassen sich nicht umsortieren; `onMove` mit `EditButton` im Abschnitt „Angeheftet“ (braucht geordnete Pins, siehe NotePlan). Nutzen: wichtigstes Projekt ganz oben. · M · Mac
39. `ios/App/ProjectList.swift:113` — Angeheftete Projekte, die gerade wegen Scope/Suche nicht passen, verschwinden kommentarlos; Hinweis im Header EN „Pinned (2 hidden by the filter)“ / DE „Angeheftet (2 durch Filter verborgen)“. Nutzen: Pins gehen nicht „verloren“. · S · Mac
40. `ios/App/ProjectList.swift:121` — Auf-/Zuklappen der Repo-Gruppe ohne Animation; `withAnimation(reduceMotion ? nil : .default)`. Nutzen: man sieht, was passiert. · S · Mac
41. `ios/App/ProjectList.swift:121` — Gruppen-Header-Knopf ohne `.isHeader`-Trait; ergänzen, damit der VoiceOver-Rotor „Überschriften“ von Repo zu Repo springt. Nutzen: schnelles Navigieren bei 30 Repos. · S · Mac
42. `ios/App/ProjectList.swift:131` — Zustand nur im Hint; `.accessibilityValue(open ? "aufgeklappt" : "zugeklappt")` (EN „expanded“ / „collapsed“). Nutzen: VoiceOver sagt den Zustand, nicht nur was der Tipp tut. · S · Mac
43. `ios/App/ProjectList.swift:124` — Lange Repo-Namen („acme-labs/shop-web-frontend-monorepo“) ohne `lineLimit`/`truncationMode(.middle)`; Owner-Teil grau und kleiner. Nutzen: Repo-Name bleibt lesbar. · S · Mac
44. `ios/App/ProjectList.swift:128` — Chevron-Symbol wird von VoiceOver als „Nach unten“ mitgelesen; `.accessibilityHidden(true)`. Nutzen: sauberes Label. · S · Mac
45. `ios/App/ProjectList.swift:128` — Chevron rotieren statt Symbol tauschen (`.rotationEffect`, bei Reduce Motion ohne). Nutzen: ruhigeres Bild. · S · Mac
46. `ios/App/ProjectList.swift:118` — Zugeklappte Gruppe verbirgt auch fehlgeschlagene Projekte; im Header ein rotes `xmark.octagon.fill` mit Anzahl, wenn darin etwas fehlschlägt. Nutzen: Fehler gehen beim Zuklappen nicht unter. · M · Mac
47. `ios/App/ProjectList.swift:118` — Zugeklappte Gruppen per Kontextmenü auf dem Header deployen: EN „Deploy waiting in this repo …“ / DE „Wartende dieses Repos deployen …“. Nutzen: Monorepo mit 4 Projekten in einem Schritt. · M · Mac
48. `ios/App/ProjectList.swift:117` — Repo-Gruppen auf dem iPad mit Hardware-Tastatur: ⌘← / ⌘→ klappt die Gruppe des gewählten Projekts zu/auf. Nutzen: Tastaturbedienung. · M · Mac
49. `ios/App/ProjectList.swift:138` — Nach „Alle 40 zeigen“ gibt es keinen Weg zurück; Knopf EN „Show fewer“ / DE „Weniger zeigen“ am Ende. Nutzen: lange Aktuell-Liste wieder einklappbar. · S · Mac
50. `ios/App/ProjectList.swift:144` — „Alle 40 zeigen“ → EN „Show 30 more“ / DE „30 weitere zeigen“ (Anzahl der verborgenen). Nutzen: sagt, was dazukommt. · S · Mac
51. `ios/App/ProjectList.swift:138` — Einklappen gilt nur ohne Suche, aber auch bei aktivem Scope „Alle“ mit „Nur geänderte“ aus; bei `byRepo` gilt es gar nicht — dort lange Gruppen (> 15) ebenso kürzen. Nutzen: gleiches Verhalten in beiden Ansichten. · M · Mac
52. `ios/App/ProjectList.swift:146` — Abschnittsüberschriften ohne Anzahl; EN „Waiting (5)“ / DE „Wartet (5)“. Nutzen: Zahl ohne Scrollen. · S · Mac
53. `ios/App/ProjectList.swift:146` — Abschnitt „Aktuell“ per Header-Tipp einklappbar machen (wie Repo-Gruppen). Nutzen: bei 150 aktuellen Projekten bleibt nur das Wichtige. · M · Mac
54. `ios/App/ProjectList.swift:150` — Wenn alle passenden Projekte ausgeblendet (Snooze) sind, ist die Liste leer ohne Hinweis, weil `contains(where: matches)` die ausgeblendeten mitzählt; auf `visible.isEmpty` prüfen und EN „All matching projects are hidden.“ / DE „Alle passenden Projekte sind ausgeblendet.“. Nutzen: kein leerer Bildschirm ohne Erklärung. · S · Mac
55. `ios/App/ProjectList.swift:152` — Leer-Text als ContentUnavailableView mit Symbol wie bei der Suche statt grauer Listenzeile. Nutzen: einheitliches Aussehen beider Leerzustände. · S · Mac
56. `ios/App/ProjectList.swift:155` — „Filter zurücksetzen“ als `.borderless`-Knopf mit Symbol `line.3.horizontal.decrease.circle`; jetzt sieht er wie eine Zeile aus. Nutzen: erkennbar als Aktion. · S · Mac
57. `ios/App/ProjectList.swift:157` — Keine Treffer: Knopf EN „Clear search“ / DE „Suche löschen“ in `actions:` ergänzen. Nutzen: ein Tipp statt Feld leeren. · S · Mac
58. `ios/App/ProjectList.swift:157` — Keine Treffer bei aktivem Scope: zweiten Knopf EN „Search all projects“ / DE „In allen Projekten suchen“ (setzt Scope auf Alle). Nutzen: häufigster Grund für „keine Treffer“ ist der Scope. · S · Mac
59. `ios/App/ProjectList.swift:161` — Bei `repo:` und eingeschaltetem „Namen ausblenden“ gibt es nie Treffer; Erklärung EN „Repositories are hidden while “Hide names” is on.“ / DE „Repositories sind verborgen, solange „Namen ausblenden“ an ist.“ (Logik siehe QueryDescription). Nutzen: kein Rätseln. · S · Mac
60. `ios/App/ProjectList.swift:161` — Beispielbegriffe im Leer-Text antippbar machen (setzen die Suche); jetzt reiner Text. Nutzen: Syntax lernt man durch Tippen. · M · Mac
61. `ios/App/ProjectList.swift:167` — „2 ausgeblendete zeigen“ holt alle auf einmal zurück, ohne Rückgängig; Sheet mit den ausgeblendeten Projekten, ihrer Rückkehrzeit und je Zeile „Zeigen“. Nutzen: gezielt ein Projekt zurückholen. · M · Mac
62. `ios/App/ProjectList.swift:167` — Text EN „Show 2 hidden projects“ / DE „2 ausgeblendete Projekte zeigen“. Nutzen: „ausgeblendete“ allein lässt offen, was. · S · Cloud
63. `ios/App/ProjectList.swift:169` — Zusammenfassung zählt alle ausgeblendeten (auch inzwischen fehlgeschlagene), der Knopf darüber nur wartende; `Snooze.summary` mit den gefilterten Schlüsseln aufrufen. Nutzen: beide Zahlen stimmen überein. · S · Mac
64. `ios/App/ProjectList.swift:172` — `hidden` wird nur bei `onAppear` neu gelesen; ein „1 Stunde“-Snooze läuft ab, ohne dass das Projekt zurückkommt, solange die Liste offen ist. TimelineView/Timer bis zum nächsten Ende aus `Snooze.active()`. Nutzen: Projekt kommt pünktlich zurück. · M · Mac
65. `ios/App/ProjectList.swift:173` — Nach Import der Einstellungsdatei werden nur Pins neu gelesen; auch `hidden` und `collapsedRepos` neu laden. Nutzen: Import wirkt sofort vollständig. · S · Mac
66. `ios/App/ProjectList.swift:174` — Suchfeld-Platzhalter „Projekte“ verrät die Syntax nicht; EN „Name, repo or is:failed“ / DE „Name, Repo oder is:failed“. Nutzen: Funktion wird entdeckt. · S · Cloud
67. `ios/App/ProjectList.swift:174` — Auf dem iPad Suchfeld immer sichtbar: `.searchable(…, placement: .navigationBarDrawer(displayMode: .always))` bei regulärer Breite. Nutzen: kein Herunterziehen nötig, um zu suchen. · S · Mac
68. `ios/App/ProjectList.swift:175` — Scopes „Vercel“ und „Render“ auch dann, wenn nur ein Anbieter eingerichtet ist; nur zeigen, wenn beide Projekte haben. Nutzen: kürzere, passende Scope-Leiste. · S · Mac
69. `ios/App/ProjectList.swift:175` — Sechs Scopes passen auf dem iPhone SE nicht in die Segmentleiste (DE „Wartend“, „Fehler“ werden abgeschnitten); Anbieter-Scopes in ein Menü auslagern oder `.searchScopes(…, activation: .onSearchPresentation)`. Nutzen: lesbare Scope-Leiste. · S · Mac
70. `ios/App/ProjectList.swift:177` — Scope-Wörter einheitlich mit Summary und Shortcuts: DE „Wartend“ hier, „Wartet“ im Abschnitt, „warten“ in der Kopfzeile; überall DE „Wartet“ verwenden. Nutzen: ein Begriff für einen Zustand. · S · Cloud
71. `ios/App/ProjectList.swift:178` — DE „Baut“ als Scope-Titel; im Summary „bauen“, im Abschnitt „Baut oder fehlgeschlagen“; vereinheitlichen auf DE „Baut“. Nutzen: Konsistenz. · S · Cloud
72. `ios/App/ProjectList.swift:185` — Vorschläge zeigen nur den rohen Begriff „is:failed“; zweite Zeile mit Erklärung EN „failed builds“ / DE „fehlgeschlagene Builds“ (Logik `ListSearch.explain`, siehe ListQuery). Nutzen: Syntax ohne Doku verständlich. · S · Mac
73. `ios/App/ProjectList.swift:189` — Letzte Suchen lassen sich nur unter „Daten dieser App“ löschen; Eintrag EN „Clear recent searches“ / DE „Letzte Suchen löschen“ unter den Vorschlägen. Nutzen: Aufräumen dort, wo man sie sieht. · S · Mac
74. `ios/App/ProjectList.swift:189` — Letzte Suchen auch bei „Namen ausblenden“ sichtbar; dann ausblenden (sie können echte Namen enthalten). Nutzen: kein Namensleck bei Vorführungen. · S · Mac
75. `ios/App/ProjectList.swift:192` — Suche ohne Treffer wird trotzdem in „Letzte Suchen“ gespeichert; nur speichern, wenn `visible` nicht leer ist. Nutzen: keine Tippfehler in den Vorschlägen. · S · Mac
76. `ios/App/ProjectList.swift:192` — Letzte Suchen werden nur bei Return gespeichert, nicht beim Tipp auf einen Vorschlag; auch bei `searchCompletion` + Treffer merken. Nutzen: häufig genutzte Filter tauchen auf. · S · Mac
77. `ios/App/ProjectList.swift:194` — Tastaturkürzel für „Nur geänderte“ (⌘⇧C) und „Nach Repository gruppieren“ (⌘⇧G) über `ListActions` ergänzen und in ShortcutsView auflisten. Nutzen: iPad-Tastaturnutzer schalten Ansichten ohne Menü. · M · Mac
78. `ios/App/ProjectList.swift:194` — ⌘⇧H „Ausgewähltes Projekt bis morgen ausblenden“ ergänzen. Nutzen: Tastatur-Triage am iPad. · S · Mac
79. `ios/App/ProjectList.swift:194` — ⌘C kopiert bei gewähltem Projekt die Domain (oder den Namen). Nutzen: schnelles Teilen am iPad. · S · Mac
80. `ios/App/ProjectList.swift:196` — Rotor nur für fehlgeschlagene; weitere Rotoren EN „Waiting projects“ / DE „Wartende Projekte“ und EN „Pinned projects“ / DE „Angeheftete Projekte“. Nutzen: VoiceOver springt gezielt. · S · Mac
81. `ios/App/ProjectList.swift:196` — Rotor nimmt `store.projects` in Ladereihenfolge und ignoriert Ausgeblendete; Einträge in Anzeige-Reihenfolge (sortiert, gruppiert) und nur sichtbare. Nutzen: Rotor springt nicht kreuz und quer. · S · Mac
82. `ios/App/ProjectList.swift:199` — Unsichtbarer Knopf mit leerem Titel für ⌘F erscheint in der iPad-Kürzelübersicht (⌘ gedrückt halten) als leerer Eintrag; in `ListCommands` mit Titel EN „Search“ / DE „Suchen“ verschieben. Nutzen: korrekte Kürzelübersicht. · S · Mac
83. `ios/App/ProjectList.swift:199` — Escape bei fokussierter Suche: Suche leeren und Fokus zurück auf die Liste. Nutzen: Tastaturfluss am iPad. · S · Mac
84. `ios/App/ProjectList.swift:200` — Nach dem Ziehen zum Aktualisieren kein Feedback, wenn nichts Neues kam; leichte Haptik und VoiceOver-Ansage EN „Updated“ / DE „Aktualisiert“. Nutzen: Bestätigung, dass es geklappt hat. · S · Mac
85. `ios/App/ProjectList.swift:201` — Skeleton liegt als Overlay über dem ersten Abschnitt, in dem schon Kopfzeile („Alles ist aktuell.“) und Summary mit Nullen stehen; den Abschnitt ausblenden, solange `loading && projects.isEmpty`. Nutzen: keine falschen Nullen beim Start. · S · Mac
86. `ios/App/ProjectList.swift:204` — Zwei Teilen-Wege (Toolbar-Knopf und „Liste als Markdown teilen“ im Menü); beide in einem Menü „Teilen“ zusammenfassen. Nutzen: weniger Symbole in der Seitenleiste auf dem iPad. · S · Mac
87. `ios/App/ProjectList.swift:205` — „Stand teilen“ → EN „Share status summary“ / DE „Statusübersicht teilen“. Nutzen: sagt, was geteilt wird. · S · Cloud
88. `ios/App/ProjectList.swift:209` — Sortierung zeigt die Wahl erst nach Öffnen; `Picker` mit `.pickerStyle(.menu)` als Untermenü, dessen Titel die aktuelle Wahl trägt (EN „Sort: By name“ / DE „Sortierung: Nach Name“). Nutzen: Zustand auf einen Blick. · S · Mac
89. `ios/App/ProjectList.swift:209` — Bei Sortierung ≠ Standard nirgends ein Hinweis; kleine Zeile im Abschnitts-Header oder Symbol am Menü (`arrow.up.arrow.down` gefüllt). Nutzen: man wundert sich nicht über die Reihenfolge. · S · Mac
90. `ios/App/ProjectList.swift:212` — „Zeilengröße“ passt nicht zu den Werten „Kompakt/Ausführlich“; EN „Row detail“ / DE „Zeilendetails“. Nutzen: verständliche Einstellung. · S · Cloud
91. `ios/App/ProjectList.swift:215` — „Nur geänderte“ ist doppeldeutig (geändert seit wann?); EN „Hide up-to-date projects“ / DE „Aktuelle Projekte ausblenden“. Nutzen: klare Wirkung. · S · Cloud
92. `ios/App/ProjectList.swift:216` — Bei „Namen ausblenden“ zeigt die Repo-Gruppierung nur Platzhalter („Projekt K7Q“) als Gruppennamen; Untertitel am Schalter EN „Repositories show as stand-ins“ / DE „Repositories erscheinen als Platzhalter“. Nutzen: Erwartung stimmt. · S · Mac
93. `ios/App/ProjectList.swift:218` — „Alle Gruppen zuklappen/aufklappen“ immer beide zeigen; nur den sinnvollen zeigen (wenn alle zu: nur „aufklappen“). Nutzen: kürzeres Menü. · S · Mac
94. `ios/App/ProjectList.swift:219` — „Alle Gruppen zuklappen“ klappt auch Gruppen mit Fehlern zu; Gruppen mit fehlgeschlagenen Projekten offen lassen. Nutzen: Fehler bleiben sichtbar. · S · Mac
95. `ios/App/ProjectList.swift:225` — Markdown-Teilen nimmt immer alle Projekte, nicht den aktuellen Filter; zweiter Eintrag EN „Share visible as Markdown“ / DE „Sichtbare als Markdown teilen“ mit `visible`. Nutzen: nur die 3 fehlgeschlagenen ins Ticket. · S · Mac
96. `ios/App/ProjectList.swift:227` — Mehrfachauswahl auf dem iPad zusätzlich direkt in der Liste (EditMode, `List(selection: Set)`), mit Zwei-Finger-Wisch und ⇧-Klick. Nutzen: Systemgeste statt eigenes Sheet. · L · Mac
97. `ios/App/ProjectList.swift:229` — „Build-Zeit …“ fehlt ohne Vercel-Schlüssel kommentarlos; deaktiviert zeigen mit Untertitel EN „Vercel only“ / DE „Nur Vercel“. Nutzen: Render-Nutzer wissen, warum. · S · Mac
98. `ios/App/ProjectList.swift:232` — Menü-Symbol `ellipsis.circle` hat Label „Mehr“; EN „List options“ / DE „Listenoptionen“. Nutzen: VoiceOver sagt, was dahinter ist. · S · Cloud
99. `ios/App/ProjectList.swift:232` — Menü ist sehr lang (Sortierung, Zeilen, zwei Schalter, Gruppen, Teilen, drei Ansichten); in Abschnitte `Section(L("View","Ansicht"))` und `Section(L("Tools","Werkzeuge"))` teilen. Nutzen: schneller gefunden. · S · Mac
100. `ios/App/ProjectList.swift:236` — Sheets (Auswahl, Heute, Build-Zeit) auf dem iPad als `.presentationSizing(.form)`, auf dem iPhone mit `.presentationDetents([.medium, .large])` für Heute-Karte. Nutzen: Liste bleibt sichtbar, passende Größe. · S · Mac
101. `ios/App/ProjectList.swift:239` — Nach „Anheften“/„Ausblenden“ im Auswahl-Sheet kein Feedback; Toast EN „3 pinned“ / DE „3 angeheftet“ mit Rückgängig. Nutzen: Bestätigung und Fehlerkorrektur. · M · Mac
102. `ios/App/ProjectList.swift:250` — „Seit deinem letzten Besuch“ wird nur beim Wechsel in den Hintergrund geschrieben; nach einem Absturz/Beenden aus dem Umschalter bleibt der alte Zeitpunkt. Zusätzlich beim Schließen des Hinweises (Z. 59) schreiben. Nutzen: Hinweis kommt nicht wieder. · S · Mac
103. `ios/App/ProjectList.swift:255` — `sameAsAbove` ist eine berechnete Eigenschaft und wird in `row()` für jede Zeile neu berechnet (O(n²) bei 200 Projekten); einmal im Body berechnen und übergeben. Nutzen: flüssige Liste. · S · Mac
104. `ios/App/ProjectList.swift:255` — „Gleiche Änderungen wie oben“ wird auf `store.projects` in Ladereihenfolge berechnet, die Liste ist aber sortiert/gruppiert/angeheftet; dadurch steht der Hinweis bei einem Projekt, über dem ein anderes Repo steht. Auf der angezeigten Reihenfolge je Abschnitt berechnen. Nutzen: Hinweis stimmt. · M · Mac
105. `ios/App/ProjectList.swift:322` — `matches` baut für jedes Projekt `ListSearch(query)` neu (Parsing 200× je Durchlauf, mehrfach pro Body); einmal parsen. Nutzen: Tippen in der Suche ohne Ruckeln. · S · Mac
106. `ios/App/ProjectList.swift:326` — Scope „Baut“ zeigt nur `p.building`, nicht Projekte, die diese App gerade anstößt (`store.running[p.key]`, Anbieter meldet noch nichts); beide zählen. Nutzen: gerade gestarteter Deploy ist im Filter. · S · Mac
107. `ios/App/ProjectList.swift:331` — „Nur geänderte“ blendet auch angeheftete aktuelle Projekte aus; angeheftete immer zeigen. Nutzen: Pins bleiben verlässlich oben. · S · Mac
108. `ios/App/ProjectList.swift:257` — ⌘1–4 decken Vercel/Render-Scope nicht ab; ⌘5/⌘6 ergänzen (nur wenn beide Anbieter da). Nutzen: alle Scopes per Tastatur. · S · Mac
109. `ios/App/ProjectList.swift:257` — Nach ⌘2–4 wird der Scope gesetzt, aber die Scope-Leiste ist ohne Suche unsichtbar; VoiceOver-Ansage EN „Filter: Failed, 2 projects“ / DE „Filter: Fehler, 2 Projekte“. Nutzen: Rückmeldung zur Tastenaktion. · S · Mac
110. `ios/App/ProjectList.swift:268` — Zeile ohne `.hoverEffect(.highlight)`/Pointer-Feedback auf dem iPad mit Trackpad; ergänzen. Nutzen: iPad-Zeiger zeigt Ziel. · S · Mac
111. `ios/App/ProjectList.swift:268` — Zeile per Drag & Drop als URL der Domain ziehbar machen (`.draggable`), z. B. in Notizen/Mail im Split View. Nutzen: iPad-Multitasking. · M · Mac
112. `ios/App/ProjectList.swift:270` — Linke Wischaktion: zweite Aktion EN „Hide“ / DE „Ausblenden“ (bis morgen) für wartende Projekte. Nutzen: Triage mit einer Geste. · S · Mac
113. `ios/App/ProjectList.swift:272` — Wisch-Hintergrund `.orange` mit weißem Text hat ca. 2,2:1 Kontrast; dunkleres Orange (`Color.warningText`-Ton) verwenden. Nutzen: lesbar bei Sonnenlicht, WCAG. · S · Mac
114. `ios/App/ProjectList.swift:274` — Deploy-Wischaktion erlaubt Vollwisch (Standard `allowsFullSwipe: true`); `.swipeActions(edge: .trailing, allowsFullSwipe: false)`. Nutzen: kein versehentliches Öffnen der Deploy-Frage beim Scrollen. · S · Mac
115. `ios/App/ProjectList.swift:283` — VoiceOver-Aktionen ohne „Ausblenden …“ und „Live-SHA kopieren“, die das Kontextmenü hat; ergänzen (Ausblenden bis morgen). Nutzen: gleiche Möglichkeiten ohne Kontextmenü-Geste. · S · Mac
116. `ios/App/ProjectList.swift:287` — VoiceOver-Aktion „Im Dashboard öffnen“ fehlt (Kontextmenü hat sie); ergänzen. Nutzen: Parität. · S · Mac
117. `ios/App/ProjectList.swift:293` — DE „Lösen“ ist mehrdeutig (Rätsel lösen?); DE „Nicht mehr anheften“. Nutzen: klare Aktion. · S · Cloud
118. `ios/App/ProjectList.swift:294` — Anheften ohne Rückmeldung; `.sensoryFeedback(.success)` und VoiceOver-Ansage EN „Pinned“ / DE „Angeheftet“ bzw. EN „Unpinned“ / DE „Nicht mehr angeheftet“. Nutzen: Bestätigung, besonders weil die Zeile springt. · S · Mac
119. `ios/App/ProjectList.swift:294` — Zeile springt beim Anheften ohne Animation in den Abschnitt „Angeheftet“; `withAnimation` (Reduce Motion beachten). Nutzen: man verliert sie nicht aus dem Blick. · S · Mac
120. `ios/App/ProjectList.swift:297` — Kontextmenü ohne Gruppen; `Section` für Deployen/Zurückrollen, Öffnen/Kopieren und Anheften/Ausblenden. Nutzen: zerstörende Aktion nicht zwischen harmlosen. · S · Mac
121. `ios/App/ProjectList.swift:298` — Ausgegrautes „Deployen …“ ohne Grund; zweite Zeile im Menüeintrag mit `p.deployBlocked(…)` (z. B. „Ein Build läuft.“). Nutzen: man weiß, warum es nicht geht. · S · Mac
122. `ios/App/ProjectList.swift:301` — Ausgegrautes „Zurückrollen …“ ohne Grund; Untertitel EN „No earlier deploy known“ / DE „Kein früherer Deploy bekannt“ bzw. offline-Grund. Nutzen: dito. · S · Mac
123. `ios/App/ProjectList.swift:303` — Kontextmenü: EN „Copy domain“ / DE „Domain kopieren“ neben „Domain öffnen“. Nutzen: Link in Chat einfügen. · S · Mac
124. `ios/App/ProjectList.swift:303` — Kontextmenü: EN „Pull requests …“ / DE „Pull Requests …“ und EN „Previews …“ / DE „Vorschauen …“ als direkte Einträge (öffnen die Detail-Unterseiten). Nutzen: zwei Tipps weniger. · M · Mac
125. `ios/App/ProjectList.swift:307` — „Ausblenden …“ nur für wartende; für dauerhaft fehlgeschlagene Projekte (z. B. alter Test-Branch) ebenso anbieten. Nutzen: Liste ruhig halten. · M · Mac
126. `ios/App/ProjectList.swift:310` — Nach „Ausblenden“ verschwindet die Zeile ohne Hinweis; Toast EN „Hidden until tomorrow · Undo“ / DE „Bis morgen ausgeblendet · Rückgängig“. Nutzen: Fehlgriff korrigierbar. · M · Mac
127. `ios/App/ProjectList.swift:315` — „Live-SHA kopieren“ ohne Rückmeldung; Haptik und VoiceOver-Ansage EN „Copied“ / DE „Kopiert“. Nutzen: Bestätigung. · S · Mac
128. `ios/App/ProjectList.swift:315` — Kopierte SHA bei „Namen ausblenden“ mit `UIPasteboard.general.setItems(…, options: [.localOnly: true])` kopieren, damit sie nicht über die universelle Zwischenablage auf den Mac wandert. Nutzen: Vorführmodus dicht. · S · Mac
129. `ios/App/ProjectList.swift:315` — Zusätzlich EN „Copy short SHA“ / DE „Kurze SHA kopieren“ (7 Zeichen) für Chat. Nutzen: üblicher Gebrauch. · S · Mac
130. `ios/App/ProjectList.swift:318` — Dashboard-Eintrag: Symbol `arrow.up.forward.app` + langer Text; kürzer EN „Open in Vercel“ / DE „In Vercel öffnen“ (bzw. Render). Nutzen: passt in schmale Menüs auf dem iPhone mini. · S · Cloud
131. `ios/App/ProjectList.swift:48` — Auf dem iPad (reguläre Breite) setzt die Liste beim Start keine Auswahl, die Detailspalte bleibt leer: erstes fehlgeschlagenes, sonst erstes wartendes Projekt vorauswählen (nicht auf dem iPhone und nicht in Slide Over). Nutzen: kein leerer rechter Bereich. · M · Mac
132. `ios/App/ProjectList.swift:124` — Bei „Namen ausblenden“ heißt der Repo-Gruppenkopf über `NameMask.alias(g.repo)` „Projekt K7Q“ — ein Repository mit dem Wort „Projekt“; eigenen Platzhalter EN „Repository K7Q“ / DE „Repository K7Q“ verwenden. Nutzen: Gruppenkopf und Projektzeile nicht verwechselbar. · S · Mac
133. `ios/App/ProjectList.swift:113` — Abschnitt „Angeheftet“ auch bei `byRepo` getrennt oben, die angehefteten fehlen dann in ihrer Repo-Gruppe ganz; in der Gruppe als graue Verweiszeile EN „\(name) (pinned above)“ / DE „\(name) (oben angeheftet)“. Nutzen: Gruppe zeigt vollständige Projektzahl. · M · Mac
134. `ios/App/ProjectList.swift:63` — Kopfzeile ist `.subheadline.semibold`, aber die erste Überschrift des Bildschirms; als `.headline` und auf dem iPad als großer Navigationstitel-Untertitel (`.navigationSubtitle`, iPadOS 18+). Nutzen: klarere Hierarchie. · S · Mac
135. `ios/App/ProjectList.swift:47` — Liste hat keinen `navigationTitle` in dieser Datei; auf dem iPad mit Stage Manager / Fenstertitel EN „Deploy Center – 3 waiting“ / DE „Deploy Center – 3 warten“ setzen. Nutzen: Fensterumschalter zeigt den Stand. · S · Mac
136. `ios/App/ProjectList.swift:47` — Im iPhone-Querformat `.listStyle(.insetGrouped)` verschwendet seitlich Platz neben der Notch; `.listStyle(.plain)` bei kompakter Höhe. Nutzen: mehr Text pro Zeile im Querformat. · S · Mac
137. `ios/App/ProjectList.swift:200` — `refreshable` startet auch im Demo-Modus `refreshByHand`; im Demo kurz Ansage EN „Demo data does not reload.“ / DE „Demodaten laden nicht neu.“. Nutzen: keine Verwirrung beim Ausprobieren. · S · Mac
138. `ios/App/ProjectList.swift:201` — Beim Neuladen mit vorhandenen Projekten fehlt jede Anzeige außer dem Pull-Spinner (z. B. nach ⌘R); kleine `ProgressView` in der Fußzeile neben „Stand“, solange `store.loading`. Nutzen: ⌘R hat sichtbare Wirkung. · S · Mac

### SkeletonRows (ios/App/ProjectList.swift)

139. `ios/App/ProjectList.swift:341` — Feste 6 Platzhalterzeilen: auf dem iPad hoch bleibt die untere Hälfte leer, im iPhone-Querformat werden sie abgeschnitten; Anzahl aus der verfügbaren Höhe (GeometryReader / `containerRelativeFrame`). Nutzen: ruhiger Ladebildschirm in allen Größen. · S · Mac
140. `ios/App/ProjectList.swift:343` — Platzhalter zeigt nur einen Kreis, die echte Zeile im Modus „Ausführlich“ zwei (Status + Avatar); Skeleton an `RowDensity` anpassen. Nutzen: kein Springen des Layouts beim Laden. · S · Mac
141. `ios/App/ProjectList.swift:343` — Symbol nicht mit `@ScaledMetric iconWidth` wie in `Row` gerahmt; gleiche Breite verwenden. Nutzen: Text beginnt an derselben Stelle wie später. · S · Mac
142. `ios/App/ProjectList.swift:346` — Bei „Ausführlich“ fehlt die dritte Zeile (Domain-Chip) im Platzhalter. Nutzen: gleiche Zeilenhöhe wie die echte Liste. · S · Mac
143. `ios/App/ProjectList.swift:351` — Platzhalter ohne Lade-Bewegung; leichtes Pulsieren der Deckkraft, bei `accessibilityReduceMotion` statisch. Nutzen: sieht nicht eingefroren aus. · S · Mac
144. `ios/App/ProjectList.swift:353` — Overlay mit `padding(.top, 24)` überdeckt den ersten Abschnitt (Kopfzeile, Summary); Skeleton als Inhalt der Liste statt Overlay oder unter dem Abschnitt beginnen. Nutzen: nichts liegt übereinander. · S · Mac
145. `ios/App/ProjectList.swift:354` — Overlay ohne Hintergrund: Liste darunter (Abschnittshintergründe) scheint durch; `.background(Color(.systemGroupedBackground))`. Nutzen: sauberes Bild in hell und dunkel. · S · Mac
146. `ios/App/ProjectList.swift:356` — Label „Projekte werden geladen“ wird nicht angesagt, wenn der Fokus woanders steht; beim Erscheinen `AccessibilityNotification.Announcement` senden und beim Fertigwerden EN „\(n) projects loaded“ / DE „\(n) Projekte geladen“. Nutzen: VoiceOver-Nutzer wissen, wann es fertig ist. · S · Mac
147. `ios/App/ProjectList.swift:355` — Skeleton ignoriert Tippen, blockiert aber nicht Pull-to-Refresh; bei hängendem Laden nach 10 s Zusatzzeile EN „Still loading – the connection seems slow.“ / DE „Lädt noch – die Verbindung scheint langsam.“. Nutzen: Rückmeldung statt endlosem Grau. · M · Mac
148. `ios/App/ProjectList.swift:355` — Nach 30 s ohne Ergebnis Knopf EN „Open settings“ / DE „Einstellungen öffnen“ unter dem Skeleton (falscher Schlüssel hängt oft). Nutzen: Ausweg aus dem Laden. · S · Mac
149. `ios/App/ProjectList.swift:345` — Bei AX5 werden die Platzhaltertexte zweizeilig und ergeben unterschiedlich hohe graue Balken; `lineLimit(1)` setzen. Nutzen: gleichmäßiger Platzhalter. · S · Mac
150. `ios/App/ProjectList.swift:351` — `.redacted(.placeholder)` ist im Dunkelmodus auf `systemGroupedBackground` sehr schwach (~1,3:1); `.foregroundStyle(.quaternary)` explizit setzen oder Deckkraft erhöhen. Nutzen: Platzhalter sichtbar im Dunkeln. · S · Mac

### EmptyState (ios/App/ProjectList.swift)

151. `ios/App/ProjectList.swift:371` — DE „Konnte deine Projekte nicht lesen“ ohne Subjekt; DE „Deine Projekte konnten nicht gelesen werden“. Nutzen: korrektes Deutsch. · S · Cloud
152. `ios/App/ProjectList.swift:378` — Erklärung nennt nur den Vercel-Team-Fall; für Render ergänzen: EN „… For Render, check that the key belongs to the right workspace.“ / DE „… Bei Render prüfe, ob der Schlüssel zum richtigen Workspace gehört.“. Nutzen: Render-Nutzer finden die Ursache. · S · Cloud
153. `ios/App/ProjectList.swift:378` — EN „team id“ → „team ID“. Nutzen: korrekte Schreibung. · S · Cloud
154. `ios/App/ProjectList.swift:381` — Mehrere Fehler mit `\n` in einer zentrierten Beschreibung sind schwer lesbar; als linksbündige Liste mit Anbietername davor und `.textSelection(.enabled)`. Nutzen: lesbar und kopierbar. · S · Mac
155. `ios/App/ProjectList.swift:381` — Fehlertexte aus `store.errors` können lang sein (HTTP-Body); auf 3 Zeilen begrenzen mit „Mehr“ (DisclosureGroup). Nutzen: Knöpfe bleiben ohne Scrollen sichtbar. · S · Mac
156. `ios/App/ProjectList.swift:384` — „Erneut versuchen“ ruft `store.reload()` statt `refreshByHand()`; offline gibt es dadurch keine Ansage. `refreshByHand()` verwenden. Nutzen: gleiche Rückmeldung wie beim Ziehen. · S · Mac
157. `ios/App/ProjectList.swift:384` — „Erneut versuchen“ ohne Ladeanzeige und doppelt antippbar; während `store.loading` deaktivieren und `ProgressView` im Knopf. Nutzen: kein Mehrfachladen. · S · Mac
158. `ios/App/ProjectList.swift:384` — Offline ist „Erneut versuchen“ nutzlos (lädt automatisch bei Verbindung); offline deaktivieren und Untertitel EN „Loads automatically when you are online.“ / DE „Lädt automatisch, sobald du online bist.“. Nutzen: ehrlicher Zustand. · S · Mac
159. `ios/App/ProjectList.swift:385` — „Einstellungen“ öffnet die allgemeine Seite; bei „keine Projekte“ direkt zum Vercel-Abschnitt mit Team-ID-Feld springen. Nutzen: ein Schritt zum Fix. · M · Mac
160. `ios/App/ProjectList.swift:383` — Dritte Aktion EN „Try with demo data“ / DE „Mit Demodaten ausprobieren“. Nutzen: App erkunden, obwohl das Konto leer ist. · S · Mac
161. `ios/App/ProjectList.swift:365` — ContentUnavailableView ist bei AX5 mit langem Fehlertext nicht scrollbar, Knöpfe rutschen aus dem Bild; in ScrollView legen. Nutzen: Knöpfe erreichbar bei großer Schrift. · S · Mac
162. `ios/App/ProjectList.swift:365` — Beim Erscheinen des leeren Zustands VoiceOver-Fokus auf den Titel setzen (`@AccessibilityFocusState`). Nutzen: VoiceOver startet nicht irgendwo in der Toolbar. · S · Mac
163. `ios/App/ProjectList.swift:374` — Offline-Zustand ohne Zeitpunkt des letzten Versuchs; Zeile EN „Last tried \(relative)“ / DE „Zuletzt versucht \(relative)“. Nutzen: man sieht, dass die App es versucht. · S · Mac
164. `ios/App/ProjectList.swift:369` — „Keine Projekte gefunden“ nennt nicht, welche Konten geprüft wurden; Zeile EN „Checked: Vercel (team acme-labs), Render“ / DE „Geprüft: Vercel (Team acme-labs), Render“ (Namen beachten NameMask). Nutzen: falsches Team sofort erkennbar. · M · Mac
165. `ios/App/ProjectList.swift:371` — Bei Fehlern mit „401/403“ ist die Hauptursache ein Schlüssel; dann Hauptknopf EN „Check keys“ / DE „Schlüssel prüfen“ statt „Erneut versuchen“. Nutzen: richtige erste Aktion. · S · Mac
166. `ios/App/ProjectList.swift:366` — Gemischter Fall: offline **und** Fehler vorhanden zeigt nur „Du bist offline“; Fehler darunter trotzdem nennen. Nutzen: kein Informationsverlust. · S · Mac
167. `ios/App/ProjectList.swift:361` — Auf dem iPad steht EmptyState nur in der schmalen Seitenleiste, die Detailspalte zeigt den Standard-Platzhalter; denselben Inhalt in der Detailspalte zeigen. Nutzen: Hinweis dort, wo Platz ist. · M · Mac
168. `ios/App/ProjectList.swift:367` — Symbol `wifi.slash` und `exclamationmark.triangle` ohne Farbe; Fehler-Symbol in `Color.warningText`. Nutzen: Zustand auf einen Blick. · S · Mac
169. `ios/App/ProjectList.swift:375` — DE „Deploy Center braucht eine Verbindung, um deine Projekte zu lesen.“ → DE „Deploy Center braucht Internet, um deine Projekte zu lesen.“ (kürzer, klarer). Nutzen: kürzer bei AX5. · S · Cloud

### Summary (ios/App/ProjectRow.swift)

170. `ios/App/ProjectRow.swift:18` — Die PR-Zahl filtert auf „Wartend“, wird aber nie markiert (`marked: false`), während „Projekte“ markiert wird; beide markieren oder der PR-Zahl einen eigenen Filter „mit PR“ geben. Nutzen: Rückmeldung passt zum getippten Element. · S · Mac
171. `ios/App/ProjectRow.swift:18` — Tipp auf die PR-Zahl könnte direkt die Projekte mit wartenden PRs zeigen (`pendingPRs > 0`), statt dasselbe wie „Projekte“; neuer Scope bzw. Suchbegriff `is:pr` (siehe ListQuery). Nutzen: zwei Zahlen, zwei Wirkungen. · M · Mac
172. `ios/App/ProjectRow.swift:20` — Label „Projekte“ unter der Zahl sagt nicht „wartend“ (nur VoiceOver hört es); EN „projects waiting“ / DE „Projekte warten“ (Singular EN „project waiting“ / DE „Projekt wartet“). Nutzen: Sehende verstehen die Zahl ebenso. · S · Cloud
173. `ios/App/ProjectRow.swift:24` — Zahlen mit Wert 0 sind trotzdem Knöpfe, die auf eine leere Liste filtern; bei 0 deaktivieren und Zahl in `.secondary`. Nutzen: kein leerer Filter durch Fehltipp. · S · Mac
174. `ios/App/ProjectRow.swift:25` — Fehlerzahl in `.red` hat auf Weiß 4,0:1; `Color.errorText` (Contrast.swift, geprüft 4,5:1) verwenden. Nutzen: Kontrast erfüllt. · S · Mac
175. `ios/App/ProjectRow.swift:24` — „Baut“ in `.blue` statt der geprüften Aktiv-Farbe aus Contrast.swift (`active`); angleichen. Nutzen: Kontrast in hell und dunkel. · S · Mac
176. `ios/App/ProjectRow.swift:18` — PR-Zahl in `.accentColor`: im Dunkelmodus mit eigener Akzentfarbe nicht geprüft; feste Kontrastfarbe aus Contrast.swift. Nutzen: lesbar in jedem Modus. · S · Mac
177. `ios/App/ProjectRow.swift:25` — Bei Fehlern > 0 rote Zahl zusätzlich mit Symbol `xmark.octagon.fill` neben der Zahl, damit es nicht nur Farbe ist. Nutzen: für Farbenblinde erkennbar. · S · Mac
178. `ios/App/ProjectRow.swift:31` — In der AX-Spalte stehen vier zentrierte Blöcke (Zahl über Wort) übereinander und belegen fast den ganzen Bildschirm; im Spaltenmodus Zahl und Wort nebeneinander in einer Zeile (`HStack`, linksbündig). Nutzen: halbe Höhe bei AX5. · S · Mac
179. `ios/App/ProjectRow.swift:33` — Reihenfolge in Raster/Reihe: PRs, Projekte, Baut, Fehler; Fehler als wichtigste zuerst (links oben). Nutzen: Auge landet auf dem Dringenden. · S · Mac
180. `ios/App/ProjectRow.swift:35` — Reihe mit `spacing: 0` ohne Trenner; feine `Divider()` zwischen den Zahlen. Nutzen: Zahlen klar zugeordnet. · S · Mac
181. `ios/App/ProjectRow.swift:38` — Summary-Block ohne VoiceOver-Containerlabel; `.accessibilityElement(children: .contain).accessibilityLabel(L("Summary", "Übersicht"))`. Nutzen: Block überspringbar. · S · Mac
182. `ios/App/ProjectRow.swift:43` — Tipp auf eine Zahl ohne Haptik; `.sensoryFeedback(.selection, trigger: active)`. Nutzen: Filterwechsel spürbar. · S · Mac
183. `ios/App/ProjectRow.swift:45` — Markierte Zahl nur durch `.quaternary`-Hintergrund erkennbar, im Dunkelmodus kaum sichtbar; zusätzlich Unterstrich oder Rahmen in Akzentfarbe. Nutzen: aktiver Filter erkennbar. · S · Mac
184. `ios/App/ProjectRow.swift:44` — `padding(.vertical, 2)` ergibt bei kleinen Textgrößen (xSmall) Tap-Ziele unter 44 pt; `.frame(minHeight: 44)`. Nutzen: zuverlässig treffbar. · S · Mac
185. `ios/App/ProjectRow.swift:51` — Hint „Filtert die Liste“ → EN „Shows only these projects“ / DE „Zeigt nur diese Projekte“. Nutzen: sagt das Ergebnis. · S · Cloud
186. `ios/App/ProjectRow.swift:51` — Hint „Zeigt alle Projekte“ (markiert) → EN „Removes the filter“ / DE „Hebt den Filter auf“. Nutzen: klarer, was der zweite Tipp tut. · S · Cloud
187. `ios/App/ProjectRow.swift:16` — Zahlen zählen auch ausgeblendete (Snooze) Projekte; Tipp auf „3 Projekte“ zeigt dann nur 1. Ausgeblendete herausrechnen oder Zusatz EN „(2 hidden)“ / DE „(2 ausgeblendet)“. Nutzen: Zahl und Liste stimmen. · S · Mac
188. `ios/App/ProjectRow.swift:16` — Summary zeigt keine Zahl für „aktuell“; bei 0 Wartenden ist die Zeile aus Nullen nichtssagend — dann statt Zahlen eine Zeile EN „All \(n) projects up to date“ / DE „Alle \(n) Projekte aktuell“ mit Häkchen. Nutzen: positive Rückmeldung statt 0 0 0 0. · M · Mac
189. `ios/App/ProjectRow.swift:28` — Auf dem iPad in der Seitenleiste ist die Breite schmal (≈ 320 pt) bei großer Schrift; Layout nach verfügbarer Breite statt nur nach Dynamic Type wählen (`ViewThatFits`). Nutzen: keine gequetschten Wörter in Split View. · M · Mac
190. `ios/App/ProjectRow.swift:28` — In Slide Over (≈ 320 pt) mit DE-Text „PRs warten“, „Projekte“, „bauen“, „Fehler“ in einer Reihe wird skaliert (minimumScaleFactor); `ViewThatFits` mit Raster als Rückfall. Nutzen: kein Mini-Text. · S · Mac
191. `ios/App/ProjectRow.swift:21` — VoiceOver-Label „3 Projekte warten“ und „3 PRs warten“ sind zwei Knöpfe mit gleicher Wirkung; den PR-Knopf als Wert an den Projekt-Knopf hängen (`accessibilityValue`), wenn beide dasselbe filtern. Nutzen: ein Element weniger. · S · Mac
192. `ios/App/ProjectRow.swift:24` — VoiceOver liest bei 0 „0 bauen“ / „0 Fehler“; bei 0 EN „none building“ / DE „keins baut“ und EN „no failures“ / DE „keine Fehler“ als `said`-Text. Nutzen: natürlich gesprochen. · S · Mac
193. `ios/App/ProjectRow.swift:16` — Langes Drücken auf eine Zahl: Kontextmenü mit EN „Share these projects“ / DE „Diese Projekte teilen“ (Markdown der gefilterten). Nutzen: schneller Bericht. · M · Mac
194. `ios/App/ProjectRow.swift:26` — Zahlenwechsel springt; `.contentTransition(.numericText())` mit Animation, bei Reduce Motion aus. Nutzen: Änderung nach Reload bemerkbar. · S · Mac

### Stat (ios/App/ProjectRow.swift)

195. `ios/App/ProjectRow.swift:59` — Große Zahlen (über 999, z. B. 1.204 Commits) nicht formatiert; `value.formatted()` mit appLocale (Tausenderpunkt im Deutschen). Nutzen: lesbar. · S · Mac
196. `ios/App/ProjectRow.swift:59` — Zahl ab 10.000 sprengt die Reihe; kompakt formatieren („12 Tsd.“ / „12K“) über `.notation(.compactName)`. Nutzen: Layout hält. · S · Mac
197. `ios/App/ProjectRow.swift:60` — Wort in `.caption2` + `.secondary` auf `.quaternary`-Markierung hat im Dunkelmodus < 4,5:1; bei markiert `.primary`. Nutzen: Kontrast. · S · Mac
198. `ios/App/ProjectRow.swift:61` — `minimumScaleFactor(0.85)` bei `lineLimit(2)` zusammen lässt DE „Projekte“ unschön trennen; `allowsTightening(true)` ergänzen. Nutzen: weniger Silbenbruch. · S · Mac
199. `ios/App/ProjectRow.swift:63` — `maxWidth: .infinity` zentriert die Stat auch im Spaltenmodus (AX), während die VStack linksbündig ist; im Spaltenmodus `alignment: .leading`. Nutzen: saubere Kante bei großer Schrift. · S · Mac
200. `ios/App/ProjectRow.swift:58` — Stat ist öffentlich und wiederverwendbar, hat aber keine eigene Accessibility; `.accessibilityElement(children: .combine)` als Standard, damit sie auch außerhalb von Summary sinnvoll liest. Nutzen: robust bei Wiederverwendung. · S · Mac
201. `ios/App/ProjectRow.swift:59` — Zahl nutzt `.title2.bold` ohne Begrenzung bei AX5 (≈ 60 pt); `.dynamicTypeSize(...DynamicTypeSize.accessibility3)` für die Zahl, das Wort darf weiter wachsen. Nutzen: Zahlen sprengen nicht die Zeile. · S · Mac

### PhoneProject-Texte und Symbole (ios/App/ProjectRow.swift)

202. `ios/App/ProjectRow.swift:69` — Pausiertes Projekt bekommt das grüne Häkchen (`paused` fehlt in `icon`); `pause.circle` und `.secondary`. Nutzen: Symbol passt zum Text „pausiert“. · S · Mac
203. `ios/App/ProjectRow.swift:69` — „Noch nie deployt“ bekommt ebenfalls das grüne Häkchen; `circle.dashed` in Akzentfarbe. Nutzen: Zustand stimmt mit Abschnitt „Wartet“ überein. · S · Mac
204. `ios/App/ProjectRow.swift:69` — Abgebrochener letzter Build (`canceled`) zeigt das grüne Häkchen ohne Hinweis; Symbol `checkmark.circle` (ungefüllt). Nutzen: feiner Unterschied sichtbar. · S · Mac
205. `ios/App/ProjectRow.swift:72` — `.green` (≈ 2,2:1) und `.orange` (≈ 2,0:1) für Symbole unter 3:1 auf Weiß; `Color.successText`/`Color.warningText` aus Contrast.swift. Nutzen: Nicht-Text-Kontrast nach WCAG 1.4.11. · S · Mac
206. `ios/App/ProjectRow.swift:77` — Text „Verlauf neu geschrieben · Anzahl unbekannt“ erklärt die Ursache nicht; EN „history rewritten (force push) · count unknown“ / DE „Verlauf neu geschrieben (Force-Push) · Anzahl unbekannt“. Nutzen: Entwickler erkennen den Grund. · S · Cloud
207. `ios/App/ProjectRow.swift:85` — Gleiches für den Fall ohne wartende Änderung: EN „history rewritten (force push)“ / DE „Verlauf neu geschrieben (Force-Push)“. Nutzen: einheitlich. · S · Cloud
208. `ios/App/ProjectRow.swift:86` — EN „on \(h): not checked“ → EN „on \(h) · not checked here“ / DE „auf \(h) · hier nicht geprüft“. Nutzen: sagt, dass nur diese App nicht prüft. · S · Cloud
209. `ios/App/ProjectRow.swift:88` — „hier nicht deploybar (keine Git-Quelle)“ wird in der kompakten Zeile (`lineLimit(1)`) abgeschnitten; kürzer EN „no Git source · can't deploy here“ / DE „keine Git-Quelle · hier nicht deploybar“ (Wichtiges zuerst). Nutzen: Grund bleibt sichtbar. · S · Cloud
210. `ios/App/ProjectRow.swift:80` — EN „waiting, count unknown“ / DE „wartet, Anzahl unbekannt“ mit Komma, sonst überall „·“; auf „·“ vereinheitlichen: EN „waiting · count unknown“ / DE „wartet · Anzahl unbekannt“. Nutzen: einheitliche Zeilen. · S · Cloud
211. `ios/App/ProjectRow.swift:87` — EN „state unknown“ / DE „Stand unbekannt“ sagt nicht, was zu tun ist; EN „state unknown · pull to retry“ / DE „Stand unbekannt · zum Neuladen ziehen“. Nutzen: nächster Schritt. · S · Cloud
212. `ios/App/ProjectRow.swift:75` — Bei fehlgeschlagenen Projekten ohne `latestState` steht nur „fehlgeschlagen“; Zeit ist in `age`, aber die Ursache (FailureHint) fehlt; erste Wörter der Ursache in der ausführlichen Zeile ergänzen. Nutzen: Triage ohne Öffnen. · M · Mac
213. `ios/App/ProjectRow.swift:96` — `headMsg` kommt mit allen Zeilen in die Deploy-Frage; nur die erste Zeile, auf 80 Zeichen gekürzt mit „…“. Nutzen: Dialog bleibt lesbar. · S · Mac
214. `ios/App/ProjectRow.swift:102` — Fallback „dem Branch“ ergibt DE „Der neueste Commit von dem Branch“; EN „its branch“ / DE „seinem Branch“ ergibt „Der neueste Commit von seinem Branch“ — besser L("the connected branch", "dem verbundenen Branch"). Nutzen: verständlicher Satz. · S · Cloud
215. `ios/App/ProjectRow.swift:104` — „Das kann Build-Minuten kosten.“ steht vor den Warnungen; Warnungen (⚠️-Zeilen, Notiz) an den Anfang der Nachricht stellen. Nutzen: das Wichtigste wird zuerst gelesen, auch wenn der Dialog abschneidet. · S · Mac
216. `ios/App/ProjectRow.swift:104` — Bei Render heißt es „Pipeline-Minuten“; Text je Anbieter: EN „This can use pipeline minutes.“ / DE „Das kann Pipeline-Minuten verbrauchen.“. Nutzen: Begriff des Anbieters. · S · Mac
217. `ios/App/ProjectRow.swift:105` — „Letzter Deploy vor 3 Tagen“ ohne Ergebnis; EN „Last deploy 3 days ago (failed).“ / DE „Letzter Deploy vor 3 Tagen (fehlgeschlagen).“, wenn er fehlschlug. Nutzen: Warnung vor Wiederholung. · S · Mac
218. `ios/App/ProjectRow.swift:94` — `deploySummary` ist reine Logik, liegt aber in einer SwiftUI-Datei und ist daher nicht in `ios/test.sh`; nach ListTools.swift verschieben (Abhängigkeiten DeployPlan, RiskHint, HistoryInsight prüfen) und testen. Nutzen: Text der wichtigsten Frage ist getestet. · M · Mac
219. `ios/App/ProjectRow.swift:73` — `stateText` ebenfalls nach Project.swift/ListTools.swift verschieben (nur Strings), damit ListMarkdown und Spoken dieselben Wörter nutzen können. Nutzen: ein Wortlaut überall, testbar. · M · Mac

### Row (ios/App/ProjectRow.swift)

220. `ios/App/ProjectRow.swift:137` — Projektname ohne `lineLimit`; lange Namen („shop-web-preview-eu-central-2“) brechen dreizeilig um. `AdaptiveLayout.titleLines` (existiert, hier ungenutzt) verwenden. Nutzen: einheitliche Zeilenhöhe, bei AX trotzdem vollständig. · S · Mac
221. `ios/App/ProjectRow.swift:137` — Bei Kürzung `truncationMode(.middle)`, damit Suffixe wie „-eu-2“ / „-staging“ sichtbar bleiben. Nutzen: ähnliche Namen unterscheidbar. · S · Mac
222. `ios/App/ProjectRow.swift:139` — Bei fehlgeschlagenen Projekten ist die Zustandszeile grau wie alle; den Zustandsteil in `Color.errorText`. Nutzen: Fehler auch ohne Symbolfarbe erkennbar. · S · Mac
223. `ios/App/ProjectRow.swift:144` — Domain-Chip in `.tertiary` hat ≈ 2,5:1 Kontrast; `.secondary`. Nutzen: lesbar. · S · Mac
224. `ios/App/ProjectRow.swift:144` — Domain wird hinten abgeschnitten („shop-web.example-sto…“); `truncationMode(.middle)`. Nutzen: Top-Level-Domain bleibt sichtbar. · S · Mac
225. `ios/App/ProjectRow.swift:144` — Symbol `link` wird von VoiceOver als „Link“ gelesen und suggeriert Antippbarkeit; Symbol `accessibilityHidden` oder Label mit EN „Domain“ / DE „Domain“. Nutzen: kein falsches Versprechen. · S · Mac
226. `ios/App/ProjectRow.swift:147` — „Gleiche Änderungen wie oben“ in `.tertiary` (zu schwach); `.secondary` und Symbol `equal.circle`. Nutzen: lesbar. · S · Mac
227. `ios/App/ProjectRow.swift:147` — „wie oben“ ist bei Sortierung/Gruppierung oft falsch; den Namen nennen: EN „Same changes as \(name)“ / DE „Gleiche Änderungen wie \(name)“ (Logik siehe SameChanges). Nutzen: eindeutig. · S · Mac
228. `ios/App/ProjectRow.swift:131` — Avatar wird bei AX-Größen weiter gezeigt und frisst Breite; ab `accessibility1` ausblenden. Nutzen: mehr Platz für Namen bei großer Schrift. · S · Mac
229. `ios/App/ProjectRow.swift:134` — Avatarfarben sind dunkel und verschwinden im Dunkelmodus auf schwarzem Grund (Kreis kaum sichtbar); dünner Rand `strokeBorder(.white.opacity(0.2))` im Dunkelmodus. Nutzen: Avatar erkennbar. · S · Mac
230. `ios/App/ProjectRow.swift:132` — Avatar-Buchstabe (`.caption`) und Kreis (`iconWidth`, relativ zu `.title3`) skalieren unterschiedlich; `minimumScaleFactor(0.5)` und `lineLimit(1)` setzen, damit breite Buchstaben („W“, „M“) bei keiner Größe aus dem Kreis ragen. Nutzen: Buchstabe nie abgeschnitten. · S · Mac
231. `ios/App/ProjectRow.swift:151` — Angeheftete Projekte zeigen in der Zeile kein Zeichen; kleines `pin.fill` neben dem Namen und für VoiceOver EN „pinned“ / DE „angeheftet“. Nutzen: auch in Suchergebnissen erkennbar. · S · Mac
232. `ios/App/ProjectRow.swift:157` — Wartezeit über 7 Tage (`PendingAge.stale`) nur über Suche sichtbar; Altersteil dann in `Color.warningText`. Nutzen: vergessene Änderungen fallen auf. · S · Mac
233. `ios/App/ProjectRow.swift:157` — DE „ältester vor 3 Tagen“ ist grammatisch holprig; EN „oldest change \(rel)“ / DE „älteste Änderung \(rel)“. Nutzen: verständlicher. · S · Cloud
234. `ios/App/ProjectRow.swift:162` — „Git verbunden“ (Vercel) und „Auto-Deploy“ (Render) meinen dasselbe; einheitlich EN „builds on push“ / DE „baut bei Push“. Nutzen: ein Begriff. · S · Cloud
235. `ios/App/ProjectRow.swift:162` — Zustandszeile wird bei AX5 vier- bis fünfzeilig („3 PRs · 12 Commits warten · ältester vor 3 Tagen · Vercel · Git verbunden“); Anbieter und Auto-Deploy als kleine Symbole (`bolt.fill`) statt Text bei großer Schrift. Nutzen: kompaktere Zeile. · M · Mac
236. `ios/App/ProjectRow.swift:126` — Laufender Build zeigt nur einen Spinner ohne Dauer; daneben vergangene Zeit „1:23“ per `TimelineView(.periodic(by: 1))` (bei Reduce Motion alle 10 s). Nutzen: man sieht, ob es hängt. · M · Mac
237. `ios/App/ProjectRow.swift:127` — `accessibilityValue` des Spinners ist `latestAt` des letzten Deploys (vor dem Start), also veraltet; Startzeit des laufenden Vorgangs verwenden oder weglassen. Nutzen: VoiceOver sagt keine falsche Zeit. · S · Mac
238. `ios/App/ProjectRow.swift:141` — Im Modus „Kompakt“ wird der Zustandstext mit `lineLimit(1)` abgeschnitten; auf dem iPad `.help(p.stateText)` als Zeiger-Tooltip ergänzen. Nutzen: abgeschnittener Text per Zeiger lesbar. · S · Mac
239. `ios/App/ProjectRow.swift:151` — Kombinierte Zeile liest bei Ausblend-Status nichts; `accessibilityValue` mit EN „hidden until 18:00“ / DE „ausgeblendet bis 18:00“, wenn angezeigt. Nutzen: VoiceOver weiß, warum es sonst fehlt. · S · Mac
240. `ios/App/ProjectRow.swift:151` — Kombinierte Zeile ohne Hint; `.accessibilityHint(L("Opens the project", "Öffnet das Projekt"))` ergänzen. Nutzen: klar, was Doppeltippen tut. · S · Mac
241. `ios/App/ProjectRow.swift:124` — HStack ohne `alignment: .firstTextBaseline`/`.top`; bei mehrzeiligem Text steht das Symbol vertikal mittig statt auf Höhe des Namens. Nutzen: ruhiges Layout. · S · Mac
242. `ios/App/ProjectRow.swift:138` — Im Modus „Kompakt“ zeigen fehlgeschlagene/bauende Zeilen trotzdem die lange Zeile; dort `lineLimit(2)`. Nutzen: Kompakt bleibt kompakt. · S · Mac
243. `ios/App/ProjectRow.swift:141` — Kompakt: Zustand ohne Anbieter; bei gemischten Konten kleines Anbieterkürzel „V“/„R“ oder Symbol rechts. Nutzen: Anbieter erkennbar ohne „Ausführlich“. · S · Mac
244. `ios/App/ProjectRow.swift:123` — Rechte Seite der Zeile leer; auf dem iPad (reguläre Breite) Alter/Zeit rechtsbündig als eigene Spalte (`timeBesideName` aus AdaptiveLayout). Nutzen: Tabellenartiger Überblick auf großem Bildschirm. · M · Mac
245. `ios/App/ProjectRow.swift:115` — `same` wird in SelectProjectsView nicht übergeben (immer false); dort ebenso berechnen oder ausdrücklich weglassen. Nutzen: gleiche Zeile in beiden Ansichten. · S · Mac
246. `ios/App/ProjectRow.swift:116` — `@AppStorage(density)` in jeder Zeile: 200 Beobachter; Dichte von der Liste als Parameter übergeben. Nutzen: weniger Neuberechnungen. · S · Mac
247. `ios/App/Contrast.swift:12` — Die acht Avatarfarben aus `Row.palette` (ProjectRow.swift:119) als `RGB`-Werte in Contrast.swift anlegen und in `ios/Tests` prüfen, dass weiße Schrift auf jeder ≥ 4,5:1 hat (der Kommentar behauptet es nur). Nutzen: Behauptung getestet; Row nutzt die Werte danach. · S · Cloud

### NoteSection (ios/App/ListExtras.swift)

248. `ios/App/ListExtras.swift:16` — Mehrzeiliges Feld wächst ohne Grenze; `.lineLimit(2...8)`. Nutzen: Detailansicht bleibt bedienbar bei langen Notizen. · S · Mac
249. `ios/App/ListExtras.swift:17` — `onChange` schreibt bei jedem Tastendruck in UserDefaults; beim Verlassen des Fokus bzw. entprellt (0,5 s) speichern. Nutzen: weniger Schreibzugriffe, flüssiges Tippen. · S · Mac
250. `ios/App/ListExtras.swift:16` — Notiz wird bei 300 Zeichen still abgeschnitten (ProjectNotes.set); Zähler EN „\(n)/300“ / DE „\(n)/300“ ab 250 Zeichen im Footer. Nutzen: kein Verlust ohne Warnung. · S · Mac
251. `ios/App/ListExtras.swift:16` — Feld ohne VoiceOver-Label: der Platzhalter verschwindet nach Eingabe, VoiceOver liest dann nur den Inhalt; `.accessibilityLabel(L("Note", "Notiz"))`. Nutzen: Feld bleibt benannt. · S · Mac
252. `ios/App/ListExtras.swift:16` — Return erzeugt Zeilenumbrüche, es gibt keinen Weg, die Tastatur zu schließen; Tastatur-Toolbar mit EN „Done“ / DE „Fertig“ (`ToolbarItemGroup(placement: .keyboard)`). Nutzen: Tastatur schließbar ohne Wegscrollen. · S · Mac
253. `ios/App/ListExtras.swift:16` — Kein Löschen-Knopf; bei nicht leerer Notiz `xmark.circle.fill` mit Label EN „Delete note“ / DE „Notiz löschen“. Nutzen: schnell leeren. · S · Mac
254. `ios/App/ListExtras.swift:17` — Keine Rückmeldung, dass gespeichert ist; Footer kurz EN „Saved“ / DE „Gespeichert“ nach dem Entprellen. Nutzen: Vertrauen, dass nichts verloren geht. · S · Mac
255. ✅ `ios/App/ListExtras.swift:20` — Footer behauptet „Bleibt auf diesem Gerät“, die Notizen wandern aber mit in die Einstellungsdatei (SettingsFile.projectNotes); EN „Stays on this device (and in a settings export) and is shown before a deploy.“ / DE „Bleibt auf diesem Gerät (und in einem Einstellungs-Export) und wird vor einem Deploy gezeigt.“. Nutzen: ehrliche Angabe. · S · Cloud — erledigt: Fußzeile nennt den Export
256. `ios/App/ListExtras.swift:14` — Bei „Namen ausblenden“ ist die Notiz unsichtbar, aber nicht, ob es eine gibt; EN „A note exists; hidden while “Hide names” is on.“ / DE „Es gibt eine Notiz; ausgeblendet, solange „Namen ausblenden“ an ist.“ nur wenn vorhanden, sonst nichts. Nutzen: genauere Info, kein leerer Abschnitt. · S · Mac
257. `ios/App/ListExtras.swift:9` — Notiz wird nur beim Init gelesen; nach Einstellungs-Import (SettingsFile.imported) bei offenem Detail veraltet; auf die Mitteilung hören und neu lesen. Nutzen: kein Überschreiben importierter Notizen. · S · Mac
258. `ios/App/ListExtras.swift:16` — Platzhalter „z. B. nicht freitags“ verschwindet beim ersten Zeichen; im Footer weitere Beispiele EN „e.g. ask Kim first, runs migrations“ / DE „z. B. erst Kim fragen, hat Migrationen“. Nutzen: zeigt den Zweck. · S · Mac
259. `ios/App/ListExtras.swift:19` — Zeitpunkt der letzten Änderung fehlt; Footer EN „Edited \(relative)“ / DE „Geändert \(relative)“ (braucht Datum in ProjectNotes, siehe ListTools). Nutzen: alte Notizen erkennbar. · S · Mac
260. `ios/App/ListExtras.swift:16` — Mit Hardware-Tastatur am iPad gibt es keinen Weg, das mehrzeilige Feld ohne Maus zu verlassen; ⌘Return speichert und nimmt den Fokus weg (`onKeyPress` + `@FocusState`). Nutzen: Tastaturfluss. · S · Mac
261. `ios/App/ListExtras.swift:11` — Notiz-Abschnitt steht im Detail weit unten; bei vorhandener Notiz eine Zeile mit `note.text`-Symbol oben im Detail bzw. in der Listenzeile (`Row`) zeigen. Nutzen: Notiz wird vor dem Deploy-Tipp gesehen, nicht erst im Dialog. · M · Mac

### LoadedList (Hilfsansicht, ios/App/ListExtras.swift)

262. `ios/App/ListExtras.swift:48` — Bei Wegnavigieren/erneutem Ziehen bricht die Task ab und `explain(CancellationError)` erscheint kurz als Fehlertext; `CancellationError` und `URLError.cancelled` ignorieren. Nutzen: keine falschen Fehler. · S · Mac
263. `ios/App/ListExtras.swift:37` — „Erneut versuchen“ ohne Ladezustand und mehrfach antippbar; während des Ladens deaktivieren, Spinner im Knopf. Nutzen: kein Doppelladen. · S · Mac
264. `ios/App/ListExtras.swift:35` — Fehler steht über den alten Einträgen, die ohne Hinweis weiter gezeigt werden; Zeile EN „Showing the last result.“ / DE „Zeige das letzte Ergebnis.“. Nutzen: man weiß, dass die Daten alt sind. · S · Mac
265. `ios/App/ListExtras.swift:36` — Fehlertext in `errorText` ohne Symbol; als `Label(…, systemImage: "exclamationmark.triangle")`. Nutzen: nicht nur Farbe. · S · Mac
266. `ios/App/ListExtras.swift:40` — Leerer Zustand als graue Zeile; `ContentUnavailableView` mit Symbol und Text. Nutzen: einheitlich mit der Hauptliste. · S · Mac
267. `ios/App/ListExtras.swift:42` — Spinner ohne Label; `ProgressView(L("Loading …", "Lädt …"))` bzw. `accessibilityLabel`. Nutzen: VoiceOver sagt, was passiert. · S · Mac
268. `ios/App/ListExtras.swift:44` — Fertiges Laden wird VoiceOver nicht angesagt; Ansage EN „\(n) loaded“ / DE „\(n) geladen“ bzw. Leertext. Nutzen: Rückmeldung ohne Suchen. · S · Mac
269. `ios/App/ListExtras.swift:44` — Offline wird trotzdem geladen und scheitert; offline sofort EN „Offline. Loads when you are back online.“ / DE „Offline. Lädt, sobald du wieder online bist.“ zeigen und bei Verbindung automatisch neu laden. Nutzen: kein unnötiger Fehler. · M · Mac
270. `ios/App/ListExtras.swift:26` — Keine Anzahl im Titel; LoadedList könnte die Anzahl nach oben geben (Binding), Titel EN „Pull requests (4)“ / DE „Pull Requests (4)“. Nutzen: Überblick. · S · Mac
271. `ios/App/ListExtras.swift:34` — Bei vielen Einträgen (50+ PRs) keine Suche; `.searchable` mit Filter auf Titel/Branch. Nutzen: schnell finden. · M · Mac
272. `ios/App/ListExtras.swift:47` — Ergebnis wird nicht zwischengespeichert; beim Zurück und erneut Öffnen erst Spinner. Letztes Ergebnis je Projekt im Speicher halten und sofort zeigen, im Hintergrund aktualisieren. Nutzen: schneller. · M · Mac
273. `ios/App/ListExtras.swift:45` — Nach Pull-to-Refresh kein Zeitstempel; Footer EN „Updated \(relative)“ / DE „Stand \(relative)“. Nutzen: Frische sichtbar. · S · Mac

### PullListView (ios/App/ListExtras.swift)

274. `ios/App/ListExtras.swift:62` — „Checks grün“ / „Checks rot“ sind Farbwörter (ungünstig für Farbenblinde und VoiceOver); EN „checks passed“ / DE „Checks bestanden“ und EN „checks failed“ / DE „Checks fehlgeschlagen“. Nutzen: Bedeutung statt Farbe. · S · Cloud
275. `ios/App/ListExtras.swift:64` — Bestandene Checks in `.secondary`; in `Color.successText`, laufende in Aktiv-Farbe. Nutzen: Status auf einen Blick. · S · Mac
276. `ios/App/ListExtras.swift:68` — „Auf GitHub öffnen“ ist ein kleiner Link in `.caption` (Tap-Ziel < 44 pt), die Zeile selbst reagiert nicht; ganze Zeile als `Link` bzw. Button. Nutzen: großes Ziel. · S · Mac
277. `ios/App/ListExtras.swift:57` — Zeile besteht für VoiceOver aus 3–4 Elementen; `.accessibilityElement(children: .combine)` und Öffnen als Standardaktion. Nutzen: ein Wisch je PR. · S · Mac
278. `ios/App/ListExtras.swift:60` — „Entwurf“ nur als Text im Kleingedruckten; als Kapsel-Badge vor dem Titel und Titel in `.secondary`. Nutzen: Entwürfe sofort erkennbar. · S · Mac
279. `ios/App/ListExtras.swift:60` — Bots („dependabot[bot]“) mit gleichem Gewicht wie Menschen; Schalter in der Toolbar EN „Hide bots“ / DE „Bots ausblenden“. Nutzen: echte PRs zuerst. · M · Mac
280. `ios/App/ListExtras.swift:60` — Bei „Namen ausblenden“ werden Autorennamen (Personen) weiter gezeigt; dann ausblenden. Nutzen: Vorführmodus ohne Personennamen. · S · Mac
281. `ios/App/ListExtras.swift:58` — PR-Titel können bei „Namen ausblenden“ den Projektnamen enthalten; Hinweis oder Titel maskieren wie Commit-Titel an anderer Stelle. Nutzen: Vorführmodus dicht. · S · Mac
282. `ios/App/ListExtras.swift:57` — Kontextmenü je PR fehlt: EN „Copy link“ / DE „Link kopieren“, EN „Share“ / DE „Teilen“, EN „Copy number“ / DE „Nummer kopieren“. Nutzen: schnelles Weitergeben. · S · Mac
283. `ios/App/ListExtras.swift:56` — Kein Hinweis, welche PRs schon im wartenden Stand enthalten (gemergt) sind und welche noch offen; offene PRs gehen nicht mit live — Kopfzeile EN „Open PRs are not part of the next deploy.“ / DE „Offene PRs gehen beim nächsten Deploy nicht mit.“. Nutzen: Missverständnis vermeiden. · S · Mac
284. `ios/App/ListExtras.swift:71` — Titel nennt das Projekt nicht; auf dem iPad in der Detailspalte unklar, welches Projekt; `.navigationSubtitle(p.shownName)` bzw. Titel EN „Pull requests · \(name)“. Nutzen: Kontext. · S · Mac
285. `ios/App/ListExtras.swift:58` — Kein Alter des PRs; `OpenPull` hat kein Datum. In ClientGitHub `created_at`/`updated_at` mitlesen (Cloud, mit Test) und hier EN „opened 3 days ago“ / DE „vor 3 Tagen eröffnet“ zeigen. Nutzen: alte PRs erkennbar. · M · Mac
286. `ios/App/Clients.swift:419` — `OpenPull` um `createdAt: Date?` erweitern und in ClientGitHub aus `created_at` füllen; Test mit Fixture in `ios/Tests`. Nutzen: Grundlage für Alter und Sortierung. · M · Cloud
287. `ios/App/ListExtras.swift:56` — Sortierung fehlt (neueste, älteste, Checks rot zuerst); Menü in der Toolbar. Nutzen: rote Checks zuerst. · M · Mac
288. `ios/App/ListExtras.swift:68` — GitHub-Link öffnet Safari; wenn die GitHub-App installiert ist, öffnet iOS per Universal Link ohnehin die App — aber In-App-Safari (`SFSafariViewController`) als Option für schnelles Zurück. Nutzen: kein App-Wechsel. · M · Mac
289. `ios/App/ListExtras.swift:61` — Bei `checks == nil` steht nichts; EN „no checks“ / DE „keine Checks“ in `.tertiary` würde Lücke erklären. Nutzen: kein Rätseln. · S · Mac
290. `ios/App/ListExtras.swift:58` — Titel `.callout` ohne `lineLimit`; sehr lange Titel auf 3 Zeilen begrenzen (bei AX ohne Grenze). Nutzen: ruhigere Liste. · S · Mac
291. `ios/App/ListExtras.swift:56` — Hardware-Tastatur: Pfeiltasten wählen PR, Return öffnet (`List(selection:)` + `onKeyPress(.return)`). Nutzen: iPad-Tastatur. · M · Mac
292. `ios/App/ListExtras.swift:56` — Leertext „Keine offenen Pull Requests.“ → mit Symbol und EN „No open pull requests. Merged changes show under “Waiting”.“ / DE „Keine offenen Pull Requests. Gemergte Änderungen stehen unter „Wartet“.“. Nutzen: erklärt, wo die Änderungen sind. · S · Cloud

### PreviewListView (ios/App/ListExtras.swift)

293. `ios/App/ListExtras.swift:81` — Ohne Titel steht der Branch doppelt (Titel und Unterzeile); Unterzeile dann nur die Zeit. Nutzen: keine Wiederholung. · S · Mac
294. `ios/App/ListExtras.swift:84` — Nur der kleine Link „Vorschau öffnen“ reagiert; ganze Zeile als Link, Teilen als Kontextmenü. Nutzen: großes Ziel. · S · Mac
295. `ios/App/ListExtras.swift:87` — Teilen-Symbol allein hat ein Tap-Ziel unter 44 pt; `.frame(minWidth: 44, minHeight: 44)`. Nutzen: treffbar. · S · Mac
296. `ios/App/ListExtras.swift:87` — Neben Teilen EN „Copy link“ / DE „Link kopieren“ (Kontextmenü). Nutzen: häufigster Weg in Chat. · S · Mac
297. `ios/App/ListExtras.swift:84` — Vorschau in In-App-Safari öffnen (`SFSafariViewController`), damit man schnell zurück ist. Nutzen: kein App-Wechsel. · M · Mac
298. `ios/App/ListExtras.swift:87` — QR-Code der Vorschau-URL zeigen (EN „Show QR code“ / DE „QR-Code zeigen“), um sie auf einem anderen Gerät zu testen; bei „Namen ausblenden“ aus. Nutzen: Test auf Tablet/Desktop ohne Abtippen. · M · Mac
299. `ios/App/ListExtras.swift:80` — VoiceOver: drei Elemente je Vorschau; `.accessibilityElement(children: .combine)` mit Aktionen „Öffnen“ und „Teilen“. Nutzen: ein Wisch je Vorschau. · S · Mac
300. `ios/App/ListExtras.swift:82` — Lange Branch-Namen („feature/checkout-redesign-step-3“) hinten abgeschnitten; `truncationMode(.middle)`, `lineLimit(1)`. Nutzen: Anfang und Ende sichtbar. · S · Mac
301. `ios/App/ListExtras.swift:79` — Leertext „Keine Vorschauen.“ erklärt nicht, wie welche entstehen; EN „No previews. Pushes to branches other than the production branch create them.“ / DE „Keine Vorschauen. Pushes auf andere Branches als den Produktions-Branch erzeugen sie.“. Nutzen: Erwartung erklärt. · S · Cloud
302. `ios/App/ListExtras.swift:81` — Kein Zustand der Vorschau (bereit/fehlgeschlagen/baut); `PreviewDeploy` um Zustand erweitern und Symbol zeigen. Nutzen: kaputte Vorschau nicht erst nach Öffnen erkennen. · M · Mac
303. `ios/App/Clients.swift:401` — `PreviewDeploy` um `state: String?` erweitern und in ClientVercel/ClientRender aus der Antwort füllen; Fixture-Test. Nutzen: Grundlage für das Zustandssymbol. · M · Cloud
304. `ios/App/ListExtras.swift:92` — Titel ohne Projekt; `.navigationSubtitle(p.shownName)` auf dem iPad. Nutzen: Kontext in der Detailspalte. · S · Mac
305. `ios/App/ListExtras.swift:84` — Bei „Namen ausblenden“ ist Teilen aus, der Link „Vorschau öffnen“ zeigt die URL aber beim langen Drücken (Link-Vorschau) trotzdem; Link-Vorschau dann mit `.contextMenu {}` unterdrücken. Nutzen: Vorführmodus dicht. · S · Mac
306. `ios/App/ListExtras.swift:82` — Zeit als „vor 3 Tagen“, aber kein Commit; wenn vorhanden SHA (7) ergänzen. Nutzen: Vorschau einem Stand zuordnen. · S · Mac
307. `ios/App/ListExtras.swift:79` — Viele Vorschauen (100+ Branches): nach Branch gruppieren, nur die neueste je Branch, Rest per „Ältere zeigen“. Nutzen: übersichtlich. · M · Mac

### SelectProjectsView (ios/App/ListExtras.swift)

308. `ios/App/ListExtras.swift:106` — `ready` nimmt alle deploybaren gewählten Projekte, auch aktuelle (`upToDate`); „3 deployen“ baut dann denselben Stand neu und kostet Build-Minuten. Aktuelle ausschließen oder im Knopf getrennt nennen: EN „Deploy 2 … (1 is up to date)“ / DE „2 deployen … (1 ist aktuell)“. Nutzen: keine unnötigen Builds. · M · Mac
309. `ios/App/ListExtras.swift:109` — Liste in Ladereihenfolge ohne Abschnitte; dieselbe Sortierung und Gruppen (Baut/Fehler, Wartet, Aktuell) wie die Hauptliste. Nutzen: man findet Projekte dort, wo man sie kennt. · M · Mac
310. `ios/App/ListExtras.swift:109` — Keine Suche in einer Auswahl aus 200 Projekten; `.searchable` mit `ListSearch`. Nutzen: schnell auswählen. · S · Mac
311. `ios/App/ListExtras.swift:109` — Kein „Alle wartenden auswählen“ / „Keine“; Toolbar-Knopf EN „Select all waiting“ / DE „Alle wartenden auswählen“ und EN „Select none“ / DE „Keine auswählen“. Nutzen: häufigster Fall in einem Tipp. · S · Mac
312. `ios/App/ListExtras.swift:109` — Systemeigene Mehrfachauswahl (`List(selection: $chosen)` mit `.environment(\.editMode, .constant(.active))`) statt eigener Häkchen-Buttons; bringt Zwei-Finger-Wisch, ⇧-Klick am iPad und korrekte VoiceOver-Traits. Nutzen: Standardverhalten. · M · Mac
313. `ios/App/ListExtras.swift:114` — Unausgewählter Kreis in Akzentfarbe wirkt wie ausgewählt; leerer Kreis in `.secondary`. Nutzen: Zustand eindeutig. · S · Mac
314. `ios/App/ListExtras.swift:114` — Häkchen-Symbol wird von VoiceOver zusätzlich zum `.isSelected`-Trait gelesen; Symbol `accessibilityHidden(true)`. Nutzen: kein doppeltes „ausgewählt“. · S · Mac
315. `ios/App/ListExtras.swift:118` — `.plain`-Button reagiert nur auf den Inhalt, nicht auf die leere rechte Seite der Zeile; `.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())`. Nutzen: ganze Zeile tippbar. · S · Mac
316. `ios/App/ListExtras.swift:111` — Auswahl ohne Haptik; `.sensoryFeedback(.selection, trigger: chosen)`. Nutzen: spürbares Antippen. · S · Mac
317. `ios/App/ListExtras.swift:121` — Titel zeigt keine Anzahl; EN „\(n) selected“ / DE „\(n) ausgewählt“ sobald ≥ 1. Nutzen: Überblick. · S · Mac
318. `ios/App/ListExtras.swift:124` — „Abbrechen“ verwirft eine große Auswahl ohne Rückfrage; ab 5 gewählten `confirmationDialog` EN „Discard selection?“ / DE „Auswahl verwerfen?“. Nutzen: kein versehentlicher Verlust. · S · Mac
319. `ios/App/ListExtras.swift:124` — Sheet lässt sich per Wischen schließen, auch mit Auswahl; `.interactiveDismissDisabled(!chosen.isEmpty)`. Nutzen: dito. · S · Mac
320. `ios/App/ListExtras.swift:126` — „Anheften“ heftet nur an; sind alle gewählten schon angeheftet, EN „Unpin“ / DE „Nicht mehr anheften“ zeigen. Nutzen: Umkehr möglich. · S · Mac
321. `ios/App/ListExtras.swift:126` — Knopf nennt keine Anzahl; EN „Pin \(n)“ / DE „\(n) anheften“. Nutzen: klar, was passiert. · S · Mac
322. `ios/App/ListExtras.swift:132` — „Heute ausblenden“ nimmt nur wartende, das Label verrät es nicht; EN „Hide \(n) waiting today“ / DE „\(n) wartende heute ausblenden“. Nutzen: Erwartung stimmt. · S · Mac
323. `ios/App/ListExtras.swift:132` — Nur „bis morgen“; als Menü mit allen `SnoozeLength` (1 Stunde, bis morgen, 1 Woche) wie im Kontextmenü. Nutzen: gleiche Wahl wie in der Liste. · S · Mac
324. `ios/App/ListExtras.swift:134` — Deploy-Knopf in der unteren Leiste sieht aus wie die anderen; `.buttonStyle(.borderedProminent)`. Nutzen: Hauptaktion erkennbar. · S · Mac
325. `ios/App/ListExtras.swift:134` — Deaktiviertes „0 deployen …“ ohne Grund (offline, baut schon, keine Git-Quelle); Zeile über der Leiste mit dem Grund (`deployBlocked`). Nutzen: man versteht die 0. · S · Mac
326. `ios/App/ListExtras.swift:134` — Wenn von 5 gewählten nur 3 deploybar sind, sagt der Knopf „3 deployen“ ohne Erklärung; Untertitel EN „2 can't be deployed“ / DE „2 nicht deploybar“. Nutzen: keine Überraschung. · S · Mac
327. `ios/App/ListExtras.swift:125` — Drei Textknöpfe in der unteren Leiste passen bei AX5 und DE nicht; ab AX1 ein Menü EN „Actions“ / DE „Aktionen“ mit allen drei. Nutzen: bedienbar bei großer Schrift. · M · Mac
328. `ios/App/ListExtras.swift:125` — Auf dem iPad sitzt `.bottomBar` in einem Form-Sheet unten weit weg; dort als `.primaryAction`/`.secondaryAction` oben. Nutzen: kurze Wege. · S · Mac
329. `ios/App/ListExtras.swift:104` — Tastatur: ⌘A wählt alle sichtbaren, Esc bricht ab, ⌘Return deployt (fragt). Nutzen: iPad-Tastatur. · S · Mac
330. `ios/App/ListExtras.swift:115` — `Row` im Sheet liest Dichte aus `@AppStorage`; im Sheet immer „Kompakt“ verwenden, damit mehr Projekte passen. Nutzen: schneller wählen. · S · Mac
331. `ios/App/ListExtras.swift:105` — Gewählte Projekte, die während des Sheets verschwinden (Reload), bleiben in `chosen`; beim Reload bereinigen. Nutzen: Zahl stimmt. · S · Mac
332. `ios/App/ListExtras.swift:109` — Bei leerer Projektliste ist das Sheet leer; ContentUnavailableView EN „No projects to select.“ / DE „Keine Projekte zum Auswählen.“. Nutzen: kein leerer Bildschirm. · S · Mac
333. `ios/App/ListExtras.swift:109` — Angeheftete und ausgeblendete Projekte im Sheet nicht markiert; Symbole `pin.fill`/`moon.zzz` in der Zeile. Nutzen: Kontext bei Mehrfachaktionen. · S · Mac
334. `ios/App/ListExtras.swift:121` — VoiceOver-Ansage beim Öffnen EN „Select projects. Double-tap to select.“ ist Standard; zusätzlich nach jeder Auswahl die Anzahl als Ansage (EN „3 selected“ / DE „3 ausgewählt“). Nutzen: VoiceOver kennt den Stand. · S · Mac
335. `ios/App/ListExtras.swift:132` — Nach „Heute ausblenden“ kein Rückgängig; Toast in der Liste (siehe ProjectList). Nutzen: Fehlgriff korrigierbar. · S · Mac
336. `ios/App/ListExtras.swift:111` — Langes Drücken auf eine Zeile wählt ab dort bis hier aus (Bereichsauswahl) — nur falls nicht EditMode; mit EditMode systemseitig. Nutzen: schnelle Auswahl vieler. · M · Mac

### TodayCardView (ios/App/ListExtras.swift)

337. `ios/App/ListExtras.swift:165` — `ImageRenderer` übernimmt die Dynamic-Type-Größe der Umgebung; bei AX5 wird das 340-pt-Bild riesig/abgeschnitten. Im Render `.dynamicTypeSize(.large)` festsetzen. Nutzen: gleiche Karte für alle. · S · Mac
338. `ios/App/ListExtras.swift:151` — Karte auf dem iPad über volle Breite; `.frame(maxWidth: 420)`. Nutzen: sieht aus wie das geteilte Bild. · S · Mac
339. `ios/App/ListExtras.swift:153` — „Als Bild teilen“ erscheint erst nach dem Rendern, die Knöpfe springen; Platzhalter-Knopf deaktiviert mit Spinner. Nutzen: ruhiges Layout. · S · Mac
340. `ios/App/ListExtras.swift:158` — Nur Teilen-Blatt; zusätzlich EN „Copy text“ / DE „Text kopieren“ mit Haptik. Nutzen: ein Schritt weniger für Slack. · S · Mac
341. `ios/App/ListExtras.swift:177` — Zeile „Heute live 3“ wird von VoiceOver in zwei Elementen gelesen; `.accessibilityElement(children: .combine)`. Nutzen: ein Satz je Zahl. · S · Mac
342. `ios/App/ListExtras.swift:177` — Nullen gleich stark wie andere Zahlen; 0 in `.secondary`, Fehler > 0 in `Color.errorText`. Nutzen: Auffälliges fällt auf. · S · Mac
343. `ios/App/ListExtras.swift:174` — Karte ohne Symbol/Marke; kleines App-Symbol oben rechts im geteilten Bild. Nutzen: Herkunft erkennbar. · S · Mac
344. `ios/App/ListExtras.swift:175` — Datum ohne Uhrzeit, die Zahlen ändern sich über den Tag; Zeile EN „As of 14:05“ / DE „Stand 14:05“. Nutzen: Kontext beim Teilen. · S · Mac
345. `ios/App/ListExtras.swift:165` — Bild immer hell (`colorScheme .light`); Wahl EN „Dark picture“ / DE „Dunkles Bild“ als Schalter. Nutzen: passt zu dunklen Chats. · S · Mac
346. `ios/App/ListExtras.swift:166` — `scale = 3` fest; `displayScale` aus der Umgebung nehmen. Nutzen: richtige Auflösung auf jedem Gerät. · S · Mac
347. `ios/App/ListExtras.swift:162` — Titel „Heute“ allein; EN „Today card“ / DE „Heute-Karte“ wie im Menü. Nutzen: gleicher Name an beiden Stellen. · S · Mac
348. `ios/App/ListExtras.swift:150` — Unter der Karte kein Hinweis, was geteilt wird; Footer EN „Numbers only, no project names.“ / DE „Nur Zahlen, keine Projektnamen.“. Nutzen: sicheres Teilen. · S · Mac
349. `ios/App/ListExtras.swift:154` — Bild per Drag & Drop am iPad in andere Apps ziehen (`.draggable(image)`). Nutzen: Multitasking. · S · Mac
350. `ios/App/ListExtras.swift:163` — Sheet auf dem iPhone in voller Höhe; `.presentationDetents([.medium, .large])`. Nutzen: Liste bleibt im Blick. · S · Mac
351. `ios/App/ListExtras.swift:176` — `ForEach(id: \.0)` nutzt den angezeigten Text als ID; zwei gleich lautende Zeilen würden kollidieren — Index oder Enum als ID. Nutzen: robust. · S · Mac
352. `ios/App/ListExtras.swift:164` — Neu-Rendern nur bei geändertem Text; nach Sprach-/Farbwechsel nicht; `task(id:)` um `colorScheme`-Wahl erweitern. Nutzen: Bild stimmt. · S · Mac

### BuildTimeView (ios/App/ListExtras.swift)

353. `ios/App/ListExtras.swift:201` — „≈ 123+“ – das „+“ ist unerklärt; bei `partial` Footer EN „More deploys exist than were read; the real number is higher.“ / DE „Es gibt mehr Deploys als gelesen; die echte Zahl ist höher.“. Nutzen: Zahl richtig verstanden. · S · Mac
354. `ios/App/ListExtras.swift:201` — VoiceOver liest „≈“ als „fast gleich“; `accessibilityValue` EN „about 123 minutes“ / DE „etwa 123 Minuten“. Nutzen: natürlich gesprochen. · S · Mac
355. `ios/App/ListExtras.swift:201` — Über 60 Minuten als „≈ 2 h 15 min“ statt „≈ 135“ (Formatierung siehe ListTools). Nutzen: lesbar. · S · Mac
356. `ios/App/ListExtras.swift:211` — Projekte mit Builds unter 30 s zeigen „≈ 0 min“; EN „< 1 min“ / DE „< 1 Min.“. Nutzen: keine irreführende Null. · S · Mac
357. `ios/App/ListExtras.swift:211` — „min“ ist nicht lokalisiert (DE „Min.“); über `Duration.formatted(.units)` mit appLocale. Nutzen: korrekt auf Deutsch. · S · Mac
358. `ios/App/ListExtras.swift:203` — Spinner ohne Label; `ProgressView(L("Reading deploys …", "Lese Deploys …"))`. Nutzen: VoiceOver und Sehende wissen, was dauert. · S · Mac
359. `ios/App/ListExtras.swift:204` — Header „Vercel, dieser Monat“ ohne Monatsnamen; EN „Vercel, December“ / DE „Vercel, Dezember“ (formatiert mit appLocale). Nutzen: eindeutig, besonders am Monatsanfang. · S · Mac
360. `ios/App/ListExtras.swift:205` — Monat beginnt in der Zeitzone des Telefons, Vercel rechnet in UTC; Footer ergänzen EN „Month in your time zone.“ / DE „Monat in deiner Zeitzone.“. Nutzen: Abweichung zur Rechnung erklärt. · S · Mac
361. `ios/App/ListExtras.swift:209` — „Nach Projekt“ nur Minuten; Anteil in Prozent und kleiner Balken je Zeile. Nutzen: größter Verbraucher sofort sichtbar. · M · Mac
362. `ios/App/ListExtras.swift:211` — Projektzeile nicht antippbar; öffnet das Projekt (Auswahl setzen, Sheet schließen). Nutzen: vom Verbraucher direkt zum Auto-Deploy-Schalter. · M · Mac
363. `ios/App/ListExtras.swift:209` — Bei 100+ Projekten lange Liste; nur Top 10 und EN „Show all \(n)“ / DE „Alle \(n) zeigen“. Nutzen: Überblick. · S · Mac
364. `ios/App/ListExtras.swift:225` — Kein Pull-to-Refresh; `.refreshable { await read() }`. Nutzen: aktualisieren ohne Schließen. · S · Mac
365. `ios/App/ListExtras.swift:227` — Liest bei jedem Öffnen alle Deploys des Monats neu; Ergebnis für 10 Minuten im Speicher halten. Nutzen: schneller, schont Rate-Limit. · M · Mac
366. `ios/App/ListExtras.swift:199` — „Erneut versuchen“ ohne Ladezustand und mehrfach antippbar; deaktivieren während des Lesens. Nutzen: keine Doppelanfragen. · S · Mac
367. `ios/App/ListExtras.swift:240` — Abbruch beim Schließen des Sheets landet als Fehler in `problem`; `CancellationError` ignorieren. Nutzen: kein falscher Fehler. · S · Mac
368. `ios/App/ListExtras.swift:220` — Link „Echte Kosten im Vercel-Dashboard“ führt zum persönlichen Dashboard, nicht zum Team (bei gesetzter Team-ID); Team-URL bauen. Nutzen: richtige Seite. · S · Mac
369. `ios/App/ListExtras.swift:216` — Ersparnis-Zeile nur mit verknüpftem Mac; ohne Mac Hinweis EN „Connect your Mac to see the saving.“ / DE „Verbinde deinen Mac, um die Ersparnis zu sehen.“. Nutzen: Funktion entdecken. · S · Mac
370. `ios/App/ListExtras.swift:201` — Kein Vergleich zum Vormonat; Zeile EN „Last month: ≈ 410“ / DE „Letzter Monat: ≈ 410“ (zweite Abfrage). Nutzen: Trend sichtbar. · L · Mac
371. `ios/App/ListExtras.swift:202` — „Builds“ zählt auch fehlgeschlagene/abgebrochene; Aufteilung EN „of which failed: 4“ / DE „davon fehlgeschlagen: 4“. Nutzen: verschwendete Minuten sichtbar. · M · Mac
372. `ios/App/ListExtras.swift:225` — Titel ohne Teilen; ShareLink mit Text EN „Vercel build time this month: ≈ 123 min, 45 builds“ (bei „Namen ausblenden“ ohne Projekte). Nutzen: Bericht an Team. · S · Mac
373. `ios/App/ListExtras.swift:226` — Nur „Fertig“; Esc auf dem iPad schließt nicht (keine `.keyboardShortcut(.cancelAction)`); ergänzen. Nutzen: Tastaturfluss. · S · Mac
374. `ios/App/ListExtras.swift:163` — Dasselbe für „Fertig“ in der Heute-Karte: `.keyboardShortcut(.defaultAction)` bzw. Esc. Nutzen: iPad-Tastatur. · S · Mac

### Hilfslogik der Liste (ios/App/ListTools.swift, ListMore.swift, ListQuery.swift, Project.swift)

375. `ios/App/ListQuery.swift:85` — `ListHeadline.line([])` sagt „Alles ist aktuell.“ auch bei leerer Liste (beim ersten Laden unter dem Skeleton sichtbar); bei leerem Array EN „No projects yet.“ / DE „Noch keine Projekte.“, Test ergänzen. Nutzen: keine falsche Entwarnung. · S · Cloud
376. `ios/App/ListQuery.swift:82` — Reihenfolge der Kopfzeile: Fehler zuerst (dringendstes vorne): „1 Fehler · 3 warten · 2 bauen“; Test anpassen. Nutzen: Wichtiges zuerst gelesen. · S · Cloud
377. `ios/App/ListQuery.swift:85` — Bei nur aktuellen Projekten die Anzahl nennen: EN „All 12 projects are up to date.“ / DE „Alle 12 Projekte sind aktuell.“. Nutzen: Bestätigung, dass alle gelesen wurden. · S · Cloud
378. `ios/App/ListQuery.swift:14` — Suchbegriff `is:auto` für Projekte mit Auto-Deploy/Git verbunden (`autoDeploy`); in `stateWords` und `matches`, Test. Nutzen: kostentreibende Projekte filtern (auch für den Auto-Deploy-Hinweis). · S · Cloud
379. `ios/App/ListQuery.swift:14` — Suchbegriff `is:paused` (`paused`). Nutzen: pausierte Render-Dienste finden. · S · Cloud
380. `ios/App/ListQuery.swift:14` — Suchbegriff `is:never` für noch nie deployte Projekte (`neverDeployed`). Nutzen: neue Projekte finden. · S · Cloud
381. `ios/App/ListQuery.swift:14` — Suchbegriff `is:pr` für Projekte mit wartenden PRs (`pendingPRs > 0`), Grundlage für den PR-Zahlen-Filter. Nutzen: zwei Summary-Zahlen, zwei Filter. · S · Cloud
382. `ios/App/ListQuery.swift:14` — Suchbegriff `is:unknown` für Projekte mit unbekanntem Stand (`unknown`). Nutzen: Lesefehler gezielt ansehen. · S · Cloud
383. `ios/App/ListQuery.swift:20` — Verneinung `-is:failed`, `-platform:render`, `-repo:x` unterstützen (eigene Felder `notStates` usw.), Test. Nutzen: „alles außer Render“. · M · Cloud
384. `ios/App/ListQuery.swift:20` — Unbekannte Begriffe wie `is:faild` werden still zu Textwörtern und finden nichts; als `unknownTerms` sammeln, damit der Leerzustand EN „Unknown filter: is:faild“ / DE „Unbekannter Filter: is:faild“ sagen kann. Test. Nutzen: Tippfehler erkennbar. · S · Cloud
385. `ios/App/ListQuery.swift:20` — Deutsche Synonyme: `ist:fehler`, `ist:wartet`, `ist:baut`, `ist:aktuell`, `ist:angeheftet`, `plattform:` auf die englischen Begriffe abbilden. Test. Nutzen: deutschsprachige Nutzer tippen intuitiv. · S · Cloud
386. `ios/App/ListQuery.swift:18` — Anführungszeichen für Wortgruppen (`"shop web"`) unterstützen; jetzt zerfällt die Suche in zwei Wörter. Test. Nutzen: genaue Suche. · M · Cloud
387. `ios/App/ListQuery.swift:45` — `is:migration` vergleicht den lokalisierten Text „eine Datenbank-Migration“; ändert sich der Wortlaut, bricht der Filter. `DeployWarnings.risks` einen Enum (`Risk.migration`, `.env`, `.deps`) zurückgeben lassen und Texte separat. Test. Nutzen: robust gegen Textänderungen. · S · Cloud
388. `ios/App/ListQuery.swift:61` — Vorschläge leer, wenn der Text mit Leerzeichen endet; dann alle Begriffe vorschlagen, die noch nicht im Text stehen. Test. Nutzen: nächster Filter ohne Tippen. · S · Cloud
389. `ios/App/ListQuery.swift:64` — Vorschläge schlagen Begriffe vor, die schon im Text stehen (`is:failed is:f` → `is:failed`); bereits genutzte ausschließen. Test. Nutzen: keine Doppelten. · S · Cloud
390. `ios/App/ListQuery.swift:60` — `suggestions(for:repos:)`: nach `repo:` die vorhandenen Repo-Namen vorschlagen (bei „Namen ausblenden“ keine). Test. Nutzen: Repo-Filter ohne Abtippen. · M · Cloud
391. `ios/App/ListQuery.swift:60` — `ListSearch.explain(_ term:)` für Vorschläge: `is:failed` → EN „failed builds“ / DE „fehlgeschlagene Builds“, `is:stale` → EN „waiting over 7 days“ / DE „wartet über 7 Tage“, `is:risky` → EN „risky commit titles“ / DE „heikle Commit-Titel“ usw.; Test, dass jeder `stateWords`-Eintrag einen Text hat. Nutzen: Syntax selbsterklärend. · S · Cloud
392. `ios/App/ListQuery.swift:22` — `repo:` mit leerem Wert („repo:“ allein) wird zum Textwort „repo:“ und findet nichts; ignorieren, solange getippt wird. Test. Nutzen: beim Tippen bleibt die Liste stehen statt leer zu werden. · S · Cloud
393. `ios/App/ListQuery.swift:18` — Nur Leerzeichen/Tab trennen; auch geschütztes Leerzeichen und Zeilenumbruch (Einfügen aus Chat) als Trenner. Test. Nutzen: eingefügte Suchen funktionieren. · S · Cloud
394. `ios/App/ListQuery.swift:100` — `SameChanges.repeated` gibt nur Schlüssel zurück; zusätzlich `firstOf: [String: String]` (Schlüssel → erstes Projekt), damit die Zeile den Namen nennen kann. Test. Nutzen: „Gleiche Änderungen wie shop-web“. · S · Cloud
395. `ios/App/ListQuery.swift:97` — `SameChanges.repeated` hängt an der Eingabereihenfolge; Variante, die je Abschnitt in Anzeige-Reihenfolge rechnet, plus Test mit sortierter Liste. Nutzen: Hinweis stimmt nach Sortierung. · S · Cloud
396. `ios/App/ListQuery.swift:111` — „Ausführlich“ / „Kompakt“ ohne Erklärung im Menü; zweite Zeile `subtitle`: EN „Avatar, domain, age“ / DE „Avatar, Domain, Alter“ bzw. EN „Name and state only“ / DE „Nur Name und Stand“. Nutzen: Wirkung vor dem Umschalten klar. · S · Cloud
397. `ios/App/ListTools.swift:12` — „Standard“ sagt nicht, was die Reihenfolge ist; EN „As loaded“ / DE „Wie geladen“. Nutzen: kein Rätseln. · S · Cloud
398. `ios/App/ListTools.swift:15` — DE „Meiste wartende“ → DE „Meiste wartende Commits“; EN „Most waiting commits“. Nutzen: sagt, was gezählt wird. · S · Cloud
399. `ios/App/ListTools.swift:8` — In der Repo-Ansicht gibt es keine Zustandsabschnitte, Fehler stehen irgendwo in der Gruppe; Sortierung EN „Needs attention first“ / DE „Dringendes zuerst“ (`urgent`: fehlgeschlagen, baut, längste Wartezeit, Rest nach Name) ergänzen, Test. Nutzen: Repo-Ansicht mit Dringendem oben. · S · Cloud
400. `ios/App/ListTools.swift:44` — `.waiting` wertet unbekannte Anzahl (`nil`) als 0 und schiebt „Anzahl unbekannt“ ganz nach unten; unbekannt nach den bekannten, aber vor 0 sortieren. Test. Nutzen: unbekannte nicht vergraben. · S · Cloud
401. `ios/App/ListTools.swift:63` — DE „1 rot“ ist umgangssprachlich und farbabhängig; DE „1 fehlgeschlagen“. Nutzen: klar, auch vorgelesen. · S · Cloud
402. `ios/App/ListTools.swift:54` — `SinceVisit` zählt neue wartende Änderungen nicht; `newlyWaiting` (headAt > since) ergänzen: EN „3 new changes waiting“ / DE „3 neue Änderungen warten“. Test. Nutzen: wichtigste Nachricht beim Öffnen. · M · Cloud
403. `ios/App/ListTools.swift:55` — „neu live“ zählt auch Projekte, die man in dieser Sitzung selbst deployt hat (liveAt > since); diese über `HistoryCache`/eigene Deploys ausschließen oder getrennt „davon 1 von dir“. Test. Nutzen: Hinweis zeigt Fremdes. · M · Cloud
404. `ios/App/ListTools.swift:77` — `ProjectNotes.set` prüft getrimmt auf leer, speichert aber ungetrimmt (führende/abschließende Leerzeilen erscheinen in „Deine Notiz: …“ im Deploy-Dialog); getrimmt speichern. Test. Nutzen: sauberer Dialogtext. · S · Cloud
405. `ios/App/ListTools.swift:77` — Grenze 300 als `static let limit = 300` veröffentlichen, damit die Ansicht den Zähler zeigen kann; Test, dass genau 300 bleiben. Nutzen: eine Quelle für die Grenze. · S · Cloud
406. `ios/App/ListTools.swift:77` — Nach `prefix(300)` kann die Notiz mit Leerzeichen oder Zeilenumbruch enden (Schnitt mitten im Text); nach dem Kürzen nochmals trimmen. Test. Nutzen: saubere Notiz im Deploy-Dialog. · S · Cloud
407. `ios/App/ListTools.swift:69` — Notizen gelöschter Projekte bleiben für immer; `ProjectNotes.prune(keeping: Set<String>)` nach erfolgreichem Laden. Test. Nutzen: keine Altlasten im Export. · S · Cloud
408. `ios/App/ListTools.swift:69` — Änderungsdatum je Notiz speichern (zweites Dictionary `projectNotesAt`), für EN „Edited 3 days ago“ / DE „Geändert vor 3 Tagen“. Test. Nutzen: alte Notizen erkennbar. · M · Cloud
409. `ios/App/ListTools.swift:89` — Zeitfenster-Warnung kennt Wochenende und Freitag ab 16 Uhr, nicht die Nacht; EN „It is late at night.“ / DE „Es ist spät in der Nacht.“ zwischen 22 und 6 Uhr. Test mit festem Kalender. Nutzen: typische Risikozeit. · S · Cloud
410. `ios/App/ListTools.swift:89` — Feiertage (25./26.12., 1.1.) als „Feiertag“ warnen: EN „It is a public holiday.“ / DE „Es ist ein Feiertag.“ (feste Daten, keine Region). Test. Nutzen: passt zur Jahreszeit, kein Team da. · S · Cloud
411. `ios/App/ListTools.swift:113` — Dependabot-Titel „Bump lodash from 4.17.20 to 4.17.21“ werden nicht als Abhängigkeit erkannt (Muster verlangt „dep“); `^bump \S+ from \S+ to` ergänzen. Test. Nutzen: häufigster Fall erkannt. · S · Cloud
412. `ios/App/ListTools.swift:113` — Deutsche Commit-Titel („Abhängigkeiten aktualisiert“, „Umgebungsvariable ergänzt“) nicht erkannt; Muster `abhängigkeit`, `umgebungsvariable` ergänzen. Test. Nutzen: deutschsprachige Teams. · S · Cloud
413. `ios/App/ListTools.swift:129` — Risiken mit „, “ verbunden („Migration, Umgebungsvariablen, Abhängigkeiten“); letzte mit EN „and“ / DE „und“ (ListFormatter mit appLocale). Test. Nutzen: natürlicher Satz. · S · Cloud
414. `ios/App/ListTools.swift:127` — `migrationInBigQueue` existiert, wird aber in `lines` nicht genutzt; Zeile EN „⚠️ A migration goes live together with \(n) other commits.“ / DE „⚠️ Eine Migration geht zusammen mit \(n) anderen Commits live.“. Test. Nutzen: großer Stapel mit Migration fällt auf. · S · Cloud
415. `ios/App/ListTools.swift:120` — DE „Erst ansehen (Notiz oder heikler Commit-Titel):“ → DE „Vorher ansehen (Notiz oder heikler Commit-Titel):“. Nutzen: idiomatischer. · S · Cloud
416. `ios/App/ListTools.swift:182` — „Heute live“ zählt Projekte, nicht Deploys, und Label sagt das nicht; EN „Projects live today“ / DE „Heute live gegangene Projekte“. Nutzen: Zahl richtig verstanden. · S · Cloud
417. `ios/App/ListTools.swift:183` — DE „Baut“ / „Fehlgeschlagen“ als Kartenzeilen sind Momentaufnahmen, nicht „heute“; EN „Building now“ / DE „Bauen gerade“, EN „Failing now“ / DE „Derzeit fehlgeschlagen“. Nutzen: keine Verwechslung mit Tageszahlen. · S · Cloud
418. `ios/App/ListTools.swift:185` — Geteilter Text ohne Datum/Uhrzeit; zweite Zeile EN „As of 19 Dec, 14:05“ / DE „Stand 19. Dez., 14:05“ (appLocale). Test mit festem Datum. Nutzen: Nachricht im Chat später noch einordbar. · S · Cloud
419. `ios/App/ListTools.swift:185` — Im Demo-Modus kein Hinweis im geteilten Text; Parameter `demo` und Zeile EN „(demo data)“ / DE „(Demodaten)“. Test. Nutzen: keine falschen Zahlen im Teamchat. · S · Cloud
420. `ios/App/ListTools.swift:181` — Zeilen mit 0 im geteilten Text weglassen (außer „Fehlgeschlagen: 0“ als gute Nachricht). Test. Nutzen: kürzerer Text. · S · Cloud
421. `ios/App/ListTools.swift:171` — Formatierung für Build-Minuten als reine Funktion `BuildMinutes.text(seconds:)`: < 60 s → EN „< 1 min“ / DE „< 1 Min.“, ≥ 60 min → „2 h 15 min“ / „2 Std. 15 Min.“; Test. Nutzen: BuildTimeView nutzt eine geprüfte Formatierung. · S · Cloud
422. `ios/App/ListMore.swift:15` — Gruppenzeile nennt nur Commits; fehlgeschlagene/bauende ergänzen: EN „3 projects · 1 failed · 5 commits waiting“ / DE „3 Projekte · 1 fehlgeschlagen · 5 Commits warten“. Test. Nutzen: zugeklappte Gruppe verrät Fehler. · S · Cloud
423. `ios/App/ListMore.swift:24` — Gruppen sortieren nach wartenden Commits; Gruppen mit fehlgeschlagenem Projekt zuerst. Test. Nutzen: Dringendes oben. · S · Cloud
424. `ios/App/ListMore.swift:31` — Zugeklappte Repos werden nie bereinigt (umbenannte/gelöschte Repos bleiben in den Defaults); `RepoGroups.prune(keeping:)`. Test. Nutzen: keine Altlasten im Export. · S · Cloud
425. `ios/App/ListMore.swift:41` — Snooze-Länge EN „Until Monday“ / DE „Bis Montag“ (Montag 0 Uhr; nur zeigen, wenn heute Fr–So ist, über eine `available(now:)`-Liste). Test. Nutzen: übers Wochenende ausblenden in einem Tipp. · S · Cloud
426. `ios/App/ListMore.swift:47` — „Bis morgen“ endet um Mitternacht; wer abends ausblendet, sieht das Projekt nachts wieder (und Widgets/Mitteilungen). Ende auf 7 Uhr des nächsten Tages, Titel EN „Until tomorrow morning“ / DE „Bis morgen früh“. Test. Nutzen: Ruhe über Nacht. · S · Cloud
427. `ios/App/ListMore.swift:48` — „1 Woche“ endet am 7. Tag um 0 Uhr, also bis zu 24 h früher als „eine Woche“; `now + 7 Tage` verwenden. Test. Nutzen: hält, was das Wort sagt. · S · Cloud
428. `ios/App/ListMore.swift:61` — Zusammenfassung nennt nur die Uhrzeit; bei Rückkehr nicht heute Wochentag ergänzen: EN „… comes back Mon 09:00“ / DE „… kommt Mo. 09:00 zurück“. Test. Nutzen: keine falsche Erwartung („18:00“ heißt nicht heute). · S · Cloud
429. `ios/App/ListMore.swift:62` — `active.count` zählt alle übergebenen; Parameter `only: Set<String>?` ergänzen, damit Liste und Knopf dieselbe Zahl nennen. Test. Nutzen: Zahlen stimmen überein. · S · Cloud
430. `ios/App/ListMore.swift:62` — Singular fehlt: „1 hidden, the next comes back …“ → bei 1 EN „1 hidden, back at 18:00“ / DE „1 ausgeblendet, kommt um 18:00 zurück“. Test. Nutzen: korrekter Satz. · S · Cloud
431. `ios/App/ListMore.swift:69` — Bei „Namen ausblenden“ heißen alle Projekte „Projekt XYZ“, alle Avatare zeigen „P“; `Avatar.letter` soll beim Platzhalter den ersten Buchstaben des Codes nehmen (Präfix EN „Project “ / DE „Projekt “ überspringen). Test. Nutzen: Avatare unterscheiden sich auch im Vorführmodus. · S · Cloud
432. `ios/App/ListMore.swift:69` — `uppercased()` macht aus „ß“ „SS“ (zwei Zeichen im Kreis); nur das erste Zeichen des Ergebnisses nehmen. Test. Nutzen: Layout hält. · S · Cloud
433. `ios/App/ListMore.swift:69` — Namen mit Präfix wie „@acme/shop-web“ oder „web-shop“ und „web-admin“ bekommen dasselbe „W“; zwei Buchstaben aus Wortanfängen („WS“, „WA“) als Option `initials(_:)`. Test. Nutzen: ähnliche Projekte unterscheidbar. · S · Cloud
434. `ios/App/ListMore.swift:93` — Zustand „sehr alt“ ist nur über die Fußzeilenfarbe erkennbar; Funktion `Freshness.note(_ level:)` → bei `.veryOld` EN „ (old)“ / DE „ (alt)“, sonst leer, mit Test; die Fußzeile hängt den Text an. Nutzen: Zustand nicht nur über Farbe. · S · Cloud
435. `ios/App/ListMore.swift:101` — `RecentSearches.add` speichert auch bei „Namen ausblenden“ echte Projektnamen; dann nicht speichern (`masked`-Parameter). Test. Nutzen: Vorführmodus dicht. · S · Cloud
436. `ios/App/ListMore.swift:102` — Nur `.whitespaces` getrimmt; `.whitespacesAndNewlines`, und mehrfache Leerzeichen zu einem zusammenfassen, damit „is:failed  x“ und „is:failed x“ nicht doppelt stehen. Test. Nutzen: saubere Liste. · S · Cloud
437. `ios/App/ListMore.swift:104` — Doppelte nur ohne Groß/Klein; auch Reihenfolge der Begriffe ignorieren („is:failed platform:render“ = „platform:render is:failed“) über sortierte Tokens. Test. Nutzen: weniger Dubletten. · S · Cloud
438. `ios/App/ListMore.swift:120` — Markdown nennt bei „Baut oder fehlgeschlagen“ nicht, ob es baut oder fehlschlug; Zusatz EN „failed“ / DE „fehlgeschlagen“ bzw. EN „building“ / DE „baut“. Test. Nutzen: Bericht ohne Rückfrage verständlich. · S · Cloud
439. `ios/App/ListMore.swift:121` — Projektnamen mit `_`, `*`, `[` werden in Markdown als Formatierung gelesen; escapen. Test. Nutzen: Namen erscheinen korrekt. · S · Cloud
440. `ios/App/ListMore.swift:114` — Markdown ohne Zeitstempel; Zeile EN „_As of 14:05_“ / DE „_Stand 14:05_“ unter der Überschrift. Test. Nutzen: Einordnung im Ticket. · S · Cloud
441. `ios/App/ListMore.swift:121` — Ohne „Namen ausblenden“ Domain als Markdown-Link `[shop-web](https://shop-web.example)`. Test. Nutzen: klickbarer Bericht. · S · Cloud
442. `ios/App/ListMore.swift:113` — `ListMarkdown.text(_, onlyChanged:)`: aktuelle Projekte auf eine Zeile EN „12 more up to date“ / DE „12 weitere aktuell“ zusammenfassen. Test. Nutzen: kurzer Bericht bei 200 Projekten. · S · Cloud
443. `ios/App/ListMore.swift:120` — Eigene Pluralbildung statt `plural(_:…)` aus Project.swift; vereinheitlichen, damit „1 Commit wartet“ überall gleich gebaut wird. Test bleibt grün. Nutzen: ein Wortlaut. · S · Cloud
444. `ios/App/ListMore.swift:133` — `QueryDescription` erklärt nicht, warum `repo:` bei „Namen ausblenden“ nichts findet; `hint(_ q: ListSearch, masked: Bool) -> String?` mit EN „Repositories are hidden while “Hide names” is on.“ / DE „Repositories sind verborgen, solange „Namen ausblenden“ an ist.“. Test. Nutzen: Grundlage für den Leerzustand. · S · Cloud
445. `ios/App/ListMore.swift:133` — Wörter werden in „…“ gesetzt, Begriffe nicht; für VoiceOver lesbarer Text: `is:failed` → „fehlgeschlagen“ (über `ListSearch.explain`). Test. Nutzen: Leerzustand vorgelesen verständlich. · S · Cloud
446. `ios/App/ListMore.swift:142` — `DomainChip` entfernt keinen Pfad und keinen Port („shop-web.example:8443/app“); bis zum ersten „/“ kürzen, Port weglassen. Test. Nutzen: kurzer Chip. · S · Cloud
447. `ios/App/ListMore.swift:142` — Punycode-Domains („xn--bcher-kva.example“) in Unicode zeigen („bücher.example“). Test. Nutzen: lesbar für Umlaut-Domains. · M · Cloud
448. `ios/App/ListMore.swift:142` — Großschreibung („Shop-Web.Example“) zu Kleinbuchstaben normalisieren. Test. Nutzen: einheitliche Chips. · S · Cloud
449. `ios/App/ListMore.swift:82` — `PendingAge.note(_ since:)` ergänzen: `.stale` → EN „waiting over a week“ / DE „wartet über eine Woche“, `.aging` → EN „waiting over a day“ / DE „wartet über einen Tag“, sonst nil; Test. Die Zeile kann das Alter so auch vorgelesen und nicht nur farbig zeigen. Nutzen: Alter verständlich für VoiceOver. · S · Cloud
450. `ios/App/Project.swift:158` — Abschnittstitel „Baut oder fehlgeschlagen“ ist lang und mischt zwei Zustände; EN „Needs attention“ / DE „Braucht Aufmerksamkeit“. Nutzen: kurz, sagt den Zweck. · S · Cloud
451. `ios/App/NotePlan.swift:70` — Pins als `Set` gespeichert (sortiert alphabetisch); für eine eigene Reihenfolge im Abschnitt „Angeheftet“ als geordnetes Array mit `move(from:to:)`. Test. Nutzen: Grundlage für Umsortieren. · S · Cloud
452. `ios/App/NotePlan.swift:74` — Pins gelöschter Projekte bleiben ewig; `Pins.prune(keeping:)`. Test. Nutzen: Pins-Zahl stimmt. · S · Cloud
453. `ios/App/NotePlan.swift:60` — `Snooze.hide(_:)` (Auswahl-Sheet) und `Snooze.hide(_:for:)` (Liste) rechnen „bis morgen“ getrennt; die alte Variante auf `SnoozeLength.tomorrow` umleiten. Test. Nutzen: ein Verhalten. · S · Cloud
454. `ios/App/NotePlan.swift:55` — `Snooze.show(_ key:)` (einzeln zurückholen) fehlt, nur `clear()` für alle; ergänzen. Test. Nutzen: Grundlage für „einzeln zeigen“. · S · Cloud

## B. Projekt-Detail, Verlauf, Build-Log, Karten (ProjectDetail, DeployHistory, RecentDeploys, EnvNames, KeyHealth, Health, Autopilot, StatusCard)


### ProjectDetail (ios/App/ProjectDetail.swift)

455. `ios/App/ProjectDetail.swift:28` — Restzeit „noch etwa 2 min“ steht außerhalb einer `TimelineView` und nutzt `Date()` im body: sie aktualisiert sich nur bei einem neuen Store-Stand. In `TimelineView(.periodic(from: .now, by: 15))` einpacken. Nutzen: Restzeit zählt wirklich herunter. · S · Mac
456. `ios/App/ProjectDetail.swift:28` — `HistoryCache.load(p.key)` liest bei jedem Neuzeichnen die Datei von der Platte; einmal in `@State` beim Erscheinen laden (`.task(id: p.key)`). Nutzen: kein Platten-Zugriff je Frame während eines Builds. · S · Mac
457. `ios/App/ProjectDetail.swift:28` — Statuszeile bei laufendem Build zusätzlich mit `ProgressView(value:)` (Anteil verstrichen/übliche Bauzeit, `BuildTime`-Fortschritt gibt es schon in Clients.swift:340) statt nur Kreisel. Nutzen: Fortschritt auf einen Blick. · M · Mac
458. `ios/App/ProjectDetail.swift:27` — Kreisel ist `accessibilityHidden`, aber der Text nennt den Zustand nicht als „läuft“: `accessibilityLabel(L("Building", "Baut") + ", " + …)` auf das HStack. Nutzen: VoiceOver hört, dass etwas läuft. · S · Mac
459. `ios/App/ProjectDetail.swift:28` — Bei Restzeit-Änderung zu „dauert länger als üblich“ einmal `AccessibilityNotification.Announcement` senden. Nutzen: Blinde Nutzer merken einen hängenden Build. · S · Mac
460. `ios/App/ProjectDetail.swift:31` — Status-Farbe `p.tint` allein trägt Information; Icon ist versteckt. Icon für VoiceOver nicht verstecken oder Zustand im Label voranstellen („Fehlgeschlagen: …“). Nutzen: Zustand ohne Farbe erkennbar. · S · Mac
461. `ios/App/ProjectDetail.swift:23` — Bei AX-Größen steht „Status“ links und der lange Zustandstext rechts gequetscht; `LabeledContent` ab `dynamicTypeSize.isAccessibilitySize` als VStack (Label oben, Wert unten) zeigen. Nutzen: kein Abschneiden bei AX5. · M · Mac
462. `ios/App/ProjectDetail.swift:34` — „Platform“ zeigt nur `rawValue`; Plattform-Logo/SF-Symbol (z. B. `triangle.fill` für Vercel, `r.square` für Render) vor den Namen setzen. Nutzen: schnelleres Erkennen bei vielen Projekten. · S · Mac
463. `ios/App/ProjectDetail.swift:36` — Zeilentitel „Git“ bei Vercel, „Auto-Deploy“ bei Render: zwei verschiedene Begriffe für dieselbe Frage. Einheitlich „Auto-deploy“ / „Auto-Deploy“ und bei Vercel im Wert „über Git verbunden“. Nutzen: ein Begriff in der ganzen App. · S · Mac
464. `ios/App/ProjectDetail.swift:37` — Text „connected: pushes can build“ / „verbunden: Pushes können bauen“ → „on (Git connected): pushes can build“ / „an (Git verbunden): Pushes können bauen“. Nutzen: Vergleichbar mit Render-Zeile „an/aus“. · S · Cloud
465. `ios/App/ProjectDetail.swift:39` — Auto-Deploy „an“ in Warnfarbe ist für Nutzer, die das bewusst wollen, ein falscher Alarm; nur warnen, wenn zugleich Build-Minuten knapp sind, sonst `.primary`. Nutzen: weniger Alarmmüdigkeit. · S · Mac
466. `ios/App/ProjectDetail.swift:39` — Farbe ist die einzige Unterscheidung an/aus außer dem Wort; für Farbenblinde Icon `bolt.fill`/`bolt.slash` vor den Wert. Nutzen: Zustand auch ohne Farbe auf einen Blick. · S · Mac
467. `ios/App/ProjectDetail.swift:42` — Repository + Branch in einem Wert („acme/shop-web · main“) bricht bei langen Namen mitten im Repo um; Branch als eigene Zeile „Branch“ / „Branch“. Nutzen: lesbar bei langen Repo-Namen und AX5. · S · Mac
468. `ios/App/ProjectDetail.swift:42` — Repo-Zeile ist nicht tippbar; als `Link` auf github.com/<repo> oder Kontextmenü „Kopieren“ / „Open on GitHub“. Nutzen: ein Tipp statt Umweg über „Öffnen“-Abschnitt. · S · Mac
469. `ios/App/ProjectDetail.swift:42` — Bei aktivem „Namen verbergen“ fehlt die Zeile ganz; stattdessen „Repository: hidden“ / „Repository: verborgen“ zeigen. Nutzen: Nutzer sieht, warum die Zeile fehlt. · S · Mac
470. `ios/App/ProjectDetail.swift:43` — Wenn `repo` und `otherHost` beide gesetzt sind, stehen zwei Zeilen „Repository“ untereinander; zweite in „Host“ / „Host“ umbenennen. Nutzen: keine doppelte Beschriftung. · S · Mac
471. `ios/App/ProjectDetail.swift:43` — Text „on \(h) (only GitHub is read)“ → „on \(h): commits are not read (GitHub only)“ / „auf \(h): Commits werden nicht gelesen (nur GitHub)“. Nutzen: sagt, was fehlt. · S · Cloud
472. `ios/App/ProjectDetail.swift:44` — Domain-Zeile ist reiner Text; als `Link` machen und Kontextmenü „Copy URL“ / „URL kopieren“. Nutzen: Seite direkt öffnen ohne Scrollen zum Öffnen-Abschnitt. · S · Mac
473. `ios/App/ProjectDetail.swift:44` — Lange Domains (preview-branch-shop-web-git-feature.example.app) werden umgebrochen; `.lineLimit(1).truncationMode(.middle)` und voller Wert per Kontextmenü. Nutzen: ruhiges Layout. · S · Mac
474. `ios/App/ProjectDetail.swift:45` — „Open pull requests“ ist reiner Wert; als `NavigationLink` zur `PullListView` machen. Nutzen: Zahl führt direkt zur Liste. · S · Mac
475. `ios/App/ProjectDetail.swift:45` — Bei `openPRsCapped` steht „100+“ ohne Erklärung; Fußnote oder `accessibilityLabel(L("more than \(n)", "mehr als \(n)"))`. Nutzen: VoiceOver liest „100 plus“ sonst falsch. · S · Mac
476. `ios/App/ProjectDetail.swift:47` — Drei getrennte `TimelineView`s (Zeilen 47, 52, 57) mit je 30-s-Takt; eine gemeinsame `TimelineView` um den Abschnitt. Nutzen: weniger Neuzeichnen, Zeiten springen gleichzeitig. · S · Mac
477. `ios/App/ProjectDetail.swift:48` — „Waiting since | 2 days ago“ / „Wartet seit | vor 2 Tagen“ liest sich holprig; Wert als Dauer „2 days“ / „2 Tagen“ (`.relative(presentation: .numeric)` ohne „vor“) und Datum im Kontextmenü. Nutzen: grammatisch korrekt. · S · Mac
478. `ios/App/ProjectDetail.swift:48` — „Wartet seit“ über 7 Tage in Warnfarbe (PendingAge gibt es schon für `is:stale`). Nutzen: alte Änderungen fallen auf. · S · Mac
479. `ios/App/ProjectDetail.swift:53` — „Live seit | vor 3 Stunden“: gleiches Grammatikproblem; Wert als Dauer und lange Tippen zeigt das genaue Datum/Uhrzeit. Nutzen: klare Aussage, genaue Zeit greifbar. · S · Mac
480. `ios/App/ProjectDetail.swift:58` — „Last build started“ steht nur bei laufendem oder fehlgeschlagenem Build; bei Erfolg „Last build finished“ / „Letzter Build fertig“ mit Dauer zeigen. Nutzen: vollständiges Bild. · M · Mac
481. `ios/App/ProjectDetail.swift:61` — `UserDefaults.standard.bool(forKey: "notify")` im body; als `@AppStorage("notify")` lesen. Nutzen: Toggle erscheint sofort, wenn Mitteilungen in den Einstellungen angehen. · S · Mac
482. `ios/App/ProjectDetail.swift:61` — Sind Mitteilungen global aus, fehlt der Schalter ganz; stattdessen Zeile „Notifications are off“ / „Mitteilungen sind aus“ mit Link in die Einstellungen. Nutzen: entdeckbar. · S · Mac
483. `ios/App/ProjectDetail.swift:62` — Schalter „Mitteilungen für dieses Projekt“ ohne Haptik; `.sensoryFeedback(.selection, trigger: mutedNotes)`. Nutzen: spürbare Bestätigung. · S · Mac
484. `ios/App/ProjectDetail.swift:62` — Projekt-Stummschaltung mit Ablauf (Snooze, IDEEN-72 A11) gibt es nur in der Liste; im Detail ein Menü „Mute for 1 hour / until tomorrow“ / „1 Stunde / bis morgen stumm“ neben dem Schalter. Nutzen: aus dem Detail heraus stumm schalten. · M · Mac
485. `ios/App/ProjectDetail.swift:65` — `mutedNotes` wird nur bei Init gelesen; wird in der Liste stumm geschaltet, zeigt das offene Detail den alten Stand. `@AppStorage`-Wrapper oder `onReceive(UserDefaults.didChangeNotification)`. Nutzen: kein widersprüchlicher Schalter. · S · Mac
486. `ios/App/ProjectDetail.swift:69` — Risiko-Bedingung (Stand < 24 h, Schlüssel aus Provider/Name/ID) als reine Funktion `AutopilotRisk.level(for:)` in eine kompilierte Datei ziehen und testen. Nutzen: testbar, Fehler im Schlüssel fallen auf. · M · Mac
487. `ios/App/ProjectDetail.swift:72` — Risiko-Text vom Mac (`rated[1]`) kommt einsprachig; Präfix „From your Mac:“ / „Vom Mac:“ voranstellen. Nutzen: klar, woher die Bewertung kommt. · S · Mac
488. `ios/App/ProjectDetail.swift:72` — Bei „Risk: high“ Zeile tippbar machen und die wartenden Commits anspringen (`ScrollViewReader`). Nutzen: Grund direkt sehen. · M · Mac
489. `ios/App/ProjectDetail.swift:76` — `fetchError` als roter Text ohne Icon und ohne „Try again“; `Label(e, systemImage: "exclamationmark.triangle")` plus Knopf „Try again“ / „Erneut versuchen“ (`store.refreshByHand()`). Nutzen: Fehler lösbar ohne Pull. · S · Mac
490. `ios/App/ProjectDetail.swift:76` — Fehlertext mit `FailureHint.hint(for:)` prüfen und bei Treffer die Fehlerhilfe verlinken (wie HintCard). Nutzen: gleiche Hilfe wie im Log. · S · Mac
491. `ios/App/ProjectDetail.swift:80` — `Text(L(…))` mit `` `deploys vercel off` ``: L liefert String, Markdown wird nicht gerendert, Backticks erscheinen wörtlich. Mit `Text(LocalizedStringKey(…))` oder `AttributedString(markdown:)` rendern. Nutzen: Befehl sauber als Code dargestellt. · S · Mac
492. `ios/App/ProjectDetail.swift:80` — Bis das gerendert wird: Backticks im Text durch Anführungszeichen ersetzen: „… or “deploys vercel off”“ / „… oder „deploys vercel off““. Nutzen: keine Rohzeichen im UI. · S · Cloud
493. `ios/App/ProjectDetail.swift:80` — Befehl `deploys vercel off` per Kontextmenü/Knopf „Copy command“ / „Befehl kopieren“ anbieten. Nutzen: am Mac einfügen. · S · Mac
494. `ios/App/ProjectDetail.swift:84` — Fallback „the branch“ / „den Branch“ in Render-Fußzeile: bei fehlendem Branch Satz ohne Branchnamen formulieren: „Every push builds …“ / „Jeder Push baut …“. Nutzen: kein Platzhalter-Gefühl. · S · Mac
495. `ios/App/ProjectDetail.swift:85` — „Build-Minuten kosten“ ohne Zahl; wenn `BuildUsage` (Clients.swift) bekannt ist, „~\(n) min this month“ / „~\(n) Min. diesen Monat“ anhängen. Nutzen: Kosten greifbar. · M · Mac
496. `ios/App/ProjectDetail.swift:88` — Stale-Hinweis „could not be read just now“ ohne Zeitpunkt; „last read 14:05“ / „zuletzt gelesen 14:05“ ergänzen. Nutzen: Alter des Stands sichtbar. · S · Mac
497. `ios/App/ProjectDetail.swift:88` — Stale-Hinweis steht klein in der Fußzeile des ersten Abschnitts; als farbiges Banner (`Label` mit `wifi.exclamationmark`) über die Liste. Nutzen: veralteter Stand fällt auf. · S · Mac
498. `ios/App/ProjectDetail.swift:89` — Text „war gerade nicht lesbar: das ist …“ → „war gerade nicht erreichbar. Gezeigt wird der zuletzt gelesene Stand.“ (Englisch: „could not be reached just now. Showing the last state read.“). Nutzen: klarer Satzbau. · S · Cloud
499. `ios/App/ProjectDetail.swift:94` — „Newest“/„Live“ zeigen Commit-Titel als Wert rechts; lange Titel brechen in schmaler Spalte über viele Zeilen. Titel unter die Beschriftung (VStack) mit `lineLimit(3)`. Nutzen: lesbar in Split View. · S · Mac
500. `ios/App/ProjectDetail.swift:94` — Beschriftung „Newest“ / „Neuester“ allein ist unklar; „Newest commit“ / „Neuester Commit“ und mit der SHA-Zeile 98 zu einer Zeile zusammenführen (Titel + Kurz-SHA). Nutzen: halb so viele Zeilen, kein Rätseln. · M · Mac
501. `ios/App/ProjectDetail.swift:95` — „Live“ wiederholt den Abschnittsnamen; „Live commit“ / „Live-Commit“ und mit Zeile 97 zusammenführen. Nutzen: konsistent mit ShaRow-Beschriftung. · S · Mac
502. `ios/App/ProjectDetail.swift:95` — Sind Live- und Neuester Commit gleich, beide Zeilen zu „Live = newest“ / „Live = neuester“ mit Häkchen zusammenfassen. Nutzen: auf einen Blick „alles live“. · S · Mac
503. `ios/App/ProjectDetail.swift:94` — Commit-Zeilen ohne Zeitangabe; `p.headAt` ist vorhanden → „· vor 2 Std.“ ergänzen. Nutzen: Alter des Commits sichtbar. · S · Mac
504. `ios/App/ProjectDetail.swift:100` — `.textSelection(.enabled)` auf dem ganzen Abschnitt verhindert auf iPad das Kontextmenü der ShaRow (Lange-Drücken wählt Text). Auf die Texte selbst beschränken. Nutzen: „Kopieren“-Menü funktioniert. · S · Mac
505. `ios/App/ProjectDetail.swift:101` — Abschnitt „Status als Bild teilen“ steht als eigener Abschnitt mitten im Inhalt; in die Toolbar (`ToolbarItem(placement: .primaryAction)` mit `ShareLink`) verschieben. Nutzen: Standardort für Teilen, weniger Scrollen. · S · Mac
506. `ios/App/ProjectDetail.swift:101` — In der Demo fehlt das Teilen ganz; für Screenshots/App-Store-Bilder erlauben (Demo-Daten sind erfunden). Nutzen: Demo zeigt die Funktion. · S · Mac
507. `ios/App/ProjectDetail.swift:102` — Teilen-Bild ohne Alternativtext; zusätzlich den Status als Text (`Transferable` mit Bild + `p.shownName + ": " + p.stateText`) anbieten. Nutzen: Empfänger mit Screenreader. · M · Mac
508. `ios/App/ProjectDetail.swift:104` — „Warum nicht live?“ steht unter den Commits; vor die Commit-Liste direkt nach Status rücken, wenn `p.changed`. Nutzen: Antwort auf die wichtigste Frage zuerst. · S · Mac
509. `ios/App/ProjectDetail.swift:104` — „Warum nicht live?“ ohne Handlung; passenden Knopf anfügen (bei failed „Log öffnen“, bei Auto-Deploy aus „Deploy …“, bei paused „Fortsetzen …“). Nutzen: nächster Schritt mit einem Tipp. · M · Mac
510. `ios/App/ProjectDetail.swift:104` — Icon `questionmark.circle` passt nicht zur Antwort; `info.circle` und Farbe je Grund. Nutzen: Bildsprache stimmt. · S · Mac
511. `ios/App/ProjectDetail.swift:107` — „3 authors: a, b, c“ zeigt höchstens drei Namen ohne Rest; bei mehr „+2“ / „+2“ anhängen. Nutzen: Zahl und Liste passen zusammen. · S · Mac
512. `ios/App/ProjectDetail.swift:107` — Bei genau einem Autor fehlt die Zeile; „by Alex“ / „von Alex“ zeigen. Nutzen: auch Einzelautor sichtbar. · S · Mac
513. `ios/App/ProjectDetail.swift:108` — Diff-Zeile „12 files, +340 −58“: VoiceOver liest „plus 340 minus 58“ ohne Bedeutung; `accessibilityLabel(L("12 files, 340 lines added, 58 removed", "12 Dateien, 340 Zeilen hinzugefügt, 58 entfernt"))`. Nutzen: verständlich vorgelesen. · S · Mac
514. `ios/App/PendingInfo.swift:27` — Zusätzlich `diffSpoken` (lange Form für VoiceOver) als reine Eigenschaft mit Test. Nutzen: Grundlage für den Punkt davor, ohne Xcode testbar. · S · Cloud
515. `ios/App/ProjectDetail.swift:108` — +/− farbig (grün/rot mit `Color.successText`/`errorText`) wie auf GitHub. Nutzen: schneller erfassbar. · S · Mac
516. `ios/App/ProjectDetail.swift:110` — `ForEach(… id: \.offset)` für Commits: beim Nachladen springen Zeilen-Animationen; eigene ID (Titel+Zeit oder SHA). Nutzen: stabile Animation. · S · Mac
517. `ios/App/PendingInfo.swift:7` — `Commit` bekommt `sha` (aus `$0.str("sha")` in parse) als optionales Feld. Nutzen: Grundlage für Links und stabile IDs, testbar. · S · Cloud
518. `ios/App/ProjectDetail.swift:111` — Jeder wartende Commit tippbar → GitHub-Commitseite (braucht sha aus dem Punkt davor). Nutzen: Änderung ansehen mit einem Tipp. · S · Mac
519. `ios/App/ProjectDetail.swift:111` — Kontextmenü je Commit: „Copy title“ / „Titel kopieren“, „Copy SHA“ / „SHA kopieren“. Nutzen: schnell in Chat oder Ticket. · S · Mac
520. `ios/App/ProjectDetail.swift:111` — Commit-VStack ohne `accessibilityElement(children: .combine)`: VoiceOver liest Titel und Autor als zwei Elemente. Kombinieren. Nutzen: ein Wisch je Commit. · S · Mac
521. `ios/App/ProjectDetail.swift:112` — Lange Commit-Titel (über 100 Zeichen) ohne Grenze; `lineLimit(2)` mit Aufklappen per Tipp. Nutzen: Liste bleibt überschaubar. · S · Mac
522. `ios/App/ProjectDetail.swift:112` — Konventionelle Präfixe (feat:, fix:, chore:) als kleines Etikett/Farbe darstellen. Nutzen: Art der Änderung auf einen Blick. · M · Mac
523. `ios/App/ProjectDetail.swift:113` — Commit-Zeit `relative($0)` ohne TimelineView, veraltet in offener Ansicht; mit der gemeinsamen TimelineView aktualisieren. Nutzen: Zeiten stimmen. · S · Mac
524. `ios/App/PendingInfo.swift:20` — Unbekannter Autor wird als „?“ gezeigt; `L("unknown", "unbekannt")`. Nutzen: kein Fragezeichen im UI und in VoiceOver. · S · Cloud
525. `ios/App/PendingInfo.swift:20` — Co-Autoren aus „Co-authored-by:“-Zeilen der Commit-Nachricht in `authors` mitzählen. Nutzen: Autorenzahl ehrlich bei Pair-Commits. · M · Cloud
526. `ios/App/ProjectDetail.swift:117` — Fallback-Liste ohne Autor/Zeit: Fußzeile „Details need GitHub access“ / „Details brauchen Zugriff auf GitHub“. Nutzen: Nutzer weiß, warum es weniger zeigt. · S · Mac
527. `ios/App/ProjectDetail.swift:120` — Header-HStack mit Teilen-Symbol: Header-Text wird in Großbuchstaben gesetzt und das Symbol ist kleiner als 44 pt. Teilen als Zeile „Share release notes“ / „Release-Notes teilen“ unten im Abschnitt oder `.frame(minWidth: 44, minHeight: 44)`. Nutzen: treffsicher. · S · Mac
528. `ios/App/ProjectDetail.swift:121` — Header „Goes live with the next deploy“ ohne Zahl; „\(n) commits go live with the next deploy“ / „\(n) Commits gehen mit dem nächsten Deploy live“ (mit `plural`). Nutzen: Umfang sofort sichtbar. · S · Mac
529. `ios/App/ProjectDetail.swift:124` — Release-Notes-Text ohne Überschrift/Sprache und ohne Autoren; Format „shop-web – 5 changes\n- feat: … (Alex)“ als reine Funktion `ReleaseNotes.text(name:info:)` mit Test. Nutzen: brauchbarere Notizen, testbar. · M · Mac
530. `ios/App/ProjectDetail.swift:124` — Release-Notes zusätzlich als Markdown-Liste mit Kurz-SHAs (Menü „As plain text / As Markdown“). Nutzen: direkt in PR-Beschreibung oder Chat. · M · Mac
531. `ios/App/ProjectDetail.swift:128` — `RiskHint.hints` wird im Footer bei jedem Neuzeichnen berechnet; einmal pro `p` in einer lokalen `let` vor der Section. Nutzen: weniger Arbeit. · S · Mac
532. `ios/App/ProjectDetail.swift:130` — Alle Risiko-Hinweise in einem Label mit Leerzeichen verbunden; je Hinweis eigene Zeile mit eigenem Icon (Datenbank, Schlüssel, Stapel). Nutzen: lesbar, VoiceOver kann einzeln springen. · S · Mac
533. `ios/App/ProjectDetail.swift:130` — Risiko-Hinweise stehen in der Fußzeile, also unter allen Commits; bei 20 Commits außer Sicht. In den Kopf des Abschnitts holen. Nutzen: Warnung vor dem Deploy sichtbar. · S · Mac
534. `ios/App/DeployInsight.swift:14` — Migrations-Erkennung findet „migrate“, „schema“, „alter table“; „drop table“, „prisma migrate“, „db:migrate“ und „knex“ ergänzen (Test mit Beispieltiteln). Nutzen: weniger übersehene Migrationen. · S · Cloud
535. `ios/App/DeployInsight.swift:15` — Env-Erkennung findet „secret“ auch in „secretary-page“; Wortgrenzen nutzen und „config var“, „api key“ ergänzen. Nutzen: weniger Fehlalarme. · S · Cloud
536. `ios/App/DeployInsight.swift:16` — Revert-Erkennung nur bei `hasPrefix("revert")`; GitHubs „Revert \"…\"“ passt, aber „rollback:“ und „undo“ nicht. Ergänzen. Nutzen: mehr echte Treffer. · S · Cloud
537. `ios/App/DeployInsight.swift:9` — Neuer Hinweis „dependency upgrade“ (Titel mit „bump“, „upgrade“, „deps“, Renovate/Dependabot-Muster). Text: „A title upgrades dependencies.“ / „Ein Titel aktualisiert Abhängigkeiten.“ Nutzen: häufige Bruchursache sichtbar. · S · Cloud
538. `ios/App/DeployInsight.swift:9` — Neuer Hinweis „breaking“ (Titel mit „BREAKING CHANGE“ oder `feat!:`). Text: „A title marks a breaking change.“ / „Ein Titel kennzeichnet eine inkompatible Änderung.“ Nutzen: Conventional-Commits ernst genommen. · S · Cloud
539. `ios/App/DeployInsight.swift:24` — „check the database first“ → „check that the database is migrated first“ / „erst prüfen, ob die Datenbank migriert ist“. Nutzen: konkreter Schritt. · S · Cloud
540. `ios/App/ProjectDetail.swift:133` — „Newest first; 12 older not shown.“ ohne Weg dahin; daneben Link „Show all on GitHub“ / „Alle auf GitHub zeigen“ (compare-URL aus Zeile 271). Nutzen: ältere Commits erreichbar. · S · Mac
541. `ios/App/ProjectDetail.swift:133` — Text: „1 older not shown“ ist im Englischen ok, im Deutschen „1 ältere nicht gezeigt“ holprig; mit `plural` „1 älterer Commit nicht gezeigt“ / „12 ältere Commits nicht gezeigt“. Nutzen: korrekte Grammatik. · S · Mac
542. `ios/App/ProjectDetail.swift:139` — „Last own deploy“ zeigt relative Zeit `.abbreviated`, sonst überall `.named` über `relative()`; vereinheitlichen. Nutzen: ein Zeitformat in der App. · S · Mac
543. `ios/App/ProjectDetail.swift:142` — Fehlerfarbe `Color.red` statt `Color.errorText` (Kontrast 4,5:1 in Hell/Dunkel). Nutzen: lesbar im Hellmodus. · S · Mac
544. `ios/App/ProjectDetail.swift:139` — „Letzter eigener Deploy“ ist nicht tippbar; als NavigationLink zum Log dieses Deploys. Nutzen: eigenes Ergebnis prüfen. · M · Mac
545. `ios/App/ProjectDetail.swift:137` — Abschnitt „Deploys“ enthält auch Variablen, PRs und Vorschauen; umbenennen in „More“ / „Mehr“ oder zwei Abschnitte „Deploys“ und „Project“ / „Projekt“. Nutzen: Struktur stimmt mit Inhalt. · S · Mac
546. `ios/App/ProjectDetail.swift:145` — Log-Link „Why it failed (log)“ steht im Deploys-Abschnitt unten; bei `p.failed` als erste Zeile direkt unter Status (rot) zeigen. Nutzen: wichtigste Handlung oben. · S · Mac
547. `ios/App/ProjectDetail.swift:146` — Link-Text um die wahrscheinliche Ursache ergänzen, wenn `CauseMemo` sie kennt: „Out of memory – open log“ / „Kein Speicher – Log öffnen“. Nutzen: Ursache ohne Öffnen. · M · Mac
548. `ios/App/ProjectDetail.swift:146` — Auch für nicht fehlgeschlagene Projekte einen Link „Build log“ / „Build-Log“ des letzten Deploys anbieten (Warnungen prüfen). Nutzen: Log immer erreichbar. · S · Mac
549. `ios/App/ProjectDetail.swift:149` — „History“-Link ohne Vorschau; letzte drei Zustände als farbige Punkte rechts (`HistoryCache.load`). Nutzen: Trend sichtbar ohne Öffnen. · M · Mac
550. `ios/App/ProjectDetail.swift:152` — Variablen-Link ohne Hinweis; wenn `HistoryInsight.recentEnvChanges` Treffer im Cache hat, Badge „changed recently“ / „kürzlich geändert“. Nutzen: häufige Fehlerursache sichtbar. · M · Mac
551. `ios/App/ProjectDetail.swift:153` — Link heißt „Environment variables“, Zielansicht „Variables“; Titel angleichen. Nutzen: Orientierung. · S · Mac
552. `ios/App/ProjectDetail.swift:156` — PR-Link ohne Zahl; `badge(p.openPRs ?? 0)`. Nutzen: Zahl am Ziel. · S · Mac
553. `ios/App/ProjectDetail.swift:155` — PR-Link fehlt ganz, wenn Branch unbekannt; stattdessen deaktiviert mit Grund „Branch unknown“ / „Branch unbekannt“. Nutzen: Nutzer versteht das Fehlen. · S · Mac
554. `ios/App/ProjectDetail.swift:161` — „Previews“-Link nur Vercel; bei Render Preview-Environments (PR-Previews) prüfen, sonst Fußnote. Nutzen: Gleichbehandlung erklärt. · S · Mac
555. `ios/App/ProjectDetail.swift:166` — `NoteSection` steht zwischen Deploys und Öffnen; Notizen mit Inhalt höher (nach Status), leere unten. Nutzen: wichtige Notiz („nicht vor Freitag deployen“) sichtbar. · S · Mac
556. `ios/App/ProjectDetail.swift:168` — Öffnen-Links ohne Symbole; je Link Icon (globe, rectangle.on.rectangle, ladybug, arrow.triangle.branch) und `arrow.up.right` als Hinweis „verlässt die App“. Nutzen: schneller erfassbar. · S · Mac
557. `ios/App/ProjectDetail.swift:168` — `ForEach(links, id: \.1)` nutzt die URL als ID; doppelte URLs (Domain = Dashboard) würden kollidieren. Index oder Titel nehmen. Nutzen: kein SwiftUI-Fehler. · S · Mac
558. `ios/App/ProjectDetail.swift:168` — Kontextmenü je Link: „Copy link“ / „Link kopieren“ und „Share“ / „Teilen“. Nutzen: Link weitergeben ohne Öffnen. · S · Mac
559. `ios/App/ProjectDetail.swift:168` — Links öffnen Safari außerhalb der App; Dashboard/GitHub in `SFSafariViewController` öffnen (Einstellung). Nutzen: man bleibt im Kontext. · M · Mac
560. `ios/App/ProjectDetail.swift:170` — Aktions-Abschnitt (Deploy, Rollback) ganz unten: bei vielen Commits muss man weit scrollen. Auf iPhone eine `safeAreaInset(edge: .bottom)`-Leiste mit „Deploy …“, auf iPad Toolbar-Knöpfe. Nutzen: Hauptaktion immer erreichbar, Face ID bleibt. · M · Mac
561. `ios/App/ProjectDetail.swift:174` — Deploy-Text „Deploy the newest commit …“ nennt den Commit nicht; Kurz-SHA anhängen „Deploy a1b2c3d …“ / „a1b2c3d deployen …“. Nutzen: klar, was live geht. · S · Mac
562. `ios/App/ProjectDetail.swift:174` — Text bei Fehler „Deploy again …“ deployt den neuesten Commit, nicht den fehlgeschlagenen; „Deploy the newest commit again …“ / „Neuesten Commit erneut deployen …“. Nutzen: keine falsche Erwartung. · S · Cloud
563. `ios/App/ProjectDetail.swift:177` — Deaktivierter Deploy-Knopf erklärt sich nur in der Fußzeile; `accessibilityHint(p.deployBlocked(…) ?? "")`. Nutzen: VoiceOver hört den Grund am Knopf. · S · Mac
564. `ios/App/ProjectDetail.swift:177` — Ist nichts zu deployen (`!p.changed`), Deploy-Text „Deploy again (nothing new) …“ / „Erneut deployen (nichts Neues) …“. Nutzen: kein unnötiger Build. · S · Mac
565. `ios/App/ProjectDetail.swift:180` — „Follow the build“ hat keinen Zustand; nach Tipp zu „Following“ / „Wird verfolgt“ mit Häkchen wechseln und deaktivieren. Nutzen: kein doppeltes Antippen. · S · Mac
566. `ios/App/ProjectDetail.swift:180` — Haptik `.sensoryFeedback(.success)` beim Start des Folgens. Nutzen: spürbare Bestätigung. · S · Mac
567. `ios/App/ProjectDetail.swift:182` — Bedingung für „Cancel the build“ in eine Eigenschaft `canCancel` (PhoneStore oder PhoneProject) ziehen und testen. Nutzen: lesbar und testbar. · S · Mac
568. `ios/App/ProjectDetail.swift:183` — Abbrechen-Knopf ohne Offline-Prüfung; `.disabled(store.offline)` wie die anderen. Nutzen: kein Face-ID-Dialog, der dann scheitert. · S · Mac
569. `ios/App/ProjectDetail.swift:187` — „Roll back …“ ohne Ziel; das Ziel (Kurz-SHA, Alter) im Knopf zeigen, sobald `rollbackTarget` bekannt ist: „Roll back to a1b2c3d (2 days) …“. Nutzen: klar, wohin. · M · Mac
570. `ios/App/ProjectDetail.swift:192` — Kreisel beim Suchen des Rollback-Ziels ohne Label; `accessibilityLabel(L("Finding the deploy to go back to", "Suche den Deploy zum Zurückgehen"))`. Nutzen: VoiceOver erklärt das Warten. · S · Mac
571. `ios/App/ProjectDetail.swift:195` — Rollback deaktiviert ohne Grund am Knopf (Fußzeile nennt nur Deploy-Gründe); Grund in Fußzeile ergänzen: „Roll back is off: …“ / „Zurückrollen ist aus: …“. Nutzen: kein Rätselraten. · S · Mac
572. `ios/App/ProjectDetail.swift:198` — Render-Knöpfe (Neu starten, Pausieren) deaktiviert ohne Grund; Fußzeile „Service actions are off while a build runs“ / „Dienst-Aktionen sind aus, solange ein Build läuft“. Nutzen: Grund sichtbar. · S · Mac
573. `ios/App/ProjectDetail.swift:197` — „Pause the service …“ (destruktiv) und „Restart …“ stehen direkt unter Deploy/Rollback; in eigenen Abschnitt „Service“ / „Dienst“ trennen. Nutzen: weniger Fehlgriffe. · S · Mac
574. `ios/App/ProjectDetail.swift:201` — Auto-Deploy-Schalter als Knopf mit „…“ zwischen Aktionen; besser als `Toggle` in der Status-Zeile 36 (mit gleichem Bestätigungsdialog). Nutzen: Einstellung dort, wo sie angezeigt wird. · M · Mac
575. `ios/App/ProjectDetail.swift:205` — Auto-Deploy-Knopf bei Vercel fehlt ganz (nur Fußzeilen-Hinweis); deaktivierten Knopf mit Hinweis „Mac app only“ / „Nur in der Mac-App“ zeigen. Nutzen: Funktion auffindbar. · S · Mac
576. `ios/App/ProjectDetail.swift:208` — `store.unlockName` erzeugt bei jedem Neuzeichnen einen `LAContext`; einmal im Store cachen. Nutzen: weniger Arbeit im body. · S · Mac
577. `ios/App/ProjectDetail.swift:213` — Fußzeile nennt Deploy, Abbruch, Rollback; Pausieren, Neustart und Auto-Deploy fragen auch nach Face ID (PhoneStore.swift:777). Text: „Each deploy, cancel, rollback and service change asks for …“ / „Jeder Deploy, Abbruch, jedes Zurückrollen und jede Dienständerung fragt nach …“. Nutzen: vollständige Auskunft. · S · Cloud
578. `ios/App/ProjectDetail.swift:214` — „fragt nach dem Gerätecode“: Wenn biometrisch nichts eingerichtet ist, Hinweis „Set up Face ID in Settings for faster confirmation“ / „Face ID in den Einstellungen einrichten geht schneller“. Nutzen: Hilfe statt Code tippen. · S · Mac
579. `ios/App/ProjectDetail.swift:218` — Lange Projektnamen werden im großen Titel abgeschnitten; `.navigationBarTitleDisplayMode(.inline)` bei Namen über 20 Zeichen oder `toolbar { ToolbarItem(placement: .principal) }` mit zwei Zeilen. Nutzen: Name vollständig. · S · Mac
580. `ios/App/ProjectDetail.swift:218` — Untertitel mit Plattform und Zustand (iOS 17 `.toolbarTitleMenu` oder principal-VStack). Nutzen: Kontext beim Scrollen. · M · Mac
581. `ios/App/ProjectDetail.swift:218` — `toolbarTitleMenu` mit „Copy name“, „Open dashboard“, „Share status“. Nutzen: schnelle Aktionen vom Titel. · M · Mac
582. `ios/App/ProjectDetail.swift:219` — Pull-to-refresh lädt alle Projekte; im Detail nur dieses Projekt neu lesen (schneller, weniger API-Limit). Nutzen: Tempo, weniger Rate-Limit. · M · Mac
583. `ios/App/ProjectDetail.swift:219` — Nach dem Aktualisieren Haptik `.sensoryFeedback(.success)` und bei Fehler `.error`. Nutzen: Ergebnis spürbar. · S · Mac
584. `ios/App/ProjectDetail.swift:219` — iPad mit Tastatur: ⌘R lädt nur das offene Projekt (Asks hat ⌘R für alle). Nutzen: Shortcut im Kontext. · S · Mac
585. `ios/App/ProjectDetail.swift:219` — Tastaturkürzel im Detail ergänzen: ⌘L Log öffnen, ⌘Y Verlauf, ⌘⇧C Live-SHA kopieren, ⌘O Domain öffnen. Nutzen: iPad mit Tastatur bedienbar. · M · Mac
586. `ios/App/ProjectDetail.swift:221` — Handoff-Titel `p.shownName` ohne Zustand; `a.title = p.shownName + " – " + p.stateText`. Nutzen: Mac zeigt, was los ist. · S · Mac
587. `ios/App/ProjectDetail.swift:234` — `StatusCard.image` wird bei jeder Zustandsänderung neu gerendert (ImageRenderer, Scale 3) auch wenn niemand teilt; erst beim Tippen auf Teilen erzeugen (`ShareLink(item:)` mit `Transferable`-Proxy). Nutzen: weniger Arbeit, Akku. · M · Mac
588. `ios/App/ProjectDetail.swift:234` — `task(id:)` aktualisiert das Bild nicht bei Änderung von `liveAt`; ID um `p.liveAt` ergänzen. Nutzen: Bild zeigt aktuelle Zeit. · S · Mac
589. `ios/App/ProjectDetail.swift:235` — Bestätigung „Restart the service?“ nennt das Projekt nicht; „Restart shop-web?“ / „shop-web neu starten?“. Nutzen: kein Irrtum bei mehreren Diensten. · S · Mac
590. `ios/App/ProjectDetail.swift:235` — Titel wird per `replacingOccurrences(" …", "?")` gebaut: Sprachabhängige Zeichenkette-Bastelei; eigene `confirmTitle`-Eigenschaft in `RenderAction` (ClientRender.swift, kompiliert) mit `L`. Nutzen: sauberer Text, testbar. · S · Cloud
591. `ios/App/ProjectDetail.swift:237` — Bestätigungsknopf „Restart the service“ (ohne „…“) wiederholt den Titel; kürzer „Restart“ / „Neu starten“. Nutzen: knapper Dialog. · S · Cloud
592. `ios/App/ProjectDetail.swift:242` — Pausieren-Meldung „The service stops answering until it is resumed.“ ergänzen um „Visitors get an error page.“ / „Besucher sehen eine Fehlerseite.“ Nutzen: Folgen klar. · S · Cloud
593. `ios/App/ProjectDetail.swift:243` — Neustart-Meldung um „It may be unreachable for a few seconds.“ / „Er kann ein paar Sekunden nicht erreichbar sein.“ ergänzen. Nutzen: ehrliche Erwartung. · S · Cloud
594. `ios/App/ProjectDetail.swift:249` — Einschalten-Knopf im Auto-Deploy-Dialog nennt die Folge nicht; Knopftext „Turn on (every push builds)“ / „Einschalten (jeder Push baut)“. Nutzen: Folge direkt am Knopf. · S · Mac
595. `ios/App/ProjectDetail.swift:253` — „(On Commit)“ ist Render-Fachbegriff ohne Erklärung; streichen oder „(Render: On Commit)“. Nutzen: verständlich. · S · Cloud
596. `ios/App/ProjectDetail.swift:252` — „Diese Einstellung spart Build-Minuten.“ → „So sparst du Build-Minuten.“ Nutzen: natürlicheres Deutsch. · S · Cloud
597. `ios/App/ProjectDetail.swift:256` — Nach erfolgreichem Abbruch Ansage „Build canceled“ / „Build abgebrochen“ (Announcement) und Haptik. Nutzen: Rückmeldung ohne hinzusehen. · S · Mac
598. `ios/App/ProjectDetail.swift:259` — Abbruch-Meldung ergänzen: „Build minutes used so far still count.“ / „Bisher verbrauchte Build-Minuten zählen trotzdem.“ Nutzen: Kostenwissen. · S · Cloud
599. `ios/App/ProjectDetail.swift:265` — Domain-Link mit `"https://" + d` ohne Prüfung, ob d schon ein Schema hat; `URL(string:)` mit `URLComponents` bauen. Nutzen: keine kaputten Links „https://https://…“. · S · Mac
600. `ios/App/ProjectDetail.swift:266` — „Open in the Vercel dashboard“ → kürzer „Vercel dashboard“ / „Vercel-Dashboard“ mit Pfeil-Icon (der Abschnitt heißt schon „Open“). Nutzen: kürzere Zeilen bei AX5. · S · Cloud
601. `ios/App/ProjectDetail.swift:269` — „Note an idea as a GitHub issue“ → „New GitHub issue“ / „Neues GitHub-Issue“; das Wort „Idee“ engt unnötig ein (auch Bugs). Nutzen: klarer Zweck. · S · Cloud
602. `ios/App/ProjectDetail.swift:269` — Issue-Link mit vorbefülltem Titel `?title=` (Projektname) und Label `?labels=`; ohne Commit-Text. Nutzen: schneller erfassen. · S · Mac
603. `ios/App/ProjectDetail.swift:272` — „What waits, on GitHub“ → „Compare live with newest on GitHub“ / „Live mit Neuestem vergleichen (GitHub)“. Nutzen: sagt, was die Seite zeigt. · S · Cloud
604. `ios/App/ProjectDetail.swift:270` — Link „Live commit on GitHub“ / „Live-Commit auf GitHub“ fehlt (nur Neuester). Ergänzen, wenn liveSha ≠ headSha. Nutzen: beide Stände prüfbar. · S · Mac
605. `ios/App/ProjectDetail.swift:274` — Link „Actions on GitHub“ / „Actions auf GitHub“ (`/actions?query=branch:…`) ergänzen. Nutzen: CI-Status beim Fehlschlag prüfen. · S · Mac
606. `ios/App/ProjectDetail.swift:21` — Kein leerer/ladender Zustand: Wurde das Projekt gerade entfernt (Liste neu gelesen), zeigt das Detail den alten Stand weiter; `ContentUnavailableView` „This project is no longer listed“ / „Dieses Projekt ist nicht mehr gelistet“. Nutzen: keine Geister-Ansicht auf iPad. · M · Mac
607. `ios/App/ProjectDetail.swift:11` — `let project` ist eine Momentaufnahme; wie in DeployHistoryView `current` aus `store.projects` lesen, damit Zustand nach Refresh stimmt. Nutzen: Detail zeigt Live-Stand. · M · Mac
608. `ios/App/ProjectDetail.swift:21` — Offline: kein Hinweis im Detail selbst; oben Banner „Offline – last state from 14:05“ / „Offline – Stand von 14:05“. Nutzen: Zustand klar. · S · Mac
609. `ios/App/ProjectDetail.swift:21` — iPad Querformat: Liste nutzt nur eine Spalte; ab `horizontalSizeClass == .regular` Status und Commits nebeneinander (`Grid` in zwei Spalten). Nutzen: Platz auf iPad genutzt. · L · Mac
610. `ios/App/ProjectDetail.swift:21` — `.listStyle(.insetGrouped)` explizit setzen, damit iPad-Split-View und iPhone gleich aussehen. Nutzen: konsistentes Layout. · S · Mac
611. `ios/App/ProjectDetail.swift:21` — Rotor für VoiceOver: Abschnitte haben Header, aber kein `accessibilityRotor("Actions")` für die Knöpfe Deploy/Rollback/Abbrechen. Nutzen: Aktionen direkt anspringen. · M · Mac
612. `ios/App/ProjectDetail.swift:21` — Beim Zustandswechsel (Build fertig/fehlgeschlagen) im offenen Detail Ansage per `AccessibilityNotification.Announcement`. Nutzen: Ergebnis hörbar. · S · Mac
613. `ios/App/ProjectDetail.swift:21` — Beim Zustandswechsel zu „live“ kurze Hervorhebung der Statuszeile (ohne Animation bei Reduce Motion). Nutzen: Änderung sichtbar. · S · Mac
614. `ios/App/ProjectDetail.swift:172` — Deploy-Knopf auch per Siri/Kurzbefehl-Vorschlag (`.userActivity` „Deploy shop-web“) schlagen, bestätigt weiter in der App mit Face ID. Nutzen: schneller wiederkehrender Ablauf. · M · Mac
615. `ios/App/ProjectDetail.swift:45` — Offene PRs und wartende Commits doppeln sich mit der Liste; Zeile „Waiting commits“ / „Wartende Commits“ mit Zahl im Status-Abschnitt fehlt (Zahl nur im Header weiter unten). Ergänzen. Nutzen: Übersicht oben. · S · Mac
616. `ios/App/ProjectDetail.swift:56` — Bei fehlgeschlagenem Build zusätzlich „Failing for“ / „Fehlerhaft seit“ aus `PhoneHealth.outages` (since). Nutzen: Dringlichkeit klar. · S · Mac
617. `ios/App/ProjectDetail.swift:44` — Domain-Zeile bei mehreren Domains nur eine; „+2“ mit Liste im Kontextmenü, wenn Anbieter mehrere nennt. Nutzen: vollständig. · M · Mac
618. `ios/App/ProjectDetail.swift:76` — Fehlertext als `.textSelection(.enabled)`, damit er kopiert werden kann. Nutzen: Fehler weitergeben. · S · Mac
619. `ios/App/ProjectDetail.swift:104` — `whyNotLive` und `deployBlocked` (Fußzeile 210) können denselben Grund zweimal sagen (z. B. „Dienst pausiert“); in der Fußzeile nur zeigen, wenn verschieden. Nutzen: keine Doppelung. · S · Mac
620. `ios/App/DeployInsight.swift:132` — `whyNotLive` bei failed: „Fix the cause, then deploy again.“ → „Open the log for the cause, fix it, then deploy again.“ / „Ursache im Log ansehen, beheben, dann neu deployen.“ Nutzen: nennt den Weg. · S · Cloud
621. `ios/App/DeployInsight.swift:134` — Auto-Deploy-Erklärung ist 2 Sätze lang mit Klammern; kürzen: „Auto-deploy is on, but no build was seen for the newest commit. An ignored build step may have skipped it.“ / „Auto-Deploy ist an, aber für den neuesten Commit gab es keinen Build. Ein übersprungener Build-Schritt kann der Grund sein.“ Nutzen: lesbar bei AX5. · S · Cloud
622. `ios/App/DeployInsight.swift:132` — Paused-Text „The service is paused.“ um Handlung ergänzen: „Resume it to deploy.“ / „Zum Deployen erst fortsetzen.“ Nutzen: nächster Schritt. · S · Cloud
623. `ios/App/DeployInsight.swift:139` — Neue Funktion `DeployPlan.eta(records:now:)` „ready around 14:12“ / „fertig gegen 14:12“ für die Statuszeile. Nutzen: Uhrzeit statt Dauer, testbar. · S · Cloud
624. `ios/App/ProjectDetail.swift:28` — Statuszeile nutzt die neue Uhrzeit-Schätzung („fertig gegen 14:12“) statt nur „noch etwa 2 min“, wenn Restzeit > 5 min. Nutzen: plant besser. · S · Mac
625. `ios/App/ProjectDetail.swift:94` — Commit-Titel können Kunden- oder Projektnamen enthalten; bei „Namen verbergen“ auch die Titel der Zeilen 94/95 und der wartenden Commits ausblenden. Nutzen: Datenschutz beim Vorzeigen. · S · Mac
626. `ios/App/ProjectDetail.swift:107` — Autoren-Namen bei „Namen verbergen“ ebenfalls maskieren. Nutzen: Screenshots ohne Personennamen. · S · Mac
627. `ios/App/ProjectDetail.swift:166` — `.id(p.key)` an NoteSection: Wechsel des Projekts in Split View verliert ungespeicherte Notiz; vor Wechsel speichern (onDisappear). Nutzen: kein Datenverlust auf iPad. · M · Mac
628. `ios/App/ProjectDetail.swift:18` — Ganze Ansicht ist ein langer body (260 Zeilen); in Unteransichten `StatusSection`, `CommitsSection`, `ActionsSection` teilen. Nutzen: schnelleres Neuzeichnen, wartbar. · M · Mac
629. `ios/App/ProjectDetail.swift:186` — Nach Tipp auf „Abbrechen …“ Bestätigungsdialog: Haptik `.warning` beim Öffnen. Nutzen: Gefahr spürbar. · S · Mac
630. `ios/App/ProjectDetail.swift:249` — Nach Umschalten Auto-Deploy Toast/Ansage „Auto-deploy off“ / „Auto-Deploy aus“. Nutzen: Ergebnis bestätigt. · S · Mac
631. `ios/App/ProjectDetail.swift:238` — Nach Pausieren „Undo“-Angebot (Fortsetzen mit erneuter Face ID) im Toast. Nutzen: schneller zurück bei Fehlgriff. · M · Mac
632. `ios/App/ProjectDetail.swift:62` — Schalter-Text „Notifications for this project“ ist lang; bei AX5 umbricht er unter den Schalter. Kürzer „Notifications“ / „Mitteilungen“ (Kontext ist das Projekt). Nutzen: weniger Umbruch. · S · Cloud
633. `ios/App/ProjectDetail.swift:58` — „Letzter Build gestartet“ → „Letzter Build begann“ ist kürzer; oder Englisch „Last build began“. Nutzen: kürzer bei AX5. · S · Cloud
634. `ios/App/ProjectDetail.swift:45` — „Offene Pull Requests“ → „Offene PRs“ (kürzer, im Rest der App üblich). Nutzen: passt in eine Zeile. · S · Cloud
635. `ios/App/ProjectDetail.swift:174` — Deploy-Knopf zeigt kein Icon für den Zustand „läuft schon“; während `busy` Kreisel statt Flugzeug. Nutzen: Zustand am Knopf. · S · Mac
636. `ios/App/ProjectDetail.swift:174` — Deploy-Knopf in Akzentfarbe/`.borderedProminent` hervorheben; aktuell sieht er aus wie eine normale Zeile. Nutzen: Hauptaktion erkennbar. · S · Mac
637. `ios/App/ProjectDetail.swift:191` — Rollback-Knopf ist rot wie „Abbrechen“; Reihenfolge Deploy, Folgen, Abbrechen, Rollback, Dienst wechselt je Zustand; feste Reihenfolge und Trenner. Nutzen: Muskelgedächtnis. · S · Mac
638. `ios/App/ProjectDetail.swift:213` — Fußzeile wiederholt sich bei jedem Projekt; nur einmal zeigen (gemerkt per `@AppStorage("seenDeployFooter")`) oder als Info-Knopf. Nutzen: weniger Text. · S · Mac
639. `ios/App/ProjectDetail.swift:221` — Bei „Namen verbergen“ ist Handoff aus; Handoff mit Ersatznamen erlauben (Projekt-Key ist kein Name). Nutzen: Funktion bleibt. · S · Mac
640. `ios/App/ProjectDetail.swift:124` — ShareLink im Header ohne `.buttonStyle(.borderless)`: in manchen iOS-Versionen löst Tipp auf Header nichts aus. Stil setzen. Nutzen: zuverlässig. · S · Mac
641. `ios/App/ProjectDetail.swift:117` — Fallback-Titel-Liste ohne `.textSelection`; Titel kopierbar machen. Nutzen: in Ticket übernehmen. · S · Mac
642. `ios/App/ProjectDetail.swift:42` — Repository-Wert bei AX5 ohne `lineLimit`; wird bei sehr langen Repos 4-zeilig. `.lineLimit(2).truncationMode(.middle)`. Nutzen: kompakter. · S · Mac
643. `ios/App/ProjectDetail.swift:34` — „Plattform“-Zeile und Typ (Web Service, Static Site, Cron Job bei Render: `p.kind`) zusammen zeigen. Nutzen: Typ erklärt, warum Deploy anders ist. · S · Mac
644. `ios/App/ProjectDetail.swift:21` — Querformat iPhone: Liste mit `.contentMargins` begrenzen (lesbare Breite), sonst sehr lange Zeilen. Nutzen: Lesbarkeit. · S · Mac
645. `ios/App/ProjectDetail.swift:21` — Dunkelmodus: Warnfarben `Color.warningText` auf `secondarySystemGroupedBackground` prüfen (Contrast.swift-Test um diese Hintergrundfarbe ergänzen). Nutzen: 4,5:1 auch auf Gruppenhintergrund. · S · Mac

### DeployHistoryView (ios/App/DeployHistory.swift)

646. `ios/App/DeployHistory.swift:28` — Fehlerzustand als einfacher VStack; `ContentUnavailableView` mit Icon `exclamationmark.icloud`, Titel und Knopf „Try again“. Nutzen: einheitlich mit BuildLogView. · S · Mac
647. `ios/App/DeployHistory.swift:30` — „The history could not be loaded.“ ohne Grund; `describe(error)` durchreichen (offline, 401, 429). Nutzen: Nutzer weiß, was zu tun ist. · M · Mac
648. `ios/App/DeployHistory.swift:31` — „Try again“ / „Noch einmal versuchen“ hier, „Erneut versuchen“ im Log (Zeile 177): ein Wortlaut. → „Erneut versuchen“. Nutzen: einheitlich. · S · Cloud
649. `ios/App/DeployHistory.swift:31` — „Erneut versuchen“-Knopf ohne Ladezustand; während des Ladens deaktivieren und Kreisel zeigen. Nutzen: kein Mehrfachtipp. · S · Mac
650. `ios/App/DeployHistory.swift:33` — Leerzustand „No deploys yet.“ als Text; `ContentUnavailableView` mit Knopf „Deploy …“ (öffnet die bestehende Face-ID-Frage). Nutzen: nächster Schritt. · S · Mac
651. `ios/App/DeployHistory.swift:36` — „Could not refresh. This is the last state read.“ ohne Zeitpunkt; `HistoryCache`-Zeit nennen „… from 14:05“ / „… von 14:05“. Nutzen: Alter sichtbar. · S · Mac
652. `ios/App/DeployHistory.swift:36` — Der Hinweis steht als Listenzeile zwischen Inhalten; als `safeAreaInset(edge: .top)`-Banner. Nutzen: bleibt beim Scrollen sichtbar. · S · Mac
653. `ios/App/DeployHistory.swift:39` — Statistik nutzt alle Datensätze, auch wenn Filter „Fehlgeschlagen“ aktiv ist; Kopf „All deploys“ / „Alle Deploys“ oder bei Filter ausblenden. Nutzen: keine Verwechslung. · S · Mac
654. `ios/App/DeployHistory.swift:39` — Statistik-Abschnitt auf- und zuklappbar (`DisclosureGroup`, Zustand gemerkt). Nutzen: schneller zur Liste. · S · Mac
655. `ios/App/DeployHistory.swift:40` — Liefern Filter oder Suche nichts, bleibt die Liste leer; `ContentUnavailableView.search(text: query)` bzw. „No failed deploys“ / „Keine fehlgeschlagenen Deploys“ mit „Show all“. Nutzen: kein leerer Bildschirm. · S · Mac
656. `ios/App/DeployHistory.swift:40` — `HistoryInsight.days(search(filter.apply(…)))` läuft bei jedem Neuzeichnen; in `@State` cachen und nur bei records/filter/query neu bilden. Nutzen: flüssig bei 500 Deploys. · S · Mac
657. `ios/App/HistoryInsight.swift:53` — `days` lässt Datensätze ohne `at` stillschweigend weg; eigene Gruppe „Unknown date“ / „Ohne Datum“ am Ende. Nutzen: kein verlorener Deploy. · S · Cloud
658. `ios/App/DeployHistory.swift:41` — Tagesüberschrift `.abbreviated` („16. Dez. 2026“); für heute/gestern „Today“/„Yesterday“ wie RecentDeploysView (DeployTimeline-Label wiederverwenden). Nutzen: einheitlich. · S · Mac
659. `ios/App/DeployHistory.swift:41` — Tagesüberschrift mit Anzahl „Wed, 16 Dec · 4 deploys, 1 failed“ / „Mi., 16. Dez. · 4 Deploys, 1 fehlgeschlagen“. Nutzen: Tag auf einen Blick. · S · Mac
660. `ios/App/HistoryInsight.swift:52` — `days` gibt nur Datensätze zurück; Zähler failed/ok je Tag als Feld ergänzen (wie DeployTimeline.Day.failures). Nutzen: Grundlage für Tageskopf, testbar. · S · Cloud
661. `ios/App/DeployHistory.swift:43` — Jede Zeile öffnet das Log, auch für erfolgreiche Deploys ohne Fehler; Zeile direkt öffnet ein Deploy-Detail (Commit, Dauer, Zustand, Log-Link, Rollback). Nutzen: mehr als nur Log. · L · Mac
662. `ios/App/DeployHistory.swift:44` — `swipeActions` mit Standard `allowsFullSwipe: true`: voller Wisch öffnet direkt den Rollback-Dialog. `allowsFullSwipe: false`. Nutzen: kein versehentlicher Dialog. · S · Mac
663. `ios/App/DeployHistory.swift:46` — Wisch-Knopf ohne Icon; `Label("…", systemImage: "arrow.uturn.backward")` damit bei schmaler Breite das Symbol erscheint. Nutzen: erkennbar. · S · Mac
664. `ios/App/DeployHistory.swift:46` — Wisch-Text „Live again“ ohne „…“, Kontextmenü „Make live again …“: angleichen auf „Live again …“ / „Wieder live …“. Nutzen: konsistent, zeigt Bestätigung an. · S · Cloud
665. `ios/App/DeployHistory.swift:46` — Orange Tönung bei weißer Schrift hat Kontrast unter 4,5:1; dunkleres Orange oder `.indigo`. Nutzen: lesbar. · S · Mac
666. `ios/App/DeployHistory.swift:44` — Führende Wischaktion „Copy SHA“ / „SHA kopieren“ ergänzen. Nutzen: häufige Aktion mit einem Wisch. · S · Mac
667. `ios/App/DeployHistory.swift:49` — Kontextmenü nur mit „Wieder live“; ergänzen: „Copy commit“, „Open commit on GitHub“, „Share log“, „Open in dashboard“. Nutzen: alles am Eintrag. · M · Mac
668. `ios/App/DeployHistory.swift:49` — Kontextmenü mit `preview:` (Kurzlog-Ausschnitt) für iPad/Peek. Nutzen: schneller Blick. · M · Mac
669. `ios/App/DeployHistory.swift:50` — Fehlende Leerstelle `{Button` und sehr lange Zeile; formatieren. Nutzen: lesbarer Code. · S · Mac
670. `ios/App/DeployHistory.swift:45` — Ist `canGoBack` falsch (offline/baut), fehlt die Aktion kommentarlos; im Kontextmenü deaktiviert mit Grund zeigen. Nutzen: Nutzer versteht, warum nicht. · S · Mac
671. `ios/App/DeployHistory.swift:55` — Laden mit zentriertem Kreisel; 5 Skelettzeilen (`.redacted(reason: .placeholder)`) wie in der Liste. Nutzen: ruhiger Start. · S · Mac
672. `ios/App/DeployHistory.swift:55` — Offline und ohne Cache: Kreisel läuft bis Timeout; bei `store.offline` sofort „Offline, no saved history“ / „Offline, kein gespeicherter Verlauf“. Nutzen: kein Warten auf nichts. · S · Mac
673. `ios/App/DeployHistory.swift:57` — Titel „History“ ohne Projekt; in Split View auf iPad weiß man nicht, wessen Verlauf; `navigationSubtitle`-Ersatz (principal-VStack mit Projektname). Nutzen: Kontext. · S · Mac
674. `ios/App/DeployHistory.swift:58` — Suche findet Zustand nur im Rohwort („READY“), nicht das gezeigte Wort „bereit“/„live“; siehe Logik-Punkt. Nutzen: Suche findet, was man sieht. · S · Mac
675. `ios/App/HistoryInsight.swift:48` — `search` auch gegen `PhoneProject.stateWord(state)` (übersetztes Wort) und Deploy-ID prüfen. Nutzen: „fehlgeschlagen“ findet die Fehler; testbar. · S · Cloud
676. `ios/App/HistoryInsight.swift:46` — Suche nach mehreren Wörtern („fix login“) muss alle Wörter enthalten statt der ganzen Zeichenkette. Nutzen: besser treffen. · S · Cloud
677. `ios/App/DeployHistory.swift:58` — Suchfeld auf iPad mit ⌘F fokussieren (`.searchFocused` iOS 18 oder versteckter Knopf wie ProjectList:199). Nutzen: Tastatur. · S · Mac
678. `ios/App/DeployHistory.swift:58` — Suchvorschläge `.searchSuggestions` mit „failed“, „live“, letzten Commit-SHAs. Nutzen: schneller suchen. · S · Mac
679. `ios/App/DeployHistory.swift:62` — Filter ohne Zeitraum, obwohl `HistoryFilter.apply(since:)` es kann; Picker „Last 7 days / 30 days / All“. Nutzen: vorhandene Logik nutzen. · S · Mac
680. `ios/App/DeployHistory.swift:62` — Filter als Segmented Picker über der Liste statt versteckt im Menü. Nutzen: sichtbar, ein Tipp. · S · Mac
681. `ios/App/DeployHistory.swift:62` — Filterwahl merken je Projekt (`@SceneStorage`). Nutzen: gleiche Sicht beim Zurückkehren. · S · Mac
682. `ios/App/DeployInsight.swift:59` — Filter „Canceled“ / „Abgebrochen“ ergänzen in `HistoryFilter`. Nutzen: abgebrochene Builds finden. · S · Cloud
683. `ios/App/DeployHistory.swift:65` — CSV als `String` geteilt landet als Text in Nachrichten; als Datei `shop-web-history.csv` (`Transferable` mit `FileRepresentation`, Typ `.commaSeparatedText`). Nutzen: öffnet in Numbers/Excel. · M · Mac
684. `ios/App/DeployHistory.swift:65` — Export nimmt Filter, aber nicht die Suche; gleiche Liste wie sichtbar exportieren. Nutzen: Was man sieht, bekommt man. · S · Mac
685. `ios/App/DeployInsight.swift:81` — CSV-Kopf englisch fest (`id,state,…`); Spalte „state“ zusätzlich übersetzt (`state_label`) und Dauer in Minuten. Nutzen: lesbarer im Tabellenprogramm. · S · Cloud
686. `ios/App/DeployInsight.swift:80` — `ISO8601DateFormatter` wird je Aufruf erzeugt; als statische Konstante. Nutzen: schneller bei 500 Zeilen. · S · Cloud
687. `ios/App/DeployHistory.swift:69` — Filter-Symbol ändert sich nur bei Filter, nicht bei aktiver Suche; Zahl der gezeigten Deploys im Menü „12 of 15 shown“. Nutzen: Zustand klar. · S · Mac
688. `ios/App/DeployHistory.swift:70` — VoiceOver-Label „Filter and export“ ohne aktuellen Filter; `accessibilityValue(filter.title)`. Nutzen: hörbarer Zustand. · S · Mac
689. `ios/App/DeployHistory.swift:73` — `.task { await load() }` lädt bei jedem Zurück-Navigieren erneut (z. B. aus dem Log); nur laden, wenn `records == nil` oder älter als 60 s. Nutzen: weniger API-Aufrufe, Liste springt nicht. · S · Mac
690. `ios/App/DeployHistory.swift:74` — Pull-to-refresh ohne Haptik; `.sensoryFeedback(.success, trigger: records)`. Nutzen: Rückmeldung. · S · Mac
691. `ios/App/DeployHistory.swift:76` — Nach Rollback wird neu gelesen, aber neuer „jetzt live“-Eintrag wird nicht hervorgehoben; kurz markieren und VoiceOver-Ansage „shop-web: a1b2c3d is live“. Nutzen: Ergebnis sichtbar. · S · Mac
692. `ios/App/DeployHistory.swift:77` — Bestätigungstitel ohne Ziel; „Make a1b2c3d live again?“ / „a1b2c3d wieder live schalten?“. Nutzen: klar, was passiert. · S · Mac
693. `ios/App/DeployHistory.swift:80` — Bestätigungsknopf „Make live again“ zusätzlich mit Projektname „Make live on shop-web“. Nutzen: kein Irrtum auf iPad mit mehreren Fenstern. · S · Mac
694. `ios/App/DeployHistory.swift:86` — Sehr lange Commit-Titel landen ungekürzt im Dialog; auf 80 Zeichen kürzen (Logik `HistoryInsight.short(title)`). Nutzen: Dialog bleibt lesbar. · S · Mac
695. `ios/App/HistoryInsight.swift:58` — Neue Funktion `rollbackMessage(records:target:unlock:now:)` setzt die Dialognachricht zusammen (Titel kürzen, Plural, 30-Tage-Hinweis); Test für 0/1/n neuere Deploys. Nutzen: Text testbar, View wird kurz. · M · Cloud
696. ✅ `ios/App/DeployHistory.swift:88` — „1 newer deploys stay behind.“ / „1 neuere Deploys bleiben zurück.“ falscher Plural; `plural(…)` bzw. die neue Logik-Funktion nutzen. Nutzen: korrekte Grammatik. · S · Mac — erledigt: plural()
697. ✅ `ios/App/DeployHistory.swift:88` — „bleiben zurück“ ist missverständlich; „The \(n) newer deploys are no longer live.“ / „Die \(n) neueren Deploys sind dann nicht mehr live.“ Nutzen: verständlich. · S · Cloud — erledigt: „sind dann nicht mehr live“
698. `ios/App/DeployHistory.swift:89` — 30-Tage-Hinweis nennt nicht das Alter; „It is 45 days old: …“ / „Er ist 45 Tage alt: …“. Nutzen: konkreter. · S · Mac
699. `ios/App/DeployHistory.swift:87` — „Asks for Face ID.“ steht mitten im Satz; an den Schluss: „…. You confirm with Face ID next.“ / „Danach bestätigst du mit Face ID.“ Nutzen: Reihenfolge stimmt. · S · Cloud
700. `ios/App/DeployHistory.swift:81` — Nach Rollback-Start Haptik `.impact` und Ansage. Nutzen: Bestätigung. · S · Mac
701. `ios/App/DeployHistory.swift:101` — `loadFailed` bleibt true bis zum nächsten Laden; nach Erfolg des automatischen Neuladens (onChange) zurücksetzen – passiert, aber `records` ohne Animation; `withAnimation` beim Setzen (Reduce Motion beachten). Nutzen: sanfter Wechsel. · S · Mac
702. `ios/App/DeployHistory.swift:105` — Kommentar „last 15“; Statistik-Abschnitt sagt es dem Nutzer nicht. Fußzeile „From the last \(n) deploys“ / „Aus den letzten \(n) Deploys“. Nutzen: Zahlen richtig einordnen. · S · Mac
703. `ios/App/DeployHistory.swift:108` — „Recent numbers“ / „Aktuelle Zahlen“ → „Numbers“ / „Kennzahlen“. Nutzen: Fachlich üblicher. · S · Cloud
704. `ios/App/DeployHistory.swift:109` — `String(format: "%.1f")` ignoriert Sprache (Deutsch „2.5“ statt „2,5“); `w.formatted(.number.precision(.fractionLength(1)).locale(appLocale))`. Nutzen: korrekte Zahlen. · S · Mac
705. `ios/App/DeployInsight.swift:120` — `duration` gibt „5.4 h“ mit Punkt; deutsch „5,4 h“. Locale-Parameter ergänzen und testen. Nutzen: korrekte Zahlen im Deutschen. · S · Cloud
706. `ios/App/DeployInsight.swift:121` — `duration` springt bei 90 s auf Minuten („2 min“ für 91 s); „1 min 31 s“ zwischen 60 und 300 s. Nutzen: genauer bei kurzen Builds. · S · Cloud
707. `ios/App/DeployHistory.swift:110` — „Failed 12 %“ ohne Bezug; „Failure rate“ / „Fehlerquote“ und Farbe ab 20 %. Nutzen: klarer Begriff. · S · Mac
708. `ios/App/DeployHistory.swift:110` — Prozent „12 %“ im Englischen mit Leerzeichen ist unüblich; `formatted(.percent)` mit `appLocale`. Nutzen: sprachrichtig. · S · Mac
709. `ios/App/DeployHistory.swift:111` — „Übliche Bauzeit“ → „Typische Bauzeit (Median)“. Nutzen: sagt, wie gerechnet. · S · Cloud
710. `ios/App/DeployHistory.swift:112` — Flammen-Icon auch für „2 Fehlschläge in Folge“ unpassend; bei Fehlern `xmark.octagon`. Nutzen: Bild passt. · S · Mac
711. `ios/App/HistoryInsight.swift:21` — „3 in a row without a failure“ → „3 successful in a row“ / „3 erfolgreich in Folge“. Nutzen: kürzer. · S · Cloud
712. `ios/App/DeployHistory.swift:113` — „Fastest / slowest“ als ein Wert mit Schrägstrich; VoiceOver liest „Schrägstrich“. Zwei Zeilen oder `accessibilityLabel`. Nutzen: verständlich. · S · Mac
713. `ios/App/DeployHistory.swift:114` — `Calendar.current.weekdaySymbols` folgt der Systemsprache, nicht der App-Sprache (Englisch auf deutschem Gerät oder umgekehrt). Kalender mit `locale = appLocale`. Nutzen: eine Sprache. · S · Mac
714. `ios/App/HistoryInsight.swift:36` — `weekdayName(_:locale:)` neben `busiestWeekday` mit Test (de: „Mittwoch“). Nutzen: richtig übersetzt, testbar. · S · Cloud
715. `ios/App/DeployHistory.swift:114` — „Meiste Deploys am | Mittwoch“ → „Häufigster Tag | Mittwoch“. Nutzen: kürzer bei AX5. · S · Cloud
716. `ios/App/DeployHistory.swift:115` — „Back to live after a failure“ → „Time to recover“ / „Zeit bis zur Behebung“ (DORA-Begriff). Nutzen: bekannter Begriff. · S · Cloud
717. `ios/App/DeployHistory.swift:115` — Kennzahlen ohne Erklärung; `Info`-Knopf je Kennzahl mit Popover (wie berechnet). Nutzen: Vertrauen in Zahlen. · M · Mac
718. `ios/App/DeployHistory.swift:117` — `.font(.callout)` auf den Abschnitt; LabeledContent-Werte bei AX5 unter Label stapeln. Nutzen: kein Abschneiden. · S · Mac
719. `ios/App/DeployHistory.swift:106` — Mini-Balkendiagramm (Swift Charts) der Bauzeiten der letzten 15 Deploys im Statistik-Abschnitt. Nutzen: Ausreißer sofort sehen. · M · Mac
720. `ios/App/DeployHistory.swift:123` — Zustand nur farbig; Icon je Zustand (checkmark, xmark, clock, stop) voranstellen. Nutzen: ohne Farbe lesbar. · S · Mac
721. `ios/App/DeployHistory.swift:124` — „live now“ als Text; Badge-Kapsel `Text(…).padding(.horizontal, 6).background(.green.opacity(0.15), in: Capsule())`. Nutzen: fällt auf. · S · Mac
722. `ios/App/DeployHistory.swift:126` — Dauer bei laufendem Deploy fehlt (kein finishedAt); laufende Zeit „läuft seit 3 min“ per TimelineView. Nutzen: aktueller Stand. · S · Mac
723. `ios/App/DeployHistory.swift:127` — Relative Zeit pro Zeile (`relative(a)`) neben Tagesüberschrift doppelt; in Tagesgruppen die Uhrzeit (14:05) zeigen. Nutzen: genauer, weniger redundant. · S · Mac
724. `ios/App/DeployHistory.swift:129` — `BuildTime.typical(records ?? [])` wird je Zeile neu berechnet (O(n²) bei 500 Deploys); einmal berechnen und übergeben. Nutzen: flüssiges Scrollen. · S · Mac
725. `ios/App/DeployHistory.swift:130` — „as usual“ / „wie üblich“ füllt jede Zeile; nur bei schneller/langsamer zeigen. Nutzen: weniger Rauschen. · S · Mac
726. `ios/App/DeployHistory.swift:130` — Langsamer als üblich in Warnfarbe statt `.secondary`. Nutzen: Ausreißer fällt auf. · S · Mac
727. `ios/App/DeployHistory.swift:133` — Kurz-SHA in der Zeile nicht kopierbar; per Kontextmenü (siehe oben) und `accessibilityLabel` „commit a 1 b 2 …“ buchstabiert. Nutzen: VoiceOver liest kein Kauderwelsch. · S · Mac
728. `ios/App/DeployHistory.swift:134` — Titel `lineLimit(1)` auch bei AX5; `AdaptiveLayout.titleLines(scale)` wie in RecentDeploysView. Nutzen: Titel bei großem Text lesbar. · S · Mac
729. `ios/App/DeployHistory.swift:137` — `.combine` liest „READY, jetzt live, 2 min, vor 3 Stunden, a1b2c3d, fix login“; eigenes `accessibilityLabel` in Satzform „Live now, built in 2 minutes, 3 hours ago: fix login“. Nutzen: verständlicher. · S · Mac
730. `ios/App/DeployHistory.swift:137` — `accessibilityAction(named: "Make live again")` direkt an der Zeile, statt nur über Wischaktionen. Nutzen: VoiceOver-Aktionen-Rotor. · S · Mac
731. `ios/App/DeployHistory.swift:42` — Der aktuell live Deploy ist nicht angeheftet; „Live now“-Eintrag als eigene Kopfzeile oben, auch wenn er älter ist. Nutzen: Referenzpunkt. · S · Mac
732. `ios/App/DeployHistory.swift:26` — Nur 15 Deploys; am Ende „Load more“ / „Mehr laden“ (Vercel `until`, Render `cursor`). Nutzen: ältere Deploys erreichbar. · L · Mac
733. `ios/App/DeployHistory.swift:26` — iPad: Verlauf als `Table` mit Spalten Zustand, Dauer, Commit, Zeit, sortierbar, ab `.regular`. Nutzen: Platz genutzt. · L · Mac
734. `ios/App/DeployHistory.swift:26` — Tastatur: Pfeiltasten durch Zeilen und Return öffnet Log (`List(selection:)`). Nutzen: iPad mit Tastatur. · M · Mac
735. `ios/App/DeployHistory.swift:23` — `canGoBack` prüft nicht `p.deployable`/Rollback-Berechtigung (Cron-Job); dieselbe Logik wie `asks.canRollBack` nutzen. Nutzen: kein Angebot, das scheitert. · S · Mac
736. `ios/App/DeployHistory.swift:21` — `current` sucht linear bei jedem Zugriff (mehrfach je Zeile über `canGoBack`); einmal je body berechnen. Nutzen: Leistung. · S · Mac
737. `ios/App/DeployHistory.swift:292` — Teilen-Text bei 0 Wartenden „0 PRs waiting in 0 projects“; Sonderfall „Nothing waits“ / „Nichts wartet“. Nutzen: kein Null-Satz. · S · Mac
738. `ios/App/DeployHistory.swift:294` — Teilen-Text listet alle nicht-live Projekte ohne Grenze; ab 20 kürzen „… and 12 more“ / „… und 12 weitere“. Nutzen: Chat-taugliche Länge. · S · Mac
739. `ios/App/DeployHistory.swift:291` — `shareText` aus der View-Datei in eine kompilierte Logikdatei (z. B. `ListTools.swift`) ziehen und testen. Nutzen: testbar ohne Xcode. · S · Mac

### BuildLogView (ios/App/DeployHistory.swift)

740. `ios/App/DeployHistory.swift:157` — `shown()` teilt `log.full` bei jedem Neuzeichnen (jeder Tastendruck in der Suche) in bis zu 20 000 Zeilen; Zerlegung einmal beim Laden in `@State` speichern. Nutzen: flüssige Suche. · S · Mac
741. `ios/App/DeployHistory.swift:162` — `lines.firstIndex(of: first)` findet die erste gleiche Zeile, die vor dem echten Fehler liegen kann (wiederholte Zeilen). Index aus `LogMask.excerpt` mit Offset berechnen. Nutzen: Sprung zur richtigen Zeile. · S · Mac
742. `ios/App/LogMask.swift:115` — `excerpt` gibt zusätzlich den Index im ganzen Log zurück (`fullErrorAt`). Nutzen: Grundlage für den Punkt davor, testbar. · S · Cloud
743. `ios/App/DeployHistory.swift:167` — `load(clear:)` setzt `log = nil` beim ersten Laden und bei „Erneut versuchen“: der Kreisel ersetzt die Fehlermeldung abrupt; Kreisel im Knopf zeigen. Nutzen: ruhiger. · S · Mac
744. `ios/App/DeployHistory.swift:173` — „No log“ / „Kein Log“ für jeden Fall; bei offline „Offline“ mit `wifi.slash`, bei „noch kein Log“ `hourglass`. Nutzen: passende Botschaft. · S · Mac
745. `ios/App/DeployHistory.swift:177` — „Erneut versuchen“ bei laufendem Build: stattdessen automatisch alle 6 s erneut lesen, bis Zeilen da sind. Nutzen: kein Hämmern auf den Knopf. · S · Mac
746. `ios/App/DeployHistory.swift:177` — Zweiter Knopf „Open in dashboard“ / „Im Dashboard öffnen“ (`p.dashboardURL`), wenn das Log hier nicht lesbar ist (z. B. Maskierung fehlgeschlagen). Nutzen: Ausweg. · S · Mac
747. `ios/App/DeployHistory.swift:183` — Leere Suche zeigt `ContentUnavailableView.search` über Fehlerzahl und HintCard, die weiter sichtbar sind; bei leerer Trefferliste nur die Leeranzeige. Nutzen: klare Botschaft. · S · Mac
748. `ios/App/DeployHistory.swift:183` — Suche läuft zweimal über alle Zeilen (Zeile 183 und 195); Treffer-Indizes einmal berechnen. Nutzen: halbe Arbeit. · S · Mac
749. `ios/App/DeployHistory.swift:183` — Suche ohne Entprellung; `.task(id: find)` mit 200 ms Pause, dann filtern. Nutzen: Tippen bleibt flüssig bei 20 000 Zeilen. · S · Mac
750. `ios/App/DeployHistory.swift:186` — Fehler-/Warnzahl zählt nur den Ausschnitt, auch wenn „Ganzes Log“ an ist; Zahl aus den gezeigten Zeilen. Nutzen: Zahl stimmt mit Anzeige. · S · Mac
751. `ios/App/HistoryInsight.swift:92` — `logCounts` zählt „0 errors“, „no errors found“, „error-boundary.tsx“ als Fehler; Wortgrenzen und Ausschlüsse („0 error“, „no error“) mit Tests. Nutzen: ehrliche Zahl. · S · Cloud
752. `ios/App/HistoryInsight.swift:92` — `logCounts` erkennt „ERR!“ (npm) und „fatal:“ (git) nicht; ergänzen. Nutzen: mehr echte Fehler. · S · Cloud
753. ✅ `ios/App/DeployHistory.swift:188` — „1 error lines, 0 warning lines“ – Plural falsch und Nullteil überflüssig; neue Funktion `HistoryInsight.logCountText` (nur Teile > 0, Plural) nutzen. Nutzen: sauberer Text. · S · Mac — erledigt: plural() je Teil
754. `ios/App/HistoryInsight.swift:88` — `logCountText(_:)` mit `plural` erstellen und testen („1 error line“, „3 warning lines“, „2 Fehlerzeilen, 1 Warnzeile“). Nutzen: Grundlage, testbar. · S · Cloud
755. `ios/App/DeployHistory.swift:188` — Fehlerzahl tippbar: springt zur nächsten Fehlerzeile. Nutzen: schnelle Navigation. · M · Mac
756. `ios/App/DeployHistory.swift:190` — `FailureHint.hint` wird bei jedem Neuzeichnen neu gesucht; einmal beim Laden berechnen. Nutzen: Leistung. · S · Mac
757. `ios/App/DeployHistory.swift:190` — HintCard auch bei erfolgreichen Logs möglich (Warnungen mit „deprecated“) – nur bei fehlgeschlagenem Deploy zeigen. Nutzen: keine falsche Ursache. · S · Mac
758. `ios/App/DeployHistory.swift:193` — `ForEach(Array(view.lines.enumerated()))` baut bei 20 000 Zeilen ein großes Array je Neuzeichnen; `ForEach(indices)` über gefilterte Indizes. Nutzen: Speicher, Tempo. · S · Mac
759. `ios/App/DeployHistory.swift:195` — Zeilen ohne Treffer werden per `if` ausgelassen, aber LazyVStack baut trotzdem 20 000 leere Platzhalter-IDs; vorher filtern. Nutzen: Scrollbalken stimmt. · S · Mac
760. `ios/App/DeployHistory.swift:196` — Zeilennummern fehlen (IDEEN-72 B36 nennt sie, umgesetzt sind nur Suche/Sprung/Teilen); grauer Zahlenrand links, abschaltbar. Nutzen: Bezug „Zeile 412“ im Chat. · M · Mac
761. `ios/App/DeployHistory.swift:196` — Lange Zeilen werden umbrochen; Schalter „Wrap lines“ / „Zeilen umbrechen“ mit horizontalem ScrollView. Nutzen: Stacktraces lesbar. · M · Mac
762. `ios/App/DeployHistory.swift:196` — Feste `.caption.monospaced()`; Pinch-to-zoom oder ⌘+/⌘− für Schriftgröße im Log (gemerkt). Nutzen: lesbar ohne Systemtextgröße zu ändern. · M · Mac
763. `ios/App/DeployHistory.swift:197` — Fehlerzeile in `.red` statt `Color.errorText` (Kontrast im Hell- und Dunkelmodus). Nutzen: 4,5:1. · S · Mac
764. `ios/App/DeployHistory.swift:197` — Nur die erste Fehlerzeile ist markiert; alle Fehler- (rot) und Warnzeilen (orange) leicht hinterlegen. Nutzen: Überblick im ganzen Log. · S · Mac
765. `ios/App/DeployHistory.swift:195` — Suchtreffer im Text hervorheben (`AttributedString` mit Hintergrund). Nutzen: Treffer in langer Zeile finden. · M · Mac
766. `ios/App/DeployHistory.swift:195` — Suche zeigt nur Treffer-Zeilen ohne Kontext; Option „Show 2 lines around“ / „2 Zeilen drumherum“. Nutzen: Treffer verstehen. · M · Mac
767. `ios/App/DeployHistory.swift:211` — Kein „nächster/vorheriger Treffer“; Pfeile ↑↓ in der unteren Leiste mit „3 of 12“ / „3 von 12“ und ⌘G / ⇧⌘G. Nutzen: wie in jedem Editor. · M · Mac
768. `ios/App/DeployHistory.swift:211` — ⌘F fokussiert das Log-Suchfeld nicht; versteckter Knopf mit `.keyboardShortcut("f")` wie in ProjectList. Nutzen: Tastatur auf iPad. · S · Mac
769. `ios/App/DeployHistory.swift:211` — Suchfeld mit Groß-/Kleinschreibung und Regex-Option (Menü). Nutzen: gezielte Suche. · M · Mac
770. `ios/App/DeployHistory.swift:200` — VoiceOver liest jede Zeile einzeln: bei 20 000 Zeilen unbrauchbar. Eigener Rotor „Error lines“ / „Fehlerzeilen“ (`accessibilityRotor`) zum Springen. Nutzen: VoiceOver-taugliches Log. · M · Mac
771. `ios/App/DeployHistory.swift:201` — Fehlerzeile als `.isHeader` missbraucht die Überschriften-Navigation; nach Rotor (Punkt davor) entfernen. Nutzen: saubere Semantik. · S · Mac
772. `ios/App/DeployHistory.swift:200` — Zeilen mit nur Symbolen („-----“, „│“) für VoiceOver ausblenden. Nutzen: weniger Rauschen. · S · Mac
773. `ios/App/DeployHistory.swift:206` — `.textSelection(.enabled)` auf LazyVStack erlaubt nur Auswahl innerhalb einer Zeile; Mehrzeilen-Auswahl über Modus „Select text“ / „Text auswählen“ mit `TextEditor(readOnly)`/UITextView. Nutzen: Ausschnitt kopieren. · L · Mac
774. `ios/App/DeployHistory.swift:206` — Kontextmenü je Zeile: „Copy line“ / „Zeile kopieren“, „Copy from here to error“. Nutzen: gezielt kopieren. · S · Mac
775. `ios/App/DeployHistory.swift:210` — Pull-to-refresh im Log nach unten (Ende) ist ungewohnt bei langen Logs; Neu-Laden-Knopf in der Toolbar. Nutzen: erreichbar ohne ganz nach oben zu scrollen. · S · Mac
776. `ios/App/DeployHistory.swift:212` — Untere Leiste mit drei Fußzeilen-Sätzen nimmt bei AX5 ein Drittel des Bildschirms; Hinweistext einklappbar oder per Info-Knopf. Nutzen: mehr Log sichtbar. · S · Mac
777. `ios/App/DeployHistory.swift:212` — Leiste verschwindet nicht beim Scrollen; beim Runterscrollen einklappen. Nutzen: Platz auf iPhone SE. · M · Mac
778. `ios/App/DeployHistory.swift:215` — „Saved copy from …“ als Label in Warnfarbe, aber ohne Grund (offline/Lesefehler) und ohne „Refresh“; Knopf „Load the current log“ / „Aktuelles Log laden“. Nutzen: Ausweg. · S · Mac
779. `ios/App/DeployHistory.swift:215` — „Gespeicherte Kopie vom 16. Dez. 2026, 14:05“ → „Gespeicherte Kopie von 14:05 (16. Dez.)“ – Uhrzeit zuerst, Jahr weglassen im laufenden Jahr. Nutzen: kürzer. · S · Mac
780. `ios/App/DeployHistory.swift:220` — „Jump to the error“ ohne Icon und ohne ⌘E; Icon `arrow.down.to.line` und `.keyboardShortcut("e")`. Nutzen: schneller. · S · Mac
781. `ios/App/DeployHistory.swift:220` — Sprung leert stillschweigend die Suche; Hinweis oder Suche behalten, wenn Fehlerzeile zum Treffer gehört. Nutzen: kein Verlust der Eingabe. · S · Mac
782. `ios/App/DeployHistory.swift:224` — Nach dem Sprung VoiceOver-Fokus auf die Fehlerzeile setzen (`@AccessibilityFocusState`). Nutzen: VoiceOver landet am Fehler. · M · Mac
783. `ios/App/DeployHistory.swift:224` — Beim Öffnen eines fehlgeschlagenen Logs automatisch zur Fehlerzeile scrollen (Einstellung). Nutzen: ein Tipp weniger. · S · Mac
784. `ios/App/DeployHistory.swift:226` — „Share the error“ als Text-Link ohne Icon neben „Jump“; als `Label(…, systemImage: "square.and.arrow.up")`. Nutzen: erkennbar als Teilen. · S · Mac
785. `ios/App/FailureHint.swift:89` — `shareText` ohne Zeitpunkt und Deploy-ID; „shop-web (Vercel) · 16 Dec 14:05 · a1b2c3d“ in die erste Zeile. Nutzen: Empfänger weiß, welcher Build. · S · Cloud
786. `ios/App/FailureHint.swift:93` — Ausschnitt fest 3 vor / 12 nach; als Code-Block (```) einrahmen für Slack/GitHub. Nutzen: Formatierung bleibt erhalten. · S · Cloud
787. `ios/App/FailureHint.swift:91` — Share-Text sagt „Wahrscheinliche Ursache“, HintCard „Mögliche Ursache“; ein Begriff („Mögliche Ursache“ / „Likely cause“). Nutzen: einheitlich. · S · Cloud
788. `ios/App/DeployHistory.swift:231` — Knöpfe in `.font(.footnote)` sind kleiner als 44 pt hoch; `.frame(minHeight: 44)` oder `.controlSize(.large)`. Nutzen: Tap-Ziele. · S · Mac
789. `ios/App/DeployHistory.swift:233` — Vergleich `log.full.count > joined.count` zählt bei jedem Neuzeichnen 60 000 Zeichen; als Bool im BuildLog speichern (`truncated`). Nutzen: Leistung. · S · Mac
790. `ios/App/DeployHistory.swift:234` — Toggle „Whole log“ als Button-Toggle ist kaum als Schalter erkennbar; Segment „Around the error / Whole log“ / „Um den Fehler / Ganzes Log“. Nutzen: Zustand klar. · S · Mac
791. `ios/App/DeployHistory.swift:236` — „(at most its last part)“ unklar; „Whole log (the last 60,000 characters)“ / „Ganzes Log (die letzten 60.000 Zeichen)“. Nutzen: konkret. · S · Cloud
792. `ios/App/DeployHistory.swift:238` — Die drei Fußzeilentexte wiederholen „Secrets are masked as well as known, check before sharing.“; den gemeinsamen Satz einmal als eigene Zeile, nur den Bereich variieren. Nutzen: kürzer. · S · Mac
793. `ios/App/DeployHistory.swift:237` — „nach bestem Wissen maskiert“ → „so gut wie möglich maskiert“. Nutzen: natürlicher. · S · Cloud
794. `ios/App/DeployHistory.swift:240` — „The last lines.“ nennt keine Zahl; „The last 60 lines.“ / „Die letzten 60 Zeilen.“ (tail aus LogMask). Nutzen: konkret. · S · Cloud
795. `ios/App/DeployHistory.swift:244` — `.background(.bar)` ohne Trennlinie oben; `Divider()` oben in der Leiste. Nutzen: klare Kante im Hellmodus. · S · Mac
796. `ios/App/DeployHistory.swift:248` — Laden mit nacktem Kreisel; „Reading the log from Vercel …“ / „Log wird von Vercel gelesen …“ als Text darunter. Nutzen: Nutzer weiß, worauf er wartet. · S · Mac
797. `ios/App/DeployHistory.swift:248` — Kein Abbruch bei langsamem Laden; nach 10 s Knopf „Show saved copy“ / „Gespeicherte Kopie zeigen“, wenn LogCache eine hat. Nutzen: schneller Zugriff. · M · Mac
798. `ios/App/DeployHistory.swift:250` — Titel „Build log“ ohne Projekt/Deploy; principal-VStack „Build log“ + „shop-web · 14:05“. Nutzen: Kontext in Split View. · S · Mac
799. `ios/App/DeployHistory.swift:254` — „Folgen“ (IDEEN-72 B37 als ✅ markiert) scrollt im Code nicht mit; bei Folgen nach jedem Laden zur letzten Zeile scrollen, Pause, sobald der Nutzer nach oben scrollt. Nutzen: echtes Live-Log. · M · Mac
800. `ios/App/DeployHistory.swift:254` — Folgen endet stumm, wenn der Build fertig ist; Ansage und Banner „Build finished: ready“ / „Build fertig: bereit“. Nutzen: Ende mitbekommen. · S · Mac
801. `ios/App/DeployHistory.swift:254` — Folgen-Toggle ohne `accessibilityValue` „on/off“; ergänzen. Nutzen: VoiceOver-Zustand. · S · Mac
802. `ios/App/DeployHistory.swift:254` — Folgen-Symbol pulsieren lassen (`symbolEffect(.pulse)`), außer bei Reduce Motion. Nutzen: sichtbar aktiv. · S · Mac
803. `ios/App/DeployHistory.swift:258` — Folgen-Schleife läuft weiter, wenn die App im Hintergrund ist; bei `scenePhase != .active` pausieren. Nutzen: Akku, API-Limit. · S · Mac
804. `ios/App/DeployHistory.swift:260` — Fester 6-s-Takt; bei Rate-Limit (KeyHealth.low) auf 20 s strecken. Nutzen: Limit nicht aufbrauchen. · S · Mac
805. `ios/App/DeployHistory.swift:265` — Zweiter `.toolbar` ohne Platzierung; Kopieren/Teilen/Folgen in ein Menü „…“ bündeln auf iPhone, nebeneinander auf iPad. Nutzen: aufgeräumte Toolbar. · S · Mac
806. `ios/App/DeployHistory.swift:266` — Kopieren/Teilen fehlen, wenn `problem` gesetzt ist – richtig; aber auch „Share the error“ fehlt dann: Problemtext teilbar machen. Nutzen: Fehler weitergeben. · S · Mac
807. `ios/App/DeployHistory.swift:269` — Kopieren nimmt immer das ganze Log, auch bei aktiver Suche; Menü „Copy all / Copy matches / Copy around error“. Nutzen: genau das Nötige. · M · Mac
808. `ios/App/DeployHistory.swift:271` — Kopieren ohne Haptik; `.sensoryFeedback(.success, trigger: copied)`. Nutzen: spürbar. · S · Mac
809. `ios/App/DeployHistory.swift:272` — ⌘C ohne Auswahl kopiert nichts; `.keyboardShortcut("c", modifiers: [.command, .shift])` für „Ganzes Log kopieren“. Nutzen: Tastatur. · S · Mac
810. `ios/App/DeployHistory.swift:274` — ShareLink teilt das Log als String (in Mail als Riesentext); als Datei `shop-web-build.log` (`.plainText`). Nutzen: Anhang statt Textwand. · M · Mac
811. `ios/App/DeployHistory.swift:274` — Teilen-Icon ohne Text bei AX5 klein; `Label` statt `Image`. Nutzen: lesbar im Menü. · S · Mac
812. `ios/App/DeployHistory.swift:268` — Kommentar und Verhalten: Ablauf 10 min wird dem Nutzer nicht gesagt; Ansage „Copied, clears in 10 minutes“ / „Kopiert, wird in 10 Minuten gelöscht“. Nutzen: Erwartung klar. · S · Cloud
813. `ios/App/DeployHistory.swift:285` — `.task { load() }` lädt bei Rückkehr aus Teilen-Blatt nicht neu (gut), aber bei Zurück-Navigation aus einer Unteransicht doch; nur laden, wenn `log == nil`. Nutzen: Position bleibt. · S · Mac
814. `ios/App/DeployHistory.swift:182` — Scroll-Position geht beim Folgen-Neuladen verloren (Ansicht wird neu aufgebaut); `scrollPosition(id:)` merken. Nutzen: man liest weiter. · M · Mac
815. `ios/App/DeployHistory.swift:182` — Scroll-Indikator mit Fehlermarkierungen am Rand (Minimap-Punkte). Nutzen: Fehler im langen Log sehen. · L · Mac
816. `ios/App/DeployHistory.swift:182` — Knöpfe „Top“ / „End“ (⌘↑ / ⌘↓) in der Leiste. Nutzen: schnell an den Anfang/ans Ende. · S · Mac
817. `ios/App/DeployHistory.swift:196` — ANSI-Farben werden entfernt; Zeitstempel am Zeilenanfang (Vercel `12:01:02.345`) grau absetzen. Nutzen: Inhalt besser erkennbar. · M · Mac
818. `ios/App/DeployHistory.swift:196` — Erkannte Build-Phasen („Installing dependencies“, „Build Completed“) als Abschnittsmarken/Ausklappen. Nutzen: Struktur im Log. · L · Mac
819. `ios/App/LogMask.swift:115` — `excerpt` nimmt 15 vor/40 nach fest; bei mehreren Fehlerblöcken auch den letzten Fehler einbeziehen (`lastErrorAt`). Nutzen: Ursache am Ende nicht verpasst. · M · Cloud
820. `ios/App/FailureHint.swift:31` — Ursache „lint error“ ergänzen (Nadeln „eslint“, „lint failed“, „prettier --check“): „The lint step failed. Run the linter on your machine and fix the findings.“ / „Der Lint-Schritt ist fehlgeschlagen. Linter lokal laufen lassen und Funde beheben.“ Nutzen: häufige Ursache erkannt. · S · Cloud
821. `ios/App/FailureHint.swift:31` — Ursache „Node version“ (Nadeln „unsupported engine“, „requires node“, „engine \"node\" is incompatible“): „The build uses a Node version the project does not support. Set it in package.json (engines) or the platform settings.“ / „Der Build nutzt eine Node-Version, die das Projekt nicht unterstützt. In package.json (engines) oder den Plattform-Einstellungen festlegen.“ Nutzen: häufige Ursache. · S · Cloud
822. `ios/App/FailureHint.swift:31` — Render-Ursache „No open ports detected“ ergänzen: „The service did not listen on a port. Bind to 0.0.0.0 and the PORT variable.“ / „Der Dienst hört auf keinem Port. An 0.0.0.0 und die Variable PORT binden.“ Nutzen: häufigster Render-Fehler. · S · Cloud
823. `ios/App/FailureHint.swift:31` — Ursache „Git clone/Authentifizierung“ („could not read from remote repository“, „authentication failed“): „The platform could not read the repository. Check its Git connection.“ / „Die Plattform konnte das Repository nicht lesen. Git-Verbindung prüfen.“ Nutzen: Rechteproblem erkannt. · S · Cloud
824. `ios/App/FailureHint.swift:31` — Ursache „Lockfile“ („frozen-lockfile“, „lockfile needs to be updated“, „npm ci can only install“): „The lockfile does not match package.json. Update it and push.“ / „Die Lock-Datei passt nicht zu package.json. Aktualisieren und pushen.“ Nutzen: häufige Ursache. · S · Cloud
825. `ios/App/FailureHint.swift:31` — Ursache „Health check“ (Render „health check“, „timed out waiting for“): „The service started but did not answer its health check. Check the path and the start time.“ / „Der Dienst startete, beantwortete aber den Health-Check nicht. Pfad und Startzeit prüfen.“ Nutzen: Render-Deploy-Fehler erklärt. · S · Cloud
826. `ios/App/FailureHint.swift:72` — Topic-Hinweis „This is explained in the troubleshooting guide.“ sagt nichts Inhaltliches; je Topic einen Kurzsatz (z. B. „Several Vercel teams: choose one.“). Nutzen: Ursache ohne Öffnen. · M · Cloud
827. `ios/App/FailureHint.swift:56` — Nadel „error ts“ passt auf jede Zeile mit „error ts…“ (z. B. „error tsconfig“?) – auf `error ts\d` (Regex) einschränken. Nutzen: weniger Fehltreffer. · S · Cloud

### ShaRow (ios/App/DeployHistory.swift)

828. `ios/App/DeployHistory.swift:306` — Nur 7 Zeichen sichtbar, Textauswahl wählt nur diese 7, „Kopieren“ gibt alle 40: unterschiedliches Ergebnis je Weg. Ganze SHA in `.help`/Kontextmenü zeigen und Menüpunkt „Copy full SHA“ / „Ganze SHA kopieren“ nennen. Nutzen: kein Überraschungseffekt. · S · Mac
829. `ios/App/DeployHistory.swift:306` — `.textSelection` entfernen (Konflikt mit Kontextmenü) und Tipp kopiert direkt. Nutzen: ein Weg, der funktioniert. · S · Mac
830. `ios/App/DeployHistory.swift:309` — Kopieren ohne Rückmeldung; Haptik und Ansage „Copied“ / „Kopiert“ (wie im Log). Nutzen: Bestätigung. · S · Mac
831. `ios/App/DeployHistory.swift:309` — Zusätzlicher Menüpunkt „Copy short SHA“ / „Kurze SHA kopieren“. Nutzen: für Chat. · S · Mac
832. `ios/App/DeployHistory.swift:309` — Menüpunkt „Open on GitHub“ / „Auf GitHub öffnen“, wenn Repo bekannt (Repo als optionaler Parameter). Nutzen: Commit ansehen. · S · Mac
833. `ios/App/DeployHistory.swift:309` — Menüpunkt „Share“ / „Teilen“ (`ShareLink` mit SHA). Nutzen: weitergeben. · S · Mac
834. `ios/App/DeployHistory.swift:305` — VoiceOver liest „a1b2c3d“ als Wort; `accessibilityValue` buchstabiert mit Leerzeichen („a 1 b 2 c 3 d“). Nutzen: verständlich. · S · Mac
835. `ios/App/Spoken.swift:1` — Hilfsfunktion `Spoken.sha(_:)` (Zeichen mit Leerzeichen, Ziffern als Zahlwort optional) mit Test. Nutzen: Grundlage, ohne Xcode testbar. · S · Cloud
836. `ios/App/DeployHistory.swift:311` — `accessibilityAction` „Kopieren“ vorhanden, „Auf GitHub öffnen“ fehlt als zweite Aktion. Nutzen: VoiceOver gleichwertig. · S · Mac
837. `ios/App/DeployHistory.swift:305` — Bei AX5 steht Label und SHA nebeneinander gequetscht; ab Accessibility-Größe VStack. Nutzen: kein Abschneiden. · S · Mac
838. `ios/App/DeployHistory.swift:306` — Monospace in `.body` wirkt größer als die Nachbarwerte; `.callout.monospaced()`. Nutzen: ruhiges Schriftbild. · S · Mac
839. `ios/App/DeployHistory.swift:301` — ShaRow kennt die Commit-Zeit nicht; optionaler Parameter `at` zeigt „· vor 2 Std.“. Nutzen: Alter sichtbar. · S · Mac
840. `ios/App/DeployHistory.swift:309` — Kein ⌘C bei markierter Zeile auf iPad; `.onCopyCommand` liefert die SHA. Nutzen: Tastatur. · S · Mac

### HintCard (ios/App/DeployHistory.swift)

841. `ios/App/DeployHistory.swift:322` — Überschrift „Likely cause“ / „Mögliche Ursache“: Englisch sagt „wahrscheinlich“, Deutsch „möglich“; angleichen auf „Possible cause“ / „Mögliche Ursache“. Nutzen: gleiche Gewissheit in beiden Sprachen. · S · Cloud
842. `ios/App/DeployHistory.swift:322` — Überschrift ohne `.isHeader`-Trait; `accessibilityAddTraits(.isHeader)` auf das Label. Nutzen: per Überschriften-Rotor erreichbar. · S · Mac
843. `ios/App/DeployHistory.swift:323` — Kein Hinweis, dass die Ursache erraten ist; kleine Fußzeile „Guessed from the log“ / „Aus dem Log abgeleitet“. Nutzen: ehrlich. · S · Mac
844. `ios/App/DeployHistory.swift:325` — „Fehlerhilfe öffnen“ verlässt die App in Safari; `SFSafariViewController`-Sheet. Nutzen: Rückweg ins Log einfach. · M · Mac
845. `ios/App/DeployHistory.swift:325` — Knopf als `.buttonStyle(.bordered)` statt Textlink; Tap-Ziel 44 pt. Nutzen: treffsicher. · S · Mac
846. `ios/App/DeployHistory.swift:325` — Knopf ohne Icon „book“; `Label(…, systemImage: "book")`. Nutzen: erkennbar. · S · Mac
847. `ios/App/DeployHistory.swift:330` — `.background(.quaternary)` hat im Dunkelmodus kaum Abstand zum Hintergrund; `Color.yellow.opacity(0.15)` mit Rand. Nutzen: sticht als Hinweis hervor. · S · Mac
848. `ios/App/DeployHistory.swift:321` — Karte nicht schließbar; „×“ zum Ausblenden für dieses Log. Nutzen: mehr Platz. · S · Mac
849. `ios/App/DeployHistory.swift:321` — Kontextmenü „Copy hint“ / „Hinweis kopieren“. Nutzen: in Ticket übernehmen. · S · Mac
850. `ios/App/DeployHistory.swift:321` — Rückmeldung „Was this helpful?“ / „War das hilfreich?“ (nur lokal gezählt, nichts gesendet) um Hinweise zu verbessern. Nutzen: Qualität der Regeln messen. · M · Mac
851. `ios/App/DeployHistory.swift:323` — Bei passendem Fehler Handlung anbieten: Variablen-Fehler → Link „Show environment variables“ / „Umgebungsvariablen zeigen“ (EnvNamesView). Nutzen: direkter Weg zur Ursache. · M · Mac
852. `ios/App/FailureHint.swift:7` — `Hint` um `action: Action?` (z. B. `.envNames`, `.dashboard`) erweitern, gesetzt je Ursache; testbar. Nutzen: Grundlage für den Punkt davor. · S · Cloud
853. `ios/App/DeployHistory.swift:331` — `.padding([.horizontal, .top])` drückt die Karte bei Querformat iPhone eng; `.contentMargins`/maximale Breite 600. Nutzen: lesbare Zeilen auf iPad. · S · Mac
854. `ios/App/DeployHistory.swift:332` — `.contain` lässt Überschrift, Text, Knopf getrennt; Überschrift+Text `.combine`, Knopf separat. Nutzen: weniger Wischen. · S · Mac
855. `ios/App/DeployHistory.swift:322` — Icon `lightbulb` gelb färben (`.symbolRenderingMode(.multicolor)`). Nutzen: visuelle Kennung. · S · Mac
856. `ios/App/FailureHint.swift:33` — Out-of-memory-Text nennt keine Option bei Vercel/Render; „On Vercel, set NODE_OPTIONS=--max-old-space-size=4096.“ / „Bei Vercel NODE_OPTIONS=--max-old-space-size=4096 setzen.“ anhängen. Nutzen: konkreter Schritt. · S · Cloud
857. `ios/App/FailureHint.swift:58` — Typfehler-Text: „run the build on your machine first“ → „run `tsc --noEmit` on your machine first“ / „erst lokal `tsc --noEmit` laufen lassen“. Nutzen: konkreter Befehl. · S · Cloud
858. `ios/App/FailureHint.swift:37` — Platz-Text „Clear the build cache“ ohne Wo; „Redeploy without cache in the dashboard.“ / „Im Dashboard ohne Cache neu deployen.“ Nutzen: Ort genannt. · S · Cloud

### RecentDeploysView (ios/App/RecentDeploysView.swift)

859. `ios/App/RecentDeploysView.swift:16` — Eigenes `NavigationStack` im Sheet: auf iPad öffnet das Log im kleinen Formblatt; `.presentationDetents([.medium, .large])` und auf iPad `.presentationSizing(.page)`. Nutzen: genug Platz für Logs. · S · Mac
860. `ios/App/RecentDeploysView.swift:19` — Erstes Laden mit Kreisel; Skelettzeilen wie in der Liste. Nutzen: ruhiger. · S · Mac
861. `ios/App/RecentDeploysView.swift:20` — Leerzustand als Text; `ContentUnavailableView` mit Icon `clock` und Hinweis „Deploys appear after a history was loaded“ / „Deploys erscheinen, sobald ein Verlauf geladen wurde“. Nutzen: erklärt warum leer. · S · Mac
862. `ios/App/RecentDeploysView.swift:20` — Ohne Projekte (keine Schlüssel) sagt die Ansicht „Keine Deploys“; stattdessen „No projects yet – add a key in Settings“ / „Noch keine Projekte – Schlüssel in den Einstellungen hinzufügen“. Nutzen: richtiger Grund. · S · Mac
863. `ios/App/RecentDeploysView.swift:22` — „Heute im Überblick“ mit „0 / 0 / 0“ bei leerer Liste ist Rauschen; nur zeigen, wenn mindestens eine Zahl > 0. Nutzen: ruhiger Leerzustand. · S · Mac
864. `ios/App/RecentDeploysView.swift:26` — `store.projects.first(where:)` je Zeile (60 × n); Dictionary einmal je body. Nutzen: Leistung. · S · Mac
865. `ios/App/RecentDeploysView.swift:27` — Zeile öffnet das Log auch bei erfolgreichen Deploys; für Erfolg das Projekt öffnen, für Fehler das Log (oder Einstellung). Nutzen: sinnvolles Ziel je Zustand. · S · Mac
866. `ios/App/RecentDeploysView.swift:29` — Kontextmenü nur „Projekt öffnen“; ergänzen „Copy commit“, „Open dashboard“, „History“. Nutzen: mehr Wege. · S · Mac
867. `ios/App/RecentDeploysView.swift:29` — Icon `square.stack.3d.up` für „Projekt öffnen“ unpassend; `arrow.up.forward.app`. Nutzen: verständliches Symbol. · S · Mac
868. `ios/App/RecentDeploysView.swift:32` — Zeile ohne Projekt (entfernt/ausgeblendet) ist nicht tippbar, sieht aber gleich aus; grau mit Hinweis „no longer listed“ / „nicht mehr gelistet“. Nutzen: kein toter Tipp. · S · Mac
869. `ios/App/RecentDeploysView.swift:35` — `.isHeader` doppelt (Section-Header sind schon Überschriften); entfernen. Nutzen: sauberer Code. · S · Mac
870. `ios/App/RecentDeploysView.swift:35` — Tagesüberschrift ohne Anzahl; „Today · 6 deploys“ / „Heute · 6 Deploys“. Nutzen: Überblick. · S · Mac
871. `ios/App/RecentDeploysView.swift:38` — Fehlerzahl in der Fußzeile unter den Einträgen; in die Überschrift („· 2 failed“) holen. Nutzen: vor dem Lesen sichtbar. · S · Mac
872. `ios/App/RecentDeploysView.swift:38` — Fehlerzahl in Warnfarbe; Fehler sind Fehler: `Color.errorText` und Icon. Nutzen: richtige Einstufung. · S · Mac
873. `ios/App/RecentDeploysView.swift:43` — Hinweis „1 Projekt nicht gelesen“ steht ganz unten; nach oben als Banner mit „Erneut versuchen“. Nutzen: Unvollständigkeit vor dem Lesen bekannt. · S · Mac
874. `ios/App/RecentDeploysView.swift:43` — Der Hinweis nennt nicht, welche Projekte fehlen; Namen anhängen (bei „Namen verbergen“ Ersatznamen). Nutzen: gezielt nachsehen. · S · Mac
875. `ios/App/RecentDeploysView.swift:43` — „1 Projekt nicht gelesen: die Liste kann unvollständig sein.“ → „1 Projekt konnte nicht gelesen werden, die Liste kann unvollständig sein.“ (passend zum Englischen). Nutzen: vollständiger Satz. · S · Cloud
876. `ios/App/RecentDeploysView.swift:44` — „\(unread) Projekte nicht gelesen“ → „\(unread) Projekte konnten nicht gelesen werden, …“. Nutzen: vollständiger Satz. · S · Cloud
877. `ios/App/RecentDeploysView.swift:48` — Titel „Recent deploys“ ohne Zeitraum; „Last 7 days“ / „Letzte 7 Tage“ als Untertitel. Nutzen: Zeitraum klar. · S · Mac
878. `ios/App/RecentDeploysView.swift:50` — „Done“ ohne `.keyboardShortcut(.cancelAction)` (Esc) und ohne ⌘W. Nutzen: iPad-Tastatur schließt das Blatt. · S · Mac
879. `ios/App/RecentDeploysView.swift:50` — „Fertig“ rechts, Filter fehlt; Menü links mit „All / Failed / Went live“ (HistoryFilter wiederverwenden). Nutzen: Fehler der Woche auf einen Blick. · S · Mac
880. `ios/App/RecentDeploysView.swift:17` — Keine Suche; `.searchable` nach Projekt oder Commit-Titel. Nutzen: bei 60 Einträgen schnell finden. · S · Mac
881. `ios/App/RecentDeploysView.swift:17` — Filter nach Plattform (Vercel/Render) fehlt. Nutzen: Fokus. · S · Mac
882. `ios/App/DeployTimeline.swift:42` — `build` mit Filterparameter (`failedOnly`, `provider`) erweitern, getestet. Nutzen: Grundlage für die Filter, ohne Xcode testbar. · S · Cloud
883. `ios/App/DeployTimeline.swift:42` — Grenze `limit: 60` schneidet still ab; `Day`-Liste mit `truncated: Bool` zurückgeben, damit die Ansicht „Older deploys not shown“ / „Ältere Deploys nicht gezeigt“ sagen kann. Nutzen: ehrliche Liste. · S · Cloud
884. `ios/App/RecentDeploysView.swift:51` — Lädt bei jedem Öffnen 8 Projekte nacheinander; parallel mit `TaskGroup` (max. 4 gleichzeitig). Nutzen: schneller voll. · M · Mac
885. `ios/App/RecentDeploysView.swift:63` — „Today at a glance“ rechnet nur aus den bis zu 60 Einträgen; bei vielen Deploys heute stimmt das, ältere Projekte (nicht unter den 8) fehlen aber: Fußnote „From the 8 most recently active projects“ / „Aus den 8 zuletzt aktiven Projekten“. Nutzen: Zahlen richtig einordnen. · S · Mac
886. `ios/App/RecentDeploysView.swift:65` — „Went live“ / „Failed“ als LabeledContent nicht tippbar; Tipp filtert die Liste darauf. Nutzen: Drill-down. · S · Mac
887. `ios/App/RecentDeploysView.swift:66` — „Failed 0“ in Normalfarbe, „Failed 3“ auch; ab 1 in `Color.errorText`. Nutzen: Auffälligkeit. · S · Mac
888. `ios/App/RecentDeploysView.swift:67` — „Wartet | 3 Projekte“ → „Warten | 3 Projekte“ oder Beschriftung „Waiting projects“ / „Wartende Projekte“ mit Zahl. Nutzen: Grammatik stimmt. · S · Cloud
889. `ios/App/RecentDeploysView.swift:69` — Namen der wartenden Projekte als Komma-Text ohne Grenze und nicht tippbar; als Chips/Links, die das Projekt öffnen, max. 5 + „+N“. Nutzen: direkter Sprung. · M · Mac
890. `ios/App/RecentDeploysView.swift:72` — „Heute im Überblick“ und „Heute“-Tag doppeln sich; Überblick in den Kopf des Heute-Abschnitts integrieren. Nutzen: weniger Wiederholung. · M · Mac
891. `ios/App/RecentDeploysView.swift:80` — Datum `.complete` („Mittwoch, 16. Dezember 2026“) ist bei AX5 zweizeilig; Wochentag + Datum ohne Jahr („Mi., 16. Dez.“). Nutzen: kürzer. · S · Mac
892. `ios/App/RecentDeploysView.swift:87` — Projektname als `.headline` ohne Plattform-Icon; kleines Icon davor. Nutzen: Zuordnung. · S · Mac
893. `ios/App/RecentDeploysView.swift:88` — Nur Uhrzeit, keine Dauer; Bauzeit „· 2 min“ wie im Projektverlauf. Nutzen: Ausreißer sehen. · S · Mac
894. `ios/App/RecentDeploysView.swift:94` — Zustand nur über Farbe; Icon (checkmark/xmark) davor. Nutzen: ohne Farbe lesbar. · S · Mac
895. `ios/App/RecentDeploysView.swift:94` — „jetzt live“-Markierung fehlt in der Timeline (`r.current`); Kapsel wie im Verlauf. Nutzen: aktueller Stand je Projekt. · S · Mac
896. `ios/App/RecentDeploysView.swift:95` — Kein Kurz-SHA in der Zeile; ergänzen (monospaced). Nutzen: eindeutig. · S · Mac
897. `ios/App/RecentDeploysView.swift:99` — `.combine` liest „shop-web, 14:05, READY, fix login“; eigenes Label „shop-web went live at 14:05: fix login“ / „shop-web ging um 14:05 live: fix login“. Nutzen: natürlicher Satz. · S · Mac
898. `ios/App/RecentDeploysView.swift:107` — `HistoryCache.load` für alle Projekte synchron auf dem MainActor (bei 200 Projekten spürbar); in `Task.detached` lesen. Nutzen: Blatt öffnet ohne Ruckeln. · M · Mac
899. `ios/App/RecentDeploysView.swift:109` — `show()` baut die ganze Timeline nach jedem Projekt neu und die Liste springt; Einfügen mit `withAnimation` (bei Reduce Motion ohne). Nutzen: ruhigeres Nachladen. · S · Mac
900. `ios/App/RecentDeploysView.swift:113` — Nur 8 Projekte werden frisch gelesen; die übrigen zeigen Cache ohne Altersangabe. „Saved“-Markierung für Einträge aus dem Cache. Nutzen: Frische erkennbar. · M · Mac
901. `ios/App/RecentDeploysView.swift:114` — Offline: 8 Abrufe scheitern nacheinander mit Timeout; bei `store.offline` nur Cache zeigen und „Offline“-Banner. Nutzen: kein Warten. · S · Mac
902. `ios/App/RecentDeploysView.swift:118` — `unread` bleibt nach einem erfolgreichen zweiten Laden auf dem alten Wert, wenn `generation` wechselt; am Anfang von `load` zurücksetzen. Nutzen: kein veralteter Hinweis. · S · Mac
903. `ios/App/RecentDeploysView.swift:17` — iPad Querformat: zweispaltig (Liste links, Log rechts) mit `NavigationSplitView` im Sheet. Nutzen: schneller durchklicken. · L · Mac
904. `ios/App/RecentDeploysView.swift:17` — Pfeiltasten-Navigation und Return öffnet Log (`List(selection:)`). Nutzen: Tastatur. · M · Mac
905. `ios/App/RecentDeploysView.swift:17` — Export „Share as text“ / „Als Text teilen“ (Tag, Projekt, Zustand, Uhrzeit – ohne Commit-Text) für Standups. Nutzen: Wochenbericht. · M · Mac
906. `ios/App/DeployTimeline.swift:34` — `today` zählt „canceled“ weder als live noch failed; dritte Zahl `canceled` ergänzen. Nutzen: Summe stimmt. · S · Cloud
907. `ios/App/DeployTimeline.swift:42` — Zeitraum fest 7 Tage; Parameter vorhanden, Ansicht bietet keinen Wechsel; Picker „7 / 14 / 30 Tage“. Nutzen: längerer Rückblick. · S · Mac
908. `ios/App/RecentDeploysView.swift:56` — `open(p)` schließt das Blatt ohne Animation-Hinweis; auf iPad bleibt der Kontext verloren. Nach dem Öffnen Projekt in der Liste kurz hervorheben. Nutzen: Orientierung. · S · Mac
909. `ios/App/RecentDeploysView.swift:31` — `accessibilityAction` „Projekt öffnen“ gut; zusätzlich `accessibilityHint` „Opens the build log“ / „Öffnet das Build-Log“ für den Standard-Tipp. Nutzen: VoiceOver weiß, was Tipp tut. · S · Mac
910. `ios/App/RecentDeploysView.swift:52` — Nach Pull-to-refresh Haptik. Nutzen: Rückmeldung. · S · Mac

### EnvNamesView (ios/App/EnvNamesView.swift)

911. `ios/App/EnvNames.swift:13` — Vercel liefert denselben Schlüssel mehrfach (je Ziel/Branch ein Eintrag); `id = name` ist dann doppelt und SwiftUI-`ForEach` zeigt falsche Zeilen. In `vercel()` nach Namen zusammenführen (Ziele vereinigen, jüngstes `changed`), mit Test. Nutzen: korrekte Liste. · S · Cloud
912. `ios/App/EnvNames.swift:17` — `gitBranch` (Preview-Variable nur für einen Branch) mitlesen und als Ziel „preview (feature-x)“ zeigen. Nutzen: Branch-Variablen erkennbar. · S · Cloud
913. `ios/App/EnvNames.swift:13` — Vercel-`type` (plain, encrypted, sensitive, system) mitlesen (ohne Wert) und als Etikett anbieten. Nutzen: sieht, welche als sensibel markiert sind. · S · Cloud
914. `ios/App/EnvNames.swift:42` — Render `limit=100` ohne Seiten: ab 101 Variablen fehlen Namen still. Cursor-Seiten lesen oder „100+“-Hinweis setzen. Nutzen: vollständig oder ehrlich. · M · Cloud
915. `ios/App/EnvNames.swift:9` — Ziele kommen als Rohwörter „development, preview, production“; Übersetzung `targetLabel` („Production“, „Preview“, „Development“ / gleich im Deutschen, aber großgeschrieben) mit Test. Nutzen: lesbare Ziele. · S · Cloud
916. `ios/App/EnvNames.swift:28` — `differences` kennt „development“ nicht; „Only in development“ / „Nur in Development“ ergänzen. Nutzen: vollständiger Vergleich. · S · Cloud
917. `ios/App/EnvNames.swift:10` — Neue Hilfe `EnvName.suspicious` (Namen mit Leerzeichen, Kleinbuchstaben-Mix, Tippfehler-Paare wie `DATABSE_URL`/`DATABASE_URL`). Nutzen: Tippfehler finden, testbar. · M · Cloud
918. `ios/App/EnvNamesView.swift:13` — Fehler als roter Text ohne Icon/Knopf; `ContentUnavailableView` mit „Erneut versuchen“. Nutzen: Ausweg. · S · Mac
919. `ios/App/EnvNamesView.swift:13` — Fehler und alte Namen gleichzeitig: Fehler oben, Liste bleibt; Text „Could not refresh“ / „Konnte nicht aktualisieren“ statt nackter Meldung. Nutzen: Kontext klar. · S · Mac
920. `ios/App/EnvNamesView.swift:15` — „No variables.“ als Text; `ContentUnavailableView` „No environment variables“ / „Keine Umgebungsvariablen“ mit Icon `key`. Nutzen: einheitlich. · S · Mac
921. `ios/App/EnvNamesView.swift:42` — Demo setzt `names = []` und zeigt „Keine Variablen“; Demo-Daten mit erfundenen Namen (`DATABASE_URL`, `NEXT_PUBLIC_API_BASE`) in DemoExtras.swift (Logik, Cloud) und hier statt `[]` nutzen. Nutzen: Funktion in der Demo sichtbar. · S · Mac
922. `ios/App/EnvNamesView.swift:17` — Hinweis „In den letzten 7 Tagen geändert: …“ steht als lose Zeile ohne Abschnitt; eigener Abschnitt „Recently changed“ / „Kürzlich geändert“ oben. Nutzen: klare Gliederung. · S · Mac
923. `ios/App/EnvNamesView.swift:17` — Liste der geänderten Namen als Komma-Text; einzelne Zeilen mit Zeit. Nutzen: bei vielen Namen lesbar. · S · Mac
924. `ios/App/EnvNamesView.swift:17` — Hinweis um Bezug zum letzten Fehler ergänzen: „changed after the last good deploy“ / „nach dem letzten guten Deploy geändert“ (Vergleich mit HistoryCache). Nutzen: wahrscheinliche Ursache. · M · Mac
925. `ios/App/HistoryInsight.swift:98` — `envChangedSince(names, date)` neben `recentEnvChanges` für „seit dem letzten guten Deploy“ mit Test. Nutzen: Grundlage, testbar. · S · Cloud
926. `ios/App/EnvNamesView.swift:21` — Unterschiede als Komma-Texte; je Name eine Zeile mit Etikett „Prod only“/„Preview only“. Nutzen: lesbar, VoiceOver einzeln. · S · Mac
927. `ios/App/EnvNamesView.swift:22` — Englisch „Only in production/preview“ klein, Deutsch „Nur in Production/Preview“ groß; beide als Vercel-Eigennamen groß: „Only in Production“ / „Only in Preview“. Nutzen: gleiche Schreibweise in beiden Sprachen. · S · Cloud
928. `ios/App/EnvNamesView.swift:20` — Unterschiede-Abschnitt ohne Erklärung; Fußzeile „A name missing in one place often explains ‘works on preview’.“ / „Ein fehlender Name erklärt oft ‚geht in Preview‘.“ Nutzen: Nutzen klar. · S · Mac
929. `ios/App/EnvNamesView.swift:25` — Abschnittstitel „Names (values are never shown)“ ist lang und wird groß geschrieben; Titel „Names“ / „Namen“ und Satz in die Fußzeile. Nutzen: kürzer. · S · Mac
930. `ios/App/EnvNamesView.swift:25` — Anzahl im Titel „Names · 24“ / „Namen · 24“. Nutzen: Umfang sichtbar. · S · Mac
931. `ios/App/EnvNamesView.swift:26` — Keine Suche bei 100 Namen; `.searchable` mit Filter auf Namen. Nutzen: schnell finden. · S · Mac
932. `ios/App/EnvNamesView.swift:26` — Gruppierung nach Präfix (`NEXT_PUBLIC_`, `DATABASE_`) oder nach Ziel per Menü. Nutzen: Struktur. · M · Mac
933. `ios/App/EnvNamesView.swift:26` — Sortierung „Name / Last changed“ / „Name / Zuletzt geändert“. Nutzen: neue Änderungen oben. · S · Mac
934. `ios/App/EnvNamesView.swift:28` — Kontextmenü „Copy name“ / „Namen kopieren“ (Wert gibt es nicht). Nutzen: in Code/Chat übernehmen. · S · Mac
935. `ios/App/EnvNamesView.swift:28` — Lange Namen (`NEXT_PUBLIC_FEATURE_FLAG_CHECKOUT_V2_ENABLED`) brechen mitten im Wort um; `.lineLimit(2).truncationMode(.middle)` und `minimumScaleFactor(0.8)`. Nutzen: lesbar. · S · Mac
936. `ios/App/EnvNamesView.swift:28` — VoiceOver liest Unterstriche als „Unterstrich“; `accessibilityLabel` mit Leerzeichen statt `_`. Nutzen: flüssiger vorgelesen. · S · Mac
937. `ios/App/EnvNamesView.swift:28` — VStack ohne `.combine`; Name und Ziele als ein Element. Nutzen: ein Wisch je Variable. · S · Mac
938. `ios/App/EnvNamesView.swift:29` — Ziele als Text; farbige Kapseln (Prod/Preview/Dev). Nutzen: auf einen Blick. · S · Mac
939. `ios/App/EnvNamesView.swift:29` — Render ohne Ziele zeigt keinen Untertext; „all deploys“ / „alle Deploys“. Nutzen: kein leerer Untertitel. · S · Mac
940. `ios/App/EnvNamesView.swift:29` — „changed 3 days ago“ / „geändert vor 3 Tagen“ in Warnfarbe, wenn < 7 Tage. Nutzen: frische Änderungen erkennbar. · S · Mac
941. `ios/App/EnvNamesView.swift:34` — Laden ohne Label; `ProgressView(L("Reading names …", "Namen werden gelesen …"))`. Nutzen: VoiceOver und Kontext. · S · Mac
942. `ios/App/EnvNamesView.swift:36` — Titel „Variables“ vs. Link „Environment variables“; „Environment variables“ / „Umgebungsvariablen“ (inline). Nutzen: einheitlich. · S · Mac
943. `ios/App/EnvNamesView.swift:36` — Titel ohne Projektname; principal mit Projektname. Nutzen: Kontext auf iPad. · S · Mac
944. `ios/App/EnvNamesView.swift:46` — Render ohne Schlüssel: `token(.render) ?? ""` führt zu 401 mit generischer Meldung; vorher prüfen und „Add a Render key in Settings“ / „Render-Schlüssel in den Einstellungen hinzufügen“ zeigen. Nutzen: richtiger Hinweis. · S · Mac
945. `ios/App/EnvNamesView.swift:49` — Offline gibt es keinen Cache; Namen (nie Werte) wie HistoryCache speichern und offline mit „Saved from …“ zeigen. Nutzen: offline nutzbar. · M · Mac
946. `ios/App/EnvNamesView.swift:37` — `.task` lädt bei jeder Rückkehr neu; nur wenn `names == nil`. Nutzen: weniger Abrufe. · S · Mac
947. `ios/App/EnvNamesView.swift:12` — Link „Im Dashboard bearbeiten“ / „Edit in the dashboard“ (Vercel: `/settings/environment-variables`, Render: `/env`) oben rechts. Nutzen: Werte ändern, wo es geht. · S · Mac
948. `ios/App/EnvNamesView.swift:12` — Teilen der Namensliste („Share names“ / „Namen teilen“, nur Namen und Ziele) für Checklisten. Nutzen: Abgleich mit Team. · S · Mac
949. `ios/App/EnvNamesView.swift:12` — Vergleich mit einem zweiten Projekt aus demselben Repo („Compare with …“ / „Vergleichen mit …“). Nutzen: fehlende Namen zwischen Staging und Prod. · L · Mac
950. `ios/App/EnvNamesView.swift:12` — iPad: zweispaltig (Unterschiede links, Namen rechts) ab regular width. Nutzen: Platz. · M · Mac

### KeyHealthView (ios/App/KeyHealthView.swift)

951. `ios/App/KeyHealth.swift:14` — Limits liegen nur im Speicher; nach App-Start steht überall „noch nicht gesehen“. `Limit` ist `Codable`: in UserDefaults spiegeln, mit Test. Nutzen: Seite sofort aussagekräftig. · S · Cloud
952. `ios/App/KeyHealthView.swift:7` — Hosts-Liste fest; Zeile für GitHub erscheint auch ohne GitHub-Schlüssel mit „noch nicht gesehen“; nur Hosts mit Schlüssel zeigen. Nutzen: kein Rauschen. · S · Mac
953. `ios/App/KeyHealthView.swift:11` — Abschnittstitel „Limits seen in the last answers“ → „API calls left“ / „Übrige API-Aufrufe“. Nutzen: sagt, worum es geht. · S · Cloud
954. `ios/App/KeyHealthView.swift:16` — „4.500 of 5.000 left“ ohne Zurücksetz-Zeit; `resetAt` ist da: „· resets 14:05“ / „· neu ab 14:05“. Nutzen: Wann wieder voll. · S · Mac
955. `ios/App/KeyHealth.swift:38` — Text-Funktion `limitText(_:now:)` („4,500 of 5,000 left, resets in 12 min“) mit Zahlformat und Test. Nutzen: Grundlage, testbar. · S · Cloud
956. `ios/App/KeyHealthView.swift:16` — Zahlen ohne Tausendertrennung („4500 von 5000“); `formatted()` mit `appLocale`. Nutzen: lesbar. · S · Mac
957. `ios/App/KeyHealthView.swift:17` — Niedriger Stand nur farbig; `ProgressView(value:)` als Balken und Icon `exclamationmark.triangle` bei low. Nutzen: ohne Farbe erkennbar. · S · Mac
958. `ios/App/KeyHealthView.swift:17` — `seen` (wann gemessen) wird nicht gezeigt; „seen 3 min ago“ / „vor 3 Min. gesehen“. Nutzen: Alter des Werts. · S · Mac
959. `ios/App/KeyHealthView.swift:19` — `LocalizedStringKey(name)` bei „not seen“, `Text(name)` sonst; einheitlich `Text(verbatim:)`. Nutzen: kein ungewollter Lokalisierungs-Lookup. · S · Mac
960. `ios/App/KeyHealthView.swift:19` — „not seen yet“ → „no answer read yet“ / „noch keine Antwort gelesen“. Nutzen: erklärt, warum leer. · S · Cloud
961. ✅ `ios/App/KeyHealthView.swift:25` — `k.rawValue.capitalized` ergibt „Github“ (falsch geschrieben) und „Vercel“; Anzeigenamen „GitHub“, „Vercel“, „Render“ als `displayName` an `TokenKey`. Nutzen: korrekter Markenname. · S · Mac — erledigt: „GitHub“
962. `ios/App/KeyHealthView.swift:23` — Keine gespeicherten Schlüssel: Abschnitt leer mit nur Fußzeile; Zeile „No keys saved“ / „Keine Schlüssel gespeichert“ mit Link zu Einstellungen. Nutzen: kein leerer Abschnitt. · S · Mac
963. `ios/App/KeyHealth.swift:48` — Text `ageText(days:)`: 0 → „today“ / „heute“, 1 → „yesterday“ / „gestern“, sonst „\(n) days ago“ mit Test. Nutzen: kein „vor 0 Tagen“/„vor 1 Tagen“. · S · Cloud
964. ✅ `ios/App/KeyHealthView.swift:27` — „saved 1 days ago“ / „vor 1 Tagen gespeichert“ Plural falsch; neue `ageText` nutzen. Nutzen: korrekte Grammatik. · S · Mac — erledigt: heute/gestern/vor n Tagen
965. `ios/App/KeyHealthView.swift:27` — „saved earlier“ / „früher gespeichert“ für Schlüssel vom Mac ohne Datum; „saved before this was tracked“ / „gespeichert, bevor das Alter gemerkt wurde“. Nutzen: erklärt fehlendes Datum. · S · Cloud
966. `ios/App/KeyHealthView.swift:28` — Alter über 90 Tage nur in Warnfarbe; Zeile tippbar „Replace key …“ / „Schlüssel ersetzen …“ (öffnet Schlüssel-Formular). Nutzen: direkter Weg. · S · Mac
967. `ios/App/KeyHealthView.swift:28` — Schlüssel vom Mac (iPhone-Link) und eigene sind nicht unterschieden; Herkunft „from your Mac“ / „vom Mac“ zeigen. Nutzen: wo erneuern. · S · Mac
968. `ios/App/KeyHealthView.swift:34` — „Das GitHub-Token ist abgelaufen.“ ohne Handlung; Knopf „Create a new token“ / „Neues Token erstellen“ (github.com/settings/tokens). Nutzen: Ausweg. · S · Mac
969. `ios/App/KeyHealth.swift:40` — `.soon(days: 0)` ergibt „endet in 0 Tagen“; Text-Funktion `expiryText` (heute/morgen/in n Tagen) mit Test. Nutzen: korrekter Text. · S · Cloud
970. `ios/App/KeyHealthView.swift:35` — „ends in 1 days“ Plural falsch; `expiryText` nutzen. Nutzen: Grammatik. · S · Mac
971. `ios/App/KeyHealthView.swift:36` — Ablaufdatum nur als „in 40 Tagen“; zusätzlich Datum „(30 Jan)“. Nutzen: in Kalender übernehmbar. · S · Mac
972. `ios/App/KeyHealthView.swift:36` — Erinnerung: Knopf „Remind me 7 days before“ / „7 Tage vorher erinnern“ (lokale Mitteilung). Nutzen: Ablauf nicht verpassen. · M · Mac
973. `ios/App/KeyHealthView.swift:39` — Fußzeile „sollte erneuert werden“ → „lohnt sich zu erneuern“ entspricht dem Englischen „is worth replacing“. Nutzen: gleicher Ton. · S · Cloud
974. `ios/App/KeyHealthView.swift:41` — Kein Pull-to-refresh (liest nichts neu, laut Kopf); Hinweis in der Fußzeile „Updated as the app reads“ / „Aktualisiert sich, während die App liest“. Nutzen: Erwartung klar. · S · Mac
975. `ios/App/KeyHealthView.swift:41` — Werte ändern sich nicht live, weil `KeyHealth` kein Observable ist; `TimelineView(.periodic(by: 10))` um die Liste. Nutzen: aktuelle Werte. · S · Mac
976. `ios/App/KeyHealthView.swift:10` — Bei AX5 werden „4500 von 5000 übrig“ und Hostname gequetscht; LabeledContent ab AX als VStack. Nutzen: kein Abschneiden. · S · Mac
977. `ios/App/KeyHealthView.swift:10` — Rechte des GitHub-Tokens (Scopes aus `x-oauth-scopes`) anzeigen, ohne Token selbst. Nutzen: fehlende Rechte erkennen. · M · Mac
978. `ios/App/KeyHealth.swift:19` — `note` liest zusätzlich `x-oauth-scopes` (nur Namen der Rechte) und speichert sie; Test. Nutzen: Grundlage für den Punkt davor. · S · Cloud
979. `ios/App/KeyHealthView.swift:10` — VoiceOver: Low-Zustand per `accessibilityValue(L("low", "knapp"))`. Nutzen: Zustand ohne Farbe. · S · Mac
980. `ios/App/KeyHealthView.swift:23` — Vercel-Team-Schlüssel ausgeblendet; stattdessen Team-Name/Kennung als eigene Zeile „Vercel team“ / „Vercel-Team“ (nicht geheim). Nutzen: weiß, welches Team gelesen wird. · S · Mac

### PhoneHealthCard (ios/App/HealthViews.swift)

981. `ios/App/HealthViews.swift:9` — `outages` und `average` lesen `HistoryCache.load` für alle Projekte je Neuzeichnen von der Platte (zweimal); in `@State` cachen und bei `store.projects`-Änderung neu rechnen. Nutzen: flüssige Liste. · M · Mac
982. `ios/App/HealthViews.swift:14` — Zeile „Zustand B · 72 von 100 (beobachten) · 5 Projekte gelesen“ zu lang, bei AX5 vierzeilig; zwei Zeilen (Note groß, Rest klein). Nutzen: lesbar. · S · Mac
983. `ios/App/InsightsLogic.swift:7` — Schwellen 80/50 und Wörter „gut/beobachten/schlecht“ stehen in der View; `HealthGrade.word(score)` und `HealthGrade.icon(score)` in die Logik mit Test. Nutzen: eine Quelle, testbar. · S · Cloud
984. `ios/App/HealthViews.swift:15` — „watch“ / „beobachten“ → „fair“ / „mittel“ (Adjektiv wie „gut/schlecht“). Nutzen: gleiche Wortart. · S · Cloud
985. `ios/App/HealthViews.swift:14` — „Health“ / „Zustand“: „Zustand“ ist mehrdeutig (Status ist auch Zustand); „Gesundheit“ / „Health“ oder „Deploy-Note“. Nutzen: eindeutig. · S · Cloud
986. `ios/App/HealthViews.swift:17` — Herz-Icons (heart, heart.slash) unterscheiden sich kaum; zusätzlich Note-Buchstabe im Kreis. Nutzen: erkennbar. · S · Mac
987. `ios/App/HealthViews.swift:13` — Note nicht erklärt; Tipp öffnet Popover „How the score is made“ / „So entsteht die Note“ (Formel aus HealthFormula). Nutzen: Vertrauen. · M · Mac
988. `ios/App/HealthViews.swift:13` — Note ohne Trend; „↑ 4 since last week“ / „↑ 4 seit letzter Woche“ (Wert gemerkt). Nutzen: Entwicklung sehen. · M · Mac
989. `ios/App/HealthViews.swift:21` — Viele Ausfälle (20) machen die Karte riesig; max. 3 zeigen und „+17 more“ / „+17 weitere“ (öffnet Filter `is:failed`). Nutzen: Liste bleibt sichtbar. · S · Mac
990. `ios/App/HealthViews.swift:25` — Rotes Icon `.red` statt `Color.errorText`. Nutzen: Kontrast. · S · Mac
991. ✅ `ios/App/HealthViews.swift:28` — „seit vor 3 Stunden“ (relative() liefert „vor …“): grammatisch falsch, englisch „since 3 hours ago“ ebenso. Dauer „for 3 h“ / „seit 3 Std.“ nutzen. Nutzen: korrektes Deutsch. · S · Mac — erledigt: „begann vor …“
992. `ios/App/PhoneHealth.swift:7` — `sinceText(_:now:)` („for 3 h“ / „seit 3 Std.“, „for 2 days“ / „seit 2 Tagen“) mit Test. Nutzen: Grundlage für die Punkte davor und danach. · S · Cloud
993. ✅ `ios/App/HealthViews.swift:33` — VoiceOver-Label „Ausfall: shop-web, seit vor 3 Stunden“ hat denselben Grammatikfehler; `sinceText` nutzen. Nutzen: korrekt vorgelesen. · S · Mac — erledigt: „begann vor …“
994. `ios/App/HealthViews.swift:32` — `.buttonStyle(.plain)` ohne Mindesthöhe; `.frame(minHeight: 44).contentShape(Rectangle())`. Nutzen: Tap-Ziel. · S · Mac
995. `ios/App/HealthViews.swift:33` — `accessibilityHint(L("Opens the project", "Öffnet das Projekt"))`. Nutzen: Tipp-Ergebnis klar. · S · Mac
996. `ios/App/HealthViews.swift:23` — Ausfall-Zeile ohne Plattform; kleines Icon/„Vercel“. Nutzen: Statusseite zuordnen. · S · Mac
997. `ios/App/HealthViews.swift:23` — Kontextmenü an der Ausfall-Zeile: „Open log“ / „Log öffnen“, „Mute 1 hour“ / „1 Stunde stumm“. Nutzen: schneller handeln. · M · Mac
998. `ios/App/HealthViews.swift:26` — Name `lineLimit(1)` bei AX5; zwei Zeilen erlauben (`AdaptiveLayout.titleLines`). Nutzen: Name lesbar. · S · Mac
999. `ios/App/HealthViews.swift:38` — Statusseiten-Link öffnet Safari; Label „Status page of Vercel“ → „Is Vercel down? Status page“ / „Ist Vercel gestört? Statusseite“. Nutzen: Zweck klar. · S · Cloud
1000. `ios/App/HealthViews.swift:39` — Link in `.footnote` ist kleiner als 44 pt; Mindesthöhe. Nutzen: Tap-Ziel. · S · Mac
1001. `ios/App/HealthViews.swift:42` — Fußtext erscheint immer; nur zeigen, wenn Projekte ohne geladenen Verlauf existieren, mit Zahl „3 projects without history yet“ / „3 Projekte noch ohne Verlauf“. Nutzen: weniger Text, konkreter. · S · Mac
1002. `ios/App/PhoneHealth.swift:46` — `average` gibt Zahl der gelesenen Projekte; zusätzlich Zahl der nicht gelesenen zurückgeben. Nutzen: Grundlage für den Punkt davor, testbar. · S · Cloud
1003. `ios/App/HealthViews.swift:42` — „ein Projekt öffnen, um seinen Verlauf zu lesen“ → Knopf „Read all histories“ / „Alle Verläufe lesen“ (nur lesen, gedrosselt). Nutzen: vollständige Note mit einem Tipp. · M · Mac
1004. `ios/App/HealthViews.swift:12` — Karte ohne Überschrift-Trait; erste Zeile `accessibilityAddTraits(.isHeader)`. Nutzen: Rotor. · S · Mac
1005. `ios/App/HealthViews.swift:12` — Alles gesund (100, keine Ausfälle): Karte kompakt einzeilig „All good · A“ / „Alles gut · A“. Nutzen: Platz für Liste. · S · Mac
1006. `ios/App/HealthViews.swift:12` — Karte einklappbar/ausblendbar (Einstellung „Show health card“ / „Zustandskarte zeigen“). Nutzen: Nutzerwahl. · S · Mac
1007. `ios/App/HealthViews.swift:12` — Neuer Ausfall seit letztem Öffnen: Zeile kurz hervorheben (ohne Animation bei Reduce Motion). Nutzen: Neues fällt auf. · S · Mac
1008. `ios/App/HealthViews.swift:19` — Farbe der Note (`successText`) und Herz-Icon gleich gefärbt; im Dunkelmodus prüfen (Contrast-Test um `successText` auf `systemGroupedBackground` ergänzen). Nutzen: 4,5:1. · S · Mac
1009. `ios/App/HealthViews.swift:9` — Offline: Karte zeigt alte Ausfälle ohne Hinweis; „(saved)“ / „(gespeichert)“ ergänzen. Nutzen: Frische klar. · S · Mac

### AutopilotCard (ios/App/AutopilotCard.swift)

1010. `ios/App/AutopilotCard.swift:12` — Stand bis 24 h wird ohne Warnung gezeigt; ab 1 h Zeitangabe in Warnfarbe und „(old)“ / „(alt)“. Nutzen: kein veralteter Eindruck. · S · Mac
1011. `ios/App/AutopilotCard.swift:14` — `live`-Zähler filtert alle Projekte bei jedem Neuzeichnen; in Logik (`DeployTimeline` oder `PhoneHealth`) als `liveToday(projects:now:)` mit Test. Nutzen: testbar. · S · Mac
1012. `ios/App/AutopilotCard.swift:16` — Icon `bolt.slash` für „Speed aus“ sieht wie Fehler aus; `bolt` grau. Nutzen: kein Fehlalarm. · S · Mac
1013. `ios/App/AutopilotCard.swift:16` — Überschrift ohne `.isHeader`; ergänzen. Nutzen: Rotor. · S · Mac
1014. `ios/App/AutopilotCard.swift:17` — „3 open“ / „3 offen“ sagt nicht, was offen ist; „open PRs: 3“ / „offene PRs: 3“. Nutzen: verständlich. · S · Cloud
1015. `ios/App/AutopilotCard.swift:18` — „2 merged today“ / „2 heute gemergt“ ok; bei 0 weglassen. Nutzen: weniger Rauschen. · S · Mac
1016. `ios/App/AutopilotCard.swift:19` — „0 live today“ wird immer gezeigt; bei 0 weglassen. Nutzen: kürzere Zeile. · S · Mac
1017. `ios/App/AutopilotCard.swift:17` — Zahlen-Zeile mit „·“ bricht bei AX5 unschön; als drei kleine Kacheln (Zahl groß, Wort klein) in `ViewThatFits`. Nutzen: lesbar. · M · Mac
1018. `ios/App/AutopilotCard.swift:20` — „Speed mode on“ ohne Erklärung; `help`/Fußnote „Merges and deploys without waiting“ / „Merged und deployt ohne zu warten“ (Wortlaut wie auf dem Mac). Nutzen: Begriff erklärt. · S · Mac
1019. `ios/App/AutopilotCard.swift:21` — „Conflicts: 2“ / „Konflikte: 2“ → „Merge conflicts: 2“ / „Merge-Konflikte: 2“. Nutzen: eindeutig. · S · Cloud
1020. `ios/App/AutopilotCard.swift:22` — „Mac disk full in 3 days“ / „Mac-Platte voll in 3 Tagen“ → „Mac storage full in 3 days“ / „Mac-Speicher voll in 3 Tagen“. Nutzen: zeitgemäßes Wort. · S · Cloud
1021. `ios/App/AutopilotCard.swift:22` — Warnungen (Konflikte, Platte, Claude-Limit) stehen unter den Zahlen; nach oben, wenn vorhanden. Nutzen: Probleme zuerst. · S · Mac
1022. `ios/App/AutopilotCard.swift:22` — Platte voll in ≤ 1 Tag in `Color.errorText`. Nutzen: Dringlichkeit abgestuft. · S · Mac
1023. `ios/App/AutopilotCard.swift:24` — „Claude am Limit bis 16. Dez. 2026, 18:00“ – Datum heute unnötig; nur Uhrzeit, wenn heute. Nutzen: kürzer. · S · Mac
1024. `ios/App/AutopilotCard.swift:25` — „Claude at its limit“ / „Claude am Limit“ → „Claude limit reached“ / „Claude-Limit erreicht“. Nutzen: klarer. · S · Cloud
1025. `ios/App/AutopilotCard.swift:27` — „Von deinem Mac, vor 5 Minuten“ aktualisiert sich nicht; `TimelineView(.periodic(by: 60))`. Nutzen: richtige Zeitangabe. · S · Mac
1026. `ios/App/AutopilotCard.swift:27` — Mac-Name fehlt bei mehreren Macs; Namen aus dem Link nennen „From Studio-Mac“ / „Von Studio-Mac“ (ohne echte Gerätenamen in Tests). Nutzen: Quelle klar. · S · Mac
1027. `ios/App/AutopilotCard.swift:29` — `.combine` liest die ganze Karte als einen langen Satz; Überschrift separat, Zahlen als `accessibilityLabel` in Satzform. Nutzen: verständlich vorgelesen. · S · Mac
1028. `ios/App/AutopilotCard.swift:15` — Karte nicht tippbar; Tipp öffnet eine Detailseite mit allen Werten und Zeitpunkt. Nutzen: mehr Info ohne Platz in der Liste. · M · Mac
1029. `ios/App/AutopilotCard.swift:17` — „open PRs“ tippbar → Liste mit Filter „PRs waiting“. Nutzen: Drill-down. · S · Mac
1030. `ios/App/AutopilotCard.swift:12` — Abgelaufener Stand (> 24 h) blendet die Karte kommentarlos aus; stattdessen Zeile „Mac not seen for 2 days“ / „Mac seit 2 Tagen nicht gesehen“. Nutzen: Nutzer merkt, dass der Link schweigt. · S · Mac
1031. `ios/App/AutopilotCard.swift:12` — `staleAfter` und Alters-Stufen als Logik (`AutopilotAge.level(at:now:)`) in eine kompilierte Datei mit Test. Nutzen: testbar. · S · Mac
1032. `ios/App/AutopilotCard.swift:15` — Karte einklappbar (nur Kopfzeile), Zustand gemerkt. Nutzen: Platz. · S · Mac
1033. `ios/App/AutopilotCard.swift:24` — Claude-Limit-Zeile ohne Icon; `hourglass` voranstellen. Nutzen: erkennbar. · S · Mac

### StatusCard (ios/App/StatusCard.swift)

1034. ✅ `ios/App/StatusCard.swift:12` — „1 commits waiting“ / „1 Commits warten“ falscher Plural; `plural(n, ("commit waiting", "Commit wartet"), ("commits waiting", "Commits warten"))`. Nutzen: korrekte Grammatik auf geteilten Bildern. · S · Mac — erledigt: plural()
1035. ✅ `ios/App/StatusCard.swift:13` — „Live seit vor 3 Stunden“ / „Live since 3 hours ago“ grammatisch falsch; „Live for 3 h“ / „Seit 3 Std. live“ (PhoneHealth.sinceText). Nutzen: korrekter Satz. · S · Mac — erledigt: „Live gegangen vor …“
1036. `ios/App/StatusCard.swift:13` — Relative Zeit im Bild veraltet beim Empfänger; absolute Zeit „Live since 16 Dec, 14:05“ / „Live seit 16. Dez., 14:05“. Nutzen: Bild bleibt wahr. · S · Mac
1037. `ios/App/StatusCard.swift:14` — Kein „Stand“-Zeitpunkt; Fußzeile „As of 14:05“ / „Stand 14:05“. Nutzen: Empfänger weiß, wie alt. · S · Mac
1038. `ios/App/StatusCard.swift:11` — Zustandsfarbe `project.tint` auf Weiß (Orange/Gelb) unter 4,5:1; die Kontrastfarben `Color.*Text` für hellen Grund nehmen. Nutzen: lesbar. · S · Mac
1039. `ios/App/StatusCard.swift:16` — Feste Breite 320 und weißer Grund ohne Rundung; `clipShape(RoundedRectangle(cornerRadius: 16))` und dünner Rand. Nutzen: ansprechender in Chats. · S · Mac
1040. `ios/App/StatusCard.swift:16` — `environment(\.colorScheme, .light)` setzt hell, aber Dynamic Type folgt dem Gerät (AX5 sprengt 320 pt); `.dynamicTypeSize(.large)` fest. Nutzen: Bild immer gleich. · S · Mac
1041. `ios/App/StatusCard.swift:10` — Lange Namen (60 Zeichen) brechen dreizeilig; `lineLimit(2)` und `minimumScaleFactor(0.7)`. Nutzen: Karte bleibt kompakt. · S · Mac
1042. `ios/App/StatusCard.swift:11` — Bei laufendem Build steht nur „baut“; Restzeit („noch etwa 2 min“) ergänzen. Nutzen: aussagekräftiger. · S · Mac
1043. `ios/App/StatusCard.swift:11` — Bei Fehlschlag die wahrscheinliche Ursache (ein Satz, ohne Log-Zeilen) ergänzen, wenn `CauseMemo` sie kennt. Nutzen: Empfänger versteht den Fehler. · M · Mac
1044. `ios/App/StatusCard.swift:14` — „Vercel · Deploy Center“ klein grau, mit App-Icon-Marke links. Nutzen: Absender erkennbar. · S · Mac
1045. `ios/App/StatusCard.swift:22` — `r.scale = 3` fest; `@Environment(\.displayScale)` übergeben. Nutzen: richtige Auflösung auf iPad/iPhone SE. · S · Mac
1046. `ios/App/StatusCard.swift:20` — Bild ohne Beschreibung; zusätzlich `accessibilityLabel` am Teilen-Knopf „Share a picture of the status: shop-web, live“ / „Bild des Status teilen: shop-web, live“. Nutzen: VoiceOver weiß, was geteilt wird. · S · Mac
1047. `ios/App/StatusCard.swift:9` — Vorschau-Möglichkeit fehlt; vor dem Teilen das Bild im Sheet zeigen (`SharePreview` zeigt es klein). Nutzen: man sieht, was man teilt. · S · Mac
1048. `ios/App/StatusCard.swift:9` — Option „Dark card“ / „Dunkle Karte“ für dunkle Chats. Nutzen: passt zum Empfänger. · S · Mac
1049. `ios/App/StatusCard.swift:12` — Bei 0 wartenden Commits Zeile „Up to date“ / „Aktuell“ statt nichts. Nutzen: positive Aussage. · S · Mac
1050. `ios/App/StatusCard.swift:9` — Bei „Namen verbergen“ ist `shownName` maskiert; im Bild zusätzlich Hinweis „name hidden“ / „Name verborgen“ – sonst wirkt der Ersatzname echt. Nutzen: keine Verwirrung. · S · Mac
1051. `ios/App/StatusCard.swift:11` — `Label` mit SF-Symbol in ImageRenderer: Symbol in Farbe prüfen (Snapshot-Test in smoke.sh für alle Zustände). Nutzen: keine leeren Icons im Bild. · S · Mac

## C. Einstellungen, Daten, Mac-Verbindung, Einrichtung, Tipps (SettingsView, AppDataView, ConnectMac, SetupGuideView, GuideCards)


### SettingsView (ios/App/SettingsView.swift)

1052. `ios/App/SettingsView.swift:80` — Knopf „Ausblenden“ neben der Fehlermeldung in „Hinweis ausblenden“ / "Dismiss the message" umbenennen; VoiceOver hört sonst nur ein loses „Ausblenden“. Nutzen: klarer Bezug. · S · Cloud
1053. `ios/App/SettingsView.swift:77` — Fehler-Abschnitt nach erfolgreichem „Fertig“/„Schlüssel testen“ automatisch leeren (`store.message = nil`), damit kein alter Fehler oben stehen bleibt. Nutzen: kein veralteter Alarm. · S · Mac
1054. `ios/App/SettingsView.swift:79` — Fehlertext oben mit `.textSelection(.enabled)` und Kontextmenü „Kopieren“ versehen (für Support-Anfragen), ohne Schlüsselinhalt. Nutzen: Fehler weitergeben ohne Abtippen. · S · Mac
1055. `ios/App/SettingsView.swift:78` — Fehler-Abschnitt mit Kopfzeile „Problem“ / "Problem" versehen und `.accessibilityAddTraits(.isHeader)`, damit VoiceOver-Nutzer per Überschriften-Rotor dorthin springen. Nutzen: schneller auffindbar. · S · Mac
1056. `ios/App/SettingsView.swift:85` — Unter „Mit dem Mac verbunden (iCloud-Schlüsselbund)“ das Datum der Mac-Schlüssel zeigen wie in ConnectMac (`store.linked?.updated`), relativ („vor 3 Tagen“). Nutzen: sieht sofort, ob der Abgleich frisch ist. · S · Mac
1057. `ios/App/SettingsView.swift:84` — Ist ein Mac verbunden, aber `ignoreLink` an, erscheint gar nichts; stattdessen graue Zeile „Mac-Schlüssel auf diesem iPhone pausiert“ / "Mac keys paused on this iPhone" zeigen. Nutzen: Zustand ist sichtbar statt rätselhaft. · S · Mac
1058. `ios/App/SettingsView.swift:88` — Knopftext „Verbindung …“ / "Connection details …" zu knapp; „Verbindung zum Mac …“ / "Mac connection …". Nutzen: eindeutig auch beim Vorlesen. · S · Cloud
1059. `ios/App/SettingsView.swift:88` — Bei `linked != nil && ignoreLink` lautet der Knopf „Mit dem Mac verbinden …“, obwohl Schlüssel da sind; eigener Text „Mac-Schlüssel wieder nutzen …“ / "Use the Mac's keys again …". Nutzen: richtige Erwartung. · S · Mac
1060. `ios/App/SettingsView.swift:88` — Knopf als `Label(…, systemImage: "laptopcomputer.and.iphone")` gestalten; die lange Einstellungsliste wird mit Symbolen schneller überblickbar. Nutzen: Orientierung. · S · Mac
1061. `ios/App/SettingsView.swift:90` — Fußzeile ergänzen: „Leere ein Feld, um wieder den Schlüssel vom Mac zu nutzen.“ / "Clear a field to use the Mac's key again." Nutzen: der Rückweg zum Mac-Schlüssel ist sonst unbekannt. · S · Cloud
1062. `ios/App/SettingsView.swift:95` — Die Felder haben nur Platzhalter; sobald ein Token drin ist, sieht man nur Punkte und weiß nicht mehr, welches Feld welches ist. Feste Beschriftung links (`LabeledContent("Vercel") { SecureField … }`) oder Kopfzeile je Feld. Nutzen: Felder bleiben unterscheidbar. · M · Mac
1063. `ios/App/SettingsView.swift:95` — VoiceOver: `SecureField` mit `.accessibilityLabel("Vercel-Token")` versehen; der Platzhalter wird bei gefülltem Feld nicht mehr vorgelesen. Gleiches für Render (:98), GitHub (:99) und Team-ID (:96). Nutzen: Felder auch gefüllt benannt. · S · Mac
1064. `ios/App/SettingsView.swift:95` — `@FocusState`-Kette Vercel → Team-ID → Render → GitHub mit `.submitLabel(.next)` und `.onSubmit`, im letzten Feld `.submitLabel(.done)` = Sichern. Nutzen: mit Hardware-Tastatur und Return durchtippen. · M · Mac
1065. `ios/App/SettingsView.swift:95` — Alle vier Felder mit `.keyboardType(.asciiCapable)`, damit keine Umlaute/Emoji-Tastatur erscheint und Autokorrektur-Vorschläge entfallen. Nutzen: weniger Tippfehler in Tokens. · S · Mac
1066. `ios/App/SettingsView.swift:95` — Je Feld ein Löschknopf (`xmark.circle.fill`, 44 pt) rechts, sichtbar nur bei Inhalt; `SecureField` hat keinen eigenen. Nutzen: Feld leeren ohne Dauerdruck auf Rücktaste. · S · Mac
1067. `ios/App/SettingsView.swift:95` — Je Feld ein kleiner „Einfügen“-Knopf (PasteButton, ohne Einfügen-Rückfrage von iOS); in SecureFields ist langes Drücken umständlich. Danach greift die vorhandene Zwischenablage-Löschung (:433). Nutzen: Token in einem Tipp übernehmen. · S · Mac
1068. `ios/App/SettingsView.swift:95` — Gesicherte Tokens: statt Punkte in voller Länge Platzhalter „Gesichert am 12.12.“ / "Saved on Dec 12" (Datum aus `KeyHealth.savedAt`), nie Teile des Tokens. Nutzen: zeigt, dass etwas gesichert ist, ohne Geheimnis. · M · Mac
1069. `ios/App/SettingsView.swift:95` — Formprüfung `TokenShape.problem` schon beim Verlassen des Feldes und als rote Fußnote direkt unter dem Feld zeigen, nicht erst als Alarm beim „Fertig“. Nutzen: Fehler dort, wo er entsteht. · M · Mac
1070. `ios/App/SettingsView.swift:96` — Team-ID live mit `TokenShape.teamProblem` prüfen und Hinweis unter dem Feld zeigen (nicht erst im Alarm :308). Nutzen: Slug statt `team_…` fällt sofort auf. · S · Mac
1071. `ios/App/SettingsView.swift:61` — Der Zusatz „ (vom Mac)“ hängt am Platzhalter und wird in Split View/auf iPhone SE abgeschnitten; stattdessen kleines Kennzeichen „vom Mac“ rechts im Feld. Nutzen: Herkunft bleibt lesbar. · S · Mac
1072. `ios/App/SettingsView.swift:61` — Platzhalter nicht aus zwei `L()` zusammenkleben (`L(en,de) + L(" (from the Mac)", …)`), sondern je Feld ein vollständiges Paar wie „Vercel-Token (vom Mac)“. Nutzen: saubere Übersetzung, kein Satzbau-Problem. · S · Mac
1073. `ios/App/SettingsView.swift:99` — Platzhalter „GitHub-Token (optional, für private Repos)“ ist für schmale Breiten zu lang; kürzen auf „GitHub-Token (optional)“ / "GitHub token (optional)", den Zweck in die Fußzeile :114 schreiben. Nutzen: kein abgeschnittener Platzhalter. · S · Cloud
1074. `ios/App/SettingsView.swift:98` — „Render-API-Key“ in „Render-API-Schlüssel“ ändern; überall sonst heißt es „Schlüssel“. Nutzen: einheitliche Begriffe. · S · Cloud
1075. `ios/App/SettingsView.swift:114` — Fußzeile ergänzen, wo die Team-ID steht: „Team-ID: bei Vercel unter Team-Einstellungen → Allgemein, beginnt mit team_.“ / "Team id: Vercel → Team Settings → General, starts with team_." Nutzen: kein Suchen auf der Website. · S · Cloud
1076. `ios/App/SettingsView.swift:114` — Fußzeile ist bei AX5 über eine Bildschirmhöhe lang; kürzen auf zwei Sätze („Nur auf diesem Gerät, nie synchronisiert. Gesendet nur an api.vercel.com, api.render.com, api.github.com.“) und den Rat zu kleinen Rechten in die Hilfe-Seite verschieben. Nutzen: lesbar bei großer Schrift. · S · Cloud
1077. `ios/App/SettingsView.swift:111` — Kopfzeile „Konten“ / "Accounts" in „Schlüssel“ / "Keys" ändern; der Abschnitt enthält Schlüssel, und die Unterseite heißt „Limits und Schlüssel“. Nutzen: ein Begriff. · S · Cloud
1078. `ios/App/SettingsView.swift:111` — Je Anbieter ein Link „Token erstellen …“ (öffnet die Token-Seite des Anbieters in Safari), klein unter dem Feld. Nutzen: kürzester Weg zum richtigen Token. · M · Mac
1079. `ios/App/SettingsView.swift:102` — Text der Schreibrechte-Warnung kürzen: "This GitHub token can also write (repo). Reading is enough: a read-only fine-grained token." / „Dieses GitHub-Token darf auch schreiben (repo). Lesen genügt: ein fein granulares Nur-Lese-Token.“ Nutzen: bei AX5 nicht eine halbe Seite. · S · Cloud
1080. `ios/App/SettingsView.swift:104` — Warnung mit Knopf „Nur-Lese-Token erstellen …“ ergänzen, der die GitHub-Seite für fein granulare Tokens öffnet. Nutzen: Warnung wird zur Handlung. · S · Mac
1081. `ios/App/SettingsView.swift:104` — Warn-Label mit `.accessibilityLabel(L("Warning: …", "Warnung: …"))` vorlesen lassen; das Schildsymbol allein sagt VoiceOver nichts. Nutzen: Dringlichkeit hörbar. · S · Mac
1082. `ios/App/SettingsView.swift:51` — Liste der Schreibrechte ist unvollständig (fehlen u. a. `admin:repo_hook`, `write:org`, `admin:public_key`, `delete:packages`, `user`, `gist`, `codespace`). Liste nach `KeyHealth.writeScopes(_:)` (reine Logik) verlegen und mit Tests prüfen. Nutzen: Warnung greift bei allen gefährlichen Tokens. · S · Cloud
1083. `ios/App/SettingsView.swift:51` — Aufruf auf `KeyHealth.writeScopes(_:)` umstellen, sobald die Funktion da ist. Nutzen: eine Quelle für die Liste. · S · Mac
1084. `ios/App/SettingsView.swift:106` — Bei geänderten, noch nicht gesicherten Feldern heißt der Knopf „Eingaben testen“ / "Test what you typed", sonst „Schlüssel testen“; er testet heute die ungesicherten Felder, ohne es zu sagen. Nutzen: kein Irrtum, was geprüft wurde. · S · Mac
1085. `ios/App/SettingsView.swift:107` — `ProgressView` im Test-Knopf mit `.accessibilityLabel(L("Testing", "Wird getestet"))`. Nutzen: VoiceOver hört den Zustand. · S · Mac
1086. `ios/App/SettingsView.swift:110` — Testergebnisse ohne Symbol und Farbe; als `Label` mit `checkmark.circle.fill` (successText) bzw. `exclamationmark.triangle.fill` (errorText) je Anbieter zeigen (Ergebnis als Struktur statt String). Nutzen: Erfolg/Fehler auf einen Blick, auch farbenblind. · M · Mac
1087. `ios/App/SettingsView.swift:110` — Testergebnisse leeren, sobald ein Feld geändert wird (`onChange(of: fields)`); sonst steht „Vercel: anna“ neben einem inzwischen anderen Token. Nutzen: keine veralteten Ergebnisse. · S · Mac
1088. `ios/App/SettingsView.swift:110` — Testergebnisse mit Uhrzeit „geprüft um 14:05“ und `.textSelection(.enabled)`. Nutzen: Zeitbezug und kopierbar für Support. · S · Mac
1089. `ios/App/SettingsView.swift:396` — Die drei Tests laufen nacheinander; mit `async let` parallel starten und in fester Reihenfolge zeigen. Nutzen: bei schlechtem Netz etwa dreimal schneller. · S · Mac
1090. `ios/App/SettingsView.swift:396` — Offline: statt dreimal „Keine Verbindung zum Internet.“ eine Zeile „Offline: nichts getestet. Versuch es mit Verbindung noch einmal.“ / "Offline: nothing tested. Try again with a connection." Nutzen: kein dreifacher Fehler. · S · Mac
1091. `ios/App/SettingsView.swift:403` — Text „ · persönliches Konto (3 Teams: Team-ID eintragen)“ deutlicher: „ · persönliches Konto; 3 Teams: trag eine Team-ID ein, um ein Team zu sehen“ / " · personal account; 3 teams: enter a team id to see a team's projects". Nutzen: Nutzer versteht, warum die Liste leer wirkt. · S · Cloud
1092. `ios/App/SettingsView.swift:403` — Bei mehreren Teams einen Team-Auswähler anbieten (Teamnamen aus der Vercel-API), der die Team-ID ins Feld :96 einträgt. Nutzen: kein Kopieren von `team_…` von der Website. · L · Mac
1093. `ios/App/SettingsView.swift:412` — „Kein Schlüssel zum Testen.“ mit nächstem Schritt: „Kein Schlüssel zum Testen. Trag oben einen ein oder verbinde den Mac.“ / "No key to test. Enter one above or connect the Mac." Nutzen: Sackgasse vermeiden. · S · Cloud
1094. `ios/App/SettingsView.swift:413` — Nach dem Test VoiceOver-Fokus per `AccessibilityFocusState` auf das erste Ergebnis setzen und Erfolg/Fehler-Haptik geben. Nutzen: Ergebnis wird gefunden, nicht nur angesagt. · S · Mac
1095. `ios/App/SettingsView.swift:113` — `activeKeys` mit „·“ wird von VoiceOver als „Punkt“ gelesen; eigenes `.accessibilityLabel` mit Kommas („Vercel vom Mac, Render eingetippt, GitHub keiner“). Nutzen: natürlicher Vorlesetext. · S · Mac
1096. `ios/App/SettingsView.swift:67` — Quelle „eingetippt“ gilt auch für gescannte Schlüssel (QR-Übernahme speichert sie als eigene); „auf diesem iPhone“ / "on this iPhone" ist richtig. Nutzen: keine falsche Herkunftsangabe. · S · Cloud
1097. `ios/App/SettingsView.swift:68` — GitHub ist optional: „GitHub: keiner (optional)“ statt nur „keiner“, damit das Fehlen nicht wie ein Fehler wirkt. Nutzen: weniger Unsicherheit. · S · Mac
1098. `ios/App/SettingsView.swift:65` — `activeKeys` liest nur den gesicherten Stand; während des Tippens steht „Vercel: keiner“ neben einem gefüllten Feld. Aus `fields` mitberechnen und „(noch nicht gesichert)“ anhängen. Nutzen: Anzeige passt zur Eingabe. · S · Mac
1099. `ios/App/SettingsView.swift:118` — Abschnitt Schutz hat keine Kopfzeile; „Schutz“ / "Protection" ergänzen. Nutzen: Gliederung in der langen Liste, Rotor-Sprungziel. · S · Mac
1100. `ios/App/SettingsView.swift:120` — „Projektnamen verbergen“ wird nirgends erklärt; Fußzeilen-Satz ergänzen: „Projektnamen verbergen: Platzhalter überall, für Bildschirmfotos und geteilte Bildschirme.“ / "Hide project names: stand-ins everywhere, for screenshots and screen sharing." Nutzen: Funktion verständlich. · S · Mac
1101. `ios/App/SettingsView.swift:121` — Nach dem Umschalten von „Projektnamen verbergen“ VoiceOver-Ansage „Namen in Liste, Widgets und Spotlight verborgen“. Nutzen: Wirkung ohne Sicht bestätigt. · S · Mac
1102. `ios/App/SettingsView.swift:125` — „Beim Öffnen entsperren“ / "Unlock on open" klingt nach Komfort statt Schutz; „App sperren“ / "Lock the app" (der Fuß erklärt Face ID). Nutzen: richtige Erwartung. · S · Cloud
1103. `ios/App/SettingsView.swift:125` — Beim Einschalten der Sperre sofort einmal `authenticate` aufrufen, damit klar ist, dass Face ID/Code funktioniert, bevor man sich aussperrt. Nutzen: kein Überraschungs-Aussperren. · S · Mac
1104. `ios/App/SettingsView.swift:130` — Einblenden von „Sperren nach“ animieren, aber nur ohne „Bewegung reduzieren“ (`accessibilityReduceMotion`). Nutzen: ruhiger Layoutwechsel. · S · Mac
1105. `ios/App/SettingsView.swift:134` — Wird Face ID beim Verlängern abgebrochen, springt der Picker kommentarlos zurück; kurze Ansage „Nicht geändert“ / "Not changed". Nutzen: Rückmeldung statt Verwirrung. · S · Mac
1106. `ios/App/SettingsView.swift:134` — Face-ID-Grund „Später sperren“ ist im Systemdialog unklar; „Länger warten, bevor die App sperrt“ / "Wait longer before the app locks". Nutzen: Dialog erklärt sich selbst. · S · Cloud
1107. `ios/App/SettingsView.swift:137` — „1 Min.“/„5 Min.“ liest VoiceOver als „Min Punkt“; `.accessibilityLabel` „1 Minute“/„5 Minuten“ (plural). Nutzen: sauberes Vorlesen. · S · Mac
1108. `ios/App/SettingsView.swift:141` — Schalter „Face ID oder Touch ID“ nennt beides; mit `store.unlockName` nur das vorhandene nennen („Zum Deployen nur Face ID (kein Code)“). Nutzen: kürzer, passt zum Gerät. · S · Mac
1109. `ios/App/SettingsView.swift:141` — Der Schalter wirkt auch auf das Entsperren beim Öffnen (`unlock()` liest `biometricsOnly`), der Text sagt nur „zum Deployen“; ändern in "Face ID or Touch ID only (no passcode) to deploy and unlock" / „Zum Deployen und Entsperren nur Face ID oder Touch ID (kein Code)“. Nutzen: Text entspricht dem Verhalten. · S · Cloud
1110. `ios/App/SettingsView.swift:141` — Auf Geräten ohne eingerichtete Biometrie Schalter deaktivieren mit Fußnote „Auf diesem Gerät ist kein Face ID / Touch ID eingerichtet.“ (der Code bleibt dann ohnehin der Weg). Nutzen: kein Schalter ohne Wirkung. · S · Mac
1111. `ios/App/SettingsView.swift:142` — Beim Einschalten von „Strenger Schutz“ mit aktiven Mitteilungen direkt darunter warnen: „Mitteilungen im Hintergrund kommen dann nicht mehr.“ Nutzen: Nebenwirkung sichtbar, bevor sie stört. · S · Mac
1112. `ios/App/SettingsView.swift:143` — `rewriteKeys()` beim Umschalten zeigt keine Rückmeldung; bei Erfolg Ansage „Schlüssel neu geschützt“ / "Keys protected again". Nutzen: sichtbare Wirkung. · S · Mac
1113. `ios/App/SettingsView.swift:144` — „Zurücknehmen vor dem Deploy“ / "Undo window before a deploy" ist unklar; „Bedenkzeit vor dem Deploy“ / "Undo time before a deploy". Nutzen: verständlicher Begriff. · S · Cloud
1114. `ios/App/SettingsView.swift:144` — Erklärung der Bedenkzeit fehlt; Fußzeilen-Satz „Mit Bedenkzeit wartet ein Deploy nach Face ID 5 s und lässt sich zurücknehmen.“ / "With an undo time a deploy waits 5 s after Face ID and can be undone." Nutzen: Funktion wird genutzt. · S · Mac
1115. `ios/App/SettingsView.swift:145` — „5 Sek.“ liest VoiceOver als „Sek Punkt“; `.accessibilityLabel` „5 Sekunden“. Nutzen: sauberes Vorlesen. · S · Mac
1116. `ios/App/LockGrace.swift:20` — `UndoWindow.choices` um 10 s erweitern (`[0, 5, 10]`) und Test in ios/Tests ergänzen; 5 s reichen beim Umschauen am Schreibtisch oft nicht. Nutzen: mehr Zeit zum Abbrechen. · S · Cloud
1117. `ios/App/LockGrace.swift:7` — `LockGrace.choices` um 15 Minuten ergänzen (`[0, 1, 5, 15]`) mit Test; am Schreibtisch fragt die App sonst sehr oft. Nutzen: weniger Face-ID-Abfragen bei Dauerarbeit. · S · Cloud
1118. `ios/App/SettingsView.swift:147` — „Vibrieren bei Deploy und Rollback“ in „Vibrieren beim Deployen und Zurückrollen“ ändern; die App sagt sonst „Zurückrollen“ (Kontextmenü-Tipp). Nutzen: einheitliches Deutsch. · S · Cloud
1119. `ios/App/SettingsView.swift:147` — Schalter auf Geräten ohne Taptic Engine (iPad) ausblenden; dort wirkt er nicht. Nutzen: keine Attrappe. · S · Mac
1120. `ios/App/SettingsView.swift:147` — Beim Einschalten einmal zur Probe vibrieren (`Haptics`), damit man fühlt, was gemeint ist. Nutzen: direkte Vorschau. · S · Mac
1121. `ios/App/SettingsView.swift:149` — Nach dem Umschalten von Spotlight Ansage „Spotlight-Einträge entfernt“ bzw. „… wieder angelegt“. Nutzen: Bestätigung ohne Suche in Spotlight. · S · Mac
1122. `ios/App/SettingsView.swift:152` — Fußzeile „Fragt beim Öffnen nach …“ steht auch bei ausgeschalteter Sperre ohne Bezug; mit „App sperren: “ beginnen. Nutzen: Fußzeile ordnet sich dem Schalter zu. · S · Cloud
1123. `ios/App/SettingsView.swift:152` — Fußzeile um die Wartezeit und den Demo-Fall ergänzen: „…, nach der unter „Sperren nach“ gewählten Zeit. Im Demo-Modus sperrt die App nicht.“ / "…, after the time set under Lock after. The demo does not lock." Nutzen: Verhalten vollständig erklärt. · S · Cloud
1124. `ios/App/SettingsView.swift:154` — Lange Erklärung zum strengen Schutz in eine `DisclosureGroup` „Was heißt das?“ / "What does this mean?" packen; bei AX5 schiebt der Fuß sonst alles weg. Nutzen: kompakte Liste, Details auf Abruf. · M · Mac
1125. `ios/App/SettingsView.swift:158` — Abschnitt mit Demo-Schalter und Mitteilungen ohne Kopfzeile; Demo in eigenen Abschnitt „Demo“ legen, Rest unter „Mitteilungen“ / "Notifications". Nutzen: Demo gehört nicht zu Mitteilungen. · S · Mac
1126. `ios/App/SettingsView.swift:161` — Beim Ausschalten des Demo-Modus Ansage „Echte Projekte werden geladen“ / "Loading your projects" und kurzer Ladehinweis. Nutzen: kein Moment leerer Liste ohne Erklärung. · S · Mac
1127. `ios/App/SettingsView.swift:329` — Dialogtext ergänzen: „… Deine Schlüssel bleiben. In der Demo wird nichts Echtes deployt.“ / "… Your keys stay. Nothing real is deployed in the demo." Nutzen: Angst vor echten Aktionen nehmen. · S · Cloud
1128. `ios/App/SettingsView.swift:170` — Verweigert iOS die Mitteilungen, landet der Fehler im Banner ganz oben (außer Sicht) und zusätzlich als Knopf :194; nur eine Meldung direkt unter dem Schalter zeigen. Nutzen: kein doppelter, versteckter Hinweis. · S · Mac
1129. `ios/App/SettingsView.swift:167` — Während die iOS-Abfrage offen ist, Schalter deaktivieren und `ProgressView` zeigen. Nutzen: kein Doppeltippen, sichtbarer Zustand. · S · Mac
1130. ✅ `ios/App/SettingsView.swift:174` — Beim Ein-/Ausschalten von Mitteilungen wird nur `MorningSummaryNote.schedule` neu geplant, nicht `EveningSummaryNote.schedule`; der Abendbericht bleibt nach dem Ausschalten geplant. Aufruf ergänzen. Nutzen: kein Bericht trotz „aus“. · S · Mac — erledigt: Abendbericht wird mitgeplant
1131. `ios/App/SettingsView.swift:178` — Picker „Melden“ / "Tell me about" in „Mitteilen bei“ / "Notify about" ändern; „Melden“ allein ist doppeldeutig. Nutzen: klarer Satz. · S · Cloud
1132. `ios/App/SettingsView.swift:179` — Option „Alles“ / "Everything" in „Warten und Fehler“ / "Waiting and failures" ändern; „Alles“ verspricht mehr, als gemeldet wird. Nutzen: ehrliche Auswahl. · S · Cloud
1133. `ios/App/SettingsView.swift:182` — „Symbol-Badge zählt“ in „Kennzeichen am App-Symbol“ / "App icon badge" ändern (iOS-Begriff). Nutzen: gleiche Sprache wie iOS. · S · Cloud
1134. `ios/App/SettingsView.swift:182` — Option „Kein Kennzeichen“ / "None" ergänzen; heute zählt das Kennzeichen immer etwas, sobald Mitteilungen an sind. Nutzen: ruhiges App-Symbol möglich. · M · Mac
1135. `ios/App/SettingsView.swift:182` — Bei Bedienungshilfen-Größen Picker mit `.pickerStyle(.navigationLink)` statt Menü, lange deutsche Optionen („Fehlgeschlagene Projekte“) werden sonst abgeschnitten. Nutzen: lesbar bei AX5. · S · Mac
1136. `ios/App/SettingsView.swift:190` — „Stumm bis“ relativ formulieren („bis morgen, 08:00“) statt Datum mit Monatsabkürzung. Nutzen: schneller erfasst. · S · Mac
1137. `ios/App/SettingsView.swift:191` — „Aufheben“ / "Unmute" in „Stummschaltung aufheben“ / "Unmute now" ändern; „Aufheben“ allein ist ohne Kontext unverständlich. Nutzen: eindeutiger Knopf. · S · Cloud
1138. `ios/App/SettingsView.swift:191` — Nach „Aufheben“ Erfolgs-Haptik und Ansage „Mitteilungen wieder an“. Nutzen: Bestätigung. · S · Mac
1139. `ios/App/SettingsView.swift:39` — `mutedUntil` wird nur beim Erzeugen gelesen; läuft die Stummschaltung bei offener Ansicht ab, bleibt die Zeile. Mit `TimelineView` bzw. Vergleich mit `Date()` ausblenden. Nutzen: kein abgelaufener Zustand. · S · Mac
1140. `ios/App/SettingsView.swift:194` — Langer Knopftext „Mitteilungen sind für Deploy Center aus. Einstellungen öffnen …“ teilen: Warn-Label plus Knopf „iOS-Einstellungen öffnen …“. Nutzen: kürzere Tippfläche, klarere Aussage. · S · Mac
1141. `ios/App/SettingsView.swift:320` — Bei Rückkehr aus den iOS-Einstellungen nur `activitiesOn` neu lesen ist zu wenig: auch `checkNotes()`, `mutedUntil`, Hintergrundaktualisierung und Stromsparmodus neu lesen. Nutzen: Hinweise verschwinden, sobald behoben. · S · Mac
1142. `ios/App/SettingsView.swift:200` — „There is no server“ / „Es gibt keinen Server“ präzisieren: "Deploy Center has no server of its own" / „Deploy Center hat keinen eigenen Server“. Nutzen: kein Missverständnis (Anbieter haben Server). · S · Cloud
1143. `ios/App/SettingsView.swift:368` — `backgroundProblem` nennt zwei Ursachen in einem Satz; getrennt prüfen und genau die zutreffende nennen (Hintergrundaktualisierung aus vs. Stromsparmodus an). Nutzen: Nutzer weiß, was zu tun ist. · S · Mac
1144. `ios/App/SettingsView.swift:202` — Bei ausgeschalteter Hintergrundaktualisierung Knopf „iOS-Einstellungen öffnen …“ unter der Warnung. Nutzen: Behebung in einem Tipp. · S · Mac
1145. `ios/App/SettingsView.swift:368` — Stromsparmodus wird nicht beobachtet; `.onReceive(NSProcessInfoPowerStateDidChange)` ergänzen. Nutzen: Warnung erscheint/verschwindet live. · S · Mac
1146. `ios/App/SettingsView.swift:206` — „Letzte Prüfung im Hintergrund: “ + Text zusammenkleben → ein `L` mit Platzhalter; zudem `Text(at, style: .relative)` für live laufende Zeit. Nutzen: saubere Übersetzung, aktuelle Angabe. · S · Mac
1147. `ios/App/SettingsView.swift:208` — „Im Hintergrund wurde noch nichts geprüft.“ ergänzen: „iOS startet die Prüfung nach einer Weile; öfter, wenn du die App täglich öffnest.“ / "iOS starts it after a while; more often when you open the app daily." Nutzen: Erwartung gesetzt. · S · Cloud
1148. `ios/App/SettingsView.swift:214` — Abschnitt Ruhezeiten/Berichte ohne Kopfzeile; „Ruhezeiten und Berichte“ / "Quiet hours and summaries". Nutzen: Gliederung. · S · Mac
1149. `ios/App/SettingsView.swift:217` — „Von“/„Bis“ in „Ruhe ab“/„Ruhe bis“ (EN "Quiet from"/"Quiet until") ändern; VoiceOver hört sonst nur „Von, 22:00“. Nutzen: Felder auch einzeln verständlich. · S · Cloud
1150. `ios/App/SettingsView.swift:217` — Sind Von und Bis gleich, Warnung „Gleiche Zeit: keine Ruhezeit“ zeigen; über Mitternacht den Zusatz „(bis zum nächsten Morgen)“. Nutzen: Fehleinstellung sichtbar. · S · Mac
1151. `ios/App/NoteRules.swift:10` — Reine Hilfsfunktion `QuietHours.isEmpty(from:to:)` und `crossesMidnight(from:to:)` mit Tests ergänzen (Grundlage für die Hinweise oben). Nutzen: geprüfte Logik statt View-Rechnung. · S · Cloud
1152. `ios/App/SettingsView.swift:220` — „Tägliche Zusammenfassung“ / "Daily summary" in „Morgenbericht“ / "Morning summary" umbenennen; daneben steht „Abendbericht“, beide sind täglich. Nutzen: eindeutige Paare. · S · Cloud
1153. `ios/App/SettingsView.swift:223` — Zeitwähler „Um“ / "At" in „Morgenbericht um“ / "Morning summary at" ändern; zwei Felder heißen sonst gleich „Um“. Nutzen: VoiceOver unterscheidet sie. · S · Cloud
1154. `ios/App/SettingsView.swift:229` — Zeitwähler „Um“ / "At" in „Abendbericht um“ / "Evening summary at" ändern. Nutzen: VoiceOver unterscheidet sie. · S · Cloud
1155. `ios/App/SettingsView.swift:229` — Liegt die Berichtszeit in der Ruhezeit (Berichte schweigen dort, IDEEN-72 #141), direkt unter dem Zeitwähler warnen: „Liegt in der Ruhezeit, kommt nicht.“ Nutzen: kein still ausbleibender Bericht. · S · Mac
1156. `ios/App/SettingsView.swift:232` — `NoteInbox.load()` wird bei jedem Neuzeichnen der Liste von der Platte gelesen; Zahl in `@State` halten und bei `.onAppear`/Rückkehr auffrischen. Nutzen: flüssiges Scrollen. · S · Mac
1157. `ios/App/SettingsView.swift:234` — Ungelesene als `.badge(unread)` statt „ (3)“ im Text. Nutzen: Systemoptik, VoiceOver liest „3 Elemente“. · S · Mac
1158. `ios/App/SettingsView.swift:232` — Mitteilungsverlauf nur bei eingeschalteten Mitteilungen sichtbar; alte Einträge sind danach unerreichbar. Link immer zeigen. Nutzen: Verlauf bleibt erreichbar. · S · Mac
1159. `ios/App/SettingsView.swift:237` — „Ein Fokus-Filter ist an: nur Fehler.“ ergänzen: „Ein Fokus ist an, der nur Fehler meldet (in den iOS-Fokus-Einstellungen).“ / "A Focus is on that reports failures only (set in iOS Focus settings)." Nutzen: Nutzer findet die Ursache. · S · Cloud
1160. `ios/App/SettingsView.swift:240` — „Die Zusammenfassung zählt …“ stammt aus der Zeit vor dem Abendbericht; „Morgen- und Abendbericht zählen …“ / "Both summaries count …". Nutzen: Text stimmt wieder. · S · Cloud
1161. `ios/App/SettingsView.swift:244` — „Insights“/„Rückblick“ meinen Verschiedenes; die Seite hat auch Ampel, Kalender und Tipps: „Insights“/„Einblicke“. Nutzen: gleicher Sinn in beiden Sprachen. · S · Cloud
1162. `ios/App/SettingsView.swift:244` — Einblicke sind in den Einstellungen versteckt; zusätzlich ein Symbol in der Werkzeugleiste der Liste (iPad-Seitenleiste). Nutzen: wird gefunden und genutzt. · M · Mac
1163. `ios/App/SettingsView.swift:244` — Alle NavigationLinks (Einblicke, Tastaturkürzel, Limits, Daten, Verlauf) als `Label` mit SF-Symbol; Einstellungen sind lang und ohne Symbole schwer zu überfliegen. Nutzen: schnelleres Finden. · S · Mac
1164. `ios/App/SettingsView.swift:247` — „Fremd gestartete Builds zeigen“ ist holprig; „Auch Builds zeigen, die ein Push gestartet hat“ / "Also show builds started by a push". Nutzen: verständlicher Schalter. · S · Cloud
1165. `ios/App/SettingsView.swift:250` — Fehlertext + roher Fehler zusammengeklebt; einen Satz mit Platzhalter bilden und den Fehler durch `explain` laufen lassen. Nutzen: lesbare Ursache. · S · Mac
1166. `ios/App/SettingsView.swift:249` — `LiveDeploy.lastError` bleibt für immer sichtbar; Knopf „Ausblenden“ oder Ablauf nach 24 h. Nutzen: kein Dauer-Warnhinweis. · S · Mac
1167. `ios/App/SettingsView.swift:254` — Auf Geräten ohne Live-Aktivitäten nicht „ausgeschaltet“ sagen, sondern „Auf diesem Gerät gibt es keine Live-Aktivitäten.“ und den Einstellungsknopf weglassen. Nutzen: kein Weg ins Leere. · S · Mac
1168. `ios/App/SettingsView.swift:255` — Knopfbeschriftung vereinheitlichen: hier „iOS-Einstellungen öffnen …“, in :271/ConnectMac „Einstellungen öffnen …“; überall „iOS-Einstellungen öffnen …“ / "Open iOS Settings …" (unterscheidet von den App-Einstellungen, in denen man gerade ist). Nutzen: klare Zielangabe. · S · Cloud
1169. `ios/App/SettingsView.swift:258` — Fußzeile mit „Wenn an: “ beginnen („Wenn an: Ein laufender Build, den ein Push gestartet hat, …“); sonst unklar, worauf sie sich bezieht. Nutzen: Bezug zum Schalter. · S · Cloud
1170. `ios/App/SettingsView.swift:262` — „Tipps“ / "Tips" in „Tipps in der Liste“ / "Tips in the list" ändern. Nutzen: Ort genannt. · S · Cloud
1171. `ios/App/SettingsView.swift:262` — Knopf „Tipps erneut zeigen“ / "Show tips again" (TipKit-Datenspeicher zurücksetzen und `demoTourDone = false`); einmal gezeigte Tipps sind sonst für immer weg. Nutzen: Wiederholung möglich. · S · Mac
1172. `ios/App/SettingsView.swift:263` — Einrichtungshilfe ist im Demo-Modus/ohne Schlüssel grau ohne Grund; Fußnote „Verfügbar, sobald ein Schlüssel eingetragen ist.“ / "Available once a key is in place." Nutzen: kein Rätsel. · S · Mac
1173. `ios/App/SettingsView.swift:264` — Tastaturkürzel nur auf dem iPad; auch auf dem iPhone mit angeschlossener Tastatur zeigen (`GCKeyboard.coalesced != nil`). Nutzen: Kürzel auch dort auffindbar. · S · Mac
1174. `ios/App/SettingsView.swift:267` — „Limits und Schlüssel“ mit Warnsymbol, wenn ein Limit knapp ist (`KeyHealth.low`) oder ein Token bald abläuft. Nutzen: Problem sichtbar, ohne die Seite zu öffnen. · M · Mac
1175. `ios/App/SettingsView.swift:268` — „Daten dieser App“ mit der Cachegröße als Wert rechts (`LabeledContent`). Nutzen: Überblick ohne Öffnen. · S · Mac
1176. `ios/App/SettingsView.swift:261` — Abschnitt Tipps/Hilfe ohne Kopfzeile; „Hilfe und Daten“ / "Help and data". Nutzen: Gliederung. · S · Mac
1177. `ios/App/SettingsView.swift:271` — „Sprache …“ zeigt die aktuelle Sprache nicht; `LabeledContent` mit „Deutsch“/„English“ als Wert. Nutzen: Zustand sichtbar. · S · Mac
1178. `ios/App/SettingsView.swift:277` — „Alle Schlüssel … entfernen …“ deaktivieren, wenn weder eigene noch Mac-Schlüssel da sind. Nutzen: keine wirkungslose Löschaktion. · S · Mac
1179. `ios/App/SettingsView.swift:281` — Fußzeile verschweigt, dass auch Liste, Widget-Stand, Mitteilungen und Live-Aktivitäten gelöscht werden (`wipeTraces`); ergänzen: „Auch die gespeicherte Liste, Widgets und zugestellte Mitteilungen werden geleert.“ / "The saved list, widgets and delivered notifications are cleared too." Nutzen: keine Überraschung. · S · Cloud
1180. `ios/App/SettingsView.swift:332` — Bestätigungsdialog ohne Text; Nachricht mit Umfang ergänzen („3 Schlüssel auf diesem iPhone, Verbindung zum Mac pausiert. Der Mac behält seine.“). Nutzen: bewusste Entscheidung. · S · Mac
1181. `ios/App/SettingsView.swift:339` — Nach dem Entfernen Ansage „Alle Schlüssel entfernt“, Erfolgs-Haptik und `testResults = []` (sonst stehen alte Testergebnisse da). Nutzen: klare Rückmeldung, keine Altlast. · S · Mac
1182. `ios/App/SettingsView.swift:338` — Scheitert Face ID, passiert nichts sichtbar; Ansage „Nichts entfernt“ / "Nothing removed". Nutzen: Gewissheit. · S · Mac
1183. `ios/App/SettingsView.swift:286` — Externe Links (Datenschutz, Hilfe, Website, Fehler melden) mit `arrow.up.right`-Symbol kennzeichnen, damit klar ist, dass Safari öffnet. Nutzen: kein unerwarteter App-Wechsel. · S · Mac
1184. `ios/App/SettingsView.swift:287` — „Hilfe zu dieser App“ und „Website und Hilfe“ doppeln sich; in „Hilfe zur iPhone-App“ / "Help for the iPhone app" und „Website“ / "Website" trennen. Nutzen: zwei klar verschiedene Ziele. · S · Cloud
1185. `ios/App/SettingsView.swift:289` — Versionszeile mit Kontextmenü „Kopieren“ / `.textSelection(.enabled)`. Nutzen: Version für Support übernehmen. · S · Mac
1186. `ios/App/SettingsView.swift:291` — Unter „Fehler melden …“ eine Zeile: „Öffnet ein vorausgefülltes Formular ohne Projektnamen und Schlüssel.“ Nutzen: Vertrauen, dass nichts Privates rausgeht. · S · Mac
1187. `ios/App/SettingsView.swift:293` — „nicht mit Vercel, Render oder GitHub verbunden“ ist in einer Verbindungs-App doppeldeutig; „steht in keiner Verbindung zu Vercel, Render oder GitHub“. Nutzen: eindeutige Aussage. · S · Cloud
1188. `ios/App/SettingsView.swift:284` — Zeile „Open-Source-Lizenzen“ / "Open source licenses" (MIT, Link zur Lizenzseite). Nutzen: Transparenz, App-Store-üblich. · S · Mac
1189. `ios/App/SettingsView.swift:300` — „Fertig“ mit `.keyboardShortcut("s", modifiers: .command)` und `.keyboardShortcut(.defaultAction)`. Nutzen: iPad mit Tastatur sichert per ⌘S/⌘↩. · S · Mac
1190. `ios/App/SettingsView.swift:303` — „Abbrechen“ mit `.keyboardShortcut(.cancelAction)` (Esc). Nutzen: Tastaturbedienung. · S · Mac
1191. `ios/App/SettingsView.swift:300` — Bei ungesicherten Änderungen „Fertig“ in „Sichern“ / "Save" umbenennen. Nutzen: klar, dass gespeichert wird. · S · Mac
1192. `ios/App/SettingsView.swift:307` — `interactiveDismissDisabled(dirty)` blockiert das Wischen ohne Erklärung; beim Wischversuch Dialog „Änderungen verwerfen?“ mit „Sichern“/„Verwerfen“ (`presentationControllerDidAttemptToDismiss`). Nutzen: Nutzer bleibt nicht ratlos hängen. · M · Mac
1193. `ios/App/SettingsView.swift:303` — „Abbrechen“ mit getippten Tokens: vor dem Schließen auch die Zwischenablage leeren, wenn ein Feld ihren Inhalt enthält (wie :433 beim Sichern). Nutzen: verworfenes Token bleibt nicht in der Zwischenablage. · S · Mac
1194. `ios/App/SettingsView.swift:308` — Alarm „Dieser Schlüssel sieht falsch aus“ nennt nicht welcher; Titel mit Anbieter („Der Vercel-Token sieht falsch aus“). Nutzen: man weiß, welches Feld. · S · Mac
1195. `ios/App/SettingsView.swift:309` — Nach „OK“ den Fokus in das beanstandete Feld setzen. Nutzen: direkt korrigieren. · S · Mac
1196. `ios/App/SettingsView.swift:421` — Prüfung bricht beim ersten falschen Feld ab; alle Probleme sammeln und in einem Alarm zeigen. Nutzen: ein Durchgang statt mehrerer. · S · Mac
1197. `ios/App/Project.swift:267` — `TokenShape.problem` erkennt ein in das falsche Feld eingefügtes Token: `rnd_…` im Vercel-/GitHub-Feld, `ghp_`/`github_pat_` im Vercel- oder Render-Feld; Meldung „Das sieht nach einem Render-Schlüssel aus.“ (Parameter für das Feld, Tests). Nutzen: häufigster Kopierfehler wird erkannt. · M · Cloud
1198. `ios/App/Project.swift:267` — `TokenShape.problem` erkennt mitkopiertes „Bearer “ oder Anführungszeichen um das Token und nennt es („Entferne „Bearer “ vor dem Schlüssel.“), mit Tests. Nutzen: kein rätselhafter 401. · S · Cloud
1199. `ios/App/Project.swift:267` — `TokenShape.problem` erkennt einen eingefügten QR-Code-Text (`deploycenter-link:`) im Tokenfeld und verweist auf „Mit dem Mac verbinden → Einfügen“, mit Test. Nutzen: richtiger Weg statt kaputtem Token. · S · Cloud
1200. `ios/App/Project.swift:267` — GitHub-Feld: Form prüfen (beginnt mit `ghp_`, `github_pat_`, `gho_` oder ist 40 Hex-Zeichen), sonst Hinweis; eigener Fall statt `render: Bool`. Mit Tests. Nutzen: Tippfehler vor dem ersten Abruf erkannt. · M · Cloud
1201. `ios/App/SettingsView.swift:311` — Alarm „Konnte nicht jeden Schlüssel sichern“ mit Knopf „Erneut versuchen“. Nutzen: kein Neutippen. · S · Mac
1202. `ios/App/SettingsView.swift:314` — Ursache nennen: „Der Schlüsselbund hat abgelehnt. Ist das iPhone gesperrt? Mit strengem Schutz lässt er sich nur entsperrt schreiben. Die vorherigen Schlüssel bleiben erhalten.“ (EN entsprechend). Nutzen: Hinweis auf die häufige Ursache. · S · Cloud
1203. `ios/App/SettingsView.swift:317` — `.onAppear(perform: loadFields)` läuft auch beim Zurückkehren aus einer Unterseite (Limits, Daten, Einblicke) und überschreibt dabei getippte, ungesicherte Tokens. Nur beim ersten Erscheinen laden (Flag) bzw. nur, wenn nicht `dirty`. Nutzen: keine verlorenen Eingaben. · S · Mac
1204. `ios/App/SettingsView.swift:323` — `onDismiss: loadFields` nach ConnectMac überschreibt auch Felder, die der Code nicht betraf, aber getippt waren; nur Felder neu lesen, deren Schlüsselbund-Wert sich geändert hat. Nutzen: Eingaben bleiben. · S · Mac
1205. `ios/App/SettingsView.swift:321` — Scope-Prüfung läuft nur für das gesicherte Token; nach „Schlüssel testen“ auch das getippte prüfen und die Schreibrechte-Warnung vor dem Sichern zeigen. Nutzen: Warnung kommt, bevor das Token gespeichert ist. · S · Mac
1206. `ios/App/SettingsView.swift:75` — `.scrollDismissesKeyboard(.interactively)` am Formular. Nutzen: Tastatur weg durch Scrollen. · S · Mac
1207. `ios/App/SettingsView.swift:75` — Tastaturleiste (`ToolbarItemGroup(placement: .keyboard)`) mit „Weiter“ und „Fertig“ über der Bildschirmtastatur. Nutzen: Feldwechsel ohne Scrollen, auch auf kleinem iPhone. · S · Mac
1208. `ios/App/SettingsView.swift:75` — iPad: Formular im Vollbild-Sheet sehr breit; `.frame(maxWidth: 700)` bzw. lesbare Breite, oder auf iPad `NavigationSplitView` mit Abschnitten links. Nutzen: kurze Zeilen, bessere Lesbarkeit. · M · Mac
1209. `ios/App/SettingsView.swift:75` — Einstellungen sind ~15 Abschnitte lang; Unterseiten „Schlüssel“, „Schutz“, „Mitteilungen“, „Live-Aktivitäten“, „Hilfe und Daten“ als Einstiegsliste. Nutzen: kürzere Wege, weniger Scrollen. · L · Mac
1210. `ios/App/SettingsView.swift:75` — `.searchable` über die Einstellungen (Treffer springen zum Abschnitt). Nutzen: „Ruhezeiten“ finden, ohne zu suchen. · L · Mac
1211. `ios/App/SettingsView.swift:74` — Sprungziele per `ScrollViewReader`/ID (z. B. Abschnitt Mitteilungen), damit Hinweise anderswo („Mitteilungen aus“) direkt dorthin öffnen. Nutzen: Ein-Tipp-Behebung aus anderen Ansichten. · M · Mac
1212. `ios/App/SettingsView.swift:442` — Farben `warningText`/`errorText`/`successText` bei „Kontrast erhöhen“ (`accessibilityContrast == .high`) dunkler (hell) bzw. heller (dunkel) wählen. Nutzen: besser lesbar für sehschwache Nutzer. · S · Mac
1213. `ios/App/Contrast.swift:21` — Dunkelmodus-Werte (Systemfarben auf #1C1C1E, Hintergrund gruppierter Zellen) als Konstanten ergänzen und per Test 4,5:1 prüfen; heute prüft der Test nur Hellmodus. Nutzen: Dunkelmodus-Kontrast gesichert. · S · Cloud
1214. `ios/App/SettingsView.swift:110` — Bei AX5 stapeln sich Testergebnisse; `.fixedSize(horizontal: false, vertical: true)` und keine `lineLimit`, damit Teamnamen nicht abgeschnitten werden. Nutzen: vollständige Ergebnisse bei großer Schrift. · S · Mac
1215. `ios/App/SettingsView.swift:107` — HStack aus Text + Spacer + ProgressView bricht bei AX5 unschön; `Label` mit ProgressView als Symbol bzw. `ViewThatFits`. Nutzen: sauberes Layout bei großer Schrift. · S · Mac
1216. `ios/App/SettingsView.swift:89` — Abschnitt „Mac“ auf dem iPad als „Mac-App“ / "Mac app" beschriften; „Mac“ allein kann das Gerät meinen, auf dem man gerade nicht ist. Nutzen: eindeutig. · S · Mac
1217. `ios/App/SettingsView.swift:430` — Nach „Fertig“ mit geänderten Schlüsseln Ansage „Schlüssel gesichert, Liste wird geladen“ und Erfolgs-Haptik. Nutzen: Bestätigung beim Schließen. · S · Mac
1218. `ios/App/SettingsView.swift:301` — „Fertig“ während laufendem Test deaktivieren oder Test abbrechen; das Sheet schließt sonst mitten im Netzabruf. Nutzen: kein verwaister Task. · S · Mac
1219. `ios/App/SettingsView.swift:384` — Test-Task an die Ansicht binden (`.task(id:)` statt `Task {}`), damit er beim Schließen abbricht. Nutzen: kein Netzverkehr nach dem Schließen. · S · Mac
1220. `ios/App/SettingsView.swift:416` — Bei 401/403 im Test statt `localizedDescription` „Schlüssel abgelehnt: abgelaufen oder widerrufen? Erstelle einen neuen.“ mit Link zum Anbieter. Nutzen: klarer nächster Schritt. · S · Mac
1221. `ios/App/SettingsView.swift:412` — Ohne jeden Schlüssel und ohne Mac zusätzlich Knopf „Demo ansehen“ / "Try the demo" unter dem Ergebnis. Nutzen: Neugierige kommen weiter. · S · Mac
1222. `ios/App/SettingsView.swift:164` — Ohne Schlüssel und ohne Demo ist der Mitteilungs-Schalter sinnlos; deaktivieren mit Hinweis „Erst einen Schlüssel eintragen.“ Nutzen: kein leerer Hintergrundabruf. · S · Mac
1223. `ios/App/SettingsView.swift:186` — Nach Umschalten des Kennzeichens kurze Ansage mit dem neuen Wert („Kennzeichen: 2“). Nutzen: Wirkung bestätigt. · S · Mac
1224. `ios/App/SettingsView.swift:215` — Ruhezeiten mit Wochentagen (z. B. Wochenende ganz ruhig) – Auswahl „Auch am Wochenende ganztägig“. Nutzen: freie Tage ohne Hinweise. · M · Mac
1225. `ios/App/NoteRules.swift:13` — `QuietHours.active` um optionalen Wochenend-Schalter erweitern (reine Logik, Tests für Sa/So und Mitternacht). Nutzen: Grundlage für den Wochenend-Punkt. · M · Cloud
1226. `ios/App/SettingsView.swift:226` — Morgen- und Abendbericht: Vorschau-Knopf „Beispiel zeigen“, der den Text aus `MorningSummary.text` sofort lokal anzeigt (keine Mitteilung). Nutzen: man sieht, was kommt. · S · Mac
1227. `ios/App/SettingsView.swift:120` — Toggle „Projektnamen verbergen“ als Tastaturkürzel auf dem iPad (z. B. ⌥⌘H) anbieten, für schnelle Bildschirmfreigaben. Nutzen: Namen in einer Sekunde weg. · S · Mac
1228. `ios/App/SettingsView.swift:148` — Fußnote: Mit Sperre oder verborgenen Namen zeigt Spotlight ohnehin keine Namen; ergänzen „Mit Sperre zeigt Spotlight nur Platzhalter.“ Nutzen: Nutzer versteht das Zusammenspiel. · S · Mac
1229. `ios/App/SettingsView.swift:95` — `.privacySensitive()` auch am Team-ID-Feld (:96); die Team-ID ist kein Geheimnis, verrät aber den Kunden im Bildschirmfoto/Widget-Redaction. Nutzen: einheitlicher Schutz bei Bildschirmaufnahmen. · S · Mac
1230. `ios/App/SettingsView.swift:73` — Bei Bildschirmaufnahme/-spiegelung (`UIScreen.isCaptured`) die Tokenfelder ausblenden bzw. abdecken. Nutzen: kein Token in Aufnahmen beim Support. · M · Mac
1231. `ios/App/SettingsView.swift:93` — iPad im Querformat: Schlüsselabschnitt und Testergebnisse nebeneinander (`ViewThatFits` mit HStack). Nutzen: Ergebnis neben den Feldern, kein Scrollen. · M · Mac
1232. `ios/App/SettingsView.swift:263` — Einrichtungshilfe als `.sheet` über dem Einstellungs-Sheet: auf dem iPhone stapeln sich zwei Karten; stattdessen per `NavigationLink` im selben Stack öffnen. Nutzen: flacherer Weg, Zurück-Knopf. · M · Mac
1233. `ios/App/SettingsView.swift:286` — Links haben kein Kontextmenü; „Link kopieren“ ergänzen. Nutzen: Hilfe-Link teilen. · S · Mac
1234. `ios/App/SettingsView.swift:272` — Footer: „Die App folgt der Sprache deines iPhones.“ auf dem iPad „deines iPads“ – `UIDevice`-abhängig oder neutral „deines Geräts“ / "your device's language". Nutzen: korrekt auf iPad. · S · Cloud
1235. `ios/App/SettingsView.swift:281` — „… auf diesem iPhone nicht mehr“ steht auch auf dem iPad; neutral „auf diesem Gerät“ / "on this device". Nutzen: korrekt auf iPad. · S · Cloud
1236. `ios/App/SettingsView.swift:277` — Knopftext „… von diesem iPhone entfernen …“ und Dialog :332/:338 auf iPad falsch; „von diesem Gerät“ / "from this device". Nutzen: korrekt auf iPad. · S · Cloud
1237. `ios/App/SettingsView.swift:102` — „Das iPhone liest nur“ auch auf dem iPad; „Die App liest nur“ / "The app only reads". Nutzen: korrekt auf iPad. · S · Cloud
1238. `ios/App/SettingsView.swift:178` — Picker-Auswahl mit Erklärzeile: „Nur Fehler: Wartende Änderungen melden sich nicht.“ Nutzen: Folgen der Wahl klar. · S · Mac
1239. `ios/App/SettingsView.swift:160` — Hinweiszeile „Im Demo-Modus wird nichts Echtes gestartet.“ direkt unter dem Schalter. Nutzen: Sicherheit beim Ausprobieren. · S · Mac
1240. `ios/App/SettingsView.swift:141` — Reihenfolge im Schutzabschnitt: zuerst Sperre + Wartezeit, dann Biometrie, dann strenger Schutz, dann Namen verbergen; heute beginnt er mit dem Namensschalter. Nutzen: Wichtigstes oben. · S · Mac
1241. `ios/App/SettingsView.swift:152` — Fußzeilen-VStack: bei AX5 Abstand 4 pt zu knapp, `spacing: 8`. Nutzen: Absätze unterscheidbar. · S · Mac
1242. `ios/App/SettingsView.swift:83` — Ist noch kein Schlüssel und kein Mac verbunden, den Mac-Abschnitt hervorheben (`.borderedProminent`-Knopf „Mit dem Mac verbinden …“). Nutzen: schnellster Einstieg sichtbar. · S · Mac
1243. `ios/App/SettingsView.swift:397` — Vercel-Ergebnis zeigt Teamnamen; bei langen Namen in Split View umbrechen statt abschneiden und `·`-Trennung durch Zeilenumbruch ersetzen. Nutzen: lesbar schmal. · S · Mac
1244. `ios/App/SettingsView.swift:406` — Unbekannte Team-ID: statt Rohfehler „Team nicht gefunden. Prüfe die Team-ID (beginnt mit team_).“ Nutzen: klare Ursache. · S · Mac
1245. `ios/App/SettingsView.swift:410` — Render-Ergebnis: Kontoname plus Zahl der Dienste („3 Dienste“), damit ein falsches Konto auffällt. Nutzen: Prüfung, ob das richtige Konto. · M · Mac
1246. `ios/App/SettingsView.swift:411` — GitHub-Ergebnis: Ablaufdatum aus `KeyHealth.expires` anhängen („läuft in 12 Tagen ab“). Nutzen: Ablauf beim Test sichtbar. · S · Mac
1247. `ios/App/SettingsView.swift:56` — `clock()` rechnet mit `Date()` als Tag; bei Sommerzeitwechsel kann 02:30 nicht existieren und springt. Zeitwahl auf 0–23 h/Minuten ohne Tagesbezug (fester Referenztag ohne DST). Nutzen: keine springenden Zeiten. · S · Mac
1248. `ios/App/SettingsView.swift:217` — DatePicker mit `.environment(\.locale, appLocale)`, damit bei App-Sprache Deutsch auch 24-h-Format kommt, unabhängig von der Systemregion. Nutzen: einheitliche Zeitdarstellung. · S · Mac
1249. `ios/App/SettingsView.swift:233` — `NoteInbox.load()` im Label-Closure ohne Fehlerfall; bei Lesefehler „–“ statt 0. Nutzen: ehrliche Anzeige. · S · Mac
1250. `ios/App/SettingsView.swift:300` — „Fertig“ und „Abbrechen“ bei AX5 in der Navigationsleiste abgeschnitten; `.toolbarTitleDisplayMode(.inline)` bei Bedienungshilfen-Größen, damit Platz bleibt. Nutzen: Knöpfe bleiben lesbar. · S · Mac
1251. `ios/App/SettingsView.swift:323` — ConnectMac-Sheet auf dem iPad als `.formSheet`-Größe (`presentationSizing(.form)`), nicht bildschirmfüllend. Nutzen: Kontext bleibt sichtbar. · S · Mac

### AppDataView (ios/App/AppDataView.swift)

1252. `ios/App/AppDataView.swift:33` — „Letzte Projektliste“ mit nackter Zahl ist unklar; „Projekte im Zwischenspeicher“ / "Cached projects". Nutzen: Bedeutung der Zahl klar. · S · Cloud
1253. `ios/App/AppDataView.swift:33` — Wert mit `plural()` als „12 Projekte“ statt „12“; VoiceOver liest sonst nur die Zahl. Nutzen: verständlicher Wert. · S · Mac
1254. `ios/App/AppDataView.swift:35` — „Gelesen“ / "Read" in „Stand“ / "As of" ändern (die App sagt sonst überall „Stand“). Nutzen: einheitlicher Begriff, kein Verwechseln mit „gelesen/ungelesen“. · S · Cloud
1255. `ios/App/AppDataView.swift:35` — Datum zusätzlich relativ („vor 2 Std.“) und bei über einem Tag in Warnfarbe. Nutzen: Alter auf einen Blick. · S · Mac
1256. `ios/App/AppDataView.swift:37` — „Deploy-Verläufe“ in „Gespeicherte Deploy-Verläufe“ / "Saved deploy histories" ändern. Nutzen: klar, dass es lokale Kopien sind. · S · Cloud
1257. `ios/App/AppDataView.swift:38` — Größe zeigt „1.4 MB“ mit Punkt auch auf Deutsch; `Diagnostics.size` standardmäßig mit `appLocale` formatieren („1,4 MB“), den englischen Diagnosebericht explizit mit POSIX-Format aufrufen. Mit Tests. Nutzen: korrekte Zahlen im Deutschen, Bericht bleibt stabil. · S · Cloud
1258. ✅ `ios/App/AppDataView.swift:89` — „Leeren“ löscht `LogCache` nicht, obwohl dessen Datei in die angezeigte Größe (:148) zählt; `LogCache.clear()` ergänzen (und ETags/RenderDeps wie in `forgetOwnKeys`). Nutzen: Größe sinkt wirklich, gespeicherte Logs weg. · S · Mac — erledigt: LogCache.clear(), Knopf auch bei nur Logs
1259. `ios/App/AppDataView.swift:74` — Leeren-Knopf ist deaktiviert, wenn nur gespeicherte Logs da sind; Bedingung um `cacheBytes > 0` ergänzen. Nutzen: Cache immer leerbar. · S · Mac
1260. ✅ `ios/App/AppDataView.swift:41` — Fußzeile sagt „Kein Log-Text“, aber `LogCache` speichert die maskierten Logs der letzten fehlgeschlagenen Builds; korrigieren: „… und die maskierten Logs der letzten fehlgeschlagenen Builds (höchstens 8). Kein Schlüssel.“ / "… and the masked logs of the last failed builds (up to 8). No key." Nutzen: ehrliche Angabe. · S · Cloud — erledigt: Fußzeile korrigiert
1261. `ios/App/AppDataView.swift:41` — Fußzeile ergänzen: „Leeren löscht nichts bei Vercel, Render oder GitHub.“ / "Clearing deletes nothing at Vercel, Render or GitHub." Nutzen: nimmt Angst vor dem roten Knopf. · S · Cloud
1262. `ios/App/AppDataView.swift:37` — Zeile „Gespeicherte Fehler-Logs: 3“ ergänzen. Nutzen: sichtbar, was offline lesbar ist. · S · Mac
1263. `ios/App/ListTools.swift:167` — `LogCache.count` (reine Logik, Zahl der Einträge) ergänzen und testen, als Grundlage der Zeile oben. Nutzen: geprüfte Zählung. · S · Cloud
1264. `ios/App/AppDataView.swift:39` — Eigener Knopf „Letzte Suchen löschen“ / "Clear recent searches" (Wischaktion oder Zeilenknopf), ohne den ganzen Cache zu leeren. Nutzen: gezieltes Aufräumen. · S · Mac
1265. `ios/App/AppDataView.swift:45` — „Angeheftete Projekte: 4“ antippbar machen → Liste der angehefteten mit Wischen zum Lösen. Nutzen: Anheftungen verwalten ohne Liste durchsuchen. · M · Mac
1266. `ios/App/AppDataView.swift:46` — „Bis morgen ausgeblendet“ stimmt nicht mehr: Ausblenden gibt es für 1 Stunde, bis morgen und 1 Woche (IDEEN-72 #11); „Zurzeit ausgeblendet“ / "Hidden for now". Nutzen: korrekte Beschriftung. · S · Cloud
1267. `ios/App/AppDataView.swift:46` — Knopf „Alle wieder einblenden“ / "Show all again" bei `hidden > 0`. Nutzen: schneller Rückweg. · S · Mac
1268. `ios/App/AppDataView.swift:46` — Zeile für stumm geschaltete Projekte und gespeicherte Notizen ergänzen (beides steht in der Einstellungsdatei). Nutzen: vollständiger Überblick über „Deine Auswahl“. · S · Mac
1269. `ios/App/AppDataView.swift:48` — Satz „Widgets keep a small copy of the state of their own.“ glätten: "Widgets keep their own small copy of the state." Nutzen: besseres Englisch. · S · Cloud
1270. `ios/App/AppDataView.swift:48` — „entfernen in den Einstellungen“ – man ist bereits in den Einstellungen; „entfernen mit „Alle Schlüssel … entfernen“ auf der vorigen Seite“ / "remove them with "Remove all keys" on the previous page". Nutzen: genauer Weg. · S · Cloud
1271. `ios/App/AppDataView.swift:52` — Export- und Import-Knopf als `Label` mit `square.and.arrow.up` bzw. `square.and.arrow.down`. Nutzen: schneller erkannt. · S · Mac
1272. `ios/App/AppDataView.swift:99` — Bricht man Face ID beim Export ab, passiert nichts; `outcome = „Export abgebrochen.“` / "Export canceled." Nutzen: Rückmeldung. · S · Mac
1273. `ios/App/AppDataView.swift:100` — Schlägt das Kodieren fehl, still `return`; Meldung „Die Einstellungen ließen sich nicht schreiben.“ zeigen. Nutzen: kein stummer Fehler. · S · Mac
1274. `ios/App/AppDataView.swift:53` — Dateiname mit Datum („deploy-center-settings-2026-12-19“), damit mehrere Sicherungen unterscheidbar sind. Nutzen: Ordnung in „Dateien“. · S · Mac
1275. `ios/App/AppDataView.swift:55` — Abbrechen im Sichern-Dialog liefert `.failure(CocoaError.userCancelled)` und zeigt dann fälschlich „Die Datei ließ sich nicht sichern.“; Abbruch ausnehmen. Nutzen: keine falsche Fehlermeldung. · S · Mac
1276. `ios/App/AppDataView.swift:55` — Bei echtem Fehler die Ursache nennen (z. B. kein Speicherplatz, `explain(error)`). Nutzen: behebbar. · S · Mac
1277. `ios/App/AppDataView.swift:58` — `.failure` des Importers wird ignoriert; Meldung „Die Datei ließ sich nicht öffnen.“ zeigen. Nutzen: kein stummer Fehler. · S · Mac
1278. `ios/App/AppDataView.swift:53` — `fileExporter` und `fileImporter` hängen an zwei Geschwister-Knöpfen in derselben Form; SwiftUI zeigt bei mehreren solchen Modifiern in einer Hierarchie oft nur einen. Beide an die `Form` hängen. Nutzen: beide Dialoge öffnen zuverlässig. · S · Mac
1279. `ios/App/AppDataView.swift:61` — Ergebnis-Text mit Symbol und Farbe (grün Haken / rot Dreieck) statt neutraler Fußnote. Nutzen: Erfolg/Fehler sofort erkennbar. · S · Mac
1280. `ios/App/AppDataView.swift:61` — Ergebnis per `AccessibilityNotification.Announcement` ansagen. Nutzen: VoiceOver-Nutzer erfahren Erfolg/Fehler. · S · Mac
1281. `ios/App/AppDataView.swift:61` — Ergebnis nach einiger Zeit oder bei der nächsten Aktion leeren; „Einstellungen gesichert.“ bleibt sonst bis zum Verlassen stehen. Nutzen: keine veraltete Meldung. · S · Mac
1282. `ios/App/AppDataView.swift:63` — Fußzeile: die Warnung „Die Datei nennt deine Projekte.“ steht am Ende; an den Anfang stellen. Nutzen: Datenschutzhinweis wird gelesen. · S · Cloud
1283. `ios/App/AppDataView.swift:64` — „eine Datei kann Spotlight ausschalten, aber nie eine Sperre oder einen Schutz“ ist schwer verständlich; „Beim Import kann die Datei Spotlight ausschalten; Sperre und Schutz ändert sie nie.“ / "On import a file can switch Spotlight off; it never changes the lock or protection." Nutzen: klarer Satz. · S · Cloud
1284. `ios/App/SettingsFile.swift:15` — Abendbericht (`EveningSummary.onKey`/`timeKey`) fehlt in der Einstellungsdatei; Felder in `current`, `read`-Prüfung (0..<1440) und `apply` ergänzen, mit Tests. Nutzen: Umzug aufs neue iPhone vollständig. · M · Cloud
1285. `ios/App/SettingsFile.swift:15` — Auch `undoSeconds` (Bedenkzeit) und den Vibrations-Schalter exportieren (keine Schutzschalter; „aus“ ist der sichere Wert, Import darf nur einschalten bzw. verlängern). Mit Tests. Nutzen: persönliche Gewohnheiten wandern mit. · M · Cloud
1286. ✅ `ios/App/AppDataView.swift:131` — Nach dem Import wird nur der Morgenbericht neu geplant; `EveningSummaryNote.schedule` ergänzen (nötig, sobald der Abendbericht in der Datei ist). Nutzen: importierte Zeiten wirken sofort. · S · Mac — erledigt: Abendbericht wird mitgeplant
1287. `ios/App/SettingsFile.swift:72` — Reine Funktion `summary` (Zahl der Anheftungen, stummen Projekte, Notizen, gesetzten Schalter) mit Test, für die Import-Rückfrage. Nutzen: sehen, was die Datei enthält. · S · Cloud
1288. `ios/App/AppDataView.swift:84` — Import-Rückfrage zeigt den Inhalt: „4 angeheftete, 2 stumme Projekte, 5 Notizen, Ruhezeiten 22–7 Uhr“. Nutzen: bewusster Import. · S · Mac
1289. `ios/App/AppDataView.swift:84` — Text ergänzen: „Was die Datei nicht enthält, bleibt.“ / "What the file does not hold stays as it is." (`apply` ersetzt nur genannte Felder). Nutzen: richtige Erwartung. · S · Cloud
1290. `ios/App/AppDataView.swift:81` — Vor dem Import den aktuellen Stand (`SettingsFile.current()`) merken und im Ergebnis „Rückgängig“ anbieten. Nutzen: versehentlichen Import zurücknehmen. · M · Mac
1291. `ios/App/AppDataView.swift:115` — Größenhinweis mit Grenze: „… zu groß für eine Einstellungsdatei (höchstens 1 MB).“ / "(at most 1 MB)". Nutzen: Nutzer versteht die Grenze. · S · Cloud
1292. `ios/App/AppDataView.swift:117` — „Das ist keine Einstellungsdatei von Deploy Center.“ ergänzen: „Wähle die Datei „deploy-center-settings…json“.“ Nutzen: Hinweis auf die richtige Datei. · S · Cloud
1293. `ios/App/AppDataView.swift:119` — „Die Datei stammt aus einer neueren Version der App.“ ergänzen: „Aktualisiere Deploy Center und importiere dann noch einmal.“ / "Update Deploy Center, then import again." Nutzen: klarer nächster Schritt. · S · Cloud
1294. `ios/App/AppDataView.swift:67` — Diagnose vor dem Teilen als Vorschau zeigen (Sheet mit dem Text und „Teilen“), damit man sieht, dass nichts Privates drin ist. Nutzen: Vertrauen. · M · Mac
1295. `ios/App/AppDataView.swift:67` — `ShareLink` mit `subject:` und `preview: SharePreview(L("Deploy Center diagnostics", "Deploy-Center-Diagnose"))`. Nutzen: E-Mail bekommt Betreff, Teilen-Blatt zeigt Titel. · S · Mac
1296. `ios/App/AppDataView.swift:67` — Neben „Diagnose teilen“ Knopf „Diagnose kopieren“. Nutzen: in ein Formular einfügen. · S · Mac
1297. `ios/App/AppDataView.swift:142` — Diagnose um nützliche Schalter ergänzen (Sperre an, Wartezeit, strenger Schutz, Mitteilungen an, letzte Hintergrundprüfung vor N min, Stromsparmodus, iPhone/iPad) – nur Ja/Nein und Zahlen; `Diagnostics.Facts` und Aufruf anpassen. Nutzen: Support findet Ursachen schneller. · M · Mac
1298. `ios/App/AppDataView.swift:73` — Bestätigung „Zwischenspeicher leeren?“ ohne Text; Nachricht ergänzen: „Die Liste lädt beim nächsten Öffnen neu. Angeheftete, Notizen und Schlüssel bleiben.“ / "The list reloads next time. Pins, notes and keys stay." Nutzen: weniger Zögern. · S · Mac
1299. `ios/App/AppDataView.swift:91` — Nach dem Leeren Ergebnis „Zwischenspeicher geleert (1,2 MB frei).“, Ansage und Erfolgs-Haptik. Nutzen: Wirkung bestätigt. · S · Mac
1300. `ios/App/AppDataView.swift:75` — Abschnitt mit dem Leeren-Knopf ohne Fußzeile; „Angeheftete, Notizen und Schlüssel bleiben.“ ergänzen. Nutzen: Folgen sichtbar vor dem Tippen. · S · Mac
1301. `ios/App/AppDataView.swift:78` — Werte nur bei `onAppear`; bei Rückkehr in die App (Hintergrundabruf schrieb neue Liste) über `didBecomeActive` neu lesen. Nutzen: aktuelle Zahlen. · S · Mac
1302. `ios/App/AppDataView.swift:31` — Leerzustand beim ersten Start (alles 0/„keine“): eine Zeile „Noch nichts gespeichert.“ statt fünf Nullen. Nutzen: ruhigere Ansicht. · S · Mac
1303. `ios/App/AppDataView.swift:31` — iPad: Formular auf lesbare Breite begrenzen. Nutzen: keine überlangen Zeilen. · S · Mac
1304. `ios/App/AppDataView.swift:72` — Knopf „Einstellungen zurücksetzen …“ (Sortierung, Ruhezeiten, Berichte, Tipps auf Standard; Schlüssel und Schutz bleiben) mit Bestätigung. Nutzen: Ausweg bei verbogenen Einstellungen. · M · Mac
1305. `ios/App/AppDataView.swift:39` — Zeile „Mitteilungsverlauf: 12 Einträge“ mit Link zum Verlauf. Nutzen: alles Gespeicherte an einem Ort. · S · Mac
1306. `ios/App/AppDataView.swift:8` — Eigener Dateityp (`UTType` „app.deploycenter.settings“, Endung `.deploycenter`), damit eine Sicherung in „Dateien“ per Tipp die App öffnet und den Import anbietet. Nutzen: Umzug mit einem Tipp. · L · Mac
1307. `ios/App/AppDataView.swift:148` — Größe auf dem Hauptthread gelesen; bei großer `historyCache`-Kopie spürbar. In `Task.detached` rechnen und ProgressView zeigen. Nutzen: kein Ruckeln beim Öffnen. · S · Mac
1308. `ios/App/AppDataView.swift:38` — Größe ohne Notizen, Suchen, Mitteilungsverlauf; Beschriftung „Größe des Zwischenspeichers“ präzisieren oder alles mitzählen. Nutzen: Zahl bedeutet das, was dasteht. · S · Cloud
1309. `ios/App/AppDataView.swift:40` — Kopfzeilen mit `.accessibilityAddTraits(.isHeader)` sind in `Form` automatisch, aber Werte `LabeledContent` bei AX5 umbrechen lassen (`.labeledContentStyle` vertikal), statt Zahlen abzuschneiden. Nutzen: lesbar bei großer Schrift. · S · Mac
1310. `ios/App/AppDataView.swift:57` — Import auf dem iPad auch per Drag & Drop einer JSON-Datei auf die Ansicht (`.dropDestination(for: URL.self)`). Nutzen: schneller Import aus Dateien im Split View. · M · Mac
1311. `ios/App/AppDataView.swift:52` — Export auf dem iPad mit Tastaturkürzel ⌘E, Import ⌘O (`.keyboardShortcut`). Nutzen: Tastaturbedienung. · S · Mac
1312. `ios/App/AppDataView.swift:81` — „Importieren“ im Alarm mit `role: .destructive`, da Vorhandenes ersetzt wird. Nutzen: Gewicht der Aktion sichtbar. · S · Mac
1313. `ios/App/AppDataView.swift:69` — Fußzeile Diagnose: „Nur Versionen, Anzahlen und Größen.“ ergänzen „Du siehst den Text vor dem Senden.“ (sobald die Vorschau existiert). Nutzen: Vertrauen. · S · Mac
1314. `ios/App/AppDataView.swift:62` — Kopfzeile „Einstellungsdatei“ / "Settings file" in „Sichern und umziehen“ / "Back up and move" ändern; sagt, wofür es gut ist. Nutzen: Zweck erkennbar. · S · Cloud
1315. `ios/App/AppDataView.swift:47` — Kopfzeile „Deine Auswahl“ / "Your choices" in „Angeheftet und ausgeblendet“ / "Pinned and hidden" ändern; konkreter. Nutzen: Inhalt im Titel. · S · Cloud
1316. `ios/App/AppDataView.swift:77` — Titel „Daten dieser App“ bleibt; bei AX5 `.navigationBarTitleDisplayMode(.inline)`, damit der große Titel nicht zwei Zeilen frisst. Nutzen: mehr Inhalt sichtbar. · S · Mac
1317. `ios/App/AppDataView.swift:136` — `diagnostics` wird bei jedem Neuzeichnen neu berechnet (Filter über alle Projekte); erst beim Tippen auf Teilen erzeugen (`ShareLink(item:)` mit `Transferable`, lazy). Nutzen: flüssiger bei 200 Projekten. · S · Mac
1318. `ios/App/Diagnostics.swift:22` — Bericht: „List read: never“ → „List read: never (no key or not loaded yet)“; sagt Support mehr. Nutzen: schnellere Diagnose. · S · Cloud
1319. `ios/App/Diagnostics.swift:28` — Fehleranzahl je Anbieter-Host ausgeben (Präfix der Fehlertexte „Vercel:“/„Render:“ zählen, nie Text). Mit Test. Nutzen: Support sieht, welcher Dienst hakt. · S · Cloud
1320. `ios/App/Diagnostics.swift:34` — `size` rundet „1023 KB“ nicht auf „1,0 MB“ um und zeigt „0 B“; Schwellen sauber (≥ 1000 KB → MB) und Test für Grenzen. Nutzen: gewohnte Anzeige. · S · Cloud

### ConnectMacView (ios/App/ConnectMac.swift)

1321. `ios/App/ConnectMac.swift:23` — Erstverbindung: QR-Code ist der schnellere Weg, steht aber unter der iCloud-Anleitung; ohne Verbindung beide Wege als zwei große Karten oben („QR-Code scannen“ / „Über iCloud-Schlüsselbund“). Nutzen: schnellerer Einstieg. · M · Mac
1322. `ios/App/ConnectMac.swift:26` — Fehlerzeile oben hat (anders als Settings :80) keinen „Ausblenden“-Knopf. Nutzen: Fehler wegräumen nach Behebung. · S · Mac
1323. `ios/App/ConnectMac.swift:30` — „Mit dem Mac verbunden“ steht auch, wenn „Auf diesem iPhone nicht nutzen“ an ist; dann „Verbunden, auf diesem iPhone pausiert“ mit grauem Symbol. Nutzen: Zustand stimmt. · S · Mac
1324. `ios/App/ConnectMac.swift:32` — „Schlüssel vom “ + Datum zusammengeklebt; ein `L` mit Platzhalter („Schlüssel vom \(Datum)“), sonst falscher Satzbau in anderen Sprachen. Nutzen: saubere Übersetzung. · S · Mac
1325. `ios/App/ConnectMac.swift:32` — Datum relativ („vor 3 Tagen“) und bei über 30 Tagen Warnfarbe mit „Auf dem Mac neu abgleichen?“. Nutzen: alte Schlüssel fallen auf. · S · Mac
1326. `ios/App/ConnectMac.swift:35` — Verneinter Schalter „Auf diesem iPhone nicht nutzen“ (an = aus) verwirrt; umdrehen zu „Schlüssel vom Mac auf diesem iPhone nutzen“ / "Use the Mac's keys on this iPhone". Nutzen: Schalter ohne Doppelverneinung. · S · Mac
1327. `ios/App/ConnectMac.swift:35` — Umschalten lädt neu (`didSet` → reload) ohne sichtbare Rückmeldung; ProgressView/Ansage „Liste wird neu geladen“. Nutzen: Wirkung sichtbar. · S · Mac
1328. `ios/App/ConnectMac.swift:38` — Deutsche Fußzeile nutzt gerade Anführungszeichen `\"Mit der iPhone-App verbinden\"`; in „…“ ändern. Nutzen: korrekte deutsche Typografie. · S · Cloud
1329. `ios/App/ConnectMac.swift:37` — Fußzeile ergänzen: „Nur auf diesem iPhone: Schalter oben.“ / "On this iPhone only: use the switch above." Nutzen: beide Wege zum Trennen erklärt. · S · Cloud
1330. `ios/App/ConnectMac.swift:43` — Vorschau des Codes als Liste mit Symbolen (✓ Vercel (mit Team), ✓ Render, – GitHub) statt Fließtext. Nutzen: auf einen Blick, was übernommen wird. · S · Mac
1331. `ios/App/ConnectMac.swift:43` — In der Vorschau zeigen, welche eingetippten Schlüssel ersetzt werden („Ersetzt: Vercel (auf diesem iPhone seit 12.12.)“). Nutzen: kein unbemerktes Überschreiben. · M · Mac
1332. `ios/App/ConnectMac.swift:50` — `found = nil` auch nach gescheitertem Speichern; laut Kommentar :46 soll derselbe Code erneut gehen, die Vorschau ist aber weg und man muss neu scannen (der Code ist evtl. schon abgelaufen). Bei Misserfolg `found` behalten. Nutzen: „Verbinden“ erneut tippen statt neu scannen. · S · Mac
1333. `ios/App/ConnectMac.swift:49` — Nach Erfolg schließt das Sheet ohne Bestätigung; Erfolgs-Haptik und Ansage „3 Schlüssel übernommen“ vor dem Schließen. Nutzen: Gewissheit. · S · Mac
1334. `ios/App/ConnectMac.swift:52` — „Verbinden“ mit `.keyboardShortcut(.defaultAction)`; „Verwerfen“ mit `.cancelAction`. Nutzen: Return/Esc auf dem iPad. · S · Mac
1335. `ios/App/ConnectMac.swift:41` — Erscheint die Vorschau nach dem Einfügen, VoiceOver-Fokus per `AccessibilityFocusState` auf „Verbinden“ setzen und zum Abschnitt scrollen. Nutzen: Vorschau wird gefunden. · S · Mac
1336. `ios/App/ConnectMac.swift:57` — Kopfzeile „Code gelesen“ / "Code read" in „Code erkannt“ / "Code recognized" ändern. Nutzen: eindeutiger (read = lesen/gelesen). · S · Cloud
1337. `ios/App/ConnectMac.swift:58` — Fußzeile ergänzen: „Schlüssel vom Mac über iCloud bleiben unberührt.“ / "Keys from the Mac via iCloud are not touched." Nutzen: keine Sorge um die andere Verbindung. · S · Cloud
1338. `ios/App/ConnectMac.swift:106` — Geht die App in den Hintergrund, während eine Vorschau (`found`) offen ist, die Vorschau verwerfen (Schlüssel im Speicher, Bildschirm im App-Umschalter). Nutzen: weniger Angriffsfläche. · S · Mac
1339. `ios/App/ConnectMac.swift:64` — Die drei Schritte stehen in einem Text mit „\n“; VoiceOver liest sie als einen Block. Drei `Label` mit `1.circle`/`2.circle`/`3.circle` wie in der Einrichtung. Nutzen: Schritt für Schritt navigierbar. · S · Mac
1340. `ios/App/ConnectMac.swift:65` — Deutsche Anleitung nutzt gerade Anführungszeichen `\"Mit der iPhone-App verbinden (iCloud-Schlüsselbund)\"`; in „…“ ändern. Nutzen: korrekte Typografie. · S · Cloud
1341. `ios/App/ConnectMac.swift:64` — Schritt 3 um den Prüfweg ergänzen: „Prüfen: Einstellungen → [dein Name] → iCloud → Passwörter.“ / "Check: Settings → [your name] → iCloud → Passwords." Nutzen: Nutzer findet den Schalter. · S · Cloud
1342. `ios/App/ConnectMac.swift:67` — ProgressView in „Erneut prüfen“ mit `.accessibilityLabel(L("Checking", "Wird geprüft"))`. Nutzen: VoiceOver hört den Zustand. · S · Mac
1343. `ios/App/ConnectMac.swift:66` — „Erneut prüfen“ während `checking` deaktivieren. Nutzen: kein Doppelabruf. · S · Mac
1344. `ios/App/ConnectMac.swift:138` — „Erneut prüfen“ schaltet `ignoreLink` stillschweigend ab; ist er an, Knopf „Mac-Schlüssel wieder nutzen“ nennen. Nutzen: keine unerwartete Wirkung. · S · Mac
1345. `ios/App/ConnectMac.swift:69` — „Noch nichts angekommen“ mit Uhrzeit der letzten Prüfung („zuletzt 14:05:10“). Nutzen: Nutzer sieht, dass geprüft wird. · S · Mac
1346. `ios/App/ConnectMac.swift:70` — „alle paar Sekunden“ → „alle 5 Sekunden“ / "every 5 seconds". Nutzen: genaue Angabe. · S · Cloud
1347. `ios/App/ConnectMac.swift:69` — Kommt nach 2 Minuten nichts, Checkliste einblenden (gleiche Apple-ID? Passwörter an? Mac-App läuft und Schalter an?) und auf den QR-Code verweisen. Nutzen: Hilfe statt endlosem Warten. · M · Mac
1348. `ios/App/ConnectMac.swift:75` — „In diesem Build der App nicht verfügbar“ – „Build“ ist Jargon; „Diese Version der App kann das nicht: nimm den QR-Code unten.“ / "This version of the app cannot do this: use the QR code below." Nutzen: verständlich. · S · Cloud
1349. `ios/App/ConnectMac.swift:79` — Kopfzeile „Mit deiner Apple-ID“ / "With your Apple ID" in „Über iCloud-Schlüsselbund“ / "Via iCloud Keychain" ändern; der Mac-Schalter heißt so. Nutzen: gleiche Begriffe auf beiden Geräten. · S · Cloud
1350. `ios/App/ConnectMac.swift:82` — Deutsch fehlt der Satzteil: „Der iCloud-Schlüsselbund braucht manchmal eine Minute, bis die Schlüssel da sind.“ Nutzen: vollständiger Satz wie im Englischen. · S · Cloud
1351. `ios/App/ConnectMac.swift:86` — „Code scannen …“ mit `qrcode.viewfinder`-Symbol und hervorgehoben (`.borderedProminent`), da der schnellste Weg. Nutzen: sofort auffindbar. · S · Mac
1352. `ios/App/ConnectMac.swift:86` — Ist der Kamerazugriff bereits verweigert (`AVCaptureDevice.authorizationStatus == .denied`), nicht erst die schwarze Vollbildkamera öffnen, sondern direkt Hinweis und „iOS-Einstellungen öffnen …“ zeigen. Nutzen: kein Umweg über einen leeren Bildschirm. · S · Mac
1353. `ios/App/ConnectMac.swift:86` — Ohne Kamera (`AVCaptureDevice.default(for: .video) == nil`, z. B. Simulator, manche Geräte) den Scan-Knopf ausblenden und Einfügen hervorheben. Nutzen: kein Knopf ins Leere. · S · Mac
1354. `ios/App/ConnectMac.swift:88` — `PasteButton` zeigt nur „Einfügen“; davor eine Zeile „Code auf dem Mac kopiert? Hier einfügen:“ / "Copied the code on the Mac? Paste it here:". Nutzen: Zweck des Knopfes klar. · S · Mac
1355. `ios/App/ConnectMac.swift:88` — iPad mit Tastatur: ⌘V auf der Ansicht nimmt den Code an (`.pasteDestination(for: String.self)` bzw. Tastaturbefehl). Nutzen: Einfügen ohne Zeigen. · S · Mac
1356. `ios/App/ConnectMac.swift:89` — Leere Zwischenablage ergibt „Das ist kein Deploy-Center-Code.“; eigener Text „Die Zwischenablage ist leer. Kopiere den Code auf dem Mac.“ / "The clipboard is empty. Copy the code on the Mac." Nutzen: richtige Ursache. · S · Mac
1357. `ios/App/ConnectMac.swift:91` — Fehlertext mit Warnsymbol als `Label`; die Fehler aus dem Scanner (`cancel`) werden – anders als beim Einfügen – nicht angesagt: Announcement ergänzen. Nutzen: VoiceOver erfährt, warum die Kamera zu ist. · S · Mac
1358. `ios/App/ConnectMac.swift:149` — Ein abgelehnter eingefügter Code leert die Zwischenablage stillschweigend; Hinweis „Zwischenablage geleert, weil der Code Schlüssel enthält.“ Nutzen: kein Rätsel, warum die Zwischenablage leer ist. · S · Mac
1359. `ios/App/ConnectMac.swift:94` — „gilt 90 Sekunden“ um „und nur einmal“ ergänzen („… gilt 90 Sekunden und nur einmal; …“ / "… works once, for 90 seconds; …"); `UsedCodes` sperrt Wiederholungen. Nutzen: Nutzer weiß, warum ein zweiter Scan scheitert. · S · Cloud
1360. `ios/App/ConnectMac.swift:94` — Sicherheitssatz ergänzen: „Scanne ihn nur vom eigenen Bildschirm; teile kein Foto davon.“ / "Scan it only from your own screen; never share a photo of it." Nutzen: der Code enthält Schlüssel. · S · Cloud
1361. `ios/App/ConnectMac.swift:98` — „Schlüssel auf diesem iPhone löschen“ fragt – anders als „Alle Schlüssel entfernen“ in den Einstellungen (:337) – nie nach Face ID, auch bei eingeschalteter Sperre; dieselbe Prüfung (`lockOnOpen || biometricsOnly` → `authenticate`) ergänzen. Nutzen: wer ein entsperrtes iPhone hält, kann die Schlüssel nicht löschen. · S · Mac
1362. `ios/App/ConnectMac.swift:98` — Knopf deaktivieren, wenn keine eigenen Schlüssel da sind. Nutzen: keine wirkungslose Löschaktion. · S · Mac
1363. `ios/App/ConnectMac.swift:98` — Zwei ähnliche rote Knöpfe mit verschiedener Wirkung (hier: nur eigene; Einstellungen: auch Mac-Verbindung pausieren); Text hier „Eingetippte und gescannte Schlüssel löschen …“ / "Delete keys typed or scanned here …". Nutzen: Unterschied sofort klar. · S · Cloud
1364. `ios/App/ConnectMac.swift:108` — Bestätigungsdialog ohne Text; Nachricht „Schlüssel vom Mac bleiben in Gebrauch.“ bzw. „Danach ist kein Schlüssel mehr da.“ je nach Lage. Nutzen: Folgen vor dem Tippen. · S · Mac
1365. `ios/App/ConnectMac.swift:109` — Nach dem Löschen Ansage „Schlüssel gelöscht“ und Haptik. Nutzen: Bestätigung. · S · Mac
1366. `ios/App/ConnectMac.swift:107` — „Fertig“ mit `.keyboardShortcut(.cancelAction)` (Esc schließt). Nutzen: Tastaturbedienung. · S · Mac
1367. `ios/App/ConnectMac.swift:113` — Abfrage alle 5 s läuft unbegrenzt, solange das Sheet offen ist; nach 10 Minuten anhalten und „Erneut prüfen“ anbieten. Nutzen: Akku und Netz schonen. · S · Mac
1368. `ios/App/ConnectMac.swift:118` — Kommen die Schlüssel per Abfrage an, wird nur neu geladen, ohne Rückmeldung; Erfolgs-Haptik, Ansage „Schlüssel vom Mac angekommen“ und das Sheet schließen wie bei `check()`. Nutzen: der Moment des Erfolgs ist sichtbar. · S · Mac
1369. `ios/App/ConnectMac.swift:141` — `check()` schließt bei Erfolg kommentarlos; erst Ansage/Haptik, dann schließen. Nutzen: Bestätigung. · S · Mac
1370. `ios/App/ConnectMac.swift:162` — Text gut; Knopf „Neuen Code zeigen“ gibt es auf dem iPhone nicht – Hinweis um den Mac-Pfad ergänzen: „Zeig auf dem Mac einen neuen (Einstellungen → iPhone).“ / "(Settings → iPhone)". Nutzen: Weg genannt. · S · Cloud
1371. `ios/App/ConnectMac.swift:167` — „Das ist kein Deploy-Center-Code.“ ergänzen: „Scanne den Code aus der Mac-App unter Einstellungen → iPhone.“ / "Scan the code in the Mac app under Settings → iPhone." Nutzen: richtiger Code. · S · Cloud
1372. `ios/App/ConnectMac.swift:168` — Bei „neuere Mac-App“ Knopf „Im App Store aktualisieren“. Nutzen: Behebung in einem Tipp. · S · Mac
1373. `ios/App/ConnectMac.swift:170` — „Dieser Code ist zu alt“ → „Dieser Code ist abgelaufen (gilt 90 Sekunden).“ / "This code has expired (it works for 90 seconds)." Nutzen: Grund konkret. · S · Cloud
1374. `ios/App/ConnectMac.swift:172` — „Der Code enthält keinen Vercel- oder Render-Schlüssel.“ ergänzen: „Trag in der Mac-App erst einen ein.“ / "Add one in the Mac app first." Nutzen: nächster Schritt. · S · Cloud
1375. `ios/App/ConnectMac.swift:183` — `describe` verbindet mit Kommas und hängt „, vom Mac um …“ an („Vercel, Render, GitHub, vom Mac um 14:05.“); mit `ListFormatter` („Vercel, Render und GitHub – vom Mac, 14:05“). Nutzen: natürlicher Satz. · S · Mac
1376. `ios/App/ConnectMac.swift:188` — `UsedCodes` und `describe` in eine reine Datei (z. B. SetupPlan.swift) verschieben und in ios/Tests prüfen (Grenze 20, leere ID, Doppelte). Nutzen: Sicherheitslogik getestet. · S · Mac
1377. `ios/App/ConnectMac.swift:228` — Kamerabild ohne Zielrahmen; abgerundetes Quadrat als Sucher-Overlay in der Mitte. Nutzen: Nutzer weiß, wohin zielen. · M · Mac
1378. `ios/App/ConnectMac.swift:303` — `rectOfInterest` auf den Sucherrahmen setzen, damit fremde QR-Codes am Rand nicht gelesen werden. Nutzen: weniger Fehlerkennungen. · S · Mac
1379. `ios/App/ConnectMac.swift:229` — „Abbrechen“ als weiße Schrift direkt auf dem Kamerabild; bei hellem Bild kaum lesbar. Halbtransparente Kapsel/Blur dahinter. Nutzen: Kontrast immer ausreichend. · S · Mac
1380. `ios/App/ConnectMac.swift:229` — „Abbrechen“ erscheint erst nach erteilter Kameraerlaubnis (:252); während der iOS-Abfrage oder bei langsamem Start ist der Bildschirm schwarz ohne Ausweg. Knopf sofort in `viewDidLoad` einfügen. Nutzen: immer ein Ausgang. · S · Mac
1381. `ios/App/ConnectMac.swift:238` — Hinweis-Label: Text berührt die runden Ecken (UILabel ohne Innenabstand); in eine Container-View mit 12 pt Rand legen. Nutzen: sauber lesbar. · S · Mac
1382. `ios/App/ConnectMac.swift:238` — Hintergrund-Alpha 0,55 gibt über hellem Bild nur knapp 4,5:1; auf 0,7 erhöhen oder Blur. Nutzen: Kontrast gesichert. · S · Mac
1383. `ios/App/ConnectMac.swift:259` — Taschenlampen-Knopf zeigt immer „Licht“, sein Zustand ist nur für VoiceOver sichtbar; Symbol `flashlight.off.fill`/`flashlight.on.fill` wechseln. Nutzen: Zustand auch sichtbar. · S · Mac
1384. `ios/App/ConnectMac.swift:290` — `session.addInput/addOutput` laufen auf dem Hauptthread; Konfiguration in `sessionQueue` mit `beginConfiguration/commitConfiguration`. Nutzen: kein Ruckeln beim Öffnen. · M · Mac
1385. `ios/App/ConnectMac.swift:309` — Kein Zoom: neuere iPhones fokussieren nah schlecht; `videoZoomFactor` je nach Mindestfokusabstand (1,5–2×) setzen bzw. Pinch-Zoom. Nutzen: Code am Mac-Bildschirm wird schneller erkannt. · M · Mac
1386. `ios/App/ConnectMac.swift:344` — Nur `objects.first` wird geprüft; bei mehreren Codes im Bild alle durchgehen und den Deploy-Center-Code nehmen. Nutzen: zuverlässiger. · S · Mac
1387. `ios/App/ConnectMac.swift:290` — iPad in Split View/Slide Over: die Kamera wird von iOS unterbrochen (`videoDeviceNotAvailableWithMultipleForegroundApps`); `AVCaptureSessionWasInterrupted` beobachten und Hinweis „Kamera nur im Vollbild verfügbar – oder Code einfügen“ zeigen. Nutzen: kein schwarzes Bild ohne Erklärung. · M · Mac
1388. `ios/App/ConnectMac.swift:232` — Läuft VoiceOver (`UIAccessibility.isVoiceOverRunning`), Hinweis ergänzen: „Einfacher mit VoiceOver: Code am Mac kopieren und einfügen.“ Nutzen: zugänglicherer Weg wird genannt. · S · Mac
1389. `ios/App/ConnectMac.swift:226` — Hardware-Tastatur: Esc bzw. ⌘. schließt die Kamera (`UIKeyCommand`). Nutzen: Tastaturbedienung auf dem iPad. · S · Mac
1390. `ios/App/ConnectMac.swift:347` — Abgelehnter Code bleibt dauerhaft als Hinweis stehen; nach 4 s zum Zielhinweis zurückkehren und `rejected` leeren, damit derselbe Code nach Korrektur der Uhr erneut geprüft wird. Nutzen: Kamera bleibt nutzbar. · S · Mac
1391. `ios/App/ConnectMac.swift:345` — Bei Erfolg schließt die Kamera sofort; kurzes grünes Aufleuchten des Rahmens (ohne bei „Bewegung reduzieren“) vor dem Schließen. Nutzen: sichtbarer Treffer. · S · Mac
1392. `ios/App/ConnectMac.swift:252` — Bei AX5 überlagern sich „Licht“ und „Abbrechen“ auf schmalen Geräten nicht, aber der Hinweis unten kann bis zur Mitte wachsen; Höhe begrenzen und scrollbar machen. Nutzen: Kamerabild bleibt sichtbar. · S · Mac
1393. `ios/App/ConnectMac.swift:121` — Kamera als `.fullScreenCover` auf dem iPad im Querformat: Sucher mittig und Knöpfe in Daumennähe; Layout für Querformat prüfen. Nutzen: auf dem iPad bequem haltbar. · S · Mac
1394. `ios/App/ConnectMac.swift:104` — Auf dem iPad als Formblatt-Größe (`presentationSizing(.form)`). Nutzen: nicht bildschirmfüllend. · S · Mac
1395. `ios/App/ConnectMac.swift:85` — Abschnitt QR-Code: Kopfzeile „Mit einem QR-Code“ in „QR-Code oder Einfügen“ / "QR code or paste" ändern, weil auch Einfügen dort liegt. Nutzen: zweiter Weg wird gesehen. · S · Cloud
1396. `ios/App/ConnectMac.swift:100` — „Um einen Schlüssel überall unbrauchbar zu machen, lösche ihn bei Vercel, Render oder GitHub.“ – je Anbieter ein Link zur Token-Seite. Nutzen: Widerruf in einem Tipp. · S · Mac
1397. `ios/App/ConnectMac.swift:28` — Abschnitt „Verbunden“ zeigt nicht, welche Anbieter der Mac liefert; Zeile „Vercel, Render (kein GitHub)“ aus `store.linked`. Nutzen: Lücken sichtbar. · S · Mac
1398. `ios/App/ConnectMac.swift:94` — Fußzeile ist bei AX5 sehr lang; den Mac-Pfad als eigenen Schritt-Label über den Knöpfen, die Sicherheitsinfo in die Fußzeile. Nutzen: Anleitung zuerst. · S · Mac
1399. `ios/App/ConnectMac.swift:151` — Haptik bei Fehler nur, wenn das Gerät eine Taptic Engine hat; auf dem iPad stattdessen kurze visuelle Hervorhebung des Fehlertexts. Nutzen: Rückmeldung auf jedem Gerät. · S · Mac
1400. `ios/App/ConnectMac.swift:47` — `foundByPaste`-Kombination: wird erst gescannt und dann eingefügt, gilt der alte Zustand; beim Scannen `foundByPaste = false` setzen. Nutzen: keine falsche Zwischenablage-Löschung. · S · Mac
1401. `ios/App/ConnectMac.swift:229` — Kamera-Knöpfe mit `accessibilityHint` („Schließt die Kamera“) und Reihenfolge Hinweis → Licht → Abbrechen per `accessibilityElements`. Nutzen: logische VoiceOver-Reihenfolge. · S · Mac
1402. `ios/App/ConnectMac.swift:276` — Nach Kamerastart zusätzlich ansagen „Kamera bereit“. Nutzen: Blinde wissen, wann sie zielen können. · S · Mac
1403. `ios/App/ConnectMac.swift:24` — Ansicht hat keinen Leerzustand-Text „Noch nicht verbunden“ oben; eine Statuszeile (grau Kreis) analog zum verbundenen Zustand. Nutzen: Zustand immer oben ablesbar. · S · Mac

### SetupGuideView (ios/App/SetupGuideView.swift)

1404. `ios/App/SetupGuideView.swift:20` — Schrittangabe ohne Namen; „Schritt 2 von 4: Verbindung testen“ (Namen aus `SetupStep.title`). Nutzen: VoiceOver und Sehende wissen, wo sie sind. · S · Mac
1405. `ios/App/SetupPlan.swift:8` — `SetupStep.title` (zweisprachig über `L`) und `previous` ergänzen, mit Tests. Nutzen: Grundlage für Schrittnamen und Zurück. · S · Cloud
1406. `ios/App/SetupGuideView.swift:29` — Kein „Zurück“; Knopf „Zurück“ / "Back" ab Schritt 3. Nutzen: Schritt erneut ansehen. · S · Mac
1407. `ios/App/SetupGuideView.swift:29` — „Weiter“ als großer `.borderedProminent`-Knopf unten (`safeAreaInset`), nicht als Textzeile in der Form. Nutzen: Hauptaktion klar, Daumenreichweite. · S · Mac
1408. `ios/App/SetupGuideView.swift:29` — `.keyboardShortcut(.defaultAction)` für Weiter/Fertig. Nutzen: Return auf dem iPad. · S · Mac
1409. `ios/App/SetupGuideView.swift:36` — „Überspringen“ mit `.keyboardShortcut(.cancelAction)`. Nutzen: Esc auf dem iPad. · S · Mac
1410. `ios/App/SetupGuideView.swift:30` — Beim Schrittwechsel VoiceOver-Fokus auf die neue Abschnittsüberschrift setzen (`AccessibilityFocusState`) bzw. `.screenChanged`. Nutzen: VoiceOver bleibt nicht auf „Weiter“ stehen. · S · Mac
1411. `ios/App/SetupGuideView.swift:19` — Fortschritt animiert wechseln, außer bei „Bewegung reduzieren“. Nutzen: Orientierung ohne Störung. · S · Mac
1412. `ios/App/SetupGuideView.swift:34` — Titel „Einrichten“ / "Set up" in „Erste Schritte“ / "Getting started" ändern. Nutzen: freundlicher, passt zu „Überspringen“. · S · Cloud
1413. `ios/App/SetupGuideView.swift:36` — Im letzten Schritt „Überspringen“ ausblenden (es gibt nichts mehr zu überspringen). Nutzen: keine doppelte Schließen-Aktion. · S · Mac
1414. `ios/App/SetupGuideView.swift:91` — Letzter Schritt: Fußnote „Findest du später unter Einstellungen → Einrichtungshilfe.“ / "Find it later under Settings → Setup guide." Nutzen: kein Zwang, alles jetzt zu tun. · S · Mac
1415. `ios/App/SetupGuideView.swift:41` — Test beim Erscheinen des Schritts automatisch starten (`.task`), statt einen Tipp zu verlangen. Nutzen: ein Schritt weniger. · S · Mac
1416. `ios/App/SetupGuideView.swift:45` — Nach dem ersten Test Knopf „Erneut testen“ / "Test again" nennen. Nutzen: klarer Zweck. · S · Mac
1417. `ios/App/SetupGuideView.swift:45` — ProgressView ohne Beschriftung; `.accessibilityLabel(L("Testing", "Wird getestet"))`. Nutzen: VoiceOver hört den Zustand. · S · Mac
1418. `ios/App/SetupGuideView.swift:49` — Ist `keyRefused` wahr, aber `errors` leer, zeigt der Schritt gar nichts; Meldung „Ein Schlüssel wurde abgelehnt.“ mit Knopf „In den Einstellungen prüfen“. Nutzen: kein stummer Fehlschlag. · S · Mac
1419. `ios/App/SetupGuideView.swift:50` — „0 Projekte gelesen“ mit grünem Haken ist irreführend (falsches Team?); bei 0 gelb „Keine Projekte gefunden – Team-ID prüfen?“. Nutzen: häufigster Einrichtungsfehler fällt auf. · S · Mac
1420. `ios/App/SetupGuideView.swift:50` — Erfolg je Anbieter aufschlüsseln („Vercel 8 · Render 4“). Nutzen: man sieht, ob beide Konten greifen. · S · Mac
1421. `ios/App/SetupGuideView.swift:53` — Bei Fehlern Knopf „In den Einstellungen beheben“ (öffnet Schlüssel), statt den Nutzer in einer Sackgasse zu lassen. Nutzen: direkter Weg zur Lösung. · M · Mac
1422. `ios/App/SetupGuideView.swift:54` — Ergebnis des Tests per Ansage vorlesen („12 Projekte gelesen“ bzw. Fehler). Nutzen: VoiceOver-Nutzer erfahren das Ergebnis. · S · Mac
1423. `ios/App/SetupGuideView.swift:59` — Deutsch grammatisch falsch („Passwörter … muss … an sein“); „Fehlen Schlüssel vom Mac: Auf beiden Geräten müssen Passwörter (iCloud-Schlüsselbund) für diese Apple-ID eingeschaltet sein.“ Nutzen: korrektes Deutsch. · S · Cloud
1424. `ios/App/SetupGuideView.swift:58` — „Nothing is deployed.“ / „Es wird nichts deployt.“ an den Anfang als eigene beruhigende Zeile neben dem Testknopf. Nutzen: Angst vor dem Testknopf nehmen. · S · Mac
1425. `ios/App/SetupGuideView.swift:65` — „1.circle“-Symbole liest VoiceOver als „Eins, Kreis“ o. Ä.; Label je Schritt mit `.accessibilityLabel("Schritt 1: …")` und Bild ausblenden. Nutzen: saubere Ansage. · S · Mac
1426. `ios/App/SetupGuideView.swift:65` — „Halte eine freie Stelle auf dem Home-Bildschirm gedrückt.“ ergänzen „…, bis die Apps wackeln.“ / "…, until the apps jiggle." Nutzen: klarer Zielzustand. · S · Cloud
1427. `ios/App/SetupGuideView.swift:67` — „…und wähle eine Größe.“ → „…und wähle Art und Größe.“ / "…and pick a kind and size." (es gibt mehrere Widgets). Nutzen: richtige Erwartung. · S · Cloud
1428. `ios/App/SetupGuideView.swift:63` — Prüfen, ob schon ein Widget da ist (`WidgetCenter.shared.getCurrentConfigurations`), und dann „Widget ist schon da ✓“ zeigen. Nutzen: kein überflüssiger Schritt. · M · Mac
1429. `ios/App/SetupGuideView.swift:67` — Vierte Zeile für den Sperrbildschirm: „Sperrbildschirm: gedrückt halten → Anpassen → Sperrbildschirm.“ / "Lock Screen: touch and hold → Customize → Lock Screen." Nutzen: Fehlerzähler-Widget wird entdeckt. · S · Mac
1430. `ios/App/SetupGuideView.swift:63` — Kleine Illustration/Animation des Hinzufügens (bei „Bewegung reduzieren“ Standbild). Nutzen: schneller verstanden als drei Sätze. · L · Mac
1431. `ios/App/SetupGuideView.swift:10` — Schritt mit `@SceneStorage` sichern: der Widget-Schritt schickt den Nutzer zum Home-Bildschirm, beendet iOS die App, beginnt die Hilfe von vorn. Nutzen: Fortsetzen nach dem Ausflug. · S · Mac
1432. `ios/App/SetupGuideView.swift:76` — „Mitteilungen sind an“ prüft nur die App-Einstellung, nicht die iOS-Erlaubnis; bei widerrufener Erlaubnis falsch. `authorizationStatus` abfragen. Nutzen: Anzeige stimmt. · S · Mac
1433. `ios/App/SetupGuideView.swift:87` — Bei Verweigerung nur Text; Knopf „iOS-Einstellungen öffnen …“ ergänzen. Nutzen: Behebung in einem Tipp. · S · Mac
1434. `ios/App/SetupGuideView.swift:88` — Text ergänzen: „Einschalten unter Einstellungen → Mitteilungen → Deploy Center.“ / "Turn them on in Settings → Notifications → Deploy Center." Nutzen: Weg genannt. · S · Cloud
1435. `ios/App/SetupGuideView.swift:80` — Während der iOS-Abfrage den Knopf deaktivieren und ProgressView zeigen. Nutzen: kein Doppeltippen. · S · Mac
1436. `ios/App/SetupGuideView.swift:82` — Nach dem Einschalten direkt zwei Schalter anbieten: „Nur Fehler melden“ und „Morgenbericht“. Nutzen: sinnvolle Grundeinstellung ohne Umweg. · M · Mac
1437. `ios/App/SetupGuideView.swift:82` — Abendbericht/Morgenbericht werden nach dem Einschalten nicht geplant (`MorningSummaryNote.schedule` fehlt hier, anders als in den Einstellungen :174). Aufruf ergänzen. Nutzen: gleiches Verhalten wie in den Einstellungen. · S · Mac
1438. `ios/App/SetupGuideView.swift:23` — Optionaler Schritt „App sperren?“ (Face ID beim Öffnen) vor den Mitteilungen; heute erfährt man davon nur in den Einstellungen. Nutzen: Schutz wird früh angeboten. · M · Mac
1439. `ios/App/SetupGuideView.swift:30` — Abschlussseite statt sofortigem Schließen: „Fertig: 12 Projekte, Widget, Mitteilungen an“ mit Erfolgs-Haptik. Nutzen: Gefühl des Abschlusses. · S · Mac
1440. `ios/App/SetupGuideView.swift:29` — Auf dem Test-Schritt „Weiter“ erst nach einem Test hervorheben; vorher „Ohne Test weiter“ in Sekundärstil. Nutzen: der wichtige Test wird nicht übersprungen. · S · Mac
1441. `ios/App/SetupGuideView.swift:16` — iPad: Form auf lesbare Breite begrenzen bzw. `presentationSizing(.form)`. Nutzen: keine überlangen Zeilen. · S · Mac
1442. `ios/App/SetupGuideView.swift:19` — ProgressView mit `.accessibilityValue("Schritt 2 von 4")` statt Prozentangabe. Nutzen: verständliche Ansage statt „50 Prozent“. · S · Mac
1443. `ios/App/SetupGuideView.swift:43` — Test-Task beim Schließen abbrechen (`.task(id:)`), sonst setzt er nach dem Schließen noch Zustand. Nutzen: kein verwaister Task. · S · Mac
1444. `ios/App/SetupGuideView.swift:43` — Offline: statt Fehlerliste klarer Hinweis „Keine Verbindung – Test später wiederholen“ und Weiter trotzdem erlauben. Nutzen: Einrichtung nicht blockiert. · S · Mac
1445. `ios/App/SetupGuideView.swift:53` — Lange Fehlertexte (Proxy, Anmeldeseite) bei AX5 umbrechen ohne Abschneiden, `.fixedSize(horizontal: false, vertical: true)`. Nutzen: vollständig lesbar. · S · Mac
1446. `ios/App/SetupGuideView.swift:77` — Erfolgs-Label mit Haptik beim Umspringen auf „an“. Nutzen: spürbare Bestätigung. · S · Mac
1447. `ios/App/SetupGuideView.swift:92` — Fußzeile „ein Hinweis kann also spät kommen“ ergänzen: „Stromsparmodus und ausgeschaltete Hintergrundaktualisierung verhindern sie.“ Nutzen: bekannte Ursache früh genannt. · S · Cloud
1448. `ios/App/SetupGuideView.swift:69` — Fußzeile Widgets: „open the app once after adding one“ → „…; danach aktualisiert es sich selbst, so oft iOS es erlaubt.“ / "…; it then updates itself as often as iOS allows." Nutzen: richtige Erwartung an Aktualität. · S · Cloud
1449. `ios/App/SetupGuideView.swift:36` — Wischen zum Schließen auf dem Test-Schritt sofort möglich; das ist ok, aber dann einmalig Hinweis in der Liste „Einrichtung später unter Einstellungen“. Nutzen: Rückweg bekannt. · S · Mac
1450. `ios/App/SetupGuideView.swift:25` — Schritt Widgets auf dem iPad: Home-Bildschirm-Anleitung gilt dort leicht anders (Widgets im Seitenbereich „Heute“); Text je Gerät. Nutzen: stimmt auf dem iPad. · S · Mac

### GuideCards (ios/App/GuideCards.swift)

1451. `ios/App/GuideCards.swift:8` — „Nach rechts heftet an, nach links deployt (die App fragt vorher).“ holprig; „Nach rechts: anheften. Nach links: deployen (mit Rückfrage).“ / "Right: pin. Left: deploy (the app asks first)." Nutzen: schneller erfasst. · S · Cloud
1452. `ios/App/GuideCards.swift:8` — Mit VoiceOver ist Wischen anders belegt; dann Text „Aktionen: mit einem Finger nach oben oder unten wischen“ / "Actions: swipe up or down with one finger" zeigen. Nutzen: Tipp passt zur Bedienart. · S · Mac
1453. `ios/App/GuideCards.swift:13` — „Gedrückt halten“ ohne Objekt; „Ein Projekt gedrückt halten“ / "Touch and hold a project". Nutzen: klar, wo. · S · Cloud
1454. `ios/App/GuideCards.swift:14` — „Das Menü hat Deployen, Zurückrollen, Domain und Dashboard.“ → „Im Menü: Deployen, Zurückrollen, Domain öffnen, Dashboard.“ / "In the menu: deploy, roll back, open the domain, dashboard." Nutzen: natürlicher Satz. · S · Cloud
1455. `ios/App/GuideCards.swift:13` — Auf dem iPad mit Zeiger/Trackpad zusätzlich „oder Rechtsklick“ / "or right-click" zeigen. Nutzen: passt zur Eingabe. · S · Mac
1456. `ios/App/GuideCards.swift:20` — „Was wartet oder fehlschlug, auf dem Home-Bildschirm“ ist ein Satzfragment; „Sieh auf dem Home-Bildschirm, was wartet oder fehlschlug: …“ / "See what waits or failed on your Home Screen: …". Nutzen: vollständiger Satz. · S · Cloud
1457. `ios/App/GuideCards.swift:20` — „touch and hold it“ bezieht sich unklar auf den Home-Bildschirm; „eine freie Stelle gedrückt halten“ / "touch and hold an empty spot". Nutzen: richtige Geste. · S · Cloud
1458. `ios/App/GuideCards.swift:22` — WidgetTip nicht zeigen, wenn schon ein Widget da ist (TipKit-Regel mit Parameter aus `WidgetCenter`). Nutzen: kein überflüssiger Tipp. · M · Mac
1459. `ios/App/GuideCards.swift:30` — Tipps erledigen, sobald die Aktion genutzt wurde (`SwipeTip().invalidate(reason: .actionPerformed)` beim ersten Wischen, `MenuTip` beim ersten Kontextmenü). Nutzen: keine Tipps zu Bekanntem. · M · Mac
1460. `ios/App/GuideCards.swift:10` — SwipeTip erst ab dem zweiten Öffnen bzw. ab 3 Projekten zeigen (TipKit-Regel/Event). Nutzen: erster Eindruck nicht überladen. · M · Mac
1461. `ios/App/GuideCards.swift:9` — Symbol „hand.draw“ (Zeichnen) passt nicht zum Wischen; „hand.point.left“ bzw. „arrow.left.and.right“. Nutzen: Bild entspricht der Geste. · S · Mac
1462. `ios/App/GuideCards.swift:30` — Vierter Tipp für die Suchsyntax („Tipp `is:failed` oder `platform:render` ins Suchfeld“). Nutzen: starke Funktion wird entdeckt. · S · Mac
1463. `ios/App/GuideCards.swift:30` — Tastatur-Tipp nur bei angeschlossener Hardware-Tastatur: „⌘R lädt neu, ⌘F sucht, ⌘1–4 filtern“. Nutzen: Kürzel werden gefunden. · S · Mac
1464. `ios/App/GuideCards.swift:44` — Demo-Rundgang ohne Fortschritt; Schritte abhaken, wenn das Projekt bzw. das Build-Log geöffnet wurde. Nutzen: Rundgang führt sichtbar weiter. · M · Mac
1465. `ios/App/GuideCards.swift:55` — „Demo-Rundgang“ mit `.accessibilityAddTraits(.isHeader)`. Nutzen: Sprungziel im Überschriften-Rotor. · S · Mac
1466. `ios/App/GuideCards.swift:56` — Kreis-Ziffern-Symbole für VoiceOver ausblenden und „Schritt 1: …“ als Label. Nutzen: saubere Ansage. · S · Mac
1467. `ios/App/GuideCards.swift:59` — HStack mit „\(Name) öffnen“ und „Rundgang schließen“ läuft bei AX5 oder langem Projektnamen über; `ViewThatFits` mit VStack-Ausweich. Nutzen: Knöpfe bleiben lesbar und tippbar. · S · Mac
1468. `ios/App/GuideCards.swift:60` — Knopf „\(Name) öffnen“ mit langem Namen: Name auf eine Zeile mit `.lineLimit(1).truncationMode(.middle)`, voller Name im `accessibilityLabel`. Nutzen: ordentliches Layout. · S · Mac
1469. `ios/App/GuideCards.swift:64` — Knöpfe in `.footnote` und `.borderless` sind unter 44 pt hoch; `.frame(minHeight: 44)` bzw. `.contentShape`. Nutzen: Tippziele nach Richtlinie. · S · Mac
1470. `ios/App/GuideCards.swift:62` — „Rundgang schließen“ ist endgültig; Hinweis „Später wieder unter Einstellungen → Tipps erneut zeigen“ bzw. Rückgängig-Möglichkeit. Nutzen: kein versehentliches Verlieren. · S · Mac
1471. `ios/App/GuideCards.swift:53` — Rundgangskarte hebt sich nicht ab; `.listRowBackground` in Akzentfarbe (leicht) und Abstand. Nutzen: als Hilfe erkennbar, nicht als Projekt. · S · Mac
1472. `ios/App/GuideCards.swift:66` — Ganze Karte in `.footnote`; Schritte in `.subheadline`, damit sie bei Standardgröße gut lesbar sind. Nutzen: Lesbarkeit. · S · Mac
1473. `ios/App/GuideCards.swift:57` — „Öffne das Build-Log“ → genauer Knopfname: „Tippe auf „Build-Log““ / "Tap "Build log"" (so heißt die Seite). Nutzen: Nutzer findet den Knopf. · S · Cloud
1474. `ios/App/GuideCards.swift:56` — Rundgang greift, wenn ein Projekt fehlgeschlagen ist; ist keins fehlgeschlagen (nach Demo-Deploy), verschwindet er kommentarlos. Dann Abschluss „Rundgang fertig“ mit Schließen. Nutzen: kein plötzliches Verschwinden. · S · Mac
1475. `ios/App/GuideCards.swift:60` — Auf dem iPad (Split View) öffnet `selection` das Detail rechts; Fokus/VoiceOver dorthin lenken. Nutzen: man merkt, dass etwas aufging. · S · Mac
1476. `ios/App/GuideCards.swift:47` — TipView ohne Aktionsknopf; SwipeTip mit Aktion „Zeigen“, die die erste Zeile kurz anschiebt (nicht bei „Bewegung reduzieren“). Nutzen: Geste wird sichtbar. · M · Mac
1477. `ios/App/GuideCards.swift:45` — Tipps auch im Demo-Modus nach dem Rundgang zeigen (heute nie); dort lernen Neue die Gesten am gefahrlosesten. Nutzen: Lernen ohne Risiko. · S · Mac
1478. `ios/App/GuideCards.swift:58` — „Geh zurück und deploye ein wartendes Projekt.“ → „Deploye dann ein wartendes Projekt: nach links wischen.“ / "Then deploy a waiting project: swipe left." Nutzen: Geste wird gleich mitgelernt. · S · Cloud
1479. `ios/App/GuideCards.swift:47` — TipViews auf dem iPad in der schmalen Seitenleiste: `TipView(…, arrowEdge: nil)` mit `.tipImageSize` kleiner, damit sie nicht die halbe Leiste füllen. Nutzen: Liste bleibt sichtbar. · S · Mac
1480. `ios/App/GuideCards.swift:41` — Während „Projektnamen verbergen“ an ist, Rundgang mit Platzhalternamen zeigen (`shownName` tut das) – prüfen und für Screenshots den Rundgang aus. Nutzen: keine Namen in Bildschirmfotos. · S · Mac
1481. `ios/App/GuideCards.swift:56` — Bei Dunkelmodus haben die Kreis-Symbole Akzentfarbe auf dunkelgrau; mit `Color.activeText` für Kontrast 4,5:1 einfärben. Nutzen: Kontrast. · S · Mac

## D. Rahmen, Überlagerungen, Fragen, Insights, Verlauf, Kurzbefehle (Views, DeployCenterApp, Overlays, Asks, LogFromNote, Insights, NoteInbox, Shortcuts, Siri, Undo)


### RootView (ios/App/Views.swift)

1482. `ios/App/Views.swift:16` — Neben `selection` auch Suchtext, Such-Scope und Spaltensichtbarkeit per `@SceneStorage` je Fenster sichern (heute geht nach einem Neustart durch iPadOS nur die Auswahl zurück). Nutzen: Zustandswiederherstellung wie bei Systemapps. · M · Mac
1483. `ios/App/Views.swift:16` — `@SceneStorage("selection")` beim Entfernen aller Schlüssel (`wipeTraces`) mitleeren; heute bleibt ein alter Projektschlüssel im Szenenzustand stehen und wählt nach dem nächsten Verbinden ein fremdes Projekt aus. Nutzen: kein Überraschungs-Detail nach Kontowechsel. · S · Mac
1484. `ios/App/Views.swift:22` — `UIScreen.main.isCaptured` (veraltet, falsch bei mehreren Fenstern/externem Bildschirm) durch `traitCollection.sceneCaptureState` der eigenen Fensterszene ersetzen. Nutzen: Aufnahmeschutz auch im zweiten Stage-Manager-Fenster korrekt. · M · Mac
1485. `ios/App/Views.swift:37` — Hinweis aus `deployBlocked` mit Projektnamen versehen („shop-web: Ein Build läuft.“ / „shop-web: A build is running.“) und `project: p.key` an `say` geben. Nutzen: Bei Aufruf aus Widget/Mitteilung ist klar, welches Projekt gemeint ist; Tipp öffnet es. · S · Mac
1486. `ios/App/Views.swift:37` — Blockierten Deploy aus Widget/Mitteilung als Fehler-Toast (`error: true`) zeigen statt als normalen, der nach 5 s verschwindet. Nutzen: Wer per Mitteilung kam, verpasst den Grund nicht. · S · Mac
1487. `ios/App/Views.swift:43` — `guideDue` berücksichtigt nicht die offene Log-Sheet (`store.logKey`) und offene Deploy-Fragen (`asks.deploy`, `asks.deployAll`, `asks.rollback`); dann geht `setupPending = false` verloren, weil die Sheet nicht erscheinen kann. Bedingungen ergänzen. Nutzen: Einrichtungshilfe kommt zuverlässig. · S · Mac
1488. `ios/App/Views.swift:47` — `NavigationSplitView(columnVisibility:)` mit gemerktem Wert und `.navigationSplitViewStyle(.balanced)` setzen; auf dem iPad im Hochformat liegt die Seitenleiste sonst über dem Detail und verdeckt es. Nutzen: Ruhigeres iPad-Layout. · S · Mac
1489. `ios/App/Views.swift:47` — Seitenleiste mit `.navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 440)` breiter erlauben. Nutzen: Lange Projektnamen („shop-web-checkout-staging“) werden auf dem iPad nicht abgeschnitten. · S · Mac
1490. `ios/App/Views.swift:47` — `.onDrop(of: [.url, .plainText])` am Fenster: ein hineingezogener `deploycenter://`-Link oder Domain-Text („shop-web.example.app“) wählt das passende Projekt aus. Nutzen: Drag & Drop aus Safari/Notizen auf dem iPad. · M · Mac
1491. `ios/App/Views.swift:49` — `ProgressView()` mit sichtbarem Text bauen: `ProgressView(L("Loading projects …", "Projekte werden geladen …"))`, nicht nur als VoiceOver-Label. Nutzen: Sehende wissen beim Kaltstart, worauf gewartet wird. · S · Mac
1492. `ios/App/Views.swift:49` — Nach 10 s Laden ohne Ergebnis Hinweis plus Knöpfe „Erneut versuchen“ / „Try again“ und „Demo ausprobieren“ / „Try the demo“ zeigen; heute dreht der Kreisel ohne Ende, wenn ein Anbieter hängt. Nutzen: Kein toter Startbildschirm im Funkloch. · M · Mac
1493. `ios/App/Views.swift:49` — Beim ersten Laden auf dem iPad das Detail nicht „Wähle ein Projekt“ zeigen lassen, sondern ebenfalls den Ladezustand (Zeile 71 bekommt einen `store.booted`-Zweig). Nutzen: Kein widersprüchlicher Text, solange es noch gar keine Projekte gibt. · S · Mac
1494. `ios/App/Views.swift:50` — Auf breiten Bildschirmen (`sizeClass == .regular`) die `Welcome`-Seite im Detail statt in der schmalen Seitenleiste zeigen (Seitenleiste dann leer oder ausgeblendet). Nutzen: Die Willkommensseite ist auf dem iPad heute in ~320 pt gequetscht, rechts steht „Wähle ein Projekt“. · M · Mac
1495. `ios/App/Views.swift:53` — Im Demo-Modus den Titel um ein sichtbares Abzeichen ergänzen („Demo“) mit Menü „Demo beenden“ / „End demo“; heute steht der Hinweis nur klein in der Fußzeile. Nutzen: Niemand hält Demodaten für echte. · S · Mac
1496. `ios/App/Views.swift:55` — Toolbar-Knöpfe „Letzte Deploys“ und „Einstellungen“ mit `.help(…)` versehen. Nutzen: Tooltip beim Zeigen mit Maus/Trackpad auf dem iPad. · S · Mac
1497. `ios/App/Views.swift:56` — Knopf „Letzte Deploys“ ausblenden oder deaktivieren, solange weder Konto noch Demo da ist (Willkommensseite). Nutzen: Kein leerer Bogen beim allerersten Start. · S · Mac
1498. `ios/App/Views.swift:56` — Tastaturkürzel für „Letzte Deploys“ (z. B. ⌘Y) über `DeployActions` anbieten und in `ShortcutsView` aufführen. Nutzen: Zeitleiste ohne Touch auf dem iPad. · S · Mac
1499. `ios/App/Views.swift:61` — Zahnrad mit Abzeichen versehen, wenn `store.keyRefused`, ungelesene Einträge im Mitteilungsverlauf oder eine Schlüssel-Warnung (`KeyHealth`) vorliegen. Nutzen: Wichtige Hinweise liegen heute zwei Ebenen tief in den Einstellungen. · M · Mac
1500. `ios/App/Views.swift:64` — Eigenen Toolbar-Knopf „Rückblick“ (Insights) und „Mitteilungsverlauf“ (Glocke mit Ungelesen-Zahl) ergänzen; beide sind heute nur über Einstellungen erreichbar. Nutzen: Auffindbarkeit der neuen Seiten. · M · Mac
1501. `ios/App/Views.swift:69` — Wenn `selection` gesetzt ist, das Projekt aber nicht (mehr) in `store.projects` steht (ausgeblendet, umbenannt, Konto entfernt), Auswahl leeren und Toast „shop-web ist nicht mehr in der Liste.“ / „shop-web is no longer in the list.“ zeigen statt still „Wähle ein Projekt“. Nutzen: Erklärter statt rätselhafter Wechsel. · S · Mac
1502. `ios/App/Views.swift:71` — Platzhaltertext „Choose a project“ / „Wähle ein Projekt“ zu „No project selected“ / „Kein Projekt ausgewählt“ ändern (Systemmuster für leere Detailspalten). Nutzen: Neutral, auch wenn die Seitenleiste ausgeblendet ist. · S · Cloud
1503. `ios/App/Views.swift:71` — `ContentUnavailableView` um Beschreibung und Aktion ergänzen: „Projects that wait or failed are at the top.“ / „Wartende und fehlgeschlagene Projekte stehen oben.“ plus Knopf „Erstes wartendes öffnen“ / „Open the first waiting one“. Nutzen: Schneller Einstieg auf dem iPad. · S · Mac
1504. `ios/App/Views.swift:71` — Bei leerer Projektliste (Konto ohne Projekte) einen eigenen Detailtext zeigen: „Keine Projekte in diesem Konto. Prüfe den Bereich des Tokens.“ / „No projects in this account. Check the token's scope.“ Nutzen: Häufigster Einrichtungsfehler (falsches Vercel-Team) wird benannt. · S · Mac
1505. ✅ `ios/App/Views.swift:74` — `focusedSceneValue(\.deployActions)` leeren, solange `store.locked` oder der Aufnahmeschutz aktiv ist; heute öffnen ⌘D und ⌘, die Deploy-Frage bzw. die Einstellungen über der Sperre. Nutzen: Sperre lässt sich nicht per Tastatur umgehen. · S · Mac — erledigt: ⌘, und ⌘D gesperrt
1506. `ios/App/Views.swift:77` — `DeployActions` um „Zurückrollen …“ (öffnet nur die Frage, Face ID bleibt) erweitern und im Menü ohne Kürzel anbieten. Nutzen: iPad-Tastaturnutzer erreichen Rollback ohne Kontextmenü. · S · Mac
1507. `ios/App/Views.swift:77` — `DeployActions` um „Build-Log öffnen“ (⌘L) für das gewählte Projekt erweitern. Nutzen: Fehleranalyse per Tastatur. · S · Mac
1508. `ios/App/Views.swift:77` — `DeployActions` um „Domain öffnen“ (⌘O) und „Domain kopieren“ (⇧⌘C) erweitern. Nutzen: Häufige Handgriffe ohne Maus. · S · Mac
1509. `ios/App/Views.swift:77` — Wenn ⌘D nicht geht (`deploy == nil`), Menüpunkt nicht nur grau zeigen, sondern beim Auslösen den Grund aus `deployBlocked` als Toast nennen (Menütitel „Deployen … (läuft gerade)“). Nutzen: Kein stummer Tastendruck. · S · Mac
1510. `ios/App/Views.swift:80` — `setupPending = false` erst setzen, wenn die Sheet tatsächlich erscheint (`onAppear` von `SetupGuideView`), nicht schon vorher. Nutzen: Einrichtungshilfe geht bei Sheet-Konflikt nicht verloren. · S · Mac
1511. `ios/App/Views.swift:81` — `SetupGuideView`-Sheet auf dem iPad mit `.presentationSizing(.form)` öffnen. Nutzen: Kein riesiger, leerer Bogen im Querformat. · S · Mac
1512. `ios/App/Views.swift:84` — `Donations.prepared` erst nach bestätigtem Deploy aufrufen, nicht schon beim Öffnen der Frage; abgebrochene Fragen lernen Siri sonst falsche Gewohnheiten. Nutzen: Bessere Siri-Vorschläge. · S · Mac
1513. `ios/App/Views.swift:85` — Einstellungen auf dem iPad mit `.presentationSizing(.form)` bzw. `.page` und auf dem iPhone mit `.presentationDragIndicator(.visible)` zeigen. Nutzen: Passende Größe, sichtbarer Griff. · S · Mac
1514. `ios/App/Views.swift:86` — „Letzte Deploys“ auf dem iPad im Querformat als `.inspector` neben dem Detail statt als Sheet zeigen. Nutzen: Zeitleiste und Projekt gleichzeitig sichtbar. · M · Mac
1515. `ios/App/Views.swift:88` — Alert-Titel „Report the end of deploys?“ / „Das Ende von Deploys melden?“ ersetzen durch „Get notified when a deploy is done?“ / „Benachrichtigen, wenn ein Deploy fertig ist?“. Nutzen: Klarer, alltagssprachlicher. · S · Cloud
1516. `ios/App/Views.swift:89` — Knopf „Allow“ / „Erlauben“ in „Continue“ / „Weiter“ umbenennen; erlaubt wird erst in der folgenden Systemfrage. Nutzen: Ehrliche Vorfrage, keine Doppel-Erlauben-Verwirrung. · S · Cloud
1517. `ios/App/Views.swift:94` — Alert-Text um „You can change this later in Settings.“ / „Das lässt sich später in den Einstellungen ändern.“ ergänzen (gleiches L-Paar). Nutzen: „Nicht jetzt“ wirkt nicht endgültig. · S · Cloud
1518. `ios/App/Views.swift:98` — Bei Rückkehr in den Vordergrund mit veralteter Liste (> 5 min) oben kurz „Aktualisiert …“ / „Updating …“ anzeigen (z. B. im Navigationsuntertitel), statt still neu zu laden. Nutzen: Nutzer sieht, dass die Zahlen gleich springen. · S · Mac
1519. `ios/App/Views.swift:97` — Die zwei `onChange(of: phase)`-Blöcke (Zeile 97 und 215) zu einem zusammenführen: erst sperren/entsperren, dann Link und Liste neu lesen. Nutzen: Feste Reihenfolge, keine Anfragen hinter der Sperre vor Face ID. · S · Mac
1520. `ios/App/Views.swift:108` — Spotlight-Treffer (`CSSearchableItemActionType`, `Spotlight.activity`) über denselben Pfad wie Widget-Links (`pendingOpen`) öffnen, statt `selection` blind zu setzen; ein noch nicht geladenes Projekt zeigt sonst „Wähle ein Projekt“. Nutzen: Spotlight-Tipp beim Kaltstart landet im Projekt. · S · Mac
1521. `ios/App/Views.swift:110` — `store.openKey` (Mitteilung, Schnellaktion, Toast, Verlauf) ebenfalls über `pendingOpen` auflösen und bei unbekanntem Schlüssel Toast „Projekt nicht gefunden.“ / „Project not found.“ zeigen. Nutzen: Kein stiller Fehlschlag nach einem Tipp auf eine alte Mitteilung. · S · Mac
1522. `ios/App/Views.swift:110` — Beim Öffnen eines Projekts über `openKey` offene Sheets (Einstellungen, Letzte Deploys) schließen; heute wählt der Tipp im Mitteilungsverlauf das Projekt hinter der noch offenen Einstellungs-Sheet aus und es passiert sichtbar nichts. Nutzen: Tipp führt sichtbar ins Projekt. · S · Mac
1523. `ios/App/Views.swift:112` — `confirmDeployKey` erst auswerten, wenn `store.locked == false`; heute erscheint die Deploy-Frage (mit Projektnamen und Commit-Titel) über der Sperrabdeckung. Nutzen: Kein Datenleck am gesperrten Gerät, Reihenfolge Sperre → Frage → Face ID. · M · Mac
1524. `ios/App/Views.swift:116` — Während des Nachladens für einen Deploy-Link einen Toast „Suche shop-web …“ / „Looking for shop-web …“ zeigen. Nutzen: Kein gefühlt ignorierter Tipp. · S · Mac
1525. `ios/App/Views.swift:118` — Text „Project not found. Nothing was started.“ ergänzen um „It may be hidden or belong to another account.“ / „Es ist vielleicht ausgeblendet oder gehört zu einem anderen Konto.“ Nutzen: Gibt den wahrscheinlichen Grund. · S · Cloud
1526. `ios/App/Views.swift:121` — Die nahezu gleichen Blöcke in Zeile 121–129 und 131–139 in eine Funktion `resolvePending(final:)` ziehen. Nutzen: Ein Fehlerbild weniger bei künftigen Link-Änderungen. · S · Mac
1527. `ios/App/Views.swift:124` — Wenn ein Link nach `DeepLink.patience` verworfen wird, Toast „Das Projekt aus dem Link wurde nicht gefunden.“ / „The project from the link was not found.“ zeigen statt still zu verwerfen. Nutzen: Rückmeldung bei alten Widget-Links. · S · Mac
1528. `ios/App/Views.swift:136` — Auch im `loadedAt`-Zweig bei nicht gefundenem Schlüssel dieselbe Rückmeldung geben (heute wird `pendingOpen` stumm geleert). Nutzen: Einheitliches Verhalten. · S · Mac
1529. `ios/App/Views.swift:142` — Unbekannte `deploycenter://`-Hosts nicht still ignorieren, sondern Toast „Dieser Link wird nicht unterstützt.“ / „This link is not supported.“ Nutzen: Fehler in Kurzbefehlen fallen auf. · S · Mac
1530. ✅ `ios/App/Views.swift:146` — `deploycenter://settings` bei gesperrter App erst nach dem Entsperren öffnen; heute liegt die Einstellungs-Sheet sofort über der Sperrabdeckung. Nutzen: Sperre nicht per Link umgehbar. · S · Mac — erledigt: Link wirkt erst entsperrt
1531. `ios/App/Views.swift:146` — Unterziele für Einstellungen anbieten (`deploycenter://settings/keys`, `…/notifications`), die direkt zum Abschnitt scrollen. Nutzen: Mitteilung „Schlüssel abgelehnt“ und Widget führen gezielt hin. · M · Mac
1532. `ios/App/Views.swift:147` — `deploycenter://reload` mit kurzer Rückmeldung („Wird neu geladen …“ / „Reloading …“) versehen, wenn die App schon offen ist. Nutzen: Kurzbefehl-Nutzer sehen die Wirkung. · S · Mac
1533. `ios/App/Views.swift:148` — `deploycenter://deploy` ohne `key` (oder leerem Wert) mit Toast „Im Link fehlt das Projekt.“ / „The link names no project.“ quittieren. Nutzen: Fehlerhafte Automationen werden sichtbar. · S · Mac
1534. `ios/App/Views.swift:152` — Neue harmlose Links `deploycenter://recent` (Letzte Deploys), `deploycenter://insights` und `deploycenter://inbox` ergänzen. Nutzen: Widgets, Kurzbefehle und Mitteilungen können direkt dorthin führen. · M · Mac
1535. `ios/App/Views.swift:152` — Link `deploycenter://search?q=is:failed` ergänzen, der die Liste mit dieser Suche öffnet (nutzt `ListQuery`). Nutzen: Gespeicherte Filter als Kurzbefehl/Home-Bildschirm-Link. · M · Mac
1536. `ios/App/Views.swift:165` — Auf dem iPad die Auto-Auswahl (Zeile 175) schon mit der zwischengespeicherten Liste machen, nicht erst nach `await store.reload()`. Nutzen: Detail ist beim Start sofort gefüllt statt nach mehreren Sekunden. · S · Mac
1537. `ios/App/Views.swift:175` — Auto-Auswahl nur auf dem iPad (`userInterfaceIdiom == .pad`) statt bei jeder regulären Breite; auf großen iPhones im Querformat ist die Breite auch `.regular`, beim Drehen ins Hochformat steckt man dann ungefragt im Detail. Nutzen: Kein Überraschungs-Push auf dem iPhone. · S · Mac
1538. `ios/App/Views.swift:176` — Gibt es nichts Fehlgeschlagenes oder Wartendes, das erste angeheftete bzw. erste Projekt auswählen statt das Detail leer zu lassen. Nutzen: iPad zeigt immer Inhalt. · S · Mac
1539. `ios/App/Views.swift:190` — Rückgängig-Leiste und Toast auf dem iPad nicht über beide Spalten legen, sondern im Detail-Bereich bzw. mit `maxWidth` zentriert. Nutzen: Leiste nicht halb unter der Seitenleiste. · M · Mac
1540. `ios/App/Views.swift:191` — Bei „Alle deployen“ mit Rückgängig-Fenster zeigt die Leiste nur einen Namen; stattdessen „3 Projekte starten gleich …“ / „3 projects start in a moment …“ mit einem Knopf für alle. Nutzen: Rücknahme eines Stapels möglich und verständlich. · M · Mac
1541. `ios/App/Views.swift:193` — Text „Deploying shop-web …“ / „shop-web wird deployt …“ ist falsch, solange noch nichts gestartet ist; ändern zu „shop-web starts in a moment …“ / „shop-web startet gleich …“. Nutzen: Ehrlicher Zustand im Rücknahme-Fenster. · S · Cloud
1542. `ios/App/Views.swift:193` — Sichtbaren Countdown („startet in 3 s“) bzw. `ProgressView(timerInterval:)` in die Leiste. Nutzen: Man weiß, wie viel Zeit zum Zurücknehmen bleibt. · S · Mac
1543. `ios/App/Views.swift:195` — Knopftext „Undo“ / „Zurücknehmen“ zu „Cancel deploy“ / „Deploy abbrechen“ ändern; „Zurücknehmen“ klingt nach Rollback. Nutzen: Kein Verwechseln mit Zurückrollen. · S · Cloud
1544. `ios/App/Views.swift:195` — Rücknahme-Knopf mit `.keyboardShortcut(.cancelAction)` (Esc) und ⌘Z erreichbar machen. Nutzen: iPad-Tastatur kann in 5 s reagieren. · S · Mac
1545. `ios/App/Views.swift:192` — Beim Erscheinen der Rückgängig-Leiste eine VoiceOver-Ansage („shop-web startet in 5 Sekunden. Abbrechen möglich.“) posten und den Fokus per `@AccessibilityFocusState` auf den Knopf setzen. Nutzen: Blinde Nutzer bemerken das Fenster überhaupt. · S · Mac
1546. `ios/App/Views.swift:192` — Leiste bei Barrierefreiheits-Schriftgrößen per `ViewThatFits` untereinander anordnen (Text über Knopf). Nutzen: Bei AX5 wird der Name nicht auf drei Buchstaben gekürzt. · S · Mac
1547. `ios/App/Views.swift:198` — Ein Toast, der während der Rückgängig-Leiste kommt, wird heute nicht gezeigt (if/else); Meldung nach Ende der Leiste nachreichen oder beide stapeln. Nutzen: Keine verlorenen Fehlermeldungen. · S · Mac
1548. ✅ `ios/App/Views.swift:200` — `.sensoryFeedback` beachtet den Vibrations-Schalter nicht (`Haptics.on`); `guard Haptics.on` ergänzen. Nutzen: Schalter „Vibration aus“ wirkt auch am Ende eines Deploys, wie in Haptics.swift versprochen. · S · Mac — erledigt: guard Haptics.on
1549. `ios/App/Views.swift:202` — Erfolgs-Haptik nicht bei jeder neutralen Meldung („Nichts zum Zurückrollen.“, „Deploy zurückgenommen.“, „Wird neu geladen“) auslösen, sondern nur bei „live“; dafür eine Meldungsart (`.info/.success/.error`) im Store führen. Nutzen: Haptik bedeutet wieder etwas. · M · Mac
1550. `ios/App/Views.swift:205` — Sheets, Bestätigungsdialoge und Popovers liegen über `.overlay` und damit über Sperr- und Aufnahmeabdeckung; Abdeckung als eigenes Fenster (`UIWindow` mit `windowLevel = .alert + 1`) einblenden. Nutzen: Bei Bildschirmaufnahme und im App-Umschalter sind auch offene Logs/Einstellungen verdeckt. · L · Mac
1551. `ios/App/Views.swift:207` — Ohne „Beim Öffnen sperren“ gibt es keinen Datenschutz-Schirm im App-Umschalter (Projektnamen im Schnappschuss); eigenen Schalter „Im App-Umschalter verbergen“ / „Hide in the app switcher“ anbieten, der nur die Abdeckung bei `phase != .active` zeigt. Nutzen: Privatsphäre ohne Face-ID-Pflicht. · M · Mac
1552. `ios/App/Views.swift:208` — Inhalt unter der Sperrabdeckung mit `.accessibilityHidden(true)` versehen; heute kann VoiceOver hinter der Abdeckung weiter Projektnamen vorlesen. Nutzen: Sperre auch für Bildschirmleser dicht. · S · Mac
1553. `ios/App/Views.swift:211` — Dasselbe für `CapturedCover`: Liste darunter für VoiceOver ausblenden; sonst landen gesprochene Namen im Ton der Aufnahme. Nutzen: Aufnahmeschutz vollständig. · S · Mac
1554. `ios/App/Views.swift:214` — Wechsel der Aufnahme auch für Fenster auf einem externen Bildschirm (Stage Manager) beachten, nicht nur `UIScreen.main`. Nutzen: Spiegelung auf Beamer wird erkannt. · M · Mac
1555. `ios/App/Views.swift:221` — Beim Sperren auch `asks.deploy`, `asks.deployAll`, `asks.rollback` und `store.logKey` leeren; heute bleiben Bestätigungsdialoge mit Namen über der Abdeckung stehen. Nutzen: Sperre räumt alles weg. · S · Mac
1556. `ios/App/Views.swift:221` — Beim Sperren auch die Navigation im Detail (gepushter Log/Verlauf) zurücksetzen oder bewusst behalten und das im Code dokumentieren; heute bleibt der Stapel, die Sheet-Logik schließt nur Sheets. Nutzen: Klare Erwartung nach dem Entsperren. · S · Mac
1557. `ios/App/Views.swift:227` — Namensvergleich für Links ohne Groß-/Kleinschreibung (`DeepLink.sameName`, reine Logik in Project.swift mit Test); „Shop-Web“ aus einer Raycast-Eingabe findet heute „shop-web“ nicht. Nutzen: Robustere Links. · S · Cloud
1558. `ios/App/Views.swift:227` — Gibt es zwei gleichnamige Projekte auf derselben Plattform (zwei Teams), nicht still das erste öffnen, sondern Toast „Mehrere Projekte heißen shop-web.“ / „Several projects are named shop-web.“ und die Suche damit füllen. Nutzen: Keine Verwechslung bei Teams. · S · Mac
1559. `ios/App/Views.swift:163` — `Tips.configure()` ohne Optionen zeigt die TipKit-Tipps (`SwipeTip`, `MenuTip`, `WidgetTip`) ohne Abstand; `Tips.configure([.displayFrequency(.daily)])` setzen. Nutzen: Kein Tipp-Gewitter beim ersten Start. · S · Mac
1560. `ios/App/Views.swift:105` — War die App zuletzt offline (`store.offline`), bei Rückkehr sofort neu laden, auch wenn die Liste jünger als 5 min ist. Nutzen: Nach dem Funkloch sofort aktuelle Zustände. · S · Mac
1561. `ios/App/Views.swift:198` — Toasts liegen im `safeAreaInset` der Wurzelansicht und damit unter offenen Sheets (Einstellungen, Letzte Deploys, Log); Meldungen während einer Sheet sind für Sehende unsichtbar. Toast zusätzlich in Sheets einblenden oder als Fenster-Overlay zeigen. Nutzen: Fehler beim Speichern/Laden in Sheets werden gesehen. · M · Mac
1562. `ios/App/Views.swift:85` — Nach dem Schließen einer Sheet (Einstellungen, Letzte Deploys, Verbinden) den VoiceOver-Fokus auf den auslösenden Toolbar-Knopf zurücksetzen (`@AccessibilityFocusState`). Nutzen: VoiceOver springt nicht an den Seitenanfang. · S · Mac
1563. `ios/App/Views.swift:156` — Ist das per Link gewählte Projekt in der Liste ausgeblendet (stumm/gefiltert), Filter für diesen Fall lösen oder Hinweis „shop-web ist ausgeblendet“ zeigen; heute ist es ausgewählt, aber in der Seitenleiste unsichtbar. Nutzen: Auswahl und Liste passen zusammen. · S · Mac
1564. `ios/App/Views.swift:49` — Statt `ProgressView` vor dem ersten Laden dieselben `SkeletonRows` wie in der Liste zeigen. Nutzen: Einheitlicher Ladezustand, weniger Sprung beim Erscheinen der Liste. · S · Mac
1565. `ios/App/Views.swift:76` — ⌘, öffnet die Einstellungen nicht, wenn schon eine andere Sheet (Letzte Deploys, Einrichtung) offen ist; vorher schließen oder Befehl deaktivieren. Nutzen: Kein wirkungsloser Tastendruck. · S · Mac
1566. `ios/App/Views.swift:64` — Bei eingeschalteter App-Sperre Menüpunkt „Jetzt sperren“ / „Lock now“ anbieten (setzt `store.locked`). Nutzen: Gerät kurz weitergeben, ohne die App zu schließen. · S · Mac
1567. `ios/App/Views.swift:175` — Auto-Auswahl auch beim Wechsel von kompakter auf reguläre Breite ausführen (`onChange(of: sizeClass)`), nicht nur einmal in `.task`; wer Split View von schmal auf breit zieht, sieht sonst ein leeres Detail. Nutzen: Gefülltes Detail nach Größenwechsel. · S · Mac
1568. `ios/App/Views.swift:198` — `store.message` ist global: in Stage Manager erscheint jeder Toast (und die Rückgängig-Leiste) in allen Fenstern gleichzeitig; Meldungen dem auslösenden Fenster zuordnen und nur dort zeigen. Nutzen: Klare Zuordnung bei mehreren Fenstern. · M · Mac
1569. `ios/App/Views.swift:112` — `store.confirmDeployKey` ist global: mit zwei offenen Fenstern öffnet ein Widget-/Mitteilungs-Link die Deploy-Frage in beiden Fenstern. Schlüssel beim ersten Fenster „verbrauchen“ (aktive Szene bevorzugen). Nutzen: Genau eine Frage, kein Doppel-Deploy-Risiko. · M · Mac
1570. `ios/App/Views.swift:110` — Ebenso `store.openKey`: jedes offene Fenster springt auf das Projekt aus der Mitteilung; nur das aktive Fenster wechseln lassen. Nutzen: Zweites Fenster behält seinen Inhalt. · S · Mac
1571. `ios/App/Views.swift:71` — Sind alle Projekte live, einen positiven Detailzustand zeigen („Alles live – nichts zu tun“ / „Everything is live – nothing to do“, mit Häkchen) statt „Wähle ein Projekt“. Nutzen: Ruhezustand auf dem iPad hat eine Aussage. · S · Mac
1572. `ios/App/Views.swift:197` — Rückgängig-Leiste oben mit `Divider()` abgrenzen; `.bar` hebt sich im Hellmodus kaum von weißen Listen ab. Nutzen: Leiste als eigenes Element erkennbar. · S · Mac
1573. `ios/App/Views.swift:93` — „The next question is the system's.“ / „Die nächste Frage kommt vom System.“ verständlicher: „Next, iOS asks for permission.“ / „Danach fragt iOS um Erlaubnis.“ Nutzen: Alltagssprache. · S · Cloud

### DeployCenterApp, AppDelegate, QuickActions, Background (ios/App/DeployCenterApp.swift)

1574. `ios/App/DeployCenterApp.swift:13` — `WindowGroup` mit `.handlesExternalEvents(preferring:allowing:)` versehen, damit Links und Mitteilungen auf dem iPad das vorhandene Fenster nutzen statt ein neues zu öffnen. Nutzen: Kein zweites, leeres Fenster bei Stage Manager. · S · Mac
1575. `ios/App/DeployCenterApp.swift:13` — Sinnvolle Mindestgröße für Stage Manager (`.defaultSize`, `.windowResizability(.contentMinSize)` bzw. `minWidth` im Root) setzen. Nutzen: Fenster wird nicht so schmal, dass Zeilen nur noch „…“ zeigen. · S · Mac
1576. `ios/App/DeployCenterApp.swift:14` — `LogFromNote` liegt außerhalb von `RootView` und damit außerhalb der Aufnahme-Abdeckung; in `RootView` unter die `overlay`-Logik ziehen oder im Modifier selbst `captured` prüfen. Nutzen: Build-Logs nicht in Bildschirmaufnahmen. · S · Mac
1577. `ios/App/DeployCenterApp.swift:16` — Eine per Handoff übergebene Deploy-Frage mit Herkunft kennzeichnen: Toast „Vom Mac übernommen“ / „Handed over from the Mac“ vor der Frage. Nutzen: Nutzer versteht, warum plötzlich eine Deploy-Frage erscheint. · S · Mac
1578. `ios/App/DeployCenterApp.swift:27` — Eigenes Menü `CommandMenu(L("Project", "Projekt"))` mit Deployen, Zurückrollen, Log, Domain öffnen, Anheften statt der Verteilung auf „Ablage“ und „Darstellung“. Nutzen: Auffindbare Befehle im ⌘-Halten-Overlay. · M · Mac
1579. `ios/App/DeployCenterApp.swift:27` — Hilfe-Menü (`CommandGroup(replacing: .help)`) mit „Tastaturkürzel“ und „Dokumentation“ füllen. Nutzen: iPad-Nutzer finden die Kürzelliste ohne Umweg über Einstellungen. · S · Mac
1580. `ios/App/DeployCenterApp.swift:60` — Im Vordergrund für eigene Deploy-Mitteilungen nur `.list` (kein Banner, kein Ton) zurückgeben, weil der Toast dasselbe sagt. Nutzen: Keine doppelte Meldung mit Ton, während man in der App ist. · S · Mac
1581. `ios/App/DeployCenterApp.swift:63` — Beim Tipp auf eine Mitteilung den passenden Eintrag im Mitteilungsverlauf als gelesen markieren (`NoteInbox.markRead` über die Kennung). Nutzen: Ungelesen-Zahl stimmt mit dem überein, was man schon gesehen hat. · S · Mac
1582. `ios/App/DeployCenterApp.swift:68` — „Log ansehen“ aus der Mitteilung, während die Einstellungs-Sheet offen ist, kann nicht erscheinen (zweite Sheet); Einstellungen vorher schließen. Nutzen: Aktion aus der Mitteilung wirkt immer. · S · Mac
1583. `ios/App/DeployCenterApp.swift:76` — Tipp auf eine Mitteilung ohne Projekt (Morgen-/Abendbericht, „Schlüssel abgelehnt“) öffnet heute nur die Liste; je nach Art den Mitteilungsverlauf, Rückblick bzw. die Schlüssel-Einstellungen öffnen. Nutzen: Mitteilung führt dahin, wo es weitergeht. · M · Mac
1584. `ios/App/DeployCenterApp.swift:97` — Wenn weniger als drei Projekte Aufmerksamkeit brauchen, freie Schnellaktions-Plätze mit „Letzte Deploys“ / „Recent deploys“ und „Suchen“ / „Search“ füllen. Nutzen: Langer Druck aufs App-Symbol ist nie fast leer. · S · Mac
1585. `ios/App/DeployCenterApp.swift:96` — Bei verborgenen Namen statt gar keiner Projekt-Schnellaktion eine namenlose „3 warten · 1 Fehler“ / „3 waiting · 1 failed“ zeigen, die die Liste gefiltert öffnet. Nutzen: Nutzen der Schnellaktion ohne Namen auf dem Home-Bildschirm. · S · Mac
1586. `ios/App/DeployCenterApp.swift:99` — Untertitel der Schnellaktion um die Plattform ergänzen („wartet · Vercel“), wenn zwei Projekte gleich heißen. Nutzen: Eindeutig bei Vercel und Render mit gleichem Namen. · S · Mac
1587. `ios/App/DeployCenterApp.swift:100` — Für laufende Builds eigenes Symbol (`hammer`) statt `clock`. Nutzen: Zustand auf einen Blick. · S · Mac
1588. `ios/App/DeployCenterApp.swift:102` — „Refresh“ / „Aktualisieren“ an die übrige App angleichen: „Reload“ / „Neu laden“ (Menü ⌘R, Kurzbefehle). Nutzen: Einheitliche Begriffe. · S · Cloud
1589. `ios/App/DeployCenterApp.swift:134` — Text zur ausgeschalteten Hintergrundaktualisierung um den Weg ergänzen: „Settings › General › Background App Refresh“ / „Einstellungen › Allgemein › Hintergrundaktualisierung“. Nutzen: Nutzer findet den Schalter. · S · Cloud
1590. `ios/App/DeployCenterApp.swift:136` — `error.localizedDescription` nicht roh zeigen, sondern mit Vorsatz „Background check could not be scheduled: “ / „Hintergrundprüfung ließ sich nicht planen: “. Nutzen: Systemtext bekommt Zusammenhang und Sprache. · S · Mac
1591. `ios/App/DeployCenterApp.swift:163` — Nach einem erfolgreichen Lauf (`keyRefused == false`) `refusedKey` zurücksetzen, damit eine erneute Ablehnung am selben Tag wieder gemeldet wird. Nutzen: Kein verschluckter zweiter Schlüsselfehler. · S · Mac
1592. `ios/App/DeployCenterApp.swift:179` — In der Mitteilung „Ein Schlüssel wurde abgelehnt“ den Anbieter nennen („Vercel hat den Schlüssel abgelehnt …“ / „Vercel refused the key …“); das nennt kein Projekt. Nutzen: Man weiß, welchen Schlüssel man erneuern muss. · S · Mac
1593. `ios/App/DeployCenterApp.swift:180` — Der Mitteilung „Schlüssel abgelehnt“ eine Aktion „Einstellungen öffnen“ / „Open Settings“ mitgeben, die `deploycenter://settings/keys` nutzt. Nutzen: Ein Tipp bis zur Lösung. · M · Mac
1594. `ios/App/DeployCenterApp.swift:72` — „Erneut deployen“ aus einer Mitteilung bei gesperrter App verlangt erst Entsperren und dann nochmals Face ID für den Deploy; ein erfolgreiches Entsperren in den letzten Sekunden für die Deploy-Frage nicht erneut fragen lassen bzw. beide Fragen in eine Reihenfolge mit Erklärtext bringen. Nutzen: Kein verwirrendes Doppel-Face-ID. · M · Mac
1595. `ios/App/DeployCenterApp.swift:109` — Schnellaktion „Neu laden“ bei offener App mit Toast „Wird neu geladen …“ / „Reloading …“ quittieren. Nutzen: Sichtbare Wirkung. · S · Mac
1596. `ios/App/DeployCenterApp.swift:97` — Stummgeschaltete bzw. ausgeblendete Projekte (`Snooze`) aus den Schnellaktionen herausnehmen; heute zählen sie über `group != .live` mit. Nutzen: Schnellaktionen zeigen, was wirklich Aufmerksamkeit braucht. · S · Mac
1597. `ios/App/DeployCenterApp.swift:60` — Ist die App gesperrt (`store.locked`), im Vordergrund keine Banner mit Projektnamen über der Sperrabdeckung zeigen (nur `.list`). Nutzen: Sperre bleibt dicht. · S · Mac

### Toast (ios/App/Overlays.swift)

1598. `ios/App/Overlays.swift:16` — Fehlersymbol mit `Color.errorText` statt `.red` füllen. Nutzen: 4,5:1-Kontrast auf hellem Material im Hellmodus. · S · Mac
1599. `ios/App/Overlays.swift:16` — Für Erfolgsmeldungen („ist live“) ein grünes Häkchen zeigen, nicht nur bei Fehlern ein Symbol. Nutzen: Art der Meldung ohne Lesen erkennbar, nicht nur über Farbe. · S · Mac
1600. `ios/App/Overlays.swift:18` — Tippbaren Toast mit sichtbarem `chevron.right` kennzeichnen. Nutzen: Heute ist nicht zu sehen, dass der Toast ins Projekt führt. · S · Mac
1601. `ios/App/Overlays.swift:18` — Beim Tipp auf einen Projekt-Toast offene Sheets schließen, sonst passiert hinter der Sheet nichts Sichtbares. Nutzen: Verlässlicher Sprung. · S · Mac
1602. `ios/App/Overlays.swift:20` — Hinweis „Opens the project“ konkret machen: „Opens shop-web“ / „Öffnet shop-web“ (Name aus `messageProject`). Nutzen: VoiceOver-Nutzer wissen, wohin es geht. · S · Mac
1603. `ios/App/Overlays.swift:22` — Kontextmenü „Kopieren“ / „Copy“ am Toast-Text, vor allem für Fehler. Nutzen: Fehlermeldung lässt sich in Ticket/Chat einfügen. · S · Mac
1604. `ios/App/Overlays.swift:22` — Fehler-Toasts mit passender Aktion versehen („Erneut versuchen“ / „Try again“ bei Ladefehlern, „Log“ bei fehlgeschlagenem Build). Nutzen: Ein Tipp statt Suchen. · M · Mac
1605. `ios/App/Overlays.swift:15` — Bei Barrierefreiheits-Schriftgrößen Text über die Knöpfe stellen (`AdaptiveLayout`/`ViewThatFits`); heute teilen sich Symbol, Text und 44-pt-Schließen eine Zeile. Nutzen: Lesbare Fehlermeldungen bei AX5. · S · Mac
1606. `ios/App/Overlays.swift:24` — Toast per Wischen nach unten schließbar machen. Nutzen: Gewohnte Geste, schneller als der kleine Kreis. · S · Mac
1607. `ios/App/Overlays.swift:24` — Esc auf der Hardware-Tastatur schließt den Toast (`.keyboardShortcut(.cancelAction)` am Schließen-Knopf, nur wenn keine Sheet offen ist). Nutzen: iPad-Bedienung ohne Touch. · S · Mac
1608. `ios/App/Overlays.swift:33` — Toast auf breiten Fenstern mit `.frame(maxWidth: 560)` begrenzen. Nutzen: Auf dem iPad im Querformat kein 1.200 pt breiter Balken. · S · Mac
1609. `ios/App/Overlays.swift:34` — Ein- und Ausblenden mit `.transition(.move(edge: .bottom).combined(with: .opacity))`, bei „Bewegung reduzieren“ nur `.opacity`. Nutzen: Toast springt nicht hart ins Bild. · S · Mac
1610. `ios/App/Overlays.swift:36` — Neuer Toast ersetzt heute einen noch stehenden Fehler-Toast; Fehler erst nach Schließen ersetzen oder Meldungen stapeln. Nutzen: Fehler gehen nicht unter einer Erfolgsmeldung verloren. · M · Mac
1611. `ios/App/Overlays.swift:37` — Fehler-Ansagen mit hoher Priorität posten (`AttributedString` mit `accessibilitySpeechAnnouncementPriority = .high`). Nutzen: VoiceOver unterbricht nicht mitten im Fehler. · S · Mac
1612. `ios/App/Overlays.swift:38` — Neben VoiceOver auch Sprachsteuerung und „Voller Tastaturzugriff“ beachten (länger stehen lassen). Nutzen: Mehr Zeit für Menschen, die langsamer zum Schließen kommen. · S · Mac
1613. `ios/App/Overlays.swift:41` — Anzeigedauer nach Textlänge statt fest 5 s: reine Funktion `ToastTiming.seconds(characters:slow:)` (5 s + 1 s je 20 Zeichen, höchstens 12 s; Schaltersteuerung 20 s) in LockGrace.swift mit Test in ios/Tests. Nutzen: Lange Meldungen sind lesbar. · S · Cloud
1614. `ios/App/Overlays.swift:41` — `ToastTiming.seconds` im Toast verwenden statt `5`/`20`. Nutzen: Wirksam machen der Logik oben. · S · Mac
1615. `ios/App/Overlays.swift:41` — Ablauf anhalten, solange der Finger oder Zeiger auf dem Toast liegt (`onHover`, `onLongPressGesture`). Nutzen: Kein Verschwinden mitten im Lesen. · S · Mac
1616. `ios/App/Overlays.swift:42` — Beim Ausblenden durch Zeitablauf auch `messageProject` leeren. Nutzen: Kein veralteter Projektbezug für die nächste Meldung. · S · Mac
1617. `ios/App/Overlays.swift:41` — Ablaufzeit nur zählen, solange die Szene aktiv ist; kommt eine Meldung im Hintergrund (Build fertig), ist sie heute bei Rückkehr schon weg. Nutzen: Ergebnis wird gesehen. · S · Mac
1618. `ios/App/Overlays.swift:18` — Ist das Projekt der Meldung schon ausgewählt, keinen Pfeil und keinen Hinweis „Öffnet das Projekt“ zeigen (der Tipp hätte keine Wirkung). Nutzen: Keine falsche Erwartung. · S · Mac
1619. `ios/App/Overlays.swift:33` — Bei „Kontrast erhöhen“ (`colorSchemeContrast == .increased`) deckenden Hintergrund mit Rahmen statt `.regularMaterial`. Nutzen: Text auf Material bleibt lesbar. · S · Mac
1620. `ios/App/Overlays.swift:19` — Projekt-Toast für Sprachsteuerung mit `accessibilityInputLabels([L("Open", "Öffnen")])` versehen; heute muss man den ganzen Meldungstext sprechen. Nutzen: „Tippe Öffnen“ reicht. · S · Mac
1621. `ios/App/Overlays.swift:38` — Bei laufendem VoiceOver bleiben auch Erfolgsmeldungen für immer stehen und verdecken die letzte Zeile; statt unbegrenzt eine lange Frist (z. B. 30 s) nutzen, Fehler weiter bis zum Schließen. Nutzen: Liste bleibt für VoiceOver-Nutzer frei. · S · Mac

### CapturedCover (ios/App/Overlays.swift)

1622. `ios/App/Overlays.swift:54` — Text „Hidden while the screen is recorded“ / „Verdeckt, solange der Bildschirm aufgenommen wird“ deckt Spiegelung nicht ab; ändern zu „Hidden while the screen is recorded or shared“ / „Verdeckt, solange der Bildschirm aufgenommen oder geteilt wird“. Nutzen: Passt auch zu AirPlay und Bildschirmfreigabe. · S · Cloud
1623. `ios/App/Overlays.swift:55` — Zweite Zeile mit Erklärung: „Project names stay out of the recording. Stop it to continue.“ / „Projektnamen bleiben aus der Aufnahme. Beende sie, um weiterzumachen.“ Nutzen: Nutzer versteht, warum die App leer ist. · S · Mac
1624. `ios/App/Overlays.swift:56` — Knopf „Für diese Aufnahme zeigen“ / „Show for this recording“ (fragt Face ID) für Vorführungen ohne Demo-Modus. Nutzen: Bewusstes Präsentieren echter Daten möglich, Schutz bleibt Standard. · M · Mac
1625. `ios/App/Overlays.swift:52` — Abdeckung als ein VoiceOver-Element (`.accessibilityElement(children: .combine)`) mit `.isModal`-Merkmal. Nutzen: Fokus bleibt auf der Abdeckung. · S · Mac
1626. `ios/App/Overlays.swift:53` — Je nach Grund anderes Symbol (`record.circle` bei Aufnahme, `rectangle.on.rectangle` bei Spiegelung). Nutzen: Sofort erkennbar, was die Abdeckung auslöst. · S · Mac
1627. `ios/App/Overlays.swift:51` — Toast und Rückgängig-Leiste über der Abdeckung weiter zeigen, aber ohne Projektnamen („Ein Deploy startet gleich – Abbrechen“). Nutzen: Rücknahme bleibt während einer Aufnahme möglich. · M · Mac
1628. `ios/App/Overlays.swift:56` — Knopf „Zur Demo wechseln“ / „Switch to the demo“ auf der Abdeckung für Vorführungen per AirPlay. Nutzen: App lässt sich vorführen, ohne echte Namen zu zeigen. · S · Mac

### LockCover (ios/App/Overlays.swift)

1629. `ios/App/Overlays.swift:68` — Unter „Deploy Center“ den Zustand nennen: „Locked“ / „Gesperrt“; das Schloss-Symbol ist für VoiceOver ausgeblendet, man hört heute nur den App-Namen. Nutzen: Zustand für alle verständlich. · S · Mac
1630. `ios/App/Overlays.swift:70` — Knopftext mit Verfahren: `L("Unlock with \(store.unlockName)", "Mit \(store.unlockName) entsperren")` („Mit Face ID entsperren“, „Mit dem Gerätecode entsperren“). Nutzen: Klar, was gleich passiert. · S · Cloud
1631. `ios/App/Overlays.swift:70` — Nach abgebrochenem oder fehlgeschlagenem Face ID einen Hinweis zeigen („Nicht entsperrt. Tippe, um es erneut zu versuchen.“ / „Not unlocked. Tap to try again.“). Nutzen: Kein stiller Rückfall auf den Sperrschirm. · S · Mac
1632. `ios/App/Overlays.swift:70` — `.keyboardShortcut(.defaultAction)` am Entsperren-Knopf. Nutzen: Return entsperrt auf dem iPad mit Tastatur. · S · Mac
1633. `ios/App/Overlays.swift:70` — `.controlSize(.large)` für den Entsperren-Knopf. Nutzen: Größeres Ziel, passend zum Vollbild-Schirm. · S · Mac
1634. `ios/App/Overlays.swift:70` — VoiceOver-Fokus beim Erscheinen auf den Entsperren-Knopf setzen (`@AccessibilityFocusState`). Nutzen: Ein Doppeltipp genügt. · S · Mac
1635. `ios/App/Overlays.swift:69` — Im nicht gesperrten Datenschutz-Zustand (App inaktiv) „Deploy Center“ ohne Knopf zeigen ist richtig; dort aber auch kein `.task { unlock() }` starten. Bedingung `store.locked` in `.task` prüfen. Nutzen: Kein unnötiger Aufruf beim App-Umschalter. · S · Mac
1636. `ios/App/Overlays.swift:74` — `.task` läuft bei jedem Erscheinen der Abdeckung; mit `.task(id: store.locked)` nur bei echtem Sperrwechsel Face ID fragen. Nutzen: Keine doppelte Face-ID-Frage nach Rückkehr (Zeile 218 fragt auch). · S · Mac
1637. `ios/App/Overlays.swift:72` — Bei gesperrter biometrischer Erkennung (zu viele Versuche) einen Satz zeigen: „Face ID is locked. Use the device code.“ / „Face ID ist gesperrt. Nutze den Gerätecode.“ Nutzen: Nutzer weiß, warum der Code kommt. · S · Mac
1638. `ios/App/Overlays.swift:66` — Unter dem Schloss die Kulanzzeit nennen, wenn eine gilt („Sperrt nach 5 Min. im Hintergrund“ / „Locks after 5 min in the background“). Nutzen: Verhalten der Sperre ist nachvollziehbar. · S · Mac

### Welcome (ios/App/Overlays.swift)

1639. `ios/App/Overlays.swift:86` — `ContentUnavailableView` in eine `ScrollView` legen; bei AX5 sind fünf Knöpfe plus drei Absätze sonst abgeschnitten und nicht erreichbar. Nutzen: Einrichtung mit großer Schrift möglich. · M · Mac
1640. `ios/App/Overlays.swift:89` — „Step 1 of 4: connect.“ / „Schritt 1 von 4: verbinden.“ ersetzen durch „Step 1 of 4: connect an account“ / „Schritt 1 von 4: Konto verbinden“. Nutzen: Klarer, was verbunden wird. · S · Cloud
1641. `ios/App/Overlays.swift:90` — Ersten Absatz um den optionalen GitHub-Token ergänzen: „A GitHub token (optional) adds pull requests and commits.“ / „Ein GitHub-Token (optional) bringt Pull Requests und Commits dazu.“ Nutzen: Nutzer kennt den Mehrwert vor dem Einrichten. · S · Cloud
1642. `ios/App/Overlays.swift:90` — „Connect to Deploy Center on your Mac“ ergänzen um „(it shows a code to scan)“ / „(er zeigt einen Code zum Scannen)“. Nutzen: Erwartung vor dem Tipp auf „Mit dem Mac verbinden“. · S · Cloud
1643. `ios/App/Overlays.swift:92` — Scope-Satz entjargonisieren: „When you create the Vercel token, pick the team whose projects you want to see.“ / „Wähle beim Anlegen des Vercel-Tokens das Team, dessen Projekte du sehen willst.“ Nutzen: Häufigster Fehler (Token im falschen Team) wird verständlich vermieden. · S · Cloud
1644. `ios/App/Overlays.swift:93` — „Workspaces“ im Deutschen erklären oder ersetzen: „Ein Render-API-Key sieht alle Arbeitsbereiche seines Kontos.“ Nutzen: Weniger Anglizismen. · S · Cloud
1645. `ios/App/Overlays.swift:91` — Langen Absatz in drei kurze Punkte mit Symbolen aufteilen (Mac, Vercel, Render). Nutzen: Schneller zu erfassen, VoiceOver liest getrennte Elemente. · S · Mac
1646. `ios/App/Overlays.swift:96` — Hauptknopf mit `.controlSize(.large)`. Nutzen: Klare Hauptaktion. · S · Mac
1647. `ios/App/Overlays.swift:97` — „Enter a token“ / „Token eingeben“ zu „Enter a token or key“ / „Token oder Key eingeben“ ändern; Render nennt ihn API-Key. Nutzen: Render-Nutzer fühlen sich angesprochen. · S · Cloud
1648. `ios/App/Overlays.swift:97` — Statt der ganzen Einstellungs-Sheet direkt den Schlüssel-Abschnitt öffnen und das erste Feld fokussieren. Nutzen: Ein Schritt weniger beim Einrichten. · M · Mac
1649. `ios/App/Overlays.swift:98` — Beide Anbieter-Links mit `arrow.up.right`-Symbol und VoiceOver-Hinweis „Opens in Safari“ / „Öffnet in Safari“ versehen. Nutzen: Klar, dass die App verlassen wird. · S · Mac
1650. `ios/App/Overlays.swift:98` — Die zwei Links in ein Menü „Create a key …“ / „Schlüssel anlegen …“ bündeln. Nutzen: Fünf gleichrangige Knöpfe werden drei, weniger Entscheidungsdruck. · S · Mac
1651. `ios/App/Overlays.swift:100` — Unter „Demo ausprobieren“ einen Satz: „Made-up projects; nothing is deployed. End it in Settings.“ / „Ausgedachte Projekte; nichts wird deployt. Beenden in den Einstellungen.“ Nutzen: Kein Zögern aus Angst vor echten Deploys. · S · Mac
1652. `ios/App/Overlays.swift:101` — Link „What does this app send?“ / „Was sendet diese App?“ zur Datenschutzseite der Doku. Nutzen: Vertrauen vor dem Eingeben eines Tokens. · S · Mac
1653. `ios/App/Overlays.swift:88` — Titel als Überschrift auszeichnen (`.accessibilityAddTraits(.isHeader)`), damit VoiceOver-Rotor „Überschriften“ ihn findet. Nutzen: Schnellere Orientierung. · S · Mac
1654. `ios/App/Overlays.swift:83` — Während die Mac-Schlüssel noch gelesen werden (der Kommentar beschreibt das kurze Aufblitzen), statt der Willkommensseite „Lese Schlüssel vom Mac …“ / „Reading keys from the Mac …“ mit Kreisel zeigen. Nutzen: Kein Aufblitzen der Einrichtungsseite bei verbundenen Nutzern. · S · Mac
1655. `ios/App/Overlays.swift:89` — „Schritt 1 von 4“ zusätzlich als `ProgressView(value: 1, total: 4)` zeigen. Nutzen: Fortschritt der Einrichtung sichtbar. · S · Mac
1656. `ios/App/Overlays.swift:90` — „Keys go only to Vercel, Render and GitHub.“ ergänzen um „and stay in the keychain“ / „und bleiben im Schlüsselbund“. Nutzen: Vertrauen beim ersten Eingeben. · S · Cloud

### DeployQuestions, Asks, DeployCommands (ios/App/Asks.swift)

1657. `ios/App/Asks.swift:24` — `store.message = nil` löscht beim Rollback-Suchen jeden stehenden Toast, auch einen Fehler eines anderen Projekts; nur eigene Meldungen leeren. Nutzen: Kein verlorener Fehler. · S · Mac
1658. `ios/App/Asks.swift:25` — Während `rollbackTarget` sucht, einen Toast „Suche den vorigen Deploy …“ / „Looking for the previous deploy …“ zeigen; aus Listen-Kontextmenü und VoiceOver-Aktion gibt es sonst keine Rückmeldung. Nutzen: Kein gefühlt toter Tipp. · S · Mac
1659. `ios/App/Asks.swift:25` — Ergebnis verwerfen, wenn inzwischen ein anderes Projekt gewählt oder die App gesperrt wurde; heute poppt die Rollback-Frage später unerwartet auf. Nutzen: Keine verspätete Frage im falschen Zusammenhang. · S · Mac
1660. `ios/App/Asks.swift:26` — „Nothing to roll back to.“ / „Nichts zum Zurückrollen.“ ersetzen durch „No earlier successful deploy found to roll back to.“ / „Kein früherer erfolgreicher Deploy zum Zurückrollen gefunden.“ Nutzen: Nennt den Grund. · S · Cloud
1661. `ios/App/Asks.swift:30` — `canDeploy` und `canRollBack` auch `store.locked` prüfen lassen. Nutzen: Kein Deploy-Einstieg über VoiceOver-Aktion oder Tastatur hinter der Sperre. · S · Mac
1662. `ios/App/Asks.swift:49` — Deploy-Befehle nicht in „Ablage“ (`after: .newItem`) einhängen, sondern in ein eigenes Menü „Deploy“. Nutzen: Logischer Ort im ⌘-Overlay. · S · Mac
1663. `ios/App/Asks.swift:50` — „Neu laden“ deaktivieren, solange `store.loading`, und Titel dann „Lädt …“ / „Loading …“. Nutzen: Kein doppeltes Laden per ⌘R. · S · Mac
1664. `ios/App/Asks.swift:52` — Menütitel kürzen: „Deploy …“ / „Deployen …“ (das Ziel ist klar) – lange Titel werden im Kürzel-Overlay abgeschnitten. Nutzen: Lesbares ⌘-Overlay. · S · Cloud
1665. `ios/App/Asks.swift:53` — Menüpunkt „Alle wartenden deployen …“ / „Deploy all waiting …“ (⌥⌘D, öffnet nur die Sammelfrage). Nutzen: Stapel-Deploy per Tastatur. · S · Mac
1666. `ios/App/Asks.swift:76` — Bestätigungsdialog auf dem iPad hat keine Quelle und erscheint als Popover am ganzen Fenster; für iPad `.alert` verwenden oder an den Knopf verankern. Nutzen: Frage erscheint dort, wo getippt wurde. · M · Mac
1667. `ios/App/Asks.swift:77` — Plattform im Titel nennen: `L("Deploy \(name) on \(provider)?", "\(name) auf \(provider) deployen?")`. Nutzen: Eindeutig bei gleichnamigen Vercel- und Render-Projekten. · S · Cloud
1668. `ios/App/Asks.swift:80` — Knopftext mit Bestätigungsart: `L("Deploy with \(store.unlockName)", "Mit \(store.unlockName) deployen")`. Nutzen: Klar, dass noch Face ID kommt und der Tipp allein nichts startet. · S · Cloud
1669. `ios/App/Asks.swift:80` — Bei „Trotzdem bauen“ ebenfalls die Bestätigungsart nennen. Nutzen: Einheitlich. · S · Cloud
1670. `ios/App/Asks.swift:84` — Text „A build costs build minutes and changes nothing.“ präzisieren: „A new build uses build minutes and changes nothing that is live.“ / „Ein neuer Build verbraucht Build-Minuten und ändert nichts am Live-Stand.“ Nutzen: Genauer. · S · Cloud
1671. `ios/App/Asks.swift:87` — `deploySummary` ist mit Risiko-, Zeit- und Fenster-Hinweisen oft länger als ein Bestätigungsdialog gut zeigt (wird gekürzt, bei AX5 scrollt nur das System-Sheet); bei mehr als drei Hinweisen eine eigene Bestätigungs-Sheet mit Liste zeigen. Nutzen: Alle Warnungen lesbar vor Face ID. · L · Mac
1672. `ios/App/Asks.swift:87` — Risiko-Zeilen im Dialogtext mit Präfix „Hinweis:“ statt Emoji beginnen, damit VoiceOver sie klar trennt. Nutzen: Bessere Vorlesbarkeit. · S · Mac
1673. `ios/App/Asks.swift:90` — Titel „Deploy 1 projects?“ bei einem Projekt: `plural(...)` verwenden. Nutzen: Korrekte Grammatik. · S · Mac
1674. `ios/App/Asks.swift:93` — „Deploy all“ / „Alle deployen“ durch Zahl ersetzen: „Deploy 3“ / „3 deployen“. Nutzen: Bestätigt, was gestartet wird. · S · Cloud
1675. ✅ `ios/App/Asks.swift:96` — Grammatikfehler beheben: „Eine dem Gerätecode-Frage für alle“ (ohne Face ID) bzw. „Face ID-Frage“ (falsche Kopplung). Neu: `L(". One confirmation with \(store.unlockName) for all.", ". Eine Bestätigung mit \(store.unlockName) für alle.")`. Nutzen: Korrektes Deutsch in jedem Fall. · S · Cloud — erledigt: „Eine Bestätigung mit … für alle“
1676. `ios/App/Asks.swift:96` — Bei mehr als fünf Namen („und 7 weitere“) eine Möglichkeit geben, die ganze Liste zu sehen (Sheet statt Dialog). Nutzen: Kein blindes Bestätigen. · M · Mac
1677. `ios/App/Asks.swift:98` — Nachtwarnung ergänzen: `DeployWarnings.window()` kennt nur Wochenende und Freitag; Spätabends/nachts (wie `DayLight.night`) in ListTools.swift aufnehmen, mit Test. Nutzen: Gleiche Warnungen wie die Ampel im Rückblick. · S · Cloud
1678. `ios/App/Asks.swift:98` — Grenze Freitag vereinheitlichen: `DeployWarnings.window` warnt ab 16 Uhr, `DayLight` ab 15 Uhr; eine gemeinsame Konstante in ListTools.swift mit Test. Nutzen: Keine widersprüchlichen Aussagen. · S · Cloud
1679. `ios/App/Asks.swift:98` — Projekte im Stapel, die schon aktuell sind (`upToDate`), herausrechnen: reine Funktion `DeployWarnings.upToDate(_:)` in ListTools.swift mit Test. Nutzen: Kein unnötiger Build im Sammel-Deploy. · S · Cloud
1680. `ios/App/Asks.swift:98` — Im Sammeldialog die aktuellen Projekte nennen und aus `all` vor `deployMany` entfernen („2 sind schon aktuell und werden übersprungen.“ / „2 are up to date and are skipped.“). Nutzen: Spart Build-Minuten. · S · Mac
1681. `ios/App/Asks.swift:100` — Plattform auch im Rollback-Titel nennen („shop-web auf Render zurückrollen?“). Nutzen: Eindeutig. · S · Cloud
1682. `ios/App/Asks.swift:103` — Knopftext `L("Roll back with \(store.unlockName)", "Mit \(store.unlockName) zurückrollen")`. Nutzen: Bestätigungsschritt sichtbar. · S · Cloud
1683. `ios/App/Asks.swift:103` — Auch Rollbacks durch das Rückgängig-Fenster (`waitOutUndo`) laufen lassen, wenn es eingeschaltet ist. Nutzen: Rollback ist mindestens so folgenreich wie ein Deploy. · M · Mac
1684. `ios/App/Asks.swift:106` — Für Render den Satz „Render builds this commit again; this takes a few minutes.“ / „Render baut diesen Commit neu; das dauert einige Minuten.“ anhängen. Nutzen: Erwartung stimmt (bei Render kein Sofort-Rollback). · S · Mac
1685. `ios/App/Asks.swift:111` — `describe(_:)` in eine von ios/test.sh kompilierte Datei (HistoryInsight.swift) verschieben und testen (SHA, Titel, Datum, nur ID). Nutzen: Rollback-Text abgesichert. · M · Cloud
1686. `ios/App/Asks.swift:112` — Ohne SHA nicht 24 Zeichen Deploy-ID zeigen, sondern „den Deploy vom 3. Dez., 14:05“ / „the deploy from Dec 3, 2:05 PM“. Nutzen: Menschlich lesbar. · S · Mac
1687. `ios/App/Asks.swift:113` — Deutsche Anführungszeichen: `L(" “\(m)”", " „\(m)“")` statt englischer im deutschen Text. Nutzen: Korrekte Typografie. · S · Cloud
1688. `ios/App/Asks.swift:114` — Neben dem Datum das Alter nennen („vor 3 Tagen“ / „3 days ago“), wie der Kommentar in Zeile 110 verspricht. Nutzen: Schneller einzuordnen. · S · Mac
1689. `ios/App/Asks.swift:20` — Zweite Rollback-Anfrage während einer laufenden Suche nicht still verwerfen, sondern Toast „Suche läuft schon …“ / „Already looking …“. Nutzen: Rückmeldung bei Doppeltipp. · S · Mac
1690. `ios/App/Asks.swift:96` — Im Sammeldialog Summe der Änderungen nennen („insgesamt 23 Commits aus 6 PRs“ / „23 commits from 6 PRs in all“). Nutzen: Umfang vor Face ID klar. · S · Mac
1691. `ios/App/Asks.swift:106` — Im Rollback-Dialog auch den aktuell live stehenden Stand nennen („Jetzt live: b2c3d4e „Suche ergänzt““ / „Live now: …“). Nutzen: Vorher/Nachher auf einen Blick. · S · Mac
1692. `ios/App/Asks.swift:106` — Bei Vercel ergänzen: „Vercel then stops promoting new production deploys automatically until you promote one again.“ / „Vercel stellt danach neue Produktions-Deploys nicht mehr automatisch live, bis du wieder einen freigibst.“ Nutzen: Kein Rätseln, warum der nächste Push nicht live geht. · S · Mac
1693. `ios/App/Asks.swift:85` — Bei „Nichts Neues“ für Render zusätzlich „Ohne Build-Cache bauen“ / „Build without cache“ anbieten (Render-API `clearCache`), weiter nur mit Face ID. Nutzen: Typischer Grund für einen Neu-Build wird abgedeckt. · M · Mac
1694. `ios/App/Asks.swift:78` — Keine zweite Frage öffnen, solange eine andere offen ist (⌘D während des Rollback-Dialogs); `asks.deploy` nur setzen, wenn `rollback == nil && deployAll == nil`. Nutzen: Keine überlagerten Bestätigungen. · S · Mac
1695. `ios/App/Asks.swift:93` — Nach „Alle deployen“ die Haptik nur einmal für den Stapel spielen; heute ruft jeder parallele `deploy` `Haptics.play(.deploy)` auf und es vibriert N-mal. Nutzen: Ein klares Signal. · S · Mac

### LogFromNote (ios/App/LogFromNote.swift)

1696. `ios/App/LogFromNote.swift:10` — Steht das Projekt aus der Mitteilung nicht (mehr) in der Liste, bleibt `logKey` hängen und nichts erscheint; dann `logKey` leeren und Toast „Log nicht verfügbar: Projekt nicht gefunden.“ / „Log not available: project not found.“ Nutzen: Rückmeldung statt nichts. · S · Mac
1697. `ios/App/LogFromNote.swift:10` — Bei Kaltstart wartet die Sheet auf die geladene Liste; in der Zwischenzeit „Lade Log …“ zeigen bzw. mit der zwischengespeicherten Liste öffnen. Nutzen: Schneller Weg vom Fehler zum Log. · S · Mac
1698. `ios/App/LogFromNote.swift:12` — Sheet auf dem iPad mit `.presentationSizing(.page)` öffnen, auf dem iPhone `.presentationDetents([.large])`. Nutzen: Lange Logzeilen haben Platz. · S · Mac
1699. `ios/App/LogFromNote.swift:13` — Toolbar-Knopf „Projekt öffnen“ / „Open project“ ergänzen, der die Sheet schließt und das Projekt auswählt. Nutzen: Vom Log direkt zu Rollback oder Neu-Deploy. · S · Mac
1700. `ios/App/LogFromNote.swift:13` — Projektnamen als Navigationstitel bzw. Untertitel der Sheet setzen. Nutzen: Bei mehreren Fehlern klar, welcher Log offen ist. · S · Mac
1701. `ios/App/LogFromNote.swift:14` — „Fertig“ für Schließen ohne Änderung → „Schließen“ / „Close“ (Apple-Muster für reine Ansichten). Nutzen: Kein „gespeichert?“-Gefühl. · S · Cloud
1702. `ios/App/LogFromNote.swift:10` — Sheet nicht bei laufender Bildschirmaufnahme öffnen (Log enthält Commit-Texte, Domains) oder mit Abdeckung versehen. Nutzen: Aufnahmeschutz gilt auch hier. · S · Mac
1703. `ios/App/LogFromNote.swift:10` — Ist bereits eine andere Sheet offen, diese zuerst schließen; SwiftUI kann sonst keine zweite zeigen und die Mitteilungsaktion verpufft. Nutzen: „Log ansehen“ wirkt immer. · S · Mac
1704. `ios/App/LogFromNote.swift:12` — Für die Log-Sheet eine `userActivity` setzen, damit sie nach Neustart durch das System wiederhergestellt wird. Nutzen: Zustandswiederherstellung. · M · Mac
1705. `ios/App/LogFromNote.swift:13` — Kenntlich machen, welcher Versuch gezeigt wird („Neuester Versuch, 14:05“ / „Newest attempt, 2:05 PM“); läuft inzwischen ein neuer Build, ist das nicht mehr der Fehler aus der Mitteilung. Nutzen: Kein Verwechseln von Fehler- und aktuellem Log. · S · Mac
1706. `ios/App/LogFromNote.swift:10` — Mit zwei Stage-Manager-Fenstern öffnet `store.logKey` die Log-Sheet in beiden; nur im aktiven Fenster zeigen. Nutzen: Kein doppelter Log. · S · Mac

### InsightsView (ios/App/InsightsView.swift)

1707. `ios/App/InsightsView.swift:10` — `records` liest bei jedem `body` alle Verläufe von der Platte; einmal in `@State` beim Erscheinen laden (Zeilen 10, 37, 67, 70, 79 lesen dieselben Daten fünfmal). Nutzen: Flüssiges Blättern im Kalender bei 100 Projekten. · M · Mac
1708. `ios/App/InsightsView.swift:13` — Tipp ist falsch: Wischen bietet nur Anheften und Deployen, nicht Stummschalten oder Ausblenden. Neu: „Swipe a row to pin it or to deploy.“ / „Wische eine Zeile, um sie anzuheften oder zu deployen.“ Nutzen: Kein Tipp, der nicht funktioniert. · S · Cloud
1709. `ios/App/InsightsView.swift:15` — Siri-Satz an die echte Phrase anpassen: „Ask Siri “Failed deploys in Deploy Center”“ / „Frag Siri „Failed deploys in Deploy Center““ (die Phrasen sind englisch registriert). Nutzen: Tipp funktioniert beim Ausprobieren. · S · Cloud
1710. `ios/App/InsightsView.swift:17` — „needs Face ID“ gilt nicht für Touch-ID-Geräte und iPads ohne Biometrie: „A deploy always needs your confirmation (Face ID, Touch ID or code).“ / „Ein Deploy braucht immer deine Bestätigung (Face ID, Touch ID oder Code).“ Nutzen: Stimmt auf jedem Gerät. · S · Cloud
1711. `ios/App/InsightsView.swift:17` — Zweiter Teil „a tap on a note starts nothing“ widerspricht der Mitteilungsaktion „Erneut mit Face ID deployen“; ändern zu „a tap on a note alone starts nothing“ / „ein Tipp auf eine Mitteilung allein startet nichts“. Nutzen: Kein Widerspruch. · S · Cloud
1712. `ios/App/InsightsView.swift:18` — „to read the hosts again“ / „um die Hosts neu zu lesen“ ist Jargon: „Pull down on the list to reload, or press ⌘R.“ / „Zieh die Liste nach unten zum Neuladen, oder drück ⌘R.“ Nutzen: Verständlich, zeigt das Kürzel. · S · Cloud
1713. `ios/App/InsightsView.swift:19` — Weitere echte Tipps: Suchsyntax („Type is:failed in the search.“ / „Tippe is:failed in die Suche.“), „Projekte auswählen …“ für Sammel-Deploy, Kurzbefehle auf dem iPad. Nutzen: Bestehende Funktionen werden entdeckt. · S · Cloud
1714. `ios/App/InsightsView.swift:12` — Tipps als `L(...)`-Aufrufe schreiben statt als Tupel, damit `scripts/check-strings.py` sie prüft. Nutzen: Übersetzungslücken fallen auf. · S · Cloud
1715. `ios/App/InsightsView.swift:22` — Leeren Zustand zeigen, wenn noch kein Verlauf gelesen wurde (`records.isEmpty`): „Open a project's history to fill this page.“ / „Öffne den Verlauf eines Projekts, um diese Seite zu füllen.“ statt Nullen und leerem Kalender. Nutzen: Kein „0 Deploys, Serie 0 Tage“ beim ersten Besuch. · S · Mac
1716. `ios/App/InsightsView.swift:28` — `.refreshable` ergänzen, das die Liste und die Verläufe der sichtbaren Projekte neu liest. Nutzen: Ampel auf aktuellem Stand ohne Seitenwechsel. · S · Mac
1717. `ios/App/InsightsView.swift:28` — Stand („Stand 14:05“ / „As of 2:05 PM“ aus `store.loadedAt`) als Fußzeile der Ampel zeigen, offline mit Warnfarbe. Nutzen: Man sieht, wie alt die Aussage ist. · S · Mac
1718. `ios/App/InsightsView.swift:29` — Ampel-Abschnitt als ein VoiceOver-Element mit Urteil und Gründen kombinieren. Nutzen: Ein Wisch liefert die ganze Antwort. · S · Mac
1719. `ios/App/InsightsView.swift:31` — „With care.“ / „Mit Vorsicht.“ beantwortet die Frage nicht: „Yes, but with care.“ / „Ja, aber mit Vorsicht.“ Nutzen: Klare Antwort auf die Überschriftsfrage. · S · Cloud
1720. `ios/App/InsightsView.swift:33` — Farbe nicht als einziges Signal: Ampel bekommt zusätzlich ein Wort-Abzeichen „Grün/Gelb/Rot“ oder die Symbole bleiben unterschiedlich (sind sie) – Kontrast der `.yellow`-Variante im Hellmodus mit `warningText` prüfen. Nutzen: Lesbar bei Farbsehschwäche. · S · Mac
1721. `ios/App/InsightsView.swift:34` — Gründe tippbar machen: „2 fehlgeschlagen“ öffnet die Liste mit Filter Fehler, „1 läuft“ mit Filter Läuft. Nutzen: Vom Urteil direkt zur Ursache. · M · Mac
1722. `ios/App/InsightsView.swift:38` — Zustandsnote mit Info-Knopf versehen, der erklärt, wie sie entsteht (Fehlerquote, Dauer, Alter). Nutzen: Note ist nachvollziehbar. · S · Mac
1723. `ios/App/InsightsView.swift:38` — VoiceOver liest „(84/100)“ als „84 Schrägstrich 100“; `accessibilityLabel` „Zustandsnote B, 84 von 100“ / „Health grade B, 84 of 100“. Nutzen: Natürliche Ansage. · S · Mac
1724. `ios/App/InsightsView.swift:38` — Projekt mit der schlechtesten Note nennen und verlinken („am schwächsten: shop-web, D“). Nutzen: Durchschnitt allein sagt nicht, wo man ansetzen soll. · M · Mac
1725. `ios/App/InsightsView.swift:41` — Monatsname als Abschnittskopf wird in Großbuchstaben gesetzt; Kopf mit `.textCase(nil)` zeigen. Nutzen: „Dezember 2026“ statt „DEZEMBER 2026“, besser lesbar. · S · Mac
1726. `ios/App/InsightsView.swift:43` — Monat per Wischgeste links/rechts im Kalender wechseln. Nutzen: Gewohnte Kalenderbedienung. · S · Mac
1727. `ios/App/InsightsView.swift:43` — Monatsnavigation als ein `accessibilityAdjustableAction`-Element (nach oben/unten wischen) anbieten. Nutzen: VoiceOver blättert ohne Knopfsuche. · S · Mac
1728. `ios/App/InsightsView.swift:43` — Pfeiltasten ← / → auf der Hardware-Tastatur wechseln den Monat. Nutzen: iPad-Bedienung. · S · Mac
1729. `ios/App/InsightsView.swift:46` — Knopf „Heute“ / „Today“ zwischen den Pfeilen, sobald nicht der aktuelle Monat gezeigt wird. Nutzen: Schnell zurück. · S · Mac
1730. `ios/App/InsightsView.swift:46` — Monatszahl um Fehler ergänzen: „12 deploys, 2 failed“ / „12 Deploys, 2 fehlgeschlagen“ (Summe `failed` als Eigenschaft in `DeployCalendar.Month`, Logik mit Test). Nutzen: Monatsbilanz auf einen Blick. · S · Cloud
1731. `ios/App/InsightsView.swift:48` — „Nächster Monat“ deaktivieren, wenn der gezeigte Monat der aktuelle ist. Nutzen: Kein Blättern in leere Zukunft. · S · Mac
1732. `ios/App/InsightsView.swift:43` — „Voriger Monat“ deaktivieren, wenn vor diesem Monat keine Verläufe mehr liegen (älteste `finishedAt`). Nutzen: Kein Blättern ins Leere. · S · Mac
1733. `ios/App/InsightsView.swift:54` — Wochentagszeile (Mo Di Mi …, nach `firstWeekday` und `appLocale`) über dem Raster ergänzen; heute fehlt sie, die Tage sind kaum zuzuordnen. Nutzen: Kalender lesbar. · M · Mac
1734. `ios/App/InsightsView.swift:57` — Heutigen Tag hervorheben (Rahmen oder fette Zahl). Nutzen: Orientierung im Monat. · S · Mac
1735. `ios/App/InsightsView.swift:58` — Nicht nur Rot/Grün: Tage mit Fehlern zusätzlich mit Punkt oder Ausrufezeichen kennzeichnen. Nutzen: Lesbar bei Rot-Grün-Schwäche. · S · Mac
1736. `ios/App/InsightsView.swift:58` — Farben aus `Color.errorText`/`successText` mit Deckkraft statt `.red/.green` ableiten und Zahl-Kontrast im Dunkelmodus prüfen. Nutzen: Einheitliche, geprüfte Kontraste. · S · Mac
1737. `ios/App/InsightsView.swift:58` — Tage mit beidem (Erfolg und Fehler) teilen sich heute „rot“; geteilten Hintergrund oder Zahl-Abzeichen zeigen. Nutzen: Erholter Tag ist erkennbar. · S · Mac
1738. `ios/App/InsightsView.swift:56` — Tipp auf einen Tag zeigt die Deploys dieses Tages (Projekt, Zeit, Ergebnis) in einem Popover/Sheet. Nutzen: Kalender wird nutzbar statt nur dekorativ. · L · Mac
1739. `ios/App/InsightsView.swift:59` — VoiceOver: Tage ohne Deploy nicht als „Tag 5: 0 live, 0 fehlgeschlagen“ ansagen, sondern „5. Dezember, keine Deploys“; Datum statt „Tag 5“. Nutzen: Kürzer, mit echtem Datum. · S · Mac
1740. `ios/App/InsightsView.swift:54` — Raster für VoiceOver mit einer Zusammenfassung voranstellen („Dezember: 12 Deploys an 7 Tagen, 2 Fehler“) und Einzeltage über Rotor erreichbar machen. Nutzen: Kein 31-maliges Wischen. · M · Mac
1741. `ios/App/InsightsView.swift:54` — Bei Barrierefreiheits-Schriftgrößen statt 7 Spalten eine Liste der Tage mit Deploys zeigen. Nutzen: Bei AX5 passen zweistellige Zahlen nicht in 7 Spalten eines iPhones. · M · Mac
1742. `ios/App/InsightsView.swift:57` — Zellhöhe `30` an Dynamic Type koppeln (`@ScaledMetric`). Nutzen: Zahlen werden bei großer Schrift nicht abgeschnitten. · S · Mac
1743. `ios/App/InsightsView.swift:64` — „Deploys: 5, failed: 2“ zählt in `deploys` nur erfolgreiche; Text zu „Live: 5, failed: 2“ / „Live: 5, fehlgeschlagen: 2“ ändern. Nutzen: Keine falsche Summe. · S · Cloud
1744. `ios/App/InsightsView.swift:64` — Fehlerquote (`review.failureRate`, gibt es schon) als Prozent mit anzeigen. Nutzen: Kennzahl ohne Kopfrechnen. · S · Mac
1745. `ios/App/InsightsView.swift:65` — „1 days“ / „1 Tage“ bei einem Tag: Plural über `plural(...)`. Nutzen: Korrekte Grammatik. · S · Mac
1746. `ios/App/InsightsView.swift:65` — Die Serie zählt aufeinanderfolgende Kalendertage mit Deploys; Text präzisieren: „Longest run of deploy days without a failure: …“ / „Längste Folge von Deploy-Tagen ohne Fehler: …“. Nutzen: Missverständnis „Tage seit letztem Fehler“ vermeiden. · S · Cloud
1747. `ios/App/InsightsView.swift:66` — `cal.weekdaySymbols` folgt der Systemsprache, nicht `appLocale`; bei App-Sprache Deutsch auf englischem System steht „Tuesday“. Wochentag mit `appLocale` formatieren. Nutzen: Einheitliche Sprache. · S · Mac
1748. `ios/App/InsightsView.swift:66` — „Meiste Deploys am:“ und „Meiste Deploys:“ (Zeile 73) sind fast gleich; umbenennen in „Häufigster Wochentag:“ / „Busiest weekday:“ und „Stärkster Tag:“ / „Busiest day:“. Nutzen: Zwei Zahlen klar unterscheidbar. · S · Cloud
1749. `ios/App/InsightsView.swift:68` — „A failure usually lasts 3 h“ ergänzen um „until the next good deploy“ / „bis zum nächsten guten Deploy“. Nutzen: Klar, was gemessen wird. · S · Cloud
1750. `ios/App/InsightsView.swift:71` — Englisch „12 % failed“ mit Leerzeichen vor % ist deutsche Schreibweise; englisch „12% failed“. Nutzen: Korrekte Typografie je Sprache. · S · Cloud
1751. `ios/App/InsightsView.swift:71` — Zur Quote die Grundmenge nennen („3 von 25“ / „3 of 25“), sonst wirken 100 % bei einem Deploy dramatisch. Nutzen: Einordnung kleiner Zahlen. · S · Mac
1752. `ios/App/InsightsView.swift:70` — Abschnitt Anbieter-Quote erst ab zwei Anbietern zeigen; bei nur Vercel steht dieselbe Zahl wie oben. Nutzen: Weniger Wiederholung. · S · Mac
1753. `ios/App/InsightsView.swift:73` — „Busiest day“ mit Anzahl („3. März, 9 Deploys“). Nutzen: Zahl macht den Rekord greifbar. · S · Mac
1754. `ios/App/InsightsView.swift:74` — Jahr wählbar machen (Picker mit Jahren, für die Verläufe vorliegen); heute zeigt der Abschnitt immer das laufende Jahr, Anfang Januar also fast nichts. Nutzen: Jahresrückblick auch nach Neujahr. · M · Mac
1755. `ios/App/InsightsView.swift:76` — Fußtext sagt „dieses iPhone“ auch auf dem iPad: „this device“ / „dieses Gerät“. Nutzen: Stimmt auf jedem Gerät. · S · Cloud
1756. `ios/App/InsightsView.swift:79` — `ShareLink` mit `SharePreview(L("Deploy review 2026", "Deploy-Rückblick 2026"))` versehen. Nutzen: Ordentliche Vorschau im Teilen-Blatt statt rohem Text. · S · Mac
1757. `ios/App/InsightsView.swift:79` — Teilen-Knopf ausblenden, solange `review.deploys + review.failures == 0`. Nutzen: Kein Teilen eines leeren Rückblicks. · S · Mac
1758. `ios/App/InsightsView.swift:79` — Rückblick zusätzlich als Bild (Karte wie `StatusCard`, nur Zahlen) teilbar machen. Nutzen: Ansprechender für Team-Chat. · M · Mac
1759. `ios/App/InsightsView.swift:84` — Stand der Übergabe nur mit Uhrzeit ist am Folgetag mehrdeutig; Datum ergänzen, wenn `loadedAt` nicht heute ist. Nutzen: Eindeutige Übergabe. · S · Mac
1760. `ios/App/InsightsView.swift:84` — Ist die Liste älter als eine Stunde, vor dem Teilen „Liste ist 3 Std. alt – erst neu laden?“ / „The list is 3 h old – reload first?“ fragen. Nutzen: Keine veraltete Übergabe. · S · Mac
1761. `ios/App/InsightsView.swift:85` — Vorschau des Übergabe-Texts im Abschnitt zeigen (eingeklappt), bevor man teilt. Nutzen: Man sieht, was rausgeht. · S · Mac
1762. `ios/App/InsightsView.swift:85` — Hinweis unter dem Teilen-Knopf, ob Projektnamen enthalten sind („Enthält Projektnamen“ / „Contains project names“) bzw. bei Namensmaske verborgen. Nutzen: Bewusstes Teilen. · S · Mac
1763. `ios/App/InsightsView.swift:85` — „Läuft“ (HandoverNote), „im Bau“ (Ampel, Zeile 106) und „Baut“ (Filter) vereinheitlichen auf „Läuft“ / „Building“. Nutzen: Ein Begriff für einen Zustand. · S · Cloud
1764. `ios/App/InsightsView.swift:91` — Knopf „Nächster Tipp“ / „Next tip“ im Tipp-Abschnitt. Nutzen: Mehr als ein Tipp pro Tag entdeckbar. · S · Mac
1765. `ios/App/InsightsView.swift:91` — Tipp-Abschnitt mit TipKit-Optik (Glühbirne, Schließen) oder ausblendbar machen. Nutzen: Wer alles kennt, sieht ihn nicht täglich. · S · Mac
1766. `ios/App/InsightsView.swift:95` — „Was ist neu“ ist fest verdrahteter Text und veraltet mit jeder Version; Liste je Version als Daten in InsightsLogic.swift (`WhatsNew.items(for:)`) mit Test. Nutzen: Pflege an einer Stelle, nur Neues zeigen. · M · Cloud
1767. `ios/App/InsightsView.swift:95` — „Was ist neu“ oben statt unten zeigen, solange `WhatsNew.unseen` wahr ist; heute wird `unseen` nirgends benutzt. Nutzen: Neuigkeiten werden gesehen. · S · Mac
1768. `ios/App/InsightsView.swift:100` — `markSeen` erst setzen, wenn der Abschnitt sichtbar wurde (`onAppear` am Abschnitt), nicht beim Öffnen der Seite. Nutzen: Nicht gesehen ≠ gesehen. · S · Mac
1769. `ios/App/InsightsView.swift:99` — Titel „Insights“ / „Rückblick“ passt im Deutschen nicht zur Ampel „heute“; besser „Einblicke“ (auch der Link in SettingsView:244). Nutzen: Titel beschreibt die Seite. · S · Cloud
1770. `ios/App/InsightsView.swift:28` — Auf dem iPad in regulärer Breite Ampel, Kalender und Jahreszahlen nebeneinander (`Grid`/zwei Spalten) statt einer langen Liste. Nutzen: Platz genutzt, weniger Scrollen. · M · Mac
1771. `ios/App/InsightsView.swift:106` — „\(n) building“ / „\(n) im Bau“ → mit Plural „1 build running“ / „1 Build läuft“, „2 builds running“ / „2 Builds laufen“. Nutzen: Natürliche Sprache. · S · Mac
1772. `ios/App/InsightsView.swift:105` — „\(n) failed“ / „\(n) fehlgeschlagen“ um das Subjekt ergänzen: „2 Projekte fehlgeschlagen“ / „2 projects failed“ (mit Plural). Nutzen: Ohne Kontext verständlich. · S · Mac
1773. `ios/App/InsightsView.swift:109` — „nobody is around to fix things“ ist eine Unterstellung; „Late hours: fewer people around to fix things.“ / „Spät: weniger Leute da, die etwas beheben könnten.“ Nutzen: Sachlicher Ton. · S · Cloud
1774. `ios/App/InsightsView.swift:108` — „Weekend.“ / „Wochenende.“ um die Folge ergänzen: „Weekend: help may be slow.“ / „Wochenende: Hilfe kommt vielleicht spät.“ Nutzen: Grund statt Stichwort. · S · Cloud
1775. `ios/App/InsightsView.swift:89` — Fußzeile für die Übergabe: „A short text for whoever takes over: what failed, waits and runs.“ / „Ein kurzer Text für die Übernahme: was fehlschlug, wartet und läuft.“ Nutzen: Zweck der Funktion klar. · S · Mac
1776. `ios/App/InsightsView.swift:24` — Ampel um den Grund „große Warteschlange mit Migration“ erweitern (`DayLight.Reason.bigQueue` aus `DeployWarnings.migrationInBigQueue`), reine Logik mit Test. Nutzen: Ampel warnt vor riskantem Stand, nicht nur vor Uhrzeit. · S · Cloud
1777. `ios/App/InsightsView.swift:86` — Übergabe nennt nur die Ursache des ersten fehlgeschlagenen Projekts; `HandoverNote.text` um eine Ursache je Projekt erweitern (Logik mit Test). Nutzen: Vollständige Übergabe bei mehreren Fehlern. · S · Cloud
1778. `ios/App/InsightsView.swift:38` — Note „E“ gibt es im englischen Schema nicht; `HealthGrade.letter` je Sprache (A–D, F im Englischen) oder Notenskala erklären, mit Test. Nutzen: Kein Rätseln über „E“. · S · Cloud
1779. `ios/App/InsightsView.swift:74` — Kopf „This year“ / „Dieses Jahr“ mit Jahreszahl zeigen („2026“). Nutzen: Eindeutig beim Teilen von Screenshots und um Neujahr. · S · Mac
1780. `ios/App/InsightsView.swift:58` — Bei „Kontrast erhöhen“ die Kalenderfüllung kräftiger (Deckkraft 0,6 statt 0,35). Nutzen: Fehler-Tage auch mit Kontrasteinstellung sichtbar. · S · Mac
1781. `ios/App/InsightsView.swift:67` — Unter „Dieses Jahr“ stehen Fehlerdauer und Anbieter-Quote über alle Verläufe, nicht nur dieses Jahr; Datensätze vorher aufs Jahr filtern (reine Funktion `Review.inYear(_:year:)` in InsightsLogic.swift mit Test). Nutzen: Zahlen passen zur Überschrift. · S · Cloud
1782. `ios/App/InsightsView.swift:67` — Gab es dieses Jahr keinen Fehler, eine positive Zeile zeigen („Kein Fehler dieses Jahr“ / „No failure this year“) statt die Zeile wegzulassen. Nutzen: Gute Nachricht wird gesagt. · S · Mac
1783. `ios/App/InsightsView.swift:14` — Widget-Tipp aktualisieren: Das Widget kann inzwischen auch nur wartende Projekte zeigen und nach Namen filtern: „The widget can show only failed or waiting projects, one platform, or names you choose.“ / „Das Widget kann nur fehlgeschlagene oder wartende Projekte, eine Plattform oder bestimmte Namen zeigen.“ Nutzen: Tipp nennt alle Möglichkeiten. · S · Cloud
1784. `ios/App/InsightsView.swift:16` — Ruhezeiten-Tipp um den Ort ergänzen: „(Settings › Notifications)“ / „(Einstellungen › Mitteilungen)“. Nutzen: Tipp ist umsetzbar. · S · Cloud
1785. `ios/App/InsightsView.swift:75` — „hosts keep only the latest deploys“ / „die Hosts behalten …“ → „providers“ / „die Anbieter behalten …“, wie sonst in der App. Nutzen: Einheitlicher Begriff. · S · Cloud
1786. `ios/App/InsightsView.swift:80` — „Share the review“ / „Rückblick teilen“ eindeutiger: „Share this year's review“ / „Jahresrückblick teilen“ (über dem Knopf steht der Monatskalender). Nutzen: Klar, was geteilt wird. · S · Cloud
1787. `ios/App/InsightsView.swift:65` — Zeile „Längste Serie“ ausblenden, solange sie 0 ist. Nutzen: Kein entmutigendes „0 Tage“. · S · Mac

### NoteInboxView (ios/App/NoteInboxView.swift)

1788. `ios/App/NoteInboxView.swift:12` — Segment-Auswahl aus der ersten Listenzeile in die Toolbar (`.principal`) oder einen Abschnittskopf verschieben; heute scrollt sie weg. Nutzen: Filter immer erreichbar. · S · Mac
1789. `ios/App/NoteInboxView.swift:13` — Auswahl um „Ungelesen“ / „Unread“ und „Live“ ergänzen; reine Filterlogik (`NoteInbox.filtered(kind:unreadOnly:)`) in NoteExtras.swift mit Test. Nutzen: Schnell zu Neuem. · S · Cloud
1790. `ios/App/NoteInboxView.swift:13` — Segment-Titel mit Zählern („Fehler (3)“ / „Failures (3)“). Nutzen: Menge vor dem Umschalten sichtbar. · S · Mac
1791. `ios/App/NoteInboxView.swift:16` — Bei Barrierefreiheits-Schriftgrößen statt `.segmented` ein `.menu`-Picker. Nutzen: Segmente werden bei AX5 nicht abgeschnitten. · S · Mac
1792. `ios/App/NoteInboxView.swift:18` — Leeren Zustand als `ContentUnavailableView` mit Symbol und Erklärung: „Notes this device showed stay here for 30 days.“ / „Mitteilungen, die dieses Gerät gezeigt hat, bleiben hier 30 Tage.“ Nutzen: Erklärt die Seite beim ersten Besuch. · S · Mac
1793. `ios/App/NoteInboxView.swift:18` — Bei Filter „Fehler“ eigener Text „No failures reported.“ / „Keine Fehler gemeldet.“ statt „Noch nichts gemeldet“. Nutzen: Stimmt mit dem Filter überein. · S · Mac
1794. `ios/App/NoteInboxView.swift:18` — Text „Nothing reported yet.“ / „Noch nichts gemeldet.“ ergänzen um „Notes are kept for 30 days.“ / „Mitteilungen bleiben 30 Tage.“ Nutzen: Klare Erwartung. · S · Cloud
1795. `ios/App/NoteInboxView.swift:20` — Tagesköpfe „Heute“ / „Gestern“ statt Wochentag und Datum für die letzten zwei Tage. Nutzen: Schneller zu lesen. · S · Mac
1796. `ios/App/NoteInboxView.swift:20` — Kopf mit Anzahl („Montag, 14. Dez. · 4“) zeigen. Nutzen: Ruhige vs. unruhige Tage auf einen Blick. · S · Mac
1797. `ios/App/NoteInboxView.swift:24` — Tipp öffnet das Projekt nur hinter der Einstellungs-Sheet; Sheet schließen (`dismiss` des Elternteils) bzw. Projekt als Push im Verlauf zeigen. Nutzen: Tipp hat sichtbare Wirkung. · M · Mac
1798. `ios/App/NoteInboxView.swift:24` — Einträge ohne Projekt nicht als Knopf mit Wirkung tarnen: nur „gelesen“ markieren und kein Pfeil; Einträge mit Projekt mit `chevron.right`. Nutzen: Erwartung stimmt. · S · Mac
1799. `ios/App/NoteInboxView.swift:24` — Bei einem Fehler-Eintrag direkt den Build-Log öffnen (`store.logKey`) statt nur das Projekt. Nutzen: Ein Schritt weniger zur Ursache. · S · Mac
1800. `ios/App/NoteInboxView.swift:28` — Ungelesen nicht nur als 8-pt-Punkt in Akzentfarbe zeigen, sondern auch den Text fett. Nutzen: Erkennbar ohne Farbe und bei kleinem Punkt. · S · Mac
1801. `ios/App/NoteInboxView.swift:28` — Symbol je Art (`kind`): rotes Kreuz bei „failed“, grünes Häkchen bei „live“/„recovered“, Uhr bei „waiting“. Nutzen: Liste ist überfliegbar. · S · Mac
1802. `ios/App/NoteInboxView.swift:28` — Punkt-Größe an Dynamic Type koppeln (`@ScaledMetric`). Nutzen: Bei großer Schrift nicht winzig. · S · Mac
1803. `ios/App/NoteInboxView.swift:29` — Langer Mitteilungstext: `.lineLimit(3)` mit Aufklappen, damit die Liste bei Morgenberichten nicht explodiert. Nutzen: Bessere Übersicht. · S · Mac
1804. `ios/App/NoteInboxView.swift:31` — Zeit relativ für heute („vor 12 Min.“ / „12 min ago“), absolut für ältere Tage. Nutzen: Frische schneller erfassbar. · S · Mac
1805. `ios/App/NoteInboxView.swift:22` — VoiceOver-Label der Zeile in der Reihenfolge „Ungelesen, Fehler, shop-web ist fehlgeschlagen, 14:05“ mit Hinweis „Öffnet das Projekt“. Nutzen: Klare Ansage statt Punkt-Text-Zeit getrennt. · S · Mac
1806. `ios/App/NoteInboxView.swift:35` — Linke Wischaktion „Gelesen“/„Ungelesen“ umschaltend ergänzen. Nutzen: Gewohnt aus Mail. · S · Mac
1807. `ios/App/NoteInboxView.swift:35` — Kontextmenü mit „Als ungelesen markieren“, „Text kopieren“, „Projekt öffnen“, „Löschen“. Nutzen: Zeigerbedienung auf dem iPad. · S · Mac
1808. `ios/App/NoteInboxView.swift:35` — Löschen mit kurzer Rückgängig-Möglichkeit (Toast „Gelöscht – Rückgängig“). Nutzen: Versehentliches Wischen ist harmlos. · M · Mac
1809. `ios/App/NoteInboxView.swift:35` — VoiceOver-Aktion „Löschen“ und „Gelesen“ als `accessibilityActions` anbieten (Wischaktionen sind für VoiceOver nur über das Aktionen-Rotor erreichbar, explizit benennen). Nutzen: Sichere Bedienung mit Bildschirmleser. · S · Mac
1810. `ios/App/NoteInboxView.swift:39` — `.searchable` über Text und Projektnamen. Nutzen: Bei 100 Einträgen schnell den einen finden. · S · Mac
1811. `ios/App/NoteInboxView.swift:44` — „Verlauf leeren“ vorher bestätigen lassen (`confirmationDialog`). Nutzen: Kein Verlust aller Einträge durch einen Fehltipp. · S · Mac
1812. `ios/App/NoteInboxView.swift:43` — „Mark all read“ / „Alle gelesen“ grammatisch vollständig: „Alle als gelesen markieren“. Nutzen: Klarer Menüpunkt. · S · Cloud
1813. `ios/App/NoteInboxView.swift:43` — Nach „Alle gelesen“ auch das App-Abzeichen (`updateBadge`) aktualisieren, falls es Ungelesenes mitzählt, und die Zahl am Einstellungs-Link. Nutzen: Zahlen bleiben stimmig. · S · Mac
1814. `ios/App/NoteInboxView.swift:45` — Menü-Symbol `ellipsis.circle` mit `.help(L("More", "Mehr"))` und VoiceOver-Label „Weitere Aktionen“ / „More actions“. Nutzen: Genauer, Tooltip mit Zeiger. · S · Mac
1815. `ios/App/NoteInboxView.swift:45` — Tastaturkürzel ⇧⌘A für „Alle als gelesen markieren“. Nutzen: iPad-Bedienung. · S · Mac
1816. `ios/App/NoteInboxView.swift:48` — Liste aktualisieren, wenn während des Öffnens eine neue Mitteilung eintrifft (`onReceive` auf eine Benachrichtigung aus `Notes.post`). Nutzen: Kein veralteter Verlauf. · S · Mac
1817. `ios/App/NoteInboxView.swift:48` — `.refreshable` zum Neuladen aus UserDefaults. Nutzen: Gewohnte Geste. · S · Mac
1818. `ios/App/NoteInboxView.swift:7` — Doppeltes Laden (`@State` Initialwert und `onAppear`) auf eines reduzieren. Nutzen: Kein Flackern beim Öffnen. · S · Mac
1819. `ios/App/NoteInboxView.swift:40` — Navigationstitel „Notification history“ / „Mitteilungsverlauf“ ist bei kleiner Breite lang; `.navigationBarTitleDisplayMode(.inline)` auf dem iPhone. Nutzen: Mehr Platz für Einträge. · S · Mac
1820. `ios/App/NoteInboxView.swift:39` — Fußzeile „Keeps the last 100 notes for up to 30 days, on this device only.“ / „Behält die letzten 100 Mitteilungen bis zu 30 Tage, nur auf diesem Gerät.“ Nutzen: Grenzen und Datenschutz klar. · S · Mac
1821. `ios/App/NoteInboxView.swift:45` — Menüpunkt „Als Text teilen“ / „Share as text“ für den gefilterten Verlauf (z. B. für eine Nachbesprechung). Nutzen: Zeitleiste eines Vorfalls ohne Abtippen. · S · Mac
1822. `ios/App/NoteInboxView.swift:35` — Auf dem iPad mit Tastatur: ausgewählte Zeile mit ⌫ löschen (`.onDeleteCommand`). Nutzen: Tastaturbedienung. · S · Mac
1823. `ios/App/NoteInboxView.swift:48` — Beim Verlassen (`onDisappear`) die Ungelesen-Zahl am Einstellungs-Link (SettingsView:233) neu berechnen lassen; sie wird heute nur beim Neuaufbau der Einstellungen gelesen und bleibt nach „Alle gelesen“ stehen. Nutzen: Zahl stimmt sofort. · S · Mac
1824. `ios/App/NoteInboxView.swift:12` — Picker-Titel „Show“ / „Zeigen“ (wird von VoiceOver vorgelesen) zu „Show“ / „Anzeigen“. Nutzen: Natürlicheres Deutsch. · S · Cloud

### ShortcutsView, ListCommands (ios/App/Shortcuts.swift)

1825. `ios/App/Shortcuts.swift:20` — „Waiting“ / „Wartend“ als Filtertitel ist Adjektiv; im Menü „Nur wartende“ / „Only waiting“ – ebenso „Nur laufende“, „Nur fehlgeschlagene“. Nutzen: Menübefehle lesen sich als Aktion. · S · Cloud
1826. `ios/App/Shortcuts.swift:21` — „Building“ / „Baut“ vereinheitlichen mit „Läuft“ (Übergabe-Notiz) – ein Begriff in der ganzen App. Nutzen: Konsistenz. · S · Cloud
1827. `ios/App/Shortcuts.swift:22` — „Failed“ / „Fehler“ hier, „Fehlgeschlagen“ in ListTools.swift:183; auf einen Begriff festlegen. Nutzen: Konsistenz. · S · Cloud
1828. `ios/App/Shortcuts.swift:31` — Filterbefehle nicht in „Darstellung“ (`after: .sidebar`) mischen mit Zurück und Anheften; Filter als Untermenü „Filter“ gruppieren. Nutzen: Übersichtliches Kürzel-Overlay. · S · Mac
1829. `ios/App/Shortcuts.swift:33` — Aktiven Filter im Menü mit Häkchen zeigen (`Toggle` statt `Button`). Nutzen: Zustand im Menü sichtbar. · S · Mac
1830. `ios/App/Shortcuts.swift:36` — „Zurück zur Liste“ zusätzlich auf Esc legen, wenn kein Textfeld fokussiert ist. Nutzen: Natürlicher Rückweg. · S · Mac
1831. `ios/App/Shortcuts.swift:38` — ⌘P ist auf iPadOS überall „Drucken“; Anheften auf ⇧⌘P legen. Nutzen: Keine Verwechslung mit gewohntem Kürzel. · S · Mac
1832. `ios/App/Shortcuts.swift:38` — Menütitel je Zustand: „Anheften“ bzw. „Lösen“ statt „anheften oder lösen“. Nutzen: Klar, was passiert. · S · Mac
1833. `ios/App/Shortcuts.swift:40` — Befehl „Suchen“ (⌘F) auch ins Menü aufnehmen (heute nur ein versteckter Knopf in ProjectList.swift:199), damit er im ⌘-Overlay erscheint. Nutzen: Auffindbar. · S · Mac
1834. `ios/App/Shortcuts.swift:46` — Liste um fehlende Kürzel ergänzen, sobald sie da sind: Rückgängig (⌘Z/Esc im Rücknahme-Fenster), Letzte Deploys, Log. Nutzen: Vollständige Übersicht. · S · Mac
1835. `ios/App/Shortcuts.swift:50` — „(asks first)“ / „(fragt vorher)“ ergänzen: „(asks first, then Face ID)“ / „(fragt vorher, dann Face ID)“. Nutzen: Sicherheitsablauf sichtbar. · S · Cloud
1836. `ios/App/Shortcuts.swift:54` — Zeilen in Abschnitte gruppieren (Navigation, Filter, Aktionen). Nutzen: Schneller zu überblicken. · S · Mac
1837. `ios/App/Shortcuts.swift:55` — VoiceOver liest „⌘R“ als Sonderzeichen; `accessibilityLabel` „Befehl R“ / „Command R“ je Zeile. Nutzen: Verständliche Ansage. · S · Mac
1838. `ios/App/Shortcuts.swift:55` — Tasten als Tastenkappen gestalten (abgerundeter Hintergrund) statt Monospace-Text. Nutzen: Sofort als Tasten erkennbar. · S · Mac
1839. `ios/App/Shortcuts.swift:57` — Fußzeile „Hold ⌘ to see all shortcuts.“ / „Halte ⌘, um alle Kürzel zu sehen.“ Nutzen: Systemfunktion wird entdeckt. · S · Mac
1840. `ios/App/Shortcuts.swift:44` — Seite auch auf dem iPhone mit Hardware-Tastatur zeigen (SettingsView:264 prüft nur `.pad`; `GCKeyboard.coalesced != nil`). Nutzen: Kürzel gelten dort auch. · S · Mac

### SiriCard, Intents, Donations (ios/App/SiriExtras.swift)

1841. `ios/App/SiriExtras.swift:11` — Bei leerer Zeilenliste nicht nichts zeigen, sondern eine Zeile „Alles live“ / „Everything is live“ mit Häkchen (wenn Namen nicht verborgen). Nutzen: Siri-Antwort ohne leere Karte. · S · Mac
1842. `ios/App/SiriExtras.swift:13` — Bei verborgenen Namen eine namenlose Zählkarte („2 Fehler · 3 wartend“) statt keiner Karte zeigen. Nutzen: Visuelle Antwort auch im Datenschutzmodus. · S · Mac
1843. `ios/App/SiriExtras.swift:16` — Lange Namen mit `.truncationMode(.middle)` kürzen. Nutzen: „shop-web-…-staging“ bleibt unterscheidbar. · S · Mac
1844. `ios/App/SiriExtras.swift:16` — Plattform-Kürzel/-Symbol neben dem Namen, wenn zwei Projekte gleich heißen. Nutzen: Eindeutige Karte. · S · Mac
1845. `ios/App/SiriExtras.swift:18` — Zustandstext mit `Color.errorText`/`warningText` statt `p.tint`, falls dieser nicht für Text geprüft ist. Nutzen: Kontrast auf dem Siri-Hintergrund in hell und dunkel. · S · Mac
1846. `ios/App/SiriExtras.swift:14` — Bei Barrierefreiheits-Schriftgrößen Name und Zustand untereinander (`ViewThatFits`). Nutzen: Kein „…“ für beide bei AX5. · S · Mac
1847. `ios/App/SiriExtras.swift:22` — Unter fünf Zeilen „und 4 weitere“ / „and 4 more“ zeigen; reine Zählung als `Spoken.cardOverflow` in Spoken.swift mit Test. Nutzen: Karte verschweigt nicht stillschweigend Projekte. · S · Cloud
1848. `ios/App/SiriExtras.swift:23` — Stand der Daten („Stand 14:05“) als Fußzeile der Karte. Nutzen: Alte Antworten erkennbar. · S · Mac
1849. `ios/App/SiriExtras.swift:51` — „Could not read everything just now.“ um den Anbieter ergänzen („Render did not answer.“ / „Render hat nicht geantwortet.“). Nutzen: Hilft beim Einordnen. · M · Mac
1850. `ios/App/SiriExtras.swift:77` — „This project is not in the state read last.“ / „Dieses Projekt ist nicht im zuletzt gelesenen Stand.“ ersetzen durch „Deploy Center doesn't know this project yet. Open the app to read it.“ / „Deploy Center kennt dieses Projekt noch nicht. Öffne die App, damit es gelesen wird.“ Nutzen: Verständlich mit nächstem Schritt. · S · Cloud
1851. `ios/App/SiriExtras.swift:82` — `IsLiveIntent` gibt keine Karte zurück; eine `SiriCard` mit genau dem einen Projekt anhängen. Nutzen: Sichtbare Antwort in Kurzbefehle und Siri. · S · Mac
1852. `ios/App/SiriExtras.swift:41` — „Nothing is connected: open Deploy Center once.“ präziser: „Nothing is connected yet: open Deploy Center and add a key.“ / „Noch nichts verbunden: öffne Deploy Center und füge einen Schlüssel hinzu.“ Nutzen: Klarer nächster Schritt. · S · Cloud
1853. `ios/App/SiriExtras.swift:48` — „Could not read your projects just now.“ ergänzen um „Check the connection and try again.“ / „Prüfe die Verbindung und versuch es noch einmal.“ Nutzen: Handlungsanweisung. · S · Cloud
1854. `ios/App/SiriExtras.swift:98` — `prepared` spendet auch für abgebrochene Fragen (Aufruf in Views.swift:84); nur nach bestätigtem Deploy spenden. Nutzen: Siri schlägt nur echte Gewohnheiten vor. · S · Mac
1855. `ios/App/SiriExtras.swift:81` — Ist der Zustand unbekannt (`answer.live == nil`), nicht mit Fehler abbrechen, sondern `false` mit erklärendem Dialog zurückgeben; ein Kurzbefehl, der auf Ja/Nein verzweigt, bricht sonst ab. Nutzen: Robuste Automationen. · S · Mac
1856. `ios/App/SiriExtras.swift:31` — Beschreibung um den Rückgabewert ergänzen: „Returns the number of waiting pull requests.“ / „Gibt die Zahl der wartenden Pull Requests zurück.“ (Code und Localizable.xcstrings). Nutzen: Kurzbefehl-Bauer wissen, was die Zahl bedeutet. · S · Cloud
1857. `ios/App/SiriExtras.swift:41` — Bei „Nichts verbunden“ nicht nur ablehnen, sondern die App per `OpensIntent` zum Einrichten öffnen lassen. Nutzen: Ein Schritt bis zur Lösung. · M · Mac
1858. `ios/App/SiriExtras.swift:30` — Titel „Read now and say what waits“ an die Siri-Phrase „Check Deploy Center now“ angleichen: „Check now and say what waits“ (Code und Localizable.xcstrings, deutsch „Jetzt prüfen und sagen, was wartet“). Nutzen: Gleicher Name in Kurzbefehle-App und Siri. · S · Cloud
1859. `ios/App/SiriExtras.swift:71` — Beschreibung von „Is a project live?“ ergänzen um „It does not read the providers now.“ / „Liest die Anbieter dabei nicht neu.“ (Localizable.xcstrings). Nutzen: Erwartung an die Aktualität stimmt. · S · Cloud

### AdaptiveLayoutSwiftUI (ios/App/AdaptiveLayoutSwiftUI.swift)

1860. `ios/App/AdaptiveLayoutSwiftUI.swift:20` — Unbekannte künftige Größen nicht auf `.large`, sondern auf `.accessibility5` abbilden (lieber gestapelt als abgeschnitten). Nutzen: Sicherer Rückfall bei neuen iOS-Stufen. · S · Mac
1861. `ios/App/AdaptiveLayoutSwiftUI.swift:5` — Einen Umgebungswert `\.textScale` (bzw. Modifier `.adaptiveStack`) anbieten, damit Toast, Rückgängig-Leiste, Siri-Karte und Kalender dieselbe Regel nutzen statt je eigener Prüfungen. Nutzen: Einheitliches AX-Verhalten. · M · Mac
1862. `ios/App/AdaptiveLayoutSwiftUI.swift:5` — Die Regeln aus AdaptiveLayout.swift auch für die Breite (Split View, Slide Over ~320 pt) erweitern: reine Funktion `AdaptiveLayout.stack(scale:width:)` mit Test. Nutzen: Gestapeltes Layout auch bei schmalen iPad-Fenstern. · S · Cloud

### Haptics (ios/App/Haptics.swift)

1863. `ios/App/Haptics.swift:14` — Generator vor dem Ereignis vorbereiten (`prepare()` beim Öffnen der Bestätigung), sonst kommt die Haptik nach Face ID spürbar verzögert. Nutzen: Haptik passt zum Moment. · S · Mac
1864. `ios/App/Haptics.swift:15` — Rollback nicht mit `.warning` (System-Bedeutung „etwas stimmt nicht“) quittieren, sondern mit `UIImpactFeedbackGenerator(style: .rigid)`. Nutzen: Kein Fehlergefühl bei erfolgreichem Start. · S · Mac
1865. `ios/App/Haptics.swift:16` — Eigenes leichtes Ereignis für „Deploy abgebrochen (Rückgängig)“ ergänzen (`HapticEvent.undo` in SetupPlan.swift). Nutzen: Spürbare Bestätigung der Rücknahme. · S · Mac
1866. `ios/App/Haptics.swift:10` — Die End-Haptik in RootView (`sensoryFeedback`) über `Haptics.on` laufen lassen (siehe Views.swift:200) und den Kommentar in Zeile 1–2 danach richtigstellen. Nutzen: Ein Ort für alle Vibrationen. · S · Mac

### UndoWait (ios/App/UndoWait.swift)

1867. ✅ `ios/App/UndoWait.swift:9` — `undoKey` ist ein einzelner Wert; bei „Alle deployen“ (parallele `deploy`-Aufrufe in `deployMany`) überschreibt jeder Start den vorigen, die früheren sehen `undoKey != p.key` und melden „zurückgenommen“ – nur das letzte Projekt startet. Auf eine Menge (`undoKeys: Set<String>`) umstellen. Nutzen: Sammel-Deploy mit Rückgängig-Fenster funktioniert. · M · Mac — erledigt: undoKeys
1868. `ios/App/UndoWait.swift:9` — Dasselbe bei zwei schnell nacheinander bestätigten Einzel-Deploys (A, dann B innerhalb von 5 s): A wird still abgebrochen. Mit der Menge oben mit erledigt; Test über reine Logik `UndoWindow.stillWaiting(keys:key:)`. Nutzen: Kein stiller Verlust eines bestätigten Deploys. · S · Cloud
1869. `ios/App/UndoWait.swift:10` — Geht die App während des Fensters in den Hintergrund, den Deploy zurücknehmen statt unbemerkt zu starten (Nutzer konnte nicht mehr reagieren). Nutzen: Sicherer Ablauf. · M · Mac
1870. `ios/App/UndoWait.swift:10` — Bei laufendem VoiceOver/Schaltersteuerung das Fenster verlängern (z. B. 15 s); reine Funktion `UndoWindow.steps(_:assistive:)` in LockGrace.swift mit Test. Nutzen: Gleiche Chance zum Zurücknehmen. · S · Cloud
1871. `ios/App/UndoWait.swift:11` — Meldung „Deploy of shop-web taken back.“ / „Deploy von shop-web zurückgenommen.“ ersetzen durch „Deploy of shop-web cancelled. Nothing was started.“ / „Deploy von shop-web abgebrochen. Es wurde nichts gestartet.“ Nutzen: Beruhigt ausdrücklich. · S · Cloud
1872. `ios/App/UndoWait.swift:11` — Meldung mit `project: p.key` verknüpfen, damit ein Tipp das Projekt öffnet. Nutzen: Schneller zurück zum Projekt. · S · Mac
1873. `ios/App/UndoWait.swift:10` — Wird die App gesperrt (`store.locked`), während das Fenster läuft, ebenfalls abbrechen. Nutzen: Kein Start hinter der Sperre. · S · Mac
1874. `ios/App/UndoWait.swift:8` — Wahlmöglichkeit 10 s ergänzen (`UndoWindow.choices = [0, 5, 10]`) mit Test. Nutzen: Mehr Zeit für Vorsichtige. · S · Cloud
1875. `ios/App/UndoWait.swift:12` — Nach Ablauf des Fensters VoiceOver ansagen „shop-web startet jetzt.“ / „shop-web is starting now.“ Nutzen: Ende des Fensters hörbar. · S · Mac
1876. `ios/App/UndoWait.swift:8` — Im Demo-Modus gibt `deploy` vor `waitOutUndo` zurück; das Rückgängig-Fenster ist dort nie zu sehen. Demo-Deploys auch durch das Fenster laufen lassen. Nutzen: Funktion lässt sich gefahrlos ausprobieren. · S · Mac

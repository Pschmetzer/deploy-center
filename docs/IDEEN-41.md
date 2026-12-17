# Ideen, Runde 41

Aus dem Code gelesen (Stand nach Runde 40): die Mac-App, zweiter Durchgang (ohne CloudCleaner und Platte, die
gehören anderen Sessions). Swift durch Lesen (kein Swift unter Linux). Nichts davon startet einen Build, Deploy oder
Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

## Perf

- [Perf|M] app/MainWindow.swift — mit `pr:` in der Suche liest `visible` bei jedem Neuzeichnen alle Journal-Archive (`Journal.load(limit: 3000)`), mehrmals pro Durchgang, im Hauptthread → das Journal in `@State` halten, im Hintergrund laden, bei `Journal.didAppend` neu. MainWindow steht über seiner Größe (andere Session). Status: offen.
- [Perf|S] app/LogDiff.swift — das Build-Log liest beim Öffnen alle Archive im Hauptthread → `Task.detached`, abgebrochene Aufgabe schreibt nichts. Status: PR.
- [Perf|S] app/ErrorPatterns.swift — `group()` dekodiert die eigenen Muster einmal pro Ursache → einmal vorher. Status: PR.
- [Perf|S] app/PerfCharts.swift — `Journal.load(limit: 100)` bei jeder Perf-Probe im Hauptthread → im Hintergrund lesen. Status: PR (Runde 42).

## Logik

- [Bug|S] app/SessionControl.swift — Tage im Verlauf umgestellt, während er lädt: der Abbruch des alten Ladens bleibt als Fehler stehen → nach dem Warten `Task.isCancelled` prüfen, Erfolg löscht den Fehler. Status: PR.
- [Bug|S] app/DetailViews.swift — dasselbe für „Stand von … – Neuladen fehlgeschlagen“, wenn Live-Stand oder Branch während des Lesens wechseln. Status: PR.
- [Bug|S] app/WeekGoals.swift — Ziel schnell verstellt: die Serie eines älteren Ziels kann zuletzt ankommen → nur zuweisen, wenn nicht abgebrochen. Status: PR.
- [Bug|S] app/AppIntents.swift, app/Report.swift — Dateinamen mit `yyyy-MM-dd` im Kalender des Mac („2569-12-14“ im buddhistischen) → `localDay()`. Status: PR.
- [Bug|S] app/Shipped.swift, app/WhyNotLive.swift — `it.id == item.id` vergleicht eine Kopie mit sich selbst → Ladezähler. Status: PR (Runde 42).

## Texte und VoiceOver

- [UX|S] app/HeadersCheck.swift, Runtimes.swift, WeeklyCompare.swift, CostExtras.swift, Stranded.swift, Vulns.swift, SessionControl.swift, WeekGoals.swift, Store.swift — „1 sites“, „1 days“, „ends in 0 days“, „1 deploys“, „1 builds“, „1 files“, „1 repos“, „1 sessions“, „1 weeks“, „1 projects“ → Einzahl, „endet heute“. Status: PR.
- [A11y|S] app/PullRequests.swift — das „…“-Menü der Claude-Konten hat weder Label noch Hilfe → „Mehr für <Konto>“. (Die Sitzungsknöpfe haben ihre Labels schon, hinter dem Kontextmenü.) Status: PR.

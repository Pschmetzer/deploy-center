# Ideen, Runde 42

Aufräumrunde: offene Punkte aus den Runden 38–41 (Stand nach Runde 41). Swift durch Lesen. Nichts davon startet
einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

- [Bug|S] ios/App/DeployHistory.swift, RecentDeploysView.swift — Ziehen zum Aktualisieren während des ersten Abrufs: die langsamere Antwort gewinnt → Ladezähler, nur die neueste schreibt (IDEEN-38). Status: PR.
- [Bug|S] ios/App/Clients.swift — „Heute live“ bei Vercel nach Build-Start → `readyAt`/`ready`, sonst `createdAt` (IDEEN-38). Status: PR.
- [Perf|S] app/PerfCharts.swift — Journal bei jeder Perf-Probe im Hauptthread → im Hintergrund (IDEEN-41). Status: PR.
- [Bug|S] app/Shipped.swift, app/WhyNotLive.swift — der Vergleich `it.id == item.id` griff nie → Ladezähler (IDEEN-41). Status: PR.
- [UX|S] integrations/emacs/deploy-center.el — „1 commit(s) waiting“ → Einzahl und Mehrzahl (IDEEN-40). Status: PR.
- [Bug|M] ios/App/Project.swift — ein neues Bool-Feld mit Standardwert verwirft nach einem Update die gespeicherte Liste (`keyNotFound`); braucht ein eigenes `init(from:)` über ~40 Felder, das ohne Swift-Compiler hier zu riskant ist (IDEEN-38). Status: offen.
- [Bug|M] app/MainWindow.swift — `pr:`-Suche liest alle Archive bei jedem Neuzeichnen (IDEEN-41). Status: offen.

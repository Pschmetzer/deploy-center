# Ideen, Runde 55

Der Kern der CLI: `deploy`, `watch`, `rollback`, `cancel`, `deploy-changed`, Journal (Stand nach Runde 54).
Geprüft und in Ordnung: kein Start ohne `--yes` oder Klick, Sperren auf jedem Fehlerweg freigegeben, Journalzeilen mit
jq gebaut und verkettet, bash 3.2, Flags mit Wert prüfen den Wert. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] deploys — `deploy --wait`: nannte die Plattform keine Deploy-ID (Netlify, GitHub Pages, Railway, wenn der Build nicht rechtzeitig erscheint), folgte `watch` dem neuesten Deploy, also dem alten, schon fertigen: Exit 0, auch wenn der neue Build später scheitert → Exit 3 mit Hinweis, wie docs/CLI.md sagt; eine Gruppe hält dort. Die Startzeile sagt „no id“ statt „null“. Status: PR.
- [Bug|S] deploys — `rollback`/`cancel` schrieben die ID des Hosts (`srv-…`) als Namen ins Journal; Verlauf, Zeitleiste und Tipps fanden die Zeilen nicht → der Projektname geht mit (`DEPLOYS_JOURNAL_NAME`). Status: PR.
- [Bug|S] deploys — `deploy-changed --yes --force "…"`: ein Start, der im geschlossenen Fenster oder über dem Budget scheiterte, hinterließ keine Journalzeile → „Tried to deploy … did not start“ wie bei `deploy --force`. Status: PR.
- [Bug|S] deploys — `deploy <p> --dry-run` wurde im geschlossenen Fenster abgewiesen, obwohl ein Probelauf nichts startet (`deploy-changed --dry-run` zeigte es) → das Fenster gilt nur für echte Starts. Status: PR.
- [Bug|S] deploys — `deploys <p> cancel <name> --yes` gab `--yes` als Deploy-ID an den Host weiter → `--yes` wird wie bei deploy und rollback herausgenommen. Status: PR.
- [UX|S] deploys, lib/verify.sh — „1 checks passed“, „1 projects, 1 commits, 1 pull requests“, „(1 commits)“, „Would deploy these 1“, „1 entries“, „Journal: 1 lines“, „1 fixes today“, „1 commits, 1 files“, „gone in 1 days“ → Einzahl. Status: PR.
- [Bug|S] deploys — ein Start über `deploys <p> deploy <name>` ohne `--force` (so startet Raycast) schreibt keine Journalzeile. Status: offen.
- [Bug|S] deploys, lib/verify.sh — einige falsche Aufrufe enden mit 1 statt 2 (`journal export --since`, `ci shop`, `status --watch --json`, `autofix --again`); `--force` ohne Grund ist mit 1 getestet und bleibt. Status: offen.
- [Bug|S] deploys — `journal report` wählt den Monat nach Ortszeit, die Zeilen stehen in UTC. Status: offen.

# Deploy Center – Ideen, Runde 18, CLI Teil A (Stand 0.14.0)

Zehn neue Befehle für das CLI, die in keiner anderen `IDEEN-*.md` stehen und die es noch nicht gibt. Beleg je Idee: die Suche,
die nichts fand (`deploys help`, `deploys more`, `docs/CLI.md`, `grep -i` über `docs/IDEEN*.md`, `deploys`, `lib/`). Alle liegen als
Zusatzbefehl in `lib/x-<name>.sh` (`deploys more`), lesen das Journal oder die eigenen Einstellungen und fragen keine Plattform.
Nichts davon startet einen Build, Deploy oder Rollback; wer etwas schreibt, schreibt nur eine Zeile ins Journal oder eine eigene Datei.
Status: **PR** = umgesetzt, **offen** = noch nicht gebaut.

## Journal lesen
1. `deploys overdue` – Projekte, die sonst regelmäßig deployen und jetzt auffällig lange nicht (Abstand seit dem letzten Deploy mehr als dreimal der übliche, Median der Abstände; ab 4 Deploys). Exit 1, wenn eines überfällig ist. Beleg: `idle` nennt Tage ohne Deploy mit fester Grenze, ohne Blick auf den eigenen Takt; „overdue" 0 Treffer. Status: PR (`deploys overdue`).
2. `deploys buildtimes` – Build-Zeiten je Projekt als p50, p90 und Maximum aus den `seconds` des Journals, mit der Zahl der Builds. Beleg: `slowbuilds` vergleicht nur neu gegen üblich; „p90", „percentil" 0 Treffer. Status: PR (`deploys buildtimes`).
3. `deploys after-hours` – Deploys außerhalb der Arbeitszeit (`--hours 08-18`, Wochenende) in der Ortszeit, je Projekt, und die Fehlerquote drinnen gegen draußen. Beleg: `when` zählt Fehlschläge nach Stunde in UTC, ohne Arbeitszeit; „after-hours" 0 Treffer. Status: PR (`deploys after-hours`).
4. `deploys by-platform` – je Plattform: Projekte, Deploys, Fehlschläge, Fehlerquote, mittlere Build-Zeit. Beleg: `digest` und `weeks` zählen gesamt oder je Projekt, nie je Plattform; „by-platform" 0 Treffer. Status: PR (`deploys by-platform`).
5. `deploys bursts` – Tage mit auffällig vielen Deploys (mindestens dreimal der Median der Tage mit Deploys), mit den Fehlschlägen dieses Tages. Beleg: `heatmap` zeigt Tage, nennt aber keine Ausreißer; „burst" nur in `lib/localsessions.sh` für Sitzungen. Status: PR (`deploys bursts`).
6. `deploys pairs` – Projekte, die oft gemeinsam deployt werden (binnen 10 Minuten), als Vorschlag für `deploys group`. Beleg: `group` muss man von Hand füllen; „pairs", „zusammen deploy" 0 Treffer. Status: PR (`deploys pairs`).

## Was gerade nicht stimmt
7. `deploys failing` – nur die Projekte, deren neuester Start oder Fehlschlag ein Fehlschlag ist, mit Dauer seitdem; ohne Netz, Exit 1, wenn eines scheitert (für Skripte, Cron). Beleg: `status` fragt die Plattformen, `handover` ist ein Bericht; „failing" nur als Wort in Texten. Status: PR (`deploys failing`).
8. `deploys ack <p> "Grund"` – einen Fehlschlag quittieren (eine Zeile im Journal); `failing` und `handover` zeigen ihn als bekannt, `failing --unacked` lässt ihn weg. Beleg: „quittieren" nur als Eskalationskette in IDEEN-15; kein `ack`. Status: PR (`deploys ack`, `failing --unacked`).

## Das Journal selbst und Ziele
9. `deploys journal-check` – das Journal auf sich selbst prüfen: unlesbare Zeilen, Zeiten in der Zukunft, unbekannte Ergebnisse, Zeilen außer der Reihe, doppelte Zeilen; Zeile und Grund, Exit 1. Beleg: `journal verify` prüft nur die Hash-Kette. Status: PR (`deploys journal-check`).
10. `deploys slo --by-month` – die Erfolgsquote je Projekt für die letzten Monate nebeneinander, gegen das Ziel. Beleg: `slo` kennt einen Zeitraum, `journal report` einen Monat ohne Ziel. Status: PR (`deploys slo --by-month`).

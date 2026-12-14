# Ideen, Runde 68

Eine Suche in den übrigen Kern-Dateien von `lib/` (N bis Z). Geprüft und in Ordnung: names, notes, onmany,
standalone, risk, selfupdate, vercellive, tasktemplates, taskshare, nightly; keine Label/id-Verwechslung, kein `\t` in
sed. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] lib/repos.sh — ein Repo mit vielen ungetrackten Dateien (ab etwa 300) zeigte „could not be read (git failed)“: `sed | head -n 3` im Hintergrund-Subshell mit `pipefail`, Exit 141, keine Zeile → awk zählt mit und liest bis zum Ende. Status: PR.
- [Bug|M] lib/preview.sh — ein kaputtes `window.json` oder `budget.json` zeigte „Deploy window: open“ / „Budget: none set“ und das Urteil „ok“ → „unknown“ mit Grund; ein zweiter Grund überschreibt den ersten nicht mehr. Status: PR.
- [Bug|M] lib/perfshed.sh, lib/perffinished.sh — ein Dev-Server ohne Port (nodemon-Worker) gab ein leeres Feld; ein Tab-IFS fasst zwei Tabs zusammen, der Ordner wurde zur Befehlszeile (falscher Journal-Name, der 24-h-Schutz griff nicht) → leere Felder sind „-“. Status: PR.
- [Bug|M] lib/perf.sh — `perf gate --max-wait 1.5h` / `perf brake pause 1.5h` endeten mit einem Arithmetik-Fehler (Exit 1), der Befehl hinter dem Gate lief nie → `perf_dur` prüft das Format; Gate fällt auf 600 s, brake gibt Usage (Exit 2). Status: PR.
- [Bug|M] lib/schedule.sh — `schedule daily HH:MM --name x` überschrieb ein kaputtes `schedule.json` (als `{}` gelesen) → klarer Fehler, die Datei bleibt, kein Job ändert sich. Status: PR.
- [Bug|S] lib/prsfix.sh — ein gepushter Fix stand als „fixd“ im Journal → „fixed“. Status: PR.
- [Bug|S] lib/perfclean.sh — `[.target] | inside($b)` ist ein Teilstring-Test (`/x/app` in `/x/app-web`) → genauer Vergleich. Status: PR.
- [Tweak|S] lib/savings.sh — Tage („off since“, übersprungene Pushes, „einmal am Tag“) in UTC → Ortszeit, wie die App sie vergleicht. Status: PR.
- [Tweak|S] lib/savings.sh — Usage-Fehler (`--days`; `HH:MM` und `every 5m` bleiben 1, wie FEA-068 und jobs.sh es wollen) enden mit Exit 2. Status: PR.
- [Tweak|S] lib/prsfix.sh, lib/prscheck.sh, lib/perf.sh — „1 files“, „with 1 others“ (ein GitHub-Status), „1 Claude Code sessions“ → Plural; „with 0 others“ → „alone“. Status: PR.
- [Bug|S] lib/savings.sh — eine kaputte `vercel-repos.json` oder eine gescheiterte Liste zählt als „nothing saved“; ein fehlendes File lässt `--slurpfile` ebenfalls scheitern, die Unterscheidung braucht mehr. Status: offen.
- [Bug|S] lib/prepare.sh — ein kaputtes `window.json` gilt beim vorbereiteten Deploy als „nicht gesperrt“; der Deploy selbst prüft das Fenster erneut, nur die Meldung irrt. Status: offen.
- [Tweak|S] lib/rules.sh, lib/repos.sh, lib/prepare.sh, lib/savings.sh — weitere „1 commits“/„1 pushes“. Status: offen.

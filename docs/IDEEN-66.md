# Ideen, Runde 66

Eine Suche über die ganze CLI nach der Fehlerart der Runden 60 bis 65: eine Pipe, die vorzeitig endet (`| grep -q`,
`| head`, `| awk '…exit'`) und unter `pipefail` als Fehler zählt. Geprüft und in Ordnung: die meisten Treffer lesen
kleine Eingaben (Header, Meta-Zeilen) oder stehen in `[ -n "$(…)" ]` und nach `||`, wo der Status nicht zählt.
Dazu offene Punkte aus den Runden 64 und 65. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] lib/stranded.sh — die Schlüssel-Prüfung vor `rescue` (Commits gehen zu GitHub) meldete bei einer Datei voller Schlüssel (über 4 KB Treffer) „kein Schlüssel“: `grep -o | grep -q`, das erste grep traf auf eine geschlossene Pipe, Exit 141 → `grep -c`, das bis zum Ende liest. Status: PR.
- [Bug|L] lib/verify.sh — `verify --match` meldete bei einer Antwort über 64 KB mit dem Text weit oben „does not contain“ (Prüfung gescheitert, womöglich Rollback); `--not-contains` übersah ihn → grep liest aus einem Prozess, nicht aus einer Pipe. Status: PR.
- [Bug|S] lib/prs.sh, lib/sessions.sh — der Anfang einer langen Fehlerantwort von gh wurde mit `printf | head -c` genommen; eine lange Antwort hätte die Funktion still beendet → `${out:0:300}`. Status: PR.
- [Bug|S] lib/x-rollback-prs.sh — `--to 2024` (ein Commit-Präfix aus Ziffern) galt nur als Deploy-Nummer → ohne einen Deploy dieser Nummer gilt das Präfix (offen aus Runde 64). Status: PR.
- [Bug|S] lib/x-provider-check.sh — ein Eintrag `null` ließ die ganze Liste als unlesbar gelten → der Eintrag wird genannt, die anderen geprüft (offen aus Runde 64). Status: PR.
- [Bug|S] lib/x-ci-rerun.sh — ohne Zweig in der Liste galt „main“; auf einem Repo mit `master` hieß es „No failed run“ → der Standardzweig des Repos (offen aus Runde 65). Status: PR.
- [Bug|S] lib/clean.sh — `git merge-tree … | head -n 1` mit sehr vielen Konflikten kann SIGPIPE geben; dann gilt der Zweig als nicht prüfbar (harmlos: es wird nichts gelöscht). Status: offen.

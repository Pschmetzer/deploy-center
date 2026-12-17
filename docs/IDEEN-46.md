# Ideen, Runde 46

Pull-Request-Hilfen: `lib/prs.sh`, `prscheck.sh`, `prsfix.sh`, `x-bot-prs.sh`, `autofixlocal.sh` (Stand nach Runde 45).
Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine
spätere Runde.

- [Bug|S] lib/prs.sh, prsfix.sh — der lokale Check eines Repos wurde nur bei exakt gleicher Schreibweise gefunden (`Acme/Web` vs. `acme/web`) → ohne Groß-/Kleinschreibung, wie GitHub. Status: PR.
- [Bug|S] lib/prscheck.sh — `prscheck off` und die Gruppenwahl fanden den Eintrag nur in gleicher Schreibweise → ohne Groß-/Kleinschreibung. Status: PR.
- [Bug|S] lib/prscheck.sh, prsfix.sh — „gerade in Arbeit“ verglich Repos mit Schreibweise; eine zweite Runde lief parallel auf demselben Repo → klein geschrieben vergleichen. Status: PR.
- [Bug|S] lib/prscheck.sh — die Ruleset-Suche las nur die erste Seite; bei mehr als 30 Rulesets wurde ein zweites angelegt → alle Seiten. Status: PR.
- [Bug|S] lib/prsfix.sh — ein abgebrochener Clone blieb als halber Cache liegen → unter seiner Sperre entfernen. Status: PR.
- [Bug|S] lib/prsfix.sh — „Claude nicht verfügbar“ übersprang auch Pull Requests, die ohne Claude sauber mergen → erst nach dem Merge-Versuch fragen. Status: PR.
- [Bug|S] lib/x-bot-prs.sh — ein Commit-Status `error` galt als „pending“ → „failing“. Status: PR.
- [Bug|S] lib/x-bot-prs.sh — nur die ersten 100 offenen Pull Requests; ein Renovate-Rückstand fehlte → alle Seiten. Status: PR.
- [Bug|S] lib/x-bot-prs.sh — Commit-Statusmeldungen (Preview-Builds der Hosts) wurden nicht gelesen → zu den Check-Runs dazu. Status: PR.
- [Bug|S] lib/autofixlocal.sh — bei Strg-C blieb der Lauf „aktiv“, der Arbeitsordner ausgecheckt und die Nutzlast liegen → beim Beenden aufräumen. Status: PR.
- [Idee|S] lib/prsfix.sh — das perDay-Fenster liest 300 Ereignisse; mehr würde eine Grenze verschärfen. Status: offen.

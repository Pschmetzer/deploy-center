# Bauregeln für Ideenrunde 33

Liste: `docs/IDEEN-33.md`, ein Abschnitt je Bereich. Baue nur deinen Abschnitt.

## Ablauf
- Jeden Punkt zuerst im aktuellen Code prüfen (nach Inhalt suchen, Zeilennummern sind von 4e497daf). Falsches oder Erledigtes überspringen und im PR-Text nennen.
- Reihenfolge: Datenverlust und falsche Live-Aktionen, dann übrige Bugs, Robustheit, UX, A11y, Perf, Doku, Features. Alles abarbeiten, nicht nach dem ersten PR aufhören.
- Andere Sessions arbeiten gleichzeitig im Repo. Vor jeder Gruppe `git fetch`, `gh pr list`, `origin/main` prüfen.
- Je zusammengehörige Gruppe (5 bis 15 Punkte) ein Branch und ein PR, mit Zeile unter `## Unreleased` in `CHANGELOG.md`. Keine Versionsnummer ändern, kein Release, kein Deploy.
- Vor dem Merge die Tests und `scripts/check-*.py` des Bereichs ausführen (GitHub Actions läuft nicht).
- Selbst mergen: `gh pr merge --squash`, ohne `--delete-branch`. Konflikte: `origin/main` in den Branch mergen, nie force-push.
- Nicht zurückfragen. Wenn dein Abschnitt fertig ist: im eigenen Bereich nach weiteren Verbesserungen und neuen Features suchen und diese genauso bauen.

## Grenzen
- Keine Caps, Limits, Gates oder neuen Prüfregeln, keine neuen Rückfragen. Bestehende Signale (Hold-Regeln, Sperren, Ignorierliste, Fehlermeldungen) korrekt befolgen ist ein Bugfix.
- Keine GitHub Actions, Auto-Deploy nie einschalten, keine PRs schließen, keine Branches löschen.
- Regeln aus `AGENTS.md`: `L("English", "Deutsch")`, bash 3.2, keine Secrets in Argumenten oder Logs, keine echten Projektnamen, Domains oder Pfade, No-Reply-Adresse.

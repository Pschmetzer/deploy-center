# Ideen, Runde 39

Aus dem Code gelesen (Stand nach Runde 38): Widgets, `shared/` und `scripts/`. Swift durch Lesen (kein Swift unter
Linux). Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für
eine spätere Runde.

## scripts

- [Bug|S] scripts/swiftstrings.py — `check-strings.py` prüft nur `L(…)`; die Widgets nehmen `w(…)`, ihre 158 Paare blieben ungeprüft → beide Aufrufe erkennen (alle Paare bestehen schon). Status: PR.
- [Bug|S] scripts/homebrew-formula.sh — die Homebrew-Formel legt `CHANGELOG.md` und `app/ShortcutSheet.swift` nicht neben `deploys`, also findet `deploys whatsnew` nichts lokal und `deploys shortcuts` bricht ab → beide mitinstallieren. Status: PR.
- [Bug|S] scripts/bump.sh — scheitert `jq` am Lockfile, ersetzt `mv` es trotzdem durch eine leere Datei → bei einem Fehler abbrechen und die halbe Datei löschen. Status: PR.
- [Bug|S] scripts/bump.sh — die Beispiel-Schleifen zerlegen Pfade an Leerzeichen (`for ex in $(grep -rl …)`) → `grep -Z` und `read -d ''`. Status: PR.
- [Info] scripts/check-size.sh — `app/MainWindow.swift` (2454 > 2400) und die Zahl der Abschaltungen (98 > 95) lassen `precheck` scheitern; beides kommt aus anderen Sessions, und eine höhere Grenze wäre eine Grenz-Änderung → aufteilen statt anheben. Status: offen.

## widgets

- [UX|S] widgets/MacLoadWidget.swift — „full in 1 days“ / „voll in 1 Tagen“ → Einzahl über `w.n`. Status: PR.
- [UX|S] widgets/ProblemWidgets.swift — Zahlen und Zeiten folgen der Systemsprache statt der Widget-Sprache, und „Stand von“ nennt kein Datum, wenn der Stand nicht von heute ist → `.environment(\.locale, w.locale)` und das Datum. Status: PR.
- [Bug|S] widgets — der erste Eintrag der Zeitleiste trägt die Zeit des Schnappschusses, nicht die des Laufs, also rechnet „vor x min“ ab dem falschen Punkt → Eintrag zur Laufzeit. Status: offen.

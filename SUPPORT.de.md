[English](SUPPORT.md) · **Deutsch**

# Hilfe bekommen

Deploy Center ist ein freies Projekt, das in der Freizeit gepflegt wird. So kommst du am schnellsten zu einer Antwort:

1. **Die Doku.** [FAQ](docs/FAQ.de.md), [Fehlersuche](docs/TROUBLESHOOTING.de.md) und die [CLI-Referenz](docs/CLI.de.md). Auf der Website: [deploycenter.app/de/docs](https://deploycenter.app/de/docs/).
2. **Das Werkzeug fragen.** `deploys doctor --text` nennt, was fehlt und wie es sich beheben lässt; `deploys explain <projekt>` sagt, warum ein Projekt als geändert gilt oder nicht.
3. **Ein Issue.** Das passende Formular unter [New issue](https://github.com/Pschmetzer/deploy-center/issues/new/choose) wählen. `deploys where --support` gibt einen Block mit Versionen und funktionierenden Logins aus, ohne Projektnamen und Schlüssel: ins Issue einfügen.
4. **Ein Sicherheitsproblem** geht privat an die [Security Advisories](https://github.com/Pschmetzer/deploy-center/security/advisories/new), nie in ein öffentliches Issue ([SECURITY.de.md](SECURITY.de.md)).

Bitte ersetze eigene Projektnamen, Domains und Team-IDs durch Platzhalter, bevor du etwas postest.

## Welche macOS-Versionen

Die App unterstützt das aktuelle macOS und das davor. Das Minimum steht als `MIN_OS` in `build.sh` (heute macOS 15). Es wird erst angehoben, wenn ein neues macOS etwa ein Jahr erschienen ist und die älteste Version keine Sicherheitsupdates von Apple mehr bekommt; die Release-Notizen kündigen es eine Version vorher an. `scripts/check-build.py` schlägt fehl, wenn README, FAQ, Website oder `Package.swift` ein anderes Minimum nennen. Die CLI `deploys` ist Bash und braucht kein macOS-Minimum außer bash 3.2.

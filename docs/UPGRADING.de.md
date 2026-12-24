# Aktualisieren

Worauf du nach einem Update achten solltest, das Neueste zuerst. Einstellungen, Schlüssel, Journal und Hintergrund-Jobs bleiben, wie
sie sind, solange hier nichts anderes steht: Sie liegen in `~/.config/deploys`, im Schlüsselbund und in `~/Library/LaunchAgents`, nicht
in der App. Alle Änderungen stehen im [Changelog](../CHANGELOG.md) (englisch).

## Vor und nach jedem Update

```bash
deploys config export settings.json   # auf Wunsch: deine Einstellungen in einer Datei, ohne Schlüssel
deploys doctor --text                 # danach: Werkzeuge, Logins und Einstellungsdateien, je eine Zeile
deploys jobs                          # jeder Hintergrund-Job, und ob er an ist
```

Die App aktualisiert sich selbst (**Nach Updates suchen …**), Homebrew mit `brew upgrade --cask --greedy deploy-center`, die CLI allein so,
wie du sie installiert hast (`deploys self-update --check` nennt den Befehl). Versionen darfst du überspringen. Zurück geht es mit einem älteren Release der CLI (`install.sh --version <x.y.z>`)
oder der älteren App von der [Releases-Seite](https://github.com/Pschmetzer/deploy-center/releases).

## Auf 0.18

- **Autofix läuft standardmäßig auf diesem Mac**, mit deinem lokalen `claude` statt in der Cloud. Das betrifft dich nur, wenn du Autofix nutzt; zurück zur Routine mit `deploys autofix engine cloud`.
- **Die PR-Pflege** (nur wenn du sie eingeschaltet hast) mergt in einem Durchgang mehrere Pull Requests derselben Basis nacheinander: `deploys prs set train off` schaltet das ab. Ein Pull Request, dessen Konflikt gelöst wurde, wartet erst auf einen grünen Vercel-Preview-Build, und der kostet Build-Minuten: `deploys prs set cloudTypecheck off`.
- **Der Opus-Sparmodus ist standardmäßig an**: Läuft der Claude-Verbrauch der Woche voraus, werden ruhende Desktop-Sitzungen auf Opus gebeten, Sonnet zu nehmen. Aus mit `deploys opus-saver off`.
- **Claude-Prüfungen nutzen standardmäßig Haiku**; nur Reparaturen nutzen Sonnet. Ein anderes Modell je Art von Lauf steht in `models.json` im Konfigurationsordner.

## Auf 0.17.1

- **`deploys prs check` prüft bis zu 50 Pull Requests in einem Build** statt 5. Eine alte Einstellung von 5 wird zu 50; `--batch <n>` wählt eine andere Zahl.

## Auf 0.14

- **0.13.0 gibt es nicht zum Herunterladen.** Die Änderungen stehen im Changelog unter dieser Nummer und kamen mit 0.14.0 heraus. Nimm `0.14.0`, wo du `0.13.0` festschreiben wolltest.

## Auf 0.12

- **`--when-green` wartet, bis die CI erscheint.** Ein Commit ohne Checks, der jünger als 90 Sekunden ist, gilt nicht mehr als grün; `DEPLOYS_CI_GRACE` setzt die Sekunden. Ein Repo ganz ohne CI wartet dann bis zu so lange.

## Auf 0.10

- **MCP:** Ein Client, der dich vor einem Deploy nicht fragen kann, wird abgelehnt. Claude Code kann fragen; für Claude Desktop setze `DEPLOYS_MCP_CONFIRM=client`.
- **Team-Modus:** Mit einer Beobachter-Liste und ohne GitHub-Login wird alles abgelehnt, was etwas ändert. Führe `gh auth login` aus; in GitHub Actions muss `GH_TOKEN` ein Token sein, das `/user` lesen darf, nicht `github.token`. Eine Freigabe zählt nur für den letzten Commit des Pull Requests.
- **Eine Installation ohne `lib/`** ändert nichts mehr, solange dieser Mac eine gemeinsame `deploy-center.json` nutzt. Installiere die CLI mit `install.sh` oder Homebrew, statt die eine Datei zu kopieren.
- **Die App fragt vor einem einzelnen Deploy.** Einstellungen → Deploy → „Vor einem Einzel-Deploy fragen“ schaltet das ab.

[English](README.md) · [Deutsch](README.de.md)

# Startdateien

Die Dateien, die ein Repo braucht, um mit Deploy Center ohne Mac zu arbeiten. Kopiere den ganzen
Ordner samt `.github/` in ein eigenes Repo. Der tägliche Zeitplan und der Kommentar am Pull Request sind
**aus**, bis du sie einschaltest: Dateien kopieren und Secrets anlegen deployt nichts. Der Abhängigkeits-Bot
ist davon unabhängig: seine Pull Requests können bei deinem Host Preview-Builds auslösen.

| Datei | Was sie tut |
|---|---|
| `deploy-center.json` | Die gemeinsamen Regeln für deine Projekte ([Teammodus](../../docs/TEAM.de.md)). Ersetze die erfundenen Namen durch deine, oder lösche die Datei, wenn du allein arbeitest. |
| `.github/workflows/daily-deploy.yml` | Deployt an jedem Werktag, was Commits hat, die nicht live sind. Von Hand gestartet zeigt er nur die Liste, außer du schaltest „dry run“ aus: dann deployt er, mit oder ohne `DAILY_DEPLOY`. |
| `.github/workflows/claude-pr-ship-check.yml` | Bei jedem Pull Request kommentiert Claude „What this ships“ ([so funktioniert es](../../docs/CLAUDE-IN-APP.de.md)). Er braucht deinen eigenen Anthropic-API-Schlüssel und kostet pro Lauf Geld. |
| `.github/dependabot.yml` oder `renovate.json` | Fasst Abhängigkeits-Updates zusammen, damit sie weniger Builds auslösen. Behalte eine Datei, lösche die andere. |

## Einschalten

1. Ändere die Projektnamen in `deploy-center.json`.
2. Lege die Secrets an, die oben in jedem Workflow stehen (**Settings → Secrets and variables → Actions**).
   Für den täglichen Deploy committe außerdem `deploys-config/vercel-repos.json`, wenn du Vercel nutzt.
3. Starte **Daily deploy** einmal von Hand mit „dry run“ und lies das Log.
4. Lege die Repository-Variable `DAILY_DEPLOY` mit dem Wert `true` an. Ab dann deployt der Zeitplan.
5. Für den Kommentar am Pull Request lege die Variable `SHIP_CHECK` mit dem Wert `true` an.

**Nach einem Rollback** auf deinem Mac setze `DAILY_DEPLOY` auf `false`. Der Runner weiß nichts von dem
Rollback und würde denselben Commit wieder deployen. Setze den Wert zurück auf `true`, sobald ein neuerer
Commit das Problem behebt.

Der tägliche Deploy passt in ein privates „Ops“-Repo, der Kommentar in das Repo deiner App. Lösche
den Workflow, den du nicht brauchst. Was getestet ist und was nicht: [Beispiele](../README.de.md).

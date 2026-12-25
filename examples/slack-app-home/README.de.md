# Slack App Home: was wartet

[English](README.md)

Der Home-Tab einer Slack-App listet die Projekte mit Commits, die noch nicht live sind. **Nur lesen:** er hat keinen Knopf
und kennt keinen Schlüssel eines Hosts, also kann aus Slack nichts deployt werden. Er ist nicht der Slash-Befehl: niemand
tippt etwas, die Liste steht da, wenn der Tab geöffnet wird.

Ein Cloudflare Worker kann `deploys` nicht ausführen. Deshalb schickt [`report.sh`](report.sh) die Liste von deinem
Rechner (Name, Plattform, Anzahl der Commits; keine Commit-Texte), und der Tab zeigt die letzte mit ihrem Alter.

## Einrichten

1. `cp wrangler.toml.example wrangler.toml`, den KV-Namespace anlegen (`npx wrangler kv namespace create WAITING`) und
   seine ID in die Datei schreiben.
2. In Slack eine App anlegen: **App Home** → Home-Tab einschalten; **OAuth & Permissions** → in den Workspace installieren
   (`views.publish` braucht keinen zusätzlichen Scope).
3. Die Geheimnisse setzen (`npx wrangler secret put NAME`, jedes fragt nach dem Wert):
   `SLACK_SIGNING_SECRET` und `SLACK_BOT_TOKEN` (aus der App), `REPORT_TOKEN` (ausgedacht: `openssl rand -hex 32`),
   `SLACK_USERS` (Mitglieds-IDs, die die Liste sehen dürfen, mit Komma getrennt; ohne das sieht sie niemand).
4. `npx wrangler deploy` (das veröffentlicht den Worker: dein Schritt, nichts hier tut es für dich).
5. **Event Subscriptions** → Request URL `https://<dein Worker>/slack/events`, Bot-Ereignis `app_home_opened`.
6. Die Meldung aus launchd oder cron laufen lassen:

```bash
APP_HOME_URL=https://<dein Worker> REPORT_TOKEN_FILE=~/.config/deploys/app-home-token examples/slack-app-home/report.sh
```

Hier geprüft: der Worker und `report.sh` mit Attrappen für Slack, KV und `deploys`
(`integrations/tests/slack-app-home.test.mjs`). Nicht geprüft: gegen einen echten Slack-Workspace oder ein Cloudflare-Konto.

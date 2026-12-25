# Slack App Home

[English](README.md)

Der Home-Tab deiner eigenen Slack-App zeigt, was fehlschlägt und was wartet (je bis zu 20 Projekte). Nur lesend: Er hat
keinen Knopf, und nichts in Slack kann einen Build, Deploy oder Rollback starten. `home.mjs` hat keine Abhängigkeiten
(Node 18 oder neuer) und läuft dort, wo `deploys` eingerichtet ist, weil es die CLI fragt (`deploys failing --json`,
`deploys changed --json`).

Getestet ist es gegen ein Ersatz-Slack und ein Ersatz-`deploys` (`integrations/tests/slack-home.test.mjs`), **nicht gegen
einen echten Slack-Workspace**. Melde bitte in einem Issue, was du findest.

## Einrichten

1. Lege eine Slack-App aus [manifest.yml](manifest.yml) an, mit deiner eigenen HTTPS-Adresse in `request_url`, und
   installiere sie.
2. Stelle deine HTTPS-Front (Tunnel oder Reverse Proxy) vor `127.0.0.1:8788`.
3. Starte den Server mit dem Signing Secret der App, ihrem Bot-Token und den Mitglieds-IDs, die die Liste sehen dürfen
   (Slack-Profil → ⋮ → Mitglieds-ID kopieren). Die beiden Geheimnisse gehören in den Schlüsselbund oder den
   Dienstverwalter, nicht in eine Datei im Repo:

   ```bash
   export SLACK_SIGNING_SECRET SLACK_BOT_TOKEN
   SLACK_ALLOWED_USERS=U0EXAMPLE1,U0EXAMPLE2 node examples/slack-home/home.mjs
   ```

4. Öffne die App in Slack und ihren Home-Tab. Konnte Slack die Adresse beim Anlegen nicht prüfen (der Server lief noch
   nicht), drücke unter Event Subscriptions auf "Retry".

| Variable | Bedeutung |
|---|---|
| `SLACK_SIGNING_SECRET` | nötig; jede Anfrage muss Slacks Signatur tragen und jünger als fünf Minuten sein |
| `SLACK_BOT_TOKEN` | nötig; nur für `views.publish` |
| `SLACK_ALLOWED_USERS` | nötig; Mitglieds-IDs. Alle anderen sehen kein Projekt, nur wie sie dazukommen |
| `PORT` | 8788; der Server lauscht nur auf `127.0.0.1` |
| `DEPLOYS` | die CLI, sonst `deploys` |
| `HOME_TIMEOUT` | Sekunden für die CLI, sonst 60 |

Eine Liste, die die CLI nicht lesen konnte, steht als "Unknown" da, nie als leer. Wer den Tab innerhalb von 30 Sekunden
erneut öffnet, sieht dieselbe Antwort.

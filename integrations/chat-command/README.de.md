# Slash-Befehl für Slack

[English](README.md)

`/deploy status` im Chat: was baut, was gescheitert ist, was wartet. Ein Beispiel für einen eigenen Server; Deploy Center hat
keinen. **Es liest nur** und antwortet nur den Personen, Kanälen oder Workspaces auf deiner Liste. Nichts aus dem Chat Getippte kann einen Deploy starten, und die Antwort sieht nur, wer gefragt hat.

| Getippt | Führt aus |
|---|---|
| `/deploy` oder `/deploy status` | `deploys status` |
| `/deploy waiting` | `deploys changed` |
| `/deploy failing` | `deploys failing` |
| `/deploy why <projekt>` | `deploys why <projekt>`, für einen Namen (oder `platform:name`), den `deploys list` zeigt |

## Einrichten

1. Ein Rechner mit Node 22 und eingerichtetem `deploys` (dessen Schlüssel werden benutzt).
2. In Slack: eine App anlegen, einen Slash-Befehl `/deploy` mit deiner Adresse als Request URL hinzufügen, im Workspace installieren.
3. Mit dem Signing Secret der App und `SLACK_ALLOWED_IDS` in der Umgebung starten, das Secret nie auf der Befehlszeile:
   `node integrations/chat-command/slash.mjs`. `SLACK_ALLOWED_IDS` enthält Nutzer-, Kanal- oder Team-IDs, durch Komma oder
   Leerzeichen getrennt. Ohne eine bekommt niemand eine Antwort; wer fragt, erfährt die eigene Nutzer-ID. Eine Team-ID
   gibt den ganzen Workspace frei, auch Gäste.
4. HTTPS davorsetzen (Caddy, nginx, ein Tunnel): Das Skript selbst hört nur auf `127.0.0.1`.

Eine Anfrage ohne Slacks Signatur oder älter als fünf Minuten wird abgelehnt. Die Antwort geht nur an `hooks.slack.com`.
Wenn nicht alles gelesen werden konnte, beginnt die Antwort mit "Incomplete". Lehnt Slack die Antwort ab oder nimmt sie
nicht innerhalb von 10 Sekunden an, steht das im Log des Servers.

Umgebung: `SLACK_SIGNING_SECRET` (nötig), `SLACK_ALLOWED_IDS`, `PORT` (8787), `DEPLOYS` (Pfad des CLI), `SLASH_TIMEOUT` in Sekunden (60).

Microsoft Teams signiert anders und ist nicht abgedeckt.

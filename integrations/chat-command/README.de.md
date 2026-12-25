# Slash-Befehl für Slack

[English](README.md)

`/deploy status` im Chat: was baut, was gescheitert ist, was wartet. Ein Beispiel für einen eigenen Server; Deploy Center hat
keinen. **Es liest nur.** Kein Wort aus dem Chat kann einen Deploy starten, und die Antwort sieht nur, wer gefragt hat.

| Getippt | Führt aus |
|---|---|
| `/deploy` oder `/deploy status` | `deploys status` |
| `/deploy waiting` | `deploys changed` |
| `/deploy failing` | `deploys failing` |

## Einrichten

1. Ein Rechner mit Node 22 und eingerichtetem `deploys` (dessen Schlüssel werden benutzt).
2. In Slack: eine App anlegen, einen Slash-Befehl `/deploy` mit deiner Adresse als Request URL hinzufügen, im Workspace installieren.
3. Mit dem Signing Secret der App in der Umgebung starten, nie auf der Befehlszeile: `node integrations/chat-command/slash.mjs`.
4. HTTPS davorsetzen (Caddy, nginx, ein Tunnel): Das Skript selbst hört nur auf `127.0.0.1`.

Eine Anfrage ohne Slacks Signatur oder älter als fünf Minuten wird abgelehnt. Die Antwort geht nur an `hooks.slack.com`.

Umgebung: `SLACK_SIGNING_SECRET` (nötig), `PORT` (8787), `DEPLOYS` (Pfad des CLI), `SLASH_TIMEOUT` in Sekunden (60).

Microsoft Teams signiert anders und ist nicht abgedeckt.

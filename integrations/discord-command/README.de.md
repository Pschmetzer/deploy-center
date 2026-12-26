# Discord-Slash-Befehl

[English](README.md)

`/waiting` im Chat: was gemergt und noch nicht live ist. Ein Beispiel für deinen eigenen Server; Deploy Center hat keinen.
**Es liest nur.** Nichts im Chat Getippte kann einen Deploy starten, und nur wer fragt, sieht die Antwort.

| Getippt | Führt aus |
|---|---|
| `/waiting` | `deploys changed` |
| `/failing` | `deploys failing` |
| `/status` | `deploys status` |
| `/why <projekt>` | `deploys why <projekt>`, für einen Namen (oder `platform:name`), den `deploys list` zeigt |

## Einrichten

1. Ein Rechner mit Node 22 und eingerichtetem `deploys` (seine Schlüssel werden benutzt).
2. Im Discord-Entwicklerportal eine Anwendung anlegen. Application-ID und Public Key notieren, ein Bot-Token anlegen.
3. Die Befehle einmal anmelden (nach einem Update mit neuem Befehl erneut), mit `DISCORD_APP_ID` und `DISCORD_BOT_TOKEN` in der Umgebung:
   `node integrations/discord-command/discord.mjs --register`. Dann die App im Server installieren
   (OAuth2-URL mit dem Scope `applications.commands`).
4. Mit `DISCORD_PUBLIC_KEY` und `DISCORD_ALLOWED_IDS` in der Umgebung starten:
   `node integrations/discord-command/discord.mjs`. Die IDs sind Nutzer-, Kanal- oder Server-IDs, mit Komma oder
   Leerzeichen getrennt. Ohne eine ID bekommt niemand eine Antwort.
5. HTTPS davorschalten (Caddy, nginx, ein Tunnel): das Skript selbst hört nur auf `127.0.0.1`. Diese Adresse als
   „Interactions Endpoint URL“ der Anwendung eintragen. Discord prüft sie sofort, das Skript muss also laufen.

Eine Anfrage ohne Discords Signatur oder älter als fünf Minuten wird abgelehnt. Das Bot-Token braucht nur die Anmeldung.

Umgebung: `DISCORD_PUBLIC_KEY` (nötig), `DISCORD_ALLOWED_IDS`, `PORT` (8788), `DEPLOYS` (Pfad der CLI),
`SLASH_TIMEOUT` in Sekunden (60).

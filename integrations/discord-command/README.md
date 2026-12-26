# Discord slash command

[Deutsch](README.de.md)

`/waiting` in a chat: what is merged and not live yet. An example to run on a server of yours; Deploy Center has none.
**It only reads.** Nothing typed in the chat can start a deploy, and only the person who asked sees the answer.

| Typed | Runs |
|---|---|
| `/waiting` | `deploys changed` |
| `/failing` | `deploys failing` |
| `/status` | `deploys status` |
| `/why <project>` | `deploys why <project>`, for a name (or `platform:name`) that `deploys list` shows |

## Set up

1. A machine with Node 22 and `deploys` set up (its keys are the ones used).
2. In the Discord developer portal: create an application. Note its application id and public key, and add a bot token.
3. Register the commands once (again after an update that adds one), with `DISCORD_APP_ID` and `DISCORD_BOT_TOKEN` in the environment:
   `node integrations/discord-command/discord.mjs --register`. Then install the app in your server
   (OAuth2 URL with the scope `applications.commands`).
4. Start it with `DISCORD_PUBLIC_KEY` and `DISCORD_ALLOWED_IDS` in the environment:
   `node integrations/discord-command/discord.mjs`. The ids are user, channel or server ids, separated by commas or
   spaces. Without one, nobody gets an answer.
5. Put HTTPS in front (Caddy, nginx, a tunnel): the script itself listens on `127.0.0.1` only. Enter that address as
   the application's "Interactions Endpoint URL". Discord checks it at once, so the script has to run.

A request without Discord's signature, or older than five minutes, is refused. The bot token is only needed to register.

Env: `DISCORD_PUBLIC_KEY` (required), `DISCORD_ALLOWED_IDS`, `PORT` (8788), `DEPLOYS` (path of the CLI),
`SLASH_TIMEOUT` in seconds (60).

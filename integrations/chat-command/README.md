# Slack slash command

[Deutsch](README.de.md)

`/deploy status` in a chat: what builds, what failed, what waits. An example to run on a server of yours; Deploy Center has
none. **It only reads,** and it answers only the people, channels or workspaces you list. Nothing typed in the chat can start a deploy, and only the person who asked sees the answer.

| Typed | Runs |
|---|---|
| `/deploy` or `/deploy status` | `deploys status` |
| `/deploy waiting` | `deploys changed` |
| `/deploy failing` | `deploys failing` |
| `/deploy why <project>` | `deploys why <project>`, for a name (or `platform:name`) that `deploys list` shows |

## Set up

1. A machine with Node 22 and `deploys` set up (its keys are the ones used).
2. In Slack: create an app, add a slash command `/deploy` with your address as the request URL, install it in your workspace.
3. Start it with the app's signing secret and `SLACK_ALLOWED_IDS` in the environment, never the secret on the command line:
   `node integrations/chat-command/slash.mjs`. `SLACK_ALLOWED_IDS` holds user, channel or team ids, separated by commas
   or spaces. Without one nobody gets an answer; whoever asks is told their own user id. A team id lists everyone in the
   workspace, guests too.
4. Put HTTPS in front (Caddy, nginx, a tunnel): the script itself listens on `127.0.0.1` only.

A request without Slack's signature, or older than five minutes, is refused. The answer goes only to `hooks.slack.com`.
When not everything could be read, the answer starts with "Incomplete". An answer Slack refuses, or does not take
within 10 seconds, is logged on the server.

Env: `SLACK_SIGNING_SECRET` (required), `SLACK_ALLOWED_IDS`, `PORT` (8787), `DEPLOYS` (path of the CLI), `SLASH_TIMEOUT` in seconds (60).

Microsoft Teams signs its requests in another way and is not covered.

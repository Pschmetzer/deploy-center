# Slack slash command

[Deutsch](README.de.md)

`/deploy status` in a chat: what builds, what failed, what waits. An example to run on a server of yours; Deploy Center has
none. **It only reads.** No word typed in the chat can start a deploy, and only the person who asked sees the answer.

| Typed | Runs |
|---|---|
| `/deploy` or `/deploy status` | `deploys status` |
| `/deploy waiting` | `deploys changed` |
| `/deploy failing` | `deploys failing` |

## Set up

1. A machine with Node 22 and `deploys` set up (its keys are the ones used).
2. In Slack: create an app, add a slash command `/deploy` with your address as the request URL, install it in your workspace.
3. Start it with the app's signing secret in the environment, never on the command line: `node integrations/chat-command/slash.mjs`.
4. Put HTTPS in front (Caddy, nginx, a tunnel): the script itself listens on `127.0.0.1` only.

A request without Slack's signature, or older than five minutes, is refused. The answer goes only to `hooks.slack.com`.

Env: `SLACK_SIGNING_SECRET` (required), `PORT` (8787), `DEPLOYS` (path of the CLI), `SLASH_TIMEOUT` in seconds (60).

Microsoft Teams signs its requests in another way and is not covered.

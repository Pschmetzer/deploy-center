# Slack App Home

[Deutsch](README.de.md)

The Home tab of your own Slack app shows what fails and what waits (up to 20 projects each). Read-only: it has no
button, and nothing in Slack can start a build, a deploy or a rollback. `home.mjs` has no dependencies (Node 18 or newer)
and runs where `deploys` is set up, because it asks the CLI (`deploys failing --json`, `deploys changed --json`).

It is tested against a stand-in Slack and a stand-in `deploys` (`integrations/tests/slack-home.test.mjs`), **not against a
real Slack workspace**. Please report what you find in an issue.

## Set up

1. Create a Slack app from [manifest.yml](manifest.yml), with your own HTTPS address in `request_url`, and install it.
2. Put your HTTPS front (a tunnel or a reverse proxy) before `127.0.0.1:8788`.
3. Start the server with the app's signing secret, its bot token and the member IDs that may see the list
   (Slack profile → ⋮ → Copy member ID). Keep the two secrets in your keychain or your service manager, not in a file
   of the repo:

   ```bash
   export SLACK_SIGNING_SECRET SLACK_BOT_TOKEN
   SLACK_ALLOWED_USERS=U0EXAMPLE1,U0EXAMPLE2 node examples/slack-home/home.mjs
   ```

4. Open the app in Slack and its Home tab. If Slack could not check the address while you created the app (the server
   was not running yet), press "Retry" under Event Subscriptions.

| Variable | Meaning |
|---|---|
| `SLACK_SIGNING_SECRET` | required; every request must carry Slack's signature and be younger than five minutes |
| `SLACK_BOT_TOKEN` | required; used only for `views.publish` |
| `SLACK_ALLOWED_USERS` | required; member IDs. Anyone else sees no project, only how to be added |
| `PORT` | 8788; the server listens on `127.0.0.1` only |
| `DEPLOYS` | the CLI, default `deploys` |
| `HOME_TIMEOUT` | seconds for the CLI, default 60 |

A list the CLI could not read is shown as "Unknown", never as empty. Opening the tab again within 30 seconds shows the
same answer.

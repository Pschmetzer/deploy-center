# Slack App Home: what waits

[Deutsch](README.de.md)

The Home tab of a Slack app lists the projects with commits that are not live yet. **Read-only:** it has no button and
knows no key of any host, so nothing in Slack can deploy. It is not the slash command: nobody types anything, the list
is there when the tab is opened.

A Cloudflare Worker cannot run `deploys`. So [`report.sh`](report.sh) on your computer sends the list (name, platform,
commit count; no commit messages), and the tab shows the last one with its age.

## Set it up

1. `cp wrangler.toml.example wrangler.toml`, create the KV namespace (`npx wrangler kv namespace create WAITING`) and
   put its id in the file.
2. In Slack, create an app: **App Home** → turn the Home tab on; **OAuth & Permissions** → install it to the workspace
   (`views.publish` needs no extra scope).
3. Set the secrets (`npx wrangler secret put NAME`, each asks for the value):
   `SLACK_SIGNING_SECRET` and `SLACK_BOT_TOKEN` (from the app), `REPORT_TOKEN` (make one up: `openssl rand -hex 32`),
   `SLACK_USERS` (member IDs that may see the list, comma-separated; without it nobody sees it).
4. `npx wrangler deploy` (this publishes the worker: your step, nothing here does it for you).
5. **Event Subscriptions** → Request URL `https://<your worker>/slack/events`, bot event `app_home_opened`.
6. Run the report from launchd or cron:

```bash
APP_HOME_URL=https://<your worker> REPORT_TOKEN_FILE=~/.config/deploys/app-home-token examples/slack-app-home/report.sh
```

Tested here: the worker and `report.sh` with stand-ins for Slack, KV and `deploys`
(`integrations/tests/slack-app-home.test.mjs`). Not tested: against a real Slack workspace or Cloudflare account.

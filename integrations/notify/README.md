# Daily summary

[Deutsch](README.de.md)

The script posts one message to one webhook. It deploys nothing.
A walk-through with examples: [Send each deploy to Slack, Discord, Teams or ntfy](https://deploycenter.app/guides/send-each-deploy-to-slack-discord-teams-or-ntfy/).

```
Deploy Center, 2026-11-10 (UTC)
Live today (1): site
Waiting (2): app-web (4 commits), api
Failed (1): api
```

"Failed" appears only when a newest build failed. Projects left out with `deploys ignore` do not
count as waiting. When `deploys` cannot be read at all, nothing is posted and the script exits 1,
so a broken setup never looks like "nothing waiting".

```bash
export DEPLOYS_NOTIFY_URL='https://hooks.slack.com/services/…'   # keep it secret
integrations/notify/notify.sh
integrations/notify/notify.sh --dry-run                          # print instead of posting
integrations/notify/notify.sh --test                             # one test message per target: ok or failed
integrations/notify/notify.sh list.json --dry-run                # options may stand before or after the list
integrations/notify/notify.sh --link https://status.example.com  # a button (or a link line) to your status page
```

**One deploy as a rich message.** `--event <event.json|->` posts one finished deploy instead of the daily
summary: Slack blocks (header, facts, a context line, a button), a Discord embed (colored by status, never
pings) or a Microsoft Teams Adaptive Card (facts and an `Action.OpenUrl` button); every other format gets the
same facts as text. The event is JSON, `project` and `status` are required:

```json
{"project": "web", "status": "failed", "platform": "vercel", "duration": 125, "commit": "abc1234", "by": "dev-one", "url": "https://status.example.com/web"}
```

`by` (optional) is who started the deploy, a login or a name; it shows as "Started by" in every format.
A `live` event may carry `prs` (`[{"n": 12, "title": "New cart"}]`): every format lists them under "Now live", 10 at
most, then "+N more"; with `"prsPartial": true` it says the list is incomplete. `watch.sh` takes them from the journal.

`status` is `live`, `failed`, `building`, `rolledback` or `forced`; `duration` is in seconds ("2 min 05 s"); `url` (https
only) or `--link` becomes the button. A `live` or `failed` message carries a rollback hint: the commands to look
at first (`deploys history web`, then `deploys rollback web --yes`) and the line "This message rolls nothing
back." Nothing is rolled back or deployed by posting it. A failed event sets ntfy's priority to high. A bad
event (a name that is no project name, an unknown status, a link that is not https) is refused with a message.
`DEPLOYS_LANG=de` for German. `--dry-run` prints the body instead of posting. `--test` sends a short test message to every target (no `deploys` call) and says `ok` or `failed` for each, named by format and host only, never the URL.

## Each deploy as it ends: `watch.sh`

`notify.sh --event` posts one deploy you describe. `watch.sh` finds them itself: run it every few minutes and it
posts each deploy that ended since its last run, from the journal the Mac app and `deploys` write (`live`, `failed`,
`rollback`; `DEPLOYS_JOURNAL` names another file). The first run only remembers where the journal ends, so turning it
on never sends the past; a line older than a day is never sent. It deploys nothing.

```bash
integrations/notify/watch.sh             # posts what is new (launchd or cron, every 5 minutes)
integrations/notify/watch.sh --dry-run   # what it would post; remembers nothing
integrations/notify/watch.sh --journal <file> --routes <file> --state <file>   # another journal, routes file or state file
```

`--journal` reads another journal (as `DEPLOYS_JOURNAL`), `--routes` another routes file (as `DEPLOYS_NOTIFY_ROUTES`),
and `--state` keeps where it stopped in another file, for two watchers side by side.

Three or more deploys in one run (a burst) come as one list instead of three messages (`DEPLOYS_NOTIFY_BURST`, 2 or
more). PagerDuty never gets a list: every deploy is sent on its own, so each one opens or resolves its incident.
Without a routes file every message goes to the targets above (`DEPLOYS_NOTIFY_URL`, `_URLS`, `_URL_FILE`).

**Routes and quiet hours.** `~/.config/deploys/notify-routes.json` (or `DEPLOYS_NOTIFY_ROUTES`) says which projects
and events go where. It names environment *variables* that hold the URLs, never a URL, so the file holds no secret:

```json
{"routes": [
   {"to": "OPS_CHAT_URL", "projects": ["api", "web-*"], "events": ["failed", "rolledback"]},
   {"to": "TEAM_MAIL_URL", "format": "email"},
   {"to": "DEPLOYS_NOTIFY_URL"}],
 "quiet": {"from": "22:00", "to": "07:00", "except": ["failed"]}}
```

Every route that matches gets the message. `projects` are names, `*` matches any text (left out: all); `events` are
`live`, `failed`, `rolledback` (left out: all); `format` picks one of the formats below for that route. In the quiet
hours (the clock of `DEPLOYS_NOTIFY_TZ`, else `DEPLOYS_TZ`, else UTC) a message whose event is not in `except` waits
and comes after they end, grouped like a burst. A route may have its own `"quiet"`, or `"quiet": null` for none.
A bad file is refused with the reason, before anything is posted.
A message that reached none of its route's targets (a hook down, a route's variable not set) is kept and tried
again at each run, for up to a day; one that reached some targets is not sent to them again. Messages held for a
route that was changed or removed are dropped, and the run says how many, rather than sent to another route.

**Failed twice, and much slower.** Two more events a route can pick, beside `live`, `failed` and `rolledback`:

- `failed-twice`: a project failed again after a failure. The message has the fact "In a row: 3 failures".
- `slower`: a build took more than `DEPLOYS_NOTIFY_SLOWER` percent (default 40; `0` is off) longer than usual, the
  same test as `deploys slowbuilds` (the median of the older timed builds of the last 30 days, at least 4 of them).
  The message has the fact "Usually: 1 min 40 s (+100 %, slower)".

A route with `"events": ["failed-twice", "slower"]` sends only those, for example to the person on call; in `except`
they come through the quiet hours.

**A reminder of what waits.** `DEPLOYS_NOTIFY_REMIND_HOURS=24` sends one message (event `waiting`) for each project
whose commits have waited longer than 24 hours, with the hours and the number of commits. It asks `deploys changed`
at most once an hour, and reminds of a project once: again only after it went live and then waits anew. Off by
default. When `deploys changed` cannot be read, it says so and reminds of nothing that time.

**Escalation.** `DEPLOYS_NOTIFY_ESCALATE_AFTER=30` posts a failure once more when the project's newest result is still
that failure 30 minutes later, with "Still failing after 31 min" and the alert `escalated`: a route with
`"events": ["escalated"]` sends only these, for example to the person on call. Once per failure; off by default.

**Forced deploys.** A deploy that passed a closed window or a budget with `--force "why"` (in the app: the reason
dialog) is posted with who started it and the fact "Forced: …", the gate and the reason as the journal has them, keys
masked. It is on by default. A forced deploy the app followed to live or failed is that message (`live` or `failed`)
with the alert `forced`; one started in the terminal is only known to have been started (status `forced`). A route with
`"events": ["forced"]` sends just these.

**Owners.** A project with an owner in `owners.json` (`deploys owners set shop team-web`) carries the fact "Owner" in each message, so the right person sees it is theirs.

**A deploy that waits for approval.** When `deploys` refuses a production deploy for missing approvals (the
two-person rule of [docs/TEAM.md](../../docs/TEAM.md)), the journal says so, and `watch.sh` posts it as event
`approval`: "shop-web waits for approval", with "Approvals: 0 of 2", the commit, who tried, and the pull request to
approve as the button. Each commit is asked for once a day, however often it is tried. A route with
`"events": ["approval"]` sends these to the people who approve. Nothing is deployed by it; after the approval, a
person starts the deploy.

**Only when something changed.** `--only-changes` posts the summary only when it differs from the last one
posted (the date line aside; a hash per target in `notify-last.json` in the config folder, so a dead webhook
is tried again while the others stay quiet), for a cron every 30 minutes.
A failed newest build is named under "Failed" for `DEPLOYS_NOTIFY_FAILED_DAYS` days (default 7), not forever.

**The weekly digest.** `--digest` posts `deploys digest` instead: deploys and failures of the last days, the
projects, the latest failures, who is on call and the savings, to the same targets and formats.

```bash
integrations/notify/notify.sh --digest                       # the last 7 days, every Monday by cron or launchd
integrations/notify/notify.sh --digest --days 1 --no-savings # a daily one, without asking GitHub and the hosts
integrations/notify/notify.sh --digest --quiet-when-empty    # nothing for a week without a journal line
```

When `deploys digest` cannot answer, nothing is posted and the exit code is 1.

**Asking for an approval.** `--ask <project>` posts what a production deploy still needs (`deploys team ask`, see
[docs/TEAM.md](../../docs/TEAM.md)): the commit, how many approvals it has and needs, who asks, and the pull request
to approve as the button. Nothing is posted when the approvals are there; nothing is ever deployed by it.

```bash
integrations/notify/notify.sh --ask shop-web
```

**More than one target.** `DEPLOYS_NOTIFY_URLS` takes several URLs separated by commas (Slack and ntfy at
once); one that fails does not stop the others, and the exit code is 1 if any failed.
**Keep the URL out of a plist or crontab.** `DEPLOYS_NOTIFY_URL_FILE` names a file (`chmod 600`) whose first
line is the URL; a file that group or others can read is refused. With no URL variable set, the file
`deploys notify` uses (`notify-webhook` in the config folder, `plain` on its second line for ntfy) is used. **Rotate a signing secret without an
outage:** besides `DEPLOYS_NOTIFY_SECRET` set `DEPLOYS_NOTIFY_SECRET_PREV` (the old one) and
`DEPLOYS_NOTIFY_KEY_ID`: the post then carries `X-Deploy-Center-Signature` (new), `X-Deploy-Center-Signature-Previous`
(old) and `X-Deploy-Center-Key-Id`, and the receiver accepts either until the old secret is dropped.
A signed post also carries `X-Deploy-Center-Delivery` (one id per message, the same on retries) and
`X-Deploy-Center-Event` (`summary` or `deploy`), so a receiver can drop a message it already has.

The format is guessed from the host. To choose it yourself, set `DEPLOYS_NOTIFY_FORMAT`.

| Format | Host | Sent as |
|---|---|---|
| `discord` | discord.com | `{"content": …}`, with mentions off (`allowed_mentions`) |
| `telegram` | api.telegram.org | `{"text": …}`. Put the chat in the URL: `…/bot<token>/sendMessage?chat_id=<id>` |
| `ntfy` | ntfy.sh, ntfy.* | plain text |
| `teams` | *.webhook.office.com, *.logic.azure.com, Power Automate | An Adaptive Card. Make the URL in Teams with the workflow "Post to a channel when a webhook request is received". |
| `googlechat` | chat.googleapis.com | `{"text": …}`, the link as `<url\|label>` |
| `matrix` | (set `DEPLOYS_NOTIFY_FORMAT=matrix`) | `{"text": …, "username": …}` for a [matrix-hookshot](https://github.com/matrix-org/matrix-hookshot) generic webhook |
| `custom` | never guessed: set `DEPLOYS_NOTIFY_FORMAT=custom` | Your own body for Opsgenie or a Lambda: `DEPLOYS_NOTIFY_TEMPLATE` is a jq program whose input is `{text, url, label}` and whose output is the JSON body, e.g. `{summary: .text}`. |
| `pushover` | api.pushover.net | JSON with your keys from `DEPLOYS_PUSHOVER_TOKEN` (the app) and `DEPLOYS_PUSHOVER_USER`. URL: `https://api.pushover.net/1/messages.json` |
| `email` | an `smtps://` or `smtp://` URL | A plain-text e-mail, see below. |
| `gotify` | a URL ending in `/message?token=…` | `{"title", "message", "extras"}`; a tap opens the link. Self-hosted [Gotify](https://gotify.net): `https://gotify.example.com/message?token=<app token>`, or the URL without the token and the token in `DEPLOYS_NOTIFY_TOKEN` (sent as `X-Gotify-Key`, on stdin). `DEPLOYS_NOTIFY_PRIORITY` takes ntfy's names (`high` is 8) or `0`–`10`. |
| `webex` | webexapis.com | `{"text": …}` for a Webex incoming webhook (`https://webexapis.com/v1/webhooks/incoming/<id>`). Plain text, so a name cannot add a mention or a link. |
| `feishu` | open.feishu.cn, open.larksuite.com | A text message for a Feishu or Lark custom bot (`…/open-apis/bot/v2/hook/<id>`). They answer HTTP 200 even when they refuse (a missing keyword, a required signature): a `code` other than 0 counts as failed and is shown. Signature checking ("sign") is not supported: use a keyword or an IP list. |
| `dingtalk` | oapi.dingtalk.com | A text message for a DingTalk custom robot (`…/robot/send?access_token=<token>`), nobody @-mentioned. An `errcode` other than 0 counts as failed. Signing ("加签") is not supported: use a keyword or an IP list. |
| `wecom` | qyapi.weixin.qq.com | A text message for a WeCom group robot (`…/cgi-bin/webhook/send?key=<key>`), cut to 2000 bytes. An `errcode` other than 0 counts as failed. |
| `mattermost` | never guessed: set `DEPLOYS_NOTIFY_FORMAT=mattermost` | A message attachment with the link as its title. `@` mentions do not ping. Without this setting a Mattermost hook gets the Slack format, which it also reads. |
| `zulip` | a URL with `/api/v1/external/slack_incoming` | Plain text for Zulip's Slack-compatible hook (`…?api_key=<key>&stream=<name>`), nobody @-mentioned. |
| `line` | api.line.me | LINE Messaging API: `…/v2/bot/message/broadcast` (every follower), or `…/push` with `DEPLOYS_LINE_TO`. The channel access token goes in `DEPLOYS_NOTIFY_TOKEN`. |
| `signal` | a URL ending in `/v2/send` | A message through your own [signal-cli-rest-api](https://github.com/bbernhard/signal-cli-rest-api) server (`https://signal.example.com/v2/send`). `DEPLOYS_SIGNAL_NUMBER` is the account (`+491701234567`), `DEPLOYS_SIGNAL_RECIPIENTS` the numbers or `group.<id>` to send to, comma-separated. The numbers are added at sending, so `--dry-run` does not print them. In your own network over `http://`, list the host in `DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS`. |
| `bark` | api.day.app | A push to the [Bark](https://github.com/Finb/Bark) iOS app: `https://api.day.app/<device key>` (the key is a secret: it goes to curl on stdin). A tap opens the link. `DEPLOYS_NOTIFY_PRIORITY` `high`/`urgent` is a time-sensitive push, `min`/`low` a passive one. Your own bark-server: set `DEPLOYS_NOTIFY_FORMAT=bark`. |
| `wecom` | qyapi.weixin.qq.com | A text message for a WeCom group robot (`…/cgi-bin/webhook/send?key=<key>`). An `errcode` other than 0 counts as failed. WeCom takes 2048 bytes: a longer text is cut. |
| `line` | api.line.me | A push message through the LINE Messaging API: `https://api.line.me/v2/bot/message/push`, the channel access token in `DEPLOYS_NOTIFY_TOKEN` (on stdin) and the receiver's id in `DEPLOYS_LINE_TO` (a user, group or room: `U`, `C` or `R` and 32 characters). LINE counts pushes against the plan of the account. |
| `mattermost` | never guessed: set `DEPLOYS_NOTIFY_FORMAT=mattermost` | An attachment for a Mattermost incoming webhook, its title links to the page. `@all`, `@channel` and `@here` in a text call nobody. |
| `zulip` | a path `/api/v1/external/slack_incoming` | A text for Zulip's Slack-compatible webhook (`https://chat.example.com/api/v1/external/slack_incoming?api_key=<key>&stream=deploys`). `@**all**` in a text calls nobody. |
| `pagerduty` | events.pagerduty.com | [PagerDuty Events API v2](https://developer.pagerduty.com/docs/events-api-v2/overview/): `https://events.pagerduty.com/v2/enqueue` (or `events.eu.pagerduty.com`) with the integration key in `DEPLOYS_PAGERDUTY_KEY` (added when sending, never printed by `--dry-run`). With `--event` and `watch.sh`, a failed deploy opens one incident per project (severity error) and the next live or rolled-back deploy resolves it; building, waiting and texts are separate info events: add an event rule in PagerDuty that suppresses severity info if they should not page anyone. |
| `slack` | anything else | `{"text": …}`, with Block Kit blocks when there is a link. Slack and most compatible hooks. |
| `plain` | never guessed: set `DEPLOYS_NOTIFY_FORMAT=plain` | `{"text": …}` and nothing else, no blocks: for a Rocket.Chat or other hook that dislikes Slack's blocks. |
| `json` | never guessed: set `DEPLOYS_NOTIFY_FORMAT=json` | One stable shape for Zapier (Webhooks by Zapier, Catch Hook), Make (Custom webhook), n8n (Webhook node), IFTTT or a receiver of your own: `{"schema": 1, "event": "deploy", "at": …, "text": …, "url": …, "project": …, "status": "failed", …}`, or `"event": "summary"` with the text only. The keys are always English and listed in [event.schema.json](event.schema.json). For n8n, import [examples/n8n-deploy-events.json](examples/n8n-deploy-events.json): it splits failed deploys from the rest. |

ntfy also takes `DEPLOYS_NOTIFY_PRIORITY` (`1`–`5`, or `min`, `low`, `default`, `high`, `urgent`),
`DEPLOYS_NOTIFY_TAGS` (`rocket,warning`) and `DEPLOYS_NOTIFY_TOKEN`, an access token for a protected
topic; the token goes to curl on stdin like the URL.

**E-mail.** Give an SMTP URL with the login in it, and the addresses:

```bash
export DEPLOYS_NOTIFY_URL='smtps://user:password@smtp.example.com:465'   # a secret, like a webhook URL
export DEPLOYS_NOTIFY_MAIL_FROM='deploys@example.com'
export DEPLOYS_NOTIFY_MAIL_TO='dev-one@example.com, dev-two@example.com'
```

`smtps://` is TLS from the start; `smtp://` (port 587) must switch to TLS with STARTTLS or nothing is sent,
except to a relay on this machine (`smtp://localhost`). The URL, the sender and the recipients go to curl on
stdin, never on its command line. The subject is the first line of the message. Addresses are plain
(`name@example.com`, no display names), at most 20 recipients. Percent-encode a `@` or `:` in the password.

The URL goes to curl on stdin, so it never appears in the process list. It must be `https://` (`http://` only for localhost).
curl gives up after 20 seconds; a 408, 429 or 5xx, or no connection, is tried three more times (never after a
timeout once the message was sent, so nothing arrives twice); a text over Discord's or
Telegram's limit is cut with a note. "Today" is the UTC day, or the day in `DEPLOYS_NOTIFY_TZ`
(for example `Europe/Berlin`), else in `DEPLOYS_TZ`, which the digest uses too. A zone name that
is not one is refused.

To send it every day, schedule the script with launchd or cron, or in CI with the Docker image.

Not tested yet: a real post to each service. The payloads are checked with `--dry-run` and with a
stand-in curl.
All add-ons at a glance: [what is tested](../README.md#what-is-tested-and-what-is-not).
## More settings

| Variable | Meaning |
| --- | --- |
| `DEPLOYS_NOTIFY_FAILED_DAYS` | how many days a failed newest build is named under "Failed" (default 7) |
| `DEPLOYS_NOTIFY_LINK` | the link of the "Open" button and line (same as `--link`): `https://` only, no quotes or spaces |
| `DEPLOYS_NOTIFY_LOCK_MINUTES` | `watch.sh`: a lock older than this (default 60) is taken over even when its pid is alive (after a crash or reboot the pid can belong to another process) |
| `DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS` | comma-separated host names that may be reached over `http://` (a ntfy or Matrix server in your own network); `localhost` always may |

A rejected post prints the first line of the answer (Slack's `invalid_blocks`, a Discord JSON error), shortened and without anything that looks like a token. A zone name in `DEPLOYS_NOTIFY_TZ` that this machine does not know is refused instead of reading the clock as UTC. ntfy messages also carry a `Click` header: a tap opens the link.

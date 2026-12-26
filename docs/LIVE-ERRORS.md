# Live errors: what breaks on the running sites

`deploys live-errors` collects what goes wrong on your live sites and keeps it as a list of issues, the way an error tracker does. It needs no other service, no database and no account: four sources, one list on this Mac (`live-errors.json` in the config folder).

| Source | What it sees | Turn it on |
|---|---|---|
| Server | errors in the runtime log of every Vercel and Render project | `deploys live-errors schedule on` (every 15 minutes) |
| Browser | what crashes in a visitor's browser | three files in the site, see [examples/browser-errors](../examples/browser-errors) |
| Check | a check after a deploy (the app's, or `deploys verify`) got a bad HTTP answer | by itself; resolved when the same address passes again. No answer at all is not listed: that may be your network |
| Walk | pages that do not load, buttons that cannot be clicked, windows that are cut off, pages wider than the phone, broken pictures, `undefined` in the text | `deploys site-walk setup`, then `deploys site-walk schedule on` (daily) |

In the app: Info Center, tab "Live errors".

```bash
deploys live-errors                          # open issues, newest first
deploys live-errors show 12                  # where, how often per day, the stack, its fix
deploys live-errors resolve 12               # comes back as a regression when a later release shows it again
deploys live-errors ignore 12
deploys live-errors fix on                   # every hour open issues go to a Claude bug scan
deploys site-walk run shop --pages 10        # one site now
deploys site-walk skip shop
```

- **Grouped.** Errors that differ only in numbers, ids or quoted values are one issue, with a count per day and the release it was first seen in.
- **New and returned issues** are notified once. An issue not seen for 14 days is resolved by itself, one of a walk as soon as its page is walked without it.
- **Fixes** are off until you turn them on. Claude gets up to five issues of a repo and opens a pull request ([bug scan](SCAN.md)); it never merges or deploys. It gets an issue once, and again (three times at most) only when a release after the fix still shows it. When the cause is not in the code (a missing setting, a service that is gone), it changes nothing and says so.

## Data

A log line can hold a customer's data. Before anything is stored, keys are masked, and quoted values, e-mail addresses, IP addresses, links, ids and long numbers are taken out. A name written without quotes stays, so keep personal data out of your logs. Nothing leaves this Mac except the issues you let Claude fix.

Anyone can send text to a browser-error route, also text meant for Claude. So Claude gets a browser message only when it is one of the JavaScript engine's own ("x is not a function"), and stack lines only when they look like stack lines.

## The walk

It opens a site in your Chrome without a window, on a desktop (1440 × 900) and a phone screen (390 × 844), and presses what can be pressed.

- **It changes nothing.** Requests other than GET, HEAD and OPTIONS never leave the browser, analytics calls neither. Buttons that buy, send, delete, download or log out are not pressed, forms are not sent.
- **It signs in nowhere.** Pages behind a login are not seen.
- **Up to 40 pages a day per site** (`--pages`), those seen longest ago first, three of each kind. A large site is walked completely over several days.
- **Findings that may be meant that way** (a button that seems to do nothing, a card that covers a button) are listed but not given to Claude.

It needs Node.js and Chrome; `setup` installs `playwright-core` from npm into the config folder.

## Your list

Some things no code change settles: a missing key, a database migration, a review, an expired sign-in. They are on one list to tick off, behind the chip **Your list** in the main window (`deploys todo`).

- **By itself**: live errors where Claude found nothing to change in the code or gave up, with what it says you have to do; pull requests that wait for a review; expired sign-ins. They go by themselves once they are settled. The app looks every 15 minutes while its main window is open.
- **Your own**: type it in the window, or `deploys todo add "text" --project <p> --url <https…> --note "how"`. A Claude session can add points the same way. Repeat `--step "…"` for the way there, and `--copy "Label=value"` for values to copy (a domain, a variable's name): the window shows a button for each. A secret is refused. `--blocks <task|project>` (repeatable) says what waits for the point; the list shows the most blocking first.
- **Ticked off**: a live error is resolved with it and comes back if it happens again. A review or sign-in stays away until it was settled and comes up again. Ticked-off points of your own are kept for 30 days.

**Auto Claude** (the switch at the top of the window, or `deploys todo auto on`): Claude tries the open points itself, one project at a time, in a headless session on this Mac. What it solved and checked is ticked off; for the rest the point says what is missing. A point that needs you is tried again only when you turn the switch off and on. Expired sign-ins are left to you, and Claude is told never to touch passwords, spend money, send messages, delete data or approve pull requests. It merges, deploys or migrates only where your own `CLAUDE.md` allows it. It runs in Claude Code's auto permission mode, uses your Claude plan, and waits while the Mac is overloaded. Turned off, a running session still finishes. Log: `~/Library/Logs/DeployCenter-todo-auto.log`.

The list is `~/.config/deploys/todo.json`, on this Mac only. Texts are masked; do not write a key into it.

## What it is not

No session replay, no tracing, no source maps: a browser stack names the built file, not your source line. Vercel keeps runtime logs for a limited time, so errors from while this Mac was asleep for more than an hour can be missing. If you need that, use Sentry; `deploys sentry` tells it about your releases.

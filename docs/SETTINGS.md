# Settings, with an example each

The window Settings has the tabs General, Platforms, Projects, Deploy, Costs, Claude, Tasks, iPhone, Team and Help. This page lists the options you will most likely change, with a made-up example for each. Examples use made-up names.

## General

| Option | Example |
| --- | --- |
| Reload the lists every | Set 15 minutes on a slow connection, so the app asks Vercel, Render and GitHub less often. The app stretches it on its own: twice as long in Low Power Mode, on battery while the app is in the background, while the Mac is overloaded (the load brake is red) and while GitHub's hourly budget is nearly used up, at most four times the setting. Bringing the window to the front reloads lists older than two minutes at once. |
| Show in the menu bar / No Dock icon | Turn both on to keep Deploy Center as a small menu bar item and nothing in the Dock. |
| Open at login | On when you deploy every morning. A build without a Developer ID signature cannot be a login item. |
| Demo mode | On before a screen share: `my-shop` shows as a stand-in name. Shortcut ⇧⌘D. |
| Compact list | On with 40 projects, to see more rows at once. |
| Colour-blind friendly | Blue instead of green for "live". |
| Load logos from the project sites | Off if you do not want the app to fetch icons from your project domains. |
| Language | Switch the app between English and Deutsch. |

## Notifications

| Option | Example |
| --- | --- |
| Notify when a deploy ends | A notification "my-shop is live" when the build finishes. Switched off, nothing about deploys notifies, not even a failed build or a broken live site. |
| Daily reminder to deploy | 09:00: one notification with the number of commits waiting. |
| Summary of the day | 17:00: what went live today and what still waits. |
| Week in review on Mondays | A Monday note: the last 7 days against the 7 before. The same review is shown in Settings → Costs. |
| Week report as a file on Mondays | From Monday 9:00 the app writes `week-<Monday>.md` to `~/.config/deploys/reports`: the build costs and the month's history. Off by default; demo mode leaves project names out. |
| Quiet hours (from / to) | 22:00 to 07:00: no notification in between. |
| Focus filter (in System Settings → Focus) | Add "Deploy Center notifications" to a Focus: while it is on, only the chosen projects notify, or only failures. A broken live site and the rollback countdown always get through. Settings names the filter while it is on; it ends with the Focus, at the latest after a day. |
| Remind again after 30 minutes | A failure you did not open comes back once. |

## Deploy

| Option | Example |
| --- | --- |
| Builds at the same time | 2: deploying ten projects starts two builds, then the next two. |
| Wait before a deploy starts | 8 seconds: after you confirm, you can still cancel. |
| Ask before a single deploy | On: a row's "Deploy" asks once more. |
| Warn when commits wait longer than | 7 days: a project with a week-old merge is flagged. |
| Watch the site after going live | 15 minutes: the site is checked every minute; two failures in a row warn, or roll back where the project does that itself. |
| Check the sites regularly | 5 minutes: every site is checked also without a deploy, only while this Mac is awake; two failures in a row send a message, and one more when it answers again. Nothing is rolled back. Off by default. |
| Neutral notifications | On: a notification says "A deploy ended" without the project name, safe on a locked screen. |
| Ask for Touch ID or the password before risky steps | On: deploying several projects at once, a rollback by hand and allowing auto-deploy ask for your fingerprint or password. The automatic rollback after a failed check does not wait. A second switch below it asks before every single live deploy. |

## Costs: goals and idle projects

| Option | Example |
| --- | --- |
| Weekly deploy goal | 10: "This week: 7 of 10" turns orange at the last deploy and red when over. 0 turns it off. Counted from Monday. |
| Idle projects | Lists projects with no deploy for 90 days, as candidates to pause. The same list in Terminal: `deploys idle`. |

## Budget

`deploys budget set 50` (or the Budget section) caps Vercel build spend at $50 a month: `deploy-changed --yes` stops before going over. Add `--strict` to stop when spending is unknown. See [CLI.md](CLI.md).

If your plan includes usage credit (Vercel Pro: $20 a month), enter it under Settings → Costs. The costs sheet then says how much of this month's usage is over it. It is an estimate at the pace of the last 7 days; the invoice counts.

## Tasks

Set up your Claude Code routine here, once per Claude account, so scheduled prompts can open pull requests. For example, "Fix bugs" every Monday for `my-shop`. [TASKS.md](TASKS.md) has the steps.

## Files behind the settings

The CLI keeps its own settings as files in `~/.config/deploys/`; [CLI.md](CLI.md#settings) lists them. For example `window.json` closes deploys on Friday afternoons ([SAFE-DEPLOY.md](SAFE-DEPLOY.md)). Settings are never sent anywhere.

Stuck? [TROUBLESHOOTING.md](TROUBLESHOOTING.md) has every error message word for word.

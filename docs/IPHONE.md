# The iPhone app

Deploy Center for iPhone and iPad shows what waits, builds and failed on Vercel and Render, and deploys or rolls
back one project after Face ID. It talks to the hosts and GitHub directly with your keys: no account and no server
of ours. How it is built, and why, is in [WIDGETS-IOS.md](WIDGETS-IOS.md).

A shorter walk-through with examples: [Deploy and roll back from your iPhone with Face ID](https://deploycenter.app/guides/deploy-and-roll-back-from-your-iphone/).

## Connect it to the Mac

The Mac app hands its keys to the phone. Two ways:

- **iCloud Keychain.** On the Mac: Settings → iPhone → "Connect the iPhone app (iCloud Keychain)". The keys reach
  your devices with the same Apple Account, end-to-end encrypted. The iPhone app then says "Connected to the Mac
  (iCloud Keychain)". Turning the switch off on the Mac removes them everywhere.
- **QR code.** On the Mac: Settings → iPhone → "Show a QR code for the iPhone …". Under the code you can lock it with a password that you then type on the phone, so a photo of the screen holds no key. On the phone: "Connect to the
  Mac …" → "Scan the code …", check what it holds, then "Connect". The code is shown for 60 seconds, holds the keys
  unencrypted and is refused by the app after 90 seconds. Show it to no one, and not in a shared screen.

Without a Mac, "Try the demo" shows made-up projects; nothing in demo mode reaches a host.

## What the list shows

Every project of the connected accounts: what has commits merged but not live, what builds, what failed. A project
opens its detail: the live commit, what waits, the last 15 production deploys, and for a failed build the build log
from shortly before the first error, with keys masked. "Jump to the error" scrolls to the first error line; "Share the
error" shares the project, the likely cause and the lines around the error (the masked log, never a key). "Open the
troubleshooting guide" opens the matching section of [TROUBLESHOOTING.md](TROUBLESHOOTING.md). The links open the site,
the host's dashboard, the repository and "New GitHub issue", which is GitHub's own form: the app sends
nothing itself.

To pin a project to the top, swipe it to the right (or long-press it, or use VoiceOver's actions) and choose "Pin to top"; pinned projects sit in a "Pinned" section above the groups.

"Recent deploys" (the clock at the top) is the timeline of all projects. It starts with "Today": how many
deploys went live and failed today, and which projects wait.

Under the summary, a card shows the health score of the projects already read ("Health 86 of 100 (good)") and the
open outages: projects whose newest deploy failed, and since when. A tap opens the project. For each host with an
outage there is a link to its status page ("Is Vercel down? Status page"), to see at once whether it is the host. The card
uses only the histories already loaded; open a project to read its history.

With the Mac connected through iCloud Keychain, an "Autopilot" card on the list shows what the Mac last reported:
open pull requests, merged today, live today, speed mode on or off, conflicts, when the Mac's disk will be full and
whether Claude is at its limit (and until when), with the age of that state. It also says how busy the Mac is ("Mac is red, 4
checks waiting"); a state older than 75 minutes reads "Mac not heard from". The "Mac" widget shows the same on the home
and lock screen. The Mac hands a change over every ten minutes at most, the iPhone reads it when the app opens or iOS
lets it refresh, so it is a recent state, not a live one; "How is the Mac" (Siri, see [REMOTE.md](REMOTE.md)) asks the Mac itself. It shows only, starts nothing, and is
hidden once the state is a day old.

**Deploy goal.** With a goal set on the Mac (`deploys slo set 99.9`), the list says how much of the error budget is
used, for the project that used the most: a goal of 99.9 % lets 0.1 % of the deploys fail, so 1 failure in 2,500 is
40 %. **Insights** lists each project (the worst 20) over the last 30 days. It counts deploys that worked, not the
uptime of the site.

## Deploy and roll back

Nothing starts without Face ID (or the device code). The deploy question shows the target, **Production**, large and
in red: every deploy from the iPhone goes there.

- **Deploy …** on a waiting project deploys its newest commit; "Deploy all … waiting …" names every waiting project
  and deploys them all after one confirmation and one Face ID question.
- **Live again …** on a built deploy in the history is a rollback to it; **Roll back …** goes back to the
  deploy before.
- **Rolling Release (Vercel):** the project's details show the rollout. "Advance to … %" approves the next stage when
  Vercel waits for that; "Abort the rollout …" rolls back to the deploy before. Each asks for Face ID, and the team
  rules count as for a deploy or a rollback.
- **Render:** "Pause the service …", "Resume the service …" and "Restart the service …", each with Face ID.

A deploy or rollback started here shows on the lock screen and in the Dynamic Island while the app runs. "Cancel the
build …" on a running deploy opens the app, which asks for Face ID exactly as its own Cancel button does.

Face ID falls back to the device code. "Face ID or Touch ID only (no passcode) to deploy and unlock" in Settings drops that
fallback, so someone who watched you type the code cannot deploy; allowing the code again asks for Face ID. Without
Face ID or Touch ID set up, the code stays the way in.

The app follows a deploy it started for up to an hour, also when it was closed in between: the next launch picks
it up again, with its Live Activity. Once the app is in the background iOS gives it only a short time (on iOS 26 a
task whose progress the system shows); neither is promised, so the end also comes as a notification.

### Incidents and on call

A failed project offers **Start an incident** in its details: a timeline (rollbacks, deploys, notes, severity, host
outage), texts to share (escalation, status page draft, summary, postmortem) and an end with impact and cause. The
runbook, monitoring and incident tool links of the team file sit next to it. **Roll back …** on a failure note opens the
rollback question. After a rollback without an open incident, the project's details offer **Share a postmortem
template** for a week. **I am on call** in Settings lets production failures through mutes, the quiet hours and a Focus. See
[Team mode, Incidents](TEAM.md#incidents).

## Notifications, widgets and Siri

- **Notifications.** A background refresh says when something new waits or a build failed, per project ("Notifications"
  in the project). The note has "Mute for today" and, for a waiting project, "Deploy with Face ID", which opens the
  app and asks for Face ID there. "Notify about" in Settings is "Waiting and failures" or "Failures only". A failure arrives with
  sound; news that something waits or went live arrives quietly, without sound or lighting up the screen. Settings also
  shows when iOS last let the background check run, since iOS decides how often it does.
  The note of a failed project that has a domain is time-sensitive: it comes through a Focus that allows such notes
  (turn "Time Sensitive Notifications" off in iOS Settings to stop that).
  A failed build's note also has "Deploy again with Face ID". It is left out, and the note says why, when a rule would
  refuse that deploy (role, organization, `deploy-center.json`, approvals); the same is checked again before the
  question opens. "App icon badge" counts waiting pull requests, failed projects or open approvals (waiting projects
  that still miss approvals, read at most every 15 minutes), or nothing.
  With "Strict protection of the keys" there is no background check: no key is read while the app is in the
  background, a deploy is followed only while the app is open, and "Check now" answers from the last state.
- **Widgets.** "Deploy Center" (what waits), "Deploy Center, filtered" (one platform, or only failed deploys), "Failed deploys", "Open outages" and "Mac" (how busy the paired Mac is) on the home screen; on iOS 18 controls for Control Center, the
  lock screen and the Action button: what waits, "Failed deploys", "Project state" for one project you choose, and "Refresh now". Widgets
  hold no keys. A waiting project in the widget has a deploy button that only opens the app's question for it; the
  deploy starts after a tap there and Face ID.
- **Approvals.** The seal button above the list shows the open pull requests of your projects that ask you, by name or
  through a GitHub team (the token needs `read:org` for teams), each with its change class (emergency, normal or
  standard, from its title and files). "Only my clients and teams" keeps team requests and the clients you pick. A tap
  opens the pull request on GitHub; nothing is approved in the app. The small "Approvals" widget shows their number.
- **Siri and Shortcuts.** "What waits in Deploy Center", "Failed deploys in Deploy Center" and "Live today in Deploy
  Center" answer from the last saved state, with its age. "Is <project> live in Deploy Center" also says why a deploy
  is locked ("Freeze until Monday"): for that it asks the team rules on GitHub as the deploy button does (at most 5
  seconds, not with strict key protection). There is no deploy by voice.
- **Shortcut ideas.** In the Shortcuts app the actions of Deploy Center are "What waits to deploy", "Failed deploys",
  "Live today", "Check now and say what waits" and "Prepare a deploy". The first three and "Check now and say what waits" also return a number (waiting pull requests,
  failed projects, projects live today) that an "If" can test. They need the phone unlocked and answer from the last
  saved state; "Check now and say what waits" reads your projects first (10 seconds at most). Five to try:
  1. *Read the failures when I get home:* Personal Automation "Arrive" at home, then "Failed deploys"; add "If the
     number is greater than 0" before it so the phone stays quiet when nothing failed.
  2. *Morning list:* Personal Automation "Time of day" 8:00, then "Check now and say what waits". For the office, use
     "Arrive" there instead of the time: you hear what waits as you walk in.
  3. *Deploy one project from the Action button:* "Prepare a deploy" with a project chosen. It only opens the question;
     nothing starts until you confirm with Face ID.
  4. *Only failures while I work:* Settings → Focus → a Focus (Work, Sleep …) → Focus filters → "Deploy Center
     notifications" → "Only failures". While that Focus is on, the background check reports failed builds only.
     "Only pinned projects" holds notes about your other projects back; they stay in the notification history.
  5. *An NFC tag at the desk:* Personal Automation "NFC" with the tag, then "Is a project live?" for one project; it
     returns yes or no, so "If … is false" can follow with "Open a project". It needs the phone unlocked.
  6. *The status in the company chat every morning:* Personal Automation "Time of day" 8:30, then "Deploy status as JSON"
     (the projects, failures and waiting changes as JSON text, [docs/status-export.schema.json](status-export.schema.json),
     version 1), then "Get dictionary value" `counts.failed` and a "Share" or a "Get contents of URL" to your Teams or Slack
     webhook. The JSON comes from the last saved state; with hidden names it holds "Project 1", "Project 2" instead of names.
- **Chats and tickets.** An incident's summary can go to Slack (mrkdwn) or Teams (Markdown) through the share sheet:
  "Share the summary in a chat". Nothing is posted by the app itself. A ticket key in a commit (`OPS-123`), a ServiceNow
  change (`CHG0012345`) and an issue (`#42`) open from the commit's menu when your MDM sets `ticketBaseUrl` and
  `changeBaseUrl` ([MDM.md](MDM.md)); issues link to the repo on GitHub. No tracker address is built into the app.
- **Clients.** **Client …** in a project's menu gives it a client (or the Mac's cost center is its client). From two
  clients on, a row above the list counts each one, with the clients that failed first; a tap or `client:north` shows
  one client only, and a client can ask for Face ID first. See [Agencies and clients](TEAM.md#agencies-and-clients).
- **Spotlight.** Project names are in Spotlight and open the project. "Keep projects out of Spotlight" in Settings
  removes them; demo projects are never added. A project with a client label is found by it too, unless that client asks
  for Face ID first.

## Keys and privacy

The keys stay in the iPhone's keychain. A key typed on the phone wins over the Mac's: the settings suggest a
fine-grained GitHub token with read-only access when the Mac's gh token can write. "Remove all keys from this device …"
deletes them on the phone; the Mac keeps its own. Give each key the smallest scope and a short lifetime: a Vercel token
for one team that expires, a read-only GitHub token. The app collects no data ([privacy policy](https://deploycenter.app/privacy.html)).
"Report a problem …" in Settings opens a GitHub issue with the version, the system and what is connected, never a key or
a project name.
"Test the keys" asks Vercel, Render and GitHub who each key belongs to (for Vercel also the team), so a typo or an
expired token shows there and not as an empty list. The app follows the iPhone's language; "Language …" opens the
iOS Settings, where Deploy Center → Language picks another one for this app only.

"Lock the app" asks for Face ID when the app comes back to the front. "Lock after" sets how long it may be away
before it asks again: immediately, 5 or 10 minutes. A longer wait protects less, so changing to it asks for Face ID too.

"Hide project names", for showing the phone to others, puts stand-ins in place of the names everywhere: in the list,
in widgets, notifications, the lock screen, Siri answers, quick actions and Spotlight (which then holds nothing). With
"Lock the app" on, the names outside the app are hidden too. Showing the names again asks for Face ID.

### What each key is used for

The phone calls the hosts' own APIs with the keys in its keychain; there is no server in between. Changes go
through `ios/App/Client*.swift` only (`ios/Tests/check-security.py` checks this), and each asks for Face ID or the
code first.

| Action on the iPhone | Key | What it calls |
| --- | --- | --- |
| List, status, history, build log, previews, build minutes | Vercel | reads projects and deployments (`GET /v10/projects`, `/v6/deployments`, `/v3/deployments/…/events`) |
| Deploy, redeploy | Vercel | `POST /v13/deployments` |
| Cancel a build | Vercel | `PATCH /v12/deployments/…/cancel` |
| Roll back, abort a rollout | Vercel | `POST /v1/projects/…/rollback/…` |
| Advance a rollout | Vercel | `POST /v1/projects/…/rolling-release/approve-stage` |
| List, status, history, build log | Render | reads services, deploys and logs (`GET /services`, `/services/…/deploys`, `/logs`) |
| Deploy, cancel, roll back | Render | `POST /services/…/deploys`, `…/deploys/…/cancel`, `…/rollback` |
| Pause, resume, restart a service | Render | `POST /services/…/suspend`, `resume`, `restart` |
| Auto-deploy on or off | Render | `PATCH /services/…` |
| What waits, open pull requests, their checks | GitHub | reads only: commits, compare, pull requests, check runs, commit status |

- **Vercel tokens cannot be limited to reading.** A Vercel token is limited to the team you choose when you create
  it. Give the phone a token of its own with an end date, so it can be revoked without touching the Mac.
- **Render keys: as much as the phone does.** Render's own key settings ([API keys](https://render.com/docs/api-keys))
  decide what a key may do and which workspace it reaches. Watching only needs reading services, deploys and logs;
  deploy, cancel, roll back, pause, resume, restart and auto-deploy need the rights to change them. The phone holds
  one Render key, so it lists the services that key reaches.
- **GitHub needs reading only.** A fine-grained token with read access to Contents, Pull requests, Commit statuses
  and Checks, for the repositories of your projects, is enough. Without Checks only the commit statuses count, so a
  failing check run can be missed. The settings warn when a classic token has a scope that writes (`repo`,
  `public_repo`, `workflow` and the like).

## Company phones (MDM, Managed Apple Accounts, BYOD)

A company sets the app up with its device management (Intune, Jamf, Kandji …) through managed app configuration; the
keys and what they do are in [KEYS.md](KEYS.md) and `ios/Config/managed-app-config.xml`.

- **Managed Apple Accounts** often have no iCloud Keychain, so the Mac link over iCloud brings nothing. Use the QR code
  of the Mac instead (it works without iCloud), or a key of the phone's own, which is better anyway: one key per
  device.
- **User Enrollment (BYOD)**: a personal phone keeps company apps and their data in a separate volume that the company
  can erase without touching the person's data. The app's keys are in its keychain, "this device only", so they stay
  with the managed app and go when the company removes it. They are never in a backup.
- On a personal phone, a link to a personal Mac mixes private and company keys. Turn it off for managed devices:
  `allowMacLink = false` (and `allowLinkedKeys = false` so a key from an earlier link is not used).
- `showCosts = false` hides build costs, budgets and savings on the device, for people who should not see what the
  hosts charge.
- `reportRecipients` (up to 20 e-mail addresses) fills in who a shared deploy report is addressed to.

## Accounts and teams

The app reads one key per host. A Vercel key reads the team set next to it (or the only team of the key); the Mac
hands over its team, and a Mac that reads several teams can hand over the list. A project is told apart by the host's
own id (`Vercel/prj_…`), so two projects called `shop` in two teams never share a pin, a mute or a note.

**Settings › Who am I where** shows for each host who the key belongs to, the team or workspaces and, for Vercel, the
role in the team, with the role of this iPhone, to share with an admin. It only reads and never shows a key.

Several accounts per host (a label such as "Client North", a colour, pause, remove) are prepared in the app's logic and
come to the settings in a later version. What is already fixed for them:

- at most 20 accounts, each with its own label; two accounts with one label are named;
- each account's key has its own keychain entry, and the key of an older version moves there without being lost;
- removing an account deletes its key and cache only; "Hand the device back" deletes every key, setting and file;
- an exported settings file carries labels, never keys, and no label of an account marked as the company's; an import
  adds accounts paused, so nothing is read before you type a key;
- an account unused for 60 days is offered for removal, and the diagnosis counts accounts per host, never names them.

Pins, mutes and notes stay on the device: a second iPhone with the same keys has its own.

### Which role each host needs

| Host | To look | To deploy and roll back |
|---|---|---|
| Vercel | any team role, Viewer included | Member, Developer (previews only) or Owner; Viewer and Billing cannot |
| Render | Viewer | Developer or Admin |
| GitHub | read access to Contents, Pull requests, Commit statuses and Checks | the same (the phone never pushes) |

### Roles on the phone

The phone knows six roles: Observer (looks only), Emergency (rolls back and cancels), Developer (previews), Release
manager (production, one project at a time), Deployer (everything but the policy) and Admin. Today the role comes from
your organization's MDM (`role`: `viewer`, `deployer` or `admin`); without one the phone deploys as before. Every deploy,
rollback, cancel and Render service action asks it before Face ID, and a refusal says which role and where it came from.
In Settings you can also make this iPhone look only ("Look only (observer)"): on at once, off again only after Face ID.
The buttons are gone, and a line above the list says so.
While your Mac is in observer mode (`deploys readonly on`, `DEPLOYS_READONLY`, `deploys vacation` or the team's observer
list) and the iPhone is linked to it, the phone refuses deploys, rollbacks and cancels too. The Mac's word counts for
a day; turn the mode off on the Mac and pull to refresh.
When the phone reads `deploy-center.json` and offers a role in its settings, the strictest of them will win: each can
only take rights away.

The role is no access control: the key can do what its role at the host allows. A phone that should only look gets a
key of a Viewer role there. Vercel has no read-only token, so make the key with a team member who has the Viewer role;
Render's Viewer and a GitHub token with read access are enough to look.

The host's role is the real limit: the phone hides a deploy button that would only get a 403. A GitHub token that does
not see an organization leaves its pull requests empty; the app names the organization.

## Policy and security

The rules a deploy goes through, in one place: the device (passcode), your organization's device management, your role,
the freeze set on the Mac (`deploys freeze`, as of the last feed from the Mac; rollbacks stay free),
the team file (`deploy-center.json`: freeze, window, approvals, and the further rules of [the team page](TEAM.md#more-rules)),
then the ticket. A project of a private repository needs a GitHub token that can read it: without one the phone cannot
tell whether a team file exists, and a deploy is locked. A refused button stays visible with a lock and the reason, in words, not codes; codes are in the
diagnostics and the audit log. For companies: [ENTERPRISE.md](ENTERPRISE.md) and [SECURITY-MODEL.md](SECURITY-MODEL.md).

- A notification action, a link or a handoff made for one commit only opens the project when another commit waits now.
- If the connection breaks while a deploy is asked for, the audit log says "unclear" and adds the outcome later.
- **Settings → Audit log** lists what was done on this iPhone, a section per day. It opens on today; "All" shows the
  older days. Tap an entry to see all of it; a refused one folds out why. It only reads. With names hidden, project,
  login and details are left out.
- Low battery is no reason to stop: once the host has the request, the deploy runs on the host, not on the phone.

## What the iPhone app does not do

| Not there | Why |
|---|---|
| Hosts other than Vercel and Render | the Mac app and the CLI cover more hosts; the phone app and its widgets read only these two (and GitHub) |
| Push notifications | there is no server of ours to send them: the app checks in the background when iOS allows it, so a note can come late |
| A deploy by voice | Siri answers from the last saved state; a deploy always needs a tap and Face ID |
| An Apple Watch app | none exists |
| CarPlay | on purpose: nothing here is for the road |
| Apple Pencil features | on purpose: there is nothing to draw or write by hand |
| Running on a Mac with Apple silicon or on Apple Vision Pro | switched off in the app: the Mac has its own app, and Vision Pro is not tested |
| Keys inside widgets | widgets hold no keys; a deploy button in a widget only opens the app's question |

## When something does not work

| What you see | Usual cause | Fix |
|---|---|---|
| Nothing arrives from the Mac | iCloud Keychain (Passwords) is off, or the Mac and the iPhone use different Apple Accounts | turn on Passwords in iCloud on both, or use the QR code |
| "The key from the Mac was refused" | the Mac's Vercel token for the phone was deleted or expired | make a new one in the Mac app (Settings → iPhone) |
| The QR code is refused | it was made more than 90 seconds ago | show a new one on the Mac |
| No notifications | they are off for Deploy Center | the app says "Notifications are off for Deploy Center." with "Open iOS Settings …" below it |
| Notes come late or not at all | Background App Refresh is off for Deploy Center, or Low Power Mode is on; there is no server, so only iOS decides when the app may check | turn Background App Refresh on and Low Power Mode off; Settings in the app says which one it is |
| No Live Activity for a deploy | "Live Activities are off for Deploy Center in iOS" (Settings in the app shows this) | switch them on in the iOS Settings for Deploy Center; the end of the deploy still comes as a notification |
| A widget shows nothing or old figures | widgets show the last saved state, with its age, and iOS decides how often they reload | open the app, or tap "Refresh now" in the Control Center control |

More in [TROUBLESHOOTING.md](TROUBLESHOOTING.md) and the [FAQ](FAQ.md).

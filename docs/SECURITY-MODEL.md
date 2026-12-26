# Security model: what Deploy Center reads, stores and sends

Deploy Center is a Mac app and a bash script that run as you, with your own logins. It has no server, no account and no telemetry. This page is the plain-language version; [SECURITY.md](../SECURITY.md) at the top of the repo has the full threat model, every host it talks to and how to report a problem.

A shorter walk-through with examples: [What Deploy Center reads, stores and sends](https://deploycenter.app/guides/what-deploy-center-reads-stores-and-sends/).

## What it reads

- **Your hosts**: project and service lists, deploys, build logs and the auto-deploy setting from Vercel, Render and the opt-in hosts ([providers/README.md](providers/README.md)), through the `vercel` CLI login or an API key you gave it.
- **Your git hosts**: commits, compares, pull requests, check runs and workflow file names from GitHub (the `gh` CLI login) and, for repos there, GitLab ([GITLAB.md](GITLAB.md)). It does not read your source code on your disk by itself; for a bug scan or a security check it starts tools on a clone you chose ([SCAN.md](SCAN.md)). With `deploys codex`, the Codex CLI reads a temporary copy of the default branch.
- **Your own sites**: their icons, and a plain GET after a deploy when you use `deploys verify`.
- **Your Mac's config**: `~/.config/deploys` (see below) and the CLI logins it already has.

Everything that comes from outside (project names, commit messages, build logs, a `deploy-center.json` in a repo) is treated as data, never as code: it is passed to `jq` as an argument, to API paths only after a name check, and to the MCP server as a plain argument list.

## What it stores

| What | Where | Notes |
|---|---|---|
| The Render key, the Claude routine token, your Anthropic key, the keys of the opt-in hosts (Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy among them), deploy hook URLs | the macOS keychain, items named `deploy-center-…` | Read from stdin when you set them, handed to `curl` on stdin. Never a command-line argument, never printed. In CI they come from environment variables. |
| Which repo and branch a Vercel project deployed from, the ignore list, settings, locks | `~/.config/deploys` (mode `0700`) | No API keys in it. Keep `vercel-repos.json` until Git is connected again ([AUTO-DEPLOY.md](AUTO-DEPLOY.md)). |
| What the app and CLI started, rolled back or canceled | the deploy journal, one line each, hash-chained | Never leaves the Mac; error texts are masked ([JOURNAL.md](JOURNAL.md)). |
| App settings | the app's preferences | [SETTINGS.md](SETTINGS.md) |
| Keys for the iPhone app | one item in your iCloud Keychain, or a QR code | Only when you turn it on. Unless you lock it with a password, the QR code is not encrypted: anyone who photographs it has the keys. Use keys made for the phone ([SECURITY.md](../SECURITY.md#iphone-link)). |
| Test accounts (`deploys logins test`) | the macOS keychain (an internet password labelled "Deploy Center test login"); `~/.config/deploys/test-logins.json` has project, user name, address and date | The password is made at random, written through `security -i` (stdin) and never shown, logged, journaled or put on a command line. Only for test addresses (localhost, `*.test`, staging, dev, …); a login that already exists is never replaced. |
| Logins you saved for the built-in browser | the macOS keychain | Only you type or import them. Filled in on your click after Touch ID, only on the exact https host. For the sites you choose under "Automatic sign-in" (none by default) there is a second copy that Deploy Center reads without Touch ID. |

`deploys where` shows where the keys come from; `deploys creds` shows whether each one works and how old it is. Neither prints a key.

## What it sends, and where

| To | What | When |
|---|---|---|
| Vercel, Render and the other hosts you turned on | the calls you would make in their dashboards: lists, deploys, logs, starts and rollbacks | always, with your login; starts only on a click or a start command you run |
| GitHub, GitLab | the calls for commits, pull requests and checks | with your `gh` or `glab` login or token |
| your own domains | a GET for the icon and the site check | after a deploy with `verify`, and for icons |
| the status pages of Vercel, Render, GitHub and the hosts you turned on (Netlify, Cloudflare, DigitalOcean), GitLab's for repos there | a plain GET, nothing of yours | the app, to say whether a host is down; `deploys provider-status` asks them and Heroku's when you run it |
| `deploycenter.app/appcast.xml` | an update check, no system profile | once a day, can be turned off; the update itself comes from GitHub |
| Anthropic | a masked log excerpt or commit titles, only with your own key or routine | only after you set up Claude in the app, Autofix or a scan, and only when you ask ([CLAUDE-IN-APP.md](CLAUDE-IN-APP.md#privacy), [AUTOFIX.md](AUTOFIX.md)) |
| Anthropic, for pull request conflicts | the code of a conflicting PR branch, through the `claude` CLI with your login | only after you turn on `deploys prs` conflict resolution, which is off by default ([PRS.md](PRS.md)) |
| your Claude routine, for pull request conflicts | repo, PR number and link, base and head branch, head commit and why it failed; the routine fetches the code itself | only with `cloudResolve` on (off by default); with `autoResolve` off a conflict then goes straight to the routine, without the `claude` CLI on the Mac ([PRS.md](PRS.md)) |
| your Claude routine, for a red preview build after a conflict | the same facts and the end of the build log, masked | only with `cloudResolve` on; `deploys prs set cloudTypecheck off` stops the preview builds ([PRS.md](PRS.md)) |
| OpenAI, through your Codex CLI | the code of your repos that Codex reads | only `deploys codex`: run, scheduled or started in the app |
| `rdap.org` (forwards to the domain's registry) | the names of your own domains | `deploys domains-expiry` when you run it; once a day with the iPhone link on |
| `www.cisa.gov` | a plain GET of the public catalog of exploited vulnerabilities, nothing of yours | `deploys vulns` (also the app's "Security alerts"), at most once a day, only when an alert has a CVE |
| `registry.npmjs.org` | the names of newly added npm packages | only `deploys new-deps` |
| Supabase or Render | a project ref or database id | only `deploys backup-check` |
| OSV and Semgrep | package names and versions; the rule set is downloaded | only for the security check ([SCAN.md](SCAN.md)) |
| a webhook you chose | project names and counts | only when you run the daily summary |

Also the GitHub and GitLab calls of `deploys prs` and `deploys repos rescue` (which pushes a branch and opens a draft pull request), and your scheduled prompts to a Claude routine (`deploys tasks`). Nothing else leaves the Mac. Masking of build logs (tokens, passwords, keys) is a help, not a guarantee: if a build can print secrets in an odd shape, do not turn Autofix on.

## What it will not do on its own

- Start a build, a rollback or a cancel: only a click, or a command you run (`deploys deploy`, `rollback` and `cancel` act when run; `deploy-changed`, group runs and restores wait for `--yes`), except the automations you switch on yourself: scheduled deploys (`deploys schedule`, `deploys deploy-at`), autoship (`deploys autoship`), the speed mode with `deploys speed set deploy on`, which deploys what changed after each round, Autofix, which deploys its merged fix while the build is still red, and `deploys prepare` when you set it up with `--yes`. A `deploycenter://` link only shows something (a project, a build log, a panel, a settings tab, a cut in the video editor); it starts, ticks and rolls back nothing. [SECURITY.md](../SECURITY.md#what-starts-a-build-and-what-runs-on-its-own) lists every job.
- Merge anything, unless you switch on the merge of green pull requests (`deploys prs set autoMerge on`, off by default) or the speed mode, which merges in rounds. Autofix and scans open pull requests and never merge them; see [PRS.md](PRS.md).
- Deploy from an AI agent: the MCP server is read-only unless you start it with `DEPLOYS_MCP_ALLOW_DEPLOY=1`, and then it asks you for each one by default (with `DEPLOYS_MCP_CONFIRM=client` the client's own approval is the only yes) ([integrations/mcp](../integrations/mcp/README.md#safety)).
- Switch auto-deploy back on: only you can, and the [guard](GUARD.md) turns it off again.
- Spend or top up credit: "Connect" in the credit card (Settings → Costs) keeps the cookies of a billing page you signed in to yourself, one store per account, and opens that page hidden every hour. Only the amount leaves the page; nothing is clicked or typed, and Claude sessions cannot use these sign-ins. "Disconnect" deletes the cookies. A key you enter there goes to Vercel (an Anthropic key first to Anthropic, to check it) and is not kept. "Get a new key" reads the Anthropic page only while you create a key there, and saves it only after you confirm; the app never creates one itself. If the key is from another account, the project's old `ANTHROPIC_WORKSPACE_ID` is removed from production with it.
- Read Chrome's cookies on its own: "Sign in from Chrome" and "Sign in everywhere from Chrome" run only on your click, and macOS asks before Chrome's key leaves the keychain. Only the cookies of Claude, ChatGPT, the Anthropic console or the apps in the Logins window are taken over, never those of other sites, and no password.
- Sign in or submit a form: logins are filled in only after your click and Touch ID, and you press the sign-in button yourself. A Claude session can ask for a sign-in (`deploys logins request`) and read pages of your own apps in the built-in browser (`page`) or click and type there (`click`, `type`), but only once you approve the host: reading and clicking separately, for 8 hours or until Deploy Center quits. “Always allow” keeps that answer for this one site after Touch ID, also after a restart, until you press “End session access” in Logins; it is not offered for banks and mailboxes, and it is kept in the app's own keychain, not in a file a session could write. From then on any session on this Mac may read (or click and type) there without asking. Clicks that look like delete, pay, send or publish are asked each time. On a page with a password, code or token field, a session may only type in a real form that holds no such field, and click that form's own submit button and boxes: no links, no other buttons, nothing outside. If one of those fields is not in a form element, the whole page stays closed. A field stays secret after the page turns it into text. These fields are never filled or named, and sign-in, registration, password, payment and one-time code pages (any password field not named as a token or key) and the central sign-in pages of Google and Shopify stay closed as a whole. This goes by the page's markup and words, so it is not gapless: a page's own script can still tie a button to a field elsewhere. The switch “Always allow everything” in Logins and in the question itself (off by default, Touch ID to switch on, kept in the same keychain) ends all of these questions on every site, banks, mailboxes and such clicks included; hosts closed to sessions stay closed, and Touch ID still comes when a stored password is filled in or a key is handed over. Switching it off ends all session access, except on sites with automatic sign-in.
  - `deploys logins handover` moves a key between two of these pages. It is asked every time, with both addresses and Touch ID, also on sites with automatic sign-in; under “Always allow everything” only Touch ID asks, and names the two hosts without their paths. The key goes only into a password field, is held in memory only, and both pages are in tabs no session can read. Whoever runs the second page gets the key, so check that address.
  - Exception, off by default: on the sites you choose under Logins > "Automatic sign-in …" (one Touch ID for the choice; bank, payment and e-mail are not ticked), Deploy Center fills in, presses the sign-in button and signs in again when it has run out, and sessions may read, click and type there without asking. Any program running as you can then use these sites through Deploy Center, and a session misled by a page could act there; delete, pay, send and publish are still asked, recognised by the button's words. A second factor, a CAPTCHA and a refused password stay with you, sessions never get a password, and every use is a line in `logins.log` (time, host, what, session). Google and Shopify sign in on a central page (`accounts.google.com`, `accounts.shopify.com`): store and tick the login for that address, and it is used for their sites when the entry names the same account. On the central page itself sessions still ask, because access to a whole account can be granted there.

- Run a command from a repo: `deploys logins test create` makes a test account by running the command a repo (or your own settings) names, with the new password on stdin. It runs only after you confirmed exactly that text, its address and the user name once (`deploys logins test approve`); a change asks again; nothing starts it by itself. Test accounts exist only for test addresses (localhost, 127.0.0.1, `[::1]`, `*.localhost`, `*.test`, or a name with staging, dev, test, qa, sandbox or preview as its own part); production addresses and other services are refused in code, and a login you already have is never overwritten or used. "Use for sign-in" in the Logins window copies a test account (after Touch ID) into the ordinary logins of the built-in browser, for https test addresses and, as the one exception to "https only", for http on `localhost`, `127.0.0.1`, `*.localhost` and `*.test` (any port; not `[::1]`); the automatic sign-in stays off until you tick that login under "Automatic sign-in …", with its one Touch ID, and all its limits apply unchanged. That exception holds only for a test account the app itself copied this way (the app remembers host and user name of those copies); a login you stored by hand for `localhost`, any other host and names that only look local (`localhost.example.com`) get no http. Sessions of Claude reach such a local address the same way and only for it. http to every other host stays refused.

  The limits: such clicks are recognised by the button's words, so not without gaps. The session's name is its own claim, and any process of your user can ask; your approval is what counts. An approval holds for every session on this Mac. The text that is read goes to the session, and so to the AI provider; secrets in it are masked as far as they are recognisable. GitHub, the hosts, Claude and ChatGPT are closed to sessions. Passwords, cookies and codes never go to a session.

## The iPhone app and team rules

The iPhone app calls the hosts' APIs itself, so it checks before every write itself. Every deploy, rollback, cancel and
Render service action in the app's store first asks the phone's role and the MDM's limits (`ManagedConfig`: `role`,
`allowDeployFromPhone`, `blockedProjects`, `maxBulkDeploy` …), and `ios/Tests/check-role-gates.py` fails when a write does not.
The rules of `deploy-center.json` (the `iphone` block, observers, freeze, window, approvals) are decided on the phone by
the same logic and test cases as the CLI (`ios/App/TeamRules.swift`); they take effect on the phone once it reads the file
from GitHub, which it does not do yet, so a Mac remains the place they are enforced. A file that cannot be read, or a
value of the wrong type, refuses a production deploy (fail closed). None of this is access control: the key can do what
its role at the host allows, so give a phone that only looks a key with a Viewer role there
([IPHONE.md](IPHONE.md#which-role-each-host-needs)).

## Threats on the iPhone

What the iPhone app guards against, and what it does about each:

- **A lost or stolen phone.** Every deploy, rollback and cancel asks for Face ID or the passcode; with "Lock the app" the projects are hidden until Face ID. Keys sit in the keychain of this device only (never in a backup or iCloud). Act at once: lock or erase the phone with Find My or your MDM, then revoke the keys at the hosts (Vercel › Account Settings › Tokens, Render › Account Settings › API Keys, GitHub › Settings › Developer settings › Personal access tokens). Settings › Connect to the Mac in the app links the same pages.
- **Someone looking over your shoulder or recording the screen.** "Hide names" masks project names; while the screen is recorded or mirrored the app covers names and logs; the app switcher shows a cover; after a screenshot the app offers to hide the names (once a day). With "Lock the app" on, the lock also comes back after 5 minutes without a touch (Settings › Lock without a touch).
- **A new face in Face ID.** When the enrolled faces or fingers change, the next Face ID question stops once and says so; nothing starts until you try again (the app keeps only a hash of the state). Three failed Face ID tries pause deploys for five minutes.
- **The QR code from the Mac.** The code is valid for 90 seconds and once; the Mac and the iPhone show the same four check words after the scan, so a code someone else holds up does not pass unnoticed. Keys from the Mac never replace your own without asking: the iPhone lists what the code replaces and waits for "Connect".
- **A phishing link.** `deploycenter://` links only open pages or the deploy question, never a deploy; a link with unknown parts or hidden characters is refused. Links in commit messages and logs to a host the app does not know ask before they open; `http:` and `javascript:` links never open. Bidirectional and invisible characters are removed from project names and commit titles.
- **A jailbroken phone.** The app looks for signs of one, warns above the list and in Settings › Security check, and, when your MDM says so (`jailbreakPolicy` block), rests deploys. This is a hint, not protection.
- **A keyboard from another app.** With strict key protection on, the app allows only Apple's keyboards: a keyboard app could read a key as it is typed.
- **The network.** HTTPS only, TLS 1.2 or newer, no App Transport Security exceptions, keys only in the Authorization header, never in a URL. No certificate pinning: the hosts change certificates without notice, and a pinned app would stop working; a company TLS proxy works when the device trusts its certificate.
- **Copies.** Copies from the app stay on this phone (no Universal Clipboard) and expire after 2 to 10 minutes.

A company can set much of this centrally: [MDM.md](MDM.md).

## iPhone defaults

What a new install has switched on or off. `scripts/check-defaults.py` compares this table with the app's code.

| Setting | Key | Default |
| --- | --- | --- |
| Lock when the app opens | `lockOnOpen` | off |
| Face ID only, no device passcode | `biometricsOnly` | off |
| Hide project names | `maskNames` | off |
| Keep projects out of Spotlight | `noSpotlight` | off |
| Notifications | `notify` | off |

Device management can switch the strict ones on for a whole company ([ENTERPRISE.md](ENTERPRISE.md)). Deploys, rollbacks
and cancels always ask first, whatever is set here.

## What to do to keep it tight

- Make keys just for this app and revoke them when you uninstall ([UNINSTALL.md](UNINSTALL.md)).
- Turn on observer mode (`deploys readonly on`) on Macs that should only look ([TEAM.md](TEAM.md)). It stops slips; it is not access control.
- Verify a download before you open it ([integrations/VERIFY.md](../integrations/VERIFY.md)).
- Report a problem through a private security advisory, not a public issue ([SECURITY.md](../SECURITY.md#report-a-problem)).

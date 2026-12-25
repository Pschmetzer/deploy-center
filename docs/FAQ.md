# FAQ

## What does it cost?
Nothing. Deploy Center is free and open source (MIT). You pay your hosts (Vercel, Render, and the opt-in ones: Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Cloudflare Workers, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy) for the builds you start, and fewer of them.
`deploys simulate` estimates what auto-deploy would cost you a month, `deploys ledger` what turning it off saved: [SAVINGS.md](SAVINGS.md).

## Does it deploy anything by itself?
No, not unless you switch on an automation. It deploys when you press **Deploy** or run a `deploys` command. Four things deploy on their own, each off until you turn it on: scheduled deploys (`deploys schedule`, `deploys deploy-at`, or [`scripts/daily-deploy.plist.example`](../scripts/daily-deploy.plist.example) on a Mac, or [examples/](../examples/) for CI), the speed mode with `deploys speed set deploy on` (it then deploys what changed after each round, [PRS.md](PRS.md)), autoship (`deploys autoship`, for the projects and commit patterns you set), and Autofix (it deploys its merged fix while the build is still red, [AUTOFIX.md](AUTOFIX.md)). The daily reminder in Settings is only a notification, and only when something waits. The full list of background jobs is in [SECURITY.md](../SECURITY.md#what-starts-a-build-and-what-runs-on-its-own).

## What happens when I turn auto-deploy off?
See [AUTO-DEPLOY.md](AUTO-DEPLOY.md). In short: Vercel loses the Git connection (the repo is remembered), Render's auto-deploy is set to *Off*, and a push builds nothing.

## Can I go back?
Yes: `deploys vercel autodeploy-on <project>` connects Git again from the remembered repo, `deploys render autodeploy-on <service>` sets auto-deploy to *On Commit* (both take `--all`; add `--dry-run` to see first what would change). The dashboards work too. See [AUTO-DEPLOY.md](AUTO-DEPLOY.md#back-to-auto-deploy).

## Where is my Render key stored?
In your macOS keychain, as the item `deploy-center-render`. `deploys` hands it to `curl` on stdin, so it does not show in the process list, and sends it only to api.render.com. The key gives full access to your Render account, and Render has no narrower keys: create one just for Deploy Center (Account settings → API keys), so you can revoke it alone without breaking your other tools, and rotate it now and then (`deploys creds --max-age 90` says when).

## Does the app send data anywhere?
No telemetry, no account, no server of ours. It talks to your hosts with your logins, to GitHub through your `gh` login, to your own sites for their logos and the check after a deploy, to the public status pages of Vercel, Render and GitHub (a plain GET, nothing of yours), and once a day to `deploycenter.app/appcast.xml` to see whether a new version is out; the update itself comes from GitHub (Settings → **Check for updates automatically** turns the daily check off). Claude gets masked text or code only if you turn on Claude in the app (your own key), Autofix, a bug scan or pull request upkeep (your Claude account). `deploys codex`, when you run or schedule it, has OpenAI Codex read your repos' code; its second opinion, explanations and fixes use Claude. The security check, when you run it, asks `api.osv.dev` about your packages. More: [SECURITY.md](../SECURITY.md#what-is-sent-where).

## Do I need the GitHub CLI?
For deploying, no. For seeing what is waiting (**New changes**, commits and PRs waiting, **Tick all changed**, `deploys changed` and `deploy-changed`), yes: those read GitHub through `gh`.

## GitLab or Bitbucket?
GitLab, yes: for a project whose repo is on gitlab.com or your own GitLab, what is waiting (commits, merged and open merge requests) is read from GitLab through `glab` or `GITLAB_TOKEN`. See [GITLAB.md](GITLAB.md). Bitbucket and other hosts, not yet: those projects show "branch head unknown".

## How do I switch the app to English or German?
Settings → General → **Language**: English, Deutsch, or the Mac's language (the default). It takes effect after a restart (**Restart now** is right there); the widgets follow it. Messages from the `deploys` CLI stay English.

## How do I update?
The app checks once a day (Settings → General → **Check for updates automatically**) and on **Check for Updates …** in the app menu. Sparkle shows what is new and installs once no deploy is running. With Homebrew: `brew upgrade --cask --greedy deploy-center`.

## Windows or Linux?
The app needs macOS 15 or newer. The `deploys` script is bash and runs on Linux and in WSL (install it inside the Linux distribution): `curl -fsSL https://deploycenter.app/install.sh | sh`. In CI the key comes from `RENDER_API_KEY` instead of the keychain. See [examples/](../examples/). On a Linux desktop, a [Waybar module](../integrations/prompt/README.md) shows the counts in the bar and a [rofi or dmenu menu](../integrations/rofi/README.md) lists the projects, where a Mac has the menu bar. A walk-through: [Deploy status on Linux: Waybar, rofi and tmux](https://deploycenter.app/guides/deploy-status-on-a-linux-desktop-waybar-rofi-and-tmux/).

## I disconnected a Vercel project before I used Deploy Center. It says "repo unknown".
Tell it where the project deploys from: `deploys vercel map my-project me/my-repo main`.

## My login has several Vercel teams.
`deploys vercel team <id>` picks one. The error message lists the ids.

## A monorepo builds every project on every deploy.
Use Vercel's Ignored Build Step, see [GLOSSARY.md](GLOSSARY.md#ignored-build-step).

## A build ran although auto-deploy is off.
Run `deploys triggers`. It lists builds of the last 24 hours that nobody started from here, GitHub workflows that deploy, and Render Blueprints with auto-sync.

## How are "commits waiting" and "PRs waiting" counted?
See [NUMBERS.md](NUMBERS.md).

## Where can I see what was deployed, and export it?
The deploy journal on your Mac lists every deploy. `deploys journal export` writes it as CSV and `deploys journal report` as a monthly Markdown report. See [JOURNAL.md](JOURNAL.md).

## How do I find the failed Render services quickly?
Type `is:failed host:render` in the search field and save it with the bookmark button. See [SEARCH.md](SEARCH.md).

## How do I read a failed build log quickly?
Open the project and its build log. **Errors only** keeps the lines around errors; **Jump to the first error**, **Previous error** and **Next error** move between them; **Load more** shows up to 2000 lines instead of the last 200. **New since last good** compares with the last build that went live and shows only the warnings and errors that build did not have, which is usually what broke. **Copy for Claude** copies a prompt with the error and the log around it. A known message has a link to the troubleshooting page. Reading the log changes nothing.

## How do I check my production sites after a deploy?
`deploys site-check` runs fifteen checks of each production site in one go: DNS, search engines, security headers, redirects, mixed content, cookies, cache, compression, head tags, TLS, missing pages, security.txt, images, sitemap and accessibility. It prints one line per check, and with a problem it exits 1, so it fits a script after a deploy. In the Mac app the "Site checks" card in Settings → Platforms runs the same. The [guides](https://deploycenter.app/guides/#sites) have one page per check, with the fixes. It only reads.

## How do I check my GitHub repos for security gaps?
`deploys repo-check` checks the repos of your projects in one run: open security alerts, secret and code scanning, branch protection, Actions permissions and pinning, runtimes, hygiene and bot pull requests. `--markdown` prints a list to paste into an issue. It changes nothing on GitHub; the [guide](https://deploycenter.app/guides/github-repo-security-workflows-and-branch-protection/) shows where each setting is.

## Something does not work.
See [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

## Does it do preview deploys?
Where the host has them: `deploys deploy <project> --preview` (Vercel, Cloudflare Pages, AWS Amplify; see [the host table](providers/README.md)). Render, Netlify, DigitalOcean and Coolify have no preview deploy here.

## Can I roll back?
Yes, on every host except a plain deploy hook: the Rollback button in the app, or `deploys <host> rollback <project>`. `deploys verify` rolls back by itself when the site answers 5xx after a deploy, unless you pass `--no-rollback`. See [SAFE-DEPLOY.md](SAFE-DEPLOY.md).

## What does the iPhone app show on the lock screen?
Notifications name the project and what happened, unless "Lock the app" is on (or names are masked): then they only say that a project has news, and the Live Activity of a deploy says "A deploy". The morning and evening summaries hold numbers only. Widgets mark project names as private, so iOS can hide them while the device is locked. No key and no log line ever reaches the lock screen. Details: [SECURITY.md](../SECURITY.md#on-the-iphone-itself).

## Why does the Live Activity stop updating when the app is closed?
Updates while the app is closed need push notifications from a server, and Deploy Center has none: the app talks to the hosts directly with your keys. The Live Activity is updated while the app runs; after 90 seconds without an update it says how old it is.

## Is there an Apple Watch app?
No. A watch app is a separate target that needs its own signing; notifications of the iPhone app reach the watch as usual. It is on the list in [ROADMAP.md](ROADMAP.md).

## Is there an iPhone app?
It is built for the App Store: what waits, deploy and rollback with Face ID, and widgets. It shows Vercel and Render projects only (the other hosts are not in the iPhone app or the widgets). The guide: [IPHONE.md](IPHONE.md); how it is built: [WIDGETS-IOS.md](WIDGETS-IOS.md).

## Which widgets are there?
On the Mac (right-click the desktop → Edit Widgets → Deploy Center): **Deploy Center** (waiting pull requests, builds, failures and the saving), **Today** (sessions, deploys, pull requests and the Mac's load today), **Failed deploys**, **Open outages** (failed and not followed by a good deploy, with how long), **Next scheduled deploy**, **Mac load** (free memory and disk, heat, the load brake, "disk full in N days") and **Backlog** (open pull requests, merged today, the trend and speed mode). On macOS 26 a Control Center control shows whether speed mode is on. On the iPhone: "Deploy Center", "Deploy Center, filtered" (one platform, or only failed deploys), "Failed deploys", "Open outages" and "Mac" (how busy the paired Mac is), and on iOS 18 controls ([IPHONE.md](IPHONE.md)). Widgets only show and hold no keys; a tap opens the app.

## Can my team use it?
Yes, without a server: a shared `deploy-center.json` per repo, observer mode and an optional two-person rule. See [TEAM.md](TEAM.md).

## Do I need an Anthropic key?
Only for Claude in the app (explain a failure, release notes, ship check). Autofix uses a Claude Code routine instead. See [CLAUDE-IN-APP.md](CLAUDE-IN-APP.md).

## Where are the step-by-step guides?
On the website: [all guides](https://deploycenter.app/guides/) (build minutes, deploy queue, automatic rollback, monorepo ignore rules, deploy freeze, status page, daily deploy, risk checks, one per host), [comparisons](https://deploycenter.app/compare/) and the [blog](https://deploycenter.app/blog/). A German set is at [deploycenter.app/de/anleitungen/](https://deploycenter.app/de/anleitungen/).

## How do I close deploys on Friday afternoon?
`deploys freeze add fri 15:00 --reason "no deploys before the weekend"` writes a closed time into `window.json` without editing JSON; `deploys freeze` lists the rules, numbered, and says whether deploys are closed now. Inside a closed time `deploy`, `deploy-changed --yes` and the app's deploy refuse to start. A ready file is [examples/config/window-friday-freeze.json](../examples/config/window-friday-freeze.json). See [SAFE-DEPLOY.md](SAFE-DEPLOY.md#3-deploy-window--freeze).

## Can I deploy inside a closed window anyway?
Yes, with a reason: `deploys deploy-changed --yes --force "hotfix for the login page"`. Every project started this way gets a `forced` entry in the journal with the window and your reason. Previews, rollbacks and `verify` are never held back by a window, since a rollback is a fix.

## Which day does a window over midnight belong to, and which time zone does it use?
A rule such as `"from": "22:00", "to": "06:00"` belongs to the day it starts. The clock is the one of this Mac, unless `window.json` names a zone: `{"tz": "Europe/Berlin", "deny": [...]}`. `deploys window` warns about keys, times and days it does not understand ([CLI.md](CLI.md)).

## How do I run a script before or after a deploy?
Put an executable file named `pre-deploy*` or `post-deploy*` into `~/.config/deploys/hooks.d`. It gets `DEPLOYS_PLATFORM`, `DEPLOYS_PROJECT`, `DEPLOYS_SHA` and, after the start, `DEPLOYS_STATE`. A `pre-deploy` hook that exits non-zero stops that start; a `post-deploy` hook cannot stop anything. Three examples are in [examples/config/hooks.d/](../examples/config/hooks.d/); the rules are in [CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd).

## Can a repo make `hooks.d` run a script on my Mac?
No. Hooks are read from your own config folder only, never from a repo or a shared `deploy-center.json`. A hook file that the group or others can write to, or that another account owns (root excepted), is not run; the message says what to `chmod`.

## What if a hook hangs?
After `DEPLOYS_HOOK_TIMEOUT` seconds (default 300; `0` means no limit) the hook is stopped and counts as failed. For a `pre-deploy` hook that means the start is refused. The limit needs `perl`, `timeout` or `gtimeout` on the machine; with none of them a hanging hook runs without a limit and can block the start.

## Is `hooks.d` the same as `deploys hooks install`?
No. `deploys hooks install` puts a Git `pre-push` hook into one repo, which shows which builds a push would start. `hooks.d` has nothing to do with Git: its scripts run around a deploy started from Deploy Center.

## Can I cap what builds cost in a month?
Yes, for Vercel: `deploys budget set 50` (dollars a month; `--strict` too). This is a check, not a hard cap: it uses charges up to yesterday plus an estimate, so a month can still end above the number. Before `deploy-changed --yes` starts anything it adds this month's charges up to yesterday and the plan's estimate; over the budget it stops unless you give `--force "why"`, which goes to the journal. Without `--strict` it warns and goes ahead when the charges cannot be read; with it, it stops. Render has no billing API and is not in the sum. [examples/config/budget.json](../examples/config/budget.json) is the file it writes.

## How do I let docs-only changes ship by themselves?
With a rule in `rules.json`: `when` the changed paths are only `docs/**` and CI is green, `then` `deploy`, and run the daily deploy with `--by-rules`. The window and the budget still count. `deploys rules check` shows each rule against each waiting project and what was unmet. Examples: [examples/config/rules-docs-ship.json](../examples/config/rules-docs-ship.json). See [CLI.md](CLI.md#rules).

## Which rule wins when two match, and how do I write "or"?
The first enabled rule that matches a project decides. All conditions inside one rule must hold (AND). For "five commits or three days" write two rules, as in [examples/config/rules-collect-then-ship.json](../examples/config/rules-collect-then-ship.json). A `deploy` rule without any condition is ignored, because it would deploy everything.

## How do I leave one project out of the list?
`deploys ignore my-project` leaves it out of `changed` and `deploy-changed`; `deploys ignore my-project --undo` counts it again and `deploys ignore --list` shows what is ignored. A team can ignore a project for everyone with `ignored` in `deploy-center.json`; a Mac can still count it again for itself ([TEAM.md](TEAM.md)).

## Where does a setting come from, and where is my config folder?
`deploys config` shows every setting in effect and where it came from (a shared file in a repo, or this Mac); `--json` gives the same for scripts. `deploys where` prints the config folder (`~/.config/deploys`, or `DEPLOYS_CONFIG`), the version and where the keys come from.

## Can a teammate or a CI job look without being able to deploy?
Yes: observer mode. Set `DEPLOYS_READONLY=1`, create the file `~/.config/deploys/readonly` (`deploys readonly on`), or list a GitHub login under `observers` in `deploy-center.json`. Every command that only reads still works; commands that start, stop or switch something refuse before they call anything. `freeze` stays allowed, since it only closes times ([TEAM.md](TEAM.md#2-observer-mode)).

## Does the two-person rule stop someone who has a Vercel login?
No. Team mode keeps a team consistent but enforces nothing: anyone with a Vercel or Render login can still deploy from the dashboard. To enforce it, use the platforms' roles and GitHub branch protection. Deploy Center makes the agreed way the easy way and writes down every exception ([TEAM.md](TEAM.md)).

## My scheduled GitHub workflow stopped without an error.
GitHub switches a `schedule:` workflow off when the repo has had no activity for 60 days, and a private repo that only holds the daily deploy is exactly that. Look at the Actions tab now and then, and let the workflow tell you when a run fails ([examples/README.md](../examples/README.md)).

## How do I deploy only what passed CI?
`deploys deploy-changed --when-green --yes` deploys the commit whose checks passed. Pending checks are waited for (up to `--wait`, default 30 minutes), red ones are skipped with the failed checks named, and a commit with no checks at all goes. In the app a red CI shows "CI is red" but does not hold a deploy back. See [SAFE-DEPLOY.md](SAFE-DEPLOY.md).

## How do I see what auto-deploy would cost before I turn it off?
`deploys simulate` estimates a month of auto-deploy next to deploying once a day, from the pushes on GitHub or GitLab and each project's average build; `deploys ledger` shows what turning it off has saved. Every number is an estimate and says so. See [SAVINGS.md](SAVINGS.md).

## Can an AI agent deploy for me?
Only if you allow it. The MCP server is read-only by default; the deploy and rollback tools exist only when it is started with `DEPLOYS_MCP_ALLOW_DEPLOY=1`, and even then it asks you before each one. Deny rules in Claude Code's settings can refuse them outright. See [CLAUDE-CODE.md](CLAUDE-CODE.md).

## Does turning off auto-deploy also stop preview builds?
Not always, and it differs per host. On Netlify and Cloudflare Pages the switch stops previews too unless you keep them with a rule; on Render, pull request previews are a separate setting; on Vercel an Ignored Build Step decides per branch. See [the host table](providers/README.md).

## What happens to a Vercel deploy hook when I disconnect Git?
It goes with the connection: Vercel keeps deploy hooks in a project's Git settings. After you connect the repo again, create the hook again and put its new address where the old one was used (a CMS, a cron job). Hooks of other hosts stay. `deploys triggers` lists what can still start a build. See [Auto-deploy](AUTO-DEPLOY.md).

## Can I turn production off and keep the previews?
Yes, on hosts that tell the two apart. **Netlify:** the second ignore rule on [its page](providers/netlify.md#trade-offs) skips only production builds from a push. **Cloudflare Pages:** production and previews have a switch each in the dashboard; `deploys cloudflare autodeploy-off` turns both off. **Vercel:** an [Ignored Build Step](GLOSSARY.md#ignored-build-step) that skips the production branch, with the repo left connected. **Render:** pull request previews are a setting of their own, apart from auto-deploy.

## Does Deploy Center merge pull requests?
Only if you turn it on. `deploys prs` keeps your open pull requests free of merge conflicts: it merges the base branch into a conflicting branch, with Claude Code when git cannot do it alone, and lets GitHub bring branches that are behind up to date. Merging green pull requests is a separate switch (`deploys prs set autoMerge on`). Both are off until you turn them on. [PRS.md](PRS.md)

## What is the speed mode?
`deploys speed on`, or the bolt in the main window, is for a backlog of many pull requests: it runs the PR rounds without the five-minute pause, in parallel. After a round that merged something it lets Autofix work on failed builds (`deploys speed set autofix off` switches that off); it deploys the changed projects only with `deploys speed set deploy on`, which is off by default. It is off by default. [PRS.md](PRS.md)

## Where are my Claude accounts kept?
Each account you add for these functions is its own folder under `claude-profiles/` in Deploy Center's settings folder, with mode 700. `deploys prs claude remove <name>` signs it out and deletes the folder. [SECURITY.md](../SECURITY.md#keys-and-secrets)

## What does the session counter show?
`deploys local-sessions` counts the Claude Code sessions on this Mac, flags tasks that should have been bundled on one repo, twins and idle sessions, and lists the extras you can close. [Local sessions](LOCAL-SESSIONS.md)

## How do I move Deploy Center to a new Mac?
`deploys settings export --out <file>` writes this Mac's settings (the remembered Vercel repos too) to one file without keys; `deploys settings import <file> --yes` on the new Mac writes it, keeping each replaced file as `.bak`. The journal moves with `deploys journal backup` and `restore`, and keys you set up again from a login or the keychain. [Guide](https://deploycenter.app/guides/move-deploy-center-to-a-new-mac/)

## Why do the waiting counts disappear for a while?
GitHub's hourly API budget for your login was nearly spent: under 300 calls left, only branch heads are read, so what has changes is still right but the counts wait for the reset. `deploys github-budget` shows what is left. [Guide](https://deploycenter.app/guides/github-api-rate-limit-with-many-repos/)

## Can I use `deploys` in a script or a cron job?
Yes. Every command ends with 0 when done, 2 on a wrong call and 1 on an error; `watch` and `deploy --wait` also say whether a deploy failed (1), could not be followed (3) or ran past `--timeout` (4). `--json` is on every command that lists something. [Guide](https://deploycenter.app/guides/use-deploys-in-scripts-exit-codes-and-json/)

## What happens to work a Claude Code session left behind?
`deploys repos stranded` lists folders with changes nobody committed or pushed, and `deploys repos rescue <folder> --yes` pushes them to a new branch with a draft pull request without touching the folder. [Repos](REPOS.md)

## Which editors and launchers can show it?
VS Code, Cursor and Windsurf (an extension), Neovim (a plugin), Emacs (a package), JetBrains IDEs and Zed (External Tools and tasks), Raycast and Alfred, SwiftBar or xbar in the menu bar, and your shell prompt or tmux. Each one calls the same `deploys` CLI, holds no keys, and deploys only after you confirm; JetBrains, Zed, Alfred, SwiftBar and the prompt only read. [Integrations](../integrations/README.md)

## Can a company hand out the iPhone app with an MDM?
Yes. Through Apple Business Manager the MDM installs, updates and removes the app and sends its configuration: the role, blocked projects, whether phone deploys are allowed, the app lock. Without an MDM, a setup link fills in the hosts, the Vercel team and the team file repo once per phone; the rules then come from the team file. [MDM](MDM.md)

## Is there single sign-on?
Not in Deploy Center itself: it has no accounts. You sign in at the hosts (GitHub, Vercel, Render), and their single sign-on applies; a GitHub token has to be authorized once for each organization that uses SAML, and the app shows the link. Roles come from GitHub teams, which your directory can keep in sync. [Keys](KEYS.md), [Teams](TEAM.md)

## Where is the data kept?
On each device: keys in the Keychain, settings and the journal on the Mac, the audit log on the iPhone. There is no Deploy Center server; the apps talk straight to the hosts. [Security model](SECURITY-MODEL.md), [iPhone data flow](IPHONE-DATA.md)

## Is there a central audit log?
No. Each Mac keeps its deploy journal and each iPhone its own audit log, both with a hash chain. Collect them on one Mac with `deploys audit import`, or send them as JSON lines to your SIEM. [Compliance](COMPLIANCE.md), [In a company](ENTERPRISE.md)

## How do I hear about new releases?
The app looks once a day by itself. Without the app, or to get an e-mail: on the [repository page](https://github.com/Pschmetzer/deploy-center) choose **Watch → Custom → Releases**, or subscribe to the [releases feed](https://github.com/Pschmetzer/deploy-center/releases.atom) in a feed reader.

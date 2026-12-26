# Deploy Center for Raycast

[Deutsch](README.de.md)

A walk-through with examples: [Deploys in Raycast, Alfred, SwiftBar and your prompt](https://deploycenter.app/guides/deploys-in-raycast-alfred-swiftbar-and-your-prompt/).

See which projects have commits waiting (Vercel, Render, Netlify, Cloudflare, AWS Amplify, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy and deploy hooks), and deploy them by hand, from Raycast.

[Deploy Center](https://github.com/Pschmetzer/deploy-center) turns off Git auto-deploy on Vercel and
Render, so a push no longer starts a build. This extension is a front end for its `deploys` CLI:
it reads what is waiting and starts a deploy, a rollback or stops a build only when you confirm it.

Which host can do what (roll back, stop a build, deploy the exact commit) comes from
`deploys providers --json`, a local read. `--dry-run` is sent to `deploys rollback` only when the
CLI's help names it: an older CLI passed it on to the host's real rollback.

<!-- Screenshots: add 2000×1250 PNGs to metadata/ before submitting (see PUBLISHING.md). -->
<!-- ![Waiting Deploys](metadata/deploy-center-1.png) -->
<!-- ![Deploy Status](metadata/deploy-center-2.png) -->
<!-- ![Deploy All Changed](metadata/deploy-center-3.png) -->

## Commands

| Command | What it shows | Actions |
|---|---|---|
| **Waiting Deploys** | Projects with commits or PRs not live yet, with the age of the oldest waiting commit (`deploys changed --json`). | Deploy (asks first), Show Waiting Changes (why it counts and the commits and files, from `deploys explain` and `deploys diff`; reads only), Why Is It Not Live? (what holds it back and the command that clears each, from `deploys why`; reads only), Snooze… (6 hours to 1 week, `deploys snooze`; Undo in the toast), Open Site, Open Dashboard, Copy Release Notes, Show in Deploy Center |
| **Search Projects** | Every project on every platform that is on, failed first, then building, waiting and up to date, with its commits and PRs waiting (`deploys changed --json`, ignored and snoozed projects not counted) and its state (`deploys status --json --no-github`). A snoozed or ignored project says so (`deploys snooze --list`, `ignore --list`), with Unsnooze or Stop Ignoring. | Deploy (asks first; for an up-to-date project "Deploy Again" comes last), Show Waiting Changes, Snooze…, Stop Build (asks first), Copy Build Error, Show Log, Preview Rollback (its rollback asks first), Open Site, Open Dashboard, Copy Release Notes, Show in Deploy Center |
| **Deploy Status** | Projects building right now, and projects whose newest deploy failed (`deploys status --json --no-github`); "changes waiting" comes from `deploys changed --json`, so ignored and snoozed projects are not marked. | Stop Build (building ones, where the host can cancel; asks first), Copy Build Error and Show Log (failed ones), Open Site, Open Dashboard, Copy Release Notes, Show in Deploy Center |
| **Deploy Center Menu Bar** | In the menu bar: how many projects wait, the icon red when a newest build failed. Every 10 minutes it reads `deploys changed --json` (what waits; ignored and snoozed projects left out, as in Waiting Deploys) and `deploys status --json --no-github` (building, failed). | Click a failed project to copy its build error; open Waiting Deploys |
| **Timeline** | What happened in the last 7 days, newest day first: deploys, failures, rollbacks, forced starts (`deploys timeline --json`). | Show in Deploy Center, Copy Line, Refresh. Only reads. |
| **Idle Projects** | Projects with no deploy for 90 days or more, or never deployed (`deploys idle --json`): candidates to pause. | Copy Name, Refresh. Pausing is yours to do. |
| **Certificates** | The TLS certificate of every project's address, custom domains and the platform's own, with the days it has left (`deploys domains --json`): expired, renew soon (under 30 days), could not be read, valid. | Open Address, Copy Address, Refresh. Only reads. |
| **Deploy Costs** | What the next deploy would start and what it would cost, per project (`deploys plan --json`). An estimate (build minutes times a rate), not a bill. | Show in Deploy Center, Copy Name, Refresh. Nothing starts here. |
| **Rollback Preview** | Pick a project on a host that can roll back: the deploy that is live and the one production would go back to. Vercel and Render name that deploy themselves (`deploys rollback <project> --dry-run --json`); otherwise it is a guess from `deploys history <project> 10 --json` (previews and failed builds skipped). | Roll Back Production (asks first, naming the deploy), Show in Deploy Center, Refresh |
| **Is It Live?** | Type a commit or a pull request (`#42`): per project, live since when, not live yet, or unknown (`deploys is-live <ref> --exit-zero --json`; GitHub through gh, and the journal). Only reads. | Copy Summary, Copy Deploy Command (for a project that waits; nothing runs from here), Ask Again |
| **Site Checks** | DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression, head tags, TLS versions, missing pages, security.txt, images, the sitemap and accessibility of the production sites in one run, each with what needs a look (`deploys site-check --exit-zero --json`; DNS answers and ordinary requests to your sites). Only reads. | Copy as Markdown, Copy Command, Check Again |
| **Repo Checks** | Security alerts, secret and code scanning, branch protection, risky workflows, runtimes, repo hygiene and bot pull requests of the projects' GitHub repos in one run, one line each with what needs a look (`deploys repo-check --markdown --exit-zero`; reads GitHub with `gh`). Only reads. | Copy as Markdown, Copy Command, Check Again |
| **Costs** | What Vercel charged this month, by project (last 7 days, with the price of one build) and by day (`deploys costs 31`). | Copy Summary, Refresh. Only reads. |
| **Search Journal** | The journal of the last 90 days (`deploys journal export`): every word you type must be in the project, platform, result or text. | Copy Line, Show in Deploy Center, Refresh. Only reads. |
| **Guard Status** | Is the guard on, when it ran last and what it did, the running allowances, and whether deploys are closed now (deploy freeze, with its rules). | Refresh. Only reads; it never runs the guard. |
| **Deploy Center Costs Menu Bar** | This month's charges (`$12.35`, a `+` when days could not be read) and a lock while deploys are closed; its menu has the freeze and the guard. Read every 30 minutes. | Open Costs, Search the Journal, Refresh. Only reads. |
| **Deploy Project** | Type a project name after the command (`platform:name` when a name is on two platforms). | Deploy (asks first) |
| **Deploy All Changed** | The same list as Waiting Deploys. Nothing starts until you press ↵ and confirm. | Deploy All (asks first, with every project named) |

Before every deploy question the extension reads `deploys preview <project> --json` (it starts nothing; at most
30 s, left out when it fails) and adds what it knows: the risk and its reasons, a closed deploy window (the
start would be refused), a rule that says hold, an exceeded budget and your checklist. The preference
**Deploy Question → Show the deploy preview** turns it off.

The **Waiting Deploys** header also shows what the next deploy would cost ("next deploy ≈ $1.20"), read from `deploys plan --json` apart from the list. It is an estimate; when it cannot be worked out, the list simply shows no figure.

Copy Build Error copies the first error block of the newest build log, with keys and tokens masked
the same way as the Mac app and the VS Code extension, ready to paste into Claude Code or a chat.
The extension's texts are English only: Raycast extensions have no localization.

Deploy All starts exactly the projects in the list you confirmed, in one
`deploys deploy-changed --yes --json` (the CLI's rules: freeze, deploy window, start lock). It
first asks the CLI what it would start; if that is not the confirmed list (a push came in), nothing
starts. Each row then shows "started" or "not started", the list is read again, and Deploy All
stays off until you open the command again.

### Raycast AI

With Raycast AI you can ask `@deploy-center`, for example "what is waiting?". It has five tools:

- **Get Waiting Deploys** and **Get Deploy Status** only read.
- **Get Why It Is Not Live** says what holds a project back; if its newest deploy failed, it adds the first error of the
  build log, with keys and tokens masked. **Get Rollback Preview** says which deploy production would go back to. Both
  only read; no tool can roll back.
- **Deploy a Waiting Project** deploys one waiting project to production. Raycast asks you first and shows the project,
  the commit and what waits. If the branch has a newer commit by then, or the project does not wait, nothing starts.

What the tools return (project names, commit messages, build log lines) goes to the AI model you chose in Raycast.

## Requirements

- macOS with [Deploy Center](https://github.com/Pschmetzer/deploy-center/releases) installed, or the `deploys` CLI alone.
- The logins Deploy Center uses: `vercel login`, a Render key (`deploys render set-key`), and `gh auth login` for the waiting commits.

The extension looks for `deploys` in this order:

1. the **Path to deploys** preference,
2. `/Applications/Deploy Center.app/Contents/Resources/deploys`,
3. `~/Applications/Deploy Center.app/Contents/Resources/deploys`,
4. every folder on `PATH`.

Raycast starts commands with a short `PATH`. Homebrew's folders (`/opt/homebrew/bin`,
`/usr/local/bin`) are always added, so `jq`, `gh` and `vercel` from Homebrew are found. If `vercel`
lives somewhere else (for example a global npm folder), add that folder under **Extra PATH**.

`deploys` gets only part of the Raycast's environment: the system basics, proxies, `DEPLOYS_*` and the
keys of the hosts (`VERCEL_TOKEN`, `RENDER_API_KEY`, `FLY_API_TOKEN` … and their `<NAME>_CMD`). If a
key command needs more (`op read` with `OP_SERVICE_ACCOUNT_TOKEN`, Vault's `VAULT_ADDR`), list those
names in `DEPLOYS_PASS_ENV`, comma separated, in the environment the Raycast starts with.

## Errors

- **Deploy Center's CLI was not found**: install the app, or set **Path to deploys**.
- **Not logged in**: the message from `deploys` says which login is missing.
- **Some projects could not be read**: shown as the first row. The list holds what could be read;
  what is missing is not counted as up to date.

## Privacy

The extension runs `deploys` on your Mac and nothing else. It sends no data anywhere itself.

# Deploy Center for VS Code, Cursor and Windsurf

[Deutsch](README.de.md)

See what is merged but not live on Vercel, Render and every other platform `deploys` knows, right where you code, and deploy it by hand
in one click. It is the editor side of [Deploy Center](https://deploycenter.app): auto-deploy
stays off, and nothing builds unless you click **Deploy** and confirm.

Made for AI coding. When Claude Code or Cursor merges a few PRs, the status bar says
`⏳ 7 commits waiting`. When a build fails, **Copy for AI** puts the first error block on the clipboard,
ready to paste back into the agent.

A walk-through: [Deploy from VS Code, Cursor or Windsurf](https://deploycenter.app/guides/see-and-deploy-from-vs-code-cursor-or-windsurf/).

## What it shows

- **Status bar:** `⏳ 7 commits waiting` (`⏳ 3 waiting`, counting projects, when a commit count is not known for all) for the projects whose repo matches this folder's git remote
  (or all projects when none match), plus `1 failed` and `2 building` when there are any.
  Click it for **Deploy** (with confirmation), **Open site**, **Show log** and **Copy release notes**.
- **Costs of the month:** a second status bar item, `$ 12.35`, with this month's Vercel charges (from `deploys costs`; a `+` means some days could not be read). It is read at most every 30 minutes; the setting `deployCenter.showCosts` turns it off.
- **Deploy freeze:** when `window.json` has closed times (`deploys freeze`), a status bar item says `Deploys closed` (with the rules and the reason in its tooltip) or `Deploy window open`. The main tooltip repeats it while it is closed. Nothing is shown without closed times.
- **View "Waiting Commits"** in the Explorer: each waiting project with its commit count, most first. Open one for the newest commit's message, the pull requests, how long it has waited and its repo.
- **Tree "Deploy Center"** in the Explorer: each project with its waiting commits and PRs, how
  long they have waited, and whether it is building or failed. Refresh is in the view's title bar.
- **Failed builds:** **Show log** opens the build log as a read-only document (the "Deploy Center" output channel keeps its warnings and deploy results).
  **Copy for AI** copies the first error and the lines around it, with tokens and keys masked. A build that fails
  while you work is reported once, whoever started it.
- **A log with colours:** errors, warnings and links stand out, and a failed build's log opens at its first error (the rule of **Copy for AI**). **Go to First Error** in the log's title jumps back there.
- **Tools for the editor's agent:** see [below](#tools-for-the-editors-agent).

## Commands

| Command | What it does |
|---|---|
| Deploy Center: Deploy Waiting for This Repo | Every waiting project of this folder's repo, after one confirmation |
| Deploy Center: Refresh | Read the projects again |
| Deploy Center: Show Actions | The status bar's quick pick |
| Deploy Center: Show Build Log / Copy Build Error for AI / Copy Release Notes / Open Site / Open Dashboard | For one project |
| Deploy Center: Go to First Error | In an open build log: puts the cursor on the first error line |
| Deploy Center: Show Waiting Changes | For a project with something waiting: why it counts as changed and the commits and files that are not live yet (`deploys explain`, `deploys diff`), as a read-only document. Reads only |
| Deploy Center: Snooze a Waiting Project | Leaves a waiting project out of "waiting" and `deploy-changed` for 6 hours to a week (`deploys snooze`); it comes back by itself, and the message has Undo. Deploys nothing |
| Deploy Center: Deploy Preview | Where the platform has previews (Vercel, Cloudflare Pages, AWS Amplify): the newest commit at a preview address, after a confirmation; production stays |
| Deploy Center: Preview a Rollback | Where the platform can roll back: what a rollback would go back to, from `deploys rollback <p> --dry-run --json` (Vercel and Render name the exact deploy), with an older CLI a guess from the deploy history. It changes nothing; its "Roll back…" button only opens the confirmation of Roll Back Production |
| Deploy Center: Show Recent Deploys | The last 7 days from the journal (`deploys timeline --json`, a local file): deploys, failures, rollbacks, stops, newest first, only this repo's projects when the folder matches one. Pick an entry for its project's actions. Also the history button in the tree's title bar |
| Deploy Center: Show Deploy Freeze / Show This Month's Costs | The closed times and the month's charges, read now |
| Deploy Center: Is This Commit Live Yet? | The commit checked out here (or `#42`), per project: live since when, or not yet (`deploys is-live`). Reads only |
| Deploy Center: Check the Production Sites | DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression, head tags, TLS versions, missing pages, security.txt, images, the sitemap and accessibility in one run, with what needs a look (`deploys site-check`). Reads only; Copy copies the text |
| Deploy Center: Check the Repos | Security alerts, secret and code scanning, branch protection, risky workflows, runtimes, repo hygiene and bot pull requests of the projects' GitHub repos in one run (`deploys repo-check`). Reads only; Copy copies the Markdown list |
| Deploy Center: Why Is It Not Live? | For a waiting or failed project: what holds it back (snooze, lock, deploy window, a failed build, a hold rule, nothing new), each with the command that clears it (`deploys why`). Also in the project menu and the tree's context menu. Reads only; "Copy commands" copies those commands and runs none |
| Deploy Center: Roll Back Production | Where the platform can roll back: production back to the deploy before, after a confirmation |
| Deploy Center: Stop a Running Build | A project that is building, where the platform can cancel: stops that build after a confirmation; production stays. Also the ⏹ button on a building project in the tree |

Which platform can do what (preview, rollback, stopping a build, deploying the exact commit) comes from
`deploys providers --json`, read once (a local read, no network). With a CLI too old for it, a built-in
list of the platforms that ship with Deploy Center answers.

## Tools for the editor's agent

With VS Code 1.95 or newer, Copilot's agent mode can use three tools without an MCP server to set up (other editors
where they offer the same interface, `vscode.lm`). In the chat you can also name them:

| Tool | What the agent gets |
|---|---|
| `#deploysWaiting` | The projects whose merged commits are not live yet, with the newest commit |
| `#deploysStatus` | Every project with the state of its newest deploy |
| `#deploysLog` | The first error block of a project's newest build log, tokens and keys masked |

They only read; none can deploy or roll back. What they return goes to the model your editor uses: project
names, commit messages and, for the log, lines of the build. The [MCP server](../mcp/README.md) can do more.

## Tasks

Terminal → Run Task → deploys lists read-only tasks: `changed`, `status`, `site-check` and `logs <platform:name>`
for each project. A task runs the CLI as a process (no shell). In a build log, lines like `src/app.ts:42:7 - error …`
become problems (problem matcher `$deploys-build`): a click opens the file at that line. In `tasks.json`:
`{ "type": "deploys", "command": "logs", "project": "vercel:web" }`. No task deploys or rolls back.

## Languages

English and German, following the editor's display language (`Configure Display Language`).
The text that **Copy for AI** puts on the clipboard stays English.

## Needs

The `deploys` CLI, which comes with the free Mac app. It is looked for in this order:

1. the setting `deployCenter.cliPath`,
2. `/Applications/Deploy Center.app/Contents/Resources/deploys`,
3. `~/Applications/Deploy Center.app/Contents/Resources/deploys`,
4. `deploys` on `PATH` (also `/opt/homebrew/bin` and `/usr/local/bin`).

Without it, the status bar says `deploys not found` and offers the download and the setting.

`deploys` gets only part of the editor's environment: the system basics, proxies, `DEPLOYS_*` and the
keys of the hosts (`VERCEL_TOKEN`, `RENDER_API_KEY`, `FLY_API_TOKEN` … and their `<NAME>_CMD`). If a
key command needs more (`op read` with `OP_SERVICE_ACCOUNT_TOKEN`, Vault's `VAULT_ADDR`), list those
names in `DEPLOYS_PASS_ENV`, comma separated, in the environment the editor starts with.

In a remote window (SSH, WSL, Dev Container) the extension runs on your own machine, where the app
and your logins are (`extensionKind: ui`). It cannot read the remote folder's git remotes from
there, so with `deployCenter.scope` set to `auto` it shows every project.

## Settings

| Setting | Default | |
|---|---|---|
| `deployCenter.cliPath` | empty | Full path to `deploys` |
| `deployCenter.scope` | `auto` | `auto`: this repo's projects, else all. `repo`: only this repo's. `all`: every project |
| `deployCenter.pollMinutes` | `5` | How often to check while the window has focus. It also checks when the window gets focus again (at most once a minute) |
| `deployCenter.timeoutSeconds` | `120` | How long one CLI call may take |
| `deployCenter.logLines` | `200` | Lines of build log to show |
| `deployCenter.showCosts` | `true` | The month's Vercel charges in the status bar |
| `deployCenter.previewBeforeDeploy` | `true` | Read `deploys preview` before the deploy question and add its risk, a closed deploy window, a hold rule, the budget and your checklist to it |

## How it works

Every few minutes it runs `deploys changed --json` (what waits, from GitHub) and
`deploys status --json --no-github` (building and failed, no GitHub calls), with `execFile`,
an argument list and a timeout, never a shell. Before the deploy question it reads `deploys preview <name> --json` (it starts nothing; at most 30 s, left out when it fails).
A deploy is `deploys <platform> deploy-json <name>`,
which takes the same one-minute start lock as the app, so a double click cannot start two builds.
Logs, release notes and the site address come from `deploys logs`, `deploys notes` and `deploys open`;
a rollback is `deploys <platform> rollback <name> --yes` and stopping a build `deploys <platform> cancel <name> --yes`, both only after a confirmation.

It does not read or send anything else (an agent that uses the tools above gets their answers). No telemetry.

## Develop

```bash
cd integrations/vscode
npm ci
npm test          # unit tests against a stand-in deploys
npm run build     # dist/extension.js
npm run package   # deploy-center-<version>.vsix
```

Press F5 in VS Code with this folder open to try it in an Extension Development Host, or install
the `.vsix` with **Extensions: Install from VSIX…** (in Cursor and Windsurf too).
Publishing: [PUBLISHING.md](PUBLISHING.md).

# Integrations

Small add-ons that call the `deploys` CLI. Each one only reads, except the GitHub Action when a
workflow sets `deploy: true` (also the digest's approve workflow, after a person approved), the MCP server when it is started with `DEPLOYS_MCP_ALLOW_DEPLOY=1`, and the Raycast extension, the VS Code extension, the Neovim plugin and the Emacs package after you confirm a deploy. Auto-deploy
stays off: nothing here deploys unless a person asks for it.

| Folder | What it does | Writes? |
|---|---|---|
| [action/](action/) | A GitHub Action that lists what has changes (`deploys changed --json`), and deploys only with `deploy: true`. It includes an example workflow for a `[deploy]` commit marker. | deploys only with `deploy: true` |
| [protection-rule/](protection-rule/) | A GitHub deployment protection rule: asks `deploys preview` and the commit's checks, then approves, rejects or leaves the deployment waiting. Only comments unless started with `--yes`. | approves or rejects deployments, only with `--yes` |
| [hooks/](hooks/) | A git `pre-push` hook. It warns how many builds a push would start on projects that still deploy on push. | no |
| [gh-extension/](gh-extension/) | `gh deploys …`: the CLI as a GitHub CLI extension; every argument goes to `deploys` unchanged. |
| [agent-rules/](agent-rules/) | Rules to copy for Cursor (`.cursor/rules`) and agents that read `AGENTS.md`: what to read with `deploys`, and to start nothing unasked. |
| [badge/](badge/) | An SVG badge per project, for example `deployed · 2026-12-01 · 4 commits waiting` (the date the live commit went live). No server needed. | SVG and JSON files in a folder you name |
| [statuspage/](statuspage/) | A static "what shipped when" page (`index.html`, an Atom feed, `status.json`) for the projects you list, with an optional site check. Any static host. | the page files in a folder you name |
| [backstage/](backstage/) | A card for the Backstage catalog: what is waiting, when the project was last live and a risk level, read from the status page's `status.json`. | nothing |
| [notify/](notify/) | A daily summary ("live today / waiting") sent to one or more webhooks: Discord, Slack-compatible (Mattermost, Rocket.Chat), ntfy, Telegram, Microsoft Teams, Google Chat, Matrix hookshot, Pushover or your own jq template; `--event` posts one deploy as Slack blocks, a Discord embed or a Teams Adaptive Card with status, duration, link and a rollback hint; e-mail over SMTP; `watch.sh` posts each deploy as it ends from the journal, routed per project and event, with quiet hours and bursts grouped. | messages to your webhooks |
| [claude-code/](claude-code/) | A Claude Code plugin: fifteen skills (`/deploy-center:deploys-*`), and a read-only reminder after `git push`. It deploys only after you say yes. Install: `/plugin marketplace add Pschmetzer/deploy-center`, then `/plugin install deploy-center@deploy-center`. See [docs/CLAUDE-CODE.md](../docs/CLAUDE-CODE.md). | deploys after your yes |
| [mcp/](mcp/) | An MCP server for AI coding agents (Claude Code, Claude Desktop, Cursor, VS Code). Read-only tools for what is waiting, building, release notes, logs, the journal (search, chain check), a rollback preview, costs, the site and repo checks and more, and ten prompts (ship check, why not live, site health, incident …); deploy, rollback and stopping a build of one project only with `DEPLOYS_MCP_ALLOW_DEPLOY=1`. | deploys only with `DEPLOYS_MCP_ALLOW_DEPLOY=1` |
| [raycast/](raycast/) | A Raycast extension with 18 commands: Waiting Deploys, Deploy Status, Search Projects, Timeline, Idle Projects, Certificates, Deploy Costs, Costs, Rollback Preview, Is It Live?, Site Checks, Repo Checks, Search Journal, Guard Status, Deploy All Changed, Deploy Project and two menu-bar items (the waiting count and the costs). It deploys only after a confirmation. Not on the Raycast Store yet ([PUBLISHING.md](raycast/PUBLISHING.md)). | deploys after a confirmation |
| [alfred/](alfred/) | Alfred Script Filters: building, failed and waiting projects (↵ shows one in Deploy Center, ⌘↵ opens its site), the cost of the next deploy, a rollback preview, this month's costs, the timeline, a journal search, the guard's state and the fifteen site checks. Read-only. | no |
| [swiftbar/](swiftbar/) | A menu-bar plugin for SwiftBar and xbar: `✗1 ⚙1 ⏳3` (failed, building, waiting) for people who use the CLI without the Mac app; a click shows a project in Deploy Center, its submenu opens the build log or the site. Read-only. | no |
| [oh-my-zsh/](oh-my-zsh/) | An oh-my-zsh plugin: tab completion for `deploys` and three read-only aliases. | no |
| [prompt/](prompt/) | A segment for the shell prompt (Starship, zsh, bash, fish, Nushell), the tmux or Zellij status line, WezTerm, SketchyBar, Hammerspoon or Übersicht on macOS and Waybar, Polybar, i3blocks or the Xfce panel on Linux: `✗1 ⚙1 ⏳3`, from a cache that refreshes in the background, so the prompt never waits. Read-only. | a small cache file |
| [streamdeck/](streamdeck/) | Text for Elgato Stream Deck keys (failed, building, waiting) from the prompt cache, and a key that opens the app. Read-only; no key deploys. | the prompt cache |
| [chat-command/](chat-command/) | An example Slack slash command for a server of yours: `/deploy status`, `waiting`, `failing`, `why <project>`. Checks Slack's signature; no word typed in the chat starts anything. | nothing |
| [vscode/](vscode/) | A VS Code extension, also for Cursor and Windsurf (Open VSX): `⏳ 3 waiting` in the status bar for this folder's repo, a project tree, deploy with confirmation, the build log and "Copy for AI", "Is This Commit Live Yet?", "Why Is It Not Live?", the site and repo checks, costs and a rollback preview. Deploys, rolls back or stops a build only after a click and a confirmation. | deploys after a click and a confirmation |
| [neovim/](neovim/) | A Neovim plugin: `:Deploys` lists failed, building and waiting projects, with why it is not live, the build log, "is this commit live yet?" and `✗1 ⚙1 ⏳3` for the statusline. `:DeploysDeploy` deploys only after you confirm. | deploys after you confirm |
| [emacs/](emacs/) | An Emacs package: `M-x deploy-center` lists failed, building and waiting projects, with why it is not live, the build log, "is this commit live yet?" and `✗1 ⚙1 ⏳3` in the mode line. `deploy-center-deploy` deploys only after you type yes. | deploys after you type yes |
| [ide/](ide/) | External Tools for JetBrains IDEs (IntelliJ IDEA, WebStorm, PyCharm and the rest) tasks for Zed and a Sublime Text build system: what builds, failed and waits, why a project is not live, its build log and "is HEAD live?", for the project of the open folder. Read-only. | no |
| [fzf/](fzf/) | A project picker for the terminal with fzf: failed, building, waiting and live in one list, `deploys why` in the preview, the build log and the site on a key; Enter prints `platform:name` for other commands. ctrl-d deploys only after a y/N question. | deploys after a y/N question |
| [rofi/](rofi/) | The same list in rofi, wofi, fuzzel, bemenu or dmenu on Linux: pick a project, then why it is not live, the site, the build log in a terminal, or a deploy behind a second menu that starts on "No". | deploys behind a second menu |
| [worker/](worker/) | What waits, without a Mac: a small receiver for GitHub's push webhook, as a Cloudflare Worker or with Node on your own server. It lists the commits not live yet and starts nothing. | its own list |
| [discord-command/](discord-command/) | `/waiting`, `/failing`, `/status` and `/why` in Discord: a small HTTP endpoint on your own server. It only reads and answers listed ids. | its own list |
| [digest/](digest/) | A daily digest of what waits, agent and human commits apart, as Markdown, an issue and a webhook message. A person approves with a button or the `deploy-approved` label; an example workflow then deploys only the approved projects. | an issue and a message; deploys only what a person approved |
| [docker/](docker/) | A Linux image with `deploys` and its tools, for CI, and a second one (`Dockerfile.cron`) that runs read-only jobs on a schedule on a server (reports, the status page, notify). | no |
| [devcontainer/](devcontainer/) | A dev container feature that installs `deploys`, for Codespaces and other dev containers. | no |
| [lib/](lib/) | Shared shell helpers of the add-ons (posting to webhooks, reading the project list). | - |
| [tests/](tests/) | The tests of the add-ons (`tests/run.sh`), with stand-ins for `deploys`, `curl` and `gh`. | - |
| [vercel-shim/](vercel-shim/) | A small `vercel` in front of the real Vercel CLI that hands it the token Deploy Center keeps in the keychain, so a plain `vercel` no longer asks to log in again. It never starts a build of its own. | no build of its own |
| [VERIFY.md](VERIFY.md) | How to check a release: SHA-256, `codesign`, `spctl`; the `.vsix`, the Docker image and pinning the Action to a commit. | - |

Walk-throughs on the website, one per add-on:

- action: [Deploy to Vercel from GitHub Actions](https://deploycenter.app/guides/deploy-to-vercel-from-github-actions/)
- hooks: [See how many builds a git push starts](https://deploycenter.app/guides/see-how-many-builds-a-push-starts-before-you-push/)
- badge: [A deploy status badge in your README](https://deploycenter.app/guides/deploy-status-badge-in-your-readme/)
- statuspage: [Set up a status page for your deploys](https://deploycenter.app/guides/deploy-status-page/)
- notify: [Send each deploy to Slack, Discord, Teams or ntfy](https://deploycenter.app/guides/send-each-deploy-to-slack-discord-teams-or-ntfy/)
- claude-code: [The Claude Code plugin](https://deploycenter.app/guides/claude-code-plugin-deploy-only-after-your-yes/)
- raycast, alfred, swiftbar, prompt: [Deploys in Raycast, Alfred, SwiftBar and your prompt](https://deploycenter.app/guides/deploys-in-raycast-alfred-swiftbar-and-your-prompt/)
- vscode: [Deploy from VS Code, Cursor or Windsurf](https://deploycenter.app/guides/see-and-deploy-from-vs-code-cursor-or-windsurf/)
- neovim: [Deploy status and deploys by hand in Neovim](https://deploycenter.app/guides/deploy-status-and-deploys-in-neovim/)
- emacs: [Deploy status and deploys by hand in Emacs](https://deploycenter.app/guides/deploy-status-and-deploys-in-emacs/)
- ide: [Deploy status in JetBrains IDEs and Zed](https://deploycenter.app/guides/deploy-status-in-jetbrains-ides-and-zed/)
- fzf: [Pick and deploy a project with fzf](https://deploycenter.app/guides/pick-and-deploy-a-project-with-fzf/)
- rofi, prompt on Linux: [Deploy status on Linux: Waybar, rofi and tmux](https://deploycenter.app/guides/deploy-status-on-a-linux-desktop-waybar-rofi-and-tmux/)
- digest: [Approve agent deploys once a day from a digest](https://deploycenter.app/guides/approve-agent-deploys-once-a-day-from-a-digest/)
- docker: [Read-only deploy reports on a server with Docker](https://deploycenter.app/guides/read-only-deploy-reports-on-a-server-with-docker/)
- vercel-shim: [Stop the Vercel CLI asking you to log in again](https://deploycenter.app/guides/stop-the-vercel-cli-asking-you-to-log-in-again/)

Tests: `integrations/tests/run.sh`. They use a stand-in `deploys`, `curl` and `gh`, so they need no
network and no accounts. The MCP tests also need `node` and `npm ci` in `mcp/`, the Action and
approve-workflow tests need `ruby`, and the VS Code tests `npm ci` in `vscode/`; each part says
`skip …` when its tool is missing.

## What is tested, and what is not

| Add-on | Tested here (stand-ins, no network) | Not tested by the project |
|---|---|---|
| MCP server | every tool, the server's own confirmation (yes, no, cancel, no tick, no elicitation), limits, timeouts, masking | a real deploy through each host (Claude Code, Claude Desktop, Cursor, VS Code) |
| Action | the steps' scripts (changed, only/exclude, dry-run, deploy, wait for builds, risk gate, setup checks) | a run on GitHub's runners against real accounts |
| Digest and approve workflow | the scripts, the issue and message texts, the approval checks | a run on GitHub and a real post |
| Notify, badge, status page | the texts, payloads, files and failure cases; `watch.sh` routes, quiet hours, bursts, escalation and owners (`tests/notify-watch.sh`) | a real post, a published page |
| Claude Code plugin | the hook (which commands count), the files with `claude plugin validate` when installed | a session against real accounts |
| pre-push hook | which pushes start builds, the timeouts | — |
| VS Code extension | the CLI runner, the model, the masker, scoping; the controller against a stand-in `vscode` (confirmation, double start, deploy a repo, failures, Copy for AI) | inside a real editor (no `@vscode/test-electron` run) |
| Neovim plugin | the list and its order, a name on two hosts, why, is-live, Cancel starts nothing, Deploy starts only the provider's deploy, German texts, a CLI that fails or is missing (headless Neovim) | inside your own Neovim setup |
| Emacs package | the list buffer and its order, a name on two hosts, why, log, is-live, "no" starts nothing, "yes" starts only the provider's deploy, German texts, a CLI that fails or is missing, the mode-line mode, byte-compiling (batch Emacs, ERT) | inside your own Emacs setup |
| Raycast extension | type check, lint, unit tests (`npm test`: the lists, the log rules, the plan drift); the log rules are the same as VS Code's | the commands in Raycast |
| Alfred filter | the JSON items, sorting, the query, a CLI that fails, the name check | inside Alfred |
| SwiftBar plugin | the title and the menu lines, the links, German texts, a CLI that fails, no deploy item | inside SwiftBar or xbar |
| Prompt segment and SketchyBar | the counts, the tmux colours, the Waybar JSON and the Xfce Generic Monitor tags (German too), the background refresh and its lock, a fresh cache that starts nothing, a CLI that fails; the SketchyBar label and colours | inside a real shell, tmux, Waybar, the Xfce panel or SketchyBar |
| IDE wrapper (JetBrains, Zed, Sublime Text) | the project of the folder's remotes (GitHub, GitLab, several, `upstream` left out), why, logs, is-live and its commit check, German texts, a missing CLI; the Zed tasks and the Sublime build system call only known commands | inside the IDEs |
| fzf picker | the list and its order, German texts, deploy answered no or yes, a CLI that gives no list | inside fzf |
| rofi and dmenu menu | the rofi script mode and `--menu` with a stand-in menu: the list, the actions, the second menu with No first, no starts nothing, yes runs only the host's deploy, German texts, a missing `deploys-fzf.sh` | inside rofi, wofi, fuzzel or dmenu |
| vercel shim | which `vercel` it runs (also through a symlink and with two copies in PATH), when it reads the keychain token, no token for `build` and `dev`, no loop when it would call itself | on a Mac with a real keychain and the real Vercel CLI |
| Docker image | builds and runs `doctor` (by hand) | a run against real accounts |

A part whose tool is missing (nvim, emacs, fzf, the VS Code or MCP packages) is skipped and counted at the end of
`tests/run.sh`, as is the plugin hook's "no `deploys` on PATH" check where Deploy Center.app is installed. `REQUIRE_ALL=1`
turns every skip into a failure.

## Reading every project

The badge, notify, the status page and the hook need every project, including the ones that are up to
date. That is `deploys list --json`: every provider that is on and set up (see [lib/projects.sh](lib/projects.sh)).
Render is read only when a key is there, in `RENDER_API_KEY` or the Mac keychain. With a Render
key that is wrong or expired, `deploys render list --json` fails within a minute and says so
(HTTP 401/403). Set a working key, or remove the wrong one.

<p align="center"><b>English</b> · <a href="README.de.md">Deutsch</a></p>

<h1 align="center">Deploy Center</h1>

<p align="center"><b>Turn off auto-deploy on Vercel, Render and more. Deploy what changed with one click.</b><br>
Your agent pushes 40 times. You deploy once.<br>
Works great with Claude Code: let the agent push, you decide what ships.</p>

<p align="center">
  <a href="https://github.com/Pschmetzer/deploy-center/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Pschmetzer/deploy-center?label=release"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple">
  <a href="#install"><img alt="Homebrew cask" src="https://img.shields.io/badge/brew-cask-orange?logo=homebrew&logoColor=white"></a>
  <a href="https://github.com/Pschmetzer/deploy-center/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Pschmetzer/deploy-center/actions/workflows/ci.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-green"></a>
</p>

<p align="center"><img src="docs/images/app.png" width="900" alt="Deploy Center: 149 PRs waiting to deploy, Vercel build costs of the last 7 days and the projects with commits waiting"></p>
<p align="center"><sub>The author's real build bill: $99 in 7 days. Project names hidden by demo mode.</sub></p>

<details>
<summary><b>More screenshots</b></summary>

| | |
|---|---|
| <img src="docs/images/main-dark.webp" width="430" alt="Main window in dark mode: projects with commits waiting to go live and the build costs of the last 14 days"><br><sub>What waits to go live, and what builds cost</sub> | <img src="docs/images/details-dark.webp" width="430" alt="Details sheet of a project: the commit that is live, CI status and the three commits waiting"><br><sub>Details: what is live, what waits, CI status</sub> |
| <img src="docs/images/log-dark.webp" width="430" alt="Build log with the first error highlighted, and the Jump to the first error and Copy for Claude buttons"><br><sub>Build log: jump to the first error, copy it for Claude</sub> | <img src="docs/images/settings-dark.webp" width="430" alt="Settings, Autofix section: routine, API token, check every 10 minutes, test without sending"><br><sub>Autofix: a failed build becomes a fix PR</sub> |
| <img src="docs/images/menu-dark.webp" width="300" alt="Menu bar menu: commits waiting per project, Open Deploy Center, Deploy everything with changes"><br><sub>The menu bar: what waits, at a glance</sub> | |

<sub>Demo mode: project names are stand-ins.</sub>
</details>

## Install

```bash
brew tap pschmetzer/tap && { brew trust pschmetzer/tap 2>/dev/null; brew install --cask deploy-center; }
```

Or [download the zip](https://github.com/Pschmetzer/deploy-center/releases/latest), unzip it and drag
**Deploy Center** to *Applications*. Free, MIT, signed and notarized by Apple. Website: [deploycenter.app](https://deploycenter.app).

**Only the CLI** (macOS, Linux, WSL, CI; no app): `deploys` on its own, checked against the
release's SHA-256, into `~/.local/bin` without sudo. Or with Homebrew on macOS and Linux:

```bash
curl -fsSL https://deploycenter.app/install.sh | sh
brew install pschmetzer/tap/deploys
```

Docker, CI keys and first steps: [README-CLI.md](README-CLI.md).

<details>
<summary>Homebrew notes and requirements</summary>

Homebrew 6 asks you to trust a third-party tap once (`brew trust`). Without admin rights, add
`--appdir="$HOME/Applications"`. Updates: the app updates itself (**Check for Updates …** in the app menu); `brew upgrade --cask --greedy deploy-center` also works.

| What | Needed for | Install |
|---|---|---|
| macOS 15 or newer, Apple silicon or Intel | the app | |
| `jq` | everything (the app asks for it if it is missing) | `brew install jq` |
| Vercel CLI, which needs Node.js | Vercel | `npm i -g vercel`, then `vercel login` |
| Render API key | Render | dashboard.render.com → Account Settings → API Keys |
| GitHub CLI `gh` | optional: what is waiting (*New changes*, commits and PRs) | `brew install gh`, then `gh auth login` |
| GitLab CLI `glab` | optional: the same for repos on GitLab | `brew install glab`, then `glab auth login` |

The app finds `vercel` from nvm, volta or fnm only if your login shell sets them up (`~/.zprofile`, not only `~/.zshrc`).
See [Troubleshooting](docs/TROUBLESHOOTING.md#vercel-is-installed-nvm-volta-fnm-but-the-app-does-not-find-it).
</details>

## Why

Every push builds every connected project, and build minutes cost money. AI coding agents push
many times a day, so the builds add up. Deploying once a day with a click costs a fraction,
and nothing ships by accident. Try the [cost calculator](https://deploycenter.app/vercel-build-cost-calculator/).

## How it works

1. **Connect.** Vercel uses your `vercel login`. For Render, paste an API key; it is stored in your macOS keychain.
2. **Turn off auto-deploy.** One click for all projects. A push now builds nothing.
3. **Deploy when you want.** The app shows what is waiting. *Tick all changed* + *Deploy* is the daily deploy.

New to it? [Try it safely](docs/SAFE-START.md): look first, then one project, then all.

Batching many pushes (AI agents)? [Safe deploys](docs/SAFE-DEPLOY.md): green CI in the CLI, a health check with rollback, deploy windows and a risk light.

## Features

- Turns off auto-deploy for all Vercel projects and Render services at once, and turns it back on. [What changes](docs/AUTO-DEPLOY.md) · more hosts are opt-in (Netlify, Cloudflare Pages, AWS Amplify, Fly.io, Railway, Heroku and others): [Providers](docs/PROVIDERS.md)
- Shows what is waiting on GitHub or GitLab (commits and merged PRs not live yet), deploys the newest commit for one project or many and follows each deploy. [How it counts](docs/NUMBERS.md) · [GitLab](docs/GITLAB.md)
- Preview deploys, rollback, [safe deploys](docs/SAFE-DEPLOY.md) (green CI, health check, deploy windows), a [guard](docs/GUARD.md) that turns auto-deploy off again and a [team mode](docs/TEAM.md) without a server
- Build costs, and an estimate of what auto-deploy would cost a month and what turning it off saved. [How it estimates](docs/SAVINGS.md)
- In the Mac app: menu bar icon, notifications, widgets, a command palette and Spotlight; English and German. An [iPhone and iPad app](docs/IPHONE.md) is built from `ios/`
- A bash CLI, `deploys`, that does this without the app, also on Linux and in CI. [CLI reference](docs/CLI.md)
- Failed builds: [Autofix](docs/AUTOFIX.md) opens a fix PR, [Ask Claude](docs/CLAUDE-IN-APP.md) explains them
- Upkeep, off until you turn it on: [pull requests](docs/PRS.md), [repos](docs/REPOS.md), [local sessions](docs/LOCAL-SESSIONS.md), a [bug scan](docs/SCAN.md) and a [performance guard](docs/PERF.md)
- Checks that only read: [security](docs/SCAN.md#security-check-osv-scanner-gitleaks-and-semgrep), [production sites](https://deploycenter.app/guides/#sites) and [GitHub repos](https://deploycenter.app/guides/github-repo-security-workflows-and-branch-protection/)
- Add-ons: GitHub Action, MCP server, editor and launcher extensions and more. [Integrations](integrations/)

## Deploy Center + Claude Code

- **Autofix: a failed build fixes itself (almost).** Deploy Center hands the masked build log to a Claude Code
  routine, and Claude opens a PR with the fix. Autofix never merges.
  If its fix PR is merged and the build is still red, Deploy Center deploys exactly that commit itself. [Autofix](docs/AUTOFIX.md)
- **One deploy for many pushes.** Let the agent push as often as it likes; nothing builds until you deploy what changed.
- **Copy for Claude.** The build log of a failed deploy has a button that copies the error and the log around it as a prompt, ready to paste.
- **MCP server.** Claude can ask what is waiting and deploy only with your OK. [MCP server](integrations/mcp/) · [Claude Code plugin](integrations/claude-code/)
- **Agent digest.** Once a day, what the agent pushed, for you to approve. [Digest](integrations/digest/)
- **Session control.** `deploys control` lists the Claude Code sessions on your Mac and flags the stuck ones. Send a message to a session, or end a hung test with your OK. Off until you turn on the plugin option `session_control`. [Claude Code sessions](README-CLI.md#claude-code-sessions)

More: [deploycenter.app/claude-code](https://deploycenter.app/claude-code/)

## What it changes, and how to undo it

| | What Deploy Center does | How to undo it |
|---|---|---|
| **Vercel** | Removes the project's Git connection. It writes down the repo and branch in `~/.config/deploys/vercel-repos.json` first. | Project → Settings → Git → connect the repository again. |
| **Render** | Sets the service's auto-deploy to *Off*. The service stays connected to its repo. | Service → Settings → Build & Deploy → Auto-Deploy → *On Commit*. |
| **Opt-in hosts** | Nothing until you turn the host on (`deploys providers enable <name>`) and then turn auto-deploy off for a project. Netlify: creates a build hook named `deploy-center` and prints the `ignore` line you add to `netlify.toml`. Cloudflare Pages, AWS Amplify, DigitalOcean and Coolify: turns their build on push off. Deploy hooks change nothing at the host. | How to turn it back on, on each host’s page: [Netlify](docs/providers/netlify.md#undo), [Cloudflare Pages](docs/providers/cloudflare.md#undo), [AWS Amplify](docs/providers/amplify.md#turning-auto-build-off), [DigitalOcean](docs/providers/digitalocean.md#undo), [Coolify](docs/providers/coolify.md#commands). |

To turn auto-deploy back on: `deploys vercel autodeploy-on <project>|--all` and `deploys render autodeploy-on <service>|--all`, or in each dashboard. Uninstalling does not turn it back on.
Deploy hooks and GitHub workflows that deploy keep working; `deploys triggers` lists them. On Render, a
Blueprint with auto-sync can turn auto-deploy on again: add `autoDeployTrigger: off` to your services in
`render.yaml`. Details: [Auto-deploy off and back on](docs/AUTO-DEPLOY.md) · [Uninstall](docs/UNINSTALL.md).

Remove it again:

```bash
deploys vercel autodeploy-on --all    # only if you want auto-deploy back
```

```bash
deploys render autodeploy-on --all
```

```bash
brew uninstall --cask deploy-center
```

Background jobs and settings files: [Uninstall](docs/UNINSTALL.md).

## Command line

```bash
deploys changed               # what is merged on GitHub and not live
deploys deploy-changed --yes  # deploy all of it
deploys simulate              # estimate: auto-deploy a month vs. once a day
deploys ledger                # estimate: saved since auto-deploy was turned off
```

Inside the app at `Deploy Center.app/Contents/Resources/deploys`. All commands, CI variables and
settings: [docs/CLI.md](docs/CLI.md).

## Roadmap

- [x] Vercel and Render: auto-deploy off, deploy, preview, rollback
- [x] What is waiting (commits and PRs) and Vercel build costs
- [x] Menu bar, notifications, English and German
- [x] `deploys` CLI, GitHub Action, badges, daily webhook summary, pre-push hook, Docker image
- [x] Autofix for failed builds
- [x] Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean App Platform, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Deno Deploy (opt-in)
- [x] Generic deploy hook (any platform with a deploy URL)
- [x] GitLab as a source next to GitHub
- [x] MCP server for AI agents, Claude Code plugin, agent digest, VS Code extension
- [x] Raycast extension, Neovim plugin, Emacs package
- [x] Linux CLI packaging (`install.sh`, Homebrew formula)
- [x] Team mode (a shared `deploy-center.json`, no server)
- [x] Mac widgets, command palette, Claude in the app
- [ ] Bitbucket and Gitea as a source
- [ ] iPhone app in the App Store

### Not planned

- A server or an account of our own: everything runs on your Mac, your CLI and your platform accounts.
- Deploying on every push by default: a deploy starts after a click, a schedule you set, or `--yes`.
- Hosting your sites: Deploy Center starts builds on the platforms you already use.

Which platform should come next? [Vote with an issue](https://github.com/Pschmetzer/deploy-center/issues/new?template=platform-request.yml).

## Alternatives

- **Vercel Ignored Build Step.** Built into Vercel and free. A command per project decides on each
  push whether to build. Great for monorepos, and works well together with Deploy Center. It does not
  give you one place to see and deploy what is waiting. See the [Glossary](docs/GLOSSARY.md#ignored-build-step).
- **The dashboard toggle.** Disconnect Git on Vercel or set auto-deploy to *Off* on Render by hand.
  Fine for one or two projects. With many, it is a lot of clicks, and you deploy from each dashboard.
- **Status-only menu bar apps.** They show deploy status, some for more providers than Deploy Center
  supports. They leave auto-deploy as it is. If you only want to watch builds, they may be all you need.

| You have | Take |
|---|---|
| one or two projects | the dashboard toggle |
| a monorepo on Vercel that builds apps nobody touched | the Ignored Build Step |
| only the wish to see builds | a status app |
| many projects, several hosts or agents that push all day | Deploy Center, also together with the Ignored Build Step |

## FAQ

**What does it cost?** Nothing. You pay your hosts (Vercel, Render, …) for the builds you start, and fewer of them.

**Does it deploy anything by itself?** No, not unless you switch on an automation: scheduled deploys (`deploys schedule`, `deploys deploy-at`), autoship, the speed mode with `deploys speed set deploy on`, or Autofix, which deploys its merged fix while the build is still red. Otherwise it deploys when you press **Deploy** or run a `deploys` command with `--yes`. Examples for scheduled deploys: [examples/](examples/). The list of background jobs: [SECURITY.md](SECURITY.md#what-starts-a-build-and-what-runs-on-its-own).

**Where is my Render key?** In your macOS keychain. It is sent only to api.render.com. It gives full
access to your Render account.

**Does the app send data anywhere?** No telemetry, no account, no server of ours. It talks to your hosts
and GitHub with your own logins, to your sites for logos and the check after a deploy, to the public status pages of Vercel, Render and GitHub, and once a
day to deploycenter.app/appcast.xml for updates, downloaded from GitHub (Settings can turn that off). Claude gets masked text or code only when you turn on Claude in the app, Autofix, a bug scan or pull request upkeep. `deploys codex`, when you run or schedule it, has OpenAI Codex read your repos' code; its second opinion, explanations and fixes use Claude. The security check, when you run it, asks api.osv.dev about your packages. [Privacy notes](SECURITY.md#what-is-sent-where). Errors go to `~/Library/Logs/DeployCenter.log` on your Mac.

**GitLab or Bitbucket?** GitLab, yes: gitlab.com and self-managed, through `glab` or `GITLAB_TOKEN` ([GitLab](docs/GITLAB.md)). Bitbucket not yet.

**Windows or Linux?** The app needs macOS 15. The `deploys` CLI is bash and runs on Linux, in WSL and in CI: `curl -fsSL https://deploycenter.app/install.sh | sh`.

More: [FAQ](docs/FAQ.md) · [Troubleshooting](docs/TROUBLESHOOTING.md) · [Glossary](docs/GLOSSARY.md) · [All docs](docs/README.md)

## Contributing

Ideas and bug reports are welcome in [Issues](https://github.com/Pschmetzer/deploy-center/issues).
Most wanted: Bitbucket or Gitea next to GitHub and GitLab, and reports when a number in the app looks wrong.
Small tasks to start with: [Good first issues](docs/GOOD-FIRST-ISSUES.md). How to build and test:
[CONTRIBUTING.md](CONTRIBUTING.md).

```bash
./build.sh               # app and zip in build/
tests/script-tests.sh    # the rules in deploys, no network needed
tests/app-tests.sh       # the rules in the app
tests/all.sh             # every suite CI runs, with a summary (--quick: without app and integrations)
```

The full list (team, install and integration tests, the public-repo check): [CONTRIBUTING.md](CONTRIBUTING.md#tests).

## License

MIT, see [LICENSE](LICENSE). Writing about it? [CITATION.cff](CITATION.cff) says how to cite it. Not affiliated with Vercel, Render, Netlify, Cloudflare, AWS, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Google, Koyeb, Northflank, Deno, GitHub or GitLab.
Claude is a trademark of Anthropic; not affiliated.

[Legal notice (Impressum)](https://deploycenter.app/impressum.html) · [Privacy policy](https://deploycenter.app/privacy.html) ([Datenschutz](https://deploycenter.app/datenschutz.html))

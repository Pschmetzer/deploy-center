# Docs

Deutsch: [README.de.md](README.de.md).

Start by what you want:

- **Spend less on builds:** [MIGRATING.md](MIGRATING.md), [SAVINGS.md](SAVINGS.md), [AUTO-DEPLOY.md](AUTO-DEPLOY.md)
- **My agent pushes a lot:** [CLAUDE-CODE.md](CLAUDE-CODE.md), [AGENT-RULES.md](AGENT-RULES.md), [PRS.md](PRS.md)
- **I lead a team:** [TEAM.md](TEAM.md), [POLICY.md](POLICY.md), [AUDIT.md](AUDIT.md)
- **Add a host:** [PROVIDERS.md](PROVIDERS.md), [GITHOSTS.md](GITHOSTS.md), [CONTRIBUTING.md](../CONTRIBUTING.md)

| Page | For |
|---|---|
| [FIRST-START.md](FIRST-START.md) | The first-start tour, step by step |
| [DEPLOY-FROM-APP.md](DEPLOY-FROM-APP.md) | What you see before and while you deploy from the app |
| [JOURNAL.md](JOURNAL.md) | The deploy journal: verify, CSV export, monthly report |
| [SEARCH.md](SEARCH.md) | Search operators, saved searches, repo groups, merged fixes |
| [SETTINGS.md](SETTINGS.md) | The Settings options, with an example each |
| [SAFE-START.md](SAFE-START.md) | Trying it safely: look first, then one project, then all |
| [MIGRATING.md](MIGRATING.md) | Moving from auto-deploy to one deploy a day: find what builds, agree a rule, turn it off, add the safety nets |
| [RECIPES.md](RECIPES.md) | Short answers to "how do I …": one deploy a day, no deploys on Fridays, is it safe to ship, go back, what did it save |
| [ANSWERS.md](ANSWERS.md) | Sourced answers for Reddit, Discord and Stack Overflow, each with the guide link |
| [MISSING-GUIDES.md](MISSING-GUIDES.md) | Guides nobody has written yet, as a checklist of small contribution tasks |
| [SECURITY-MODEL.md](SECURITY-MODEL.md) | What the app reads, stores and sends, in plain language (the full model: SECURITY.md) |
| [COMPLIANCE.md](COMPLIANCE.md) | SOC 2, ISO 27001, NIS2, DORA: which controls the app helps with, policy templates, logs for a SIEM |
| [AUDIT.md](AUDIT.md) | The iPhone audit log: what a line holds, where it is kept, how to check it, every event |
| [SECURITY-QUESTIONNAIRE.md](SECURITY-QUESTIONNAIRE.md) | Short answers for a vendor security review, the iPhone app's bill of materials |
| [MDM.md](MDM.md) | Managed iPhones: the managed app configuration (every key), policy codes, firewall hosts and offboarding |
| [SAFE-DEPLOY.md](SAFE-DEPLOY.md) | Deploys that are safe to batch: green CI, health check with rollback, deploy windows, risk light |
| [AUTO-DEPLOY.md](AUTO-DEPLOY.md) | What turning auto-deploy off changes, and how to turn it back on |
| [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | The app's error messages and what to do about them |
| [CLI.md](CLI.md) | Every `deploys` command, CI variables and settings |
| [CHEATSHEET.md](CHEATSHEET.md) | The commands of a normal week on one page, to print |
| [COMMAND-VERSIONS.md](COMMAND-VERSIONS.md) | With which release each `deploys` command came |
| [FAQ.md](FAQ.md) | Short answers |
| [GLOSSARY.md](GLOSSARY.md) | Ignored Build Step, preview, Blueprint and other words |
| [NUMBERS.md](NUMBERS.md) | How commits and PRs waiting are counted |
| [SAVINGS.md](SAVINGS.md) | `deploys simulate` and `deploys ledger`: what auto-deploy costs, what turning it off saved (estimates) |
| [TEAM.md](TEAM.md) | Team mode: a shared `deploy-center.json`, observers, the two-person rule |
| [CHANGE-MANAGEMENT.md](CHANGE-MANAGEMENT.md) | Change management: class, approve, schedule, roll back and record changes to production |
| [KEYS.md](KEYS.md) | Keys and tokens: permissions to give, one key per device, end dates, rotation, single sign-on, MDM keys |
| [ENTERPRISE.md](ENTERPRISE.md) | In a company: every page for teams, roles, a 30-minute rollout, the checklist before production, known limits |
| [POLICY.md](POLICY.md) | Policy: the order of the checks, the reason codes, exceptions with an end, `deploys policy explain` |
| [TEST-LOGINS.md](TEST-LOGINS.md) | A test account for each repo in a few lines, with examples for Node, Prisma, Drizzle, Supabase, Django, Laravel and Rails |
| [GUARD.md](GUARD.md) | The guard that turns auto-deploy off again, and allowing it for a few hours |
| [PERF.md](PERF.md) | The performance guard: how full the Mac is, heavy checks that wait for room, orphaned processes, Docker stop and wake |
| [VIDEO-EDITOR.md](VIDEO-EDITOR.md) | The video editor for OpenMontage cuts: opening, timeline, keys, sound, picture, subtitles, export, versions, what is saved ([Deutsch](VIDEO-EDITOR.de.md)) |
| [EXTRAS.md](EXTRAS.md) | The extra commands in `lib/x-*.sh` (`deploys more`): one file per command, how to add one |
| [CLAUDE-WATCH.md](CLAUDE-WATCH.md) | Watching Claude Code sessions: tokens and estimated cost per session, project, model and day; whether the model fits the task; sessions in circles; sessions to archive and restart; a daily report |
| [LOCAL-SESSIONS.md](LOCAL-SESSIONS.md) | The local session counter: Claude Code sessions on this Mac, tasks started together that belong in fewer sessions, twins and idle ones |
| [PRS.md](PRS.md) | Pull request upkeep: open pull requests kept free of merge conflicts and merged once checks pass (`deploys prs`) |
| [REPOS.md](REPOS.md) | Repo upkeep: local checkouts kept on top of origin/main, merged branches back to main, the ones with changes reported |
| [CLAUDE-IN-APP.md](CLAUDE-IN-APP.md) | Claude in the app with your own key: explain a failure, plain release notes, ship check; the PR workflow |
| [CHAT.md](CHAT.md) | The chat in the Mac app: model, several Claude accounts, cloud sessions without a sign-in; it cannot deploy ([Deutsch](CHAT.de.md)) |
| [SCAN.md](SCAN.md) | Bug scan: Claude Code looks through a repo and opens one fix PR; the security check with OSV-Scanner, gitleaks and Semgrep |
| [LIVE-ERRORS.md](LIVE-ERRORS.md) | Live errors: what breaks on the running sites, from the logs, from browsers and from a daily walk through every page ([Deutsch](LIVE-ERRORS.de.md)) |
| [AUTOFIX.md](AUTOFIX.md) | A failed build handed to a Claude Code routine, the fix deployed after you merge |
| [STATE.md](STATE.md) | The memory of a project on this Mac: decisions, known errors and their fix, rules; Claude Code sessions get it at the start |
| [WORKLOG.md](WORKLOG.md) | What sessions checked on a pull request: rebased, type check, tests, model; shown next to the pull request, never a gate |
| [ROADMAP.md](ROADMAP.md) | Open ideas and known gaps, one line each, grouped by area (mostly German) |
| [TASKS.md](TASKS.md) | Tasks: your own prompts sent to a Claude Code routine for chosen repos once, hourly, daily or weekly |
| [CLAUDE-CODE.md](CLAUDE-CODE.md) | Using Deploy Center with Claude Code: the plugin, a CLAUDE.md block, the safety model |
| [AGENT-RULES.md](AGENT-RULES.md) | Rule files to copy for Codex (AGENTS.md), Cursor, GitHub Copilot and Windsurf |
| [ARCHITECTURE.md](ARCHITECTURE.md) | How the parts fit: app, CLI, hosts, keychain, iPhone, widgets, MCP, on one page |
| [NEW-MAC.md](NEW-MAC.md) | Moving to a new Mac: export the settings, import them, make the keys again |
| [UPGRADING.md](UPGRADING.md) | After an update: what behaves differently since which release, and how to turn it back ([Deutsch](UPGRADING.de.md)) |
| [UNINSTALL.md](UNINSTALL.md) | Removing the app, the key and everything it kept |
| [GITLAB.md](GITLAB.md) | GitLab as a source next to GitHub: `glab` or `GITLAB_TOKEN`, your own GitLab |
| [providers/vercel.md](providers/vercel.md), [providers/render.md](providers/render.md) | The two default hosts: setup, turning auto-deploy off, deploying, undo |
| [providers/README.md](providers/README.md) | Which host can do what: a table, then one page per host |
| `providers/*.md` | The opt-in hosts: [Netlify](providers/netlify.md), [Cloudflare Pages](providers/cloudflare.md), [AWS Amplify](providers/amplify.md), [DigitalOcean](providers/digitalocean.md), [Coolify](providers/coolify.md), [deploy hook](providers/hook.md) |
| [IPHONE.md](IPHONE.md) | The iPhone app for users: connect it to the Mac, deploy and roll back with Face ID, notifications, widgets |
| [IPHONE-DATA.md](IPHONE-DATA.md) | The iPhone app for IT and data protection: data flow, every API call, what stays on the device, networks and MDM |
| [PRIVACY-ENTERPRISE.md](PRIVACY-ENTERPRISE.md) | GDPR templates for companies using the iPhone app: records of processing, DPIA, deletion concept |
| [REMOTE.md](REMOTE.md) | Control the Mac from the iPhone: signed commands, classes you switch on or off, live off by default |
| [WIDGETS-IOS.md](WIDGETS-IOS.md) | The Mac widgets and the iPhone app: how they get their data, building them |
| [RELEASING.md](RELEASING.md) | Releasing the Mac app and the CLI: certificate, notarization, Sparkle, Homebrew, what to do when a step fails (maintainer) |
| [APP-STORE.md](APP-STORE.md) | Releasing the iPhone app (maintainer) |
| [PROVIDERS.md](PROVIDERS.md) | Adding a platform: one file in `providers/`, the contract, the tests |
| [GITHOSTS.md](GITHOSTS.md) | Adding a git host (Bitbucket, Gitea, …): the repo slug, the functions, the tests |
| [../README-CLI.md](../README-CLI.md) | The CLI on its own: install on Linux, WSL and in CI, keys, Docker |
| [GOOD-FIRST-ISSUES.md](GOOD-FIRST-ISSUES.md) | Small tasks for a first pull request |
| [LISTED-IN.md](LISTED-IN.md) | Awesome lists and directories that list Deploy Center |
| [../examples/](../examples/) | Deploying without a Mac (CI) |

## The app's Settings

The pages write a setting as *Settings → tab → section*. The Mac app's Settings window has ten tabs:

| Tab (Deutsch) | What is on it |
|---|---|
| General (Allgemein) | reload interval, menu bar and Dock, open at login, demo mode, projects in Spotlight, tip of the day, compact list, colorblind-friendly colors, site logos, language; notifications (daily reminder, summary of the day, sounds, spoken result, week in review, quiet hours, a second reminder for a failure); updates; the global shortcuts for the command palette (⌥⌘K) and for the next waiting Claude Code session (⌃⌥⌘J), both off until you switch them on |
| Platforms (Plattformen) | which platforms are on; **Health**: what `deploys doctor` says per platform, with what to do |
| Projects (Projekte) | hidden projects; marks |
| Deploy | builds at the same time, the wait before a deploy starts, asking before a single deploy, the warning for commits that wait long, a red CI shown on the row (the CLI has `--when-green`), watching the site after going live, a tick before migrations, Touch ID before risky steps; the deploy window editor; the rule editor; the auto-deploy guard ([SAFE-DEPLOY.md](SAFE-DEPLOY.md), [GUARD.md](GUARD.md)) |
| Costs (Kosten) | a monthly build budget; the savings estimate ([SAVINGS.md](SAVINGS.md)) |
| Claude | Claude Desktop and Claude Code; Claude in the app ([CLAUDE-IN-APP.md](CLAUDE-IN-APP.md)); Autofix ([AUTOFIX.md](AUTOFIX.md)) |
| Tasks (Aufgaben) | your prompt blocks sent to a Claude Code routine for chosen repos on a schedule: tasks, blocks, a routine and token per Claude account, "Send now" ([TASKS.md](TASKS.md)) |
| iPhone | the iPhone link: iCloud Keychain or a QR code ([IPHONE.md](IPHONE.md), [WIDGETS-IOS.md](WIDGETS-IOS.md)) |
| Team | the shared `deploy-center.json` ([TEAM.md](TEAM.md)) |
| Help (Hilfe) | open the error log, copy diagnostics, show the first-start guide again; the keyboard shortcuts |

A link in the app that leads to a setting (for example the Autofix notice) opens the right tab, and so does `deploycenter://settings/<tab>` (for example `deploycenter://settings/claude`).

## Language

- English: everything for users. The [README](../README.md), the website (`site/`), this folder's pages listed above, [CHANGELOG.md](../CHANGELOG.md), `examples/`, and code comments.
- German: [README.de.md](../README.de.md), [docs/README.de.md](README.de.md) (this page's German index), [ios/README.de.md](../ios/README.de.md), a translation of the README (a change to the README goes into it too), the legal pages on the website (`site/impressum.html`, `site/datenschutz.html`; `site/privacy.html` is the English translation of the privacy policy, so a change to one goes into the other), [NUMBERS.de.md](NUMBERS.de.md) (the German original of [NUMBERS.md](NUMBERS.md)), [SAVINGS.de.md](SAVINGS.de.md) (the German version of [SAVINGS.md](SAVINGS.md)), [FAQ.de.md](FAQ.de.md), [SAFE-START.de.md](SAFE-START.de.md), [FIRST-START.de.md](FIRST-START.de.md), [CHEATSHEET.de.md](CHEATSHEET.de.md), [COMMAND-VERSIONS.de.md](COMMAND-VERSIONS.de.md), [GLOSSARY.de.md](GLOSSARY.de.md) (the German entries of [GLOSSARY.md](GLOSSARY.md) that are new), [GOOD-FIRST-ISSUES.de.md](GOOD-FIRST-ISSUES.de.md), [SETTINGS.de.md](SETTINGS.de.md), [SEARCH.de.md](SEARCH.de.md), [AUTO-DEPLOY.de.md](AUTO-DEPLOY.de.md), [GUARD.de.md](GUARD.de.md), [TEST-LOGINS.de.md](TEST-LOGINS.de.md), [PERF.de.md](PERF.de.md), [LOCAL-SESSIONS.de.md](LOCAL-SESSIONS.de.md), [CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md), [PRS.de.md](PRS.de.md), [EXTRAS.de.md](EXTRAS.de.md), [REPOS.de.md](REPOS.de.md), [JOURNAL.de.md](JOURNAL.de.md), [DEPLOY-FROM-APP.de.md](DEPLOY-FROM-APP.de.md) and [AUTOFIX.de.md](AUTOFIX.de.md), [STATE.de.md](STATE.de.md), [APP-STORE.de.md](APP-STORE.de.md), [WORKLOG.de.md](WORKLOG.de.md), [CLAUDE-CODE.de.md](CLAUDE-CODE.de.md), [AGENT-RULES.de.md](AGENT-RULES.de.md), [CLAUDE-IN-APP.de.md](CLAUDE-IN-APP.de.md), [CHAT.de.md](CHAT.de.md), [GITHOSTS.de.md](GITHOSTS.de.md), [GITLAB.de.md](GITLAB.de.md), [PROVIDERS.de.md](PROVIDERS.de.md), [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md), [SCAN.de.md](SCAN.de.md), [TEAM.de.md](TEAM.de.md), [POLICY.de.md](POLICY.de.md), [ENTERPRISE.de.md](ENTERPRISE.de.md), [CHANGE-MANAGEMENT.de.md](CHANGE-MANAGEMENT.de.md), [KEYS.de.md](KEYS.de.md), [ARCHITECTURE.de.md](ARCHITECTURE.de.md), [NEW-MAC.de.md](NEW-MAC.de.md), [UNINSTALL.de.md](UNINSTALL.de.md), [WIDGETS-IOS.de.md](WIDGETS-IOS.de.md), [IPHONE.de.md](IPHONE.de.md), [REMOTE.de.md](REMOTE.de.md), [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md), [MIGRATING.de.md](MIGRATING.de.md), [RECIPES.de.md](RECIPES.de.md), [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md), [IPHONE-DATA.de.md](IPHONE-DATA.de.md), [MDM.de.md](MDM.de.md), [PRIVACY-ENTERPRISE.de.md](PRIVACY-ENTERPRISE.de.md), [COMPLIANCE.de.md](COMPLIANCE.de.md), [AUDIT.de.md](AUDIT.de.md), [SECURITY-QUESTIONNAIRE.de.md](SECURITY-QUESTIONNAIRE.de.md), [TASKS.de.md](TASKS.de.md), [providers/vercel.de.md](providers/vercel.de.md), [providers/render.de.md](providers/render.de.md), [providers/netlify.de.md](providers/netlify.de.md), [providers/cloudflare.de.md](providers/cloudflare.de.md), [providers/fly.de.md](providers/fly.de.md), [providers/railway.de.md](providers/railway.de.md), [providers/amplify.de.md](providers/amplify.de.md), [providers/digitalocean.de.md](providers/digitalocean.de.md), [providers/coolify.de.md](providers/coolify.de.md), [providers/hook.de.md](providers/hook.de.md), [providers/heroku.de.md](providers/heroku.de.md), [providers/firebase.de.md](providers/firebase.de.md), [providers/ghpages.de.md](providers/ghpages.de.md), [providers/koyeb.de.md](providers/koyeb.de.md), [providers/northflank.de.md](providers/northflank.de.md), [providers/deno.de.md](providers/deno.de.md), [providers/README.de.md](providers/README.de.md), [integrations/VERIFY.de.md](../integrations/VERIFY.de.md), [integrations/README.de.md](../integrations/README.de.md), [README-CLI.de.md](../README-CLI.de.md) and [examples/README.de.md](../examples/README.de.md) (the German versions of the CLI install page and the CI examples), the German READMEs of the integrations [hooks](../integrations/hooks/README.de.md), [vercel-shim](../integrations/vercel-shim/README.de.md), [badge](../integrations/badge/README.de.md), [alfred](../integrations/alfred/README.de.md), [swiftbar](../integrations/swiftbar/README.de.md), [prompt](../integrations/prompt/README.de.md), [raycast](../integrations/raycast/README.de.md), [docker](../integrations/docker/README.de.md), [action](../integrations/action/README.de.md), [vscode](../integrations/vscode/README.de.md), [notify](../integrations/notify/README.de.md), [statuspage](../integrations/statuspage/README.de.md), [digest](../integrations/digest/README.de.md), [claude-code](../integrations/claude-code/README.de.md), [mcp](../integrations/mcp/README.de.md), [fzf](../integrations/fzf/README.de.md), [rofi](../integrations/rofi/README.de.md), [neovim](../integrations/neovim/README.de.md), [emacs](../integrations/emacs/README.de.md) and [ide](../integrations/ide/README.de.md) (a change to one of those READMEs goes into its German twin) and [CLI.de.md](CLI.de.md) (the German versions of [FAQ.md](FAQ.md), [SAFE-START.md](SAFE-START.md) and [TROUBLESHOOTING.md](TROUBLESHOOTING.md), and a short German overview of [CLI.md](CLI.md)), and the [roadmap](ROADMAP.md) of open ideas.
- The app itself speaks English and German. It follows the language the Mac prefers until you pick one in Settings (since 0.9.1).

A change to [NUMBERS.md](NUMBERS.md) goes into [NUMBERS.de.md](NUMBERS.de.md) too, and a change to [SAVINGS.md](SAVINGS.md) into [SAVINGS.de.md](SAVINGS.de.md).

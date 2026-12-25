# Changelog

## Unreleased

- **Tools for the editor's agent** (VS Code 1.95 or newer): Copilot agent mode can ask what waits, how every project's newest deploy is doing and for the first error of a build log, without an MCP server to set up. They only read; none deploys.
- **Go to First Error** in a build log's title, and a failed build's log opens at that line. Errors, warnings and links in a log have colours.

## 0.7.0 - 2026-12-20

- **Check the Repos**: security alerts, secret and code scanning, branch protection, risky workflows, runtimes, repo hygiene and bot pull requests of the projects' repos in one run (`deploys repo-check`). Reads only; Copy copies the Markdown list.
- **Why Is It Not Live?**: for a waiting or failed project, what holds it back and the command that clears each (`deploys why`); in the project menu, the tree's context menu and the command palette. Reads only; "Copy commands" copies them.
- **Check the Production Sites**: DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression, head tags, TLS versions, missing pages, security.txt, images, the sitemap and accessibility in one run, each with what needs a look (`deploys site-check`). Reads only; Copy copies the text.
- **Is This Commit Live Yet?**: the commit checked out in this folder, or a pull request like `#42`, per project: live since when, or not yet (`deploys is-live`). Reads GitHub and the journal; starts nothing.
- **Snooze a Waiting Project**: 6 hours to a week out of "waiting" (`deploys snooze`), from the project menu, the tree's context menu or the command palette; the message offers Undo. Deploys nothing.
- **Show Waiting Changes**: for a waiting project, why it counts as changed and the commits and files that are not live yet, in a read-only document (project menu, tree context menu, command palette). Reads only.
- **Show Recent Deploys**: the last 7 days from the journal (deploys, failures, rollbacks, stops), only this repo's projects when the folder matches; pick one for its actions. In the status bar menu and the tree's title bar.
- The deploy question says what `deploys preview` knows: the risk and its reasons, a closed deploy window (the start would be refused), a rule that says hold, an exceeded budget and your checklist. `deployCenter.previewBeforeDeploy` turns it off.
- Preview, rollback and the commit pin follow what `deploys providers --json` says each platform can do, so a rollback works on every platform that has one (Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean, Coolify, Railway, Heroku, Firebase), not only Vercel and Render.
- **Preview a Rollback** asks the CLI itself (`deploys rollback <p> --dry-run --json`, only when its help names the option), so it shows the deploy the rollback really picks.
- **Stop a Running Build**: a building project gets a ⏹ button and a "Stop build…" menu item; it asks first, production stays.
- The project menu has **Open dashboard**; a command with no project that fits says so instead of an empty list.

## 0.6.2

- Development dependencies and tests updated; no change in behavior.

## 0.6.1

- An address from the CLI's output (the deploy, the preview, the dashboard) is opened in the browser only when it is `https://` or a local `http://` address (`localhost`, `127.0.0.1`, `[::1]`).

## 0.6.0

- The status bar shows this month's Vercel charges (`deployCenter.showCosts`), and `Deploys closed` or `Deploy window open` when `window.json` has closed times.
- **Preview a Rollback**: what a rollback would go back to, read from the deploy history; it changes nothing.
- A view **Waiting Commits** lists the waiting projects with their commit counts, the newest commit's message and how long it has waited.

## 0.4.0

- The deploy start passes the confirmed commit (`--sha`), so a push between the dialog and the start cannot change what ships; previews follow the host's own capabilities.
- A remote named `upstream` no longer counts as the project's repo; "waiting since" rounds down.
- Following a deploy waits longer before it trusts an old state as "live".
- Secret masking works line by line and knows more key formats.

## 0.3.0

- German: every text, command and setting follows the editor's language (English and Deutsch). "Copy for AI" stays English, it is written for the AI.
- **Deploy Preview** (Vercel) and **Roll Back Production** (Vercel, Render), each after a confirmation, in the project menu and the tree.
- A folder's remote matches a project only on the same host: `gitlab.com:me/app` is not GitHub's `me/app`.
- After a deploy starts, the extension follows it (every 15 s, at most 15 min) and says when it is live or failed, with "Copy for AI" and "Show log".
- Runs on your own machine in remote windows (SSH, WSL, Dev Containers), where `deploys` and its logins are.
- A deploy start that times out says it may have started anyway, so you check before deploying again.
- A second click on Deploy while the dialog or the start of that project is open does not open a second one.
- "Copy for AI" masks the same key shapes as the CLI: GitLab, Stripe, Google, npm, AWS session keys, private keys.
- A timeout ends the CLI and everything it started (its process group), not only the shell.
- The build log masks what the app and the MCP server mask: GitLab, Stripe, Google, npm and Anthropic keys, private key blocks (also when cut off), `--token x` and email addresses.
- "Show log" opens a read-only document; the output channel keeps its earlier warnings and deploy results.
- A change of a setting while a refresh runs is no longer lost: one more refresh follows.
- GitLab repos match with host and subgroups (`gitlab.com/group/sub/app`), so the same owner/name on GitHub and GitLab are two repos.
- With nothing waiting, "Deploy…" moves to the end of the project menu as "Deploy again…", so a quick Enter does not start a paid rebuild.

## 0.2.0

- Every platform `deploys` knows (Netlify, Cloudflare, AWS Amplify, DigitalOcean, Coolify, deploy hooks), not only Vercel and Render.
- Building and failed come from the CLI's shared `phase` when it has one; a canceled build is no longer shown as failed.
- A project name on two platforms is passed as `platform:name`, so logs, notes and "Open site" reach the right one.
- With `deployCenter.scope` set to `repo` and no match, the tree says so and links to the setting.

## 0.1.0

- First version: waiting count in the status bar, the "Deploy Center" tree in the Explorer,
  deploy with confirmation, build log, "Copy for AI", release notes, open site.

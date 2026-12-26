# Uninstall

Uninstalling does not turn auto-deploy back on. Your projects stay manual until you reconnect them ([AUTO-DEPLOY.md](AUTO-DEPLOY.md#back-to-auto-deploy)). Do that first if you want it, while `~/.config/deploys/vercel-repos.json` still tells you which repo each project came from: `deploys vercel autodeploy-on --all` and `deploys render autodeploy-on --all`.

A shorter walk-through with examples: [Uninstall Deploy Center completely](https://deploycenter.app/guides/uninstall-deploy-center-completely/).

## 1. Stop what runs on its own

- In the app, turn off **Settings → General → Open at login** (or remove Deploy Center under System Settings → General → Login Items).
- Every job at once, first the ones you know: `deploys jobs` lists each background job and whether it is on.
  Then switch off each one with the command it shows. `deploys jobs` does not list `deploy-at`: cancel its plans with
  `deploys deploy-at list` and `deploys deploy-at cancel <project>`. Without `deploys`, list them with
  `launchctl list | grep deploycenter`, and for each label run `launchctl bootout gui/$(id -u)/<label>`
  and delete its file in `~/Library/LaunchAgents/` (`app.deploycenter.*.plist` and `com.deploycenter.*.plist`).
- Pull request upkeep, if you turned on its schedule (launchd job `app.deploycenter.prs`):
  ```bash
  deploys prs schedule off
  ```
- The speed mode, if you turned it on (launchd job `app.deploycenter.speed`):
  ```bash
  deploys speed off
  ```
- The performance guard, if you installed it (launchd job `app.deploycenter.perf`):
  ```bash
  deploys perf uninstall
  ```
  This removes the job only. If you copied the Claude Code hook by hand, also delete
  `~/.claude/hooks/perf-gate.sh` and its `PreToolUse` entry in `~/.claude/settings.json`; the CLI changes neither.
- Autofix, if you turned on its schedule (launchd job `app.deploycenter.autofix`):
  ```bash
  deploys autofix schedule off
  ```
- The guard, if you turned on its schedule (launchd job `app.deploycenter.guard`, see [GUARD.md](GUARD.md)):
  ```bash
  deploys guard schedule off
  ```
  Both remove their file in `~/Library/LaunchAgents/`. Without `deploys`, run
  `launchctl bootout gui/$(id -u)/app.deploycenter.autofix` (or `.guard`) and delete
  `~/Library/LaunchAgents/app.deploycenter.autofix.plist` (or `.guard.plist`).
- For tests or an account that may not write to `~/Library/LaunchAgents`, `DEPLOYS_LAUNCH_DIR` names another folder for the job files; use the same value when you remove them.
- The daily deploy, if you set it up with `deploys schedule daily` (launchd job `app.deploycenter.daily`):
  ```bash
  deploys schedule off
  ```
  If you set it up by hand from [`scripts/daily-deploy.plist.example`](../scripts/daily-deploy.plist.example):
  ```bash
  launchctl unload ~/Library/LaunchAgents/app.deploycenter.daily.plist
  rm ~/Library/LaunchAgents/app.deploycenter.daily.plist /tmp/deploy-center-daily.log
  ```
- The pre-push check, in each repo where you ran `deploys hooks install`:
  ```bash
  deploys hooks uninstall <repo folder>   # puts back the pre-push hook that was there before
  ```
- The iPhone app: in Settings → iPhone, turn off **Connect the iPhone app (iCloud Keychain)**. That removes
  the keys the Mac put into your iCloud Keychain (item `app.deploycenter.link`), so they leave your
  other devices too. A QR code leaves nothing behind on the Mac; delete the iOS app on the phone.

Then quit the app.

## 2. Disconnect Claude and the editor add-ons

Only what you set up:

- **Claude Desktop and Claude Code** (connected in **Settings → Claude**): disconnect them there
  before you remove the app. Without the app:
  ```bash
  claude mcp remove deploy-center --scope user
  ```
  For Claude Desktop, delete the `deploy-center` entry under `mcpServers` in
  `~/Library/Application Support/Claude/claude_desktop_config.json` and restart Claude Desktop.
  If you added the MCP server by hand under another name (for example `deploys`), remove that name.
- **The Claude Code plugin**, in a Claude Code session:
  ```text
  /plugin uninstall deploy-center@deploy-center
  ```
  ```text
  /plugin marketplace remove deploy-center
  ```
- **The VS Code extension** (also Cursor, Windsurf): uninstall it from the Extensions view, or
  `code --uninstall-extension deploycenter.deploy-center`.
- **The Raycast extension**: remove it in Raycast → Settings → Extensions.
- **Widgets**: remove the Deploy Center widgets from the desktop or Notification Center (Mac) and
  from the Home Screen (iPhone, iPad).

## 3. Remove the app

Installed with Homebrew:

```bash
brew uninstall --cask deploy-center
```

`brew uninstall --zap --cask deploy-center` also removes the settings, the error log and the built-in browsers' sign-ins (see below). It keeps `~/.config/deploys`.

Installed by hand: move **Deploy Center** from Applications (or `~/Applications`) to the Trash.

If you used **Install the deploys command**, also delete that link. Settings → Help names its path, for example `/usr/local/bin/deploys` or `~/.local/bin/deploys`.

Only the CLI, installed with the script (use the same `--prefix` as for the install):

```bash
curl -fsSL https://deploycenter.app/install.sh | sh -s -- --uninstall
```

Only the CLI, installed with Homebrew: `brew uninstall deploys`.

## 4. Remove what it kept on your Mac

| What | Where | Remove with |
|---|---|---|
| Render API key | Keychain, a password item with the service name `deploy-center-render` (older versions: `render-api-key`) | `security delete-generic-password -a "$USER" -s deploy-center-render` |
| Anthropic API key (Claude in the app) | Keychain, service name `deploy-center-anthropic` | `deploys ai forget-key`, or `security delete-generic-password -a "$USER" -s deploy-center-anthropic` |
| Tasks routine tokens | Keychain, service name `deploy-center-tasks`, one per routine | `deploys tasks forget-token --routine trig_…`, or `security delete-generic-password -a trig_… -s deploy-center-tasks` |
| Autofix routine token | Keychain, service name `deploy-center-routine` | `deploys autofix forget-token`, or `security delete-generic-password -a "$USER" -s deploy-center-routine` |
| Vercel token from `deploys vercel set-key` | Keychain, service name `deploy-center-vercel` | `security delete-generic-password -a "$USER" -s deploy-center-vercel` |
| Claude accounts for PR upkeep and the other Claude calls (added with `deploys prs claude add`) | the folder `claude-profiles/` in the config folder (`~/.config/deploys/claude-profiles/`), mode 700 | `deploys prs claude remove <name>` for each account first (it signs the folder out), then delete the folder |
| Keys of the opt-in hosts (Netlify, Cloudflare (Pages, Workers), DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Argo CD, Deno Deploy; Amplify keeps only a profile name) | Keychain, service names `deploy-center-netlify`, `deploy-center-cloudflare`, `deploy-center-digitalocean`, `deploy-center-coolify`, `deploy-center-fly`, `deploy-center-railway`, `deploy-center-heroku`, `deploy-center-firebase`, `deploy-center-ghpages`, `deploy-center-koyeb`, `deploy-center-northflank`, `deploy-center-scalingo`, `deploy-center-azureswa`, `deploy-center-cloudrun`, `deploy-center-clevercloud`, `deploy-center-platformsh`, `deploy-center-argocd`, `deploy-center-deno`, `deploy-center-amplify` | `security delete-generic-password -a "$USER" -s deploy-center-<name>` for each one you set |
| Keys of a `DEPLOYS_PROFILE` | Keychain, the same service names with `@<profile>` at the end, for example `deploy-center-render@work` | `security delete-generic-password -a "$USER" -s deploy-center-<name>@<profile>` for each one you set |
| Deploy hook URLs | Keychain, `deploy-center-hook-<name>` (without a keychain: `~/.config/deploys/hook-urls/`) | `deploys hook remove <name>` (before you remove the CLI), or `security delete-generic-password -a "$USER" -s deploy-center-hook-<name>` |
| GitLab token (`deploys gitlab set-token`) | Keychain, service name `deploy-center-gitlab` | `deploys gitlab forget-token`, or `security delete-generic-password -a "$USER" -s deploy-center-gitlab` |
| The Vercel token made for the iPhone | Keychain, service name `deploy-center-phone-vercel` | `security delete-generic-password -a "$USER" -s deploy-center-phone-vercel` |
| Keys handed to the iPhone | iCloud Keychain (synced), service `app.deploycenter.link` | turn off **Settings → iPhone** first (see above); it removes them on all devices |
| Widget data (a small snapshot of what waits) | `~/Library/Group Containers/<team id>.app.deploycenter/` | delete that folder (only builds with widgets have it) |
| App settings | `~/Library/Preferences/app.deploycenter.mac.plist` | `defaults delete app.deploycenter.mac` |
| Cached lists, deploy history, site logos | `~/Library/Caches/app.deploycenter.mac/` | `rm -rf ~/Library/Caches/app.deploycenter.mac` |
| Sign-ins of the app's built-in browsers (claude.ai, GitHub, hosts, balance pages): cookies and site data | `~/Library/WebKit/app.deploycenter.mac/`, `~/Library/HTTPStorages/app.deploycenter.mac/` | quit the app, then `rm -rf ~/Library/WebKit/app.deploycenter.mac ~/Library/HTTPStorages/app.deploycenter.mac` |
| Error log | `~/Library/Logs/DeployCenter.log` | `rm ~/Library/Logs/DeployCenter.log` |
| CLI settings: remembered repos, team, ignored projects, Claude model, cap and usage (`ai-*`), Autofix and guard state, allowances, Netlify hook URLs | `~/.config/deploys/`, or the folder `$DEPLOYS_CONFIG` names | `rm -rf ~/.config/deploys`; if you set `DEPLOYS_CONFIG`, check `echo "$DEPLOYS_CONFIG"` first and remove that folder instead |

If you had a key under the old name, run the keychain line again with `-s render-api-key`.

Tab completion: remove the `eval "$(deploys completion zsh)"` line from `~/.zshrc` (or the bash line from `~/.bashrc`) if you added it.

## 5. Optional: revoke access

Deploy Center never had its own account. To revoke what it used:

- Render: delete the API key at dashboard.render.com → Account Settings → API Keys.
- Anthropic: delete the API key at console.anthropic.com → Settings → API keys, and the Autofix
  routine (and its token) at claude.ai → Code → Routines.
- Netlify, Cloudflare (Pages, Workers), DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy: delete the token you made for Deploy Center in each
  dashboard. On Netlify, also delete the build hook named `deploy-center` and, if you want builds on
  push again, the `ignore` line in `netlify.toml`.
- GitLab: `glab auth logout`, or revoke the `GITLAB_TOKEN` in GitLab → Preferences → Access tokens.
- iPhone: the keys it got are the Mac's (the Vercel token for the iPhone, the Render key, the `gh` token). Revoke them at Vercel, Render and GitHub if the phone or a QR code may have been seen by someone else.
- Vercel and GitHub: it used your `vercel` and `gh` logins. `vercel logout` and `gh auth logout` end them, also for everything else that uses them.

## The CLI on its own (Linux, WSL, CI)

If you installed `deploys` with `install.sh`, remove it with the same `--prefix` you used:

```bash
curl -fsSL https://deploycenter.app/install.sh | sh -s -- --uninstall
```

Your config folder (`~/.config/deploys`) stays; delete it to remove it too. Also remove, where you added them,
the GitHub Action workflow files that call Deploy Center and a Docker image you built from `integrations/docker`.

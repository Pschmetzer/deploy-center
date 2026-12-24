# Troubleshooting

Each heading is a message the app or `deploys` shows, word for word. Search this page for the text you see.

In the app, an error in the log or details window has a **Help** button that opens the matching section here.

`deploys creds` shows where each platform's key comes from, whether it is accepted and how old a keychain key is. Where the keychain is off limits (CI, SSH, a locked login keychain), set `<NAME>_CMD`, a command that prints the key: `RENDER_API_KEY_CMD='op read op://vault/render/key'` (1Password, pass, Vault); it is asked after the variable and before the keychain ([CLI.md](CLI.md#environment-variables)).

`deploys hooks install` (a Git `pre-push` hook in one repo) and the `hooks.d` folder (scripts that run around a deploy, [CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd)) have nothing to do with each other. If a pre-deploy script does not run, look at the line `hooks.d: <file> ... was not run`: a file the group or others can write to, or one that is not yours, is skipped (`chmod go-w`). `deploys certs` shows which TLS certificates run out soon.

Under **Settings → Platforms → Health**, a Vercel or Render login that has been in use for 90 days gets a note to consider renewing it. The age counts from the day the app first saw the login, so it is a nudge, not a fact about the token.

First steps for any problem:

- `deploys doctor` prints what is connected as JSON: `jq`, `jqVersion`, `bashVersion`, `githubCli`, `githubLoggedIn`, `gitlabCli`, `gitlabLoggedIn`, `readonly`, and the fields of each platform that is on (Vercel: `vercelCli`, `vercelApi`, `vercelLoggedIn`; Render: `renderKey`, `renderKeySource`; deploy hooks: `hookReady`, `hooks`). For Netlify, Cloudflare, Amplify, DigitalOcean and Coolify ask the platform itself, for example `deploys netlify doctor`: their answers share field names (`provider`, and `key`, `tokenOk`, `error` for three of them), and in the combined answer only the last one of each is left.
- In the app, **Settings → Platforms → Health** shows the same per platform as a checklist, with what to do for each problem.
- In the app, **Settings → Help → Copy diagnostics** copies versions and what is connected, without project names or keys. Paste it into an issue.
- **Settings → Help → Open the error log** opens `~/Library/Logs/DeployCenter.log`: every failed call to `deploys` and what it said.
- An environment variable can change what `deploys` does (`DEPLOYS_READONLY`, `DEPLOYS_NO_GITHUB`, `DEPLOYS_CONFIG`, …). [CLI.md](CLI.md) lists them all.

The app runs the `deploys` script inside it (`Deploy Center.app/Contents/Resources/deploys`), so every error below can be reproduced in Terminal with the same command.

## The short version: message, cause, fix

The messages that every host shares come from one place (`lib/http.sh`), so one table covers them. The rest of this page has the details per host.

| You see | Cause | Fix |
|---|---|---|
| `-> HTTP 401 (the key is wrong or expired …)` | The key was revoked, expired or copied wrong. | Save a new key (`pbpaste \| deploys <host> set-key`); `deploys creds` shows where each key comes from and whether it is accepted. |
| `-> HTTP 403 (the key is wrong or expired …)` | The key lacks the permission for this call (a read-only token, a team or scope it does not cover). | Create a key with the rights the host's page in [docs/providers](providers/README.md) names, and save it again. |
| `-> HTTP 403 (rate limit: … try again later)` | GitHub answers its rate limit with 403. | Wait the seconds it names. `DEPLOYS_NO_GITHUB=1` skips the GitHub calls. |
| `-> HTTP 404 (not found: renamed or deleted?)`, or with what is missing: `(not found: no service "srv-1"; renamed or deleted?)` | The project or service is gone, was renamed, or the key's account cannot see it. | `deploys list` for the current names; map a renamed project again. |
| `-> HTTP 429 (rate limit: …)` | The host's API budget is spent; several apps and scripts may share it. | Wait. Calls with a `Retry-After` are tried again by themselves, up to a minute. Fewer parallel readers, a longer refresh. |
| `-> HTTP 5xx (… had a problem: try again later)` | The host's API is down or overloaded. | Check the host's status page; try again later. A read is retried; a start is not. |
| `-> HTTP 000 (no answer: network or timeout)` | No network, a proxy or VPN in the way, or a timeout. | Check the connection; behind a proxy, set `HTTPS_PROXY`. |
| Fly.io: `HTTP 401` with a token from `fly tokens create` | A token that starts with `FlyV1 ` has to be sent as it is, not as a Bearer token; an old copy was saved without the prefix. | Save the whole token including `FlyV1 ` again: `deploys fly set-key`. |
| Amplify: `credentials expired: aws sso login` | The AWS SSO session ran out. | `aws sso login` (with `--profile` if the message names one), then try again. |
| `… repeats a cursor; not all … were read` (Northflank), `the service list repeats a page` (Render) | The host's paging answered the same page twice; the read stops instead of looping. | Try again later. If it stays, open an issue with the host and its `--debug` output (no key in it). |
| `hooks.d: <file> … was not run` | The script is writable by its group or others, or is not yours. | `chmod 700` it; see above. |

## Installing

### Homebrew asks you to trust the tap

Homebrew 6 asks once before it installs from a third-party tap. Trust it, then install:

```bash
brew tap pschmetzer/tap && { brew trust pschmetzer/tap 2>/dev/null; brew install --cask deploy-center; }
```

### No admin rights

`/Applications` needs an admin password. Install into your own Applications folder instead:

```bash
brew install --cask deploy-center --appdir="$HOME/Applications"
```

By hand: unzip the release and drag **Deploy Center** into `~/Applications`. The built-in updater (Sparkle) replaces the app where it is, so updates need no admin rights either.

### macOS says the app cannot be opened (Gatekeeper)

Releases are signed with a Developer ID and notarized by Apple, so they open without a warning. If macOS still refuses:

1. Download the zip again from [the latest release](https://github.com/Pschmetzer/deploy-center/releases/latest). A broken or partial download is the usual cause.
2. Check what Gatekeeper says:
   ```bash
   spctl -a -vv "/Applications/Deploy Center.app"
   ```
   `accepted` and `source=Notarized Developer ID` is the expected answer.
3. If it says `rejected`, please open an issue with that output. Do not turn Gatekeeper off for it.

A build you made yourself with `./build.sh` is not notarized. Open it with right-click → **Open** the first time.

### Installing the CLI on Linux or WSL with install.sh

The script prints what is missing after the install, with the command for your package manager.
Messages it may show:

- **"install.sh: curl is needed to download the release (see below for jq, which deploys needs too)"** or **"install.sh: tar is needed to unpack the release"**: install them with your package manager and run the script again.
- **"install.sh: SHA-256 mismatch for … Nothing was installed."**: the download is broken or was changed on the way. Run it again; if it repeats, open an issue and do not install by hand.
- **"install.sh: … is not writable and sudo is missing."**: use the default prefix (`~/.local`), pass `--prefix "$HOME/.local"`, or run as root.
- **"install.sh: …/deploys exists and was not installed by this script (Homebrew or by hand?)"**: remove that file, pick another `--prefix`, or pass `--force`.
- **"install.sh: DEPLOYS_INSTALL_BASE is set: downloading from … instead of the GitHub releases."**: something set that variable (a CI job, your shell profile). Unset it unless you put it there on purpose.
- **"… is not on your PATH. Add it, then open a new terminal"**: add the line the script prints to `~/.bashrc` or `~/.zshrc`.
- **"install.sh: deploys is installed, but needs the required tools above before it can run."**: install `bash`, `jq` and `curl` with the commands listed above it. On WSL, install them inside the Linux distribution, not on Windows.

## Vercel

### Connect Vercel – "Install the Vercel CLI, then log in once in Terminal."

The app did not find the `vercel` command. Install it, then log in:

```bash
npm i -g vercel
vercel login
```

Then press **Done – check again**.

### `vercel` is installed (nvm, volta, fnm), but the app does not find it

A Mac app does not get your Terminal's `PATH`. The app looks in `/opt/homebrew/bin`, `/usr/local/bin` and `~/.local/bin`, plus the `PATH` of your **login shell**, which it reads once a day.

A login shell started by the app (`zsh -l`) does not read `~/.zshrc`. If nvm is set up only in `~/.zshrc`, neither `vercel` nor `node` is found. Check what the app will see:

```bash
zsh -lc 'command -v vercel node'
```

If that prints nothing, pick one:

- Move the nvm (or volta, fnm) setup lines from `~/.zshrc` into `~/.zprofile`.
- Or install Node with Homebrew (`brew install node`), then `npm i -g vercel`. Both land in `/opt/homebrew/bin`.

The app keeps the `PATH` it read for a day. To read it again now, quit the app, run the line below, and open it again:

```bash
defaults delete app.deploycenter.mac searchPath
```

### Connect Vercel – "Log in once in Terminal. The app uses that login."

`vercel` is there but not logged in. Run `vercel login`. In Terminal the same case reads:

> Error: The vercel CLI is not logged in. Run: vercel login

### Update the Vercel CLI – "Your Vercel CLI is too old (it has no `vercel api`)."

```bash
npm i -g vercel@latest
```

### "Several Vercel teams. Choose one: deploys vercel team <id>"

Your login belongs to more than one team. The error lists each team id and name. Pick one:

```bash
deploys vercel team team_abc123
```

The choice is saved in `~/.config/deploys/vercel-team`. In CI, set `DEPLOYS_VERCEL_TEAM` instead. The example workflows read it from the repository variable `DEPLOYS_VERCEL_TEAM` (`vars.DEPLOYS_VERCEL_TEAM`). Some older examples read `vars.VERCEL_TEAM`: if you copied one of those, rename the variable under Settings → Secrets and variables → Actions → Variables, or keep the old name in your copy.

### "Vercel could not be loaded" (or "Render could not be loaded")

The last read of the list failed. The banner says when the list on screen is from, and the line under it is what `deploys` reported. Press **Try again** first: a network blip is the usual cause. Vercel reads are asked again by themselves, Render reads up to three times, so a message that stays means the problem is still there.

- `fetch failed`, `ETIMEDOUT`, `ENOTFOUND`, `ECONNRESET`, or `no answer from Render (network or timeout)`: the Mac could not reach the platform. Check the network, a VPN or a proxy.
- `no answer within … s`: the Vercel CLI hung. Try `vercel whoami` in Terminal: if that hangs too, the problem is the CLI or the network, not Deploy Center.
- A 401 or 403 in the message: the login or key is wrong or expired. Vercel: `vercel login`. Render: see below.

When only the newest builds could not be read, the list still comes. The row gets a small ⓘ whose tooltip says *The newest builds could not be read: a build under way may not show*. That is a notice, not an error: the next refresh fills it in.

### "<project> has no remembered repo. Turn its auto-deploy off with this tool, add it to …/vercel-repos.json, or map it: deploys vercel map <project> <owner/repo> [branch]"

Deploy Center learns a project's repo when it turns auto-deploy off. A project that was disconnected some other way has no repo on record. Tell it:

```bash
deploys vercel map my-project me/my-repo main
```

In the app such a row says **repo unknown**.

### "Skipped or canceled by Vercel (Ignored Build Step?)"

Vercel canceled the build, usually because the project's **Ignored Build Step** decided nothing changed. That is not an error. See [GLOSSARY.md](GLOSSARY.md#ignored-build-step).

## GitHub

### "GitHub CLI is not logged in, so the waiting commits and PRs cannot be counted. In Terminal: gh auth login"

The GitHub CLI is optional. Without it, deploying works, but the app cannot see what is waiting on GitHub: no **New changes**, no counts, and **Tick all changed** has nothing to select.

```bash
brew install gh
gh auth login
```

`deploys explain my-project` says the same in Terminal:

> unknown: the branch head is not known (gh missing or not logged in?)

### "GitHub's hourly budget is nearly spent …"

GitHub allows a fixed number of API calls per hour for your login. Under 300 left, Deploy Center reads only the newest commit of each branch and skips the counts. They come back when the hour resets. `deploys github-budget` shows what is left. More: [GitHub's API rate limit with many repos](https://deploycenter.app/guides/github-api-rate-limit-with-many-repos/).

## GitLab

### "gitlab: HTTP 401: …"

GitLab refused the token, or glab is not logged in to that host. Run `deploys doctor`: `gitlabLoggedIn` must be true. Log in again with `glab auth login` (self-managed: `--hostname git.example.com`), or make a new personal access token with the `read_api` scope and put it in `GITLAB_TOKEN`. See [GITLAB.md](GITLAB.md#set-up).

### Repos on a self-managed GitLab show no numbers

The token goes only to `GITLAB_HOST`, gitlab.com when unset. Set `GITLAB_HOST=git.example.com`. The app starts `deploys` from launchd, which does not read your shell profile: put the variables in `~/.zprofile`, or use glab, which keeps its own login.

## Render

### Connect Render

Create an API key at dashboard.render.com → Account Settings → API Keys and paste it into the app. It is stored in your macOS keychain. In Terminal:

```bash
pbpaste | deploys render set-key
```

Related messages:

- `Error: No Render API key. Create one at dashboard.render.com > Account Settings > API Keys, then: deploys render set-key`
- `Error: Pipe the key in: pbpaste | deploys render set-key` (nothing came in on stdin)
- `Error: That does not look like a Render API key` (it has a space or a quote in it; copy it again)

### "… -> HTTP 401 (the Render key is wrong or expired: deploys render set-key)"

Render refused the key (401 or 403). It was revoked, expired, or copied wrong. Create a new one and save it again with `pbpaste | deploys render set-key`. The new key replaces the old one.

### "… -> HTTP 429 (rate limit: try again in a minute)"

Render limits how fast its API may be called. Deploy Center already waits and retries twice. Try again in a minute.

### "… -> HTTP 404 (not found: renamed or deleted?)"

The service was renamed or deleted on Render. Reload the list.

### Auto-deploy turns itself back on

A Render **Blueprint** with auto-sync can apply `render.yaml` again on a push. Add `autoDeployTrigger: off` to the services in `render.yaml`. `deploys triggers` lists Blueprints with auto-sync on.

## Opt-in hosts

### "Netlify is off. Turn it on: deploys providers enable netlify"

Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages and deploy hooks are off until you
turn them on, so no command talks to them by accident. Run the command from the message (the name
differs per host), then set its key. `deploys providers` lists which are on.

### "No Cloudflare API token. …" / "No Coolify token. …"

The host is on, but no key is stored for it. The message says where to create one. Then
`pbpaste | deploys <host> set-key` (AWS Amplify takes a profile name instead:
`echo my-profile | deploys amplify set-key`). Each host's page has the details:
[Netlify](providers/netlify.md), [Cloudflare Pages](providers/cloudflare.md),
[AWS Amplify](providers/amplify.md), [DigitalOcean](providers/digitalocean.md),
[Coolify](providers/coolify.md), [Fly.io](providers/fly.md), [Railway](providers/railway.md),
[Heroku](providers/heroku.md), [Firebase Hosting](providers/firebase.md), [GitHub Pages](providers/ghpages.md),
[deploy hooks](providers/hook.md).

### "… has no build hook yet. Run: deploys netlify autodeploy-off …"

Netlify deploys by hand through a build hook, which `autodeploy-off` creates. Run it once for that site.

### AWS Amplify: no apps, or the wrong ones

Amplify is reached through the `aws` CLI, so `aws sts get-caller-identity --profile <name>` has to work first
(`aws configure sso` or `aws configure`). Only apps in one region are listed: `AWS_REGION`, else the profile's region.
Set `AWS_REGION` to the region of the app you expect. The identity needs the `amplify:` permissions listed in
[the Amplify page](providers/amplify.md). Which profile is used: `DEPLOYS_AMPLIFY_PROFILE`, then `AWS_PROFILE`, then the keychain.

### DigitalOcean: HTTP 401, or an app that still deploys on push

401 means the token is wrong or expired: `pbpaste | deploys digitalocean set-key`. The token needs read and update scope
for apps. If a component still deploys on push after `autodeploy-off`, the message names it; the previous spec is kept in
`~/.config/deploys/do-specs/<app-id>.json`. See [the DigitalOcean page](providers/digitalocean.md).

### Coolify: 403 "API is disabled", or 403 on every application

In Coolify, turn on API access under Settings > Advanced. A token limited to some projects cannot use `/applications`
at all: create one with team-wide scope and the permissions `read`, `write` and `deploy`. A plain `http://` instance
that is not this machine is refused unless you set `DEPLOYS_COOLIFY_ALLOW_HTTP=1`. See [the Coolify page](providers/coolify.md).

### Cloudflare Pages: "unverified" or a deployment that was skipped

Cloudflare does not document whether a deployment you create builds while push-deploys are off. Run
`deploys cloudflare selftest <project> --yes` once (it uses one build); `deploys cloudflare doctor` then says
`verified` or `failed`. See [the Cloudflare page](providers/cloudflare.md).

### Deploy hook: "triggered" and nothing more

A deploy hook has no status API, so a 2xx answer counts as ready. The URL is a secret and lives in the keychain
(or a 0600 file on Linux); `deploys hook set-key <name>` replaces it. See [the hook page](providers/hook.md).

## Claude, MCP and scans

### The agent says deploys are not allowed

The MCP server is read-only by default. Deploying has to be turned on in the server's environment with
`DEPLOYS_MCP_ALLOW_DEPLOY=1`, and then it still asks you before each deploy. Ask the agent to call
`deploys_doctor`: its `mcpServer` part says which `deploys` the server runs (and whether from `DEPLOYS_BIN`, the
app or `PATH`), whether writes are `on`, `preview` or `off`, the allowed projects, and how much of
`DEPLOYS_MCP_MAX_DEPLOYS` and `DEPLOYS_MCP_MAX_PER_HOUR` is used. See [integrations/mcp](../integrations/mcp/README.md).

### The MCP server or the Claude Code plugin cannot find `deploys`

It looks in this order: `DEPLOYS_BIN`, the copy inside `Deploy Center.app` (in `/Applications` or `~/Applications`),
then `PATH`. Set `DEPLOYS_BIN` to the file you mean, and check that `deploys --version` runs in a terminal.

### "Find bugs with Claude" does nothing, or says it is not set up

The bug scan runs the Claude Code CLI on this Mac. Install it and log in once (`npm i -g @anthropic-ai/claude-code`, then
`claude login`), and log `gh` in, because it clones and opens the pull request. `deploys scan status --json` shows what is
missing. A second scan of a repo is refused while one runs or while its scan PR is open, and at most 4 scans run per 24 hours
(`DEPLOYS_SCAN_PER_DAY`). A scan whose process is gone (restart, sleep) is marked failed: keep the Mac awake for 10 to 30
minutes. See [SCAN.md](SCAN.md).

### The security check shows a tool as missing

`deploys check` needs `osv-scanner`, `gitleaks` and `semgrep` (`brew install osv-scanner gitleaks semgrep`). A missing tool is
shown as missing and the others still run. Secrets it finds are never sent to Claude: rotate them.

### Rollback did not do what I expected

A rollback goes back to the deploy before the live one, on every host except a plain deploy hook. With auto-deploy on, the
next push deploys again, so turn it off or fix forward. It does not undo database migrations or environment changes.
`deploys verify <project>` rolls back by itself on a 5xx; `--no-rollback` only reports. See [SAFE-DEPLOY.md](SAFE-DEPLOY.md).

## Editor, launcher and menu bar add-ons

### VS Code, Cursor or Windsurf says "deploys not found"

The extension looks in the setting `deployCenter.cliPath`, then inside `Deploy Center.app` in `/Applications` or
`~/Applications`, then on `PATH` (also `/opt/homebrew/bin` and `/usr/local/bin`). Set `deployCenter.cliPath` to the file
you mean. In an SSH, WSL or Dev Container window the extension runs on your own machine and shows every project, because
it cannot read the remote folder's git remote from there. See [integrations/vscode](../integrations/vscode/README.md).

### Raycast finds `deploys` but not `vercel`, or a key command fails

Raycast starts commands with a short `PATH`; Homebrew's folders are added, others are not. Add the folder of `vercel` (for
example a global npm folder) under **Extra PATH** in the extension's preferences. `deploys` gets only part of the
environment: list the names a key command needs (`OP_SERVICE_ACCOUNT_TOKEN`, `VAULT_ADDR`) in `DEPLOYS_PASS_ENV`, comma
separated. The VS Code extension works the same way. See [integrations/raycast](../integrations/raycast/README.md).

### The SwiftBar plugin shows `Deploys ?`, or the prompt segment shows nothing

`Deploys ?` means the CLI or `jq` is missing, or no project could be read; the plugin's menu says which. Install `jq`
(`brew install jq`) and set `DEPLOYS` in the plugin's environment if the CLI is somewhere else. The prompt segment prints
nothing while everything is live, and also until its first background refresh has finished:
`deploys-prompt.sh --refresh` reads the CLI at once. See [integrations/swiftbar](../integrations/swiftbar/README.md) and
[integrations/prompt](../integrations/prompt/README.md).

### The pre-push hook says nothing

It stays silent on purpose when `deploys` or `jq` is missing, the remote is not on GitHub or the check fails, and when no
project of that repo still deploys on push. After `DEPLOYS_PREPUSH_TIMEOUT` seconds (default 20) it prints "no answer"
and lets the push go. Check that `git config deploys.prepush.skip` is not `true` and `DEPLOYS_PREPUSH` is not `off`. See [integrations/hooks](../integrations/hooks/README.md).

### The vercel shim says "the real vercel CLI was not found"

Install the Vercel CLI (`npm i -g vercel`) or set `VERCEL_REAL_BIN` to it. `command -v vercel` must show the shim in
`~/.local/bin`, before the real CLI in `PATH`. A shim that reaches itself again through a second copy or a symlink stops
with exit 127. See [integrations/vercel-shim](../integrations/vercel-shim/README.md).

## A deploy was refused

### "deploy window closed"

A rule in `window.json` (or the shared `deploy-center.json`) says deploys are closed now. `deploys window` shows why and
exits 1 while it is closed. In an emergency `--force "why"` goes through, and the reason is written to the journal.
See [SAFE-DEPLOY.md](SAFE-DEPLOY.md).

### Nothing can be changed (observer mode)

With `DEPLOYS_READONLY` set (any value but `0`, `false`, `no`, `off`) or observer mode turned on, `deploys` only reads.
Turn it off with `deploys readonly off`, or unset the variable. See [TEAM.md](TEAM.md).

### `deploys` says jq (or curl, or bash) is missing

`jq`, `curl` and `bash` are required, `perl` is optional. `install.sh` names what is missing and how to install it on your system;
`deploys doctor` checks again.

## Auto-deploy guard

### The guard turned auto-deploy off again, but I wanted it on

That is its job: what is on without a running allowance gets turned off. Allow it for a while
instead, for example `deploys autodeploy allow vercel my-project 4` (4 hours), or in **Settings →
Auto-deploy guard → Allow auto-deploy …**. `deploys guard schedule off` stops the guard. Details: [GUARD.md](GUARD.md).

### The guard did nothing on its first run

The first run after `deploys guard schedule on` only reports what it would turn off; it acts from
the next run on. `deploys guard status` shows the last run; the log is
`~/Library/Logs/DeployCenter-guard.log`.

## Team mode

### "Observer mode (…): "deploys …" changes something and is refused."

This Mac is an observer: you are on the `observers` list of the repo's `deploy-center.json`, or observer mode is on here. Observers can look, not deploy. The message ends with what to do: `deploys readonly off`, unset `DEPLOYS_READONLY`, or ask to be taken off the list. See [TEAM.md](TEAM.md).

## Claude and Autofix

### "No Anthropic API key. Run: pbpaste | deploys ai set-key (or set ANTHROPIC_API_KEY)"

Claude in the app needs your own Anthropic API key. Add it in **Settings → Claude**, or copy it and run `pbpaste | deploys ai set-key`. See [CLAUDE-IN-APP.md](CLAUDE-IN-APP.md#turning-it-on).

### "Anthropic refused the key (401). Check it in Settings > Claude in the app, or: deploys ai verify"

The key was deleted or mistyped. `deploys ai verify` tests it. Make a new one at console.anthropic.com and store it again.

### "This month's Claude cap is reached (… of … tokens). Raise it in Settings > Claude in the app, or: deploys ai cap <tokens>"

Deploy Center stops calling Claude once your monthly cap is used up. It starts again next month, or at once if you raise the cap.

### "That does not look like a routine token (sk-ant-...)"

`deploys autofix set-token` takes the token of the Claude Code routine, which starts with `sk-ant-`. Copy it again from the routine at claude.ai → Code → Routines, then `pbpaste | deploys autofix set-token`. See [AUTOFIX.md](AUTOFIX.md#setup-once).

### "autofix is running already"

Another Autofix run holds the lock, often the scheduled one. Wait for it. A run that died leaves the lock behind; it is taken over after 30 minutes.

### "The config file is not valid JSON. Nothing was changed."

**Connect** next to Claude Desktop (Settings → Claude) edits `~/Library/Application Support/Claude/claude_desktop_config.json` only when it is valid JSON. Fix or remove the broken file, then connect again.

## iPhone

How the iPhone app connects and what it does: [IPHONE.md](IPHONE.md).

### "This build cannot use iCloud Keychain. Use the QR code."

A self-built (ad hoc signed) app has no keychain group to share with the iPhone. Use **Show a QR code for the iPhone …** in Settings → iPhone, or install a release.

### "Could not write to iCloud Keychain (error …)"

The Mac's keychain refused the item. The number is the keychain's error code (`security error <number>` in Terminal explains it); the same line is in the error log. Check that iCloud Keychain is on (System Settings → your name → iCloud → Passwords), or use the QR code instead.

### iPhone in a company network

- **"The certificate … is not trusted" or a TLS error**: the network inspects TLS with a company certificate. Ask IT to
  install and trust its root certificate on the iPhone (MDM), or use another network. The app makes no exception for it.
- **Timeouts behind a proxy**: the phone uses the proxy iOS is set to; check that `api.vercel.com`, `api.render.com` and
  `api.github.com` are allowed on port 443.
- **"Sign-in to the Wi-Fi needed" or HTML instead of data**: a captive portal (hotel, train, guest Wi-Fi) answers before
  you have signed in. Open Safari, sign in, then refresh.
- **Nothing loads, no error**: Low Data Mode or Background App Refresh off holds back the refresh in the background;
  pull to refresh in the app.

The hosts, the data and the network rules for IT are in [IPHONE-DATA.md](IPHONE-DATA.md#for-it-networks-vpn-and-device-management).

## Deploying

### "<project> is being started already (wait a minute)"

The same project was started less than a minute ago, from the app or from Terminal. The lock stops two builds from two quick clicks. It expires after a minute, and at once if the start failed.

### "No answer after 120 seconds – try again."

A call to Vercel, Render or GitHub hung. Check your network and try again.

### "no result after 40 min – still asking, check the dashboard"

A deploy has had no result for 40 minutes. The app keeps asking every 30 seconds and the row stays locked, so a second paid build cannot start by accident. You also get a notification ("my-project has no result after 40 minutes"). The deploy may still be running: look in the Vercel or Render dashboard, or run `deploys watch my-project`.

### "No result after 12 hours – check the dashboard"

The app gave up following a deploy after 12 hours. The row is free again, but a new start of the same project right away is held until you have looked. Check the dashboard to see what happened to the deploy.

### "Not started: the backend of the same repo failed"

When a Vercel frontend and a Render backend deploy from the same repo in one run, the frontend waits for the backend. The backend failed, so the frontend was not started. Fix the backend first.

### A build ran although auto-deploy is off

Something else started it: a GitHub workflow, a deploy hook, or a Render Blueprint. List what started builds in the last 24 hours and which workflows deploy by themselves:

```bash
deploys triggers
```

## Updating

### An update does not install

**Check for Updates …** (in the app menu) and the daily check use Sparkle: it reads `deploycenter.app/appcast.xml`, downloads the new version from GitHub and checks its EdDSA signature before it replaces the app. While deploys are running it waits and installs once they are done. If a check or the download fails, the app stays as it was and the error log has a line starting with `update failed:`. Install by hand from [the latest release](https://github.com/Pschmetzer/deploy-center/releases/latest), or with `brew upgrade --cask --greedy deploy-center`.

## The widget is not in the widget gallery

Check the app list on the left of the gallery (search finds nothing there). If no app from outside Apple is listed at all, macOS has not loaded third-party widgets yet: restart the Mac, then look for **Deploy Center**. If only Deploy Center is missing, the installed copy may have no widget: `ls ~/Applications/"Deploy Center.app"/Contents/PlugIns` must show `DeployCenterWidgets.appex`. Reinstall from the release, or build with `./build.sh --widgets --install`.

## Speed mode does not start

`deploys speed status` says why it is off or waiting, with the load and the merges per minute. A round waits while
the Mac is short of memory or CPU (`deploys perf status`). A normal pass that holds the lock blocks it too:
`deploys speed kick` ends that pass and starts a round at once. [PRS.md](PRS.md)

## A pull request is not merged

`deploys prs` lists your open pull requests and what blocks each one. Green pull requests are merged only with
`deploys prs set autoMerge on`, and conflicts are fixed only with `deploys prs set autoResolve on`; both are off
until you turn them on. Repos on the deny list (`deploys prs deny <repo>`) are skipped. [PRS.md](PRS.md)

## Repo upkeep and settings files

### "Not rescued: the changes in … hold something that must not be pushed"

`deploys repos rescue` found a file name that looks like a secret (`.env`, `*.pem`, `*.key`, `id_rsa`, `credentials` …), text that looks like a token or a private key, a file over 5 MB, more than 300 files or a nested repository; the lines below the message name them. Add build output to `.gitignore`, move a secret out of the folder, then run the rescue again. The size limits are `DEPLOYS_STRANDED_MAX_FILES` and `DEPLOYS_STRANDED_MAX_KB`. See [REPOS.md](REPOS.md#left-behind-work-and-its-rescue).

### `deploys repos status` says `needs-hand`

The checkout has uncommitted changes, a merge or rebase that is running, conflicts, or an ignored local file that switching would overwrite; the note next to it says which. `repos sync` never moves such a checkout. Commit or stash the changes (or let `deploys repos rescue` push them to a draft pull request), finish the merge, then sync again.

### "… is not a Deploy Center settings file (deploys settings export)"

`deploys settings import` and `settings diff` take only a file that `deploys settings export` or `settings backup` wrote. A file from `deploys config export` goes to `deploys config import`. "… holds a name that is not a setting that travels" means the file was edited by hand; nothing was changed.

## Build errors

### No Output Directory

The build ran, but the folder the host serves was not created. Set the output directory in the project's settings on the host to the one your build writes (`dist`, `build`, `.next`, `out`), and check that the build command really builds.

### Module not found

An import points at a package or file the build cannot find. Add the package to `dependencies` (not only installed on your Mac), commit the lockfile, and check upper and lower case in the path: the build machine tells them apart, your Mac usually does not.

### Out of memory

The build needs more memory than the build machine has. Give Node more (`NODE_OPTIONS=--max-old-space-size=4096` in the project's variables), turn off source maps you do not need, or pick a larger build machine.

### ENOSPC: no space left on device

The disk of the build machine (or of your Mac) is full. Clear the build cache on the host and deploy again; on your Mac, Deploy Center's disk view shows what takes the room.

### Rate limit exceeded

A service answered that it was asked too often. Wait a few minutes and try again. In a build, this is often the package registry or GitHub: a token raises the limit.

### HTTP 401 / 403

The service refused the login: the key is wrong, expired, or may not do this. Sign in again (`vercel login`, `gh auth login`) or create a new key and save it in Settings.

## Still stuck?

Open an [issue](https://github.com/Pschmetzer/deploy-center/issues) with the output of **Copy diagnostics** and the relevant lines of the error log. Issues are public: remove project names and domains first. Never paste a key.

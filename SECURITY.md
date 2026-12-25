# Security

[English](SECURITY.md) · [Deutsch](SECURITY.de.md)

The plain-language version of what the app reads, stores and sends, and where, is [docs/SECURITY-MODEL.md](docs/SECURITY-MODEL.md).

## Report a problem

Open a [private security advisory](https://github.com/Pschmetzer/deploy-center/security/advisories/new)
(Security tab), not a public issue. Please include the version (app: Settings → Help → "Copy diagnostics";
CLI on Linux, WSL or in CI: `deploys --version` and `deploys where`) and the steps to see the problem. Leave out real project names, domains and keys.

Deploy Center is maintained by one person in their spare time. The aim is a first answer within
7 days, and a fix in a new release as soon as one is ready. There is no bug bounty.

Please give me time to fix a problem before you write about it: a fix in a release, then a few days
for people to update, then the details can be public. If nothing has happened after 90 days, you may
publish what you found. The advisory is where I will credit you, if you want that.

## Supported versions

Only the newest release gets fixes. Update with **Check for Updates …** in the app menu or
`brew upgrade --cask --greedy deploy-center`. The `deploys` CLI, the Docker image and the
integrations in `integrations/` (MCP server, VS Code and Raycast extensions, GitHub Action) are
fixed in the same repo: use the newest release. The iPhone app gets fixes in its newest
build.

| Version | Fixes |
|---|---|
| newest release (see [Releases](https://github.com/Pschmetzer/deploy-center/releases/latest)) | yes |
| anything older | no, update first |

## If a signing key is lost or revoked

Updates carry two signatures: the Developer ID that Apple issues, and an EdDSA key of the app's updater. What you would see:

- **The Developer ID certificate is replaced** (expired, or its key is lost): the next release is signed with a new certificate of
  the same Apple team. The app updates as usual, and the checks in [integrations/VERIFY.md](integrations/VERIFY.md) show the same team id.
- **A certificate is revoked** because its key may be in other hands: macOS refuses to open apps signed with it. A new
  release and an advisory in this repo's Security tab say which versions are affected and how to replace the app by hand
  (download from the releases page, check it, move it over the old one). Your settings stay.
- **The updater's key is lost or changed**: updates stop, and the app has to be replaced by hand once; the release notes say so.
  (An update could bring a new key along while the old one still exists, but the release script does not publish such a release yet.)

An update the app refuses is a reason to stop, not to work around: compare the download with VERIFY.md, and report it as above.
For maintainers, the steps are in [docs/RELEASING.md](docs/RELEASING.md).

## Threat model

Deploy Center runs as you, on your Mac (or in your CI job), with your Vercel, Render and GitHub
logins. It has no server of its own. What it protects:

1. **Your keys**: the Render API key, the Claude routine token, the Anthropic API key, the tokens
   of the opt-in hosts (Netlify, Cloudflare, DigitalOcean, Coolify, Fly.io, Railway, Heroku,
   Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Argo CD, Cloudflare Workers, Deno Deploy; an AWS profile name for
   Amplify), deploy hook URLs, the Vercel, GitHub and GitLab CLI logins, and the keys handed to
   the iPhone app.
2. **Your build minutes and live sites**: nothing may start a build, a rollback or a cancel unless
   you asked for it.
3. **Your Mac**: text that comes from somewhere else must never run as code.

Text from somewhere else is everything the tool did not get from you directly: project and service
names, repo names, commit messages, build logs and workflow file names from the APIs of the hosts
and of GitHub and GitLab; a `deploy-center.json` in a repo (team mode: anyone with push rights
writes it); a `deploycenter://` link any web page can open; arguments an AI agent passes through
the MCP server; Claude's answers in the app; and the build log a Claude routine reads. It is
handled as data:

- `deploys` passes it to `jq` as `--arg`, never inside a filter; builds JSON with `jq`, never with
  `printf`; passes it to `bash -c` as an argument, never as part of the script.
- A project name or deploy id that goes into an API path or query string may not contain
  `/ ? # & % \` or control characters, may not be `.` or `..`, and may not start with `-`. A Vercel
  team id is letters, digits, `_` and `-` only. Anything else is refused before any request.
- The MCP server runs `deploys` with an argument array (no shell), accepts only names matching
  `[A-Za-z0-9._:-]+`, and offers deploy and rollback only with `DEPLOYS_MCP_ALLOW_DEPLOY=1`, one
  project per call. Even then it asks you itself (MCP elicitation) before each one, and refuses a
  client that cannot ask unless started with `DEPLOYS_MCP_CONFIRM=client` (then the client's own
  approval is the only yes; see [integrations/mcp](integrations/mcp/README.md#safety)).

Out of scope: someone who already runs code as your Mac user (they can read your keychain items
the same way the app does), and Vercel, Render, GitHub and their CLIs themselves (report those to
the vendor).

### What can change code or branches

Each of these is off until you turn it on:

- **PR upkeep** (`deploys prs`, `autoResolve` and `autoMerge`): merges the base branch into conflicting pull request
  branches (with Claude Code when git cannot do it alone) and merges green ones. Claude Code runs with the CLI's own
  login and `--restricted`: the repo's own Claude settings and MCP servers are ignored, and the environment variables
  of this Mac that are not needed are removed. It changes files only in that PR branch, and it pushes only when no
  conflict is left and Claude reports the checks passed.
- **Bug scan and nightly check** (`deploys scan`, `deploys nightly`): a Claude Code session on this Mac opens fix pull
  requests. It never merges them.
- **Repo rescue** (`deploys repos rescue`): pushes left-behind work to a new `rescue/…` branch and opens a draft pull
  request. The folder itself is not changed.
- **Autofix**: a Claude routine in Anthropic's cloud, under your Claude account, opens fix pull requests. It never merges.

## What is sent where

| What | To | How |
|---|---|---|
| Project lists, deploys, build logs, starts and rollbacks | Vercel | the `vercel` CLI, with its own login |
| Service lists, deploys, build logs, starts and rollbacks | `api.render.com` | `curl` over HTTPS; the key on stdin (`curl -K -`) |
| Commits, compares, pull requests, check runs, workflow files | `api.github.com` | the `gh` CLI, with its own login |
| Commits, compares, merge requests (only for repos on GitLab) | `GITLAB_HOST` (`gitlab.com` when unset) | the `glab` CLI with its login, or `curl` with `GITLAB_TOKEN` on stdin; never to another host a repo URL names |
| Keys for the iPhone app: the Vercel token for the iPhone, the Render key, the `gh` token | iCloud Keychain (end-to-end encrypted by Apple), or a QR code on screen | only when you turn on Settings → iPhone or show the QR code; see [iPhone link](#iphone-link) |
| The `deploy-center` MCP entry: paths to `node`, the server and `deploys`, and `DEPLOYS_MCP_ALLOW_DEPLOY=1` only if you allow deploys; no key | `~/Library/Application Support/Claude/claude_desktop_config.json`, Claude Code's config | only on Connect in Settings → Claude; only that entry is added or removed |
| The update feed (once a day, can be turned off; no system profile), then the zip | `deploycenter.app/appcast.xml`, `github.com` | HTTPS, see [Updates](#updates) |
| Project icons, and the site check after a deploy (`deploys verify`, plain GETs) | each project's own domain (or the `--url` you pass) | HTTPS to `https://<domain>/` (and `--path`); icon links in that page are followed |
| Is a host down? (a plain GET, nothing of yours) | `www.vercel-status.com`, `status.render.com`, `www.githubstatus.com`; for hosts you turned on `www.netlifystatus.com`, `www.cloudflarestatus.com`, `status.digitalocean.com`; `status.gitlab.com` for repos there; `deploys provider-status` asks them and `status.heroku.com` | HTTPS, from the app and that command |
| A deploy hook with a `statusUrl` (set with `deploys hook add --status-url`): a GET that reads the phase it reports (ready, building, failed), asked when the status is shown | that URL | `curl` over HTTPS (or `http://` to `localhost`), with the `Accept: application/json` header only |
| Opt-in hosts, once turned on (`deploys providers enable <name>`): site lists, deploys, build logs, starts, rollbacks | `api.netlify.com`, `api.cloudflare.com`, AWS Amplify (through the `aws` CLI and your AWS profile), `api.digitalocean.com`, your own Coolify instance (`COOLIFY_URL`), `api.machines.dev` (Fly.io), `backboard.railway.com` (Railway), `api.heroku.com`, `firebasehosting.googleapis.com` (Firebase Hosting), `api.github.com` (GitHub Pages: workflow runs), `app.koyeb.com`, `api.northflank.com`, `auth.scalingo.com`, `api.<region>.scalingo.com`, `management.azure.com`, `run.googleapis.com`, `api-bridge.clever-cloud.com`, `api.upsun.com`, `auth.upsun.com`, `console.deno.com` | HTTPS; each key from the keychain (`deploy-center-<name>`; for Amplify only a profile name) or the environment, on stdin |
| A deploy hook: the POST that starts a build, with the method, headers and body you set; a header may send an environment variable you named in it (`deploys hook list` shows which, under SENDS; never a `DEPLOYS_*` setting) | the hook URL you added (`deploys hook add`) | `curl` over HTTPS (or `http://` to `localhost`); the URL from the keychain, on stdin |
| PR upkeep (`deploys prs`, off by default): when git cannot merge the base into a conflicting pull request branch, the code of that branch | Anthropic, through the `claude` CLI with your login (`--restricted`, see below) | only after `deploys prs set autoResolve on` (or the switch in the app); it pushes only to that PR branch, and only when no conflict is left and the checks pass |
| Claude in the app / `deploys ai` (opt-in, your own key): the masked log excerpt around the first error, or the titles of waiting commits and PRs, or diff stats and risky file names ([details](docs/CLAUDE-IN-APP.md#privacy)) | `api.anthropic.com` | `curl` over HTTPS; the key on stdin; only after you turn it on and save a key, only when you ask, with a monthly token cap |
| Autofix: project, repo, branch, commit, deploy id and the last 60 KB of the build log, masked | `api.anthropic.com` (your routine) | `curl` over HTTPS; the token on stdin; only after you set up a routine and a token |
| The security check (`deploys check`, the app's "Security check"): the package names and versions found in the lockfiles; the Semgrep rule set (`p/default`, downloaded, metrics off) | `api.osv.dev` (OSV-Scanner), `semgrep.dev` (rules) | the tools' own HTTPS requests from this Mac; no code of the repo and no secrets are sent; gitleaks works offline |
| The bug scan (`deploys scan`): the repo, in a Claude Code session started on this Mac | Anthropic, through the `claude` CLI and your login | only when you start a scan |
| `deploys codex`: the code of your repos that Codex reads (the whole repo at the first scan, later the new commits, or a fix or pull request it reviews) and the findings it already knows | OpenAI | the `codex` CLI with its own login, in a read-only sandbox; only when you start it, or daily after `deploys codex schedule on` (off by default) |
| The Claude parts of `deploys codex` (second opinion, stand-in at the Codex usage limit, explain and ask, fixing a finding): that code and the findings | Anthropic | the `claude` CLI with your login, or your autofix routine for a fix in the cloud; only when you run them or switch them on |
| Domain registration dates (`deploys domains-expiry`, “Check” in the app, once a day for the iPhone when the link is on): the registered domain names | `rdap.org`, which forwards to the registry | `curl` over HTTPS |
| `deploys new-deps`: the names of the packages the waiting code adds | `registry.npmjs.org` | `curl` over HTTPS; only when you run it |
| `deploys backup-check`: the Supabase project ref or Render database id | `api.supabase.com` or `api.render.com` | one GET with `curl` over HTTPS, `SUPABASE_ACCESS_TOKEN` or `RENDER_API_KEY` on stdin; only when you run it |
| `deploys render-expiry`, `render-failures`, `render-maintenance` (the first and last also from `deploys morning`): the ids of your services | `api.render.com` | GET with `curl` over HTTPS, the Render key on stdin; only when you run it |
| Archiving finished cloud sessions (on by default once you signed in there): the clicks in your session list | `claude.ai` | the app's built-in Claude browser with your own sign-in, once an hour, and `deploys claude` |
| A daily summary of project names and counts | the webhook you set in `DEPLOYS_NOTIFY_URL` | `integrations/notify/notify.sh`, only when you run it |
| The agent digest: project names, commit titles and authors, PR titles, risk hints | the webhook you set, and an issue in a GitHub repo of yours | `integrations/digest/`, only when you run it (usually from your own GitHub workflow) |

The MCP server, the Claude Code plugin, the Raycast and VS Code extensions run on your Mac and call
`deploys`; they send nothing on their own. The Autofix routine runs in Anthropic's cloud under your
Claude account and reads your repo there; what it keeps is governed by Anthropic's terms, not ours.

Nothing else leaves the Mac: no telemetry, no crash reports.

### Getting the software

| What | From |
|---|---|
| The app (zip), by hand or through an update | `github.com` releases (the feed: `deploycenter.app/appcast.xml`, GitHub Pages) |
| The app with Homebrew (`brew install --cask`) | the tap `Pschmetzer/homebrew-tap` on GitHub, the zip from `github.com` releases. Homebrew itself may send its own analytics; `brew analytics off` turns them off. |
| The CLI with `install.sh` | the script from `deploycenter.app` (GitHub Pages), `checksums.txt` and the tarball from `github.com` releases |
| The CLI with Homebrew (`brew install pschmetzer/tap/deploys`) | the formula from the tap, the tarball from `github.com` releases |

At a terminal, `deploys --version` and `deploys doctor` read the newest release's `checksums.txt` from
`github.com` at most once a day, to say that an update is out. `DEPLOYS_UPDATE_HINT=off` turns this off.

GitHub sees the IP address and time of each download, as for any download from GitHub.

## Keys and secrets

- The Render key is stored in the macOS keychain (service `deploy-center-render`), the routine token
  under `deploy-center-routine`, the Anthropic key under `deploy-center-anthropic`, the keys of the
  opt-in hosts under `deploy-center-<name>`, each deploy hook URL under `deploy-center-hook-<name>`
  a Vercel token made for the iPhone under `deploy-center-phone-vercel`, and the Vercel token from `deploys vercel set-key` under `deploy-center-vercel`. All of them are read from stdin when you set them, stored through
  `security -i` on stdin, and handed to `curl` on stdin. They are never a command-line argument
  (visible in `ps`), and never printed: not by `where`, `doctor`, `autofix status`, `--json` output
  or error messages. Prefer a key made only for this app.
- *Connect the iPhone app* copies the Vercel token, the Render key and the GitHub token into one
  item of your iCloud Keychain (`app.deploycenter.link`), end-to-end encrypted by Apple. Turning the
  switch off deletes that item on all your devices.
- `RENDER_API_KEY` and `DEPLOYS_ROUTINE_TOKEN` in the environment take precedence (for CI). They are
  not tested against the host before use, as `set-key` tests a key before it saves it; they are only
  refused when they contain a quote, a backslash or a line break. Set them only from a secret store.
- `<NAME>_CMD` (for example `RENDER_API_KEY_CMD='op read op://vault/render/key'`) is a command that prints
  the key. It is yours, from your environment: `deploys` runs it with `bash -c` on this Mac, asks it
  for up to 20 seconds, and uses the first line. The key is refused when it has a quote or a backslash.
  It is asked after the variable and before the keychain.
- Claude accounts for the PR upkeep and the other Claude calls are kept in folders under
  `claude-profiles/` in the config folder, each one signed in once (`deploys prs claude add`), with
  mode `700`. `deploys prs claude remove <name>` signs the folder out and deletes it.
- While `render json` reads many services at once, the key sits in a `0600` file inside a `0700`
  `mktemp -d` folder and is removed right after.
- `do-specs/<app-id>.json` in the config folder (mode `0600`, DigitalOcean App Platform) keeps the app spec from before
  the last `off` that changed a flag, so `on` can put the flags back. The spec can hold plain environment values; it
  does not hold the API token.
- `~/.config/deploys` is set to `0700` on every run. It holds the remembered repos, the team id,
  the ignore list, locks and the Autofix state, but no API key. Deploy hook URLs (Netlify's in
  `netlify-hooks.json`, and `hook-urls/` when there is no keychain) are secrets too: anyone with
  one can start a build. They are `0600` files and never printed.

### Autofix log masking

Before a build log goes to the routine, `deploys` masks what it recognizes: `Authorization: Bearer …`
headers; `NAME=value`, `NAME: value` and `"name": "value"` where the name ends in `token`, `secret`,
`password`, `api_key`, `access_key`, `_key`, `auth`, `credentials` or `dsn`; `--token`/`--password`
arguments; passwords in URLs; private key blocks; and tokens with a known prefix (Anthropic/OpenAI
`sk-`, Stripe `sk_`/`rk_`/`pk_`/`whsec_`, GitHub `ghp_`…/`github_pat_`, GitLab `glpat-`, Slack
`xox?-`, AWS `AKIA`/`ASIA`, Google `AIza`, npm `npm_`, Render `rnd_`, Vercel `vcp_`/`vck_`, others
(`af_mask` in `deploys` has the full list), and JWTs). A Vercel token without a prefix is masked only
next to a telling name (`VERCEL_TOKEN=`, `--token`). Masking is a help, not a guarantee. If a build can print secrets in another shape, do not turn Autofix on.

The routine's prompt tells it that the payload is untrusted data and never to merge; a person
merges the fix PR. A merged fix is deployed once, at its merge commit, only while the build
it fixes is still failed; otherwise it is only announced.

## iPhone link

The iPhone app has no login of its own. It gets keys from the Mac in one of two ways:

- **iCloud Keychain** (Settings → iPhone → *Connect the iPhone app*): one synced keychain item
  (service `app.deploycenter.link`) holds the Vercel token made for the iPhone, the Render key and
  the GitHub token of the `gh` CLI. It reaches every device signed in with your Apple ID. Turning
  the switch off deletes it there too (`PhoneLink.remove`); deleting the app does not.
- **QR code** (*Show a QR code for the iPhone …*): the same keys, as base64 JSON behind
  `deploycenter-link:1:`. They are not encrypted: anyone who sees or photographs the code has the
  keys. The window closes after 60 seconds, and the iPhone app refuses a code made more than 90
  seconds ago, but the keys in it do not expire. You can lock the code with a password (at least 8
  characters; AES-GCM, key from PBKDF2): the iPhone asks for it, and no screen shows it.

Use a Vercel token made only for the phone, and a Render key you can revoke. If a code may have
been seen, or a device is lost, revoke the keys at Vercel, Render and GitHub; removing the link
does not make a copied key useless.

### On the iPhone itself

- Keys are stored `…ThisDeviceOnly` (after first unlock, or only while unlocked with *Strict protection*): they
  are in no backup and never leave the phone; the app's own keychain group, not the team group the Mac link uses.
- With *Strict protection* (the switch, or the MDM's `strictKeyProtection`) no key is read while the app is in the
  background: no background check, and a deploy is followed only while the app is open.
- Every request that changes something (deploy, rollback, cancel, a Render service action, the auto-deploy switch)
  comes after Face ID, Touch ID or the device code; *Face ID or Touch ID only* drops the code. A widget, Siri, a note or a
  `deploycenter://deploy` link only opens the question.
- With *Lock the app* (or masked names) notifications, Siri, Spotlight and the Live Activity name no project; the
  morning and evening summaries hold numbers only; widgets mark names `.privacySensitive()`.
- Build logs, pull request titles and commit texts pass through `LogMask` before they are shown; a copied log stays
  on the device (no Universal Clipboard) and expires after ten minutes. Keys go only to the three API hosts.
- `ios/Tests/check-security.py` keeps these rules on every change (it runs in `tests/ios-rule-tests.sh`, also on
  Linux), and `ios/Tests/check-security-mutants.py` proves that each rule fails on a broken copy.

## What starts a build, and what runs on its own

- Every start, rollback and cancel is a click in the app or a command (`deploy-changed` only with
  `--yes`). A second start of the same project within a minute is refused.
- Some automations deploy or merge without a click, but each one is off until you switch it on:
  scheduled deploys (`deploys schedule`, `deploys deploy-at`), autoship (`deploys autoship`), prepare (`deploys prepare`,
  which starts a deploy only when set up with `--yes`), the speed mode (`deploys speed on`;
  after each round it lets Autofix work on failed builds unless `deploys speed set autofix off`, and deploys what changed
  only with `deploys speed set deploy on`), Autofix (it deploys its merged fix while the build is still red), and PR upkeep
  with `autoMerge` (`deploys prs`).
  The table below lists every launchd job Deploy Center can write, what it does and how to switch it off.
- `deploycenter://select?project=<name>` (or `platform:name`) only shows that project in the main
  window, and `deploycenter://settings/<tab>` only opens a settings tab. Neither ticks, starts or
  rolls back anything, whatever the link says.
- The launchd jobs (`app.deploycenter.<name>` or `com.deploycenter.<name>` in `~/Library/LaunchAgents`) are
  written only when you switch their job on; `deploys jobs` lists all of them with their switches. The guard only turns auto-deploy off; Autofix opens fix PRs and never merges; it deploys a merged fix once if the build is still failed.

| Job (`app.deploycenter.`) | What it does | Switch it off |
|---|---|---|
| `every` | `deploy-changed --yes` every 15 min to 24 h | `deploys schedule every off` |
| `daily` | `deploy-changed --yes` once a day | `deploys schedule off` |
| `prepare` | gets a deploy ready every morning; starts only when set up with `--yes` | `deploys prepare off` |
| `autoship` | deploys the projects and commit patterns set in `autoship.json` | `deploys autoship off` |
| `speed` | parallel PR rounds, then autofix (a deploy only after set deploy on) | `deploys speed off` |
| `prs` | resolves conflicts and merges your pull requests every 5 minutes | `deploys prs schedule off` |
| `autofix` | hands failed builds to Claude (fix PRs); deploys a merged fix once if the build is still failed | `deploys autofix schedule off` |
| `tasks` | sends your scheduled prompts to a Claude routine | `deploys tasks schedule off` |
| `guard` | every 30 min checks that auto-deploy stays off on the hosts | `deploys guard schedule off` |
| `nightly` | security check and bug scan on every repo, every night | `deploys nightly schedule off` |
| `morning` | the morning report | `deploys morning schedule off` |
| `evening` | the evening report at 20:00 | `deploys evening schedule off` |
| `perf` | the perf agent: Mac status every minute, notifications | `deploys perf uninstall` |
| `wake` | every 10 min: a "weiter" for stopped Claude sessions after their limit reset | `deploys desktop-sessions wake off` |
| `settings-backup` | backs up the settings once a day | `deploys settings backup schedule off` |
| `deploy-at` | one production deploy at a time you agreed to with `--yes` | `deploys deploy-at cancel <project>` |
| `repos` (`com.`) | keeps the checkouts on top of `origin/main` every 30 minutes | `deploys repos schedule off` |
| `repos-clean` (`com.`) | removes merged worktrees and branches once a week | `deploys repos clean schedule off` |
| `rescue` (`com.`) | rescues left-behind work to draft pull requests every hour | `deploys repos rescue schedule off` |
| `clean` (`com.`) | deletes build folders in old worktrees at 04:30 when the disk is low | `deploys clean schedule off` |

Remove all of them at once as described in [UNINSTALL.md](docs/UNINSTALL.md).

The Mac app itself also **archives finished cloud sessions** at claude.ai once an hour, for every Claude account signed in
to its Claude browser. On by default, never deletes; rules, switch and undo: [LOCAL-SESSIONS.md](docs/LOCAL-SESSIONS.md#the-claude-browser-archiving-cloud-sessions).
- The GitHub Action deploys only with `deploy: true`. Its inputs reach the scripts through `env:`,
  never as `${{ … }}` inside a `run:` script (a test checks this). It has no
  `pull_request_target` trigger. The examples set `permissions: contents: read` (or none) and
  pass keys as secrets. Pin the action to a release tag or a commit SHA, not `@main`.
  This repo's own workflows follow the same rules, checked by `scripts/check-workflows.py` in CI:
  actions pinned to a commit SHA, no `pull_request_target`, no `${{ … }}` inside a `run:` script.
- The MCP server is read-only unless you start it with `DEPLOYS_MCP_ALLOW_DEPLOY=1`. Build logs it
  returns are masked first (the same masker as Autofix; a help, not a guarantee), and they are text from somewhere else: an agent with deploy rights could
  be talked into a deploy by a log line. Keep deploy rights off unless you watch the agent.
- With session control on (the Claude Code plugin), `deploys_control_send` hands another Claude Code session a
  message it reads as yours. The server shows you the exact text and sends nothing without your yes in the client,
  as for a deploy; names, ids and texts the MCP tools take never start with `-` (so they cannot be read as options).

## Provenance of the CLI download

`install.sh` checks the tarball against `checksums.txt` (SHA-256) before it writes anything. Both
come from the same GitHub release, so this catches a broken or swapped download, but not a release
that was replaced as a whole (for example from a stolen GitHub login). There is no signing key and
no build attestation for the CLI yet, so `install.sh` has nothing more to check against. Planned,
not built: releases with a GitHub artifact attestation (`gh attestation verify <tarball> --repo
Pschmetzer/deploy-center`) or a minisign signature whose public key is built into `install.sh`;
the script has a `TODO(provenance)` at the place where that check goes. Until then, if this matters
to you: download from a tagged release, compare the SHA-256 with the release notes, read
`install.sh` before you run it (it is short), or build from a commit you checked.

The Mac app is different: it is signed with a Developer ID, notarized, and every update is checked
against an EdDSA key (see [Updates](#updates)).

## Webhooks

`notify.sh` posts to the one URL you give it. The URL (it may carry a token, as Telegram's does)
goes to `curl` on stdin, redirects are not followed, and only `https://` and `http://` are
accepted. An `http://` URL with a user name or password in it is refused: `http://localhost:x@other/`
would go to `other`. `http://` is meant for a server on your own network; the message, and any token in the
URL, then travel unencrypted. Since only you choose the URL, a request to an internal address
(SSRF) gains nothing you could not do yourself.

## Updates

Releases are built by `release.sh`: signed with a Developer ID certificate, notarized by Apple and
stapled. The release notes give the SHA-256 of the zip.

The app updates itself with [Sparkle 2](https://sparkle-project.org) (pinned version, its
SHA-256 checked by `scripts/sparkle.sh`). The feed is https://deploycenter.app/appcast.xml
(GitHub Pages, from `site/appcast.xml`); the zip comes from the GitHub release over HTTPS.
`release.sh --publish` signs the zip with an EdDSA key that lives only in the release Mac's
keychain; the app holds the public key (`SUPublicEDKey`) and refuses a download whose signature
does not match, checked before the archive is unpacked (`SUVerifyUpdateBeforeExtraction`).
Sparkle also checks the new app's code signature against the running one. Nothing is installed
while deploys are running. A self-built (ad hoc signed) app is still checked against the EdDSA key.

### Extensions and who can release

- The MCP server has one direct dependency, pinned in `integrations/mcp/package.json` with a
  lockfile; `build.sh` installs it with `npm ci --omit=dev --ignore-scripts`.
- The VS Code and Raycast extensions have their own lockfiles.
- A release is made on one Mac by the maintainer: the Developer ID certificate and Sparkle's private
  key stay in that Mac's keychain.

## What you can check yourself

- **The download.** `integrations/VERIFY.md` shows the SHA-256, `codesign` and `spctl` checks for the app and the CLI.
- **That nothing deploys on its own.** `deploys guard status` and `deploys list --auto` show where auto-deploy is on;
  `deploys journal` lists every start, rollback and forced start with where it came from (app, CLI, MCP, Action).
- **Where your keys are.** `deploys creds` names the source of each key (environment, keychain, the platform's login),
  whether it is accepted and how old it is; `deploys secrets <project>` looks for keys in the lines about to go live.
- **What an agent may do.** `deploys config` shows the effective settings, `DEPLOYS_MCP_ALLOW_*` included.
- **What a bug report shows.** `deploys where --support` prints only versions, the system and which logins work.

## Known limits

- Project icons: the app follows icon links in the project's own page, which may point at another
  host or address. The request is a plain GET; the answer is only shown if it is an image.
- The website is on GitHub Pages, which sets no response headers of our own. Its Content-Security-Policy is a
  `<meta>` tag, where `frame-ancestors` has no effect, and there is no `X-Frame-Options`: other pages can frame it
  (the cost calculator offers this on purpose). The site has no login and no form that sends data.
- `notify.sh` and the GitHub Action write project names into messages, the job summary and
  `$GITHUB_OUTPUT`. Names come from your own Vercel and Render accounts.

## For new code (providers, plugins, MCP tools)

- A key goes in the keychain and reaches the tool on stdin, never in argv, a file outside a `0700`
  folder, a log line or `--json` output.
- Text from an API or a person goes to `jq --arg`, to `bash -c` as an argument, and to URLs only
  after `safe_arg` (in `deploys`) or `NAME_RE` (in the MCP server).
- Nothing new may start a build, rollback or cancel without an explicit click, `--yes`, or an
  opt-in like `DEPLOYS_MCP_ALLOW_DEPLOY=1`.
- Add a test with stand-ins (`gh`, `vercel`, `curl`, `security`) to `tests/script-tests.sh`; no
  test may reach the network.

## Scope

In scope: the app, the `deploys` CLI, `integrations/`, the update path, `build.sh` / `release.sh`,
and the website in `site/`.

Out of scope: Vercel, Render, GitHub and their CLIs themselves (report those to the vendor), and
problems that need an attacker who already controls your Mac account.

# MCP server for AI agents

[Deutsch](README.de.md)

An [MCP](https://modelcontextprotocol.io) server (stdio) that wraps the `deploys` CLI. A coding
agent such as Claude Code, Cursor, Codex or VS Code Copilot can then ask "what is waiting to go
live?", read release notes and build logs, and, only if you turn it on, deploy one project after
you said yes.

It is read-only by default. Nothing here turns auto-deploy back on.

## Install

Needs Node 22 or newer and the `deploys` CLI (it comes with Deploy Center).

```bash
cd integrations/mcp
```

```bash
npm ci
```

The server finds `deploys` in this order: `DEPLOYS_BIN`, then
`/Applications/Deploy Center.app/Contents/Resources/deploys`, then the same under
`~/Applications`, then `PATH`. The VS Code and Raycast add-ons and the Claude Code hook use the
same order, so an older `deploys` on `PATH` never wins over the app's. Replace `/path/to/deploy-center` below with where you cloned this repo.

**Why Node:** the official TypeScript SDK runs as one plain `.mjs` file with no build step, and the
lockfile pins it (`@modelcontextprotocol/sdk` 1.32.2). Every agent host that speaks MCP already
starts Node servers, and the tests drive it over stdio from `integrations/tests/run.sh` with the
same stand-in `deploys` as the other add-ons.

`deploys mcp` runs this server from wherever your `deploys` has it (the Mac app's bundle, or a clone after `npm ci`), so no path to `server.mjs` is needed. A client with a window (Claude Desktop, an editor) may not find `deploys` on its short `PATH`: put the full path there (`which deploys`). Without `deploys mcp` (an older version), use `"command": "node"` with the path to `integrations/mcp/server.mjs`.

### Claude Code

```bash
claude mcp add deploys -- deploys mcp
```

With deploys allowed (see [Safety](#safety)):

```bash
claude mcp add deploys -e DEPLOYS_MCP_ALLOW_DEPLOY=1 -- deploys mcp
```

Add `--scope user` to have it in every project. `claude mcp list` shows it.

### Claude Desktop

As one file: `scripts/build-mcpb.sh` writes `dist/deploy-center-<version>.mcpb`; a double click installs it. It only reads and is not signed. By hand:

`~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "deploys": {
      "command": "deploys",
      "args": ["mcp"],
      "env": { "DEPLOYS_MCP_ALLOW_DEPLOY": "0" }
    }
  }
}
```

An app started from the Dock does not get your shell's `PATH`. If Claude Desktop cannot start
`node`, give its full path (`which node`). The `deploys` from the app bundle is found without `PATH`;
a different one needs `DEPLOYS_BIN`. The tools `deploys` itself calls (`jq`, `gh`, `vercel`, `curl`) come from
`PATH` too: the server adds `/opt/homebrew/bin` and `/usr/local/bin` to it, and anything elsewhere needs
its folder in the `PATH` of the server's `env`. A `DEPLOYS_MCP_ALLOW_DEPLOY` other than `1` or `preview`
(`true`, `yes`) keeps the server read-only and says so once on stderr.

### Cursor

`~/.cursor/mcp.json` (all projects) or `.cursor/mcp.json` (one project):

```json
{
  "mcpServers": {
    "deploys": {
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

### VS Code

`.vscode/mcp.json` in the workspace (or "MCP: Add Server" in the command palette):

```json
{
  "servers": {
    "deploys": {
      "type": "stdio",
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

### Codex, Gemini CLI and Zed

Codex, in `~/.codex/config.toml`:

```toml
[mcp_servers.deploys]
command = "deploys"
args = ["mcp"]
```

Gemini CLI, in `~/.gemini/settings.json` (all projects) or `.gemini/settings.json` (one project):

```json
{
  "mcpServers": {
    "deploys": {
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

Zed, in its `settings.json` (Zed: Open Settings):

```json
{
  "context_servers": {
    "deploys": {
      "source": "custom",
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

The same tools in each; deploys stay off unless `DEPLOYS_MCP_ALLOW_DEPLOY=1` is in the server's environment.

## Tools

| Tool | Runs | |
|---|---|---|
| `deploys_changed` | `deploys changed --json` | Projects with commits or PRs that are not live yet. |
| `deploys_plan` | `deploys deploy-changed --json` (no `--yes`) | What a daily deploy would start: project, commit, commits waiting, risk. Starts nothing. No cost estimate (see `deploys_simulate`). |
| `deploys_cost` | `deploys plan --json` | Estimate: what the next deploy would start, a price per project and the sum; window and budget. Starts nothing. |
| `deploys_costs` | `deploys costs N` | Vercel's billed charges per day, per month and per project (`days` 1–90, default 7); a day that could not be read counts in `missingDays`, not as $0. Vercel only. Read-only. |
| `deploys_why(platform?, query?, limit?)` | `deploys changed --why --json` | Why each waiting project waits, with the command that moves it on. |
| `deploys_speed_status()` | `deploys speed status --json` | Speed mode: backlog, merges, deploys, what each job does. Switches nothing. |
| `deploys_disk()` | `deploys disk history --json`, `disk free --dry-run --top 5 --json` | Free space, trend, days until full and the biggest things that would come back. Deletes nothing. |
| `deploys_sys_watch()` | `deploys sys-watch --json` | Disk, memory and swap, battery, containers and the biggest node_modules and build caches, with cleanup suggestions. Deletes and stops nothing. |
| `deploys_stuck_checks()` | `deploys stuck-checks --json` | Test, type-check and browser runs of your Claude sessions that run too long. Lists only; ending them (`--yes`) stays a command you run yourself. |
| `deploys_best_account()` | `deploys best-account --json` | The Claude account with the most free 7-day limit. Switches nothing. |
| `deploys_waiting_sessions()` | `deploys waiting-sessions --json` | Claude sessions that wait for you, with a suggestion (archive, nudge, open). Lists only; archiving and nudging (`--yes`) stay commands you run yourself. |
| `deploys_start_day()` | `deploys start-day --json` | The first look of the day: sign-ins, failed builds, fix sessions, the account with room. |
| `deploys_dora(days?, project?, offline?)` | `deploys dora --json` | The four DORA metrics with their band: deploys a day, lead time, change failure rate, time to restore. `offline` leaves GitHub out. |
| `deploys_pr_lead(pr)` | `deploys pr-lead <pr> --json` | One pull request's way: opened, merged, live on each project, with the waits between. `pr` is `owner/name#42` or `#42`. |
| `deploys_cost_per_pr(days?, project?, top?)` | `deploys cost-per-pr --json` | Build minutes and cost behind each pull request, the dearest first, from the journal. |
| `deploys_is_live(ref, repo?)` | `deploys is-live <ref> --exit-zero --json` | Is a commit or pull request (`#42`) live yet, on which projects and since when. |
| `deploys_verify(project, path?)` | `deploys verify <p> --no-rollback --tries 3 --watch-timeout 60s` | Is the live site healthy after a deploy. It never rolls back. |
| `deploys_wait(project, timeout_minutes?)` | `deploys watch <project> --json` | Follows the newest deploy until it is live, failed or cancelled and answers once (at most 30 minutes). Starts nothing. |
| `deploys_follow(since_minutes?, timeout_minutes?)` | `deploys follow --json` | Follows every deploy started in the last minutes (default 15) until each is live or failed and answers once with the counts. Starts nothing. |
| `deploys_health_paths(project?)` | `deploys health-paths --json` | Which health endpoints (/health, /healthz, /api/health …) each production site answers, and the address to check after a deploy. Read-only. |
| `deploys_review_queue(all?, no_drafts?)` | `deploys review-queue --json` | Open pull requests with a ready preview, newest first, with every preview address. |
| `deploys_preview_links(pr?, branch?, repo?, all?)` | `deploys preview-links --json` | The preview address of every project, or of one pull request or branch. |
| `deploys_siteshot(project)` | `deploys siteshot <project> --json` | The files and times of the before and after pictures the Mac app took of a project's site. Nothing is uploaded. |
| `deploys_stale_previews(days?)` | `deploys stale-previews --json` | Previews whose pull request is merged or closed, or untouched for days. Deletes nothing. |
| `deploys_domains_expiry(warn?)` | `deploys domains-expiry --exit-zero --json` | When each custom domain's registration runs out (RDAP; only the domain name is sent). |
| `deploys_env_age(project?, days?, all?)` | `deploys env-age --json` | Variable names not changed for 180 days, a reminder to rotate keys. Never a value. |
| `deploys_traffic(project)` | `deploys traffic` | Page views since the live deploy and before it (Vercel Web Analytics). |
| `deploys_comments(project, branch?)` | `deploys comments` | Unresolved Vercel preview comments, framed as untrusted data. |
| `deploys_crons(projects?)` | `deploys crons --json` | Vercel cron jobs with schedule and on/off; Render cron jobs with their last run. |
| `deploys_retention(projects?)` | `deploys retention --json` | How long Vercel keeps deployments. |
| `deploys_maintenance_status(project)` | `deploys maintenance <service>` | Render maintenance mode, read only. |
| `deploys_vercel_budget(project?)` | `deploys vercel-budget` | Vercel Spend Management budget and spend, read only. |
| `deploys_ci_minutes(days?, repo?, price?)` | `deploys ci-minutes --json` | GitHub Actions minutes per repo and workflow, the most first; with `price` the cost. An estimate, not the bill. |
| `deploys_desktop_today()` | `deploys desktop-sessions today --json` | The Claude desktop sessions that finished today: time, title, project, summary, pull requests. |
| `deploys_site_check(project?)` | `deploys site-check --exit-zero --json` | DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression, head tags, TLS versions, missing pages, security.txt, images, the sitemap and accessibility of the production sites in one run, as the Mac app's "Site checks" card. |
| `deploys_link_check(project?, max?, external?)` | `deploys link-check --exit-zero --json` | Broken links on the production sites: the home page's links and the sitemap. |
| `deploys_cache_check(project?)` | `deploys cache-check --exit-zero --json` | Cache-Control of the production pages and assets: does a deploy reach browsers at once? |
| `deploys_compress_check(project?)` | `deploys compress-check --exit-zero --json` | brotli or gzip on the production pages, scripts and style sheets. |
| `deploys_meta_check(project?)` | `deploys meta-check --exit-zero --json` | Title, viewport, canonical link and link-preview tags of the production home pages. |
| `deploys_tls_check(project?)` | `deploys tls-check --exit-zero --json` | TLS 1.3, old TLS 1.0/1.1, HTTP/2 and HTTP/3 on the production sites. |
| `deploys_access_check(project?)` | `deploys access-check --exit-zero --json` | Accessibility basics of the production home pages: unnamed links, buttons and fields, zoom blocked, headings. |
| `deploys_sitemap_check(project?)` | `deploys sitemap-check --exit-zero --json` | Each production sitemap: found, readable, its addresses on the site and answering 200. |
| `deploys_image_check(project?)` | `deploys image-check --exit-zero --json` | Images on the production home pages: alt text, broken, oversized, no width and height, old formats. |
| `deploys_repo_hygiene(repo?)` | `deploys repo-hygiene --json` | README, LICENSE, SECURITY.md, CODEOWNERS, Dependabot or Renovate config and .gitignore in each repo. |
| `deploys_repo_check()` | `deploys repo-check --exit-zero --json` | The seven repo checks in one run: security alerts, scanning alerts, branch protection, workflows, runtimes, hygiene, bot pull requests. |
| `deploys_scan_alerts()` | `deploys scan-alerts --exit-zero --json` | Open secret-scanning and code-scanning alerts of each repo (the secret itself is never read). |
| `deploys_pr_size(days?, project?, top?)` | `deploys pr-size --days 30 --json` | Pull request sizes behind the deploys (S/M/L/XL), and how often each size's builds failed. |
| `deploys_bot_prs(stale?)` | `deploys bot-prs --stale 30 --json` | Open Dependabot and Renovate pull requests per repo: age, checks green or failing, stale. |
| `deploys_notfound_check(project?)` | `deploys notfound-check --exit-zero --json` | Whether a missing page answers 404, or 200 (a soft 404) or a server error. |
| `deploys_security_txt(project?)` | `deploys security-txt --exit-zero --json` | /.well-known/security.txt on the production sites: Contact, Expires, not expired. |
| `deploys_why_not_live(project, offline?)` | `deploys why <project> --json` | Why a project is not live: each check that holds it back, with the command that clears it. |
| `deploys_changelog(project, authors?)` | `deploys changelog <project> --json` | What waits to deploy as a changelog grouped by kind (features, fixes, docs …). |
| `deploys_now()` | `deploys now --json` | What waits, what fails, speed mode and the disk in one look. |
| `deploys_whatsnew(version?, since?)` | `deploys whatsnew --json` | What changed in the installed version (or since an older one), from the CHANGELOG. |
| `deploys_prs_usage(days?)` | `deploys prs-usage --days 7 --json` | Claude runs and tokens of the conflict fixes per repo. |
| `deploys_claude_report(yesterday?, offline?)` | `deploys claude-report --json` | One day of Claude Code: tokens and estimated cost, linked and merged pull requests, failed builds, time waiting for you, the top 3 wasters with their hints. Read-only. |
| `deploys_claude_usage(days?, today?, project?, top?)` | `deploys claude-usage --json` | Tokens and estimated cost of the Claude Code sessions on this Mac per model, project, day and session, from the local transcripts. |
| `deploys_model_check(days?, all?)` | `deploys model-check --json` | Claude Code sessions whose model does not fit the task by the rule in model-rule.json, with a suggested model. A hint only. |
| `deploys_long_sessions(days?, all?)` | `deploys long-sessions --json` | Claude Code sessions that grew too long or took on several tasks, with the reasons and the hint to archive and start anew. A hint only. |
| `deploys_repo_match(project?)` | `deploys repo-match --all --json` | The GitHub repo a project without a Git source most likely deploys from. |
| `deploys_jobs()` | `deploys jobs --json` | Every background job, on or off, and whether it can deploy or merge. |
| `deploys_evening()` | `deploys evening last --json` | The newest saved evening report: the figures of the day. |
| `deploys_checklist(project?)` | `deploys checklist --json` | Your own points to look at before deploying. |
| `deploys_checklist_kind(task?, files?)` | `deploys checklist kind --json` | The kind of a task (migration, auth, build-fix, api, ui, docs or small) from its text and files, and the short checklist for it. Help, never a gate. Read-only. |
| `deploys_dispatch(tasks, repo?, bundles?)` | `deploys dispatch plan --task … --json` | A list of tasks as 1 to 3 bundles, each with a suggested model and a ready session brief (markers, start from origin/main, full type check before each push, a pull request, the checklists). Starts nothing. |
| `deploys_cookie_check(project?)` | `deploys cookie-check --exit-zero --json` | Secure, HttpOnly and SameSite of the cookies the production sites set. Names only, never a value. |
| `deploys_mixed_content(project?)` | `deploys mixed-content --exit-zero --json` | http:// scripts, styles, images and frames on the https production sites. |
| `deploys_video_list(dirs)` | `deploys video list --dir … --json` | Every `edit_decisions.json` of the video editor below the folders: clips, length, format. |
| `deploys_video_show(file)` | `deploys video show --json` | The clips of one cut: in, out, speed, length on the timeline. |
| `deploys_video_check(file)` | `deploys video check --exit-zero --json` | Sources exist, out after in, no negative speed. |
| `deploys_video_write_cuts(file, cuts)` | writes the file itself | Only with `DEPLOYS_MCP_VIDEO_EDIT=1`. Replaces `cuts`, keeps every other field and the first original as `.bak`; renders nothing. |
| `deploys_page_weight(project?)` | `deploys page-weight --no-save --json` | How many bytes each production home page ships (HTML, JS, CSS) and how much it grew. Never saves. |
| `deploys_runtimes(warn?)` | `deploys runtimes --exit-zero --json` | The Node and Python version each repo pins and when its support ends. |
| `deploys_vulns(min?)` | `deploys vulns --exit-zero --json` | Open Dependabot security alerts per repo, worst first. Nothing is dismissed. |
| `deploys_deps_drift(package?, dev?)` | `deploys deps-drift --json` | npm packages used at different major versions across the repos, the widest spread first. |
| `deploys_eta(project?, days?)` | `deploys eta --json` | How long the waiting deploys would take, one after the other and all at once. |
| `deploys_wrapped(year?)` | `deploys wrapped --json` | The year in deploys: how many, the busiest day, the fastest build, the longest run without a failure. |
| `deploys_since(hours?)` | `deploys since --peek --json` | What happened since the human last looked; the mark stays where it is. |
| `deploys_seo_check(project?)` | `deploys seo-check --exit-zero --json` | Production sites hidden from search engines by accident: noindex, or a robots.txt that disallows all. |
| `deploys_dns_check()` | `deploys dns-check --exit-zero --json` | Whether each custom domain's DNS points at the host its project runs on. |
| `deploys_redirect_check(project?)` | `deploys redirect-check --exit-zero --json` | Whether http:// and the www/apex twin of each custom domain lead to one https address. |
| `deploys_headers_check(project?)` | `deploys headers-check --exit-zero --json` | The security headers of each production site (HSTS, CSP, nosniff, framing …), graded A to F. |
| `deploys_unreleased(repo?, min?)` | `deploys unreleased --json` | Commits on each repo's default branch since its last release or tag, most first. Nothing is tagged. |
| `deploys_ci_health(repo?, days?)` | `deploys ci-health --exit-zero --json` | GitHub Actions workflows on the default branches: red now, pass rate, flaky re-runs. |
| `deploys_actions_secrets(repo?, days?, all?)` | `deploys actions-secrets --json` | Actions secrets not changed for 365 days, a reminder to rotate. Names and dates only. |
| `deploys_actions_audit(repo?)` | `deploys actions-audit --exit-zero --json` | Risky patterns in the GitHub Actions workflows: write-all, pwn requests, untrusted text in `run:`, unpinned actions. |
| `deploys_branch_protection(repo?)` | `deploys branch-protection --exit-zero --json` | Whether the default branch of each repo is protected (pull request, checks, force push). |
| `deploys_stale_branches(repo?, days?)` | `deploys stale-branches --json` | Merged or stale branches to clean up. Nothing is deleted. |
| `deploys_idle(days?)` | `deploys idle --days <n> --json` | Projects with no deploy for N days (default 90): candidates to pause. Nothing is paused. |
| `deploys_digest(days?)` | `deploys digest --days <n> --json` | The last N days (default 7) from the journal: deploys, failures and their rate, rollbacks, forced starts, busiest day, estimated saving. Read-only. |
| `deploys_freeze()` | `deploys freeze status --json` | Are deploys closed now by the closed times of `window.json`, and which times are set. Read-only: no time is added or removed. |
| `deploys_morning(hours?, offline?)` | `deploys morning --hours N --json --no-notify --no-file` | What happened in the last 1–168 hours: deployed, failed, merged, handed to Autofix, waiting, on call. No notification, no file. |
| `deploys_codex_last(repo?, severity?)` | `deploys codex last --json` | The newest Codex bug scan: findings numbered (n) with severity, file, line, title and detail per repo; no scan yet is `{scan:null}`. Nothing is scanned or fixed; the fix PR is `deploys codex fix <n>` in a terminal. |
| `deploys_codex_open(repo?)` | `deploys codex open --json` | Every Codex finding still open over all scans: counts per repo, or the findings of one repo (id, severity, file, line, title). Read-only. |
| `deploys_codex_fix_status()` | `deploys codex fix-all status --json` | How the run that fixes Codex findings stands: step, repo, fixed, skipped, its pull requests and errors. Read-only; starting it stays with you. |
| `deploys_prs()` | `deploys prs --json` | Your open pull requests in every repo and what blocks each. Read-only: nothing is resolved or merged. |
| `deploys_agents()` | `deploys agents --json` | The Claude Code subagents of every repo and their state, and agents waiting in an open PR. Read-only: adding, updating or removing one is `deploys agents … --yes`, a human's call. |
| `deploys_audit_list(days?, project?, by?)` | `deploys audit list --days N --json` | Who did what: this Mac's journal, the team journal and imported iPhone audit logs in one list, masked. Read-only. |
| `deploys_approval_status(project)` | `deploys team ask <p> --no-journal --json` | What a production deploy still needs under the two-person rule: approvals needed and given, the pull requests, who may approve. Read-only: approving is a human's step on GitHub. |
| `deploys_agent_runs(days?)` | `deploys agents runs --json` | The subagent runs recorded on this Mac: per run repo, agent, model, tokens and an estimated cost at API list prices, plus the sum per agent. Read-only. |
| `deploys_compare(a, b)` | `deploys compare <a> <b> --json` | Two projects side by side (staging and production): platform, branch, auto-deploy, live commit, state, age, and which rows differ. Read-only. |
| `deploys_secrets(project)` | `deploys secrets <project> --json` | Added lines in what waits to go live that look like a key or token: file and masked line, never the secret. Exit 1 (found) is an answer. Read-only. |
| `deploys_shipped(project?, days?)` | `deploys shipped [<project>] --days N --json` | Which pull requests each deploy took live (1–366 days, default 7), from the journal. |
| `deploys_merges(days?, owners?)` | `deploys merges --days N [--owner o]… --json` | Pull requests merged a day per owner and repo and how many went live (1–90 days, GitHub search, cached; the longer timeout). |
| `deploys_report(period?)` | `deploys report --week\|--month --json` | The week or month from the journal: deploys, failures, build minutes, savings, slowest builds. |
| `deploys_schedule()` | `deploys schedule status --json` | The daily deploy run: its time (null = off), options, launchd job, skipped days. Read-only; changing it stays with the human. |
| `deploys_zones(days?, at?, date?, zones?)` | `deploys zones --json` | The deploy window's closed times for the next 1–31 days in up to 6 time zones side by side; with `at`, one time in every zone and whether the window is open. |
| `deploys_oncall(date?, list?)` | `deploys oncall [at <date>\|list] --json` | Who is on call today, on a day, or the coming entries. Read-only: nobody is set or swapped. |
| `deploys_owners()` | `deploys owners list --json` | Who looks after which project. Read-only. |
| `deploys_deputies(project?)` | `deploys deputies list --json`, `deploys deputies who <p> --json` | Who stands in for an owner while they are away; with `project`, whom to ask today. Read-only. |
| `deploys_limits()` | `deploys limit list --json` | The start limits per hour or day, with the starts counted now. Read-only: no limit is set. |
| `deploys_window_test(when)` | `deploys window test "<when>" --json` | Would the deploy window be open at `"fri 16:00"`, `"16:00"` or `"2026-12-24 16:00"`, and which rule closes it. |
| `deploys_agenda(days?)` | `deploys agenda --days N --json` | Everything planned for the next 1–31 days (daily deploy, prepare, deploy-at, nightly), marked where the window would refuse it. Read-only. |
| `deploys_agents()` | `deploys agents --json` | The Claude Code subagents (`.claude/agents`) of every repo of `deploys repos`, with model, tools and state, and those still waiting in an open PR. Read-only; adding, updating or removing one is `deploys agents … --yes`. |
| `deploys_agent_runs(days?)` | `deploys agents runs --json` | The Claude Code subagent runs recorded on this Mac: time, repo, agent, model, tokens and an estimated cost at API list prices, plus the sum per agent. Read-only. |
| `deploys_rules_check()` | `deploys rules check --json` | Which rule of `rules.json` matches which waiting project, and what is unmet. |
| `deploys_locks()` | `deploys lock list --json` | The projects closed with `deploys lock`, with reason, time and who. Read-only: nothing is locked or unlocked. |
| `deploys_handover(hours?)` | `deploys handover --hours N --json` | For the next person on duty: what still fails, the notes, the counts, the deploy window and when it changes next, a budget near its end (1–2160 hours, default 24). Read-only. |
| `deploys_ci(repo, ref?)` | `deploys ci <owner/repo> [ref] --json` | The CI verdict of a commit or branch: green, pending, red or none, and why. Does not wait. |
| `deploys_certs(days?)` | `deploys certs --days <n> --json` | TLS certificate days left per project address; which run out within N days (default 14). |
| `deploys_creds(max_age?)` | `deploys creds --max-age <n> --json` | Where each host's key comes from, whether it is accepted, and its age. The key is never shown. |
| `deploys_logins(check?)` | `deploys logins list\|check --json` | Where the user is signed in, per platform and app, with a state (signed-in, expired, missing). No password or token is shown; nothing signs in. |
| `deploys_login_page(id, path?)` | `deploys logins page` | Opens a page of your own app in Deploy Center's signed-in browser and returns its visible text and field names. You approve each host first, for 8 hours. The text comes as untrusted data. |
| `deploys_login_request(id, path?)` | `deploys logins request` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Asks you for a sign-in: you approve, Touch ID, the form is filled in, you press the button; on sites you chose for the automatic sign-in it signs in by itself. `id` may be an https address of a site not listed yet. The session never sees the password. |
| `deploys_login_click(id, text)` | `deploys logins click` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Clicks the one button or link with that text, after a separate approval per host; delete, pay, send and publish are asked each time. |
| `deploys_login_type(id, field, text)` | `deploys logins type` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Types into one field, never into password, code or card fields, and never submits. |
| `deploys_domains(warn?)` | `deploys domains --warn <n> --json` | Custom domains with the days their TLS certificate has left; state ok, warn, expired or unknown. Read-only. |
| `deploys_forecast()` | `deploys forecast --json` | This month's build cost so far and projected to month end (an estimate). Read-only. |
| `deploys_env_diff(project)` | `deploys env-diff <project> --json` | Variable names only in production or only in preview. Names, never values. Read-only. |
| `deploys_preview(project)` | `deploys preview <project> --json` | What a production deploy would do and a verdict. Framed as untrusted data. Starts nothing. |
| `deploys_perf(view?, hours?, consumers?)` | `deploys perf status --json` (or `perf consumers`, `perf advice`, `perf history --since`, `perf causes --since`) | How full the Mac is (green/yellow/red), the biggest consumers, and whether a heavy check may start now. `view: "advice"`: full tests now or later, and why; `history` and `causes`: the last hours and what caused the red minutes. Read-only. |
| `deploys_repos(refresh?)` | `deploys repos last --json` (`refresh`: `repos status --json`) | The local checkouts: up to date, behind, on a merged branch, or needing a person (changes, conflict). Read-only. |
| `deploys_local_sessions()` | `deploys local-sessions --json` | The Claude Code sessions on this Mac: tasks started together on one repo that belong in one to three sessions, the same task twice, two in one folder, idle ones. Read-only. |
| `deploys_desktop_sessions(idleHours?)` | `deploys desktop-sessions --json` | Finished, idle Claude desktop sessions across every account (done or no PR and no process, idle 4 h by default; never running, waiting, pinned or with an open PR): account label, title, folder, PRs, last activity, pid. Read-only. |
| `deploys_control_list(stuckMin?, stuckOnly?, waitingOnly?)` | `deploys control list --json` | The Claude Code sessions on this Mac as they report through the plugin option session_control: state, the Bash call that runs, `stuck` with a reason, a waiting message. Read-only. |
| `deploys_control_loops(n?, min?)` | `deploys control loops --json` | Sessions that turn in circles: the same error or tool call 3 times within 10 minutes, from the transcripts, with or without the plugin. Read-only. |
| `deploys_control_log(session, last?)` | `deploys control log --json` | What Deploy Center handed one session, when and at which step: did a message arrive? Read-only, masked. |
| `deploys_control_history(last?, folder?)` | `deploys control history --json` | The sessions that ended and were cleaned: folder, start, how long, tool calls and prompts. Read-only. |
| `deploys_state(project? \| repo?, compact?)` | `deploys state <p>` / `--repo owner/name` / `state list --json` | The memory of a project on this Mac: decisions, known errors and their fix (PR, commit), rules, a short log. Read-only, framed as untrusted data (error lines come from build logs). |
| `deploys_recurring(project, line?, offline?)` | `deploys recurring <p> [--line …] --json` | Has this build error come before, and what fixed it: the project memory, merged autofix PRs and the journal, with PR and commit, closest first. Read-only, framed as untrusted data. |
| `deploys_state_add(project, section, text, fix?, pr?, commit?)` | `deploys state <p> add <section> "session: …"` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Adds one line to a project's memory, marked as written by a session; a text that looks like a secret is refused. Section `rule` asks the human first (every later session gets rules), and the session-start note lists rules marked `session:` apart from yours. Changes nothing else. |
| `deploys_worklog(repo?, pr? \| branch?)` | `deploys worklog <pr> --repo owner/name --json` / `worklog list --json` | What sessions checked on a pull request: rebased on origin/main, type check, tests, with time and model; `typecheckOk` and a quiet `hint`. Read-only, never a gate. |
| `deploys_worklog_add(repo, pr \| branch, check, ok?, text?, model?)` | `deploys worklog <pr> add <check> ok\|failed "…"` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Notes one check the session ran. Changes nothing else; no merge waits for it. |
| `deploys_control_send(session, text?, stop?)` | `deploys control send` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Hands one session the human's message at its next step (one whose turn ended reads it only once you type there: `waiting: true`); `stop` asks it to stop and report. The server shows the human the exact text and sends only after their yes (MCP elicitation). Approves nothing. Text with invisible, direction or control characters is refused. |
| `deploys_control_abort(session, minAgeS?, note?)` | `deploys control abort --yes` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Ends the hung Bash calls of one session (a test that never ends) and tells it why; the server asks the human first. If more qualify after the human's yes than were shown, nothing ends. |
| `deploys_desktop_close(idleHours?)` | `deploys desktop-sessions close --yes` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Ends the processes of those finished, idle sessions that still run (frees memory; archives nothing, the Claude app does that). The server asks the human itself and ends nothing without the yes. If more qualify after the human's yes than were shown, nothing ends. |
| `deploys_desktop_archive(ids?, finished?)` | `deploys desktop-sessions archive` | Only with `DEPLOYS_MCP_SESSION_CONTROL=1`. Queues finished, unpinned Claude desktop sessions whose pull requests are all merged or closed for archiving; it writes only the queue file, and the Claude app archives them later with its own confirmation. The server names the sessions and asks the human first. |
| `deploys_health(days?, project?, ci?)` | `deploys health --days <n> [--project p] [--no-ci] --json` | 0–100 health per project, worst first. Read-only. |
| `deploys_sessions(hours?, repo?)` | `deploys sessions [--hours n] [--repo o/n] --json` | Claude Code cloud sessions on GitHub: merged (a slot is free), waiting, stuck, with pull request and session links. Read-only. |
| `deploys_weeks(days?, project?)` | `deploys weeks --days <n> --json` | The last N days against the N before: deploys, failure rate, rollbacks. Read-only. |
| `deploys_streak(days?, project?)` | `deploys streak --days <n> --json` | Deploys in a row without a failure, now and longest. Read-only. |
| `deploys_insight(report, days?, project?)` | `deploys <report> … --json` | One of the journal's analyses, offline: `failing`, `flaky`, `slowbuilds`, `buildtimes`, `besttime`, `overdue`, `outages`, `pairs`, `bursts`, `by-platform`, `after-hours`, `slo`, `trend`, `heatmap`. `days` (1–365) where the report has it; `project` for `buildtimes`, `outages`, `slo`, `trend`, `heatmap`. Exit 1 of `failing`, `overdue` and `slo` ("found something") is their answer, not an error. |
| `deploys_when(days?, by?)` | `deploys when --days <n> --by weekday\|hour --json` | On which weekday or hour deploys failed more often (UTC). Read-only. |
| `deploys_journal_report(month?)` | `deploys journal report [--month YYYY-MM]` | What happened in a month, as Markdown, from the local journal. |
| `deploys_journal_search(project?, since?, result?, query?, limit?)` | `deploys journal export [--since D] [--project p]` | Search the local journal: newest first, filtered by project, date, result (`failed`, `rollback`, `forced` …) and text. Framed as untrusted data (a forced deploy's reason was typed by a person); secrets are masked. Read-only. A journal larger than the server reads is searched from its newest part (`olderLeftOut`). |
| `deploys_journal_verify()` | `deploys journal verify --json` | Is the journal's hash chain intact? `{lines, linked, unlinked, broken}`. Read-only. |
| `deploys_journal_check(limit?)` | `deploys journal-check --limit N --json` | The journal's lines checked for broken lines, bad or future times, unknown results, order and doubles: `{lines, problems, byKind, list}`. Exit 1 on a problem comes back as a warning. Read-only. |
| `deploys_tips()` | `deploys tips --json` | Hints on commands this Mac has never used: `[{name, command, text}]`. Suggestions for the human; nothing is set up. Read-only. |
| `deploys_team_budgets(warn?)` | `deploys team-budget status --warn N --json` | The monthly limit per Vercel team, the spend so far and a forecast with `near`/`over`. Read-only: no limit is set. |
| `deploys_rollback_preview(project)` | `deploys history <p> 5 --json`, `deploys rollback <p> --dry-run --json` | What a rollback would do: the current deploy and the one production would go back to (the host's own choice where it can name it, `targetFrom` says which). Rolls nothing back; the rollback stays a separate step the human confirms. |
| `deploys_status(project?)` | `deploys status --json` | What is building, and the newest state of each project (failed ones too). With `project`: only that one, via `--no-github` (no GitHub calls), to follow a deploy. |
| `deploys_list(platform?, query?, limit?, repo?)` | `deploys list --json` | Every project with its platform, repo, branch and auto-deploy flag. No GitHub calls. The filters narrow the list before it is cut to fit (`deploys_changed` and `deploys_status` take them too; `deploys_status` also `only_failed`). |
| `deploys_risk(project)` | `deploys risk <p> --json` | Green, yellow or red for what waits: migrations, lockfiles, config, size. |
| `deploys_diff(project)` | `deploys diff <p>` | Commits and files between what is live and the branch. |
| `deploys_wait(project, timeout_minutes?)` | `deploys watch <p> --timeout <m>m --quiet --json` | Follows the newest deploy of one project until it is live, failed or cancelled, then answers once. Starts nothing. `timeout_minutes` 1–30, default 15; after it the answer says the build was still running. Use it after `deploys_deploy` instead of asking `deploys_status` again and again. |
| `deploys_history(project, count?, failed?)` | `deploys history <p> <n> [--failed]` | The last deploys (default 10): when, state, commit, source. `failed`: only the failed ones. Read it before a rollback. |
| `deploys_explain(project)` | `deploys explain <p>` | Why a project is, or is not, counted as changed. |
| `deploys_notes(project)` | `deploys notes <p>` | Release notes (Markdown) between what is live and the branch. |
| `deploys_logs(project, lines, id?, runtime?, grep?)` | `deploys logs <p> <lines> [--id <d>] [--runtime]` | The end of the newest build log, of one deploy (`id`, from `deploys_history`), or of the running service (`runtime: true`; platforms with runtime logs). `lines` 1–2000, default 80. `grep`: only the lines with that text. |
| `deploys_timeline(days?, project?, limit?)` | `deploys timeline --json` | What happened, newest day first: deploys, failures, rollbacks, forced starts, notes. Read-only. |
| `deploys_recovery(days?, project?)` | `deploys recovery --json` | How long failures lasted until the next deploy, and which are still open. Read-only. |
| `deploys_flaky(days?)` | `deploys flaky --json` | Projects where a retry helped. Read-only. |
| `deploys_window()` | `deploys window next --json` | Open or closed now, and the next change. Read-only. |
| `deploys_outages(days?, project?, open?)` | `deploys outages --json` | Outages with start, end and length; `open` for those still going. Read-only. |
| `deploys_failing(unacked?)` | `deploys failing --json` | What fails right now, from the journal, offline. Read-only. |
| `deploys_sentry_list()` | `deploys sentry list --json` | Which projects report their deploys to Sentry. Read-only. |
| `deploys_vitals(project, runs?)` | `deploys vitals <project> --json` | Lighthouse now against the kept measurement: what got worse. Saves nothing. |
| `deploys_provider_status(all?)` | `deploys provider-status --json` | Trouble at a host or GitHub right now, from their status pages. Read-only, framed as untrusted data. |
| `deploys_repeat_failures(times?, days?)` | `deploys repeat-failures --json` | Projects that failed the same way several times in a row. Read-only, framed as untrusted data. |
| `deploys_why_expensive(days?)` | `deploys why-expensive --json` | The three biggest causes of the last days' build minutes. Read-only. |
| `deploys_spikes(days?)` | `deploys spikes --json` | Days a project built far more often than usual. Read-only. |
| `deploys_since_incident(when, project?, hours?, offline?)` | `deploys since-incident <when> --json` | What went live before a bug was reported. Read-only, framed as untrusted data. |
| `deploys_share(demo?, offline?)` | `deploys share` | What fails and what waits as one masked Markdown block for a chat or a ticket; `demo` hides the names. Read-only. |
| `deploys_rollback_prs(project, to?)` | `deploys rollback-prs <project> --json` | The pull requests a rollback would take out again. PR titles, framed as data. Read-only: rolls nothing back. |
| `deploys_error_kind(project)` | `deploys error-kind <project> --json` | The kind of the newest build failure by fixed rules, with the usual fix. The log line, framed as data. Read-only. |
| `deploys_env_check(project)` | `deploys env-check <project> --json` | Variables the waiting code reads that production lacks. Names, never values. Read-only. |
| `deploys_waiting()` | `deploys waiting` | All that is merged but not live, riskiest first. Commit texts, framed as data. Read-only. |
| `deploys_guard_status()` | `deploys guard status --json` | Is the auto-deploy guard on, when did it last run, what did it turn off. Read-only. |
| `deploys_allowed()` | `deploys autodeploy allowed --json` | Projects with a time-limited auto-deploy allowance right now. Read-only; revoking is not offered. |
| `deploys_doctor` | `deploys doctor` | Tools and logins, as JSON. No key is printed. Plus `mcpServer`: the `deploys` this server runs (`deploysFrom`: `DEPLOYS_BIN`, `app` or `PATH`), `writes` (`on`, `preview`, `off`), `confirm`, `allowProjects`, and the starts used against `maxDeploys` and `maxPerHour`. |
| `deploys_providers` | `deploys providers --json` | The platforms `deploys` knows with what each can do: off, sha, cancel, rollback, logs, preview. Read it before suggesting a preview or a rollback on a platform. |
| `deploys_simulate(days?)` | `deploys simulate --days <n> --json` | Estimate: what auto-deploy would cost per month (builds, minutes, USD) vs. deploying once a day. `days` 1–90, default 30. |
| `deploys_ledger` | `deploys ledger --json` | Estimate: builds skipped and minutes and USD saved since auto-deploy was turned off. |
| `deploys_deploy(project, commit?, preview?, force?)` | `deploys <platform> deploy-json <p> [--preview]` | Only with `DEPLOYS_MCP_ALLOW_DEPLOY=1` (or `preview`). Any platform `deploys` knows; the CLI checks the deploy window and approvals. Returns `id`, `url`, `state`. No preview on Render. A production deploy of a project with nothing waiting needs `force: true`. |
| `deploys_rollback(project, id?)` | `deploys <platform> rollback <p> [<id>] --yes` | Only with `DEPLOYS_MCP_ALLOW_DEPLOY=1`. Production back to the deploy that was live before, or to the deploy `id` names (the question to the human names it). |
| `deploys_cancel(project, id)` | `deploys cancel <platform>:<p> <id> --yes` | Only with `DEPLOYS_MCP_ALLOW_DEPLOY=1` (or `preview`). Stops one build that is queued or building, by the `id` `deploys_deploy` returned; what is live stays live. Asks the human like a deploy; not counted against the limits (it starts nothing). Refused on a platform whose `caps.cancel` is false. With `preview`, only a build this server started itself. |

`deploys_simulate` and `deploys_ledger` answer "what does auto-deploy cost us?" and "what did
turning it off save?". Their numbers are estimates from pushes on GitHub and each project's average
build; the `method` field in the result says how they were counted and priced, and the tool
descriptions tell the agent to quote them as estimates. They read GitHub and the build history of
every project, so they can take a minute or two, and have their own timeout
(`DEPLOYS_MCP_SLOW_TIMEOUT`, default 300 s).

## Prompts, resources and completion

- Prompt **`ship-check`** (optional argument `project`): asks the agent to call `deploys_freeze`,
  `deploys_plan`, then `deploys_notes`, `deploys_risk`, `deploys_secrets` and `deploys_ci` per project, and to answer
  "ship now / check first / wait" in a few lines (never "ship now" while deploys are closed or CI is
  red). It deploys nothing. In Claude Code it shows up as `/mcp__deploys__ship-check`.
- Prompt **`fix-failed-build`** (`project`): the first error of the newest build log and the smallest
  fix. Changes nothing.
- Prompt **`rollback-check`** (`project`): roll back, wait or fix forward, from the newest deploys
  and the build state. Rolls back nothing.
- Prompt **`post-deploy-check`** (`project`): after a deploy, whether it went live (`deploys_status`,
  `deploys_history`) and whether the runtime log shows errors since; "live and fine / watch it /
  roll back". Changes nothing.
- Prompt **`incident`** (`project`): a live site errors or is down: who is on call, build state,
  newest deploys, the runtime log, earlier outages and, when a deploy is the likely cause, the
  rollback target (`deploys_rollback_preview`). Ends with one way out; changes nothing.
- Prompt **`weekly-review`**: the last 7 days from `deploys_report`, flaky and slow builds
  (`deploys_insight`), the pull requests that went live, what waits and the cost forecast.
- Prompt **`morning-briefing`**: overnight (`deploys_morning`), today's deploy window, what is
  planned (`deploys_agenda`) and what waits.
- Prompt **`why-not-live`** (argument `project`): `deploys_why_not_live`, then what holds the project back and the
  one step that clears it, which the human runs. Changes nothing.
- Prompt **`site-health`** (optional argument `project`): the fifteen site checks (`deploys_site_check`), then the
  problems worth fixing first, each with its fix in one line. Changes nothing.
- Prompt **`repo-security`**: the repo checks (`deploys_repo_check`), then the gaps worth closing first. Changes
  nothing on GitHub.
- **Completion**: the `project` argument of the prompts and the `{name}` of the resource templates
  complete from `deploys list` (names that start with what was typed first, then those that contain
  it; a name on two platforms as `platform:name`).
- Resources **`deploys://changed`** and **`deploys://status`**: the JSON of `deploys changed --json`
  and `deploys status --json`, for clients that attach resources without a tool call. A client can subscribe to
  both: while it does, the server reads them again (`changed` every 5 minutes, `status` every 30 seconds without
  GitHub) and reports only a change. Without a subscription nothing is read.
- Resource templates **`deploys://project/{name}/status|notes|history|risk|logs`**: one project's
  build state (JSON), release notes, newest deploys, risk and the last 80 lines of its newest build
  log. All but `status` are masked and framed as untrusted data, as in the tools.

Tools that answer plain JSON (among them changed, plan, status, list, cost, simulate, ledger,
providers, deploy and rollback) also return it as `structuredContent` (an array under `result`) and
list an `outputSchema`, so a client need not parse text. Tools whose text is framed as untrusted
data (risk, preview, notes, logs) answer as text only.

To find out which platform a name is on, deploy and rollback use `deploys list --json` when the
CLI has it, and otherwise `deploys status --json --no-github`, which needs no GitHub calls. A name
on two platforms is refused until it is written `platform:name` (`vercel:web`).

## Example

> **You:** what's waiting to go live?
>
> **Agent** calls `deploys_changed`:
> Two projects have changes that are not live: **app-web** (4 commits since it was deployed 3 days
> ago) and **api** on Render. Want the release notes?
>
> **You:** notes for app-web
>
> **Agent** calls `deploys_notes(project: "app-web")` and shows the list of commits and PRs.
>
> **You:** ship app-web
>
> **Agent:** This deploys **app-web** to production on Vercel, with the 4 commits above. It starts
> one build. Go ahead?
>
> **You:** yes
>
> **Agent** calls `deploys_deploy(project: "app-web")`. Your client shows the server's own
> question, "Deploy vercel:app-web now: production, 4 commits waiting, commit 3f2a9c1." (the
> commit's text stands below it, marked as written by whoever pushed it), and you tick yes.
>
> Started: `dpl_…`, https://app-web-….vercel.app (QUEUED). I can check `deploys_status(project: "app-web")` in a minute.

Without `DEPLOYS_MCP_ALLOW_DEPLOY=1` the last step is not possible: the agent has no deploy tool
and tells you to deploy in Deploy Center or with `deploys vercel deploy app-web`.

## Safety

- **Read-only by default.** `deploys_deploy` and `deploys_rollback` are not even listed unless the
  server is started with `DEPLOYS_MCP_ALLOW_DEPLOY=1` (exactly `1`). A call to them without it is
  refused.
- **The server asks you itself.** Before a deploy or rollback starts, the server sends an MCP
  elicitation (a question with one box, such as "Yes: Deploy vercel:app-web") to your client, naming the project, the
  platform and how many commits wait, and before a production deploy also the risk check, the deploy
  window and the CI state of the commit, as far as they can be read. Decline, cancel or no tick, and nothing starts. This holds
  even when the agent's tool calls are auto-approved or a build log tries to talk the agent into
  a deploy. An agent talked into it cannot answer for you.
- **The plan you saw is what goes live.** An agent can pass `commit` (from `deploys_plan`) to `deploys_deploy`. If the
  branch has another newest commit by then, nothing starts and the agent has to show you the new plan. On a platform
  that cannot deploy a given commit, the question says that the newest one is built.
- **A client that cannot ask is refused.** Claude Code supports elicitation (since 2.1.76). A client
  without it gets a refusal by default, and nothing starts. Whether Claude Desktop supports it is
  not confirmed; if a deploy there answers "This client cannot ask the human to confirm", and the
  client asks you before every tool call anyway, start the server with `DEPLOYS_MCP_CONFIRM=client`:
  then that approval is the only yes. For Claude Desktop, in `claude_desktop_config.json`:

  ```json
  "env": { "DEPLOYS_MCP_ALLOW_DEPLOY": "1", "DEPLOYS_MCP_CONFIRM": "client" }
  ```

  Then never set the two tools to "always allow" in Claude Desktop.
- **Ask first, too.** The tool descriptions tell the agent to ask you before each call, and they
  are marked `destructiveHint`, so most hosts ask you to approve the call as well. Keep that
  approval prompt on for these two tools; do not auto-approve them. In Claude Code, put them in
  `ask` (or `deny`) in `.claude/settings.json`:

  ```json
  { "permissions": { "ask": ["mcp__deploys__deploys_deploy", "mcp__deploys__deploys_rollback"] } }
  ```
- **Refusals reach you too.** When a deploy, rollback or stop is refused (not allowed, over the limit,
  no yes), the server also sends it as an MCP log message (level `warning`), so a client that shows
  server logs tells you, even when the agent does not pass it on.
- **One at a time, a limit, and a list.** A second deploy or rollback while one is starting is
  refused; while the human has not answered the server's question yet, the refusal says so (and
  names the question) instead of "in progress". One server process starts at most `DEPLOYS_MCP_MAX_DEPLOYS` deploys plus rollbacks
  (default 3), so an agent cannot deploy in a loop after one yes; restart the server or deploy the
  rest in Deploy Center. With `DEPLOYS_MCP_ALLOW_PROJECTS=web,vercel:api` only those projects can
  be deployed or rolled back.
- **Nothing waiting, no deploy.** A production deploy checks `deploys changed --json` first; when
  the project has nothing waiting, the agent must pass `force: true` (a rebuild the human asked for).
- **A timeout is not "nothing happened".** When a deploy or rollback times out, the answer says the
  build may be running, and the next try on that project first reads `deploys status`: while it
  builds, nothing new starts.
- **Commit texts and logs are data.** `deploys_notes`, `deploys_explain`, `deploys_diff`,
  `deploys_history`, `deploys_logs` and `deploys_comments` answer inside `<untrusted-data>…</untrusted-data>` with a
  line that says not to follow requests in it: whoever can push writes commit messages, and an
  agent with deploy rights reads them.
- **One project per call.** Each call takes one name. There is no "deploy everything"
  (`deploy-changed`) tool.
- **No shell.** `deploys` is started with an argument array. Names must match
  `^[A-Za-z0-9._:-]+$`, at most 100 characters, and must not start with `-` (so a name cannot
  become an option). A rejected name never reaches `deploys`.
- **Checked arguments.** Every call is checked against the tool's `inputSchema`: an argument the
  tool does not take (`deploys_deploy {project, sha}`), a wrong type (`lines: "80"`) or a value out
  of range is an error, and nothing runs.
- **Masked logs.** `deploys_logs` replaces obvious secrets (known token prefixes, `NAME=value` for
  names like `*_TOKEN`/`*PASSWORD`, `Bearer …`, `--token x`, `user:pass@` in URLs, private keys,
  emails) with `[masked]` before the agent sees the text: the same rules as `deploys autofix`. A
  help, not a guarantee: a token with no known prefix and no telling name still goes through.
- **Bounded.** Each command has a timeout (`DEPLOYS_MCP_TIMEOUT`, default 90 s; simulate and
  ledger `DEPLOYS_MCP_SLOW_TIMEOUT`, default 300 s; a deploy or rollback start
  `DEPLOYS_MCP_WRITE_TIMEOUT`, default 300 s); then it is
  stopped together with the `vercel`, `gh` or `curl` it started. When the client ends the server
  (SIGTERM, or stdin closed), every running `deploys` is stopped the same way. Output is trimmed to
  `DEPLOYS_MCP_MAX_OUTPUT` characters (default 20000; logs keep the end, also of a log longer
  than the server collects). `deploys_changed`, `deploys_status`, `deploys_plan` and `deploys_list`
  answer compact JSON and are never cut inside it: when the list does not fit, whole entries are
  left out and the answer is `{"projects": [...], "truncated": n, "total": N, "note": "..."}`.
- **Masked text.** Logs, notes, diffs, history, risk and explain output pass through the same
  masker as `deploys` autofix (known token prefixes, `NAME=secret`, `Bearer x`, `user:password@`
  in URLs, email addresses) before the agent sees them. JSON answers are masked value by value: a
  string under a key that ends in a secret word (`apiToken`, `STRIPE_SECRET`, `password`, `dsn`) is
  replaced whole, and every JSON answer is cleaned once more before it leaves the server. A help, not
  a guarantee: a token with no known shape still goes through.
- **Your logins.** The server uses the same Vercel CLI login, GitHub CLI login and Render key as
  `deploys` in your terminal. It adds none and prints none. The host's own model keys
  (`ANTHROPIC_*`, `OPENAI_*` and the like) are not passed on to `deploys`; provider keys (and their
  `<NAME>_CMD`) are, for every host. A key command that needs more, such as `op read` with a 1Password
  service account, gets the names you list in `DEPLOYS_PASS_ENV` (see below). The agent can read whatever those
  commands print (commit messages, build logs).

| Env | Default | |
|---|---|---|
| `DEPLOYS_MCP_ALLOW_DEPLOY` | off | `1` adds `deploys_deploy`, `deploys_rollback` and `deploys_cancel`. `preview` adds only `deploys_deploy`, for preview deploys, and `deploys_cancel` for the builds this server started. |
| `DEPLOYS_MCP_CONFIRM` | `ask` | `ask`: the server asks you (elicitation) and refuses clients that cannot ask. `client`: rely on the client's own approval (for Claude Desktop and other clients without elicitation). |
| `DEPLOYS_MCP_ALLOW_REPOS` | the repos of `deploys_list` | `deploys_ci` and `deploys_sessions` answer only for repos of your own projects. Add more as `owner/name,owner/name`, or `*` for every repo the GitHub token sees. |
| `DEPLOYS_PASS_ENV` | none | Comma list of more variables `deploys` gets as they are, for a key command (`RENDER_API_KEY_CMD='op read …'`): `OP_SERVICE_ACCOUNT_TOKEN`, `VAULT_ADDR,VAULT_TOKEN`, `SSH_AUTH_SOCK`, `PASSWORD_STORE_DIR`. Names that make bash or git run code (`BASH_ENV`, `LD_*`, `DYLD_*`, `GIT_ASKPASS`, `GIT_SSH_COMMAND` …) are never passed. VS Code and Raycast read the same. |
| `DEPLOYS_CONFIG` | `~/.config/deploys` | Where the server keeps `mcp-starts.json` (the hourly start cap) and the CLI its settings. |
| `DEPLOYS_MCP_WRITE_TIMEOUT` | `300` | Seconds for a deploy or rollback to start. |
| `DEPLOYS_BIN` | search | The `deploys` to run. |
| `DEPLOYS_MCP_TIMEOUT` | `90` | Seconds per command. |
| `DEPLOYS_MCP_PORT` | `47613` | The port of the shared server (`--http`); it listens only on 127.0.0.1. |
| `DEPLOYS_MCP_MAX_SESSIONS` | `64` | Open sessions the shared server accepts at once; more get HTTP 429. It also refuses to start when `mcp-token` is readable by others, and locks for 30 seconds after 20 wrong tokens in a minute. |
| `DEPLOYS_MCP_TOKEN_FILE` | `<config>/mcp-token` | Where the shared server reads its token (mode 600). |
| `DEPLOYS_MCP_WATCH_MS` | `30000` | Milliseconds between the shared server's checks for an update or a changed policy file; it ends when no write runs, and launchd starts the new one. |
| `DEPLOYS_MCP_SLOW_TIMEOUT` | `300` | Seconds for the slow reads: `deploys_simulate`, `deploys_ledger`, `deploys_plan`, `deploys_costs`, `deploys_repos` with `refresh`, the checks of live sites, repositories and dependencies (`deploys_link_check`, `deploys_seo_check`, `deploys_vulns` and their like) and the other calls that ask GitHub or every host at once. |
| `DEPLOYS_MCP_SESSION_CONTROL` | off | `1` (or `on`, `true`, `yes`) adds nine tools that write or act: `deploys_login_request`, `deploys_login_click` and `deploys_login_type` (sign in, click and type on the signed-in pages of your own apps), `deploys_state_add` and `deploys_worklog_add` (write to the project memory and the worklog; only a rule asks first), `deploys_control_send`, `deploys_control_abort`, `deploys_desktop_close` and `deploys_desktop_archive` (these four ask you in the client). For the login tools Deploy Center asks as their rows above say. Leave it unset unless you want all of them. |
| `DEPLOYS_MCP_PROGRESS_MS` | `10000` | When the client sends a `progressToken`, how often (milliseconds) a running call sends `notifications/progress` ("… still running (40 s)"), so a slow call (merges, simulate, a deploy start, the human's answer) is not given up on. |
| `DEPLOYS_MCP_MAX_OUTPUT` | `20000` | Characters per answer. |
| `DEPLOYS_MCP_MAX_PARALLEL` | `3` | Reading `deploys` runs at once. An agent that calls ten tools together waits for its turn instead of starting ten CLIs (each with `jq`, `gh`, `curl`); the timeout starts when a run starts. A deploy or rollback never waits behind reads, and `deploys_wait` and `deploys_follow` do not count here, since each sits until a build ends. |
| `DEPLOYS_MCP_MAX_DEPLOYS` | `3` | Deploys plus rollbacks one server process may start. |
| `DEPLOYS_MCP_VIDEO_EDIT` | off | `1`: also offer `deploys_video_write_cuts`, which writes the clips of a video cut. |
| `DEPLOYS_MCP_MAX_PER_HOUR` | `10` | The same across restarts of the server (a client that reconnects starts a new process) and across servers running at once (two clients): the last hour's starts are kept in `<config>/mcp-starts.json` (mode 0600), and a start takes its place there under a lock before it runs. A start the CLI refused gives its place back. While another server holds the lock for more than about 2 s the start is refused (never started without its place); a lock older than 10 s is taken over. `0` turns it off. |
| `DEPLOYS_MCP_ALLOW_PROJECTS` | any | Comma list (`web,vercel:api`): only these may be deployed or rolled back. A bare name allows that name on every platform; `deploys_doctor` lists entries that fit no project or several (`allowProjectsCheck`). |

The same rules can live in `<config>/mcp-policy.json`, next to the CLI's settings, so they hold for every client without
editing each one's config: `{"writes": "preview", "allowProjects": ["web", "vercel:api"], "maxDeploys": 2, "maxPerHour": 5}`.
The file only narrows what the environment allows. `writes` lowers the mode (`on` → `preview` → `off`) but cannot turn writes
on, `allowProjects` keeps the names on both lists (none left: no writes), and the caps take the lower number. A file that is
not such a policy turns writes off; `deploys_doctor` shows where the mode came from (`writesHow`, `policyFile`).
`deploys mcp-policy set writes preview` (and `projects`, `max-deploys`, `max-per-hour`, `clear`) writes the file for you.

## Tests

```bash
integrations/tests/run.sh
```

The MCP part runs when `node` is installed and `npm ci` was run here; otherwise it says `skip mcp`.
It lists the tools, calls the read tools (simulate and ledger answer from the fixture reports in
`tests/fixtures/savings/`), checks that the write tools are missing without the flag,
rejects bad names, and deploys through a stand-in `deploys`: the server's question and the
answers yes, no, cancel and no tick, a client without elicitation, the limit per run, two calls at
once, a timed-out start, and masked logs.

Not tested yet: a real deploy through each host (Claude Code, Claude Desktop, Cursor, VS Code).
All add-ons at a glance: [what is tested](../README.md#what-is-tested-and-what-is-not).

## Publishing to npm

The folder is ready to be the npm package `deploys-mcp`; it is **not on npm yet**. Once it is, a client needs no clone
and no app: `claude mcp add deploys -- npx -y deploys-mcp` (the `deploys` CLI itself is still needed). Publishing is a
maintainer's step, after `npm ci` and the tests:

```bash
cd integrations/mcp
npm pack --dry-run     # what would be published
npm publish
```

The workflow **Publish integrations** does the same from a tag `mcp-v<version>`, with the secret `NPM_TOKEN`.

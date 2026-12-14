# Changelog

## Unreleased

- Load brake: a full test run or build (`npm test`, `vitest run`, `next build` ...) starts only when its worker pool fits under the cap next to the checks that already run, or when none runs. Two full runs no longer start side by side before the first has spawned its workers (`deploys perf wait --pool`).
- Releases: `docs/RELEASING.md` describes the setup, the steps and what to do when one fails; `release.sh` keeps Apple's notarization log (`dist/notarization-<version>.json`), refuses debugging entitlements, and checks the uploaded zip with Gatekeeper while the release is still a draft; an ad hoc `./build.sh` signs inside out instead of with `--deep`. Site checks: an id used twice on a page fails, a page over 512 KB with its CSS and JS fails (200 KB warns), and an old "Last updated" on the calculator warns; ruff also runs the bugbear rules, pinned in `scripts/requirements.txt`.
- Load brake: a targeted run (vitest, jest or playwright on named test files or one test name, eslint on named files) no longer queues behind full test runs: the Claude Code hook lets it start at once unless the Mac is red (`deploys perf wait --light`).
- Lighter perf agent: the automatic `disk free` and the daily disk report start at background priority (efficiency cores, throttled disk), and the worktree check for `worktreeDeps` looks only after a session file changed (else every 30 minutes) instead of calling git every minute.
- Load brake: `deploys perf install --pause-checks --yes` lets the perf agent pause check runs (SIGSTOP) while the load is over 4 per core. The oldest run keeps going. Paused runs continue (SIGCONT) one a minute as the load falls, all at once when it is low, and always after `pauseChecks.maxMin` (10) minutes, which goes to the journal. `deploys perf resume --yes` continues them at once.
- Time Machine no longer backs up what comes back by itself: the weekly `perf maint` leaves out `node_modules`, `.next`, `.turbo` and `.build` of your projects and running sessions, Xcode DerivedData and the npm, pnpm and other caches (`tmutil addexclusion`, no administrator); a worktree's cloned `node_modules` is left out at once.
- Hosts: a Netlify site with many skipped deploys no longer drops out of the list, and a large Vercel account no longer loses the whole list; `deploys vercel deploy --sha` takes a commit hash only; Railway and Northflank no longer show a failed build's commit as live; `merges` counts your local day instead of the UTC day.
- Load brake: the perf agent moves running check processes (the runner and its workers, also those started without the gate) to background priority with `taskpolicy -b -p` while the Mac is yellow or red, and gives full priority back when it is green, so the Mac stays usable during big test runs. Where `taskpolicy` cannot change a running process, it uses `renice` instead.
- Website checks: the calculator, theme switch, copy buttons, search keys and install tabs are tested in a browser (`tests/site-tests.sh`); a German page with other FAQ questions or HowTo steps than its English twin fails `check-site.py`, and English paragraphs on German pages and German docs far shorter than the English ones are warned about; the weekly external link check asks a failing address twice and reads a list of known false alarms that expire (`scripts/external-links-allow.txt`). Releases: `scripts/appcast.py --zip` takes the minimum macOS from the app in the zip and stops when it differs.
- `deploys perf maint`: once a week, while the Mac is green and at the lowest priority, the perf agent rotates Deploy Center's own logs, prunes Docker or OrbStack (only when already running: build cache over 7 days, unused images over 30 days; never containers or volumes), old Xcode DerivedData and unavailable simulators, and runs `pnpm store prune`, `npm cache verify` and `brew cleanup`. OrbStack, Colima and Lima now count as Docker in `perf status`.
- Load brake: herd protection. When the load dips, the waiting heavy commands no longer all start at once: they start one after the other, oldest first, at least 20 s apart, and a command that had to wait needs two readings in a row with room (`settle` in perf.json) before it starts.
- `deploys cloud-fit`: which local Claude Code sessions need nothing of this Mac (no Xcode project, simulator, local database, and a GitHub remote) and could run in the cloud, and why the others stay; `perf status` and the morning report show the count as a hint.
- Load brake: heavy checks count by weight, not one each: a `vitest run` with N workers weighs about N/4, a `tsc` with a big heap 2, a run over 4 GB memory at least 2, and `npm run test` with its shell and vitest counts once. `deploys perf status` lists the runs with their weight.
- iPhone app releases: `scripts/check-appstore.py` (also in `scripts/precheck.sh`) checks the store texts against Apple's limits and keeps third-party names out of name, subtitle and keywords; "What's New" lives in `ios/AppStore/whatsnew.en.md` and `.de.md` and must match the app's version. `ios/smoke.sh` also tries the smallest iPhone, the largest iPad, dark mode with more contrast and the app's `deploycenter://` links.
- Hosts: a newer Cloudflare preview no longer shows as the production state; Deno Deploy finds production behind more than 20 preview deployments; GitHub Pages looks further back when the last five runs failed; `headers-check` no longer fetches twice because a header value contains 405.
- The perf agent gives new worktrees of running Claude Code sessions the main checkout's `node_modules` as an APFS clone within a minute (same lockfile, macOS), so a worktree needs no own `npm install` and no extra space; `"worktreeDeps": false` in `perf.json` turns it off. A clone no longer lands inside a `node_modules` an install made meanwhile.
- Hosts and calendars: `freeze import` converts events in another time zone or UTC into the deploy window's zone; `slowbuilds` reads fractional seconds and skips future entries; an Amplify rollback no longer picks a build recorded as HEAD; a hook status page with an HTTP error no longer counts as failed; DigitalOcean shows no failed commit as live and `logs --component` needs a name; an empty Fly, Koyeb, Deno, Northflank, Pages, Firebase or Heroku account no longer stops `triggers`.
- `perf status`: Claude Code sessions are counted again (it said 0 while many ran): also native installs (`~/.local/share/claude/versions`), Homebrew and npm installs and the session files in `~/.claude/sessions`, also where `ps` cannot see other processes. The dev-server cleanup, load shedding, Docker and MCP views and `local-sessions` see these sessions too.
- Repo checks: the new `overview` command is sorted as read-only in the observer test, "ChatGPT" is a known brand for the text check, and six dead shellcheck disables are gone, so `scripts/precheck.sh` and `tests/all.sh` pass again; `tests/cli/claude-browser.sh` (the `deploys claude` tests) was never run and now is, and a test makes sure no file in `tests/cli/` is left out again.
- Plans and state: one `deploy-at` plan without a grace no longer stops `tick` (the due plans now start) nor `deploy-at list`; a claim made as `vercel:shop` or `cloudflare:site` shows in `outages` and `failing`; damaged `limits.json`, `claims.json` and `deploy-at.json` are kept as `.bak`; stars set from the app and a terminal at once are both kept; `settings backup --keep 08` works; `control watch --notify` keeps watching, and `scan status` answers without the Claude Code CLI.
- Uninstall an app: `deploys disk apps trash <app> --with-data` (in the app list: "with its data") moves its settings and data in ~/Library to the Trash with it.
- Mac app: a sun ☀︎ next to the menu bar icon while the Mac is kept awake; the top bar shows "Awake: Unlimited" (or "Off") next to the Mac's load; a click opens the keep-awake menu.
- Mac app: a warning when a deployed site redirects to a login, maintenance or other host; captive portals no longer count as online (asks captive.apple.com only when a site gave no answer); Twilio and Mailgun keys are masked, and names in more places in demo mode; stopping a process asks first.
- Mac app: more build log on demand, jump between errors with ⌥⌘↑/↓, repo search in the nightly window, a time zone for the deploy window, savings per project as CSV, "Copy link" on PR and commit links, risk level also when low or not checked, a countdown in the footer.

- Team: `deploys calendar` shows this evening's freeze west of UTC and reads day names like the window (`Sat`, an empty list is no day); `owners set Vercel:api` and `vercel:shop-*` now match; a damaged deploy-at.json no longer ends `deploys agenda` silently; `review-queue` reads every page and treats `Acme/Web` and `acme/web` as one repo; `pairs --within 00m` is refused and `1440m` accepted; wrong calls of pairs, overdue and checklist exit 2.
- Stats: `deploys wrapped` no longer exits 1 when no build has a duration and keeps a project name with spaces; `dora` rates 1 deploy in 30 days "medium", matches projects by host as well as name; `00` is refused where a count of 1 or more is asked (and `bursts --factor 01`), and `since --hours` no longer overflows; `after-hours --hours 08-9` works; `eta` takes the true median; "1 deploy", "1 failure", "1 week". App: a `pr:` search no longer reads the journal archives on every redraw.
- Mac app: the wall display says when a list could not be read and its tiles show an older copy; "1 commit", "1 day" and "1 file" in the disk views.
- Mac app: "Keep this Mac awake and unlocked" (Settings → General and the menu bar): no sleep, no screen saver, no automatic lock while the app runs; sessions like Amphetamine: unlimited, minutes, hours, until a time, while an app runs, while a file downloads; extend or end a session; allow the display to turn off or the screen saver after some idle minutes; optionally awake with the lid closed (asks for the administrator password). Off by default.
- Site checks: `link-check`, `mixed-content`, `image-check`, `sitemap-check`, `meta-check` and `seo-check` no longer end silently with exit 1 on a page without a sitemap, images or tags; `headers-check` reads `Max-Age` and `Frame-Ancestors` in any case; `cache-check` and `compress-check` include relative bundles; an og:image with `&amp;` loads; `seo-check` reads only the final response's X-Robots-Tag; `sitemap-check` resolves a relative robots.txt sitemap; `tls-check` reports a site that speaks only TLS 1.0/1.1; singular texts ("1 contact", "1 cookie").
- Pull requests: a repo's local check, `prscheck off` and the "busy" guard match `Acme/Web` and `acme/web` alike; the check ruleset is found past the first page; `deploys bot-prs` reads every page, counts commit statuses and an `error` as failing; pull requests that merge cleanly are fixed even while Claude is unavailable; a stopped local autofix run cleans up after itself, and a broken clone is not kept.
- Hosts: a Netlify rollback no longer lands on another deploy of the live commit, a Vercel one no longer on a staged build that was never live, and image-built Render services can roll back; Netlify reads past pages of skipped builds and keeps a working preview visible; a Vercel error answer is no longer read as "no deploy"; project names and Render ids with `?`, `#` or `/` are refused; a remembered Vercel repo without a branch deploys `main`; `deploys render logs` takes only a number.
- Mac app: the reports saved by themselves cover the whole week or month before; the deploy question says why a project is marked risky.

- Website: the build cost calculator keeps a cost per build from a shared link, takes "1,5" minutes on the German page, adds up its three results, and copies and shares when embedded; the browser bar follows a saved theme after a reload; the home animation starts when reduced motion is turned off and stays still while it is on; the 404 page suggests a page only for a close match; search says "could not load" when it is not offline, and its list closes when you tab away.
- Mac app: ChatGPT in its own window (menu bar and View menu), and "Continue in Claude": the open conversation, or a session of the ChatGPT app or Codex on this Mac, goes into a new Claude Code session as context. You sign in yourself; the transcript is saved to `~/.config/deploys/chatgpt-handover/`, and you send the prompt.
- CLI: `--yes` on a start or rollback is accepted everywhere the docs show it (`deploys deploy`, `deploys fly|heroku|firebase|… deploy|rollback`) instead of "Unknown option", and a Firebase, Heroku or Railway rollback no longer takes an id that starts with "-"; GitHub Pages takes `owner/repo`. Docs: the Claude Code command list, `window --json` exit code, GitLab timeouts and duplicate settings rows corrected.
- iPhone: a pull to refresh while the history loads no longer lets the slower answer win; "live today" for Vercel counts when a deploy went live, not when its build started. Mac: the perf chart reads deploys off the main thread; "Shipped" and "Why not live" drop answers of a load that was replaced. Emacs: "1 commit waiting".
- Mac app: the build log, the session history and the details sheet no longer stall or keep a stale "cancelled" error when the input changes mid-load; the weekly goal streak always matches the goal on screen; report file names use the Gregorian year on any calendar; "1 site", "1 day", "support ends today", "1 build", "1 file", "1 repo", "1 session", "1 week", "1 project"; the Claude accounts' "…" menu has a VoiceOver label.
- Integrations: the Claude Code deploy question calls `--preview` a preview and leaves out the deploy window; the after-push hint works with `git push -o …`; rofi's "why" stays one message line; `deploys-fzf.sh --help` ends before the code; "1 commit waiting", "1 project", "1 wartet", "3 bauen" in the Action, fzf and status bars; the MCP "CLI not found" message names `DEPLOYS_BIN` and `~/Applications`.
- Providers: Northflank shows when a build ended and how long it took (`concluded` is only true/false, the time is `buildConcludedAt`), and its build states cloning, uploading, unschedulable, submission failure and crashed are no longer shown as unknown.
- Integrations: `every 08m` in the Docker scheduler and `--days 09` in the report script no longer fail, and `every 010m` means 10 minutes, not 8. MCP: the schema of `deploys_comments` works with RE2-based clients.
- MCP server: read-only tools `deploys_traffic`, `deploys_comments`, `deploys_crons`, `deploys_retention`, `deploys_maintenance_status` and `deploys_vercel_budget`.
- Providers: a Railway rollback reports the new deployment (or no id), not the old one it goes back to, so watching it no longer ends as "canceled"; a Cloudflare rollback stops at a refused project name instead of calling the API with half a path.
- Docs: the German CLI page now lists `traffic`, `comments`, `crons`, `retention`, `purge`, `maintenance`, `attack-mode`, `ci-rerun`, `render-scale`, `render-job`, `vercel-budget` and the platforms’ own commands.
- Providers: Deno Deploy's list and `latest` show the production branch, not a preview branch's newer deployment (as a deploy already did); a Northflank list reads the key once instead of for every page and build; Heroku names a rollback by release id "release …"; a Firebase deploy with an unusable answer frees its start lock.
- Mac app: the pull request lines of a project link to GitLab merge requests too and write them "!12", as GitLab does. The "M live" count in the header follows the project lists (it could show too few until the next 15-minute check).

- Homebrew installs now carry the changelog and the shortcut list, so `deploys whatsnew` and `deploys shortcuts` work; the Mac load widget says "full in 1 day"; the lock-screen problems widget names the day of an older state, and "since" follows the widget language; `scripts/bump.sh` stops when jq cannot read the lockfile.
- `schedule every` without launchd prints a cron line that keeps its interval (45m becomes every 30 minutes and says so; `*/45` ran at :00 and :45); `deploy-changed --dry-run --yes` exits 2.
- Info Center (Check > Info Center, `deploys overview`): per repo what Codex, gitleaks, Semgrep and OSV-Scanner found and which fix pull requests followed.
- CLI: a stopped `logs` read leaves no unmasked log in the temp folder; `logs` and `history` take `08`; no pointless wait after the last rate-limited try; `digest` counts local days; team and savings library overrides only in tests; `history --bogus`, `logs --id` without a value, `completion ksh` and bad `watch` values exit 2; `--dry-run=1` is a dry run when turning auto-deploy back on, and an unknown option is never taken as a site name; odd `DEPLOYS_TEAM_TTL` and `DEPLOYS_WATCH_EVERY` values fall back to the defaults.
- iPhone: pulling to refresh a build log no longer cancels itself; "Cancel" on the Live Activity works after the app was closed; a Vercel token typed on the phone is no longer sent with the Mac's team; a deploy you started that fails notifies like any other failure; "Unlock on open" takes project names out of the widgets at once; "1 project", "1 day", "1 PR wartet", "1 baut".
- CLI: `journal restore --yes` works when the journal of now is broken (its copy is kept as …-broken); scheduled tasks due late in the evening are still sent after midnight; `vulns` and `scan-alerts` read every page of open alerts; `08`/`09` are read as numbers in `flaky`, `pairs`, `since`, `control history`, `ci-health` and `ci-minutes`; a stopped `codex` scan leaves no checkout behind; test overrides are read only in tests; bad values for `tasks add`, `checklist remove`, `note` and `codex schedule` exit 2.
- CLI: observer mode refuses `claude archive` and `claude cleanup` (`--test` still reports).
- Mac app: a certificate with hours left says "ends today", not "expired"; a switch flipped while the pull request or session list is being read no longer snaps back; "Last week" is Monday to Monday also when caught up later or when the clocks changed; a slow Claude account read can no longer undo a switch; "3rd", "21st" instead of "3th"; VoiceOver says which account is active; "1 PR", "1 day", "1 deploy"; the day line places deploys right on 23- and 25-hour days.
- `sessions --summary` counts the sessions started since local midnight (not UTC midnight, and not only the last 6 hours); a DigitalOcean rollback without a deployment in the answer has no id instead of the old deployment's, so `watch` no longer reports it as canceled.
- CLI: an empty perf time stamp no longer stops `perf gate` and `perf tick` for good; clock overrides are read only in tests; the load guard lets go when perf cannot be read; `prs claude accounts` copes with an empty usage file and an account that is not signed in; `prs check auto` reads every organisation; bad values for `prepare`, `group add`, `prs routine` and `autofix schedule on` exit 2.
- Providers: an Amplify rollback to a job number goes to that job, not to a commit starting with its digits; Koyeb's list shows the newest deployment's state (a failed redeploy is no longer ready); a crashed `heroku run` dyno no longer fails a release; Firebase and Coolify rollback targets no longer point at the version just rolled away from; Coolify's rollback id is never a commit; Firebase rollback and Heroku history check the name first.
- VS Code: following a started deploy begins at once (not when the toast is closed), a host that briefly does not answer no longer ends it with "result not known", and ssh aliases without a user (`github-work:me/app`) match their projects. The status page asks for upcoming notes by platform and name. Notifications give the caller's Ctrl-C handling back after a refused setting. Repo checks: workflows ending in `.yaml` and `jobs:` with a comment are checked, a `<<` shift in `$(( ))` no longer hides the rest of a script from the bash 3.2 and secrets checks, a link into a sibling folder of `site/` counts as outside, and an appcast without a release is a problem.
- CLI: `schedule daily`, `morning schedule on`, `tasks schedule on` and `autoship on` exit 0 on Linux; `zones` and `calendar` show a closed time that began the evening before; `agenda` lists named daily deploys; `nightly history` shows local time; `stale-branches` reads every page of open pull requests; old morning reports are pruned when the config path has a space; `morning`, `streak` and `calendar` exit 2 on an unknown option.
- CLI: a CI verdict with only one of GitHub's two answers is `unknown`, never green; `rollback`/`cancel` refuse unknown options (`--yes` and `--to <id>` are taken) instead of sending them to the host as a deploy id; `deploy --sha` with `--ref` is refused; `notes`/`diff` refuse unknown options; `logs <p> -f` works; `lock` without a reason leaves no file lock behind; `verify --path` without a value exits 3; `deploy-at` refuses a day that does not exist and finds tomorrow on the day the clocks go back; tab completion offers `deploy --ref`, `watch --then`, `changed --why`, `notes --format`.
- Monorepos: a Vercel, Render or Netlify project that builds from a folder of the repo (root or base directory) counts as changed only when the waiting commits touch that folder or shared code outside every project folder of the repo; `explain` says when nothing under its folder changed. Other projects count as before.
- Mac app: a wall display (Window menu, "Wall Display"): every project as a large tile, failed first; full screen, look only.
- `deploys traffic <project>` shows the page views since the live deploy next to the time before it.
- `deploys attack-mode <project> on` switches Vercel's Attack Challenge Mode on for some hours, `off` ends it (asks first).
- `deploys ci-rerun <project>` starts the failed jobs of the newest failed GitHub Actions run again (asks first).
- A template to back up the database before a production deploy: `examples/pre-deploy-db-backup.sh`, a hooks.d pre-deploy hook.
- `deploys render-scale <service> <n>` sets the instance count on Render (asks first).
- `deploys render-job <service> "<command>"` starts a one-off job on Render (asks first).
- `deploys crons` lists the Vercel cron jobs with their schedule.
- `deploys comments <project>` shows the unresolved preview comments before you ship.
- `deploys retention` lists how long Vercel keeps each project's deployments.
- Vercel: `deploys rollback <p> --dry-run` says until when retention keeps the deploy it would go back to, and warns when that is 7 days or less.
- `deploys purge <project>` empties a Vercel project's CDN and Data cache without a deploy (asks first).
- `deploys maintenance <service> on|off` switches Render's maintenance mode (asks first).
- `deploys vercel-budget` shows Vercel's Spend Management budget (team or project) and sets the amount with `--set` (asks first).
- Vercel: a paused project is marked "Paused" and can be resumed with the row's Resume button or `deploys vercel unpause <project>` (both ask first).
- Vercel: a finished production build that is not live (domain assignment off, e.g. after a rollback) is marked "Build not promoted"; put it live with the row's Promote button or `deploys vercel promote <project>` (both ask first).
- `deploys env-age` (and Settings, "Keys to rotate") also names production variables changed after the live deploy: they reach the site only with the next deploy.

- Mac app: signing in inside the Claude browser now counts for the cloud cleaner and `deploys claude`; a different account no longer signs the browser out again; the Claude pill only asks for a sign-in while no account is signed in.
- Wording: "1 of 1 project waiting"; the menu, the command palette, the docs and the website say "Tick all changed" and "Tick N failed" like the main window; the first-start hint points to the auto-deploy notice.
- MCP: `deploys_pr_lead` reads only the projects' repos (or `DEPLOYS_MCP_ALLOW_REPOS`), list arguments are checked (a bad session id refuses the call), `deploys_window_test` takes `next fri 16:00`. Raycast: a deploy, rollback or deploy-all that runs into its time limit says the result is not known instead of "not started". The Docker scheduler refuses `--tick 0`. Website: German pages link back to the German home page, the German guides link is marked German, the home page's structured data has no duplicate key.
- `deploys perf mcp` reads a transcript that grew only from where the last run stopped and adds the new calls; one that shrank is read whole again.
- `deploys control`: the session list reads every record with one jq instead of several per session (a damaged record is left out), and `show` and `abort` read the list once.
- `deploys disk idle` keeps the answer of the byte-by-byte duplicate check by device, inode, size and mtime, so the next run does not read large weight files again.

- Mac app: Deploy Center's own Claude browser (View → Claude Browser): claude.ai/code with one tab per Claude account, sharing the cleaner's sign-in. `deploys claude status|list|archive <id>|open|cleanup [--test]` steers it from the shell or a Claude session. A Cloudflare check is reported, never answered; each scan writes `cloud-cleaner-scan.json` for checking.
- Hosts: a sleeping Railway service counts as live (also for rollback); `logs <p> 0` no longer prints the whole Heroku or Railway log; Netlify and Render refuse a rollback when the live deploy is not among the newest 20; Cloudflare errors always name a cause; GitHub Pages refuses a short name two owners share; Render and Vercel check the `--sha` value.
- Mac app: rows and details: observer mode has no tick for VoiceOver either, a failed row shows one build-log button, "Failed" reads the same in German everywhere, correct plurals, full errors and PR titles on hover, GitLab repos are named as such, a failed "View in the dashboard" says why, "Free up space …" is highlighted only when the disk is getting full.
- Main window: disk and load line stays while a platform is connected; a cleared-cache deploy asks first; rows of folded repos are no longer ticked by ⌘A or ⇧-click; more actions in a row's menu; no "everything is live" while a list is missing; smaller text, hint and shortcut-list fixes.
- `deploys calendar` writes the closed times of a window with a time zone in UTC (that zone's offset on each day), so calendars without the zone's definition and the change to summer or winter time read them right; without a zone they stay floating times.
- Speed counts the deploys after a round from `deploy-changed --json` instead of reading "N started" from its text; the speed journal gets one line per project.
- `deploys preview`: when the risk of waiting commits could not be judged, the verdict is "unknown" with that reason instead of "ok".
- `deploy-changed` and `plan`: a mistyped `--only` or `--exclude` name is an error on a first run too, before names.json exists.
- The load brake reads the level, admit and hold reasons of each check in one jq call instead of four.
- CLI: deploying a Netlify site whose publishing is locked now says that the build will not go live.
- Mac app: a "Check" button next to "Speed" opens the Codex bug scan or the nightly check (semgrep, gitleaks, Claude).
- Railway: projects with more services than the first page list all of them (the rest is read page by page) instead of warning that the list is incomplete.
- Mac app: the weekly goals, the clean-week streak and the Monday review share one week start (Monday).

- Mac app: finished Claude cloud sessions (PR merged or closed, idle 24 h, not pinned, nothing unread) are archived on their own once an hour, per Claude account, in Deploy Center's own browser you sign in to once. Every archive goes to `cloud-cleaner-journal.jsonl`; a test run archives nothing. `deploys desktop-sessions cloud` lists cloud sessions and their PRs.
- Mac app: a long autofix error ends at a word with "…" instead of mid-sentence; a row without a Git source says so once (no extra "repo unknown" chip); the "build … % longer" tooltip names both build times.
- Mac and iPhone: `file:` search, "What does this migration do?" and "Ask Claude about the state" (prepared questions, you send them), who did it in the history, "run now" for guard and reports, the risk of waiting changes on the iPhone, account name in the header, tabs in the toolbar in compact mode, "merged PRs not live".
- Mac app: "Check with Codex …" in the footer's More menu and in the Deploy menu opens the Codex bug scan in Settings.

- `runtimes` uses its day-long cache on macOS again (every run asked GitHub anew).

- The Prometheus guide mentions the lighter `deploys-prompt.sh --prometheus` totals.
- German pages on the website show the right "Zuletzt aktualisiert" date, and German docs pages no longer claim to be updated on every build day.
- `deploys-prompt.sh --prometheus` prints the failed, building and waiting counts as Prometheus metrics for node_exporter's textfile collector.
- The Raycast, Alfred and SwiftBar guide names Hammerspoon, Übersicht, WezTerm, Zellij and Nushell and links to their snippets.
- `ios/` has a README (English and German): the folders, how to build and test without an account, the rules.
- The docs folder has a German index, `docs/README.de.md`; the German README links to it.
- Docs pages on the website turn `<https://…>` addresses into links instead of showing the angle brackets (the status page add-on's Netlify Drop step).
- `man deploys` has an EXAMPLES section with ten everyday calls.
- The prompt add-on shows how to put the deploy counts on the Mac desktop with an Übersicht widget.
- Docs pages on the website no longer show stray `**` or backticks where bold text or a code span wraps onto the next line in the Markdown source (about 30 places).
- Seven German docs pages (Extras, Pull Requests, Repos, Cloudflare Pages, AWS Amplify, Erweiterungen, Release prüfen) have a proper German search description instead of a cut-off first paragraph.
- The app pictures on the home page have readable contrast: grey text and white-on-blue buttons now pass WCAG AA.
- The JetBrains and Zed guide on the website has a Helix step.
- The editor add-on's README has a Helix section: four keys that show the status, why a project is not live, the build log and whether HEAD is live.
- The prompt add-on's README shows the segment in a Nushell prompt and in Zellij's status bar (zjstatus).
- The section links on the German docs pages are labelled in German for screen readers.
- Website: on German guides and blog posts, the copy button on code blocks and the theme switch speak German ("Kopieren", "Zum dunklen Modus wechseln"), for screen readers too.
- Integrations: the prompt README shows the deploy counts as a Hammerspoon menu bar item.
- Integrations: the prompt README shows the deploy counts in WezTerm's status bar.
- Website: a new guide, Pick and deploy a project with fzf: the list with why in the preview, the keys, and the picker in other commands and a tmux popup (EN and DE).
- Website: the Linux desktop guide covers the Xfce panel (`--genmon`) and names Executor and Command Output for GNOME and KDE.
- Integrations: `deploys-prompt.sh --genmon` puts the counts in the Xfce panel (Generic Monitor), red when a deploy failed, with an optional click command such as the rofi menu.
- Website: the JetBrains and Zed guide has a fourth step for the Sublime Text build system (EN and DE).
- Integrations: a Sublime Text build system for Deploy Center (status, why it is not live, build log, is HEAD live), next to the JetBrains tools and the Zed tasks.
- Website: a new guide, Deploy status on Linux: a count in Waybar, Polybar or i3blocks, every project in rofi, wofi or dmenu, and the count in tmux and the prompt (EN and DE).
- Integrations: `integrations/rofi/deploys-rofi.sh` puts your projects in rofi, wofi, fuzzel, bemenu or dmenu on Linux: failed, building, waiting and live in one list, then why it is not live, the site, the build log in a terminal, or a deploy behind a second menu that starts on "No".
- Website: the launcher and prompt guide mentions the fzf picker, in English and German.
- Integrations: `integrations/fzf/deploys-fzf.sh` picks a project with fzf: failed, building, waiting and live in one list, `deploys why` in the preview, the build log and the site on a key, Enter prints `platform:name`; ctrl-d deploys only after a y/N question.
- Website: a guide to Deploy Center in JetBrains IDEs and Zed (the wrapper, the External Tools set, the Zed tasks), in English and German.
- Integrations: `integrations/ide/` brings Deploy Center to JetBrains IDEs (an External Tools set) and Zed (tasks): status, why a project is not live, its build log and whether HEAD is live, for the project of the open folder. It only reads.
- Integrations: a SketchyBar plugin (`integrations/prompt/sketchybar-deploys.sh`) shows the failed, building and waiting counts in the macOS bar, coloured, and hides while everything is live. It only reads.
- Website: the press kit's fact table lists the add-ons (MCP server, Claude Code plugin, editor and launcher extensions, status bars, Action, badges, status page, notifications, Docker), in English and German.
- Website: every code block on the guides, comparisons, blog and home page has a name of its own for screen readers ("Code example: Run it", the install tab's name), instead of "Code example 2", in English and German.
- Website: the Raycast, Alfred, SwiftBar and prompt guide mentions `--waybar` and Polybar and i3blocks for Linux, in English and German.
- Integrations: the prompt segment has `--waybar` for a Waybar custom module on Linux (the counts, a tooltip in words, a class to colour it), and its README shows Polybar and i3blocks.
- Docs: the FAQ says which editors and launchers can show Deploy Center (VS Code, Cursor, Windsurf, Neovim, Emacs, Raycast, Alfred, SwiftBar, the prompt), in English and German.
- Website: a guide to the Emacs package (the list, why it is not live, the mode line, a deploy that asks), in English and German.
- Integrations: an Emacs package (`integrations/emacs`): `M-x deploy-center` lists failed, building and waiting projects, with why it is not live, the build log, "is this commit live yet?" and a mode-line count; `deploy-center-deploy` asks with yes-or-no-p before it starts anything. In English and German.
- Integrations: the Neovim plugin has a help page, `:help deploy-center`, with its commands, the statusline and the settings.
- Docs: the READMEs and llms.txt name every add-on, the Neovim plugin, the status page and the vercel shim included.
- Website: a guide to the Neovim plugin (the list, why it is not live, the statusline, a deploy that asks), in English and German; the home page lists the plugin.
- Integrations: a Neovim plugin (`integrations/neovim`): `:Deploys` lists failed, building and waiting projects, with why it is not live, the build log, "is this commit live yet?" and a statusline segment; `:DeploysDeploy` asks before it starts anything. In English and German.
- Docs: the German CLI page lists `deploys prs` (pull request upkeep: run, schedule, allow and deny, Claude accounts), which it was missing.
- Website: 33 guides (in English and German) link the docs page or section they build on, such as Search, Tasks, Widgets or the extras command they use, instead of only the CLI reference and Troubleshooting.
- Website: a guide to team mode (deploy-center.json in the repo, observers that never deploy, a second person before production), in English and German.
- Website: the footer of every page names all the hosts Deploy Center is not affiliated with (Fly.io, Railway, Heroku, Google, Koyeb, Northflank and Deno were missing), and "Turning auto-deploy off" counts its three switches right.
- Docs: Troubleshooting has a section for the editor, launcher and menu bar add-ons (VS Code, Raycast, SwiftBar, the prompt segment, the pre-push hook, the vercel shim), and the German page no longer has two English headings.
- Website: the new integration guides are listed under Related in their neighbouring guides, in English and German.
- Docs: the integrations overview links a walk-through on the website for each add-on, in English and German.
- Website: a guide to the Claude Code plugin (what waits after a push, check, diagnose and ship commands, a question before every deploy), in English and German.
- Website: a guide to the vercel shim, which hands the keychain token to the Vercel CLI so it stops asking to log in again, in English and German.
- Website: a guide to the pre-push hook that names the builds a push would start (warn or stop the push, existing hooks kept), in English and German.
- Website: a guide to the daily approval digest (what waits, agent or human, approve with a label or a button in your own GitHub workflow), in English and German.
- Website: a guide to the Docker images (the CLI in a container, and a scheduler image for read-only reports, badges and the status page), in English and German.
- Website: a guide to the Raycast extension, the Alfred workflow, the SwiftBar plugin and the shell prompt segment, in English and German.
- Website: a guide to the VS Code, Cursor and Windsurf extension (what waits in the status bar, deploy after a confirmation, the build error for your agent), in English and German.
- Website: a guide to deploy status badges in a README with `integrations/badge` (per project, plus failure rate, saving and last deploy), in English and German.
- Website: a guide to sending a daily summary and each finished deploy to Slack, Discord, Teams, ntfy or e-mail with `integrations/notify` (routes, quiet hours, the URL kept secret), in English and German.
- Website: the iPhone guide answers whether someone who saw your passcode can deploy, in English and German.
- Docs: the badge and digest READMEs say how to get German texts (`--lang de`, `DEPLOYS_LANG=de`).
- Docs: the iPhone page names the passcode switch for deploys, "Failures only" notifications, Spotlight, "Test the keys", the language setting and how long a started deploy is followed.
- Website: 21 guides that no other guide linked are now listed under Related in one or two neighbouring guides, in English and German.
- Website: the guides closest to ten blog posts link them under Related, in English and German.
- Website: the guides closest to each comparison page link it under Related, in English and German.
- Website: a blog post, "What coding agents leave on your disk", on worktrees, caches and the line between what comes back by itself and what holds data, in English and German.
- Website: a comparison of the macOS Storage settings, cleanup commands by hand and `deploys disk` for freeing disk space on a developer Mac, in English and German.
- Docs: troubleshooting explains a refused rescue, a checkout that `repos status` marks `needs-hand`, and a file `settings import` does not take (English and German).
- Website: the German home page's structured data points its help link at the German docs.
- Website: German guides, blog posts and comparisons link the German version of a guide where one exists (63 links that went to the English page), and drop the "(englisch)" notes that no longer apply.
- Website: the German home page footer links the German versions of its guides and the German twin of its blog post, instead of the English pages.
- Website: the press kit's platforms name the iPhone and iPad app (iOS 18 or later, built from source until it is in the App Store), in English and German.
- Website: a comparison of GitHub auto-merge, a merge queue and `deploys prs` for keeping pull requests mergeable, in English and German.
- Website: the footer of every guide, blog and comparison page links the blog, and the English Guides column ends with All guides (as the German one does).
- Website: the English home page footer links Compare, Blog, Press and All guides, as the German one does.
- Website: a blog post, "Nothing starts without a yes", on where Deploy Center waits for a person (`--yes`, a click, Face ID, schedules you set up, the MCP switch) and what that does not cover, in English and German.
- Website: the pull request guide answers what the conflict fixes use (`deploys prs-usage`), in English and German.
- FAQ: four new questions, on moving to a new Mac, the waiting counts that pause near GitHub's API limit, `deploys` in scripts and work a session left behind (English and German).
- Docs: troubleshooting and the counting rules link the guide to GitHub's API rate limit (English and German).
- Website: a guide to GitHub's API rate limit with many repos (`deploys github-budget`, ETags that cost nothing, fewer reads under 1000 and branch heads only under 300, `--no-github`), in English and German.
- README-CLI: the command table names `settings` and `export` (English and German).
- README: the feature list names the iPhone and iPad app, and the add-ons name Alfred, SwiftBar and the shell prompt segment (English and German).
- Docs: the speed mode section, the exit codes and the export schema link their new guides.
- Website: a guide to clearing a backlog of hundreds of pull requests with the speed mode (`deploys speed`: workers, the load guard, focus, the auto mode, and that it deploys unless `speed set deploy off`), in English and German.
- Website: a blog post, "Ten agents, one main branch", on keeping pull requests mergeable, checkouts current and left-behind work rescued when many Claude Code sessions share a repo (`deploys prs`, `deploys repos`, `deploy-changed`), in English and German.
- Docs: the German repo upkeep page says that a public repo is named before a rescue, that a folder with changes is never cleaned away, and how to get a deleted branch back from `repos-clean-branches.log`.
- Docs: the pull request page lists `deploys prs-usage`, which shows the Claude runs and tokens of the conflict fixes per repo (English and German).
- Website: a guide to using deploys in scripts (exit codes per command, `--json` with jq, checks that fail on purpose), in English and German.
- Website: a guide to exporting the deploy journal and Vercel costs to a spreadsheet with `deploys export` (CSV or JSON, fixed columns, masked secrets), in English and German.
- Website: the guide to moving to a new Mac uses `deploys settings export` and `import` (all 28 settings files, with `settings diff`), and `config export` only for the remembered Vercel repos.
- Docs: the pages on tasks, pull request upkeep, repo upkeep, search, the security model, uninstalling, the iPhone and GitLab link their shorter guide (English and German).
- Website: the home page's feature list names "New since last good" in build logs and the search operators, with links to their guides (English and German).
- Website: the guides index has two new sections, "Claude, agents and pull requests" and "The app, the iPhone and your Mac", so "Deploy safely" is about deploying again (English and German).
- Website: a guide to verifying a Deploy Center download (SHA-256, codesign, spctl and stapler, the CLI's checksums.txt), in English and German.
- Website: a guide to the deploy status widgets on the Mac and the iPhone (each widget, controls, what a widget can and cannot do), in English and German.
- Website: a guide to what Deploy Center reads, stores and sends (keychain, config folder, journal, destinations, what it never does on its own), in English and German.
- Website: a guide to uninstalling Deploy Center completely (auto-deploy first, background jobs, add-ons, app and CLI, keys and config), in English and German.
- Website: a guide to a "What this ships" comment on every pull request with Claude Code in GitHub Actions (`examples/claude-pr-ship-check.yml`), in English and German.
- Docs: the search page names the buttons as the app shows them ("Tick N waiting", the German log search and failed-only labels).
- Website: a guide to searching many projects with operators (`is:failed`, `is:migration`, `pr:42` …), saved searches, repo groups and the log search, in English and German.
- Website: a guide to turning auto-deploy back on (guard first, `autodeploy-on` per host, Netlify and Blueprints, `autodeploy allow` for a few hours), in English and German.
- Website: a guide to moving Deploy Center to a new Mac (`deploys config export` and `import`, the journal, keys, `deploys where`), in English and German.
- Website: a guide to keeping local checkouts on origin/main and rescuing left-behind work (`deploys repos` sync, stranded, rescue, clean), in English and German.
- Website: a guide to keeping pull requests free of conflicts and merging the green ones (`deploys prs`, cloudResolve, speed mode), in English and German.
- Website: a guide to scheduling Claude Code to work on your repos (`deploys tasks`: routine, blocks and presets, schedule, what it never does), in English and German.
- Docs: the CLI page no longer says `deploys rollback` asks first; it starts at once, so run `--dry-run` first.
- Website: a guide to rolling back on Netlify, Cloudflare Pages, DigitalOcean, Coolify and AWS Amplify (`deploys rollback`, which hosts rebuild), in English and German.
- Website: a guide to deploying and rolling back from the iPhone with Face ID (connect, Live Activity, widgets, Siri, hide names), in English and German.
- Docs: the integrations overview's MCP row names the site and repo checks, the ten prompts and that stopping a build also needs `DEPLOYS_MCP_ALLOW_DEPLOY=1`, in English and German.
- Docs: the integrations overview and the home page name the VS Code extension's newer commands (Is This Commit Live Yet?, Why Is It Not Live?, the site and repo checks), in English and German.
- Docs: the Claude Code page lists the plugin's thirteen commands and two agents instead of "four commands", in English and German.
- Docs: the integrations overview counts Raycast's 18 commands (Is It Live?, Site Checks, Repo Checks) and every Alfred filter, in English and German.
- Website: a guide to reading a failed build log quickly (errors only, New since last good, Copy for Claude, `deploys logs --grep`), in English and German.
- Website: a guide to projects that deploy from GitLab: glab or a read_api token, what is read and what differs from GitHub, in English and German.
- Website: the guide to turning off Vercel auto-deploy covers `deploys autodeploy allow`, auto-deploy on for a few hours, in English and German.
- Website: a guide to `deploys ai`, asking Claude why a build failed or whether a release is safe with your own API key, in English and German.
- Website: the guide "Why is my project not live?" answers why a project never shows waiting commits, with `deploys repo-match`, in English and German.
- Website: the disk space guide covers `deploys worktree-deps`, node_modules as an APFS clone for new worktrees, in English and German.
- Website: the CLI guide mentions `deploys self-update --check`, in English and German.
- Website: a guide to keeping an eye on many Claude Code sessions: `deploys sessions`, `control` and `local-sessions`, in English and German.
- Website: the guide to freeing disk space covers `deploys clean`, build output and merged worktrees of old git worktrees, in English and German.
- Website: a guide to `deploys health` and `deploys weeks`, a health score from 0 to 100 per project, in English and German.
- Website: the guide to how long failed deploys last covers `deploys outages` and `deploys quiet-days`, in English and German.
- Website: the guide to a daily scheduled deploy covers `deploys prepare`, a morning job that gets a deploy ready and starts it only when told to, in English and German.
- Website: a guide to `deploys autoship`, deploying by itself only when every waiting commit is approved, in English and German.
- Website: a guide to finding your way around the CLI: `deploys setup`, `tips`, `more`, `whatsnew`, `shortcuts`, `--help` and tab completion, in English and German.
- Website: a guide to `deploys star`, `deploys snooze` and `deploys ignore`, keeping a long project list short, in English and German.
- Website: a guide to `deploys jobs`, every background job with its switch, in English and German.
- Website: a guide to `deploys pin`, remembering a known-good commit and going back to it, in English and German.
- Website: a guide to the deploy journal: `journal verify`, `journal-check`, export, monthly report, backup and restore, in English and German. The deploy report guide mentions View > Report in the Mac app.
- Website: a guide to `deploys report` and `deploys by-platform`, a weekly or monthly deploy report as text, JSON or CSV and the numbers per host, in English and German.
- Website: a guide to `deploys compare`, staging and production side by side, in English and German.
- Website: the guide to forecasting the monthly Vercel build bill covers `deploys team-budget`, one limit per Vercel team, in English and German.
- Website: a guide to `deploys now` and `deploys eta`, what waits to go live and how long it will take, in English and German.
- Website: a guide to `deploys morning` and `deploys evening`, a morning and an evening deploy report on your Mac, in English and German.
- Website: the guide "Check before you deploy" covers `deploys checklist`, your own points per project, in English and German.
- Website: a guide to `deploys agenda` and `deploys zones`, everything planned and the deploy window in your team's time zones, in English and German.
- Website: a guide to `deploys lock` and `deploys limit`, closing one project or braking a loop of deploys, in English and German.
- Website: a guide to `deploys codex`, a daily bug scan of your repos with Codex and a fix PR for one finding, in English and German.
- Website: a guide to `deploys pairs` and `deploys group`, deploying projects in order, in English and German.
- Mac app: Settings > Claude has a Codex bug scan section: a "Check with Codex now" button (one repo or all), the daily switch and the findings of the newest scan.
- Website: a guide to `deploys trend`, `deploys heatmap` and `deploys bursts`, the deploy history at a glance in the terminal, in English and German.
- Website: a guide to `deploys merges`, merged pull requests a day and how many went live, in English and German.
- Website: a guide to `deploys owners` and `deploys digest --by-owner`, an owner for each project and a digest per owner, in English and German.
- Website: the guide to projects nobody deploys now covers `deploys overdue`, which asks each project against its own pace, in English and German.
- Website: a guide to `deploys besttime` and `deploys after-hours`, the best time to deploy from your own history, in English and German.
- Website: a guide to `deploys disk`, freeing disk space on a developer Mac and what comes back, in English and German.
- Website: a guide to `deploys slo`, a goal for how many deploys work, in English and German.
- Website: a guide to `deploys oncall`, `claim`, `ack` and `handover`, an on-call rota and a handover for deploys, in English and German.
- Website: a guide to `deploys buildtimes` and `deploys slowbuilds`, how long builds take and which got slower, in English and German.
- Website: a guide to `deploys flaky`, deploy builds that fail and pass on a retry, in English and German.
- Website: a guide to `deploys calendar`, deploy freezes and planned deploys in your team calendar, in English and German.
- Website: a guide to `deploys changelog`, release notes from commit titles before a deploy, in English and German.
- Website: a guide to `deploys domains-expiry`, domains whose registration runs out soon, in English and German.
- Website: a blog post, "A green deploy is not a working site", on what to check after a deploy (`deploys site-check`), in English and German.
- `deploys autofix --only <platform> <name>`: a name with / ? % is refused first, also without a routine set (it said "No routine set").
- `deploys details --help` and `deploys github-budget --help` show their help line instead of "No help".
- MCP server: three prompts, `why-not-live`, `site-health` (the fifteen site checks) and `repo-security` (the repo checks); each changes nothing.
- Mac app: click the e-mail address in the Claude account popover (or under Saved accounts) to copy it.
- Docs: two FAQ entries, checking the production sites (`deploys site-check`) and the GitHub repos (`deploys repo-check`), in English and German.
- Alfred: a Script Filter for the fifteen site checks (`deploys-sites.sh`, keyword `dcs`); ↵ opens the guide for a check.
- Website: the Claude Code page lists every command of the plugin, in English and German.
- Claude Code plugin: `/deploy-center:deploys-sites [project]` runs the fifteen site checks and `/deploy-center:deploys-repos` the repo checks, read-only, and name what to fix first.
- Docs: the iPhone guide covers the health and outage card with its status page links, and "Hide project names", in English and German.
- Website: the guide indexes in English and German are grouped by topic (stop builds, costs, deploy safely, history, site checks, repos), with a jump list.
- Website: a guide to `deploys sitemap-check`, checking your sitemap after each deploy, in English and German.
- Website: a guide to `deploys image-check`, alt text, broken and oversized images, in English and German.
- Website: a guide to `deploys access-check`, accessibility basics of your home pages, in English and German.
- Website: a guide to `deploys security-txt`, checking expiry and contact of security.txt on every site, in English and German.
- `deploys access-check` in MCP (`deploys_access_check`), Raycast and VS Code (an Accessibility row in the site checks), the site-check guide and the home page.
- Website: a guide to `deploys notfound-check`, finding soft 404 pages, in English and German.
- `deploys access-check`: the accessibility basics of the production home pages (links, buttons and form fields without a name, zoom blocked, heading order); a fifteenth row in `deploys site-check` and the Mac app's "Site checks" card.
- Docs: an FAQ entry on reading a failed build log (errors only, jumps, New since last good, Copy for Claude).
- Docs: the search page lists every operator (`is:running`, `is:stale`, `is:migration`, `is:pinned`, `is:auto`, `has:note`, `color:`, `branch:`, `pr:`), quoted phrases and the typo hint.
- Raycast "Repo Checks" and VS Code "Check the Repos": the seven repo checks in one run (`deploys repo-check`), copied as Markdown.
- `deploys repo-check` in MCP (`deploys_repo_check`, read-only) and the GitHub repo security guide.
- Website: the home page lists the repo security checks (workflows, branch protection, scanning alerts, bot pull requests, repo hygiene).
- `deploys repo-check`: the seven checks of your repos in one run (security alerts, scanning, branch protection, Actions, runtimes, hygiene, bot pull requests); "Check the repos" in the Mac app's command palette copies the result as Markdown.
- `deploys scan-alerts` in MCP (`deploys_scan_alerts`, read-only; the secret itself is never read) and the GitHub repo security guide.
- `deploys sitemap-check` in MCP (`deploys_sitemap_check`), Raycast and VS Code (a Sitemap row in the site checks), the site-check guide and the home page.
- `deploys scan-alerts`: the open secret-scanning and code-scanning alerts of your repos, leaked secrets first (the secret itself is never read); also a card in Settings → Platforms.
- `deploys image-check` in MCP (`deploys_image_check`), Raycast and VS Code (an Images row in the site checks), the site-check guide and the home page; `deploys repo-hygiene` in MCP (`deploys_repo_hygiene`) and the GitHub repo security guide.
- `deploys sitemap-check`: is each production sitemap readable, on the right host, and do its addresses answer 200? Also the fourteenth check of `deploys site-check` and the app's "Site checks" card.
- Raycast: "Why Is It Not Live?" (⌘⇧Y) in Waiting Deploys and Search Projects shows what holds a project back, with the command that clears each (`deploys why`).
- VS Code: "Why Is It Not Live?" shows what holds a waiting or failed project back, with the command that clears each (`deploys why`).
- `deploys repo-hygiene`: which of your repos lack a README, LICENSE, SECURITY.md, CODEOWNERS, a Dependabot or Renovate config or a .gitignore; also a card in Settings → Platforms.
- `deploys bot-prs` in MCP (`deploys_bot_prs`, read-only) and in the guide to Node versions, security alerts and dependency drift.
- `deploys image-check`: the images on your production home pages without alt text, broken, over 500 KB, without width and height, or big JPEG and PNG files; also the thirteenth check of `deploys site-check` and the app's "Site checks" card.
- Website: a guide to `deploys pr-size`, do big pull requests fail more often, in English and German.
- MCP: `deploys_pr_size`, pull request sizes behind the deploys and whether big ones fail more; read-only.
- Mac app: with several saved accounts of a host the header names the one shown; "Compact list" also moves the platform tabs into the window toolbar.
- `deploys bot-prs`: the open Dependabot and Renovate pull requests of your repos, oldest first, with whether their checks pass; also a card in Settings → Platforms.
- Website: a guide to `deploys why`, why a project is not live and what clears it, in English and German.
- `deploys notfound-check` and `deploys security-txt` in MCP (`deploys_notfound_check`, `deploys_security_txt`), Raycast and VS Code (two more rows in the site checks), the site-check guide and the home page.
- `deploys pr-size`: how big the pull requests behind your builds are (S/M/L/XL) and how often each size's builds failed; also a card in the Costs sheet.
- MCP: `deploys_why_not_live`, `deploys_changelog`, `deploys_now`, `deploys_whatsnew`, `deploys_prs_usage`, `deploys_repo_match`, `deploys_jobs`, `deploys_evening` (the saved report) and `deploys_checklist`, all read-only.
- Mac app, build log: "New since last good" shows the warnings and errors the last live build did not have.
- `repos sync` and `repos clean` copy ignored files such as `.env` or a local database to the backup folder before they remove a worktree; a worktree whose files cannot be copied stays.
- Autofix on this Mac does not push a fix that holds a key or a secret file; a local check fix waits while `claude agents` gives no answer; a set daily autofix number counts local runs too.
- `logs --grep` and `watch --then` take any text; `--only` and `--exclude` take `project/service`; `schedule skip-next` works with named daily deploys; `digitalocean on` sets the saved spec aside after restoring it; the approval message names the 12 characters that count.
- `deploys security-txt`: is there a /.well-known/security.txt with a Contact and an Expires date that has not passed? Also the twelfth check of `deploys site-check` and the app's "Site checks" card.
- `deploys tls-check` in MCP (`deploys_tls_check`), Raycast and VS Code (a TLS row in the site checks), the site-check guide and the home page.
- `deploys notfound-check`: does a page that does not exist answer 404, or 200 (a soft 404) or a server error? Also the eleventh check of `deploys site-check` and the app's "Site checks" card.
- Widgets (Mac): the disk numbers in the autopilot state follow the disk again, not only the reading at launch.
- Website: a guide to `deploys actions-audit` and `deploys branch-protection`, risky workflows and unprotected branches, in English and German.
- `deploys tls-check`: whether the production sites still accept TLS 1.0 or 1.1, speak TLS 1.3, HTTP/2 and offer HTTP/3; also the tenth check of `deploys site-check` and the app's "Site checks" card.
- MCP: `deploys_actions_audit` and `deploys_branch_protection`, read-only; a `repo` must be one of the projects' repos.
- Website: a guide to `deploys wrapped`, your year in deploys from the journal, in English and German.
- Raycast and VS Code: the site checks also list a check a newer CLI adds, with its problem count, instead of leaving it out.
- MCP: `deploys_compress_check` and `deploys_meta_check`; `deploys_site_check`, Raycast's Site Checks, VS Code's Check the Production Sites, the site-checks guide and the home page cover compression and head tags.
- `deploys actions-audit`: risky GitHub Actions workflows in your repos (write-all, pull_request_target running pull request code, event text in run: scripts, unpinned third-party actions); also a card in Settings → Platforms.
- `deploys pin`: `<platform>:<name>` no longer takes the pin or the journal line of the same name on another platform (restore could roll back the wrong live project); `--remove` removes the entry that matched; restore hands `--force` on, rolls Coolify back to the commit and builds it again where the platform cannot roll back. New: `deploys pin --all --live` pins what is live everywhere.
- Speed mode: `speed off` during a round no longer deploys or autofixes after it; parallel workers no longer overwrite each other's retry times; `speed focus` leaves the sessions of a desktop app that did not quit; `speed log --json` prints JSON.
- `why` counts a `<platform>:<name>` ignore for the bare name; `dora` counts two restores of the same length twice; a broken journal line no longer hides the others from `setup` and `pin --live`.
- `deploys branch-protection`: is the default branch of each project's repo protected (pull request, status checks, force push, deletion)? Classic protection and rulesets, "unknown" where only an admin may read; also a card in Settings → Platforms.
- Docs: the FAQ lists every widget on the Mac and the iPhone, including the new Backlog widget and the speed mode control (English and German).
- Docs: the iPhone page covers the Autopilot card, "Cancel the build …" on the Live Activity, the deploy button in the widget and the "Failed deploys" and "Project state" controls (English and German).
- Website: the home page lists the site checks and the repo checks (CI health, stale branches, unreleased commits, old secrets, runtimes), in English and German.
- `deploys meta-check`: title, viewport, canonical link and link-preview tags of the production home pages, a canonical to another host and a broken og:image flagged; also the ninth check of `deploys site-check` and the app's "Site checks" card.
- `deploys compress-check`: brotli or gzip on the production pages, scripts and style sheets; also the eighth check of `deploys site-check` and the app's "Site checks" card.
- VS Code: **Check the Production Sites**, every site check in one run with what needs a look (`deploys site-check`, read-only).
- Raycast: **Site Checks**, every check of the production sites in one list, with what needs a look (`deploys site-check`, read-only).
- `deploys morning`: the to-do block works again for a failed build whose platform is unknown.
- CLI: an option value out of range or not one of the choices (`--days 99999`, `--format xml`, `--platform` typo, `--tz` unknown) is a wrong call too and exits 2.
- MCP: `deploys_cache_check`; `deploys_site_check` describes all seven checks. The site-checks guide covers caching.
- Website: a guide to `deploys runtimes`, `deploys vulns` and `deploys deps-drift`, Node versions, security alerts and dependency drift across repos, in English and German.
- Website: a guide to `deploys link-check`, broken links on the production sites, in English and German.
- MCP: `deploys_cookie_check`; `deploys_site_check` describes all six checks. The site-checks guide covers mixed content and cookies.
- `deploys cache-check`: Cache-Control of the production pages and their scripts and style sheets, so a deploy reaches browsers at once; also the seventh check of `deploys site-check` and the app's "Site checks" card.
- Website: a guide to `deploys page-weight`, how many bytes each production home page ships and when it grew, in English and German.
- MCP: `deploys_link_check`, `deploys_mixed_content`, `deploys_page_weight` (never saves), `deploys_runtimes`, `deploys_vulns`, `deploys_deps_drift`, `deploys_eta`, `deploys_wrapped` and `deploys_since` (always peeks, so your mark stays), all read-only.
- Website: a guide to rotating old keys with `deploys actions-secrets` and `deploys env-age`, in English and German.
- Host lists: a hanging item no longer holds back the next block, Northflank builds are read in parallel, keys are read once per list; a second Railway redeploy can be rolled back again. `release.sh` requires the Shortcuts metadata of the app only, not of the widgets.
- `deploys cookie-check`: Secure, HttpOnly and SameSite of the cookies the production sites set (names only, never a value); also the sixth check of `deploys site-check` and the app's "Site checks" card.
- `deploys mixed-content`: http:// scripts, styles, images and frames on the https production sites; also the fifth check of `deploys site-check` and the app's "Site checks" card.
- Website: a guide to `deploys unreleased`, the commits since each repo's last release or tag, in English and German.
- Website: a guide to `deploys stale-branches`, merged and old branches to delete across repos, in English and German.
- Website: a guide to `deploys ci-health`, flaky and red GitHub Actions workflows across repos, in English and German.
- Website: a guide to `deploys site-check` (DNS, search engines, security headers, redirects of the production sites), in English and German. MCP: `deploys_site_check`.
- `deploys link-check`: broken links on the production sites (the home page's links and the sitemap), most broken first; the command palette copies them as Markdown.
- `deploys page-weight`: how many bytes each production home page ships (HTML, JS, CSS) and how much it grew since the last run, with the live commit; the command palette measures it.
- MCP: `deploys_redirect_check` and `deploys_headers_check`, read-only, like the CLI commands.
- MCP: `deploys_seo_check`, `deploys_dns_check`, `deploys_unreleased`, `deploys_ci_health`, `deploys_actions_secrets` and `deploys_stale_branches`, all read-only. A `repo` given to these, `deploys_ci_minutes` or `deploys_is_live` must be one of the projects' repos (or in `DEPLOYS_MCP_ALLOW_REPOS`), as for `deploys_ci`.
- iPhone and iPad: an "Autopilot" card with what the Mac reports (open pull requests, merged today, speed mode, disk, Claude limit), "Cancel" on the Live Activity (with Face ID), a deploy button in the widgets that opens the confirmation, and controls for failed deploys and for one chosen project.
- `deploys site-check`: the DNS, search-engine, security-header and redirect checks of the production sites in one run, one line each, like the app's "Site checks" card.
- `deploys redirect-check`: whether http:// and the www/apex twin of each custom domain lead to one https address. In the Mac app, Settings → Platforms has one "Site checks" card that runs the DNS, search-engine, security-header and redirect checks together.
- `deploys headers-check`: the security headers of each production site (HSTS, CSP, nosniff, frame protection, Referrer- and Permissions-Policy), graded A to F; the Mac app checks them in Settings → Platforms.
- Autofix with the local engine no longer asks for a cloud routine or token (also in speed mode), tracks the PR of a retry branch (`-r2`), and survives a leftover `claude/autofix-*` branch (unpushed commits are kept as `…-kept-<sha>`). `deploys help` lists `autofix engine`.
- Docs: the German provider guide now covers Northflank and `_rollback_target`, and the German status page guide lists the `shipped` setting.
- Docs: the German page on Claude sessions (`LOCAL-SESSIONS.de.md`) no longer sends readers to the English one: where it reads, account names, the menu bar line, why nothing resumes on its own, and the tests.
- `deploys seo-check`: production sites hidden from search engines by accident (a noindex header or meta tag, or a robots.txt that disallows everything); the Mac app checks it in Settings → Platforms.
- Daily Tasks: presets get their own weekdays, minutes between repos and a symbol; applying shows each repo with its start time and what it had before; ticked repos can be switched on or off, given another model or sent at once; filter All / With task / Without / No preset; a click on a preset badge ticks every repo that follows it; presets export and import as JSON.
- Raycast extension: "Is It Live?" asks `deploys is-live` for a commit or a pull request like `#42`, per project.
- VS Code extension: "Is This Commit Live Yet?" asks `deploys is-live` for the commit checked out in the folder, or a pull request like `#42`.
- CLI: a missing or wrong option value (`--only` without a name, `--days x`, a `--platform` typo) is a wrong call and exits 2, as documented; state errors still exit 1.
- `deploys dns-check`: whether each custom domain's DNS (CNAME or A) points at the host its project runs on, problems first; the Mac app checks it in Settings → Platforms.
- `deploys unreleased`: the commits on each repo's default branch since its last release or tag, with the pull requests among them, most first; the command palette copies it as Markdown.
- Website: a guide to `deploys ci-minutes`, GitHub Actions minutes per repo and workflow, in English and German. The MCP tool `deploys_ci_minutes` takes up to 400 days, as the CLI does.
- MCP server: `deploys_ci_minutes` (GitHub Actions minutes per repo and workflow) and `deploys_desktop_today` (the Claude sessions done today), both read-only.
- Widgets (Mac): a new "Backlog" widget (open pull requests, merged today, trend, speed mode), a Control Center control that shows whether speed mode is on and opens the app (macOS 26), "disk full in N days" in the Mac load widget when the trend says so, and "autofix is on it" in the failure widgets.
- Speed mode: the live window shows merges per hour for 24 hours, the remaining time, pull requests that keep failing and a "Deploy what waits" button (with the usual confirmation). The bolt turns yellow when nothing gets through, the menu bar shows the speed state with on/off, the Claude account popover shows what the conflict fixes used per repo, Shortcuts can read and switch the speed mode, and `deploycenter://waiting` and `deploycenter://speed` open those views.
- Menu bar and notifications: pick what the icon counts, see what went live last, successes that follow each other come as one note, live notes have "Open site", failures "Retry …" (asks first) and "Fix with Claude", a note after you were away, a Focus can hide project names, the quiet-hours bundle opens the message list, and Spotlight hits show their state.
- Claude, logs and sessions: at the account limit the saved account with the most left is one click away, a test question for the MCP server, "Remember as pattern" for unknown build failures, "Fix all with Claude" and "first seen" in the failed-builds search, "Copy follow-up" for stuck cloud sessions, memory per local session, the fix PR line says when it merges by itself, "Renew now" for old logins, the project's details say when a Claude session works in its repo, merged cloud sessions say whether they are live, the sample tour plays the speed mode, and an app update waits for a running speed round.
- `deploys ci-health`: the GitHub Actions workflows on each repo's default branch, red now first, with the pass rate and flaky re-runs; the command palette copies it as Markdown.
- `deploys actions-secrets`: the GitHub Actions secrets of your projects' repos not changed for a year, oldest first (names and dates only), as a reminder to rotate keys; the Mac app checks them in Settings → Platforms.
- Claude Code plugin (safety): the deploy gate now asks before every `deploys` command that changes something (`netlify cancel`, `autodeploy-on`, `autoship run --yes`, `verify`, `prs run --yes` ...), also behind `$HOME/...` or the app's path. A dry-run flag silences it only where the CLI honours it.
- Website: a guide to preview links for a pull request, the review queue and stale previews, in English and German.
- Website: a guide to `deploys cost-per-pr`, "What each pull request costs in build minutes", in English and German.
- Tasks: a routine that only lacks its token now says so ("the routine has no token yet") on each task, in the notification and in `deploys tasks run`, instead of "the account has no routine yet". Daily Tasks have no send caps by default any more (`perDay`/`perTask` 0 = none; you can still set one).
- `deploys stale-branches`: branches in your projects' repos that are merged or untouched for 90 days, per repo (nothing is deleted); the command palette copies the list as Markdown.
- `deploys ci-minutes`: how many minutes GitHub Actions ran for your projects' repos, per repo and workflow, the most first (optionally in dollars with `--price`); the Mac app checks it in the Costs sheet.
- Website: a guide to `deploys is-live`, "Is my commit live yet?", in English and German.
- Website: a guide to the DORA metrics from your deploys with `deploys dora`, in English and German.
- `deploys deps-drift`: the npm packages your projects' repos use at different major versions (react 18 here, 19 there), the widest spread first; the command palette copies it as Markdown.
- iPhone app: "Deploy all" shows one Live Activity for the whole batch ("3 of 7 live, 1 failed") instead of one per project; it names no project.
- iPhone app: in a team with more than 100 recent production deploys, a running build behind them is still shown as building.
- MCP server: `deploys_is_live`, `deploys_review_queue`, `deploys_preview_links`, `deploys_stale_previews`, `deploys_domains_expiry` and `deploys_env_age`, all read-only.
- MCP server: `deploys_dora`, `deploys_pr_lead` and `deploys_cost_per_pr` give agents the DORA metrics, a pull request's way to live and the build cost per pull request. All read-only.
- `deploys vulns`: the open Dependabot security alerts of each project's repo, worst first, with the packages and their fix version; the Mac app checks them in Settings → Platforms.
- iPhone app: the health card links the status page of Vercel or Render when a project there has an outage; outage rows follow "Hide project names".
- `deploys runtimes`: the Node and Python version each project's repo pins (.nvmrc, package.json engines, .python-version …) and when its support ends, ended first; the Mac app checks it in Settings → Platforms.
- Mac app: 24-hour bar of the site checks, before/after pictures of the site (off until switched on), a list of certificates ending within 30 days, a text check like `status == ok` for the health path, last night's check as a card in the morning, "End of day" (idle Docker, dev servers, sessions, after a preview), how much memory a relief freed, a note while the Mac throttles, and "Copy calculation" for the savings figures.
- Mac app: a red disk pill says when the disk is full; "Grown since yesterday" (and the weekly comparison now keeps its older readings); start the free-space history again; load and memory figures use the app's decimal mark; deploys are marked in the performance history.
- `logs --grep --force` (or `--json`, `--debug`) searches for that text instead of reading it as an option; `cost-per-pr` sorts by minutes while a platform has no price; `speed auto on` refuses unknown options and takes `--threshold 08`.
- Docs: the iPhone guide covers jumping to and sharing the error, "Today at a glance", "Live today" and "Lock after".
- Deploy and rollback from the MCP server, VS Code and Raycast work on Koyeb, Railway and Northflank again: project names are looked up, unknown or shared ones are refused, and project/service names are accepted. Re-adding a hook no longer prints its status URL's token; Koyeb and Northflank tokens stay out of curl's environment.
- Docs: AUTOFIX explains where the fix runs (this Mac or the cloud), `deploys autofix engine` and `DEPLOYS_AUTOFIX_ENGINE`.
- Integrations: a segment for the shell prompt and the tmux status line (`integrations/prompt/`): `✗1 ⚙1 ⏳3` from a cache that refreshes in the background, so the prompt never waits. It deploys nothing.
- `deploys tasks export <task>` and `deploys tasks import <file>`: share a Daily Task and its blocks with someone, without an account, routine, token or (unless `--with-repo`) the repo; it comes in off, a block that looks like a secret is refused. In the app: "Share" on a task and "Paste a shared task …".
- Settings > Tasks: the task editor is laid out again in sections (repo, blocks, schedule, Claude); no more cut-off labels, minute picker or weekdays. Fixed the app build (pins and stars read the config folder from the right place).
- German website: guides, blog posts and comparison pages link the German docs pages where there is one (94 links), with German link texts; the German numbers and savings pages are in the sitemap.
- `deploys cost-per-pr`: the build minutes (and cost, with a price set) behind each pull request, the dearest first; the Mac app shows the top five in the Costs sheet.
- Docs: the Raycast extension's README in German (`integrations/raycast/README.de.md`), also on the German website.
- iPhone and iPad: jump to the error line in a build log and share the error with its likely cause, "Lock after" immediately, 1 or 5 minutes, "Today at a glance" over the recent deploys, the Siri shortcut "Live today", and a link to note an idea as a GitHub issue.
- Demo mode now also hides real names in Speed Mode Live (repos, pull request titles, links), Daily Tasks (repos), Free Disk Space (idle folders, file names), Repo Upkeep (untracked file names) and the Claude Code sessions (paths and file names in running commands).
- `deploys pr-lead '#42'`: one pull request's way from opened to merged to live on each project, with the waits between; the Mac app copies it from the command palette.
- Privacy policy: the SwiftBar and xbar plugin is named among the tools that call the `deploys` command line and send nothing to us.
- `deploys dora`: the four DORA metrics (deploy frequency, lead time for changes, change failure rate, time to restore) with their band, from the journal and the pull requests' merge times; the Mac app copies them from the command palette.
- Docs: a guide to the iPhone app (`docs/IPHONE.md`, also in German): connecting it to the Mac, deploying and rolling back with Face ID, notifications, widgets and Siri. The app's Settings link to it ("Help for this app").
- `deploys is-live <commit>|'#42'`: is a commit or pull request live yet, on which projects and since when; in the Mac app type it into the command palette ("Is … live yet?").
- Status page: the README shows how Home Assistant (a REST sensor) and Uptime Kuma (a JSON query monitor) read its `status.json`.
- Integrations: a menu-bar plugin for SwiftBar and xbar (`integrations/swiftbar/`): how many projects failed, build or wait, with links into Deploy Center, for people who use the CLI without the app. It deploys nothing.
- `deploys domains-expiry`: when the registration of each custom domain runs out (RDAP), soonest first, exit 1 within 30 days; in the Mac app under Settings → Platforms, "Domain registrations".
- `deploys env-age`: environment variable names (never values) not changed for 180 days, per project, as a reminder to rotate keys (Vercel); in the Mac app under Settings → Platforms, "Keys to rotate".
- Website: new home page: a new first screen with the download button and a large drawing of the app window, key numbers, and a feature tour with drawn windows (deploy question, speed mode, Claude Code sessions, Daily Tasks, Free Disk Space, weekly report) built in HTML and CSS with made-up projects instead of screenshots; English and German.
- iPhone app: "Open the troubleshooting guide" on a failed build opens the troubleshooting page on the website (in German when the app is German) instead of the Markdown file on GitHub; "Website and help" opens the German site when the app is German.
- `deploys review-queue`: the open pull requests that have a ready preview, newest first, with every preview address (`--markdown` to paste); the Mac app copies it from the command palette. The tests of `stale-previews` no longer reach a real `gh`.
- Mac app: click the e-mail address in the Claude account popover (or under Saved accounts) to copy it.
- Mac app: the Claude account popover says how long until a limit resets ("in 1 d 23 h"), marks the saved account with the most week left, and shows week use from 80 % in orange.
- Website: the top menu stays on one line on mid-size windows.
- Website: the Changelog links in the footers go to the changelog page on the site instead of GitHub.
- Website: every German blog post names the German feed (one did not), and its title says it is the German one.
- Mac app: "Deploy this one first" in the queue and a fixed "first of its repo"; "Save as deploy group"; a dot for commits new since you last looked; own symbol per project; a note when a build took much longer than usual; "i" peeks at a row; "What goes live next"; a 14-day line of waiting PRs; migration files open in the repo; how far a staging branch is ahead; health score says what raises it; a "nothing older than 7 days" goal and all idle projects, clickable; the old-changes reminder separates failed builds and a click shows that list (`is:stale`).
- Mac app, list: search for `pr:123`, `is:pinned`, `is:auto`, `is:migration`, `has:note`, `color:red`, `branch:dev`; a "Migrations" chip, and the chip line hides when there is nothing to filter; tabs show only what waits (totals in the tooltip); the risk chip names its reason; repo groups and the "for N days" tooltip say how long it waits; "today … live" leads to the waiting projects; named selections, the ticked names behind "N ticked", the time the queue still needs, Markdown with pull request links.
- Mac app: a time line above each day of the history and the pull requests of each deploy; the week as a picture "PRs live"; builds and their usual minutes per project in the costs, what bundling saved, a dashed month forecast; "Why more expensive?" hands the dearest projects to Claude; the guard's last run says what a re-connected project would have built; the report filtered by GitHub owner and saved as PDF each week or month into a folder (off until switched on).
- Mac app: the deploy question shows the waiting pull requests, keeps your own "before deploying" list per project and offers "Tonight at 18:00" (`deploys deploy-at`); "Deploy up to this commit" is in the commit's menu (it asks first); the variables note opens Vercel's variables page and copies the names; waiting rows name speed mode and get a button to the rule, window or key behind the wait; the palette counts what it ticks and can clear "Recent".
- Mac app: idle folders say when they are the sources of a project.
- Mac app: search field over all settings; the project menu opens the local folder, Terminal or Claude there (Repo Upkeep too); left-behind work can be handed to Claude; "What's new" has "Try it"; a fourth first-start step sets up the autopilot; background jobs show their last output and error; a one-time note when the app's language differs from the Mac's.
- Providers: Firebase rolls forward only to a version that was live before, never a preview channel's; Deno Deploy redeploys only the production branch (`branches` in `deno.json`); Fly.io apps and Railway services with nothing to restart are not deployable; Vercel and Render say `none` for a project without deploys; a broken `cloudflare.json` is kept as `.bak`; `--debug` traces every host; doctors count a `<KEY>_CMD`; `amplify off --all` without an app is a usage error.
- Tasks: every Claude account saved in Deploy Center is used; one routine with its token serves all of them, whoever is signed in. A routine without token waits and is tried again instead of failing, Settings › Tasks offers “Get the token …” for it, accounts show their saved names, and “Set up this account …” opens the form in a sheet.
- Autofix runs on this Mac by default (`deploys autofix engine local|cloud`). The script checks out the repo, lets the local `claude` fix the build (restricted, payload on stdin), and pushes and opens the PR itself on `claude/autofix-<project>-<sha7>`. The run is detached and records its step and end; the app shows "Claude on this Mac for X · step" only while its process lives, and "Ended without a PR · <cause>" after. A cloud hand-over that opened no PR is taken over at once. It waits while memory or swap is tight.
- Website: the German guides, blog posts and comparisons have a German footer that links the German guides first; `check-site.py` flags a German page with the English footer.
- History and report: dates follow the app’s language, release notes have German headings, PR numbers open GitHub, a log search hit opens the log at that line, the Today widget marks partial PR figures, the report counts every skipped build of the period, PDF pages break between rows.
- Costs: forecast and budget light use the header’s month estimate, over-budget projects always show, USD/EUR covers the whole sheet, it scrolls, rows have a budget button. Money follows the app’s language; the savings line says its age; the summary reads “17 of 56 projects waiting · 46 merged PRs not live”.
- History: the monthly archives are read again (older entries, quarterly report, streaks, idle projects, health score), in the background. A … button per row, filters rest while figures show, weekly goals can be typed, the health score shows all projects with their points.
- `deploys codex`: OpenAI Codex reads the new commits of each repo (read-only, on a temporary worktree) and lists bugs with file, line and severity; `deploys codex last` shows the result, `deploys codex schedule on` runs it every morning. It fixes and deploys nothing.
- `deploys bugscan`: OpenAI Codex reads the new commits of each repo (read-only, on a temporary worktree) and lists bugs with file, line and severity; `deploys bugscan last` shows the result, `deploys bugscan schedule on` runs it every morning. It fixes and deploys nothing.
- Fixes: `deploys forecast` no longer stops with "budget_spent: command not found"; `deploys unlock` without a project shows its usage line instead of "unbound variable".
- Docs: the German security model lists the same exceptions as the English one (PR conflicts, rescue, tasks, scheduled deploys, autoship, speed mode, auto-merge); German pages for uninstall, autofix, troubleshooting, sessions, disk clearing and the nightly check catch up; German pages link German twins; `ZAHLEN.md` and `ERSPARNIS.md` are on the German website; the guard docs name every host it covers.
- Integrations: MCP tools `deploys_why`, `deploys_speed_status` and `deploys_disk`; Alfred shows how long a project waits and sorts by it; the status page can list what was recently shipped (`"shipped": true`); the ship-reviewer agent notes its verdict in the history.
- `deploys stale-previews`: previews whose pull request is merged or closed, or untouched for 14 days, as candidates to tidy up (deletes nothing); in the Mac app under Settings → Platforms. `deploys preview-links` no longer shifts its columns for a preview without a pull request.
- Website: on German pages the logo and the first breadcrumb go to the German home page (`/de/`) instead of the English one, and German integration pages have a breadcrumb to the German integrations overview.
- Reports: `morning` starts with up to three things for you (failed builds, permission questions, work only on this Mac, waiting projects), `digest` lists what changed per project, `sessions --summary` counts today's cloud sessions up to live, and `desktop-sessions close` notes in the history what each session brought.
- Website: the 404 page has a German part with links to the German pages, and on a German address its "did you mean" suggestion prefers a German page and asks in German.
- `deploys wrapped`: the year in deploys from the journal (how many, the busiest day, the fastest build, the longest run without a failure); the Mac app copies it from the journal's Markdown menu.
- Website: the German docs pages have a search box, the docs search finds German docs pages and ranks pages in your language first, the search messages are German on German pages, and the German guides and blog overviews have the search box too.
- `deploys preview-links`: the preview address of every project in one list; `--pr 42` for that pull request across every project, `--markdown` to paste it. The Mac app copies the list from the command palette (⌘K, "Copy preview links").
- Website: empty table header cells on the comparison pages are plain cells now, and links in docs table headers are underlined; `README.de.md` links the German docs and integration pages instead of the English ones.
- `deploys star <project>`: favourites that come first in `changed`, `plan` and `deploy-changed` (`--starred` for only them); the Mac app pins starred projects to the top and stars what you pin there.
- `changed` and `idle` go by when the live deploy was made (`liveAt`, now read on Render, Netlify, Cloudflare, Amplify, Coolify and DigitalOcean), not by a newer failed attempt.
- Guard: `autodeploy allow` refuses Netlify again (switching it on there only removes the build hook; the ignore rule in netlify.toml still skips pushes), so an allowance never does nothing.
- Contributors: `scripts/precheck.sh` also runs the workflow, script-flag, build and missing-text checks; the personal-data check finds a home folder at the end of a path and an address next to an allowed one; the bash 3.2 and secrets checks see `declare -g`, `${x:0:-1}`, headers on continuation lines or in variables and `wget --header`; the site checks follow `srcset`; several tests no longer depend on the hour, the day or a real `launchctl`.
- Speed mode: repos whose pull requests wait longest go to the workers first; one notification says what was merged, started and left when the backlog is worked off or speed is switched off; `speed deploy-now` ships what waits without a merge first; `prs-usage` shows Claude runs and tokens of the conflict fixes per repo.
- Website: better accessibility found with axe: links in running text on the home page are underlined, the orange "soon" tag and the docs download button have enough contrast, landmarks have names of their own, German docs pages name their tables and code blocks in German, and empty table headers are no longer headers.
- Website: the integrations on the home page link to their docs pages, and the Alfred line no longer claims it deploys (it is read-only).
- CLI: `scan start --findings` without a check id is a wrong call instead of a scan without the findings; `disk dupes` names `--clone [--yes]` in its usage line. The text check compares interpolations at any depth and says how many `L(…)` calls it cannot read.
- `deploys repo-match`: which of your GitHub repos a project without a Git source most likely deploys from, by name (`--all` for every such project); the Mac app's "Link … to a repo" sheet shows the best matches as buttons.
- Website: `llms.txt` lists every docs page (36 were missing: the CLI reference, troubleshooting, the newer hosts, the integrations) and the German docs; the sitemap has the 15 German docs pages that were missing.
- `deploys since`: what happened since you last looked (deploys, failures, rollbacks, notes, what fails now), offline from the journal; `--peek` looks without moving the mark. The Mac app says it once as a toast when you come back after 8 hours.
- Website: German docs pages for getting started, installing the CLI and deploying from CI (`/de/docs/getting-started/`, `/de/docs/install-cli/`, `/de/docs/ci/`), from `README.de.md` and the new `README-CLI.de.md` and `examples/README.de.md`.
- `deploys eta`: how long the waiting deploys take, one after the other and all at once, from each project's median build time in the journal. The Mac app's "Put this live now?" question says it too ("about 4 min when they build at once").
- Docs: German pages for the Claude Code plugin and the MCP server (`/de/docs/integrations/claude-code/`, `/de/docs/integrations/mcp/`). The MCP tool table lists `deploys_desktop_archive` once instead of twice.
- Daily Tasks presets: four ready-made ones (maintenance, quality, release prep, hardening), each a few templates with a time and a model. `deploys tasks presets` lists them, `deploys tasks add <repo> --preset <id>` makes a task from one; the Daily Tasks window has a "Ready-made" menu next to "New preset …".
- CLI: `deploys now` shows what waits, fails, speed mode and disk at one look; `changed --why` says why each project waits and how to move it on; `plan` names the command for what it leaves out.
- CLI: `--only-green-risk` on `deploy-changed` and `plan`; `deploy <p> --ref <branch>`; `watch --notify` and `--then <command>`; `notes --format slack|markdown|html` grouped by kind; more than one daily deploy with `schedule daily --name`.
- Hooks get `DEPLOYS_TARGET` (production or preview); `deploys deploy <Tab>` offers waiting projects first (zsh, fish).
- Docs: German pages for the daily summary (notify), the status page and the agent digest.
- `deploys setup`: a first-run checklist in seven steps (tools, a platform, auto-deploy off, the guard, a deploy by hand, a deploy window, a daily deploy), each open step with its command. The Mac app shows it under Settings → Help → Setting up.
- Docs: German pages for the GitHub Action and the VS Code extension (`/de/docs/integrations/action/`, `/de/docs/integrations/vscode/`).
- Daily Tasks templates: ten ready-made prompt blocks (dependency updates, flaky tests, docs that follow the code, changelog, security, speed, accessibility, dead code, translations, CI) in English and German. `deploys tasks templates` lists them, `deploys tasks template add <id>… | --all` copies them in; in the app, Settings → Tasks → Prompt blocks has "Add from a template".
- Docs: German pages for the pre-push hook, the vercel shim, status badges, Alfred and the Docker image (`/de/docs/integrations/…`); folder links on German docs pages go to the German page when there is one.
- Website: page titles and descriptions that search results would cut are shorter; the Alfred and vercel shim docs pages get a proper title and summary.
- `deploys why <project>`: one answer to "why is this not live?": observer mode, ignore, snooze, lock and limit, the deploy window, a failed newest deploy, nothing new, a hold rule, each with the command that clears it. The Mac app's details show what holds a project back, with a copy button for each command.
- `deploys pin`: remember a known-good commit per project (`pin <p> --live` or `pin <p> <sha>`); `rollback --dry-run` and the Mac app's rollback question name it, the row menu has "Remember the live commit as known good", and `pin restore <p> --yes` goes back to it (a rollback to its deploy, or a build of that commit).
- Koyeb: a service that never had a deployment is no longer offered for a deploy, since a redeploy needs one.
- Website: German versions of the Ignored Build Step guide, "Ignored Build Step or auto-deploy off", the agents build bill post and the Claude Code page; German pages link them, and the German guides overview lists the 15 German guides it was missing.
- Autofix: a row no longer says "Claude is working on it" forever. After 30 minutes without a PR it says "no PR yet · see the session", and when the routine's newest sessions all ended without a PR (`autofix status --json` → `health`), rows warn "Autofix has opened no PR since … · check the routine" instead.
- Mac app: dates, weekdays and chart labels follow the app language; counts read "1 waits", "1 conflict", "1 build" in the widgets, palette, costs and disk lists; icon buttons in the disk views have VoiceOver labels; the tasks token watch ends with the sheet; the repeat of a neutral failure note reads "A deploy still needs a look"; the journal, PR list and cache writes do less work and keep their order. iPhone: German Shortcuts titles and error texts.
- Website: an English privacy policy at `/privacy.html` (a translation of the German Datenschutzerklärung); English pages, the docs and the iPhone app in English link it.
- CLI: `secrets` no longer flags e-mail addresses or long lines; a Claude question that went out and got no answer is not sent again; `deploy-changed --when-green` skips a project when the window closed while it waited; `certs` asks six hosts at once; `logs web foo` says the count must be a number; locks take names with spaces; `schedule every` takes `--wait-for-window`; `rollback`/`cancel` keep `--json` and `--force`; GitLab details name a failed compare.
- Fixes: the MCP server's message question names the session's folder for a session id too; the Claude Code failure note no longer reads here-document text (for python or a file) as a deploy command.
- Raycast: "Deploy All Changed" starts only the projects you confirmed (`--only` for each), so a push in between no longer adds one; Raycast and the editor add-on no longer report a finished deploy as timed out when a helper of vercel or gh keeps running; Alfred's plan filter reuses its answer for a minute instead of asking every host at each key press; MCP and integrations READMEs list session control, the archive tool, all Raycast commands and the vercel shim.
- Mac app: the menu bar dot turns grey for outdated performance figures; saved Claude accounts say how much of the week is used; writing a deploy window time as "9:00" no longer counts as loosening the window.
- iPhone app: tap the numbers or an outage to get there; hide a project until tomorrow; choose which notifications you get; Vercel dashboard link; share release notes; whole build log; team id check; unread histories are said.
- Widgets: lock screen widgets mark old data and no longer cut off a sentence; no "nothing failed" from old or partial data; readable colours, VoiceOver words for the counts, the next deploy as an inline widget, German widget settings.
- iPhone app: rollbacks are followed after the app was closed; a held-back app reads the state before giving up; newest commits past 250; PRs counted per branch; deploy links wait for the project or say it was not found; Vercel shows "Git connected".
- Daily Tasks: every preset, prompt block and repo now shows its full prompts (magnifier button, click on a column head, "What Claude gets" in the preset editor, copy all); a badge shows which preset a repo follows; repos carry their site logo or a coloured letter.
- Integrations: Claude Code rollback questions name the target; the Docker scheduler no longer repeats daily jobs after a restart; German digest and badges; removed projects lose their badges; accessible status page history; fixes in the push reminder, perf gate, watch, action comment and Alfred.
- Tests run with their own HOME, without this shell's tokens and with harmless stand-ins for `vercel`, `gh`, `security` and `launchctl`, also when a suite is started alone; fewer fixed waits.
- Disk: `disk history reset` starts the free-space history (and its forecast) again; `disk free` takes `--dry-run` and `--top <n>`; the notification of the automatic run names the biggest things it freed, in German too.
- Mac app: "Build again" in the log of a failed preview builds the preview again, with its commit and cache choice, instead of going live; removing a project in the deploy question no longer moves Return onto "Go live"; questions that switch on speed mode, automatic deploys or merging, clear the Mac or remove an account have Cancel as the Return default; one unknown entry no longer empties the list of paused processes or the relief history; an API key pasted with a space can be saved.
- Hosts: "not found" is only said when the platform said so (a network or login problem is named); why a key could not be read is shown; a broken `RENDER_API_KEY(_CMD)` no longer falls back to the old keychain key; a new Vercel token forgets the old team; `vercel list` names GitLab repos; two Koyeb or Northflank services of one name are never picked at random; Deno, Heroku, Koyeb and GitHub Pages report auto-deploy as unknown; DigitalOcean checks tokens with the apps list; GitHub Pages checks the token and `add` against the repo.
- Render: `autodeploy-on --all` only switches on what Deploy Center had switched off, restores "after CI checks pass", and forgets the switched-off time (Vercel too); the state files of Render, Coolify, Amplify, Netlify, Cloudflare and `vercel map` are written one at a time and atomically.
- Disk: `disk apps trash` moves apps again (every app counted as running, because the check saw its own search); old dependency folders are each checked against the clean root they are in, and those of a nested repo are left to that repo; logs and Mail copies are deleted only after the same safety check as every other step (no links, no `..`).
- Providers: a deploy hook added with `--allow-private` keeps that and can be started; a broken `ghpages.json` or `coolify.json` is no longer overwritten; Coolify no longer stays pinned to an old commit when the deploy answer is not JSON; a failed Cloudflare switch puts the old setting back and frees the lock; request bodies of Netlify and Cloudflare are no longer command-line arguments; ids and account ids are checked before they go into an API path; `vercel map` writes under the lock and says when it could not save.
- Mac app: German Siri and Shortcuts phrases; the footer says how much of the Claude week is used and no longer shows the e-mail address; the nightly check names failed repos and shows a run in progress; the Vercel token for the iPhone can be removed (with Undo).
- CLI: after a crash cut the journal's last line, the next entry links to it again (`journal verify` no longer reports a break); error messages leave the query of signed URLs out; `repos rescue --auto --yes` is refused in observer mode like `rescue --yes`; `deploy --timeout` is checked before the build starts; `details` survives a failing check-runs call; cron lines for intervals over an hour are valid; `autofix set-token` refuses tokens the fire step would refuse; a crashed rescue's temporary git index is cleaned up.
- A second rollback no longer brings the broken deploy back (Cloudflare Pages, Coolify, Amplify, Heroku, Firebase, Railway, DigitalOcean, Render); Render service lookups that fail stop the command; a Vercel start is not repeated because this Mac's clock runs ahead; Deno Deploy asks for the newest deploys first.
- Mac app settings: commas can be typed in rule fields and rules can be reordered; the deploy window takes "9:00" and edits holiday dates; added team repos can be removed; the auto-deploy switch says why it is grey; Repo Upkeep shows local times, names each state and resets its switch on failure.
- Mac app: outdated performance figures show grey; the performance panel scrolls on small screens; its history, cooling and relief lists are read in the background; a Docker stack in use says "Stop anyway"; the guard's last run says "3 matches".
- Mac app, speed mode: the capsule reads "21 open · 0 merged/h", names why nothing gets through and stays clickable; an unreadable status says so; the live window reads only new journal lines in the background, counts the whole day and moves on at midnight.
- Mac app, settings: an unreadable schedule or job list says so with "Try again" instead of "Off" or endless loading; the switching job shows a spinner; Claude status says "checking" before it knows; autofix hand-overs show "10 of N" and the error.
- Mac app, session control: notices due during a pause or quiet hours come afterwards; one key warning for "send to all", its text kept as a draft; ⌘↩ sends; one Notifications menu; filter reset on an empty list; feedback on top; "1 h 59 min" and days.
- Mac app, scheduled tasks: "Also after a failed deploy" is stored only on Save; tasks can be imported (preview, switched off, nothing overwritten); Cancel keeps a block's text as a draft; off-grid minutes show; waiting for a token can be cancelled; Save says what is missing.
- Mac app, sessions: ending or archiving finished Claude sessions says what happened or why it failed; finished sessions in the menu open in Claude; cloud sessions have filter chips, plural words and a visible remove button with Undo.
- Mac app, disk space: undo for duplicates, large files and apps; long scans can be cancelled and say when they are done; a running app is marked and cannot go to the Trash before you quit it; large files have a search and "longest untouched first"; old worktrees open to show their folders; sections scan only when you scroll to them; the Trash details and the folder map are much faster.
- Mac app, disk space: sizes follow the app's language and count like the Finder (1 GB = 1,000,000,000 bytes, so free space reads higher than before; the CLI still prints GiB); "at least"/"old" instead of symbols; failed steps are counted and named; checks show "7 of 20"; git packs say "Compact", not "Delete"; a volume delete shows progress; idle folders list every path on request; VoiceOver names the arrows, buttons and tree folders.
- Mac app, disk space: after deleting a category only that one is checked again; the merged worktrees switch is remembered and locked while checking; moving a folder to the Trash on the map shrinks the folders above it; messages show once, next to where you clicked; large files and apps keep their own messages; a file without a known date says "unknown" instead of "never opened".
- Mac app, disk space: an error from deleting or freeing no longer vanishes with the next measurement and shows at the disk button too (an outdated plan opens the confirmation again); a failed auto-clean switch or days choice goes back; an unreadable Trash says so; partly moved idle folders and duplicates are reported.
- Evening report: a missing merge count says “not read” instead of 0, and changing the time no longer runs a command per keystroke. The week comparison counts deploys like the digest and report, shows build cost of both weeks in dollars and stays neutral without values. The health score updates after deploys, a failure trigger whose start fails is no longer paused for 6 hours, and the disk card stops rereading its file.
- MCP server: the archive and message questions name the sessions; `deploys_status` with a project applies its other filters; the rollback preview counts Render's deactivated deploys as earlier live ones; a broken archive queue no longer breaks the session list; the README describes `deploys_desktop_archive`.
- Raycast: a second trigger no longer starts a second deploy, rollback or stop; the started build is followed until live or failed; the deploy question names the commit; Deploy All reports what differs from the confirmed list; the menu bar counts running builds and opens the clicked project; rollback preview for failed projects, Open Compare, Show in Deploy Center for idle projects and certificates; guard status keeps showing the deploy freeze; timeline in local time.
- Netlify has `autodeploy-on`; Netlify, Coolify, DigitalOcean, Amplify and Cloudflare take `autodeploy-on --all` (only what Deploy Center switched off) and `--dry-run`; `doctor` checks the Render key and gives every host `keySource`, `keyOk` and `error`.
- Mac app: pull request, nightly leak, guard and left-behind-work notifications held back by quiet hours or a Focus now arrive later instead of getting lost; one failing repository no longer silences the others; a failed poll, scan or Claude account action says so; "Relieve the Mac" in Shortcuts counts only what worked.
- Building and releasing: `release.sh --finish` completes appcast, cask and formula after a public release, resumes a waiting notarization, never overwrites a release it cannot read as a draft, requires the Shortcuts metadata and writes the file size; `build.sh` ships only the MCP server's production packages, builds app and widgets at once, shares module and Sparkle caches, and `--fast` skips optimizing; the appcast is sorted by version; docs tables and code blocks have names screen readers can tell apart.
- Watching a restart is stricter: Heroku waits for new dynos, Fly.io restarts one machine at a time and follows all of them (a crashed machine is failed); Railway reads are retried, `RAILWAY_ENVIRONMENT` picks the environment and a cut-off list is said; a Vercel rollback is "building" until production has moved; `cancel` and `rollback` answer `{id, state, phase}`; a hook's `queued` and `canceled` stay what they are.
- Editor add-on (VS Code, Cursor, Windsurf): a second deploy or rollback of the same project no longer starts twice; the rollback dialog names its target and the build is followed until live; starts may take 5 minutes; following a build reads only the states and says when the result is not known; journal and outage times in local time; platform names, translated status bar entries, an outage list on click, and "Open site" and "Show log" under Waiting.
- Mac app: a `perf.json` with a typo is no longer overwritten; "Pick these" adds only the apps shown; picked apps that are not running show their name and can be removed; an API key typed for one host no longer stays in the form of another; Return saves an account; the routine token field keeps its text when saving fails.
- Website (German): 13 more guides in German (Vercel build costs and queue, Autofix, deploy hooks, GitHub Actions, Cloudflare, Coolify, DigitalOcean, Amplify, build bill forecast, bot previews), with hreflang links and sitemap entries.
- Speed mode: a repo's first clone runs in the background, so a very large repo no longer holds up the whole round (other repos merge meanwhile; small repos are cloned at once as before). `speed status` and the app's live window show what each job does right now (pull request, step, how long), mark steps over 20 minutes as "stuck?" and list background clones.
- iPhone app: Render cron jobs no longer show as waiting (with thousands of commits); they run the newest commit on their next schedule, as on the Mac.
- Mac app, security: error messages from the script are masked before they show; demo mode also covers Claude account names, repo upkeep, pull request dialog and notifications, watched repos and session titles; turning iPhone linking off reports a failed iCloud Keychain delete.
- iPhone app: version 1.1, so new builds reach TestFlight again (App Store Connect takes no new builds for the approved 1.0).
- Docs: SECURITY lists the DigitalOcean spec folder, deploy-at, autoship and prepare with their switches, and a section on what can change code or branches; the release guide says how to resume a published release (`--publish-only --force-republish`); the man page shows the flags of clean, disk idle, desktop-sessions, control history and perf install.
- MCP server: `deploys_list` takes `repo` to find the projects that deploy from a repository.
- Docs (German): local session thresholds, figures, stopped sessions and the auto-archive warning; the performance gate, hook, Docker, settings and test-browser parts; the automatic rescue limits. The German pages are summaries where marked and point to the English page for the rest.
- MCP server: `deploys_logs` takes `grep` to show only the matching lines.
- Docs: CONTRIBUTING and AGENTS name `scripts/ci-local.sh` as the gate (GitHub Actions is off); the Sparkle key export and the appcast resume steps are written; the speed mode, troubleshooting, glossary, auto-deploy and calendar import (`deploys freeze import`) pages match the code.
- Docs: SECURITY, the security model, FAQ, README and UNINSTALL now list every launchd job with its off command, the PR upkeep and speed-mode deploys, Claude accounts (`claude-profiles/`), the status-page and hook status requests, and how to remove the perf hook by hand; `scripts/bump.sh` rewrites the manual page.
- MCP server: `deploys_history` takes `failed` to show only the failed deploys.
- Website: the privacy notice, the home page FAQ (JSON-LD too), llms.txt, the press text and the Claude Code page now say what Claude sees in PR upkeep, speed mode, bug scans and tasks, which hosts are opt-in, and where Claude accounts are stored; missing guides, comparisons and posts listed; table headers and German meta descriptions fixed.
- `deploys window <typo>` is a wrong call (exit 2) instead of silently showing the state of now.
- CLI: tab completion knows the missing subcommands and flags, the short overview names `prs` and `repos`, and only database migrations make a diff red (a very large one is yellow).
- Fewer things stopped or lost by mistake: check runs are judged by the CPU of the whole process tree, visible test browsers, `xcodebuild`, long-command servers you restarted, reused branch names and sessions that cannot be read are respected, a red state from before a gap is forgotten, Docker calls time out and skip missing containers, port ranges count; `deploy-at` asks for `platform:name` when ambiguous and tells you when nothing started; `speed on` waits for a merge or deploy under way; `tasks` edits take the same lock as sends.
- Tab completion offers the new flags (`history --failed`, `logs --grep`, `open --repo`, `list --repo`, `outages --open`), `window next` and `window test`, and no longer `history --days --limit`, which never existed.
- Security: the MCP server, VS Code, Raycast and iPhone log maskers catch more webhook URLs and passphrases (iPhone also more token formats), and editor logs are masked before lines are cut; the vercel shim hands no token to `vercel build` and `vercel dev`; a group-readable session inbox file is ignored; with "Unlock on open" the Live Activity shows no domain.
- Disk: `disk backups` lists the copies made before a removal (size, age) and moves named ones to the Trash; `disk large trash` and `disk apps trash` move listed files and apps there (`--yes`, never while in use; `disk putback` brings them back).
- CLI: a living run keeps its lock however long it takes (autofix, scans, repo clones, `repos`); a failed journal backup stops `journal restore`; a half clone or a reused process number no longer blocks a scan or check.
- Deploy menu → "Daily Tasks …" (⇧⌘T): the tasks as a grid, repo by prompt block. One click switches a block on or off for a repo; presets (a named set of blocks with a model and a time) go to several repos at once, staggered by 30 minutes. A banner says when nothing is sent because the signed-in Claude account has no routine.
- `deploys <command> --help` works for `calendar`, `changelog`, `checklist`, `lint` and `whatsnew` too.
- CLI: faster reads: `secrets`, `risk`, watched repos, Claude accounts, CI in `health`, certificates in `domains` and the session files are asked together or only for the project; `prs` keeps the Claude account for a minute.
- Security: secrets are masked in more places of the local check (commit status, commit message, Claude's prompt); an unattended conflict fix no longer commits files Claude left behind; observer mode refuses `prs check off`, `prs check auto --yes` and `repos rescue --yes`; rescue also checks unpushed commits and database addresses on any host; `disk clear trash` never empties other volumes; signed URLs and log payloads stay out of the process list; temporary key files go on Ctrl-C; the app and releases take only tracked files.
- CLI: failed reads are said, not shown as empty (comparisons, open PRs, triggers, `logs --follow`); a GitHub rate limit is not a wrong key; "waiting since" never starts before the live commit; a bad routine or AI address stops only what uses it.
- MCP server: `deploys_flaky` gives agents `deploys flaky` (read-only).
- Mac app, speed and robustness: rules file and journal summaries are read off the main thread; site paths are checked at once and the page text is retried before a warning; certificates are checked daily; the widget file is written off the main thread; the output of other programs is capped; a newly installed CLI is found by "check again".
- Mac app, main window: "Details" opens the build log; a failed access check is a banner over the lists; "Nothing waits" says when not everything is loaded; Back from "Connect again"; repo links can be changed or removed; folded groups drop the highlight; Tab leaves the search field normally; a click moves the highlight; copy commands say what happened; "Check the site now" shows that it runs; untick a repo group; Run in Terminal for gh and Claude login; a button to connect from the first start; the quick filters share the summary line and the savings band starts folded; a one-time note when the app speaks another language than the Mac.
- Mac app, confirm sheet, log and rows: cost note, marks and Return follow the projects still on the list, which is shown in full; migrations link the changes of every project; the build log keeps following past its line limit without losing the selection, has "Build again …", ⌘= and ⌘0; runtime-version risk in German; no tick boxes in observer mode; long names stay on one line; times over an hour as h:mm:ss; commits and PRs can be copied; an ended auto-deploy allowance disappears on time.
- Mac app, filters and search: one-off closed dates show as dates and are read in the window's time zone; a failed freeze check keeps the last answer; the Failed and Waiting chips count what they filter; several search words all have to match in any order; dropping the oldest saved search has an Undo; the palette runs the line under the pointer.
- Mac app, windows and menu bar: actions that open a new main window are carried out; the menu bar reuses the open window; deploycenter://journal opens the history; switched-off platforms are left out of the menu; "first-start guide again" opens it; a notification opens a window without a menu bar; only the main and project windows count as "in front"; update failures are shown in words, also in the menu bar; "Show all" has an Undo; "Install anyway" keeps the offer when you keep the deploys running.
- Mac app, nothing lost: ticks survive a start from the cached list; followed deploys wait for their list and old ones still reach the journal; a failed row clears once the same project was built successfully elsewhere; "Cancel all" and the rollback countdown are not shown late; error notes stay until closed; an unreadable budget keeps the old one; the first start says when auto-deploy could not be turned off; a slow platform no longer holds up the other one.
- Mac app, live actions: "Try the failed again" and the retry arrow repeat what failed (a preview stays a preview, a rollback asks as a rollback, commit, cache and reason are kept); migration and name questions come once for the whole run before anything starts; a Vercel rollback says it cannot be cancelled and shows "Rolled back"; observer mode offers no rollback countdown, fix or auto-deploy switch; a closed deploy window offers "Deploy anyway" with a reason; "Preview instead" says how many projects it covers.
- CLI: `jobs` shows each job's last output and error, `agenda` the repeating jobs and the evening report, `failing`/`overdue` skip ignored projects (`failing --all`), `after-hours --project`, `trend` says what it hides, `env-check` reads Go, Rust, PHP and Java (exit 3 when incomplete), `compare` asks in parallel, `merges` uses one call a day, `worktree-deps` clones workspace folders, `besttime` handles clock changes.
- CLI: project `.mcp.json` servers in `perf mcp`, `--days` checked there and in `agenda`, load-guard notifications in one language, `waiting --out` atomic, `shipped` takes the last PR number and `platform:name`, cut-off speed rounds keep their attempts, `control unsend` cannot swallow a new message, the evening report starts at real midnight.
- CLI: `prs` honors a reported conflict FAIL and binary conflicts, works through a partial list, matches deny whatever the case and pushes nothing while `claude agents` is silent; `repos` counts a merge only into the default branch.
- MCP server: `deploys_window` gives agents `deploys window next` (read-only).
- CLI: `preview` says "unknown" when commits or rules cannot be read; a mistyped `--only`/`--exclude` is refused; `rollback <p> <id>` goes to that deploy; group runs check locks first and pass `--force` on.
- CLI: `verify` rolls nothing back while this Mac is offline; `schedule skip` counts for `every` too; `plan` takes the deploy-changed filters.
- MCP server: `deploys_outages` gives agents `deploys outages` (read-only).
- Left-behind work: stashes, other branches and repos without a remote are listed; the rescue also refuses `*.env`, service-account and keystore files and quoted `apiKey:`-style values, shows why a push failed, warns on unknown visibility and treats `perRun`/`perDay` 0 as no limit. Folders are scanned in parallel.
- Disk: the free-space trend no longer warns after a cleanup; installers count from arrival and never inside git repos, app leftovers stay when Spotlight fails, unreadable Mail downloads are reported; the map lists the biggest files and marks timeouts; dupes cache hashes and can become APFS clones (`dupes --clone`); date suffixes are no checkpoints and hard links no duplicates; `disk putback` restores what went to the Trash.
- Disk cleanup looks again before it deletes (projects and worktrees with a running process, caches of running apps, compress only still-idle projects, wt-deps), reports failures with exit 1, removes its temp files and jobs on Ctrl-C, takes over a stale lock, survives a broken report cache, lists what `clean` would delete, measures free space on a root that exists and rejects unknown `clean schedule on` arguments.
- Mac app: session search `failed>N`; history by 7 or 30 days with a total and Copy as Markdown; a note while notifications are quiet; Copy in ⌘/.
- Mac app, sessions: the window has a History button (ended sessions per folder) and shows failed tool calls; quiet hours for session notifications in Settings; the "Mac load" widget names stuck, asking and waiting sessions.
- CLI: a damaged settings file (project locks, watched repos, groups, `prs.json`, local-sessions, autofix limits, skipped days, allowances, wake state) is named and left as it is, never replaced by defaults; damaged project locks close instead of opening, and with a damaged `ignored.json` nothing is deployed.
- Fewer things stopped or lost by mistake: check runs are judged by the CPU of the whole process tree; visible test browsers, `xcodebuild`, restarted long-command servers, reused branch names and unreadable sessions are respected; an old red state is forgotten; Docker calls time out; port ranges count; `deploy-at` asks for `platform:name` when ambiguous; `speed on` waits for a merge or deploy under way; `tasks` edits lock like sends.
- MCP server: `deploys_failing` gives agents `deploys failing` (read-only).
- MCP server: `deploys_env_check` gives agents `deploys env-check <project>` (read-only).
- CLI: `control history --days N`, `--csv` and a total line under `--summary`; `control list --failed`; `shortcuts --markdown`.
- CLI: a damaged `oncall.json`, `owners.json`, `team-budgets.json` or `snoozed.json` is no longer overwritten; `oncall clear` keeps a copy; `settings export` carries slo, oncall, zones, merges, prs, speed and disk settings and `lint` checks more files; `perf install --yes` without flags keeps what was on.
- MCP server: `deploys_waiting` gives agents `deploys waiting` (read-only).
- Disk cleanup keeps more: scratch patterns with spaces are never split, scratch folders with open work, a stash or a `.env` anywhere inside stay, `dist`/`build`/`out`/`target` are only dropped next to a file that builds them, tags are compared by object, notes and reflog-only commits are bundled, idle folders check every nested repository, git repacking keeps unreachable objects and sharing history stops the lender from pruning.
- `deploys outages --open`: only the outages that still last.
- `deploys list --repo <owner/repo>`: the projects that deploy from that repository.
- `deploys open <project> --repo`: the page of the repository the project deploys from.
- Disk cleanup no longer loses work in Claude worktrees: ignored files are copied before anything changes, changes come back when the removal fails, the shared stash list is not touched by position, a failing `lsof`, a broken session file, an open session or a fresh change deep inside keeps the worktree, and sizes add up over every `du` run.
- `deploys logs <project> --grep <text>`: only the log lines with that text.
- `deploys history <project> --failed`: only the failed deploys.
- Website: the German home page `/de/` is now a full translation of the English one (all sections, FAQ, table, JSON-LD), linked to it with hreflang and a language link in both navigation bars; the animation and copy buttons speak German there.
- CLI: `deploys shortcuts [<word>]` prints the Mac app's keyboard shortcuts per window, read from the list behind ⌘/.
- `deploys window next [--json]`: when the deploy window closes or opens next.
- Website: the home page explains everything Deploy Center does today: an overview of its six jobs, new sections for pull request upkeep (speed mode, saved Claude accounts, stranded work) and Mac health (Claude Code sessions window, performance guard, disk), plus bug scan, tasks, freeze calendar, secrets check, Live Activities and more notification channels. Five broken German links and 23 sitemap entries without a page are fixed.
- Codex findings beyond the CLI: `deploys morning` has a line with the newest `deploys codex` scan, the MCP server a read-only tool `deploys_codex_last`, and `deploys codex fix <n>` hands finding <n> to autofix (local or cloud engine), which opens a fix PR (`--preview` shows what would go out). `deploys codex last` numbers the findings. With the cloud engine, paste the routine prompt (`deploys autofix prompt`) again.

## 0.17.1 - 2026-12-13

- Speed mode: when a normal pull request pass holds the lock, status shows it and `deploys speed kick` (or Start now in the live window) ends that pass and starts the speed job; `speed on` does this by itself. Switching on and off is noted in the journal.
- Mac app, speed window: "Loading …" until the status arrives and "Speed mode is starting …" with a spinner after a start; the status follows right after a button press.
- Mac app, Claude accounts: a name or an e-mail adds an account; each saved account has Sign in again and Remove; an entry signed in to the same account as another gets a hint.

- Website: the deploy queue guide names `deploys waiting`, the check-before-deploy guide names `deploys preview`, both in English and German; the sitemap no longer lists 12 German pages twice.
- Docs: saved Claude accounts for pull request upkeep (`deploys prs claude accounts|add|use|login|remove`) are described in English and German.
- Website: the guide to comparing production and preview variables explains `deploys env-check` and is now also in German (`/de/anleitungen/variablen-produktion-vorschau-vergleichen/`).
- Website: the rollback guide is now also in German (`/de/anleitungen/deploy-zurueckrollen-vercel-render/`), and both name `deploys rollback <project> --dry-run`.
- Website: the guide to stopping Netlify builds on every push is now also in German (`/de/anleitungen/netlify-builds-stoppen/`).
- Website: the guide to turning off Render auto-deploy is now also in German (`/de/anleitungen/render-auto-deploy-abschalten/`).
- Website: the guide to turning off Vercel auto-deploy is now also in German (`/de/anleitungen/vercel-auto-deploy-abschalten/`), linked both ways.
- Docs: the German README links to the German pages (providers, glossary, good first issues) and no longer marks German pages as English.
- Docs: the German Tasks page names the four prompt blocks as the German app shows them.
- Docs: the pull request upkeep page (`deploys prs`) is now complete in German, with speed mode, the load guard, repos without CI and why a pull request does not merge.
- Docs: the German CLI overview now covers `waiting`, `preview`, `env-check`, `env-diff`, `forecast`, `failing`, the journal backup and what observer mode allows.
- Mac app, deploys: the refresh after a run is no longer lost, resumed deploys count against the parallel limit, cancelling while a deploy starts works, and switched-off platforms stay off when the first read fails.
- Mac app, safety: other programs no longer get the whole environment, there is no fallback to `~/bin/deploys`, whole process trees are ended, and quitting asks during a rollback countdown.
- Mac app, notifications, Shortcuts and guard: "Remind me in 1 h" on failures; cost, report and deploy shortcuts need an unlocked Mac; the guard warns when it stopped running; build error hints are more exact.

- Mac app, search and menus: removing a filter keeps quoted phrases; the match total ignores hidden rows; picking a tab drops a conflicting `platform:`; "More" names the unread errors and has a Copy submenu.
- Mac app, rows and details: a failed project still shows what waits; details open at once from the last answer; odd counts from a script no longer crash the app; self-managed GitLab hosts without a dot work.
- Mac app, sessions and Claude: sessions are listed with the Claude Code line off; clearer stop and error texts; Node from version managers is found; config backups are removed after 7 days.

- `deploys repos sync` on a Mac no longer overwrites an ignored local file (a `.env`) that the new branch tracks when the repo has more than one ignored file.
- `deploys tips` shows every open hint in turn on a Mac: after the second one it started over.
- Mac app: the deploy history is no longer cut off. Lines past 500 move unchanged into `journal-archive-YYYY-MM.jsonl` beside the journal, so the hash chain can still be checked.
- `deploys env-check <project>`: names the environment variables the waiting code reads that production does not have (names only, never values), exit 1 so it can gate a deploy (Vercel).
- `deploys diff <project>` ends with the link to the same comparison on GitHub.
- `deploys waiting [--out <file>]`: everything merged but not live as one Markdown report (commits, risk, pull requests per project), safe to paste into a chat or a pull request.

- Env check before a deploy (off by default; `deploys env-diff warn on`, or the switch in Settings): `deploys preview`, `deploys plan` and the project in the app name each project whose production and preview variable NAMES differ (Vercel; never a value). Names are kept 15 minutes, so a plan asks each project once.
- Speed: `deploys speed set loadguard on` (switch under Speed mode, off by default) steps back while `deploys perf` says RED or memory gets tight: a quarter of the workers, conflicts to the Claude routine or paused, local checks paused; full power again once the Mac has room.
- Disk: `deploys disk clear app-leftovers` finds the data of removed apps on macOS again (it found nothing), compressing a project no longer makes it count as just worked on, compression works with many open files (it found nothing then), and a hanging `du` on old DerivedData no longer holds up the whole report.

- Claude sessions: `deploys desktop-sessions wake on` (or the switch in Settings; off by default) hands a stopped session (usage limit, API error, cut off) one "weiter" through the session control inbox once its limit has reset or 30 minutes passed. A session you stopped yourself is never woken.
- Evening report (off by default): `deploys evening` gives the figures of the day (PRs merged per owner, went live, failed, fixed by autofix, still open) as a notification and a saved report; `deploys evening schedule on 20:00` or Settings → Deploy runs it every evening at the time you pick, and the app shows the latest one there.
- PRs: `deploys prs set cloudResolve on` (switch in Settings > Pull requests, off by default) hands conflicts this Mac cannot resolve (git stops without conflicts, conflict markers left, Claude at its limit) to a Claude routine that merges the base, resolves and pushes; the next pass merges. Set up with `deploys prs cloud routine|set-token|prompt`.
- `status --watch` takes `--interval 30` and keeps the old table until the new one is there; `guard` and `autofix` take `-n` for `--dry-run`; the help names every `verify` flag and `deploy-changed --wait-for-window`.
- Tests can no longer touch the real deploy history or config: every suite runs with `DEPLOYS_TESTING=1`, under which `deploys` keeps both away from your own files.
- Autofix: `deploys autofix persist on` (switch in Settings > Claude > Autofix, off by default) hands a build over again when its Claude session opened no fix PR in 90 minutes, until it is green. The hand-over and the reason in the app carry the real error line (`error TS…`, `ESLint found too many warnings`), not the first `npm warn ERESOLVE`.
- Claude sessions: a switch (off by default; `deploys desktop-sessions warn on`, `deploys jobs warn-archive on`, or in Settings) sends one notification per Claude account whose "auto-archive after PR merge" is off, with the way to the setting; again only after it was on in between.
- Tests: the team tests no longer write into the Mac's real deploy history (they failed there, and left made-up entries in it).
- Website build: a table split by a blank line made `build-docs.py` run for ever; `check-docs.py` now warns about such rows and checks every shell example in the docs.
- `timeline --platform render` keeps one platform, `timeline --tz Europe/Berlin` shows the times in that zone, and `--grep` no longer escapes letters such as ä.
- Disk: before a checkout is deleted its git config, info and own hooks are kept in disk/git-local; backup folders are readable by you only; a worktree with anything new since its backup stays; node_modules a stopped run had moved aside come back; dedupe and compress leave a file that was written in between.

- Disk: `disk clear … --yes`, `disk idle apply --yes` and `disk restore` hold the lock `disk free` holds, so two runs never work on the same folders; changes to disk.json no longer overwrite each other; free.log is rotated at 1 MB.
- Tests: the CSV of `outages` and `export` defuses cells starting with `= + - @`, and `journal backup --keep` removes only its own copies.
- Docs: `deploys outages` says what ends an outage: only the next deploy, not a rollback.
- `timeline`, `outages`, `recovery`, `when`, `quiet-days`, `streak` and `export` skip journal lines older than the asked window before parsing them, so years of journal cost little time and memory; `timeline --cost` reads it once instead of three times.
- Integrations: the status page says when a `url` points into this machine or a private network; a Raycast audit exception now needs its reason.
- Docs: CLI.md says per disk category whether it is gone for good, in the Trash or can be restored; `disk auto-all on` lists everything it removes.

- Disk: Claude Code transcripts that `disk free` removes (also in the daily automatic run) are packed into the backup folder first and kept for 7 days; if that fails they stay.

- Disk: "full in about N days" no longer disappears after a cleanup (jumps of more than 2 GB are left out of the trend); the warning uses the language chosen in the app.

- Disk: Xcode DerivedData goes only when nothing inside it changed for 7 days (before, a project built daily could count as old), not while xcodebuild or swift build runs, and "can be freed" counts only those folders.
- Disk: the delete steps of `disk free` and `disk clear caches` share one check (inside the expected folder, no link, not the home folder); a file name with a newline can no longer make them delete another path, temp entries are looked at again right before they go, and `clear caches` reports what it could not delete.

- Autoship: with `maxPerDay` 0, `autoship status` and `autoship on` say that nothing is deployed.
- Automatic rescue: its lock belongs to the running process, so a long run is not taken over after an hour and a killed one does not block the next.
- Tasks: a send that could not connect at all is tried again (and does not count toward the daily cap); a send that was cut off is shown as unclear; a routine id in `tasks-routines` is checked before it goes into the address.
- Team: a GitLab repo in the remembered list is no longer reported as an error in the app; `deploys team refresh` says why its file is not read.
- Notify: PagerDuty (`DEPLOYS_PAGERDUTY_KEY`): a failed deploy opens an incident for its project, the next live one resolves it.
- GitHub Action: `notify-url` tells a chat (Slack, Discord, Teams, ntfy ...) which deploys started, went live or failed.
- `deploys speed focus on --yes` (in the app: "Clear the Mac for the speed mode"): the speed job quits the Claude app and the other Claude Code sessions (busy ones get 3 minutes to finish their turn), so the speed mode merges without the load brake; once the backlog is worked off, it opens them again. `focus off`, `focus status`, `focus apps <A,B>`.
- `deploys autofix --only … --again` that is refused says when it will work ("in 24 min, from 17:43"); `deploys autofix list` shows local time instead of UTC.
- pre-push hook: `integrations/hooks/install.sh` installs it without losing the hook a repo already has (kept as `pre-push.local`, run first; its "no" still stops the push), `--uninstall` puts the old one back; with husky or lefthook (`core.hooksPath`) it says which line to add instead.
- Amplify and Coolify: `deploys rollback <name> --dry-run` names the build or deployment whose commit a rollback goes back to, and starts nothing.
- Netlify and Cloudflare Pages: `deploys rollback <name> --dry-run` names the deploy a rollback would go back to (id, commit, age, the live one) instead of listing the last deploys; the rollback itself picks the same one.
- Docker cron image: a `notify` job posts the daily summary (or `--digest`, `--ask`) from the container on a schedule, e.g. `daily 08:00 notify --quiet-when-empty`; it posts a message and never deploys.
- MCP server: with deploys allowed, its instructions tell the assistant to check `deploys_freeze` and `deploys_secrets` before a deploy and to tell you what they found.
- Notify, digest and watch post to Signal (through a signal-cli-rest-api server) and Bark (iOS push, with a time-sensitive level for urgent messages).
- `deploys rollback <name> --dry-run` names the exact release, deployment or version a rollback goes back to on Heroku, Railway and Firebase Hosting too (before: only Vercel and Render; the others showed the last deploys).
- VS Code: **Snooze a Waiting Project** leaves a project out of "waiting" for 6 hours to a week (`deploys snooze`), with Undo.
- Claude Code plugin: `/deploy-center:deploys-incident <project>` (a live site has problems: on call, last deploys, runtime log, outages, one way out) and `/deploy-center:deploys-weekly` (the week in deploys), both read-only.
- Tests: every command with a required argument answers with its usage line and exit 2, the reading commands print JSON with `--json`, and cache file names do not collide.
- Heroku, Fly.io, Deno Deploy, Firebase Hosting and GitHub Pages read their apps, projects or sites four at a time in a list (`DEPLOYS_PARALLEL`), not one after another.
- MCP server: a call whose client sent a `progressToken` reports every 10 s that it still runs (`notifications/progress`), so slow calls are not given up on (`DEPLOYS_MCP_PROGRESS_MS`).
- CLI: `--wait-for-window` no longer waits past its limit, `logs --follow` says when lines may be missing, and an empty field in a table no longer shifts the columns after it.
- Raycast: **Snooze…** (⌘⇧Z in Waiting Deploys and Search Projects) leaves a waiting project out for 6 hours to a week with `deploys snooze`; Undo in the toast.
- MCP server: a `deploys` run that has exited is done even while a helper it left running holds its output; it no longer ends as a timeout ("may have started" for a deploy).
- Alfred: ⌃↵ on a waiting project copies its release notes (`deploys-notes.sh`, from `deploys notes`).
- Providers: every list row with a state names its newest deploy (`latestId`, and `latestSha` where the host says): Netlify, Cloudflare Pages, AWS Amplify, Coolify, DigitalOcean and Firebase Hosting had none, and Vercel only when its newest-build list could be read.
- Raycast: new **Certificates** command, the TLS certificate of every project's address with the days it has left (`deploys domains --json`), expired and renew-soon first. Read-only.
- Raycast: **Show Waiting Changes** (⌘⇧W in Waiting Deploys and Search Projects) shows why a project counts as changed and the commits and files that are not live yet, read-only.
- VS Code: **Show Waiting Changes** opens, for a waiting project, why it counts as changed and the commits and files that are not live yet (`deploys explain` and `deploys diff`), read-only.
- Railway: a list cut after 20 pages of projects (over 1000) says so on stderr instead of ending without a word.
- Heroku and Firebase Hosting: `url` and the address after a Heroku restart read the one app or site instead of every page of the list (one call instead of up to 20).
- CLI: `deploys` without a command prints a short overview and exits 2 (before: all of the help, exit 1), `--help` goes through `$PAGER` on a terminal, and `ai set-key`, `autofix set-token` and `gitlab set-token` ask with a prompt.
- Docs: the hosts overview says which hosts have `deploys history`; docs/PROVIDERS.md names every provider on `http_call` and the history table's columns.
- `deploys history <service>` works for Railway: the last deployments with time, state, commit and, where Railway names it, the reason; `--json` too.
- Providers: a deploy id that could leave its API path (`../x`) is refused before any call in `cancel`, `status` and `logs`; `deploys <p> status|latest` on the newer hosts end with an error instead of an empty answer; every "no deploy" line is `none<TAB><TAB>none`; Railway's `url` no longer builds a broken address; Northflank names projects it could not read; Koyeb no longer shows a deployment id as the commit.
- Raycast: Deploy Project and Rollback Preview read the project list without GitHub calls (quicker, no GitHub rate limit).
- Raycast: Deploy Status no longer marks ignored or snoozed projects as "changes waiting" and loads without asking GitHub.
- Notify watch: a lock left by a crash or a reboot no longer stops every later run when its pid was reused (taken over after `DEPLOYS_NOTIFY_LOCK_MINUTES`, default 60); two runs can no longer both take over a dead lock; the state file is always written whole.
- `deploys config import`: each import keeps a dated backup (`<name>.bak.<UTC time>`), all files are written before any is replaced, and a file refused for a key names the line.
- Speed mode for a backlog of pull requests (`deploys speed on|off|status`, off by default; a bolt switch in the main window's header with merges per minute, deploys and load): rounds without a pause, one worker per repo with its own lock, as many as CPU cores, no caps; after a round that merged, `deploy-changed --yes --skip-failed` and autofix without caps (each can be switched off). It waits while memory or swap is tight or the load is above 90 %. `deploys speed auto on --threshold N` turns it on by itself at a backlog and off again below half.
- Observer mode also refuses what opens a closed time again: `freeze clear` and `remove`, `unlock`, `limit <project> off`.

- Providers: a deploy id that could leave its API path (`../x`, `a/b?c`) is refused before any call in `cancel`, `status` and `logs` of every host (`deploys cancel <name> <id>` checked only the name); `deploys <p> status|latest` on Deno Deploy, Fly.io, Koyeb, Northflank, Heroku, Firebase, GitHub Pages and Railway end with an error instead of an empty answer; every "no deploy" status line is `none<TAB><TAB>none`; Railway's `url` names the service's page when it has no domain (it built a broken address) and fails for an unknown service; Northflank names the projects it could not read instead of leaving them out silently; Koyeb no longer shows a deployment id as the commit.
- Alfred: ⌥↵ on a failed project copies the first error of its build log as a prompt for Claude Code, Cursor or a chat (`deploys-error.sh`; keys masked by `deploys logs`).
- Digest: `--post` reaches every target in `DEPLOYS_NOTIFY_URLS` (before only the first) and exits 1 when one fails; an address in a commit or PR title (`https://…`, `www.…`) is no longer a clickable link in the issue or the message.
- MCP server: `deploys_journal_search` reads the newest part of a large journal (it read the oldest); session control ends only what the human saw (a list that grew meanwhile is refused), refuses hidden characters in a message, and no longer fails on large session lists.
- Raycast: **Search Projects** lists every project with its state and all its actions (deploy, stop a build, log, rollback preview, site, dashboard, notes); deploys, stops and rollbacks ask first.
- Status page and badges: files are written whole (temp file, then one move), so a web server never serves half a page or badge and a run that fails keeps the old page; `badge/stats.sh --project` with a digest that has no project list no longer writes a green "0 %" badge.
- MCP server: a deploy whose call the client cancels while the human is asked starts nothing, even after a late yes; with `DEPLOYS_MCP_ALLOW_DEPLOY=preview`, `deploys_cancel` stops only builds the server started; a busy start log refuses the start instead of skipping the hourly cap.
- Raycast menu bar and Alfred filter: ignored and snoozed projects no longer count as waiting (they read `deploys changed`, as Waiting Deploys and VS Code do); Raycast says "12+ commits" when a count is unknown.
- `deploys simulate` and `ledger` count the pushes of GitLab projects; `deploys team validate <file>` and `team doctor` show what is wrong in a `deploy-center.json`.

- VS Code: **Show Recent Deploys** lists the last 7 days of the journal (this repo's projects when the folder matches one); an entry opens its project's actions.
- MCP server: secrets inside JSON answers are masked value by value: an escaped value (`API_KEY=\"…\"`) no longer slips through, a value under a key that names a secret (`apiToken`, `STRIPE_SECRET`) is masked whole, and every JSON answer is cleaned once more (zero-width characters too).
- Docker scheduler: a job like `deploys freeze --json clear` (or `add`) is refused when the schedule is read (it changed the deploy window before); `out=` files can be read by a web server (mode from umask, not 0600); the ping URL goes to curl on stdin, not its command line; the heartbeat is written whole, so the healthcheck never reads it empty.
- MCP server: prompts `incident`, `weekly-review` and `morning-briefing` (all read-only), and the project argument of prompts and resource templates completes from `deploys list`.
- `deploys local-sessions overlaps` names Claude sessions in different worktrees of one repo that changed the same files, before it becomes a merge conflict.
- `deploys control alert --budget-min N` tells you once about each Claude Code session that runs longer than N minutes (it is only told, never ended).
- Raycast: the deploy question shows what `deploys preview` knows (risk, a closed window, a hold rule, the budget, your checklist); a preference turns it off.
- Automatic deploy every 15 minutes, half hour or hour (`deploys schedule every 30m [--skip-failed]`, `every off`), off by default; in the app under Settings > Deploy & guard: Off, every 15/30/60 minutes or daily at a time. The daily and the interval deploy replace each other; `schedule off` stops both.

- `deploys jobs [--json]` lists every background job (auto-deploy, prepare, autoship, PRs, autofix, tasks, guard, nightly, morning, repos, rescue, clean, perf, disk, settings backup) with its state; `deploys jobs <name> on|off` switches one. The app shows the same list with a switch for each, and asks first before a job that can deploy or merge goes on.

- Pull requests in the app: switches for "ignore checks", "merge in repos without checks" and "mark drafts ready", and the caps per pass, per day and merges per pass (0 = no limit).

- Autofix: how often it runs (`deploys autofix schedule on 30m`, 10 minutes by default) and its caps (`deploys autofix limits perProject|perDay <n>`, 0 = no cap) can be set in the terminal and in the app, without editing autofix-limits.json.

- `freeze add <date>` for one-off dates, `freeze remove --match "fri 15:00"`, and `window test` understands today, tomorrow and next <day>.
- Nightly check: the state is saved after every repo, so a run that breaks off does not hand Claude the same findings again. A fix scan that fails is tried once more, and a check that did not run says why.
- VS Code: the deploy question shows what `deploys preview` knows (risk, a closed window, a hold rule, the budget, your checklist); `deployCenter.previewBeforeDeploy` turns it off.
- Digest approve workflow: approving by label deploys only the list the digest posted before the label was added (not a newer one posted while the run waited, or on a re-run); "all" is only accepted with Run workflow, and the digest lists a project named `all` as `platform:all`.
- MCP server: five more read-only tools: `deploys_secrets` (keys or tokens in what waits to go live, masked; the ship-check prompt uses it), `deploys_shipped`, `deploys_merges`, `deploys_report` and `deploys_schedule`.
- Autoship: two optional, stricter approvals in `autoship.json`: `authors` (GitHub logins) and `requireVerified` (signed commits). `autoship status` says what is checked. A commit message pattern alone can be written by anyone with push rights.
- Alfred: the rollback preview no longer shows a preview, failed or running build as live or as the target, names the deploy Vercel and Render would really go back to (`rollback --dry-run`, only when the CLI knows it), and says the platform's refusal.
- Notify: `notify.sh --test` sends one test message to every target and says ok or failed for each (format and host, never the URL); `deploys` is not called.
- `deploys sessions`: busy repos show every session (all pages are read, not just 60 pull requests and 40 branches), a `wait`, `idle` or `hours` of 0 in the settings file falls back to the default, and a repo with more open-pull-request sessions than `bundleTo` gets a hint to bundle tasks.
- Ending a Claude session (`local-sessions stop`, `desktop-sessions close`) says "Ended" only when its process is gone; one that ignores the request is killed after 5 s, after checking that the pid is still the same process. `--idle-hours 00` and `set idle-min 00` are refused (00 hours made every session ready to end).
- Background jobs (PR pass, scheduled tasks, autoship, nightly check): the lock is held as long as its process lives. A long PR check is no longer taken over by the next pass, and a killed run no longer blocks the job forever.

- The window's footer shows the Claude account that resolves conflicts and fixes pull requests: its e-mail, how much of its limit is used and when it resets, red when it is at its limit or signed out. A click shows every limit window with its reset time, "Check now", and "Sign in to another account …" (Terminal opens with `claude auth login`). A refresh button next to it checks now; the account itself is read again every 30 seconds. `deploys prs claude [--json] [--cached]` asks the same from the command line.
- Docker compose example: the one-off `once` service runs locked down like `cron` (read-only, no capabilities, no new privileges); before, only `cron` was.
- `deploys firebase previews <site>`: the preview channels of a Firebase Hosting site, newest first, with URL, state, release time, expiry and the pull request a `pr<n>-<branch>` channel belongs to (JSON, read only).
- `deploys history <app>` works for AWS Amplify: the last jobs of the production branch (or `<appId>/<branch>`) with time, status, commit, job type, build time and branch; `--json` too.
- Notify, digest and watch post to Gotify (with priority and a tap link), Webex, Feishu/Lark and DingTalk; a refusal that Feishu or DingTalk send with HTTP 200 counts as failed.
- `deploys history <app>` works for Coolify: the last deployments, PR previews included, with time, status, commit, trigger (push, API, dashboard, rollback), environment and build time; `--json` too.
- `deploys history <app>` works for DigitalOcean App Platform: the last deployments with time, phase, commit, trigger and build time; `--json` too.
- Raycast: Rollback Preview no longer takes a preview or a failed build for the live deploy, shows the deploy Vercel and Render name themselves (`rollback --dry-run`, only when the CLI knows it), and can roll back after a confirmation; Deploy Status stops a running build after a confirmation.
- MCP: `deploys_costs` gives Vercel's billed charges per day, month and project (`deploys costs`), read-only, next to the estimate of `deploys_cost`.
- MCP: `deploys_journal_check` (the journal's lines checked), `deploys_tips` (hints on unused commands) and `deploys_team_budgets` (limit, spend and forecast per Vercel team), all read-only.
- MCP: `deploys_morning` (what happened overnight, without a notification or a file) and `deploys_prs` (your open pull requests and what blocks each), both read-only.
- `deploys repos`: `unpushed` lists branches that are only on this computer, `--only`/`--name` narrow a run, `repos.json` takes `depth` and `skip` patterns; the weekly cleanup runs in parallel; old merged pull requests are found; fetches never prompt.
- Widgets: an iPhone widget with old data and nothing waiting has a "Check now" link; a build without an App Group says so; the big number of "Mac load" follows the text size.
- MCP: five more read-only tools: `deploys_compare` (two projects side by side), `deploys_zones` (the deploy window in the team's time zones), `deploys_oncall`, `deploys_owners` and `deploys_limits`.
- `scripts/check-docs.py` warns about a line under `## Unreleased` in CHANGELOG.md longer than 500 characters, so the release notes in the update dialog stay readable
- MCP server: `deploys_insight(report, days?, project?)` gives agents the journal's analyses: failing, flaky, slow builds, build times, best time, overdue, outages, pairs, bursts, by platform, after hours, SLO, trend and heatmap. Read-only and offline.
- Docs: the integrations overview in German (`integrations/README.de.md`, on the website under /de/docs/integrations/).
- Docs: "Check a release before you open it" is in German too (`/de/docs/verify/`); `scripts/build-docs.py` now also builds the German twin of a page under `integrations/`.
- Docs: the overview of the hosts and what each can do is in German too.
- Docs: the GitHub Pages, Koyeb, Northflank and Deno Deploy pages are in German too, so every host page now has a German version (`/de/docs/github-pages/`, `/de/docs/koyeb/`, `/de/docs/northflank/`, `/de/docs/deno-deploy/`).
- Docs: the Heroku and Firebase Hosting pages are in German too (`/de/docs/heroku/`, `/de/docs/firebase-hosting/`).
- Docs: the Coolify and deploy-hook pages are in German too (`/de/docs/coolify/`, `/de/docs/deploy-hooks/`).
- Docs: the AWS Amplify and DigitalOcean App Platform pages are in German too (`/de/docs/aws-amplify/`, `/de/docs/digitalocean/`).
- Docs: the Fly.io and Railway host pages in German (`/de/docs/fly-io/`, `/de/docs/railway/`); the Railway page now says plainly that `rollback` goes to the newest deployment older than the live one
- Docs: "Why does my pull request not merge?" and how long each wait lasts (docs/PRS.md).
- `deploys prs`: each pull request has a risk light (`risk` in `--json`, marked in the list when yellow or red): migrations, dependencies, config, env files and size, by the same rules as a deploy.
- `deploys prs`: a clone or fetch that fails no longer uses up the one conflict attempt per commit, a refused push is tried twice, a failed branch update again after 6 hours, and a failed merge names git's error line.
- `deploys prs check`: a red pull request is run a second time before it is blamed (flaky tests), a base that passed is not checked again at the same commit, and dependencies changed in a workspace package.json lead to a new install.
- `deploys prs`: a base with linear history gets a squash; a pull request waiting for another required check is tried again after 15 minutes instead of 6 hours; "a review is required" and the last refused merge or red check show in the list.
- Docs: the Netlify and Cloudflare Pages host pages in German (`/de/docs/netlify/`, `/de/docs/cloudflare-pages/`)
- MCP server: at most three reading `deploys` runs at once (`DEPLOYS_MCP_MAX_PARALLEL`); an agent that calls ten tools together no longer starts ten CLIs with their `jq`, `gh` and `curl`. Deploys and rollbacks do not wait behind them.
- Docs: the Vercel and Render host pages in German (`/de/docs/vercel/`, `/de/docs/render/`). The Render page named `deploys render status` and `cancel` with one id; both need the service id and the deploy id (`deploys cancel <service> <deploy id>` takes the name).
- Vercel shim: two copies of it in `PATH`, or `VERCEL_REAL_BIN` pointing at it, no longer call each other forever; `help` and `--version` pass through without the keychain; a README and tests.
- Claude Code plugin: the deploy gate also asks before Claude sets a write rule of the MCP server (`DEPLOYS_MCP_CONFIRM=client`, `DEPLOYS_MCP_ALLOW_DEPLOY`, the caps, the allowlists) or turns the gate off, in a command or in a settings or MCP file.
- VS Code: rollback, preview and the commit pin follow `deploys providers --json` (a rollback now on every platform that has one, not only Vercel and Render); a running build can be stopped after a confirmation; the project menu opens the dashboard.
- Tests: `tests/all.sh --changed` runs the example and repo-agreement suites when a file in `examples/` changed; before, it ran none.
- The local PR check runs without the tokens and API keys of your shell, and git in its clone runs no hooks of the checked repo.
- `deploys prs`: Claude's fix can now run the repo's check (the packages are cloned into its worktree, the check's own commands are allowed), and nothing is pushed until the check passes on this Mac too and no secret-like file is in it. An attempt counts only when Claude could run.

- Docs: good first issues list only open tasks; SECURITY.md links the security model; CONTRIBUTING says how to test just your change.
- `deploys control abort`: the KILL after 3 s only goes to processes that are still the same ones (a pid that was given to a new process in between is left alone); a stuck-session alert whose notification fails is told again instead of being marked as told.
- The Telegram bot example keeps its token out of `bash -x` and writes its state file for the owner only.
- What goes live: each start by `deploy` and `deploy-changed` writes the pull requests it takes live (number and title, from the live commit to the commit built) into the journal; `deploys shipped` lists them, `changed --json` carries the waiting ones as `pendingList`. In the app, a project's details fold out "These PRs go live with the next deploy" and "Live with deploy …", and the header says "today N PRs merged · M live".
- `deploys merges [--days 14]`: pull requests merged a day per GitHub owner and deployed repo (GitHub's search, cached per day), and how many of them went out in a deploy.

- Docs: short German pages (pull requests, sessions, performance) say that they are short versions and link the full English page.
- Website: the build cost calculator copies its inputs and results as a Markdown report or downloads them as CSV.
- Contributing: `scripts/check-public.sh` also checks commit addresses, commits, tags and history; `scripts/install-hooks.sh` runs it before every push, `scripts/ci-local.sh` is the local merge gate.
- `deploys simulate` and `ledger`: `--project` and `--platform` narrow the report; pushes and builds are reused for an hour (`DEPLOYS_SAVINGS_TTL`); the JSON names the billing window (`costBasisDays`); reading no longer creates `render-off.json`; Vercel project names are URL-encoded.
- Website: the 404 page suggests the closest address ("Did you mean …?"), and the CLI install box says how to read `install.sh` before running it.
- Rescue: more kinds of keys and tokens stop a rescue before anything is pushed (Stripe, Google, npm, GitLab, JWT, database addresses with a password, `..._TOKEN=` lines).

- Docker cron image: `docker stop` now ends the scheduler at once between two looks. Before, it waited for the tick (30 s) and Docker killed the container after 10 s.
- Website: the CLI's version in the home page's structured data and in `llms.txt` said 0.16.0; both now say the current release, and `scripts/bump.sh` updates them with every bump.
- Docs: the Amplify, DigitalOcean and Coolify pages no longer say their provider waits for the "providers as files" change; `deploys providers enable <host>` works for them today.
- GitHub Action: `deploy: True` no longer deploys past the check for untrusted events, and a `dry-run`, `when-green`, `strict` or `by-rules` that is not `true`/`false` fails instead of being ignored.
- CLI: a hanging `gh`, hook or notify command is ended with all its children (TERM, then KILL); a left-over history lock is taken over after 30 s; a token given as a project name is masked in the journal.
- MCP server: four read-only planning tools: `deploys_window_test` (is the deploy window open at a given time), `deploys_agenda` (everything planned for the next days), `deploys_rules_check` (which rule matches which waiting project) and `deploys_locks` (the projects closed with `deploys lock`)
- CONTRIBUTING.md has a Translations section: fixing a German text, adding a German docs page, and how to propose a third language with `scripts/export-strings.py`
- `deploys freeze add 2026-12-24` closes a single date, `freeze remove --match "fri 15:00"` removes a rule without counting numbers, and `window test` understands "today", "tomorrow" and "next monday".

- Docs: the Tasks page in German (`docs/TASKS.de.md`, on the website under /de/docs/tasks/).
- Digest approvals: `DEPLOYS_DIGEST_BOT` works written with or without `[bot]`; before, a GitHub App's login matched either the comment check or the issue-body check, never both, so approving refused.
- Docs: `DEPLOYS_DIGEST_BOT` (who writes the digest when it runs with its own token), `DEPLOYS_SESSION_CONTROL`, the status page's `DEPLOYS_NOTIFY_URL` and the digest's `DEPLOYS_NOTIFY_FORMAT` are now documented; `scripts/check-docs.py` checks that every setting an integration reads is named in its README.
- Claude Code plugin: after a deploy that went well, output such as "0 errors" or a commit "fix error handling" no longer triggers the "deploy failed" hint; only the CLI's own `Error:` lines and "build … failed" count.
- MCP server: the question before a deploy no longer quotes the commit text in its headline; the text stands below, with its SHA, marked as written by whoever pushed it, so a commit message cannot dress up as an approval.
- MCP server: two servers at once (two clients) can no longer both pass `DEPLOYS_MCP_MAX_PER_HOUR`: a start takes its place in the hourly count under the lock before it runs, and a start the CLI refused gives it back.
- MCP server: `deploys_doctor` also says which `deploys` the server runs (from `DEPLOYS_BIN`, the app or `PATH`) and its rules for writes: on, preview or off, confirmation, allowed projects and how many starts of the limits are used.
- MCP server: resource templates `deploys://project/{name}/risk` and `deploys://project/{name}/logs`, so clients that attach resources get a project's risk and newest build log without a tool call (masked, as untrusted data).
- MCP server: `deploys_cost`, `deploys_simulate`, `deploys_ledger` and `deploys_providers` return their JSON as `structuredContent` with an `outputSchema`, like the other JSON tools.
- MCP server: the `ship-check` prompt also reads the deploy freeze and the CI of each branch head; new prompt `post-deploy-check` (went it live, runtime errors since, roll back or not); `fix-failed-build` reads the build log instead of `deploys_explain`.
- Docs: the `--json` sentence in docs/CLI.md was there eight times, each with one more command; now it is one line with all of them, and the German page lists the same.
- MCP server: `deploys_cancel(project, id)` stops one queued or running build (the id `deploys_deploy` returned), after the human's yes, with `DEPLOYS_MCP_ALLOW_DEPLOY` on; what is live stays live.
- `deploys history <project>` works for Deno Deploy: the last deployments with time, status, commit and branch; `--json` too.
- `deploys history <project/service>` works for Northflank: the last builds with time, status, commit, build time and branch; `--json` too.
- `deploys history <service>` works for Koyeb: the last deployments with time, status, commit and trigger where Koyeb names them, and run time; `--json` too.
- `deploys history <site>` works for GitHub Pages: the last runs of the site's workflow with time, result, commit, event and run time; `--json` too.
- `deploys history <app>` works for Heroku: the last releases with time, status, commit, release number, kind (deploy, rollback, config, add-on) and which one is live; `--json` too. The release description is not shown (it can name config vars).
- `deploys history <site>` works for Firebase Hosting: the last releases of the live channel with time, state, version and type (deploy, rollback); `--json` too.
- MCP server: a second deploy or rollback while the human has not answered the first question yet is told "waiting for the human's answer to …" instead of "already in progress".
- `deploys prs check`: a merge GitHub refuses (review required, a rule) is no longer built again every five minutes (a rule holds it at once, another error after the second try, for 6 h or until a new push); a branch that must be up to date first is updated; a status GitHub does not take is said and notified; the failure text names the real error line.

- `deploys prs check`: one build for up to 50 pull requests by default (`--batch` up to 200; old settings with the former default 5 get 50), and a red group is bisected to the pull request that breaks it instead of checking them one by one. Each base branch is checked on its own, so a red feature branch no longer holds a repo's pull requests against main. A pull request opened after the base broke is tried as its fix in the next pass, and a base that stays red costs no new build. `deploys prs` reads every page in order of creation and, past GitHub's 1000 search results, splits the search by creation time so every open pull request is seen; a page that fails keeps the others.
- MCP server, VS Code and Raycast: the keys of Fly.io, Heroku, Railway, Koyeb, Northflank, Deno Deploy, Firebase and GitHub Pages (and their `<NAME>_CMD`, and `GITHUB_TOKEN_CMD`) now reach `deploys`; before, a key set only in the environment was dropped. New `DEPLOYS_PASS_ENV` names more variables a key command needs (`OP_SERVICE_ACCOUNT_TOKEN` for `op read`, Vault); names that make bash or git run code are never passed.
- `deploys history <project>` works for Cloudflare Pages: the last deployments (production and preview) with time, state, commit, trigger, environment, build time and branch; `--json` too.
- Disk: the local check's clones borrow the git history of the scan's clone of the same repo (git alternates), so it is stored once; `deploys disk clear git-share` moves existing ones, with fsck before and after and the objects taken back on any failure. `disk clear dedupe` now also shares identical files in the check clones' node_modules.

- Main window: a capsule "Claude: N done, ready to archive" in the top bar lists the finished Claude desktop sessions per account, with "Open in Claude", the archive hint and the button that ends their processes after your confirmation. "Archive …" per session and "Archive all finished" queue them (`deploys desktop-sessions archive <id…>|--finished|--status|--prompt`, MCP `deploys_desktop_archive`) and open a Claude draft with the prompt that archives them through the Claude app's own tool, which asks you; Deploy Center never touches the app's files.
- Docs: the Alfred README named `deploys prices`, which does not exist; the rate is set with `deploys price set`.
- `deploys verify`: the answer is kept on disk only for `--match` (at most 10 MB), `--cert-days` handles IPv6 addresses and gives up after 10 s, a 404 without `--path` is noted, and `--json` gives a `reason` when nothing was checked.

- Releases: network calls of the release scripts time out instead of hanging; `CITATION.cff` names the current version again and `scripts/bump.sh` keeps it so.
- Team and GitLab: unchanged team files cost no GitHub budget (ETag), a missing one two requests; the cache folder is private; repos that are not `owner/name` are named; a second GitLab host can have its own keychain token; `Retry-After` is honoured.
- `deploys freeze add` refuses 24:00 as the start (such a rule never closed anything), does not add the same closed time twice, and no longer cuts a long reason in the middle of a character.
- Mac app: repo groups no longer split into several headers; the failed and waiting counts in title, chips and tabs agree; tab numbers say "waiting"; shared commit and PR numbers are shown once per repo and branch; a risky change and a known build error are named in the row. Hiding the highlighted row is now ⌃⌘H (⌥⌘H is macOS "Hide Others").

- Disk: with the daily run (autoAll) on, worktree folders next to the projects whose PR is merged, without changes and not in use go by themselves too (branches stay).
- CLI: a flag word given as a text stays a text (`deploys note web "--json"`, `ai ask web --question "--debug"`), `deploy --force web` says that the project name was read as the reason, and `deploys quiet-days --json` prints JSON again.

- Disk: with the daily run (autoAll) on, identical files in node_modules and worktrees become APFS clones once a week by themselves (`disk clear dedupe`); nothing is deleted.

- Disk: your own scratch folders (`"scratchDirs": ["~/.cache/myproj-*"]` in disk.json) go with the daily cleanup once unused for the set days; folders in use, a running Postgres, links and unpushed git work stay.
- Disk: `deploys disk clear repo-copies` deletes idle extra clones of a repository (the newest copy stays; commits on no remote branch are kept in a verified git bundle, `deploys disk restore` brings them back), `deploys disk clear app-copies` moves idle folders of old app copies to the Trash. Both have a row in the app and run in the daily cleanup when auto-all is on.
- `deploys disk clear installers`, `app-leftovers`, `mail-downloads`, `ios-leftovers`, `xcode-archives` and `logs`: old .dmg/.pkg/.xip/.ipsw files in Downloads, Desktop and Documents (not mounted), data in ~/Library of apps that are not installed any more (untouched 30 days, not in use, never Apple's), Mail's copies of opened attachments, Xcode device support but the newest per platform and downloaded iOS updates, Xcode archives older than 90 days, logs older than 14 days. Installers, app leftovers and archives go to the Trash. `deploys disk clear ios-backups` lists iPhone and iPad backups with device and date and moves one at a time to the Trash; `deploys disk clear ai-models` shows Ollama, LM Studio, torch, Whisper and Hugging Face models with the command that removes one. With `disk auto-all on` the daily run also takes old installers, Mail downloads and logs. In Free Disk Space: rows under "You decide", backups and models with "Show …"; the disk map names these folders
- `deploys worktree-deps <worktree>`: a new worktree gets the main checkout's node_modules as an APFS clone when its lockfile is byte-identical (macOS), instead of a fresh install; docs/CLAUDE-CODE.md shows it as a SessionStart hook. "Free space" does the same for existing Claude worktrees whose node_modules is a real copy
- `deploys disk clear media-caches`: render files and proxy media of Final Cut Pro libraries and the previews of Lightroom catalogs that were not changed for 30 days, never while the app runs; the app makes them again. In Free Disk Space: "Render files and previews", with confirmation
- Mac app, nothing connected: the window says "Nothing connected yet" with a button per platform (and "Don't use"), the tabs show a dash and a warning sign instead of 0, the footer says "Connect a platform first", and the savings and cost bars stay away. Setup screens re-check with a spinner and a result line, run `vercel login`, `brew install jq` and `xcode-select --install` in Terminal on one click, tell a wrong Render key from no network and a locked keychain, explain what connecting does, and have a "?" help. ⌘R re-checks the access when something is missing; 401/403 offer "Connect again". The first-start guide also starts with "Connect platforms".
- Mac app, search and keys: the search field explains itself (prompt and "?"), `"a phrase"` in quotes, "Did you mean is:failed?" for typos, ↓ or Tab moves into the list. New row keys: ⌥⌘↩ deploy (asks first), ⌥⌘. cancel, ⌥⌘R retry, ⌥⌘H hide; a key that cannot act says so instead of beeping. The deploy question lists each project with "Remove", offers "Preview instead", copies the list and confirms with ⌘↩; the name and migration questions keep their button grey until the name is typed or the box ticked. "Go live" is the one phrase for putting a project live.
## 0.17.0 - 2026-12-12

### Highlights

- Finished Claude sessions: `deploys desktop-sessions` lists them across every account, `close` ends their processes after your yes (app menu, CLI, MCP), and the idle hours are a stepper in Settings.
- Team: a shared deploy freeze, expiring approvals, `deploys team ask`, and the digest names who deployed what.
- Notifications: e-mail over SMTP, deploy posts to Slack, Teams, Discord, Telegram and ntfy, reminders and more events in `watch.sh`.
- Disk: idle folders with a delete recommendation, large files and apps, and cleanups for node_modules duplicates, Hugging Face revisions and old projects.
- Claude Code sessions: more search filters, `deploys control` history and alerts, and lighter background polling on battery.

- `deploys clean --worktrees` (and the disk clean-up step that runs it) copies a merged worktree's `.env` and other ignored files to the backup folder before removing it; `git worktree remove` deleted them. `deploys snooze --until` stores exactly the time given (it could be a second later)
- `deploys disk clear docker-volumes` prunes only anonymous volumes, as its plan lists, also where an older Docker API would prune named ones; `deploys deploy-at` ticks that cannot get the list's lock start nothing (the next tick does); `deploys prs check off` reads every page of rules and says when the GitHub rule may stay; a worktree's backup folder is reserved before copying, so two clean-ups at once never mix their `.env` files
- Session control: "Abort test …" shows only when a call runs over 60 s; a message that could not be sent comes back as the draft next to a newer one instead of replacing it
- `deploys ack`: an ack is for the failing platform only; `deploys ack netlify/web` no longer marks a failing Vercel project of the same name as acknowledged
- Relieve the Mac: pausing a process tree reads all start times with one `ps` in the background instead of one `ps` per process on the main thread, so the window no longer freezes for seconds on an overloaded Mac
- Menu bar: two Claude Code sessions in the same folder each get their line (the menu dropped or mixed them up); in demo mode "Copy the command to resume it" copies no real folder
- `deploys disk clear docker-volumes`: the plan lists only what `docker volume prune -f` removes (unused anonymous volumes, each with its size); named volumes were counted although they stay, so the category promised space it never freed
- Disk map: "Move to the Trash …" and the kind "your files" only for folders inside ~/Downloads, ~/Desktop, ~/Movies, ~/Pictures and ~/Music, no longer for a project such as ~/code/MusicPlayer
- Claude Code sessions window: "End calls" ends only the calls its question listed (`deploys control abort --pid`); a command the session started while the question was open keeps running
- `deploys prs check auto` only lists what it would set up; `--yes` sets the checks and adds the rule on GitHub (before, it changed every active repo, your organisations' included, at once). `deploys prs check <owner/name> off` also removes that rule, so pull requests can merge again
- Claude Code sessions window: the reminder for a session that has waited 15 minutes now comes; Claude Code's own idle reminder after a minute had hidden every wait
- Free Disk Space: turning "clean up automatically" (auto-all) off also turns off the automatic run it had turned on; one turned on by hand (`deploys disk schedule on`) stays
- `deploys deploy-at`: two ticks at once (launchd and one run by hand) no longer both start the plan; a host that can deploy a given commit gets the agreed one; `deploy-at list` shows the short commit and, for `--any-commit`, the right grace time
- `deploys control send` counts the 2000-character limit in characters, also when the app starts it (an umlaut counted twice), and the message sheet keeps a refused message as the draft instead of losing it
- Free Disk Space: the check for a running Xcode or xcodebuild could miss it on a Mac with many processes, so test simulators, simulator runtimes and DerivedData could be deleted during a build
- Free Disk Space: finished and merged worktrees keep their `.env` and other ignored files in the backup folder before they go (the automatic run deleted them); a worktree whose backup copy fails stays, and a backup never replaces an earlier one of the same name
- `deploys disk clear archive-projects` keeps projects with submodules, and projects with commits pushed only to a remote other than the one it records (origin, else the first): restoring them would have lost those commits
- Idle folders, with a delete recommendation: `deploys disk idle [--days 14] [--json]` rates each folder one and two levels under the clean roots that nothing changed in for 14 days: red "keep" (a `DO-NOT-DELETE`/`NICHT-LOESCHEN`/`.keep-deploy-center` marker, a git repository with changes, a stash or unpushed commits, named in code or JSON of an active folder, or trained weights with no other copy), green "safe" (intermediate training checkpoints when the run has a final file, weights byte-identical elsewhere or in the Hugging Face cache, caches and build output, the data of a benchmark whose result is written in a small doc) or yellow "your call" (finished media in `out/`, measurement data, the rest), with the reasons and a plan of what goes and what stays. `deploys disk idle apply <folder> --yes` moves exactly that plan to the Trash (red refused, yellow only with `--include-yellow`). The Mac app shows the folders as cards under "Idle folders" with "Carry out recommendation" after a confirmation; the perf agent refreshes the list once a day at the lowest priority and never deletes anything itself.
- Mac app, core and extras (audit round): PR watch keeps an ordered memory, never runs twice at once, groups three or more notices and asks (owner check and the list of PRs) before "resolve and merge" or the two automatic switches; lists decode tolerantly and say how many rows were dropped; a list that failed is asked again after ~25 s; offline rounds are skipped; follow-ups of deploys back off and name the reason; the site watch survives a restart; keys are cleaned and masked, keychain errors are named; Render error patterns; notices for new nightly findings, failed guard actions and allowances ending in 10 minutes; update waits show "Install anyway" after 30 minutes; disk, relief, sessions, scheduled tasks, costs, report, deep links, Shortcuts and cooling extras as listed in the pull request.

- Settings: the idle hours after which finished Claude sessions may be ended (1 to 48, default 4) are a stepper; it writes `idleHours` in `desktop-sessions.json`, which the CLI, the MCP server and the menu read.
- `deploys prs` asks once per pass whether the Claude CLI answers. When it is signed out or at its usage limit, conflict resolves and fixes wait with that reason instead of counting as failed attempts, and a notification (at most every 6 hours) says to sign in to another account with `claude auth login`; the next pass uses whichever account the CLI is signed in to.
- `deploys prs`: more than 100 open pull requests are all seen (pages of 100). Changelog conflicts are merged as a union (both sides kept), without Claude. A local check that hangs ends after 20 minutes with every process it started. `deploys prs set readyDrafts on` marks drafts ready so they are checked and merged too. A base that fails its local check and that no waiting pull request fixes gets a fix pull request from Claude, checked and merged first; each waiting one is tried alone once per base commit, three per pass.
- Claude Code sessions window: "Ask all to stop" now lists each session it could not ask, with the error; the tooltip names a failed tool call in words; the shortcut list says search shows from two sessions.
- Claude Code sessions window: the window title says when notifications are paused.
- Claude Code sessions window: the totals under the list say how many sessions they add up.
- Claude Code sessions window: ⌘] and ⌘[ pick the next or previous sort order.
- Claude Code sessions window: right-clicking the "Sent …" line copies the whole sent text.
- Claude Code sessions: an optional notification when all sessions together go over 8 GB of memory.
- Claude Code sessions window: right-clicking a "Just ended" line can hide only that one.
- Claude Code sessions window: sort "Most memory first".
- Claude Code sessions window: a menu next to the search offers the last five searches.
- Claude Code sessions window: is:bash in the search finds sessions running a Bash call now.
- Claude Code sessions window: steps>50 and cpu>100 in the search.
- Main list: ⌥⌘Y copies the name of the highlighted row.
- Main list: ⌥⌘J copies the note of the highlighted row.
- Claude Code sessions window: is:long in the search finds sessions running for over eight hours.
- Claude Code sessions window: right-clicking "Copy report" copies the folder paths of all running sessions.
- Claude Code sessions window: "Mute all …" mutes every running session after a question.
- Claude Code sessions window: right-clicking a "Just ended" line can copy its folder path.
- Claude Code sessions window: the copied report names the sessions' own names.
- `deploys snooze <project> --until`: the end is stored exactly as given (it could be one second late)
- Claude Code sessions window: the Templates menu can remember the typed message as an own template.
- Claude Code sessions window: a message unread for over 10 minutes turns orange.
- Claude Code sessions window: is:heavy and is:unread in the search.
- Main list: ⌥⌘L copies the error of the highlighted row's failed deploy.
- Main list: ⌥⌘V copies the waiting commits of the highlighted row.
- Claude Code sessions window: is:pinned and is:muted in the search.
- Claude Code sessions: notifications name a session by its own name when it has one.
- Claude Code sessions window: a button copies the running commands of all sessions (masked).
- Claude Code sessions window: the CPU figure's tooltip explains that over 100 % means more than one core.
- Claude Code sessions window: the "Just ended" heading counts the sessions under it.
- Claude Code sessions window: sort "Longest running first".
- Claude Code sessions window: dir:<text> in the search looks only at the folder name.
- Large files & apps: `deploys disk large` lists the biggest files under the home folder (kind, folder, last opened) and `deploys disk apps` every app with its size, last use, "unused 90 days", "installed twice" and its caches outside the bundle; nothing is deleted. In Free Disk Space: a new section with the tabs "Large files" and "Apps", thumbnails and app icons, filters by kind and folder, size bars, "Show in Finder" and "Move to Trash …" with a question (to the Trash, never deleted for good; an app bundle is never changed). The perf agent refreshes both once a day at the lowest priority
- A production deploy refused for missing approvals is written to the journal as skipped (with the approvals it has and needs, the commit and the pull request) instead of as a failed start, and `integrations/notify/watch.sh` posts it to the chat as the new event `approval` with the pull request as the button, once a day per commit. Routes can pick it (`"events": ["approval"]`).
- `deploys digest` (and `notify.sh --digest`) says who started the deploys ("By: dev-one (5), dev-two (2, 1 failed)") and, from the team journal, how many were approved and by whom, how many were forced past their approvals, and how many approvals were asked for.
- Team: ask for an approval from the chat. `deploys team ask <project>` says what a production deploy still needs (commit, approvals had and needed, the pull request to approve) and journals the ask; `integrations/notify/notify.sh --ask <project>` posts it to Slack, Teams, Discord, Telegram, ntfy or e-mail with the pull request as the button. Nothing is deployed by either.
- Pushover: the app token and user key no longer appear among jq's process arguments when a message is sent.
- `integrations/notify/watch.sh`: `DEPLOYS_NOTIFY_REMIND_HOURS=24` reminds once of each project whose commits have waited longer than 24 hours (event `waiting`, routable, held in quiet hours).
- `integrations/notify/watch.sh` knows two more events: `failed-twice` (a project failed again; the message says how many in a row) and `slower` (a build more than 40 % over its usual time, as `deploys slowbuilds` sees it). Routes and quiet-hours exceptions can pick them.
- `integrations/notify/watch.sh` posts each deploy that ended since its last run (from the journal) to Slack, Teams, Discord, Telegram, ntfy or e-mail: routed per project and per event (`notify-routes.json` names variables, never URLs), held back in quiet hours and sent together after them, a burst of 3 or more as one list.
- `deploys desktop-sessions` lists finished, idle Claude desktop sessions of every account (done, or no pull request and no process; idle 4 h by default, `--idle-hours N`; never running, waiting, pinned or with an open pull request). `deploys desktop-sessions close [--yes]`, the MCP tools `deploys_desktop_sessions` (read-only) and `deploys_desktop_close` (the server asks the human) and a menu entry end their processes after a confirmation. Nothing is archived and the app's files are not touched; no timer ([docs/LOCAL-SESSIONS.md](docs/LOCAL-SESSIONS.md)).
- Who deployed what: journal lines written by `deploys` name who ran it (`by`: `DEPLOYS_BY`, else the cached GitHub login, else the account); `deploys timeline` shows it, and `deploys history` has a BY column for Vercel and Netlify.
- `integrations/notify/notify.sh --digest [--days 7]` posts the journal digest (`deploys digest`: deploys, failures, projects, latest failures, on call, savings) to Slack, Teams, Discord, Telegram, ntfy or e-mail, for a daily or weekly post.
- Notifications by e-mail: `integrations/notify` sends over SMTP (`smtps://` or `smtp://` with STARTTLS, the login only on curl's stdin) to `DEPLOYS_NOTIFY_MAIL_TO`. A deploy event can name who started it (`"by"`), shown as "Started by" in Slack, Teams, Discord, ntfy, Telegram and e-mail.
- Team: a shared deploy freeze in `deploy-center.json` (`"freeze": [{"from": "2026-12-20", "to": "2027-01-06", "reason": "Holidays"}]`, at the top or per project, dates or times, a zone): every Mac that reads the file refuses deploys inside it, `--force "why"` goes through and is journaled. Freezes add up; a Mac can add one, not lift one.
- Team: approvals can expire. `"approvalsValidHours": 24` in `deploy-center.json` counts a review or label for 24 hours after it was given; an older one is named in the refusal ("Ask again"). A Mac can shorten the hours, not lengthen them; the team journal keeps when each approval was given and which had expired.
- Vercel and Render showed as off and the window stayed empty when no providers file existed (macOS bash). Fixed.
- `deploys disk clear hf-old`: deletes revisions in the Hugging Face hub cache that no ref points to, with the blobs only they use; the current revision of each model stays. The plan (`--json`) lists the models and GB. In Free Disk Space: "Old model revisions (Hugging Face)", with confirmation
- Reading a platform's list keeps the names for tab completion with 2 jq instead of 3 jq, grep, sort and 2 mktemp (about 40% quicker per read); a broken names.json is rebuilt on the next read instead of staying broken
- Claude Code sessions window: is:named in the search finds sessions with an own name.
- Netlify reads its sites' deploys `DEPLOYS_PARALLEL` at a time like the other platforms (it was always 8); Amplify, Coolify and DigitalOcean work out that limit once per read instead of once per app
- The app's Claude Code session lines (local every minute, desktop every 5 minutes) and the deploy-freeze footer also ask less often on battery in the background and while the Mac is overloaded, like the main refresh
- Main list: ⇧⌥⌘D opens the dashboard of the highlighted row at its host (⌥⌘D is the system's Dock hiding).
- Main list: ⌥⌘X turns "Critical" on or off for the highlighted row.
- Claude Code sessions window: "Unpin all …" unpins every pinned session after a question.
- `deploys changed` and `status` start fewer processes per repo: the parallel GitHub readers name their files and keys without a subshell (forks for 200 projects: 6170 → 4820)
- Claude Code sessions window: with a search, "3 of 8" next to the field says how many sessions it finds.
- Claude Code sessions window: "Just ended" names the last step before a session ended.
- Claude Code sessions window: the totals under the list also add up the steps of all sessions.
- `man deploys` lists `deploys report` again and names `DEPLOYS_DISK_DUPES_TIMEOUT` and `DEPLOYS_CONTROL_QUIET`.
- Claude Code sessions window: "Just ended" can copy the commands to resume all of them at once.
- Claude Code sessions window: sort "Most steps first".
- Claude Code sessions window: tool:bash in the search finds sessions whose last step was that tool.
- Claude Code sessions window: the search also knows is:asking (a permission question open) and is:quiet.
- Main list: ⌥⌘B opens the monthly budget of the highlighted Vercel row.
- Main list: ⌥⌘T opens "Pages to check after deploy" for the highlighted row.
- `deploys disk clear archive-projects`: main checkouts under the clean roots untouched for 60 days, with every commit pushed, no stash, no worktree and nothing uncommitted, are deleted after a fetch and a second check; ignored files outside build output (`.env`, local databases) are kept in `<config>/disk/backup/<name>/`, the remote in `<config>/disk/archived.json`. `deploys disk restore [<name>]` lists them or clones one back with its kept files. Never automatic; in Free Disk Space: "Archive …", with confirmation
- Claude Code sessions window: "Copy stuck" copies the rows of all stuck sessions as text.
- Claude Code sessions window: a line under "Just ended" says how long that session ran.
- Claude Code sessions window: the search understands is:stuck, is:waiting and is:working.
- The app reloads less often on battery while it is in the background and while the Mac is overloaded (the load brake is red), at most four times the interval in Settings; the cloud sessions (every minute) and pull requests (every 5 minutes) are asked less often the same way; bringing the window to the front reloads lists older than two minutes at once
- `deploys changed`, `status` and the app's refresh cost less: the branch heads are read with the ETag of the last answer, so a branch nobody pushed to comes back as "304 Not Modified", which GitHub does not count against the hourly budget (kept in `~/.config/deploys/etag`, cleared after a week unused); the GitHub answers of a refresh are counted with one `jq` per kind instead of one per repo (468 → 168 `jq` starts for 200 projects)
- Claude Code sessions window: a thin bar under a running command shows how close it is to the stuck limit.
- Claude Code sessions window: right-click the folder button to open the folder in Terminal.
- `deploys prs check auto` sets up the local check for every repo you pushed to in the last 30 days (command read from package.json, Package.swift, a Makefile or Python tests; nothing to run means merged when clean) and requires `deploy-center/verify` on its default branch where GitHub allows it. A pull request the check fails is fixed by Claude on this Mac with a new commit on its branch and checked again; nothing is ever closed or force-pushed.
- Claude Code sessions window: the runtime's tooltip names the process ID.
- Claude Code sessions window: the sent line says "picked up" once the session has read the message.
- Claude Code sessions window: after a message, the row counts the steps the session has taken since.
- `deploys disk clear compress`: transparent APFS compression for projects under the clean roots untouched for 30 days (macOS; `afsctool -c` when installed, else `ditto --hfsCompression`). The files stay usable; git packs, compressed media and archives and open files are left alone. The plan estimates the savings from a sample. In Free Disk Space: "Compress …", with confirmation
- `deploys control history --summary`: per folder the number of Claude Code sessions, their time, tool calls and failed ones
- `deploys control show` finds a session whose record was cleaned in the history and shows that line
- Session control counts failed tool calls per session (`failures`); `deploys control show` and `history` name them
- `deploys control alert --waiting-min N` (or `DEPLOYS_CONTROL_WAITING_MIN`): tells once when a Claude Code session finished its turn over N minutes ago and waits for you; off unless set
- MCP `deploys_control_list` takes `waitingOnly`: only the sessions that wait for the human (turn ended or a permission question open)
- `deploys control watch` takes the filters of `list`: `--stuck`, `--waiting`, `--folder <name>`
- Keyboard shortcuts (⌘/): a search field filters the list.
- `deploys control list --json` names each session's `folder` (the last part of its path)
- Tab completion offers the subcommands of `deploys control` (list, count, show, send, abort, unsend, log, history, clean, watch, alert, limit)
- Main window: ⌥⌘A copies the repo address of the highlighted row.
- `deploys group add` prints the order as "Group stack: api -> web" again, instead of "Group stack: -> api -> web"
- Claude Code sessions window: a long folder name is cut in the middle; its tooltip shows the whole path.
- Claude Code sessions window: "Hide" clears the "Just ended" lines until another session ends.
- Claude Code sessions window: the message sheet shows what the session is doing right now.
- Claude Code sessions window: an "Only pinned" switch.
- Claude Code sessions window: right-click the transcript button to copy the transcript's path (not in demo mode).
- Claude Code sessions window: right-click a line under "Just ended" to copy the command that resumes that session.
- Claude Code sessions window: sort by name, the own name or else the folder.
- `deploys disk clear dedupe`: byte-identical files of 64 KB and more in node_modules folders and Claude worktrees under the clean roots become APFS clones of one copy (macOS); programs see the same files, the blocks are shared. The plan (`--json`) says how many files and how many GB. In Free Disk Space: "Share copies …", with confirmation
- Claude Code sessions window: an optional reminder when a session has waited 15 minutes for a message.
- `deploys morning` names the Claude Code sessions that need someone: "Claude Code: 1 stuck (shop), 1 waits for you" (`sessions` in `--json`); no line when none does
- Main window: ⌥⌘I copies the live commit (SHA) of the highlighted row.
- Faster start of every `deploys` command (about half the time: 11 process starts instead of 56 before the first line of work); the app calls it many times a minute. `scripts/bench.sh` now also times the start alone and `list --json`
- Main window: ⌥⌘U shows the waiting commits of the highlighted row on its git host.
- MCP server: `deploys_control_log` (did a message reach a Claude Code session?) and `deploys_control_history` (the sessions that ended), both read-only and masked
- Claude Code sessions window: Esc in the search field empties it.
- Claude Code sessions window: the "Message all waiting" sheet names who gets the message.
- Claude Code sessions window: the top line says how many sessions have not read their message yet.
- Claude Code sessions window: "Ask about the command" puts a question about the running command into the message field.
- Claude Code sessions window: a line counts the muted sessions, with a link to turn them all back on.
- Claude Code sessions window: "Ask all stuck to stop …" asks every stuck session to stop and report, after a question that names them.
- Keyboard shortcuts (⌘/): the sessions window's keys have their own group.
- Claude Code sessions window: the state of a row says in its tooltip what happened last.
- `deploys doctor --text` checks session control once a Claude Code session has reported: when the newest heartbeat came, a note when none came for 7 days (option `session_control` off?), and a FIX when others can read its files
- `deploys control alert` (and `watch --notify`) also tells once when a permission question has been open for over 10 min (`--asking-min N`); it is answered in the session, never by Deploy Center
- `deploys control alert` and `watch --notify` keep quiet in the hours of `DEPLOYS_CONTROL_QUIET` (e.g. `22-7`); a hang that lasts is told once they are over
- `deploys control history`: the Claude Code sessions that ended, with folder, start, how long they ran, tool calls and prompts. `deploys control clean` (also nightly) keeps one line per session it removes (the last 500)
- `deploys control show <session>`: everything about one Claude Code session in one place (state, steps, Bash calls with pid and age, its limit, unread messages, the last handover); read only
- `deploys control list --waiting`: only the sessions that wait for you (turn ended or a permission question open); exit 1 while one does, for scripts
- `deploys control count [--json]`: only the numbers of the Claude Code sessions ("2 live · 1 stuck · 1 waiting"), for a status bar, tmux or a widget
- Main window: ⌥⌘E opens the highlighted row in its own window.
- Main window: ⌥⌘C copies the site address of the highlighted row.
- Mac app: empty lists say what to do next: old worktrees in Free Disk Space, checkouts in Repo Upkeep, prompt blocks in Settings → Tasks and the savings simulator without pushes.
- Claude Code sessions window: "Waiting first" puts the sessions that wait for a message right under the stuck ones.
- Claude Code sessions window: a button sends a test notification and says where to look if none appears.
- Claude Code sessions window: "Remove all names …" clears the own session names after a question.
- Claude Code sessions window: the totals line turns orange when all sessions together hold over 8 GB.
- Mac app: Help → Try with sample projects … shows made-up projects beside a four-step guide (connect a host, find projects, auto-deploy off, what "waiting" means); ticking and deploying them is simulated in that window and never reaches an account.
- Mac app: a "?" in the toolbar of the main window, the report, the sessions windows, Free Disk Space and Repo Upkeep says in two lines what the panel is for and links to its docs page (German where there is one).
- Mac app: View → Report … (⌥⌘R) shows the week or the month: deploys, failures, build minutes, money saved by auto-deploy off, the slowest builds and the projects, against the period before; exports as CSV or PDF.
- Mac app: after an update, a "What's new" sheet shows the changelog of the versions it brought (from the copy inside the app, nothing is fetched); Help → What's new opens it any time.
- Claude Code sessions window: filter by origin (CLI, VS Code, Desktop …) when sessions run from more than one.
- Claude Code sessions window: a "new" badge for the first five minutes of a session.
- Claude Code sessions window: the runtime line adds the pace, steps per hour.
- Claude Code sessions window: the search also finds a session's own name.
- Main window: ⇧⌥⌘K checks the site of the highlighted row now (one request; nothing is deployed). ⌥⌘K stays the command palette's global hot key.
- `deploys control list`: the first line also counts sessions that ended their turn and wait for you ("1 waits for you"), apart from those waiting for a permission answer
- Main window: ⌥⌘G opens the repo of the highlighted row on its git host.
- Security: a GitLab, DigitalOcean or Coolify token with a quote, backslash or line break in it (a paste mistake, or a doctored value) is refused before it goes into curl's config, where it could have added a directive. Only GitLab's `GITLAB_TOKEN` and DigitalOcean and Coolify on their own (without `deploys`) did not check it
- Claude Code sessions window: right-click the folder button to copy the session's path (not in demo mode).
- `deploys report --week|--month [--json|--csv]`: deploys, failures, build minutes, the slowest builds and the money saved by auto-deploy off, against the period before.
- `deploys rollback`, `deploys render status` and a deploy of a Render service name that does not exist say "No Render service named …" and stop, instead of asking Render for an empty id and reporting "No earlier live deploy to roll back to"
- Claude Code sessions window: a quiet hint when a session has run for eight hours or more.
- Claude Code sessions window: pause the sessions' notifications for an hour; the window shows until when.
- Claude Code sessions window: the "Handed over" sheet can copy its lines.
- Menu bar: under the Claude Code summary, up to three sessions that hang or wait, by folder.
- Disk: in "Where is the space?" a folder gets the cleanup that fits it: worktrees, caches, Docker and Git history a "Clean up …" button (the matching `disk clear` category, after a question), transcripts and the scan mirror the "Free space …" plan, folders inside Downloads, Desktop, Movies, Pictures or Music "Move to the Trash …" (after a question; nothing is deleted). System folders get no button

- Claude Code sessions window: "Next waiting" (⌘J) opens the message to the session that has waited longest.
- Claude Code sessions window: sort newest first, by the time a session started.
- Claude Code sessions window: the message sheets count characters from 1500 on and turn Send off above 2000, which the CLI refuses.
- Disk space: "Unused Docker volumes" (`deploys disk clear docker-volumes`) runs `docker volume prune -f` after a question that says their data is lost; never automatic
- Disk: "Where is the space?" shows what grew since the last scan: "+3.2 GB" next to each folder that grew, and a list of the 10 that grew most (`deploys disk map` keeps the previous map and adds `deltaKB` per folder)

- Main window: ⌥⌘S copies the summary of the highlighted row.
- Main window: ⌥⌘O opens the site of the highlighted row.
- `deploys failing` names an open claim (`deploys claim`) next to the failure, with its note and end; `--json` has it as `claim`
- Claude Code sessions window: "Use the last message" puts the message last sent to a session back into the field.
- Security: `deploys hook add` says which environment variables a hook's headers send and to which host; `deploys hook list` shows them under SENDS and `hook doctor` as `env`. A header never sends a Deploy Center setting (`$DEPLOYS_…`): `hook add` refuses it, and a hand-edited hooks.json cannot make a trigger send it
- `deploys zones --at 18:00 [--date <day>]` shows one time of this machine in every team zone and whether the deploy window is open then
- Claude Code sessions window: copy one session's row as a line of text for a chat (secrets masked).
- Disk space: "Free space" also clears Xcode's test devices (`~/Library/Developer/XCTestDevices`) unless Xcode or xcodebuild runs; "Older simulator runtimes" (`deploys disk clear sim-runtimes`) deletes every simulator runtime but the newest per platform, after a question
- `deploys agenda --zones [<a,b>]` shows each planned time in other time zones too (without names: the ones of `zones.json`)
- Claude Code sessions window: right-click the session ID button to copy the command that resumes the session in its folder.
- `deploys snooze <project> --until 2026-12-14T07:30` snoozes until a fixed local time instead of for a length
- `deploys disk schedule status` also says whether the daily cleanup (`deploys disk auto-all`) is on and when it last ran
- `deploys lint` checks the fields of `limits.json`, `oncall.json`, `snoozed.json`, `deploy-at.json` and `owners.json`, not only their JSON
- Claude Code sessions window: "Hide quiet" hides sessions that did nothing for over two hours and wait for nothing.
- Examples: the workflow examples of the GitHub Action, the digest and the approval flow use a release tag of the action (`@v0.16.0`, moved by each release) instead of `@main`, as SECURITY.md asks; `scripts/check-workflows.py` now holds every example workflow to the same rules as the repo's own (pinned actions, no `pull_request_target`, no `${{ }}` in `run:`)
- `deploys tips` suggests `deploys journal backup` (and `journal restore`) once there is a journal and no copy of it
- Claude Code sessions window: sort by load, the session with the most CPU first.
- `deploys doctor --text` says how old the newest journal backup is: a `FIX` after 14 days (`DEPLOYS_BACKUP_DAYS`), a note when there is none yet
- Claude Code sessions window: an optional notification when a session ends (off at first, never for muted sessions).
- `deploys oncall at <YYYY-MM-DD>` says who is on call on that day, a swap counted (`--json` too)
- install.sh: refuses a tarball that holds a link or a special file (only files and folders are unpacked); asks for sudo when `<prefix>/lib` is not writable even though `lib/deploys` is (the update stopped halfway); `--uninstall` names every scheduled job that still runs deploys (`app.deploycenter.*`, `com.deploycenter.*`) and a crontab line, not only guard and autofix
- `deploys handover` names who is on call now and who is next from which day, and the open claims; `--json` has `onCall` and `claims`
- Claude Code sessions window: a cancelled message is kept as a draft for that session while the app runs.
- `deploys morning` names who is on call today (a swap counted) and the open claims with their notes; `--json` has them as `onCall` and `claims`
- Claude Code sessions window: own message templates, one per line, under the fixed ones (kept on this Mac only).
- `deploys disk map` lives in lib/diskmap.sh now (moved unchanged out of lib/disk.sh, which had reached its 800-line ceiling).
- Security: the GitHub Action refuses `deploy: true` under every event anyone can start (issues, comments, reviews, discussions, fork, watch), not only `pull_request_target`, `workflow_run` and `issue_comment`. Webhooks refuse an `http://` URL with a user name in it (`http://localhost:x@other.example/` went to `other.example`). MCP `deploys_control_list` masks keys in other sessions' command lines. The Claude Code plugin also asks before a command removes or edits `readonly`, `providers.json` or `mcp-starts.json`, and before `rm` at the start of a command
- Main window: ⌥⌘N opens the note of the highlighted row.
- Main window: ⌥⌘P pins or unpins the highlighted row; a short message says which.
- Disk space: `deploys disk dupes` and a "Duplicate files" list under "Where is the space?" find big files (500 MB and more) that are there more than once; each extra copy can go to the Trash after a question
- Claude Code sessions window: a button shows the session's transcript file in the Finder, when it exists (it is not read)

- `deploys self-update --check` names `deploys whatsnew --since <your version>` when an update is out, and `--json` has it as `whatsnew`
- `deploys doctor --text` also checks the settings files as `deploys lint` does: a broken `window.json` is a `FIX` line (and `--strict` exits 1)
- Claude Code sessions window: under the list, the CPU and memory of all sessions added up ("All sessions: CPU 320 % · 6.2 GB")

- Free-space forecast: the header's disk pill shows a small trend arrow and its tooltip says when the disk is full at the rate of the last 7 days; the Free Disk Space window shows the free space of the last 30 days as a line; the perf agent notifies (at most once a day) when the disk is full in fewer than 7 days

- Disk: "Where is the space?" opens with figures at once: the perf agent refreshes the map once a day in the background, at the lowest priority and not while the Mac is busy (red)
- Claude Code sessions window: "Status?" asks a session for its status with one click (not while a message still waits unread)

- Install: `deploys doctor` works on a machine without jq (it ended silently with exit 127) and names the install command for this system (brew, apt-get, dnf, pacman, apk, zypper) instead of always `brew install`. `deploys self-update --check` prints the command that updates the copy that runs: install.sh with the same `--prefix`, the Mac app for its own copy, Podman as well as Docker. The Homebrew formula installs the pre-push hook, so `deploys hooks install` works after `brew install`
- Claude Code sessions window: an "Only waiting (n)" switch next to "Only stuck" shows the sessions that wait for a message; one of the two at a time

- Claude Code sessions window: a small badge says where a session runs ("CLI", "VS Code", "Desktop", "SDK")
- `deploys disk history [--json]`: the perf agent records the free disk space once an hour (90 days kept); the command shows the points, GB per day over the last 7 days and the days until the disk is full
- Releases: `check-release.py` refuses an appcast item Sparkle cannot install (no EdDSA signature, an http or wrong-version download URL, a length of 0, no minimum macOS, a version twice) and a `build.sh` without the Sparkle public key, an https feed or `SUVerifyUpdateBeforeExtraction`; `release.sh` also reads back `checksums.txt` and fetches the CLI tarball from its public URL before it says the release is done
- `deploys journal restore <file|latest>` puts a copy from `journal backup` back: without `--yes` it only says what would change, the copy's chain must hold, and the journal now is backed up first

- Claude Code sessions window: "Name …" gives a session your own name ("Login rework"), kept on this Mac only and hidden in demo mode

- Security: guards an agent cannot talk its way around. MCP `deploys_control_send` (a message another Claude Code session reads as yours) now shows you the text and asks before it sends; MCP ids, sessions and repos may not start with `-`. The Claude Code plugin's deploy question is no longer skipped by a `--dry-run` in a comment or in quotes, and observer mode (`DEPLOYS_READONLY`) no longer reads `deploys deploy web --timeout -n` as a dry run
- Claude Code sessions window: a star keeps a session on top, right under the stuck ones; remembered while it lives

- Claude Code sessions window: a bell button mutes the notifications of one session (stuck, open question) until it ends

- Menu bar: while the menu is open, ⌘1 – ⌘9 show the first nine waiting projects in the window and ⌘R reloads; both listed in ⌘/
- MCP: `deploys_rollback_preview` takes the target from `deploys rollback <p> --dry-run --json` where the host can name it (the deploy its rollback would really pick); `targetFrom` and `exact` say so, an older CLI keeps the guess from the history
- Claude Code sessions window: the message sheet shows the last three texts already handed to that session
- `deploys preview <project>` and `deploys deploy <project> --dry-run` list the points of your `deploys checklist` for that project (a reminder; nothing waits for them); `--json` has them as `checklist`
- Main window: ⇧⌘A unticks all projects ("Clear the selection" in the menu); listed in ⌘/

- `deploys limit '*' 20/d` caps the production starts of all projects together; a start is refused when its own limit or this one is used up (with `--force "why"` as before)
- `deploys schedule skip 2026-12-24 2026-12-31` leaves fixed days (holidays) out of the daily deploy, not only the next runs; `--undo` takes a day back, `schedule status` and `agenda` show them
- Security: a Netlify build hook URL (anyone with it can start a build) no longer shows in the process list: `deploys netlify deploy` hands it to curl on stdin, and the stored hooks reach `jq` from a file instead of an argument. A Cloudflare token from the environment with a quote or line break is refused like the other keys, and a deploy hook's curl errors go to a private temp file
- `deploys oncall swap <date> <name>` puts someone else on call for one day without rewriting the rota (`--undo` takes it back); `oncall`, `oncall list`, the digest and `failing` name the swap on its day
- `deploys settings backup`: several backups in one second no longer reuse the number of one already removed, so the newest backup is never taken for an older one and removed by `--keep`
- Shortcuts on the Mac: "Show the build log" opens the newest build log of a project in the app (or says why there is none); it starts nothing
- `deploys failing` names the owner of each failing project (`deploys owners`) and who is on call today (`deploys oncall`); `--json` has `owner` and `onCall`

- `deploys handover` names the projects held back now: locked (`deploys lock`), snoozed (`deploys snooze`, with its end) and closed by their own `deploys limit`; `--json` has them as `held`

- Main window: Esc in the list clears the search and "Changed only" when one of them is set; listed in ⌘/

- Main window: "Copy the list as Markdown" in the More menu copies the rows shown with name, platform and key figure (masked in demo mode)
- Claude Code sessions: a stuck session is announced once per reason again; the growing minutes in the reason ("runs for 25 min") made the same hang a new notification every minute
- `deploys whatsnew [<version>] [--since <version>]` shows the changelog section of the installed version (or every one since an older version) in the terminal; release packages now hold CHANGELOG.md, so it reads it without asking GitHub

- Menu: when exactly one Claude Code session hangs, the menu line names its folder ("Claude Code: 3 live, shop hangs")

- Claude Code sessions window: a timer button shows the stuck limits by command word ("xcodebuild · 45 min") and how to change them; read only

- Claude Code sessions window: the reasons why a session counts as stuck are shown in German too (in the row, the notification and the copied report)

- Claude Code sessions window: each session shows its CPU and memory with what runs under it ("CPU 140 % · 2.1 GB"), orange from 200 % CPU or 4 GB
- `deploys changelog <project>` shows what waits to deploy as a changelog grouped by kind (breaking changes, features, fixes, performance, docs, maintenance, other) from the commit titles; dependency bots apart, `--authors`, `--format text`, `--json`

- `deploys calendar [--days 30] [--out <file>]` writes the closed times of the deploy window and the planned runs of `deploys agenda` as an .ics calendar, to subscribe to or import; `--freezes-only` for the closed times alone

- Claude Code sessions window: the running Bash call shows its stuck limit (" · limit 20 min") and turns orange from three quarters of it

- Claude Code sessions window: "Handed over" shows what Deploy Center handed a session (the last 20, newest first, masked); read only
- Claude Code: `/deploy-center:deploys-ship` lists the open points of `deploys checklist <project>` before it asks to deploy; they do not stop the deploy, the yes is the answer

- Main window: each saved search shows how many rows it would show now ("is:failed host:render (3)")

- Claude Code sessions window: a button copies the running Bash command, with secrets masked

- Claude Code sessions window: while it is open, the sessions are read every 5 seconds instead of every 20

- Claude Code sessions window: the window title says how many sessions hang or wait for your answer ("Claude Code sessions – 1 stuck"), also in the Window menu

- Claude Code sessions window: "Message all waiting …" sends one message to every waiting session, after a question that names them (from two waiting sessions on)

- Claude Code sessions window: when two or more sessions work in the same folder, each says so ("2 sessions in this folder")

- Claude Code sessions window: each session shows how long it runs and how many steps it took ("running 2 h · 34 steps")

- Claude Code sessions: a permission question open for 5 minutes or more gets one notification ("answer it in its terminal"), with the same switch as for stuck sessions. Nothing answers it

- `deploys prs check <owner/name> "<command>"`: repos without CI (GitHub Actions off to save money) are checked on this Mac before they are merged. Waiting pull requests are merged onto the newest base in a kept clone, checked together (halved until the culprit is found) and merged with the commit status `deploy-center/verify`, which a ruleset can require. Pull requests that pass alone but break each other no longer both reach main.
- Autofix hands a project over once at a time: while a Claude session still works on its last failure (no PR yet, under 90 minutes), a newer failure of the same project waits instead of starting another session.
- Autofix says where each hand-over stands instead of only "Claude is fixing it": how long it has run, the build error, the commit and four steps (handed over, PR, merged, live). The menu bar lists every hand-over of the last 24 hours with its result, including fixes that went live or builds that turned green again, and opens its PR or session.
- Main window: ⇧⌥↓ / ⇧⌥↑ moves the keyboard highlight to the next / previous row that waits to go live, and ⌘L opens the build log of the highlighted row; both listed in ⌘/
- Mac app: a Focus filter (System Settings → Focus → Deploy Center notifications) limits notifications to chosen projects, or to failures, while that Focus is on; a broken live site still gets through
- Claude Code sessions window: "message waiting" says for how long, and "Withdraw …" takes back messages the session has not read yet (asks first; `deploys control unsend`)

- Claude Code sessions window: a session with an open permission question says so ("Waits 3 min for your answer in its terminal"). Only shown: it is answered in the session's terminal, never by Deploy Center
- `deploys checklist [<project>]`: your own points to look at before deploying a project (`checklist add <project|*> "text"`, `remove`), a reminder that holds nothing back; `--json` for the app and the Ship skill
- `deploys lint` checks the settings files of the config folder (window, budget, slo, checklists, limits and the rest) for syntax and the fields each expects, with the rule and the problem; exit 1 on a problem
- `deploys disk free` also removes Deploy Center's own leftovers: `deploys-prs.*` temp folders of stopped runs (older than 6 hours), Node compile cache entries unused for a day, and scan copies of repositories not fetched for 14 days (cloned again when needed). `deploys prs` now sweeps its stale temp folders itself.

- Mac widgets: a new "Mac load" widget shows the load guard's level, free memory and disk, how warm the Mac runs, the heavy checks and whether the load brake is paused (until when); it only shows, a tap opens the app
- `deploys rollback <project> --dry-run` says which deploy a rollback would go back to (its id, commit, age and whether it was live) and what is live now, and rolls nothing back; it is allowed in observer mode, `--json` for scripts. Vercel and Render name the exact deploy their rollback picks; other hosts show the last deploys
- Main window: ⇧⌘C copies the names of the ticked projects, one per line (masked in demo mode); listed in ⌘/

- Main window: with rows ticked, the footer shows how long their builds usually take ("usual build: 2–4 min"), and for how many projects no time is known yet
- MCP: `deploys_handover(hours?)`, a read-only tool over `deploys handover --json`: what still fails, the notes, the counts and the deploy window for the next person on duty

- Claude Code sessions window: sessions that ended or vanished in the last 10 minutes are listed faintly under "Just ended", so a session that drops out is explained

- Claude Code sessions window: a button copies all sessions as a short Markdown list (folder, state, what runs with secrets masked, the reason of stuck ones; no session IDs or paths)

- `deploys disk`: the worktree and git-history checks moved from lib/disk.sh to lib/diskworktrees.sh, so lib/disk.sh is under its 800-line ceiling again (check-size failed after the old-worktrees change).
- Claude Code sessions window: under each session, the last message sent to it from this Mac app ("Sent 2 min ago: …"), kept only in memory, masked and cut

- Claude Code sessions window: a message that looks like a key or password gets a warning and a "Mask it" button, and Send asks once more

- Claude Code sessions window: a session that has waited for a message for 10 minutes or more says so ("Waiting for you for 12 min")

- Claude Code sessions window: a sort choice "Longest idle first" next to "By folder" (the stuck sessions stay on top); remembered

- Claude Code sessions window: a search field (⌘F) over folder, state and running command; every word must appear

- Claude Code sessions window: the title counts the sessions by state ("3 working · 1 waiting · 1 stuck")

- The menu bar's failed list and count, and "Failed deploys" in Shortcuts, now include a project whose very first deploy failed (it showed as never deployed).
- Main window: ⌥↓ / ⌥↑ moves the keyboard highlight to the next / previous failed row, in the order the list shows them, and wraps around; listed in ⌘/. It only moves the highlight
- `deploys handover` adds a line when the month's forecast is near or over the budget of `deploys budget` (as `deploys forecast` says it), so the next person on duty knows before deploying; `--no-budget` leaves out the one billing read, `--json` has it as `budget`
- Main window: when ticked rows are hidden by the search or a filter, the footer says how many ("2 ticked rows are filtered out · Show"), since a deploy takes them along
- Claude Code sessions window: says how fresh the list is ("updated 20 s ago") and has a reload button (⌘R)
- Claude Code sessions window: each session has "Show in Finder" for its folder and "Copy the session ID" (for `claude --resume`)
- Claude Code sessions window: when the sessions cannot be read, the last list stays in grey with how old it is and a "Reload" button, instead of an empty window; the menu bar line hides until a read works again
- Claude Code sessions window: an "Only stuck (n)" switch shows just the sessions that hang
- Claude Code sessions window: the message sheet has templates ("What is the status?", "Run the tests and report", "Commit and push what is finished"); a template only fills the field
- Claude Code sessions window: the running Bash calls of a session unfold, each with its age, number of processes and command
- Mac app: the queue line of each row ("place 4 of 7") is worked out once per state of the queue instead of on every redraw, so long lists with a queue stay responsive
- VS Code extension tests: the test of `activate` no longer races the removal of its temporary folder (it failed CI now and then with ENOTEMPTY)

- `deploys perf brake pause 30m` pauses the load brake for a while (at most 24 hours; `deploys perf brake on` switches it back on): heavy commands start at once, from the Claude Code hook and `perf gate`. In Shortcuts: "Pause the load brake", "Switch the load brake on", and "Relieve the Mac", which lists the idle apps, dev servers and Docker stacks that would help and quits or pauses them only after you confirm.
- "Clean up automatically every day (with backups)" (`deploys disk auto-all on`): the background agent also clears old Claude transcripts, unused worktrees (changes and `.env` backed up) and node_modules of idle projects, once a day and when space runs low.

- `deploys disk free` also removes Claude worktrees (`.claude/worktrees/*`) unused for the set days ("Delete old Claude things after", 3/7/14/30): no commit, change or transcript in that time, no process in them, not the folder of an open Claude app session. Uncommitted changes go to `refs/deploy-center/backup/<name>` first and ignored files such as `.env` to the backup folder; worktrees with more than 200 MB untracked stay. `deploys disk old-worktrees` lists every worktree with its reason.

- `deploys disk clear git-repack`: repositories whose packs hold the same objects many times (at least 20 packs, more than twice the objects' size) are packed again with each object once; history and branches stay. A button in the Free Disk Space window.

- `deploys limit <project> 3/h` (or `10/d`): at most that many production starts of a project per hour or day. Over it, `deploy`, `deploy-changed --yes` and autoship refuse the project like a lock until older starts drop out, or until `--force "why"`; the journal says why. `deploys limit` lists every limit with the starts counted now, `limit <project> off` removes one. Brakes a loop of deploys from a script or a hook

- Status page (`integrations/statuspage`): each project shows its last 30 days as a bar, one block per day (green: a deploy went live, red: one failed, grey: none), with "2 of 30 days with a failed deploy" under it. `historyDays` sets the length (0 to 90, 0 leaves it out); `status.json` has it as `projects[].history`

- `deploys timeline --cost` puts an estimated cost next to each deploy: a build whose length the journal has costs its minutes at your price (`deploys price`), else a Vercel deploy of this month gets this month's Vercel spend shared by its deploys, as `forecast` shares it. A sum ends the list; `--json` has `costUsd` per entry

- `deploys owners set <project> <owner>` records who looks after a project (by name, `platform:name` or a prefix like `shop-*`, in `owners.json`); `deploys owners` lists every project with its owner, and `deploys digest --by-owner` gives each owner their own deploys and failures. The owners travel with `deploys settings export`

- `deploys team-budget set <team id> 20` gives each Vercel team its own monthly limit next to the shared budget. `deploys team-budget` reads each team's spend, projects it to the end of the month like `forecast` and warns near and over the limit (exit 1 when over, for cron and CI). A warning only; it stops nothing. The limits travel with `deploys settings export`

- Claude Code sessions window: "Ask to stop …" asks first and says what the session is doing
- Claude Code sessions window: a session with no Bash call running shows its last step ("last step 3 min ago: Edit")
- `deploys tips` gives one hint per call on something this Mac has never used (a deploy window, rules, a budget, groups, a rollback ...), read from the settings files and the journal; each hint comes once before any comes again. `--all` lists them, `--json` for scripts

- When a list could not be loaded, its last state stays on screen in grey, the banner says how old it is ("as of 12 min ago (09:02)") and has a "Reload" button
- `deploys zones` shows the closed times of the deploy window for the next days in several time zones side by side (`--zones Europe/Berlin,America/New_York`, or the team's zones in `zones.json`), so "Friday from 15:00" reads right everywhere; summer time and half-hour zones included, `--json` for scripts

- The main list works by keyboard: ↑ and ↓ move a highlight between the rows, space ticks the highlighted row, return opens its details (also listed under ⌘/)
- In a narrow main window, saved searches, "Changed only" and the sort order fold into one "More" menu instead of being cut off; its icon is filled while "Changed only" is on
- `deploys deploy-at <project> 18:00 --yes` plans one production deploy for later (at most 7 days ahead). The `--yes` given now agrees to the commit at the head of the branch now: when the branch has moved by then, or the time and its grace (`--grace 30m`) are over because the Mac slept, nothing starts and the journal says why. A closed deploy window and a freeze still hold. `deploy-at list` and `deploy-at cancel <project>`

- The filters that are on (quick filters, platform, repo, search words, "Changed only") show as chips with an "×" under the quick filters, with "Clear all filters", so an active filter is easy to see in a small window
- A queued frontend that waits for the backend of its repo has a "Show <backend> first" link that jumps to the backend's row
- `deploys snooze <project> 2d` leaves a project out of `changed` and `deploy-changed` for 30 minutes up to 30 days; it comes back by itself (`--undo` sooner, `--list` and `--json` show what is snoozed and until when)

- CLI: `deploys slo --by-month` shows each project's share of deploys that worked per calendar month, side by side, marked where it is below the goal; exit 1 when one is below it in the running month
- CLI: `deploys journal-check` checks the journal line by line (broken lines, missing fields, times in the future, unknown results, lines out of order, lines written twice) and names each with its line number; exit 1 on a problem, nothing is changed
- CLI: `deploys ack <project> "why"` acknowledges a failure with one line in the journal; `deploys failing` and `deploys handover` show it as known, `deploys failing --unacked` leaves it out
- CLI: `deploys failing` lists only the projects that fail right now, from the journal and without any network call, with the time since and the reason; exit 1 when one does
- CLI: `deploys pairs` finds projects that are often deployed together (within 10 minutes) and suggests them for `deploys group`; `--within`, `--min`, `--json`
- CLI: `deploys bursts` names deploy storms: days with three times the usual number of deploys or more, with the failures and projects of that day; `--factor`, `--min`, `--json`
- CLI: `deploys by-platform` sums up the journal per platform (projects, deploys, failures, failure rate, median build time), to see which host fails more; `--days`, `--json`
- CLI: `deploys after-hours` counts deploys outside working hours and at weekends in local time, per project, and compares their failure rate with the one inside working hours; `--hours 08-18`, `--tz`, `--json`
- CLI: `deploys heatmap` shows the last weeks of the journal as a calendar in the terminal, one block per day (darker = more deploys, `!` = a day with a failure); `--weeks`, `--project`, `--json`
- CLI: `deploys trend [<project>]` draws one sparkline per project from the journal (deploys a day for 30 days, `!` under each day with a failure); `--days`, `--json`
- CLI: `deploys handover` writes the shift handover from the journal: what still fails, the notes of the last 24 hours, the counts, and whether the deploy window is closed and when it closes or opens next; `--hours`, `--json`
- CLI: `deploys flaky` names projects whose build fails and passes again within 30 minutes without a new commit (a retry helped: a flaky test, a slow registry), from the journal; `--within`, `--min`, `--json`
- CLI: `deploys besttime` names the weekday and hour when your deploys went best and worst, from the journal, and with `--next` the next good slot that the deploy window leaves open
- CLI: `deploys slo` checks each project against a goal for how many deploys work (`deploys slo set 95`, or `--goal` for one run) and exits 1 when one is below it, for cron and CI; from the journal
- CLI: `deploys overdue` names projects that usually deploy at a steady pace and now have not for more than three times their usual gap, from the journal; exit 1 for scripts
- CLI: `deploys buildtimes` shows each project's build time as median, p90 and the longest from the journal, the slowest first; `--days`, `--project`, `--json`
- CI: the weekly run lists its five slowest steps in the run summary (`scripts/ci-step-times.py`)
- A deploy that takes twice its usual time, or has not reached its build after ten minutes, shows "Stuck? Log" next to its state, also while it is still starting
- CI: a pull request that changes only docs, the website or Markdown skips the two macOS jobs (`scripts/ci-mac-needed.sh`); a new `ci-ok` job always runs and is red when any needed job failed
- A row whose newest deploy failed in an earlier run (before a restart, say) shows the first line of that error again, from the history, instead of only "Last deploy … · Error"; the tooltip has the whole text
- Mac app: Shortcuts, Spotlight and Siri actions. "What waits to go live" and "Failed deploys" answer and give the number for an automation, "Status of a project" says whether it is live, waiting, deploying or failed, "Show a project" opens it in the window, and "Deploy a project" asks in Shortcuts first and then goes the window's usual way (deploy window, typed names, the time to undo). The build now writes the App Intents metadata, so the widget settings work on the Mac too.
- `deploys settings diff <file>` shows field by field what importing an export or a backup would change here (a value that changes, comes or goes), not only which files; `--json` for scripts

- `deploys journal backup` copies the journal into `config/backups` (the 30 newest are kept, `--keep`, `--dir`). The chain is checked first: a broken one is copied all the same with `-broken` in the name, said, and the command exits 1. Nothing is written when nothing changed

- `deploys settings backup` keeps dated copies of the settings (the same export, without keys) in `config/backups`, only when something changed, and removes the oldest over `--keep 14`. `settings backups` lists them, `settings import <file>` brings one back, and `settings backup schedule on` makes one every day

- `deploys claim <project> "note"` says "I am on it" for a failed deploy, so nobody else starts on the same failure. A claim runs out by itself (4 h by default, `--for`), `claim --done` lets it go sooner, and `deploys outages` shows the note next to an open outage

- `deploys oncall` says who is on call: `oncall set <name> [--from <date>]`, or a rota with `oncall rota a,b,c` (one week each), `oncall list` for what comes next. The digest (text, Markdown and JSON) names who is on call

- `deploys window test "fri 16:00"` says whether the deploy window would be open at that time (the next Friday, a time today, or a date) and which rule closes it, read in the window's own time zone; exit 1 when closed, `--json` for scripts

- `deploys agenda` lists everything planned for the next days in one list: the daily deploy (with the days `skip-next` leaves out), the morning prepare job, one-off deploys (`deploy-at`) and the nightly check. A run that would deploy while the deploy window is closed is marked with the rule, before it is refused. `--days`, `--json`

- `deploys schedule skip-next [--days 3]` leaves out the next run (or runs) of the daily deploy without turning it off, for a holiday: the job's run on such a day starts nothing and says so in its log and the journal. `schedule status` names the skipped days, `schedule skip-clear` undoes it; a run by hand is never skipped

- `deploys control list --stuck` shows only stuck sessions and exits 1 while one hangs (for scripts); `--folder <name>` shows one folder. The MCP tool `deploys_control_list` takes `stuckOnly`
- `deploys control unsend <session>` takes back a message the session has not read yet; `control list` shows how long one has waited (`pendingS`)
- `deploys control log <session>` shows what Deploy Center handed a session, when and at which step (read only)
- The nightly check (`deploys nightly run`) also removes the session-control records of Claude Code sessions that ended over a day ago (`deploys control clean --days 1`)
- `deploys control list` shows CPU and memory per session (the Claude Code process and everything under it, as `deploys local-sessions` measures them), so a hung test that burns a core stands out from a sleeping one
- `deploys control alert` sends one desktop notification per stuck Claude Code session, with its folder ("shop: a Bash call runs for 25 min"), and the same hang only once; `control watch --notify` runs it each round
- `deploys control watch` prints the session list again every few seconds (`--every S`, default 5) until Ctrl-C; `--count N` and `--json` for scripts
- Claude Code plugin (session_control): the heartbeat notes when a session waits for your answer to a permission question; `deploys control list` marks it with `?` and says so instead of calling it stuck. Nothing is ever answered for you
- `deploys control list` says how long a session that ended its turn has waited for you ("waits for you 12 min"; `waitingS` in `--json`)
- `deploys control limit <word> <min>`: a Bash call whose command contains the word counts as stuck only after that many minutes; `xcodebuild` (45), `docker build` (30) and other long builds have rules built in. `control list --json` names each session's `stuckAfterMin`
- `scripts/flaky-check.sh --history <file>` keeps one line per run and prints the last weeks as a table; the weekly CI run keeps the file in its cache and shows the table in the summary
- "Where is the space?" in the Free Disk Space window, and `deploys disk map`: every folder of 0.5 GB and more on the Mac with what it is (git history, dependencies, worktrees, Claude, Docker, caches, chat media, models, system) and what can be done, the APFS Data volume against what was found, simulator runtimes and files of 2 GB and more.

- Free Disk Space shows how long measuring, checking and freeing run, and how long they took last time. After how many days Claude Code transcripts go is a setting (3, 7, 14 or 30 days; `deploys disk transcript-days <n>`).

- Mac app: "Relieve the Mac" in the performance panel. While the Mac is overloaded (load, memory pressure, heat) it suggests, ranked by what helps, idle heavy apps to quit, dev servers and test browsers to pause, idle Docker stacks to stop and the busiest idle Claude Code session, each with what it frees and one button, plus hints for Spotlight or Time Machine. "Relieve now" runs the ticked ones after one confirmation. Paused processes resume by themselves (calm for 10 minutes, after 30 minutes at the latest, when the app quits; the agent too), and a small local history shows what helped. `deploys perf resume` lists and resumes them
- New: `deploys control` shows the Claude Code sessions on this Mac: folder, state, the Bash call that runs and for how long, and stuck sessions marked with the reason. `control send <session> <text>` hands a message to one session at its next step (`--stop` asks it to stop and report); `control abort <session> --yes` ends a hung Bash call and tells the session why; `control clean` removes the records of ended sessions
- Claude Code plugin: new option `session_control` (off by default) writes one heartbeat per session and delivers messages at the session's next step. It never approves anything and never runs text from a message
- MCP server: `deploys_control_list`, `deploys_control_send` and `deploys_control_abort` (abort asks you to confirm first)
- Claude Code plugin: `/deploy-center:deploys-sessions` and the `session-watch` agent look for stuck sessions and end a hung call only after your yes
- Mac app: a session control panel lists stuck sessions and sends a message, stops a session or ends a hung test
- `deploys disk free` removes finished Claude worktrees (`.claude/worktrees/*` whose PR is merged on GitHub with exactly that commit, no changes, not in use, no transcript for 2 days); branches stay. `deploys disk clear <docker|caches|pip|bun|trash|worktrees-merged>` deletes one category on its own, with a button per row in the Free Disk Space window.

- The main window's header shows the free disk space (checked every minute, orange below 40 GB, red below 15 GB) with a "Free space" button that shows the plan and asks first. The Free Disk Space window starts with what the button frees and groups the rest by who decides.
- `deploys disk free` also deletes Claude Code transcripts older than `cleanupPeriodDays` (14 by default; memory stays), node_modules/.next/.turbo/__pycache__ of projects under the clean roots unchanged for 14 days, and merged, unchanged worktrees. The automatic run leaves transcripts and project dependencies alone.

- `deploys compare <A> <B>` puts two projects side by side (platform, branch, live commit, state, age) and marks what differs; read only, `--json` for scripts
- CLI: `deploys settings export` and `import` move rules, deploy window, budget, groups and the other settings to another Mac in one file, without keys or webhook URLs; import shows what changes first and writes only with `--yes`
- CLI: `deploys slowbuilds` warns when a project's newest builds are more than 40% slower than its usual build time (a new dependency, a lost cache), from the journal; exit 1 for scripts
- Mac app: ticking, clearing and selecting rows writes the list once, and the remembered ticks are saved after a short pause instead of on every row, so large lists stay responsive
- Mac app: the performance panel shows the CPU temperature (hottest die sensor, Apple silicon), coloured by macOS's thermal state, so you can see whether cooling helps. A "Cooling pad on" switch and a comparison (median temperature, fan speed and warm minutes with and without the pad at similar load, from perf/thermal.jsonl) show whether a cooling pad makes a difference
- Team file: a repo GitHub answers 404 for (private, no access, wrong name) is shown as unreadable instead of "no shared file", so approvals and observers no longer drop out silently
- Docker image: carries the standard OCI labels (source, license, version, revision), so GitHub links the package to the repository
- GitLab: a commit whose merge request was still open when first asked is asked again after ten minutes, so the PR count in `changed` catches up
- Railway: accounts with more than 50 projects now see all of them (the project list follows the next page)
- `deploys weeks --by-project` puts the last period against the one before for each project, most failures first
- `deploys changed --min-age 1d` keeps only what has waited that long, and `--sort age|commits|name` orders the list
- `deploys exit-codes 3` explains one exit code and names the commands that use it
- `deploys outages` lists every outage (first failure until the next deploy) with start, end and length, longest first; `--csv` and `--json` for reports
- `deploys quiet-days` lists the days (UTC) without a deploy and without a failure, so holidays can be told apart from a bad stretch
- `deploys <host> logs|url|latest|has` without a project name prints a usage line instead of bash's "unbound variable"
- `deploys timeline --result failed --grep text` narrows the timeline to one kind of entry and to entries whose project or text contains a word
- Heroku: after a 429 the wait the answer names (Retry-After) is respected, instead of a fixed 3 and 6 seconds; a wait over a minute ends the call with the 429 at once
- Security: the Raycast extension picks up minimatch 11.0.10 (advisories about slow patterns and memory use in 11.0.0–11.0.7; the extension only uses it at build time)
- Security: the MCP server bundled into the app uses cross-spawn 7.1.2 (an advisory about command injection on Windows in 7.0.x; the app runs on macOS)
- A row that cannot be deployed here wraps its explanation on a small window instead of cutting it off, and its tooltip says why
- A queued row says about how long it waits ("place 4 of 7 (about 4 min)"), worked out from the usual build time and the number of parallel builds
- Fixed: Firebase Hosting listed only the first 100 sites and Heroku only the first 200 apps; later pages are read now
- Fixed: `./build.sh --install` from a checkout without the MCP packages installed an app without the MCP server ("Connection closed"); it now runs `npm ci` in `integrations/mcp` first, and keeps the installed app when that fails
- Fixed: a `vercel` call that hit the time limit left the CLI's native program running (it could keep a login page waiting); the whole process tree ends now. The tests no longer reach the real `vercel` CLI, which opened "Authorize Device" in the browser.
- Tasks: "Get the token …" next to a routine without one opens it on claude.ai and takes the token you copy there from the clipboard into the keychain (and clears the clipboard), no terminal needed
- New: autoship (`deploys autoship`, Mac app: Settings › Deploy & guard): deploy by itself, but only when every waiting commit matches one of your patterns (full commit message), the preview says ok, the newest commit has been quiet for a while and the day's limit is not reached. It deploys exactly the commit it checked, from this Mac; auto-deploy at the host stays off. Off until you turn it on; no patterns, no deploy
- New: tasks (`deploys tasks`, Mac app: Settings › Tasks), a scheduler for Claude. Prompt blocks of your own (four come with it: ideas & improvements, bugs, UI/UX, tests & docs) go to a Claude Code routine in the cloud for the repos you pick, once, hourly, daily or weekly, Sonnet by default. With several Claude accounts each has its own routine, and a task goes to the account signed in now; one without a routine sends nothing and asks to be set up. The routine opens a few pull requests and never deploys. Off until you switch a task and the schedule on; once a slot, at most 30 sends a day. See docs/TASKS.md
- A new desktop widget "Today" (Mac, small, medium, large): open Claude Code sessions, today's deploys, merged and conflicting pull requests, and the Mac's load with free memory; the large size lists what needs you. Add it with right-click on the desktop › Edit Widgets › Deploy Center › Today
- New `deploys disk`: where the disk space goes (worktree build folders, Docker, package caches, Xcode, `~/Library/Caches`, Trash, Claude folders), measured in parallel with a time limit. `deploys disk free --yes` frees only what comes back by itself (also temporary files older than 3 days that no process uses); local APFS snapshots and unassigned space are shown; `deploys disk schedule on --yes` lets the perf agent do it when less than 100 GB are free. Mac app: Free Disk Space shows the categories and a "Free space" button with a confirmation and a notification. `deploys clean --yes` now exits with an error when a folder could not be removed
- Mac app: the performance panel shows gauges for memory, load per core, swap and free disk in the guard's colours, the last 60 minutes as charts with the limits as dashed lines, and the biggest consumers as bars. The perf agent keeps one line a minute for 24 hours in `perf/history.jsonl`
- `deploys clean --docker` also empties Docker's build cache older than 3 days and dangling images (never containers, volumes or tagged images); the daily `clean schedule` does it too. `clean schedule status` shows the right minimum again
## 0.16.0 - 2026-11-28

### Highlights

- The Mac keeps breathing: the performance guard holds heavy checks earlier, stops dev servers of finished work and idle Docker stacks, and can quit apps you pick when memory runs out
- Left-behind work is rescued every hour to draft pull requests, and a weekly cleanup removes merged worktrees and branches
- `deploys morning` sums up the night in one file and one notification; nightly deploys can skip projects whose newest build failed
- `deploys perf mcp` shows which MCP servers run, what they cost and where they are never used
- A switch for keeping idle Claude sessions going

- New `deploys perf mcp`: the MCP servers Claude Code sessions run on this Mac, by name, with processes, memory, sessions and tool calls in the last 7 days (from the transcripts, read-only), and a suggestion where one could be off; also in the Mac app's performance panel. Nothing is changed in any Claude setting
- Desktop sessions: a switch for keeping idle sessions going, `deploys desktop-sessions nudge on|off|status` and a toggle in the menu (`~/.config/deploys/nudge.json`); Deploy Center only stores it, whatever nudges idle sessions reads it
- New `deploys perf install --stop-finished --yes`: dev servers whose Claude session is archived or done, or whose branch's pull request is merged or closed, are stopped after 10 minutes at any load, with a notification and a journal entry; `deploys perf finished` shows them first
- Mac app: Settings → General can quit apps you pick (with a one-click "not needed" suggestion and their memory) when the Mac is red with memory pressure for 5 minutes and shedding did not help: only apps in the background, unused for 30 min, biggest first, one at a time and only like ⌘Q; optionally their windowless helpers too. Never Claude, terminals, Xcode, the Simulator, Finder or Deploy Center. `deploys perf clean` shows what would be quit. `deploys perf gate` runs heavy commands at background priority (`taskpolicy -b`) while the Mac is busy (`"lowPriority"` in `perf.json`)
- Performance guard: heavy checks wait from a load of 1 per core (was 2.5, now also over five minutes), and more than 3 GB swap in use makes the Mac yellow (`maxLoadPerCore`, `maxSwapUsedMB` in `perf.json`). New `deploys perf install --shed --yes`: under memory pressure the agent stops dev servers nobody uses any more (archived or done sessions, no client on their port for 30 min) and idle Docker stacks without a database, with a notification and a journal entry; `deploys perf clean` and `deploys perf shed` show what it would stop
- Weekly cleanup: `deploys repos clean` removes worktrees whose branch is merged or gone (also under `.claude/worktrees`) and merged local branches, after rescuing left-behind work; dry run by default, `repos clean schedule on` runs it Sundays at 04:00
- Left-behind work is rescued on its own: `deploys repos rescue schedule on` saves, every hour, the work of archived sessions and of folders idle for a day to draft pull requests (never a running session's folder, never a public repo, at most 3 per run and 10 per day; `rescue --auto` shows first)
- New: `deploy-changed --skip-failed` (also on `plan` and `schedule daily`) leaves out a project whose newest build failed at the commit that would go out; a newer commit, such as a fix, still goes. `--between 03:00-05:00` makes a scheduled run that launchd starts late (the Mac slept) start nothing
- New: `deploys morning` sums up the night: deployed, failed, merged pull requests, handed to autofix and still waiting, as a text file and one notification; `deploys morning schedule on 08:00` runs it every morning

## 0.15.0 - 2026-11-27

### Highlights

- Pull request upkeep: `deploys prs` keeps your open pull requests in every repo free of merge conflicts and merges them, every 5 minutes if you turn it on
- Claude desktop sessions of every account on this Mac: done but still open, stopped (limit, error, cut off), with "Open in Claude"
- Left-behind work: `deploys repos stranded` finds uncommitted or unpushed work, `rescue` saves it to a draft pull request
- `deploys lock`, `deploys more`, `deploys help <command>`; eight more known build failures with a hint
- iPhone app: Render auto-deploy switch behind Face ID, private Live Activities, better contrast

- New: `deploys repos stranded` finds work left behind in local checkouts and worktrees (uncommitted changes, commits on no remote), those of archived Claude sessions first; `deploys repos rescue <folder> --yes` pushes it to a new branch with a draft pull request without touching the folder, and refuses secrets, tokens, big files and build output. In the menu bar: "Left-behind work: N folders", a click asks first ([docs/REPOS.md](docs/REPOS.md)).
- `deploys desktop-sessions` also finds stopped sessions (usage limit with its reset time, API error, a turn cut off mid-way; not ones you stopped yourself) idle for 10 minutes, with a link that opens each in the Claude app; the menu lists them with "Open in Claude" and can notify (opt-in, once per stop point, capped). The account in use is read from `~/.claude.json` (`accountUuid` only). Nothing is resumed automatically: there is no clean way to do that from outside the app ([docs/LOCAL-SESSIONS.md](docs/LOCAL-SESSIONS.md)).
- New: `deploys desktop-sessions [--json]` and a menu line "Done, still open: N across M accounts": the Claude desktop app's Code sessions of every account on this Mac, which are done (all pull requests merged or closed, nothing running, nobody asked) but not archived, with a notification for new ones. Read-only; archiving stays with the Claude app's "Auto-archive sessions when their pull request closes" setting in each account ([docs/LOCAL-SESSIONS.md](docs/LOCAL-SESSIONS.md)).
- `deploys prs`: your open pull requests in every repo, kept free of merge conflicts and merged. It merges the base into a conflicting branch (Claude Code resolves what git cannot, and pushes only when the checks pass), lets GitHub update branches that are behind, and merges green ones; never a rebase, force push or `--admin`, one attempt per commit, caps per pass and day, busy local sessions skipped. Off until you turn it on; `deploys prs schedule on` runs it every 5 minutes, the menu shows "PRs: 2 conflicts, 3 merged today", Settings > Deploy has the toggles (docs/PRS.md).
- Log masking: a password or secret without spaces keeps what follows a `;` or `,` again (`password=x;next`); only a value with spaces (also after a `,` or `;`) takes the rest of the line.
- Docker scheduler: stopping it also ends the job's own child processes where there is no `timeout`.
- Link `deploycenter://log?project=name` (or `platform:name`) opens that project's build log, read only like `select`; scripts and notes can point straight at a failure. The outage banner also watches GitLab's status page, but only while one of your projects lives on gitlab.com.
- Website and docs: the home page, FAQ, `llms.txt`, guides index, READMEs, plugin and Raycast listings now name all 16 providers; SECURITY.md, the security model and UNINSTALL.md list the endpoints, keychain items and token revocation of Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank and Deno Deploy.
- Website: the browser bar follows a manually chosen theme, a theme change reaches other open tabs, the copy buttons on guides work without the clipboard API and announce "Copied" to screen readers, the style sheets load in parallel, and `/favicon.ico` exists.
- Website: the German docs (`docs/*.de.md`, 27 pages) are on the site at `/de/docs/`, linked from the German pages and with `hreflang` to the English page.
- Website: three new guides, on the performance guard, `deploys forecast` and `deploys env-diff`.
- Quiet hours are read in one place (`QuietHours`), so notifications, reminders and the digest cannot disagree about them.
- VS Code: an address from the CLI's output (the deploy, the preview, the dashboard) is opened in the browser only when it is `https://` (or `http://` to this machine): no `javascript:`, `file:` or custom scheme.
- MCP: the server's instructions name every tool that returns untrusted data (listed from the code, so `deploys_preview` and `deploys_journal_search` are no longer missing); `deploys_journal_search` has an `offset` (read past the newest matches) and reads the journal columns by their header names; the server says its title ("Deploy Center").
- `deploys lock <project> "why"` closes one project for starts until `deploys unlock <project>` (no time window, unlike `freeze`): `deploy`, `deploy-changed` and groups refuse it like a closed window, only `--force "why"` goes ahead and the journal says so. `deploys lock` lists the locks. A group member named `*` is no longer expanded against the current folder.
- CLI: `deploys help <command>` is `deploys <command> --help`. The environment table of docs/CLI.md and the man page now name 30 more `DEPLOYS_*` settings (scan, check, Amplify, GitHub Pages, Railway, Render, Netlify, hook store, GitLab, performance guard, update base).
- Notify and status page: a rejected post shows the first line of the answer (Slack, Discord, Teams say what is wrong); `--link` / `DEPLOYS_NOTIFY_LINK` must be `https://` (no `javascript:`); an unknown `DEPLOYS_NOTIFY_TZ` is refused; the temp file with the message goes on Ctrl-C and TERM; `DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS` allows a ntfy server in your own network; ntfy messages open the link on a tap; the status page reads the Linux journal (Docker cron, runners) and sends a user agent.
- CLI: Tab completion knows the flags of `ai`, `autofix`, `ci`, `changed`, `notes`, `diff`, `costs`, `scan`, `check`, `journal search` and `nightly`; a `<NAME>_CMD` key command that prints nothing now shows its own last stderr line (masked); GitLab calls over curl say why a connection failed (certificate, DNS, timeout) instead of `HTTP 000:`; a hook's branch name is URL-encoded in the commit lookup.
- CLI polish: a huge `--days` value gets the normal error (no raw bash message); `budget set 0` is refused (it would stop every `deploy-changed --yes`; use `budget off`); `export --what costs --days 365` says the costs cover 90 days; the typo hint no longer suggests `fly, hook` for `deploys foo` (only enabled providers, distance 2 from five letters); `status --watch` draws control characters only on a terminal (`DEPLOYS_WATCH_EVERY` sets the 10 s); `perf clean` ends survivors of a test browser's process group; a plain `.sql` file is no longer a red migration (numbered files and migration folders are); DigitalOcean and Netlify join their pages once and say when a page is no list; a half-installed git hook is rolled back.
- New: `deploys more` lists the extra commands that live in `lib/x-<name>.sh` (one file per command, found by `deploys` without a change to the main script); `deploys more <command>` shows its usage ([docs/EXTRAS.md](docs/EXTRAS.md)).
- The delivery figures ("Deploys a week") divide by the days the journal really covers (it keeps the last 500 entries), so a busy Mac no longer shows too few. Esc no longer closes a message with an Undo or Cancel button (the rollback countdown stays stoppable by a click). The watch after a deploy cleans up after itself when a newer deploy starts.
- MCP: `deploys_ci` and `deploys_sessions` answer only for the repos of your own projects (`DEPLOYS_MCP_ALLOW_REPOS` adds more, `*` allows any); the schema's `maxLength`, `enum` and pattern messages are enforced and named; a partial failure (exit 1 with a list) keeps the typed result and adds `warnings`.
- GitHub Action: with `deploy: true` or a dry run, the count, risk, `fail-on-risk`, `max-cost` and the plan speak only about this repo's projects (as the real deploy already did); `deploy: True` (a typo) warns; `deploy: true` under `pull_request_target`, `workflow_run` or `issue_comment` is refused unless `allow-untrusted-event: true`; the PR comment is found by its author, so a look-alike comment cannot block it.
- Docker scheduler: jobs run with `DEPLOYS_READONLY=1` and a changing flag or sub-command (`freeze clear`, `doctor --fix`, `digest --post`) is refused when the file is read; `docker stop` ends it at once with 143 (no more waiting for the job, no stray temp file); the heartbeat has its own ticker so a long job no longer makes the container "unhealthy"; `DEPLOYS_PING_URL` pings a dead man's switch after each job that worked.
- Claude Code plugin: the deploy question can no longer be skipped by `command deploys deploy`, `env`, `nohup`, `time`, `sudo`, `xargs`, `eval`, `deploys --config x deploy`, `(…)`, `{ …; }`, `for`/`if` bodies or `$D deploy web`; a second question before a command switches a safeguard off (`autodeploy allow`, `prepare run --yes`, `cancel`, `ignore`, `freeze clear|remove`, `guard schedule off`, writes to `window.json` and the other rule files, and Edit/Write of them). The ship skill pins `--sha`, the ship reviewer may read `window` and `ci`. The performance hook: `git commit -m "perf wait"; npm test` is no longer exempt; `bash -c`, `env`, `caffeinate`, `sudo`, `npx -y`, `node_modules/.bin/`, `cargo`, `go`, `pytest`, `make`, `gradle`, `mvn`, `npm ci` and `docker compose up --build` are held too (`DEPLOYS_PERF_HEAVY_EXTRA`, `heavy.txt` for your own).
- Faster: the first-start check no longer reads and decodes the whole journal, the history window builds its name list once per reload instead of once per row (demo mode), the failed-builds search takes the failed list once per read, and the logo cache sweep at start runs in the background.
- Deploy window: a date that is not `YYYY-MM-DD` (or does not exist) is refused when saving instead of being ignored silently; the tooltip of the footer note names the weekdays in the app's language. Nightly: picking another hour keeps minutes set by hand (`03:30` becomes `04:30`, not `04:00`).
- Security (CLI): `af_mask` now covers Google OAuth (`ya29.`, `GOCSPX-`), Shopify, PyPI, Docker, Twilio, Mailgun and 1Password tokens, `curl -u user:pass`, passwords with spaces, escaped quotes and a `/` inside a database password; journal details are masked when written; hook URLs are refused for every spelling of a private IPv6 address (`0:0:0:0:0:ffff:7f00:1`, `::127.0.0.1`); a Heroku, Netlify or Cloudflare API base that is not `https://` is ignored.
- CLI fixes: `deploys certs` and `Retry-After` dates are read with the C locale (they failed under `de_DE`); the shared team window over midnight (22:00–06:00) belongs to the day it started and each window of a list reads its own time zone; `ghpages` finds the run of its own `workflow_dispatch` (not a parallel push run); `team list` without repos exits 0; `team add ../x` is refused; `creds` says "not set up" (exit 0) for a provider without a key and "NOT accepted" (exit 1) only for a refused key; `<command> --help` for an unknown command exits 2.
- iPhone app: a deploy that is followed again after a restart goes on with its old clock (progress and the 20-minute limit do not start over); a 502 or 504 on "Deploy" looks for a build that may have started instead of inviting a second tap; a refused key (403) or a spent rate limit while following stops or waits instead of polling silently; a build that someone else canceled is shown as canceled, not as a failure; a project that was never deployed is listed as waiting ("never deployed") instead of "up to date".
- iPhone app: the Live Activity of a deploy hides the project name on a locked screen (`.privacySensitive()`), and with "Unlock on open" its title is just "A deploy"; the background refresh keeps its short timeouts when a foreground load was already running (and the foreground keeps its own).
- iPhone app, accessibility: red, green and blue text (errors, "live now", "deploying", the Mac connection) now reaches the 4.5:1 contrast on a white background; the health card says "good", "watch" or "poor" in words, not only by color and heart; VoiceOver reads the saved money of the widget; the camera scanner's Cancel button is at least 44 pt.
- iPhone app: the health card no longer decodes the whole history cache once per project at every redraw; the cache is read once and held in memory, and written in the background.
- iPhone app: Siri and Spotlight know two more phrases with a project: "Open Atlas in Deploy Center" and "Prepare a deploy of Atlas in Deploy Center" (the latter only opens the confirmation; Face ID is still asked). "What waits" says "nothing read yet" as an error instead of returning -1 to a Shortcut. `scripts/check-shortcuts.py` checks every phrase in English and German.
- iPhone app: a Render service's detail page can turn auto-deploy off (and back on, "On Commit") behind Face ID; this is the setting that saves build minutes. For Vercel the page points to the Mac app, because turning it off there disconnects Git.
- iPhone app: the project list sorts names like a person ("app2" before "app10", umlauts in place, a fixed order for equal names); "Deploy all" lists five names and "and 35 more" instead of a wall of text; a Vercel team slug pasted as the team id is caught when saving; a failed read of running builds is explained in the app's language.
- Owner check (Touch ID or password) now also guards the weak spots next to it: switching the owner check itself off, loosening or emptying the deploy window, saving a rule that deploys, switching on "Claude fixes new findings", the weekly review and the 10-minute autofix check, and removing an account (which now asks first and says the key cannot be restored). "Reset to defaults" no longer touches the owner check, the migration tick, the single-deploy confirmation, demo mode or neutral notifications. Keychain entries of accounts are never synced to iCloud.
- "Neutral notifications" now also covers reminders, the day and week summaries and the cloud-session notes (pull request titles and branches of private repos no longer reach the lock screen). Cloud sessions: the "seen" memory is no longer pruned while a repo could not be read (no flood of "n sessions done" afterwards), the buttons open links through the safe opener, repo and branch names follow demo mode, and the icon buttons have spoken labels. Demo mode now also masks one- and two-letter project names, as whole words.
- The page check and the certificate check follow redirects only to https and public hosts (also by DNS: no localhost, private, CGNAT, 0.0.0.0/8 or unique-local IPv6 addresses, no cloud metadata address); one shared rule replaces two different ones. The script calls of the app no longer inherit the whole environment of the app: only `PATH`, `HOME`, locale, proxy variables and the hosts' own `DEPLOYS_*`, `VERCEL_*`, `RENDER_*`, `GH_*` … variables (an `ANTHROPIC_API_KEY` or `AWS_SECRET_ACCESS_KEY` in the app's environment stays out).
- Races: two quick clicks on a project's deploy ask the deploy window and the project name once; a rollback no longer overwrites a deploy of the same project that waits or runs; ⌘↩ twice starts one run, not two (one Touch ID prompt); "Recalculate" in the savings simulator no longer starts two simulations at once; a single deploy asks the deploy window once instead of twice. Claude connection: switching "Let Claude deploy" off now follows the real configuration (it stays on and says why when the config could not be written), and the config of Claude Desktop is not overwritten when Claude changed it while Deploy Center was merging.
- Fixes: the spoken summary says "1 project waits" / "1 Projekt wartet" / "1 läuft"; the voice stays quiet in quiet hours; a health path with a comma in its query (`/search?q=a,b`) is one path, and a site link with a path or query gets the check paths on its origin; search operators separate at tabs and no-break spaces; a rollback link or compare link is left out when neither branch nor commit is known; Render private services open their own dashboard page; a broken journal line with a huge or invalid duration can no longer crash the app; a project name with a tab no longer shifts Spotlight fields; autofix failure causes are kept per host and project; a failed notification leaves a line in the log; success notifications are cleared when you come back to the app.
- Accessibility and readability: the messages list says "Success:" / "Error:" as words, hides the status symbol from VoiceOver and shows the date for messages of another day; the Nightly repo buttons name their repo; the heatmap cells name their time block; the filter chips say "on" or "off"; a running deploy's timer is read in minutes instead of changing every second; build-log error lines, the autofix and disk-clean errors, the first-start warnings and error texts use the darker red and orange that reach 4.5:1 on a light background; the Settings window can be enlarged; the careful confirmation (more than three projects) answers Esc as Cancel and names ⌘D; dates in Nightly, Autofix, Guard, History and Goals follow the app language.
- Eight more known build failures with a hint and, where there is one, a command to copy: module not found, TypeScript errors, no disk space (ENOSPC), build timeout, Prisma client not generated, Python package resolver, 429 too many requests, DNS (ENOTFOUND). "More" shows the number of failures since the messages were last opened (red). Token limits: "T" and "t" are no longer read as thousands; "Tsd." is.
- Repo upkeep: `deploys repos status|sync --yes` keeps the local checkouts of your projects on top of `origin/main`. A clean checkout on main is fast-forwarded; one on a branch that is merged (squash merges too, or a merged pull request with the same head on GitHub) goes back to main and the branch is deleted (its commit is noted so it can be restored); a branch with work of its own is only reported; changes, conflicts and a running merge or rebase are never touched and show as "needs you". Merged, unchanged, idle worktrees are removed. `deploys repos schedule on` runs it every 30 minutes and at login at low priority. New window "Repo Upkeep" (Deploy menu) with a "Sync now" button, and the read-only MCP tool `deploys_repos` ([docs/REPOS.md](docs/REPOS.md)).
- Local session counter: `deploys local-sessions [--json]` lists the Claude Code sessions on this Mac (title, folder, idle time, CPU, RAM) and finds tasks that should have been bundled: more than 3 sessions on one repo, each started within 10 minutes of the one before, and the same task running twice; two sessions in one folder and sessions idle for over an hour are flagged too. The count turns yellow only at 30 (`deploys local-sessions set max-local|bundle-to|burst-min`). The menu shows the count with a green or yellow dot and a "Bundle tasks" menu with the extras; ending a session always asks first (`deploys local-sessions stop <pid> --yes`). Read-only MCP tool `deploys_local_sessions`. The number of running cloud sessions cannot be read on the Mac; `deploys sessions` shows them as GitHub sees them ([docs/LOCAL-SESSIONS.md](docs/LOCAL-SESSIONS.md)).
- Performance guard: a Docker stack that is started again after an idle stop is left alone for 24 hours instead of being stopped again on the next pass.
- Cloud sessions: `deploys sessions` and a "Cloud Sessions" window (menu bar → Cloud Sessions) show which Claude Code cloud sessions finished, wait or seem stuck, read from GitHub (session branches `claude/…`, their pull requests and the `Claude-Session` commit trailer). A Mac notification when sessions are merged ("room for 2 new ones"), when a pull request waits and when a session seems stuck. Repos to watch: `deploys sessions add <owner/name>` (kept in `sessions.json` in the config folder). New read-only MCP tool `deploys_sessions`.

## 0.14.0 - 2026-11-25

### Highlights

- Performance guard: how full the Mac is as a green, yellow or red dot in the menu bar, heavy checks that wait for room (`deploys perf gate` and a Claude Code hook), hung and orphaned process trees stopped, Docker stacks stopped and woken with a click
- Vercel token in the keychain (`deploys vercel set-key`); costs and the budget brake read Vercel charges again
- New commands: `deploys preview`, `domains`, `forecast`, `env-diff`, `group`, `prepare` and `self-update --check`; eight more read-only MCP tools
- Mac app: owner check asks for Touch ID for more actions; the menu bar says what waits and what failed
- Faster and steadier with hundreds of projects (`deploys changed` no longer hangs on macOS bash 3.2)

### All changes

- Mac app: the performance guard's green, yellow or red dot now shows in the menu bar (it is drawn into the icon; a second image next to it was dropped by macOS).
- Mac app: the main window shows how full the Mac is next to the build costs ("Mac: room to spare", busy, overloaded); a click opens a panel with the reason, the biggest consumers, the processes and the Docker stacks, each with Stop or Wake.

- Hook sites: a name that cannot be looked up is refused instead of passed on to curl unchecked (use `--allow-private` to keep the old way); the private-address list now also covers 198.18.0.0/15, multicast and reserved IPv4, NAT64, 6to4, Teredo, documentation and site-local IPv6.
- Fix: since the Vercel token change, `deploys costs` read no Vercel charges and the budget brake of `deploy-changed` did not hold (the token helper was missing in the parallel cost reads). The keychain is also read once per run and never from the caller's input.
- Vercel: `deploys vercel set-key` keeps a Vercel token in the keychain (`deploy-center-vercel`), and every `vercel` call of deploys gets it in its environment (never as an argument). The CLI login renews itself on each run; several runs at once could lose that race and open a browser "Authorize Device" page nobody asked for. Without a token the CLI login is used as before.
- Performance guard: `deploys perf status` shows how full the Mac is (memory pressure, swap-out rate, load, the biggest consumers), `deploys perf gate` and a Claude Code hook hold heavy checks until there is room, `deploys perf clean` finds orphaned dev processes and test browsers, `deploys perf reap` sorts every process class (checks, test browsers, MCP servers, npm exec, dev servers) into in use, hung, orphaned or unused and stops hung and orphaned trees, `deploys perf consumers|stop|wake` shows Docker stacks, simulators and caches and stops or wakes a Docker stack (never its data; idle stop is opt-in), and the menu bar shows a green, yellow or red dot. MCP: `deploys_perf`. Docs: docs/PERF.md.

- MCP: four more read-only tools over the journal commands: `deploys_health`, `deploys_weeks`, `deploys_streak` and `deploys_when`.
- Mac app: with the owner check on, showing the iPhone QR code, switching an account, running Autofix by hand and turning the nightly check off ask for Touch ID too; a log line "exited with 0" is no longer taken for the error; a failed deploy keeps one notification per project instead of a pile.
- Fix: `deploys changed`, `plan` and `ai` hung for minutes with a few hundred projects on the macOS bash 3.2: a whitespace check on the whole list was quadratic. It is a glob match now (`nonblank`).
- Tooling: `scripts/bench.sh` closes stdin and stops a run after `BENCH_TIMEOUT` seconds (default 120), and the CI step has a 10 minute limit; a hanging benchmark no longer cancels the whole test job.
- Two-person rule: an approval (review or `deploy-approved-by:` label) only counts from an account that may push to the repo (admin, maintain, write); triage and read-only accounts, and accounts whose permission cannot be read, no longer count. An issue counts for a commit only when it names at least 12 characters of its sha (7 matched by accident).
- Tests: the VS Code test that registers the commands no longer fails now and then on Linux (the temp folder was removed while the CLI still wrote into it); removing it is retried.
- Fix: `deploys fly set-key` saved a `FlyV1 …` token with its space unquoted, so the keychain kept only `FlyV1`; it is quoted now.
- Widgets: the saving ("≈ $12/mo saved") and the times follow the language of the app, not the system language, as the texts do.
- MCP: four new read-only tools over existing commands: `deploys_domains`, `deploys_forecast`, `deploys_env_diff` (names only) and `deploys_preview` (framed as untrusted data).
- Mac app: "Copy for Claude" masks secrets before it cuts the log, so a private key that begins above the excerpt no longer slips through; a token limit like "1,5m" is 1.5 million, not 15 million.
- Tooling: `scripts/check-build.py` (and a CI step) fails when `Package.swift` and the release build name a different minimum macOS or Sparkle version.
- Mac app: times and dates in the window, rows, toasts and the quiet-hours picker follow the app language, not the Mac's region; "1 project copied" and "1 message cleared" use the singular; the Autofix PR link goes through the safe-link check; "Show the first-start guide again" is greyed out (with a hint) while no project builds on every push.
- New: `deploys clean` frees disk space held by old git worktrees: build output (`node_modules`, `.next`, `dist` …, only what git ignores) in worktrees unchanged for 2 days, and with `--worktrees` whole worktrees that have no changes and are merged into `origin/main` (`git worktree remove`, the branch stays). Without `--yes` it only reports. `deploys clean schedule on` runs it daily when the disk runs low. Folders in `~/.config/deploys/clean.json` (`{"roots":["~/Code"]}`).
- Autofix: the hand-over caps (default 6 a day, 2 per project) can be set for good in `~/.config/deploys/autofix-limits.json` (`{"perDay": 20, "perProject": 5}`); `0` means no cap. The environment variables still win.
- Guard: the notification says why auto-deploy was turned off ("its allowance ended", or "auto-deploy was on and no allowance covers it") and what went wrong when a switch failed (the first error, short, tokens masked); `guard status --json` has a `reason` per action.
- Fix: `deploy-changed --yes` that could not read anything names a closed deploy window first again (it said "Could not tell" before the window was checked).
- Mac app: "Link repo …" on a project without a Git source names its repo (stays on this Mac) so its commits show; hovering a waiting project shows who pushed, when and how many files changed. The two figures of the savings banner open popovers that show where they come from.
- Fix: `deploy-changed --yes` in a closed deploy window stops with the window's reason before it reads any platform (since the "no platform is on" stop it said that instead).
- Website: `scripts/check-a11y.py` (run by CI) checks WCAG 2.2 AA basics on every page and on the color tokens: contrast of text, links and buttons in dark and light, a skip link, one `<main>`, labelled navs, heading order, form labels, names of links and buttons, and reduced motion. Docs tables without a header row now mark the first cell of each row as a row header for screen readers.
- `deploy-changed --yes`: a closed deploy window now stops it before any platform is asked (it said "could not tell" first when nothing could be read).
- `deploys self-update --check [--json]`: says whether a newer CLI release is out and prints the command that updates this copy (install script, Homebrew or Docker). It only checks: nothing is downloaded or installed. Exit 10 means an update exists, 1 means the release list could not be read (offline, proxy).
- Fix: `deploy-changed --yes` in a closed deploy window says "No deploys now" again before it reads any platform; a run with no platform on ended with "Could not tell what has changes" instead.
- Examples: four presets (`examples/presets/`: solo, agency with 20 client sites, monorepo with previews only, student budget), and two `hooks.d` examples: `pre-deploy-backup` (saves your settings before a start) and `post-deploy-smoke` (asks a URL after a start). `tests/examples-tests.sh` checks them all with no account.
- Mac app: the menu bar says "5 waiting, 2 failed" and lists the failed projects; the "Claude found" hint says what connecting gives and never comes back after you close it.
- `deploys prepare on 08:30 --when-green --no-freeze`: a conditional morning job that gets a deploy ready and starts nothing, unless `--yes` is stored in the entry (and never through a closed deploy window).
- `deploys group`: your own ordered groups ("first api, then web"); a run waits for each member and stops at the first failure, and never starts without `--yes` or a "y" on a terminal.
- `deploys env-diff <project>`: environment variable names in production but not in preview (Vercel), names only, never values.
- `deploys forecast`: this month's build cost so far, projected to month end and shared by project (an estimate), with a warning near the `budget` limit.
- `deploys domains [--warn 30]`: custom domains apart from the platform's own addresses, with the days their certificate has left; exit 1 inside the threshold.
- `deploys preview <project>`: what a production deploy would do (waiting commits, files, risk check, matching rule, deploy window, budget, verdict) in one view; it starts nothing.
- Speed: reading a list of 200 projects with their GitHub state starts about half as many `jq` and `tr` processes (the repo name, the cache name and the pull request count are worked out without them), 4.1 s to 3.0 s in `scripts/bench.sh` on a Linux container; the output is unchanged (`tests/perf-tests.sh`). `scripts/bench.sh` times the CLI against a made-up platform with 200 projects.

## 0.13.0 - 2026-11-23

### Highlights

- Nightly security check on every repo (OSV-Scanner, gitleaks, Semgrep), with a history view and freeze import from an ICS calendar
- Mac app: shortcut sheet (⌘/), why-is-this-waiting line per row, error-pattern hints, cost forecast, several accounts per host, health score
- iPhone app: timeline of recent deploys, failure-cause hint, open outages, Dynamic Type rules
- New host Northflank (opt-in); Koyeb and Deno Deploy read every page; more reliable times and escaped keys on other hosts
- Timeline and recovery in MCP, Raycast, Alfred, the widget and VS Code; German docs for every page, a troubleshooting page and a security model page

### All changes

- `changed`, `deploy-changed` and `plan`: when no platform could be read at all, they now stop with the error (exit 1) instead of printing a stray table header, "Would deploy these .", `command not found` lines or a jq error (exit 2).
- Budget: when Vercel billing gives no answer at all (no key, not logged in), `deploys budget` and `deploy-changed --yes` now say the spending could not be read (a warning, or a stop with `--strict`) instead of ending with a jq error.
- Widgets: while a build runs the widgets look again every 5 minutes (instead of 30), and once the picture is out of date (the app has not run for three hours) every hour, which spares the daily reload budget.
- iPhone app (fix): a cancel of a followed deploy that came too late (the deploy had finished) no longer hides the failure of a later canceled build of the same project.
- Providers (security): Heroku and Railway escape the key in the curl config line like the other hosts do, and refuse a key with a line break in it without sending anything; before, a quote or line break in `HEROKU_API_KEY` or `RAILWAY_API_TOKEN` could add curl directives.
- iPhone app (Dynamic Type): the four numbers above the list and the "Recent deploys" rows follow one set of rules, tested for every text size; at accessibility sizes the time moves under the project name and titles are no longer cut off.
- Providers: Deno Deploy lists every project of the organization, not only the first 100 (it reads the next page while a page is full).
- Website: a guide (English and German) for `deploys doctor` and `creds`.
- `deploys ignore`: a damaged `ignored.json` is named and left alone (exit 1) instead of ending with a jq error, a stale lock and a temp file.
- Providers: Koyeb lists every service, not only the first 100 (it reads the next page while a page is full).
- AI usage: a damaged `ai-usage.json` no longer makes the monthly token cap count nothing for ever (it starts again), and no temp file is left behind.
- Fix: `deploys exit-codes` printed the rest of the script after its table; it now prints only the table.
- Docs: `DEPLOYS_ANTHROPIC_API` (the address `deploys ai` talks to) is in the CLI reference and the man page; CI now fails when a `DEPLOYS_*` variable the scripts read is named in no docs page.
- Providers: Deno Deploy, Firebase Hosting, Fly.io, GitHub Pages, Heroku, Koyeb and Railway read a time written with an offset (`2026-11-05T12:00:00+02:00`) correctly; before, the row had no "last deploy" time. Z times, with or without fractions, are unchanged.
- iPhone app: "Recent deploys" (clock button above the list): the deploys of all projects in one timeline, newest first, grouped by day (today, yesterday, then the date) for the last 7 days, with the failures of each day counted. Read only; works offline from the last history read.
- Website: guides (English and German) for `deploys certs`, `idle` and `metrics`.
- CLI: per-project overrides in `rules.json`: `"overrides": {"vercel/docs": {"minAgeHours": 1, "skip": ["api waits a day"]}}` changes a number or flag a rule already has for that project (a pattern like `vercel/*` works too) and `skip` switches named rules off for it; `rules check` says "the rule is switched off for ...". Overrides add no new conditions.
- CLI: `freeze import` closes only the evening of an event that ends at midnight of the next day (it used to close both days).
- Fix: `DEPLOYS_CI_IGNORE` now leaves out check runs by name (GitHub Actions jobs), not only commit statuses, so an optional check that is always red no longer blocks `deploy-changed --when-green`.
- Docs: the website's Hosts section now has Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb and Deno Deploy and the table of what each host can do; the README host lists (also the German one) name every provider.
- Docs: German versions of Autofix, Bug scan, Safe deploys, Team mode, GitLab, Claude in the app, Claude Code, Widgets and iPhone, Adding a host, Adding a git host and Uninstall (`docs/*.de.md`); README.de.md links them.
- Docs: a guide for moving from auto-deploy to one deploy a day (`docs/MIGRATING.md`) and a plain-language security model page, both also in German.
- Providers: Northflank (`deploys providers enable northflank`, off until turned on). It lists the services of every project with the state of their newest build and starts a build of a service's branch, or of a given commit with `--sha` (needs `--yes`). Services that only run an image are shown, not deployable. Token from `NORTHFLANK_TOKEN` or the keychain. Tested with fixtures only.
- iPhone app: notifications of one project stack together and the stack's summary line names the project (not with "Unlock on open", where the lock screen names no project).
- iPhone app: a failed build's log starts with a "Likely cause" hint (out of memory, a missing module, a dependency conflict, a missing command and more), and a documented error (same phrases as the Mac app) links to the troubleshooting guide.
- CLI: `deploys nightly history [--limit N] [--json]` shows what each nightly run did (when, how long, repos, new findings and leaks, failing checks, whether it notified); the last 90 runs are kept, a run with no repos counts too.
- CLI: `deploys freeze import <calendar.ics> [--dry-run]` turns a calendar (all-day and timed events, folded lines, CRLF) into closed dates in `window.json`. Events that are over and repeating events are left out (and counted); an event in UTC or over several days closes whole days; importing twice adds nothing; a file that is no calendar changes nothing.
- Mac app: ⌘/ lists all keyboard shortcuts, grouped per window (also under the View menu).
- Mac app: the ticked projects of each tab are remembered between launches.
- Mac app: a project that waits to go live says why when it knows (closed deploy times, a hold rule, the queue, a missing key, observer mode).
- Integrations: MCP tools `deploys_timeline` and `deploys_recovery` (read-only), a Raycast command and an Alfred filter (`dct`) for the timeline, a widget "Open outages" (failed deploys and since when), and a VS Code status bar item for open outages.
- Website: guides (English and German) for `deploys timeline`, `recovery`, `when`, `streak` and `digest`.
- Platform calls: a `Retry-After` that is huge or has a leading zero (`08`) no longer breaks the wait check; a wait over a minute is now reported as such.
- Exit codes: a wrong call (`Usage: …`, an unknown option or command) now ends with 2 in every command, as docs/CLI.md says; it was 1 in many.
- Journal: an entry written after a crash that cut the last line short is no longer glued onto that broken line (it was lost with it).
- Known build failures (out of memory, lockfile out of date, wrong Node version, missing environment variable, 401/403) get a hint with the usual fix and a copy button under the log; failed builds with the same cause across projects are grouped in Settings > Platforms.
- Costs sheet: a forecast for the month per project with a warning when a project's budget will be passed, and what a project would cost on the other host (your prices per build minute, `deploys price`).
- Several accounts per host (Settings > Platforms): keys only in the keychain, one click to switch.
- Health score per project (0-100, the formula of `deploys health`) in Settings > Platforms; the weekly report compares this week with the week before; the iPhone app shows open outages and the average health.
- New read-only commands: `deploys health` (0-100 per project from failure rate, recovery time, age of the last deploy and CI; the formula is in docs/CLI.md), `deploys weeks` (the last week against the one before) and `deploys export` (journal and costs as CSV or JSON, fixed columns, secrets masked, files private).

- Nightly check (Settings > Claude, `deploys nightly`): OSV-Scanner, gitleaks and Semgrep on every repo once a night; the first check of a repo is its starting point, then only new findings count, one notification. Optional: Claude gets only the new findings in a bug scan that opens a PR (at most 2 a night, never merges or deploys). Leaked keys are only reported. Optional weekly review: once a week Claude reads each repo's changes since its last review and looks for bugs they brought in (shares the nightly limit with the fixes). All switches are off by default.

## 0.12.0 - 2026-11-21

### Highlights

- Five new hosts: Fly.io, Railway, Heroku, Firebase Hosting and GitHub Pages (opt-in)
- CLI: `watch --json`, `digest`, `streak`, `timeline`, `config export` and `import`
- Mac app: filter chips above the list, a 401/403 check after a deploy, clearer palette commands
- iPhone app: offline use, Live Activity and Shortcuts
- Website: 11 new guides, security.txt and better search

### All changes

- Tests: more cases for the team repo field (trailing slash, ssh address, letters beyond ASCII, empty) and for the quiet-hours digest at the end hour.
- Mac app (accessibility): decorative symbols (pin, queue hourglass, CI and risk marks, empty-state icons, quick-filter chips, command-palette rows, connection status) are hidden from VoiceOver, so it no longer reads symbol names next to the text that already says the same.
- Mac app: in a build log, the "previous / next / first error" buttons sit in a bar under the log instead of covering its last lines.
- CLI: `deploys streak` shows, per project, how many deploys in a row went without a failure (now and the longest in the window; reads the journal only). `deploys note <project> "text"` writes one line into the journal that shows in `deploys timeline` (a text that looks like a secret is refused, nothing on a platform is touched).
- CLI (watch and verify): `deploys watch` has `--json` (one line at the end; `phase` tells failed from canceled), `--interval`, `--quiet`, a little jitter between asks, a longer wait after a 429, shows why a platform could not be asked and stops at once (exit 3) when the key is refused (401/403); `watch a --and b` runs at most six at a time and Ctrl-C stops them all and removes its temp folder. `deploys verify` can check the answer's text (`--match`), a header (`--header`), the TLS certificate (`--cert-days`), wait for a fresh service (`--warmup`, `--retry-connrefused`), runs several checks at the same time, says why there was no answer (DNS, refused, timeout, TLS) and counts down in a log file without carriage returns. Global `--quiet` and `--debug` (a trace of the calls, secrets masked); `deploys exit-codes`; a missing argument is exit 2 (`die_usage`), not 1; `--force` no longer takes the next option as its reason; under `bash -x` the key and the autofix token stay out of the trace.
- CLI (more): `deploys config export` and `config import` (settings without keys; import checks the file, says what changes, writes only with `--yes`); `digest`, `simulate` and `ledger` take `--format markdown`; `metrics` has `deploycenter_up` and `deploycenter_scrape_timestamp_seconds`; `hooks install --hook pre-commit` stops a commit that adds a key or token, asks for `--yes` when `core.hooksPath` is global, and `hooks status` names a `pre-push.local` that is not executable; completion (bash, zsh, fish) finds the command after `--json`, offers the flags of the commands and provider verbs, has a built-in list when the script cannot be read and quotes the config folder; Cloudflare reads all pages of the project list by `total_pages`; a GitLab list of merge requests is read once at the end; big lists of projects no longer hit "Argument list too long"; fewer parallel reads while GitHub's budget is low (`DEPLOYS_PARALLEL`); a stale `deploys.*` temp file of a killed run is swept once a day; exported shell functions go only to the readers that need them; `release.sh` refuses a `.release.env` others can write, replacing a published release (`--force-republish`) and `--check-addons --dry-run`, reads `## v0.7.0` notes and cleans up its temp files. Moved out of `deploys` into `lib/` (verify, watch, completion, risk rules, hook runner) to keep it under its size ceiling; `scripts/check-bash32.sh` and `scripts/check-disables.sh` guard bash 3.2 and the `shellcheck disable` count; `check-public.sh` now knows every prefix of the log masker.
- CLI (security): a hook URL with `user@` in front of the host (`https://evil.com@127.0.0.1/x`) is refused; the host name of a hook is looked up, refused when it points at a private address (also through `nip.io` or a DNS answer that changes later), and curl is told to use the address that was checked. `deploys hook add --status-url` names an address that reports the state of the last build (`hook status` shows building, ready or failed from it). A failed trigger that cannot have started a build (no connection, a 4xx answer) no longer blocks the next try for a minute. HTTP calls to the platforms quote the key in curl's config, refuse a key with a line break (without printing it), remove their temp files on Ctrl-C, ask a POST again when the host was not found, read `Retry-After` as a date, give up with a hint when it asks for more than a minute, keep to a total time (`HTTP_DEADLINE`, 120 s), mask secrets in an error body, name what was not found on a 404, and print a trace of method, path, status and time with `DEPLOYS_HTTP_TRACE=1` (no headers, no body, no query).
- Mac app: a command-palette command that cannot run (observer mode, a project that is already running or cannot be deployed) says why in a toast instead of closing in silence.
- Mac app: the failed-builds log search puts the cursor in the search field, has Reload and says when the logs were read and how many could not be read, notes the 20-lines-per-project limit and can copy a group's error line.
- CLI: three read-only views of the journal. `deploys timeline` lists what happened (deploys, failures, rollbacks, forced starts) newest day first, `deploys recovery` shows how long each failure lasted until the next deploy of the project (typical and longest time, outages still open), and `deploys when` shows on which weekday or hour of the day your deploys failed more often (a hint from your own history; slots with fewer than five tries are marked). All take `--days` and `--json`, count like `deploys digest`, and start or change nothing. Tab completion knows them.
- Mac app: the Render key setup offers "Paste key" when the clipboard holds a Render key, has a flexible field width and announces the save to VoiceOver; the team settings show a warning symbol (not a text character) for a repo that could not be read.
- Website: the search on the guides, blog and docs pages now also finds the German guides, blog posts and comparison pages and the English comparison pages (19 German and 4 comparison entries were missing).
- Website: `/.well-known/security.txt` (RFC 9116) points to the private advisory form; the search on the guides, blog and 404 pages works with the arrow keys (Down into the results, Up and Down between them, Enter opens the first), and Esc closes the list before it clears the field.
- Mac app (settings and notifications): the repeat of an unseen failure no longer comes during quiet hours (it waits for their end), and changing the quiet hours schedules a held digest again; notifications stack per platform and name the project in the summary; the first-start guide counts "1 project" correctly, announces its steps and no longer returns after Esc; "Copied" no longer resets early on a second click; error texts are read by VoiceOver; a refused link says so; the cost report writes the app's currency format and escapes `|` in names; the weekly goal list masks names in demo mode, says "+N more" and uses the readable warning color; three more tips. The Health card shows an error when "Check again" fails, reads each row as one VoiceOver element and uses the readable warning color. Autofix "Run now" asks once before build logs go to the cloud routine and lists the last ten hand-overs, newest first. Spotlight entries have keywords and do not expire.
- CI: the macOS job no longer fails on the Docker compose check it cannot run (it runs in the Linux job), and the VS Code test fixture logs each CLI call in one write, so two calls at once cannot mix their lines.
- CI: two new static checks, `scripts/check-bash32.py` (no bash 4 features in the CLI, which runs on the 3.2 of macOS) and `scripts/check-secrets.py` (no secret in a curl header, URL, `security -w` or `set -x`), with their own tests.
- Integrations: the MCP server has three more read-only tools, `deploys_digest` (the last days from the journal), `deploys_freeze` (are deploys closed now, which times are set) and `deploys_ci` (the CI verdict of a commit; it does not wait).
- Mac app: after a deploy, a page that answered fine before and now says 401 or 403 (a wrong environment variable, a firewall rule) is reported; the note dialog warns when a note may hold a secret or personal data.
- Mac app: quick filter chips above the list (Failed, Waiting, Running, Platform) with counts and the shortcuts ⌥⌘1 to ⌥⌘4; they write the search operators (`is:failed`, `is:waiting`, new `is:running`, `platform:x`), so typing and chips agree. The footer shows a lock when `deploys freeze` has closed times set: "Deploys closed: reason" while closed, "N closed times, open now" otherwise (checked every minute). The history window has a Week page (deploys, failures, rollbacks, forced starts against the week before, busiest day, projects, latest failures, copy as Markdown). A waiting row has a button that copies its waiting commits for a chat (tokens masked), and the savings banner folds to one line and remembers it.
- Autofix: a merged fix no longer says "Fix merged – deploy now" once a newer build has failed. If the fix's own commit failed, the row says the fix failed; if a later commit broke the build, the new failure is handed over instead. `build.sh --install` no longer stops with a false Hardened Runtime error.
- Website: 11 new guides (save build minutes, deploy queue, automatic rollback, bot previews on Netlify, Cloudflare and Render, monorepo ignore rules, deploy freeze, status page, costs on other hosts, deploy when CI is green, daily deploy, check before you deploy), 4 comparison pages, 3 blog posts, each in English and German with hreflang, JSON-LD, sitemap entries and a German Atom feed; the FAQ points to them.
- Integrations: `notify.sh --event` posts one deploy as Slack blocks, a Discord embed or a Teams Adaptive Card with status, duration, link and a rollback hint (text only, nothing is rolled back). The MCP server has three more read-only tools: `deploys_journal_search`, `deploys_journal_verify` and `deploys_rollback_preview`. The GitHub Action has `dry-run` (wins over `deploy: true`), `only-changed` (quiet when nothing waits, output `skipped`) and `comment-on-pr` (one comment, updated on each push). Raycast has Deploy Costs and Rollback Preview, Alfred has a rollback preview (`deploys-rollback.sh`); none of them deploys or rolls back.
- Community: ten ready-made config files in `examples/config/` (a Friday and a holiday freeze, three rule sets, a budget, a shared monorepo config, Vercel's Ignored Build Step for a monorepo, three `hooks.d` hooks) with `validate.sh` to check them without an account; 15 new FAQ entries and 8 Glossary entries in English and German (`GLOSSARY.de.md` is new); the first-start page points to the files and commands for freezes, budget, rules and hooks; 15 described good first issues in English and German; issue forms for "I will write a provider" and for maintainers' good first issues, and discussion forms for questions, ideas and show-and-tell.
- Integrations (operations): the status page has components (parts of a project checked on their own), planned maintenance windows (scheduled, active, completed: a site that is down during one is no outage, and the page and feeds say so) and a JSON Feed (`feed.json`) next to the Atom feed, both with stable ids; the digest folder has `report.sh`, a weekly or monthly report with failure rate (against the period before), saving and the busiest day as Markdown and HTML, optionally as a mail file that nothing sends; `badge/stats.sh` writes badges for the failure rate, the estimated saving and the last deploy; the Docker image has a healthcheck, an example compose file and a cron variant whose scheduler runs only read-only jobs (refuses `--yes` and every deploy command); the Claude Code plugin has `/deploy-center:deploys-precheck` and `/deploy-center:deploys-diagnose` (read-only), a hook that asks before a deploy through `deploys` and shows the risk and the deploy window, and a hook that points to the log analysis after a failed deploy.
- Editors: VS Code shows this month's Vercel charges in the status bar (`deployCenter.showCosts`), `Deploys closed` or `Deploy window open` when `window.json` has closed times, a "Waiting Commits" view (commits per project, the newest commit's message, how long it waited) and **Preview a Rollback** (what a rollback would go back to, read from the deploy history; it changes nothing, and its button only opens the usual confirmation). Raycast has the commands Costs, Search Journal and Guard Status and a Costs Menu Bar (charges, deploy freeze, guard). Alfred has the Script Filters `deploys-costs.sh`, `deploys-journal.sh` and `deploys-guard.sh`. All of them only read; tests use fixtures, and `integrations/alfred/test.sh` is new.
- CLI: `deploys digest` sums up the last week (`--days`) from the journal: deploys, failures and their rate, rollbacks, forced starts, the busiest day, the projects and the latest failures, with the estimated saving of `ledger` (`--no-savings` leaves it out); `deploys freeze` shows, adds (`freeze add fri 15:00 --reason "…"`), removes and clears the closed times of `window.json` without editing JSON; `deploys doctor --fix` lists a command for each problem and runs nothing; `--json` now also works for `ignore --list`, `team list`, `scan list` and `autofix list`; tab completion (bash, zsh, fish) knows the new commands and options. Direct tests for the helpers of `lib/` that had none (`http_retry_after` no longer prints an error for a missing file).
- Providers: Fly.io, Railway, Heroku, Firebase Hosting and GitHub Pages (opt-in, `deploys providers enable <host>`). They show your apps, services or sites with their newest release or deployment, and deploy by hand with `--yes`: Fly.io restarts the started machines, Railway redeploys the service (and can cancel, roll back and read a build log), Heroku restarts the dynos (and can roll back and read the newest build log), Firebase Hosting makes the newest finished version live or goes back to the one before, GitHub Pages dispatches the site's workflow. None builds or uploads code, takes a commit or turns push-deploys off; what a host cannot do is refused before anything is sent. Tokens go to curl on stdin and into the keychain. Each host has a page under Hosts in the docs.
- Docs: `hooks.d` (scripts around a deploy, with an example and the safety rules), `<NAME>_CMD` for keys from a password manager, `DEPLOYS_NOTIFY_CMD`, `DEPLOYS_CI_GRACE`, `DEPLOYS_CI_IGNORE`, `DEPLOYS_NO_JOURNAL`, `DEPLOYS_HOOK_TIMEOUT`, `DEPLOYS_LOG_ROTATE`, `DEPLOYS_FOLLOW_EVERY`, `DEPLOYS_STRIP_ESC`, `DEPLOYS_ROUTINE_API`/`_BETA`, `DEPLOYS_SCAN_FOREGROUND`, `DEPLOYS_TEAM_REFRESH`, `DEPLOYS_LAUNCH_DIR` and the two Vercel time limits are described; `logs --follow`, `rollback`, `cancel`, `metrics` and a `changed --json` example are in the CLI page; README-CLI.md has a table of which page describes which command. The security check says what it sends (OSV-Scanner and Semgrep ask `api.osv.dev` and `semgrep.dev`), and the privacy page names the scan, the extensions and the local files. The iPhone app and its widgets are said to show Vercel and Render only.
- Website: the install script installs the man page and says how to get tab completion, and checks for `git`, `openssl` and `aws`; the CLI tarball and the Homebrew formula carry the man page; the cask removes the launchd jobs on uninstall and takes its macOS minimum from `build.sh`; fork releases name their own repo. The man page has a date, every host, BUGS and LICENSE.
- Website accessibility and search: the Download bar is out of the tab order until it shows and no longer covers the footer; the copy message is announced every time; the push animation counters are hidden from screen readers with a text summary; the struck-through "every push" is said; comment color contrast; one set of color tokens (`tokens.css`) for the home page, guides and docs; a print style for the home page; German pages mark their English navigation and footer; the calculator reads its result after typing stops, keeps "$" with the number, and its embed code resizes the frame and has a link version; the docs search finds "auto-deploy" for "autodeploy", no longer cuts `&lt;` in two, retries after a failed load and closes when you tab out; the docs have a theme switch, a skip link past the header, "On this page" says where you are, FAQ and Glossary start at h2.
- SEO: the home page FAQ JSON-LD is made from the visible FAQ (and checked), guides with numbered steps have HowTo data, article dates and author meta, a CLI entry beside the app, an Atom feed for the blog, the `deploy-center.json` schema at `deploycenter.app/schema/`, and docs titles without the brand twice.
- CI and scripts: check-public and check-size run on Ubuntu, and `scripts/lint.sh` runs all lint steps locally; a weekly CI run and a weekly check of external links; a smoke test of the live site after each publish; IndexNow diffs from the last published commit; `check-docs.py` runs in CI; `tests/suites.txt` is the one list of suites (`all.sh --list`, `--only`, the iOS tests, times); `bump.sh` writes the date and warns when a minor release has no Highlights; `release.sh` checks every tool up front and, in a dry run, the notary profile and the signing certificate; `build.sh` checks the architectures and the Hardened Runtime flag; `.editorconfig`, `.gitattributes`, `CLAUDE.md`, a longer `.gitignore`, an AI-help and screenshot section in the PR template.
- Examples: `bot-only.sh` keeps an empty repo field in place; the daily workflow tells you when it fails and the README warns that scheduled workflows stop after 60 days.
- Integrations: the digest no longer takes a co-author named "Devin Miller" or "Claude Martin" for an agent (whole names or e-mail addresses only), says how many pull requests it could not read, lists a name on two platforms as `platform:name`, and finds `deploys risk` by running it, not by reading the help. The notify script takes options after the list file (`list.json --dry-run` no longer posts), several targets (`DEPLOYS_NOTIFY_URLS`), a URL file (`DEPLOYS_NOTIFY_URL_FILE`), `--link`, the format `plain` and a rotating signing secret (`DEPLOYS_NOTIFY_SECRET_PREV`, `DEPLOYS_NOTIFY_KEY_ID`). Slack texts are cut before escaping.
- Integrations: the status page keeps the card "Site not reachable" and a stable feed id for an ongoing outage, caps the timeline per project, has `schema: 1` in `status.json` and a time budget for site checks; its example workflow gives the tokens only to the steps that need them and pins the action. The badge JSON has `isError` and `cacheSeconds`. The Action has `max-cost` and the output `started-json`; the `[deploy]` example needs the marker at the start of the message.
- Integrations: Alfred opens `platform:name`, shows `$1.20`, caches for 30 s; the pre-push hook counts real seconds and prints the command that turns auto-deploy off; the Claude Code plugin has a `deploys` wrapper for the Mac app's CLI, a stricter `ship-reviewer` and names a failed build after a push; the MCP list tools take `platform`, `query`, `limit`; VS Code and Raycast give the CLI only an allowlist of the environment, VS Code says "canceled" instead of "is live" and follows a repo deploy; Raycast's toast opens the right project.
- iPhone: `deploycenter://select?project=vercel:web` works, a link that finds no project expires after 60 s, an address with a user or port is read right, a build you cancel is not a failure, "is live again" notes, one notification thread per project, slower polling for long builds, a link to the open pull requests. Widgets: the Smart Stack raises long builds and old waits, the lock screen shows the number of failed deploys, the live time scales with Dynamic Type and is read by VoiceOver, and an unreadable or newer snapshot says so.
- iPhone (round 12): "Extend by a minute" in the Mac's QR sheet makes a new code (the phone refused the old one after 90 s), "Copy code" empties the clipboard after 90 s, a failed Keychain save keeps the typed key and a code is marked used only once its keys are saved. The app reads offline (last history kept, a clear empty state and an offline banner with Deploy and Roll back off), shows the running state in the detail view, follows builds a push started ("Follow the build"), follows a deploy again after the app was killed (the Live Activity is kept, with a bar over the usual build time, the domain once live and a plainer "as of 14:03"), asks before the system asks for notifications, and reports "is live". GitHub's rate limit is remembered across launches, API error texts are masked, Render keeps the last good read when one call fails, and the Mac's saving shows in the widget. New: Deploy all waiting with one Face ID question, search scopes, a collapsed "Up to date" list, a filtered widget (platform, only failures), a Refresh control, Shortcuts with project entities, "Open a project" and "Prepare a deploy" (it only opens the Face ID question), the links `deploycenter://deploy?key=`, `settings` and `reload`, Handoff to the dashboard, Spotlight keywords, "Report a problem" with a diagnosis (no keys, no names) and a version line, several windows on iPad. Safer: the lock cover no longer flickers over Face ID, names are covered while the screen is recorded, notes name no project with "Unlock on open", turning the lock or "Face ID only" off or removing the keys asks for Face ID first, a pasted token leaves the clipboard on Done. Accessibility: errors read "Error:" in the log, "Copied" resets and is announced, the flashlight says on or off and is 44 pt, one-column summary at accessibility sizes, longer toasts with Switch Control, errors shown inline in Settings. The log has find, share and retry. More tests (Spoken, rate gate, caches, keychain logic against a fake, widget words, filtered snapshot), a simulator smoke test in CI, and App Store texts that name the Live Activities, Shortcuts, Spotlight, Handoff and Control Center.
- CLI: `deploys deploy --wait --timeout 30m`, `open --print`, `ci --exit-code` (also with `--json`), `doctor --text --strict` (exit 1 on a FIX, and the helpers `certs`, `scan` and the keychain need are listed), `version --json`, and `--color=always|never|auto` / `--no-color`. `deploy-changed --max` keeps the projects that wait longest.
- CLI fixes: the Cloudflare, Netlify and hook state files use `file_lock` (a `mkdir` lock fails on Ubuntu 26.04); `logs --follow` no longer drops new lines after a repeated line; a timeout is always exit 124; `08m` is eight minutes; hours read "2h05m"; hooks.d skips backups (`.bak`, `~`, `.orig`), links and an open folder; a `tz` with `..` or a leading `/` is refused and an unknown zone warns; `secrets --stdin` reads hunk counters; `gh` and `glab` get no prompts, update hints or telemetry and `gh pr list` has the time limit.
- AI: a 5xx or a dropped connection is asked again (5 s, 15 s), a cut-off answer says so, an empty build log sends nothing, and `ai notes` sends at most 100 commits.
- Risk check: `.env.example` is no longer an environment file; migrations of drizzle, alembic and flyway, more dependency files, runtime pins and more platform config (`netlify.toml`, `wrangler.toml`, `fly.toml` ...) are found; lockfiles and generated code do not make a diff "very large".
- Security: a host with "gitlab" in its name is GitLab only if glab knows it; the CLI tarball made from the working tree packs only tracked files.

- Claude answers: links open only when they are http(s), headings and code are announced by VoiceOver, a note says to check the answer, and kept answers are forgotten when the key changes. The monthly limit accepts "1.000.000" or "2 Mio".
- iPhone link: a failed keychain write and a code too big for a QR code are said instead of showing "saved" or a spinner; the clipboard is emptied when the app quits with the code open.
- Certificate check follows every host of a redirect (earliest end) and refuses redirects to private addresses; logo files are named by a hash of the domain; new private folders are 0700.
- History: a failed deploy followed by a rollback counts as one failure that the rollback recovered; the search finds a commit or deploy id; a duration over an hour reads "2 h 05"; the heatmap marks failures with a sign, not only a colour; the week goal says "goal reached" or "over the goal".
- Savings: the look-back can be changed after a result too, and the weekly balance is read again when the app comes to the front. VoiceOver announcements get a high priority.
- iPhone: a key with a line break inside (or a Render key without rnd_) is refused when saving, not later as a 401; the progress of a deploy follows the project's usual build time; the toast's close button is 44 pt, solid with "Reduce Transparency"; loading indicators and key test results are announced by VoiceOver; ⌘F focuses the search on the iPad. CI runs `ios/test.sh`.
- CLI: the short lock around small files (AI usage count, remembered repos, team list) is a file made with `set -C`, not a `mkdir`: on Ubuntu 26.04 (Rust coreutils) two runs at once could both take it and lose a count.
- Tests: the provider contract test no longer takes Amplify for an HTTP provider on Linux CI (a `gh` in /usr/bin made the rows call gitlab.com via curl); it runs without git-host enrichment.

- iPhone: "Deploy with Face ID" in a note reads the list again and asks the usual confirmation first (it could deploy an older commit without it); "Biometrics only" without Face ID set up falls back to the passcode; Siri and Spotlight respect "Unlock on open" (names hidden); a refused key in the background run is noted once a day; a pasted QR code leaves the pasteboard also when discarded or refused; the QR text says 90 seconds; the small "Failed deploys" widget opens the first project; widget warning text is readable in light mode; offline pull-to-refresh says so; HTML error pages no longer show as text.
- App: a project budget is one setting now (it was kept under two different keys, so the costs sheet and the project menu did not see each other's); "Undo" after hiding always shows the project; a forced deploy that fails keeps its reason in the history; a deploy you cancelled no longer turns the menu bar icon red; a log with invalid bytes is shown instead of blank; GitLab projects say GitLab and "!12"; the first error line skips file names like `error-boundary.js`; Claude's connection page reads its config once; an owner check that cannot run (or fails) stops the action and says why instead of letting it through; "Cancel all deploys" defaults to "Keep running"; the Autofix Save buttons say why they are off.
- iPhone link (Mac): two hand-overs at once no longer race; switching it on without keys switches it back off with the reason; "Hand over again now"; removing the GitHub token asks first; the QR code shows a bar and "Extend by a minute" in its last 10 s and VoiceOver hears 30 s and 10 s; Save buttons and "saved" are labelled for VoiceOver; the QR code is hidden from VoiceOver while covered.
- App: stopping a queued deploy now lets the next one start and counts as "cancelled" in the run's summary; the result of a deploy whose row left the list is still journaled and announced. A rollback on Vercel is checked like one on Render. A 404 after a deploy is not retried and does not offer a rollback; every check path is asked even if one fails. The slower-answer warning compares with the median of five measurements.
- App: ⌘R and the reload button read costs and triggers at most every 10 minutes; the confirmation freezes exactly the projects shown when you click Deploy; a budget with cents is no longer rounded in its field; "offline-first" in a project name is not a network error; links open only as https (http only for localhost); one command may print 32 MB at most; the "is the Mac online" test no longer asks three third-party servers; the failed state in the row matches the widget; the project cache is private (0600); messages keep 200 entries and toasts leave a line there; planned maintenance is no outage banner.
- Costs: "Share the saving" opens its popover at its own button again, "Save report as file" is always there and shows an error if the save fails, the trend leaves out today's unfinished day, and the monthly estimate uses the real month length.
- History, log search: CSV, Markdown and postmortem exports and the log search no longer show tokens; the CSV follows demo mode; a token typed into a comment is masked; files are written private from the start.
- CLI: `deploy`, `deploy-changed --yes`, `rollback` and `cancel` from the terminal now write a line to the journal (the app still writes its own).
- CLI: the launchd job (and the cron line) of `schedule`, `autofix` and `guard` carries `DEPLOYS_CONFIG` and `DEPLOYS_NOTIFY_CMD`; the daily job's log is rotated like the others.
- CLI: `--when-green` no longer reads "no checks" as green for a commit younger than `DEPLOYS_CI_GRACE` seconds (default 90): CI may not have started yet.
- CLI: request bodies (Render environment variables among them) no longer show in `ps`; `check start` is refused in observer mode; `ai ask --question "… --help …"` is a question, not a help request; the scan of a repo gets only a short list of environment variables, not everything that does not look like a secret.
- Site: the build cost calculator has a "working days a month" slider (it was fixed at 22) and says that the allowance included in a plan is not subtracted. `/de/` is a German landing page instead of a 404.
- CI: a push to main is no longer cancelled by the next push. Tests: the scan test waits for the process by polling, not by a fixed pause; release tests use `mktemp -d` for scratch folders.
- Raycast: new command "Idle Projects" lists projects with no deploy for 90 days or more (`deploys idle --json`). It only reads.
- Providers: the failure test also covers refused keys (401, 403, not asked again) and rate limits (429, at most three reads) for every HTTP provider.
- App: a word with @ in a project's note (like `@pay`) is a shortcut in the command palette: "pay deploy" finds that project's deploy command.
- Costs: a trend arrow (last 7 days against the 7 before) and "Save report as file" for the Markdown report.
- iPhone: the time shown (list, widget, Siri) is the oldest provider's, not "now" when one provider failed; rows of a provider that cannot be read are dropped after 24 hours.
- iPhone: saving the settings no longer deletes a key that could not be read from a locked keychain; "Remove all keys" also clears delivered notes, Live Activities and the remembered state.
- iPhone: a deploy asks for notifications the first time (the end is reported), checks the network before Face ID, and a failed end no longer replaces the note of an earlier one; a Render deploy replaced by a newer one is no failure.
- iPhone: a QR code from the Mac is good for 90 seconds (was 5 minutes); Render build logs read older pages until the first error; clearer messages for a login page or proxy instead of JSON.

- DigitalOcean: when two apps match one name or domain, the command is refused with their ids instead of acting on the first one.
- Providers: an empty or non-JSON answer (a proxy page) to a deploy start (Render) or a status read (Render, Netlify, Coolify) is now an error with a reason, not a silent success or a false "no deploy" that stopped `watch`.
- Site: `llms.txt` lists the new docs pages.
- Docs: `deploys certs` and `deploys creds` in the CLI reference and the troubleshooting page, `plan --since` in the German CLI page.
- Mac app: VoiceOver reads the saved/not saved marks in the auto-fix setup and the warning icon of an allowance; purely decorative icons in the setup screens and the Claude hint are hidden from it.
- CLI: tab completion knows the words of `journal`, `idle`, `creds`, `certs`, `secrets`, `plan` and `list`.
- Providers: a time with a numeric offset (+02:00), no fraction, or no date at all, and a project without a name, no longer end the whole list or history of Netlify, Render, Coolify, DigitalOcean and Cloudflare; the odd row shows no time.
- Settings → Notifications: under the quiet hours a line says what the two hours mean (with an example while they are off).
- MCP: new read-only tools `deploys_certs`, `deploys_creds` (never shows a key) and `deploys_journal_report`, over `deploys certs`, `creds` and `journal report`.
- CLI: `deploys certs [--days 14]` shows how long the TLS certificate of every project's address lasts (the platform's own domain too) and exits 1 when one runs out soon.
- CLI: `deploys plan --since 1d` (also `12h`, `30m`) plans only what changed in that time.
- Docs: the auto-deploy guard page in German (`GUARD.de.md`).
- Docs: "Turning auto-deploy off, and back on" in German (`AUTO-DEPLOY.de.md`), linked from the German README.
- Widgets: the icon column of a project row grows with Dynamic Type.
- Docs: `deploys secrets` (safe-deploy page and CLI reference), `previews`, the 90-day login note, searching the logs, and a contributor note on `trap_fn` and `atomic_write`.
- CLI: `deploys creds [--max-age 90]` shows for each platform where its key comes from, whether it is accepted, and how old a keychain key is (older than the limit: rotate it).
- MCP: new read-only tool `deploys_idle(days?)` (`deploys idle --json`): projects with no deploy for N days, candidates to pause. Nothing is paused.
- App: during quiet hours the good-news notifications are bundled into one note ("N updates while it was quiet") that arrives when they end; failures still come at once.
- Providers: reading all Netlify sites or Render services no longer loops for ever when a page has no cursor or repeats, and says so when a page is not a list.
- Providers: `deploys <vercel|netlify|cloudflare> previews <project>` lists the newest preview deployment per pull request (or branch) with its URL, as JSON. Read-only.
- Docs: `--no-cache` in the CLI reference, the Help button on the troubleshooting page, the week in review, "Check the site now" and the window subtitle (English and German).
- App: command palette "Search the logs of failed projects": one search over the logs of every failed project, and without a search the failures grouped by the same error line (read only).
- Providers: the contract test now checks every HTTP provider against a failing host (503 and no answer): a read ends with a reason, a deploy is never reported as started and never sent twice.
- Health: a note when a Vercel or Render login has been in use for 90 days (counted from the day the app first saw it).

- VS Code: the status bar tooltip shows the estimated cost of the next deploy (`deploys plan --json`), read after the list so it never slows it down.
- App: the error shown in the log and details windows has a "Help" button that opens the matching section of the troubleshooting page (English or German).
- Providers: `deploy-json <p> --no-cache` starts a build without the cache on Render, Netlify, DigitalOcean and Coolify; Vercel, Cloudflare, Amplify and deploy hooks refuse it with the reason. Needs `--yes` like every deploy.
- MCP: new read-only tool `deploys_cost` (`deploys plan --json`): what the next deploy would start and cost, as an estimate. Starts nothing.
- CLI: `deploys secrets <project>` (or `--stdin` with a diff) finds added lines that look like a key, token or private key and exits 1, so a script can stop before `deploy --yes`.
- App: a row's menu has "Check the site now": one request, the answer and its time in a note. It only looks; nothing is rolled back.
- Docs: `idle`, `list --format tsv` and `doctor --text` in the CLI reference; weekly goal and idle projects in the settings page; the command palette, Copy list and Copy summary on the search and deploy pages (English and German).
- App: the window subtitle also says how many projects failed their last deploy.
- Settings → Costs: the week in review (last 7 days against the 7 before) is shown in the app, not only as a Monday notification.

- CLI: exit clean-up now runs functions (`trap_fn`) instead of text through `eval`, for the temp files and locks that took paths.
- App: a row's menu has "Copy summary" (name, platform and what waits, one line).
- CLI: the state files (autofix, scan, allow, guard) are written through one `atomic_write` helper: whole or not at all.
- App: the deploy confirmation has "Copy list" for the projects about to go live.
- App: right-click a repo header for "Show only this repo" (fills the search with `repo:name`) and Collapse/Expand.
- App: the command palette has "Failed only (on/off)" and one line per saved search (it fills the search box; nothing runs).
- FAQ: two new answers (journal export, finding failed services), also in German; a shorter title on the GitHub Actions guide.
- Docs: "Deploying from the app" covers the confirmation warnings, the 7 or 14 day cost chart and the menu bar dollar sign; the widget page says the Mac app now fills "Next scheduled deploy".
- Raycast: the confirmation of "Deploy All Changed" shows the estimated cost of the next deploy. Nothing starts until you confirm.
- App: ⌥⌘F shows only failed projects (adds or removes `is:failed` in the search).
- Settings → Costs: a weekly goal ("at most N deploys", counted from Monday) and a list of projects without a deploy for 90 days.

- Docs: new pages "The deploy journal" (verify, CSV export, monthly report) and "Deploying from the app" (cost in the bar, the confirmation, costs sheet), both also in German.
- Mac app: the widget snapshot now carries the next run of the daily deploy (`deploys schedule daily`), so the "Next scheduled deploy" widget shows it. Read only.
- Docs: new page "Search and saved searches" (also in German) and glossary entries for repo group, saved search and merged fix.
- iPhone: a "project is waiting" notification has a "Deploy with Face ID" action. It opens the app, checks the project still waits and asks Face ID like every deploy; a tap on the note alone starts nothing.
- App: the deploy confirmation warns about a project deployed less than 5 minutes ago and about a waiting project whose newest commit is over 30 days old.
- Costs: choose 7 or 14 days for the chart, see the dearest project of the week, and the menu bar icon turns into a dollar sign when the month is over budget at this pace.

- CLI: `deploys idle [--days 90]` lists projects with no deploy for that long (candidates to pause); `deploys list --format tsv` prints plain tab-separated lines for scripts; `deploys doctor` checks that the settings folder is writable.
- App: a search shows how many rows match ("3/41"); a repo header also counts its failed projects.
- Docker: `--build-arg WITH_VERCEL=0` builds an image without the Vercel CLI, about half the size (567 MB instead of 1.09 GB), for Render, Netlify and the other hosts.
- App: "More" → "Collapse all repo groups" / "Expand all repo groups".
- App: "More" → "Copy list of waiting projects" puts a Markdown list of what waits to go live on the clipboard (names masked in demo mode).
- App: saved searches (bookmark button next to the search field): keep a search such as `is:failed host:render`, run it again with one click, remove it.
- Examples: `plan-pr-comment.yml` and `plan-comment.sh` comment on a merged PR what the next deploy would start and what it would cost (`deploys plan --json`, an estimate). Read-only; nothing deploys.
- VS Code: the status bar says how many commits wait ("7 commits waiting"); it counts projects only when a commit count is not known for all of them.
- App: the deploy confirmation shows the newest commit message of each project with changes waiting (up to 5; not in demo mode).
- Website: five guide pages have shorter search titles (and one a shorter description).
- App: "More" → "Tick the N merged fixes" ticks every project whose autofix PR was merged and is waiting to go live (ticks only; deploying still needs its click).
- Integrations: Raycast "Waiting Deploys" shows the estimated cost of the next deploy (`deploys plan --json`) in its header, and Alfred gets a second Script Filter, `deploys-plan.sh`, with the sum and a price per project. Both only read; nothing starts.
- App: the bottom bar shows about what the ticked Vercel builds cost, before you press "Deploy live".
- Docs: new pages "First start" (the tour, step by step) and "Settings with examples", both also in German.
- Costs: a 7-day sparkline, a monthly budget per project with a traffic light (right-click a project), a "what if one build a day" estimate and a Markdown report you can copy.

- Mac widgets: new widget "Next scheduled deploy" (name and live countdown; Mac only, because the schedule lives on the Mac). It stays empty until the app writes the next run into the snapshot; it never starts a deploy.
- CLI: `deploys journal report` no longer stops with a jq error when a journal line has no result or platform; `journal export` also defuses a tab or carriage return at the start of a cell.
- CLI: `deploys journal export [--since D] [--project p]` writes the deploy history as CSV (spreadsheet formulas defused); `deploys journal report [--month YYYY-MM]` writes a monthly report as Markdown.
- App: search understands `is:waiting`, `host:render` (same as `platform:`) and `repo:name`.
- App: repo headers fold and unfold (remembered), and a header offers "Tick failed N" next to "Tick all" when only some of its projects failed.
- Rules: new conditions `minCommits`, `minPRs` and `minAgeDays` (also in the rule editor) to collect changes and deploy only when enough have piled up, e.g. 3 days and 200 PRs. Still only runs through `deploy-changed --by-rules` or `schedule daily --by-rules`; the app never deploys by itself.
- App: search finds notes, branch and commit text and understands `is:failed` and `platform:render`; double-click opens a row's details; the build log jumps to the previous or next error; "Copy live commit (SHA)"; clearing messages can be undone and all 30 are scrollable; the reload button only blocks the platform that is loading; budgets accept `1.500` and reject `1e3`. Logo downloads refuse hosts that resolve to private addresses.
- App: the reminder and the day and week summaries count as sent only after the notification was added and respect quiet hours; the list refreshes while a deploy runs; error texts are masked before they reach the journal; two journal entries in the same second no longer share an id.
- CLI: `schedule daily` takes `--only`, `--exclude`, `--platform`, `--max`, `--wait` and `--weekdays`; `verify --watch-timeout` (default 30m); hooks time out (`DEPLOYS_HOOK_TIMEOUT`, default 300 s) and must not be group-writable; `logs` strips terminal escape sequences on a TTY; risk and secret scans report `partial` for 300 or more files; more token formats are masked; `changed --platform` tells you when a host is off; the bug scan runs git without repo hooks.
- iPhone: a deploy is pinned to the commit you confirmed; the app lock honours "biometrics only"; the QR code works once; Siri and widgets count waiting projects the same way; Spotlight is cleared when keys are removed.
- Integrations: MCP, VS Code and Raycast pin the confirmed commit, SSH host aliases are recognized, the MCP server no longer passes `GIT_ASKPASS` or `GIT_SSH_COMMAND`, and the status page refuses redirects to private addresses.
- Site and docs: the German README links the German pages, the man page is generated and checked, "Only when checks are green" is described as CLI only, plus accessibility fixes (focus targets, high contrast, scrollable regions, search status).
- Website: the top navigation no longer scrolls sideways on phones (the German pages were 14 px too wide at 360 px, every page at 320 px: the brand name hides below 420 px, the calculator link below 340 px); the 404 page and the German home page set the browser theme color.
- Providers: Deno Deploy (`deploys providers enable deno`, off until turned on). It lists the projects of one organization with their newest deployment and can redeploy that deployment as production (needs `--yes`); it never builds another commit. Token from `DENO_DEPLOY_TOKEN` or the keychain, organization from `DENO_DEPLOY_ORG`. Tested with fixtures only.
- Providers: Koyeb (`deploys providers enable koyeb`, off until turned on). It lists services with the state of their newest deployment and can redeploy a service (needs `--yes`); it never builds another commit. Token from `KOYEB_TOKEN` or the keychain. Tested with fixtures only.

## 0.11.0

- Round 7 (audit): ~230 fixes and additions across app, CLI, integrations and site. Security: masking is line-based (no ReDoS) and knows more key formats; error texts are masked before notifications, journal and exports; MCP asks with a sanitized commit line and passes only an allowed environment; Slack/Markdown injection in digests is escaped; install.sh bounds downloads, refuses unsafe archive paths and gains `--sha256`, `--dry-run`, `--quiet`. App: Touch ID for observer/guard/critical single deploys, VoiceOver rows and actions, locale-correct dates and numbers, no frozen list after an overdue deploy. CLI: quoting and `set -e` fixes, safer locks and temp files, schema matches the code. Site: five host guides plus three cost/automation guides, German FAQ and safe-start, host matrix, `AGENTS.md`, `CITATION.cff`. Details: `docs/IDEEN-7-*-status.md`, `integrations/STATUS-round-7.md`.
- App: the switch "Only when checks are green" is gone (deploy confirmation and Settings → Deploy). A red CI is shown on the row and never holds a deploy started by hand back. The CLI keeps `--when-green`.

## 0.10.0

### Highlights

- CLI: `deploys plan` and `deploys budget` say what the daily deploy costs before it starts, rules and `deploys schedule daily` run it by your rules, and `deploys hooks install` warns before a push.
- Mac app: a rule editor, Touch ID or password before risky steps (opt-in), a site watch after going live with uptime per project, and a TLS certificate warning.
- iPhone app: Live Activity, Siri and Shortcuts (read-only), Spotlight, cancel a build, Lock Screen and failed-builds widgets.
- All eight hosts follow one status contract, so `watch` and `deploy --wait` end on every one of them.
- MCP server: a client that cannot ask you first is refused by default; the GitHub Action can wait for builds.

### All changes

- **Fixed:** "Vercel could not be loaded … jq: invalid JSON text passed to --argjson" after a single failed Vercel call. Under macOS's bash 3.2 an empty fallback became `{\}`; the list now loads with `partial` rows instead of failing, and `vercel_call` has a time limit and retries reads (never writes).
- CLI: `deploys plan [--when-green] [--json]` shows what `deploy-changed --yes` would start and roughly what it costs; `deploys price set`, `deploys budget set <usd> [--strict]` stops `deploy-changed` over budget unless `--force "why"`.
- CLI: the app's rules (`~/.config/deploys/rules.json`) are acted on: `deploys rules check`, hold rules in `deploy-changed`/`plan`, `deploy-changed --by-rules`, and `deploys schedule daily [HH:MM]` (opt-in, off by default).
- CLI: `deploys hooks install|uninstall|status` (keeps an existing pre-push), `verify` checks per project from `deploy-center.json`, `autofix --preview` (sends nothing), failure classes in `autofix status`, `ai ask`, `ai slow`, `watch --timeout`.
- CLI safety: `deploy` respects the deploy window; observer mode also blocks `autodeploy allow/revoke`; tab completion never runs project names; a non-integer `approvals` blocks instead of opening the two-person rule; `deploys logs` is always masked; `autodeploy-on --dry-run` is only passed to providers that support it.
- Providers: Netlify, Cloudflare, Amplify, DigitalOcean and Coolify follow the status contract, so `watch` and `deploy --wait` end; contract tests for all eight. Hook URLs over http only for exact localhost. **Changed:** a Vercel project with no remembered repo is not deployable (`repoUnknown: true`) instead of deploying from its live link. A Vercel production deploy with `--sha` is refused when the commit is not on the remembered branch (`DEPLOYS_VERCEL_ANY_SHA=1` to allow).
- Mac app: rule editor, Touch ID or password before risky steps (opt-in), site watch after going live, uptime per project, TLS certificate warning, migration tick before a live deploy, "critical" projects ask for the name, cost estimate and budget in the confirmation, health card, first-start guide, journal numbers (failure causes, monthly report), Spotlight (opt-in), a global hot key, colour-blind mode, quiet hours, project in its own window. A followed deploy resumes after a restart; status and cancel go to the right platform (they always went to Render).
- iPhone: build log with masked secrets, deploy history, Live Activity, Siri and Shortcuts (read-only), Spotlight, cancel build, Lock Screen and failed-builds widgets; an outage keeps the last rows; QR codes expire after 5 minutes. **Changed:** the GitHub token goes to the iPhone only with a new switch; it stays on for existing links, new links start off.
- MCP server: a client without elicitation is refused by default; Claude Code supports it, for Claude Desktop set `DEPLOYS_MCP_CONFIRM=client`. New read tools and `deploys_plan`. Claude Code plugin 0.3.0.
- Integrations: the GitHub Action can wait for builds (`wait`) and has `only`, `exclude`, `deploy: dry-run` and a risk gate; notify reaches Teams, Google Chat, Matrix and Pushover. **Changed:** the example workflows use `vars.DEPLOYS_VERCEL_TEAM` (rename `VERCEL_TEAM`).
- CI: release gate, Linux, iOS, Raycast and Docker jobs, app tests in English and German; the website publishes only after a green CI.
- App: the masker for "Copy for Claude" and prompts knows what the script's masker knows (`x-api-key:`, JSON `"password": …`, cookies, signed URLs, short Render and GitHub tokens, JWTs) and leaves "tokens: 12" alone; both maskers are tested against one list of lines (`tests/fixtures/mask/`). Settings → iPhone takes a read-only GitHub token of its own for the phone; it wins over the gh CLI's. One reader for `deploys autofix status` (rows and Settings). Menus and system texts follow the app language (`CFBundleLocalizations` en, de). Tests: the follow deadline on a short clock, and the test build checks concurrency strictly (warnings only).
- Site and docs: Impressum and Datenschutz use the shared stylesheet and the site's top navigation (with Docs and Guides), with sized icons; the Impressum's trademark note names all supported hosts and Anthropic (draft, legal review pending). SECURITY.md: the "What is sent where" table has no duplicate rows and lists the site check after a deploy.
- App: "Put this live now?" is one sheet for the footer, a row and the palette, with a real "Only when checks are green" checkbox (it was the alert's "don't ask again" toggle). The palette now asks with the same sheet as the window, checkbox included.
- App: the command palette builds its lines once when it opens (and again when demo mode switches) and orders them once per query, instead of on every keystroke and every store poll.
- App: the reload button loads every platform of the tab at once; the build log and the details mask names once per load or redraw; the saving picture is rendered once; a row reads its autofix state once.
- Costs: with a monthly budget set, the chart shows the budget per day and a line says what is left until the month ends (or how the pace compares).
- App: "Settings → …" in texts is built from the settings tab; a test checks that every `deploycenter://settings/…` link names a real tab.
- App: MainWindow.swift is split; the costs sheet, the setup screens and the row have files of their own (no code changed).
- App logic: the latest 30 messages survive a restart (Application Support); a list that fails with HTTP 401/403 or an expired login asks the doctor again, so the setup view appears; a failed `autofix sync` is logged instead of swallowed; Claude's answers render Markdown; Render service types and raw deploy states are translated; the widget's saving uses the same function and day as the costs panel; a new app language reaches the widgets; one rule for "failed" (widget, menu bar, Claude); savings reports moved from the preferences into files, decoded off the main thread; the Claude config is written with sorted keys; "Copy diagnostics" names the script version; one quit/restart dialog; dead code and unused imports gone.
- Tests: the test runner never writes into the real Application Support, Caches or log (`DEPLOYCENTER_DATA_DIR`, or a temporary folder for a binary without a bundle); new tests for ticking changed rows, waiting on two branches, the provider list after a failed read, cancelling `Tool.run`, the widget snapshot, allowance dates, the message store and the savings move.
- iPhone app, deploys and rollbacks: "Nothing new to deploy" before a build of the live commit; the rollback question names the commit, its message and date, and the app follows the rollback until the old version is live; a success or error tap when a deploy or rollback ends.
- iPhone app, list: auto-deploy shown on rows, in the details and as a line above the list; long press for deploy, rollback, open domain, copy the live SHA and the Render dashboard; VoiceOver's "Roll back" asks right there; live and newest commit both shown and copyable; an empty account explains the team id; a refused key (401/403) says so and offers the settings; a private repo without a GitHub token says so.
- iPhone app, start and network: the last list shows at once while the first load runs; data older than five minutes reloads on return; offline shows "Offline" with the time of the data and reloads when the network is back.
- iPhone and iPad: ⌘R reload, ⌘, settings, ⌘D deploy the selection; each window keeps its own selection; wide screens open the first project that needs attention.
- iPhone app, settings: "Test connection" shows the account, team and project count per platform; empty fields say when the Mac's key is used; a note when Background App Refresh is off or Low Power Mode is on. The welcome screen links to creating a Vercel token and a Render API key.
- iPhone app, QR code: a wrong or old code keeps the camera open with the reason.
- iPhone app, speed: GitHub reads use ETags (with a token, a 304 does not count against the limit), the second compare pass and the PR lookups run in parallel, the keychain is read once per key, dates use shared formatters; the background refresh has a time budget and shorter retry waits.
- iPhone app, notes: one note per project and event with a fixed id (no pile-up), more than three become one summary with "+N more".
- Widgets: a "Demo" tag on made-up numbers; on iPhone the time of the data, orange after six hours; the language comes with the snapshot, read once; the iPhone app reloads widgets only when what they show changed.
- shared: `DeployRule` holds the building/failed/waiting rule, `DeploySnapshot.localized` the language pick. `ios/test.sh` checks the rule, PR numbers, rollback targets, ETags and error texts against made-up answers on the Mac.
- ios/build.sh: `--archive` sets the build number from the commit count (or `BUILD_NUMBER`); `--run` boots an iPhone simulator when none is booted. The app is not offered as an iPad app on Mac or Apple Vision Pro.

- Digest issue: `@login`, HTML comments (a fake `deploys-approve` marker) and Markdown links in commit and PR titles are defused; the real approve marker stays the last line.
- notify and digest: `DEPLOYS_TZ` (for example `Europe/Berlin`) sets the day of "today" and of the issue title; default UTC.
- Ship-check example: the projects step added no `platform` to `deploys <p> json`, so waiting commits always showed 0; fixed and run in the tests. It runs on Claude Sonnet 5.5, pins the Action to `v0.9.1` and has a 15-minute job timeout.
- Examples use one variable name for the Vercel team, `DEPLOYS_VERCEL_TEAM`.
- MCP server: its version comes from `package.json` (no second copy in `server.mjs`); `scripts/bump.sh` no longer edits `server.mjs`, and a test checks that the Claude Code plugin and the MCP server carry the same version.
- `integrations/lib/projects.sh`: `changed_projects` asks `deploys changed --json` instead of rebuilding the ignore rule.
- VS Code: with nothing waiting, "Deploy…" moves to the end of the project menu as "Deploy again…".
- Raycast: lists show the last result at once (cached) and refresh in the background; failed builds get "Show Log" and "Copy Build Error" (secrets masked); unit tests for the parts without the Raycast API.
- CI: shellcheck and actionlint also cover the integrations and the example workflows; the widgets are built like a release; Xcode 16.4 is selected by name; new jobs build the Docker image and check the Raycast extension; the docs job runs `check-site.py` and ruff; `npm audit` for the MCP server; npm caches; no Homebrew self-update. The changelog reminder also covers `providers/`, `lib/` and `integrations/`.
- Dependabot also updates the npm packages of the MCP server, the VS Code and Raycast extensions, and the Docker base image.
- Tests: every file `deploys` sources is checked in the release tarball and the Homebrew formula; the provider tests run in parallel; MCP rollback of an unknown project.
- Docs: autofix never deploys (SAFE-DEPLOY.md, the autofix plist example); the CLAUDE.md block names `deploys deploy <project> --wait` for every platform; GUARD.md and AUTOFIX.md say they cover Vercel and Render only; the note about a hanging Render key is gone (it fails within a minute now).
- Issue and PR templates: the platform request lists platforms Deploy Center does not have yet, the bug form names the integrations, widgets and iPhone app, the PR checklist names all test scripts.
- CLI security: `deploy`, `verify`, `risk`, `ai explain|notes|ship` and `autofix --only` refuse names with `/ ? # & %` before any lookup; Amplify ids (`<appId>/<branch>`) are taken with one `/` (`deploys amplify deploy-json app/main` works again). `cloudflare selftest` (one real build) is refused in observer mode.
- Team mode fails closed: with an observers list and no GitHub login, writes are refused ("gh auth login"; in GitHub Actions, `GH_TOKEN` must be a token that can read `/user`, not `github.token`). An approving review counts only when it approved the PR's last commit.
- Coolify: the token goes to a plain `http://` instance only on this machine, or when allowed on purpose (`deploys coolify set-url <url> --allow-http`, or `DEPLOYS_COOLIFY_ALLOW_HTTP=1`; an `http://` instance on another machine needs that once after updating). Deploy hooks: `http://` only for exactly localhost, 127.0.0.1 or [::1]. Netlify posts to a build hook without the API token, and only to `https://api.netlify.com/build_hooks/`. `open` opens only web addresses.
- CLI: provider commands that could not be reached now work: `deploys <p> on|autodeploy-on`, `<p> list`, `cloudflare selftest|account`, `coolify set-url`. An unknown verb lists the provider's commands; an unknown command names the nearest ones; `--help` ends with each enabled provider's commands. `providers enable` says the next step.
- CLI: `watch --timeout 30m` (exit 4), the time it ran, and the address once live; `deploy` without `--wait` prints the `watch` line; `deploy <group> --json` is one array (one project stays one object); `window` exits 2 when window.json cannot be read; `costs` says it is Vercel-only; `render status` takes a name; `vercel team <id>` and `vercel map` are checked with Vercel (`--no-check` to skip); `deploy-changed` starts a backend before the Vercel frontend of the same repo; after `--` nothing is parsed as an option.
- CLI robustness: Vercel reads are retried on 429/5xx/network errors; a non-login error of `vercel api /v2/teams` is shown as it is; `gh api`, `glab api` and `vercel api` stop after `DEPLOYS_CLI_TIMEOUT` seconds (90) with exit 124; a GitHub rate limit under 300 calls is named with its reset time; Anthropic 429/529 is asked again twice; Render logs past 100 lines are read page by page; Vercel's newest production attempts are read past the first 100.
- CLI internals: `_meta` of the opt-in providers is printf (no jq needed); `meta_flag`/`meta_str` accept spaces; one way to find the script's folder (no `readlink -f`); enabled providers read once per process; fewer CLI and API calls (Vercel rollback and doctor, Render owner id cached, Netlify/DigitalOcean ids passed through in `watch`); no functions defined inside functions.
- Docs: docs/CLI.md covers every command, the commands with JSON, an exit-code table and the environment variables; README-CLI.md has the full requirements and a working CI example for Vercel; docs/PROVIDERS.md lists all providers and the `_has`/`_status`/`_meta` rules.
- Tests: observer mode and name checks for every writing or name-taking command, help against the case labels, doctor key uniqueness, and the fixes above; team tests no longer depend on the time of day.

- pre-push hook: reads `deploys list --json`, so it warns for every platform that is on, and for GitLab remotes (`gitlab.com/group/sub/app`) too. An older CLI without `list` still gets the Vercel and Render lists.
- Status page: `platform/name` works for every platform, not only `vercel/` and `render/`.
- Badges: a name on two platforms gets one badge per platform (`vercel-web.svg`, `netlify-web.svg`); every other name keeps `<name>.svg`.
- Webhooks (notify, digest, status page): `http://` only to localhost, 127.0.0.1 or [::1]; anything else needs `https://`.
- Digest: GitLab merge requests get their title, author and labels through `glab`.
- VS Code: a timeout ends the CLI with everything it started; fuller secret masking; "Show log" opens a read-only document; a settings change during a refresh is not lost; GitLab repos match with host and subgroups.
- Raycast: every platform, `platform:name` for twins, "Deploy All" as one `deploy-changed` run (only when it matches the confirmed list) and off after a run, a timeout ends the CLI's children, and a "401" in a commit is no login error. Publishing uses the locked `ray`.
- `scripts/check-public.sh`: also tokens (GitHub, Anthropic, GitLab, AWS, Slack), private key blocks, email addresses, and words from `~/.config/deploys/private-words`; `--stdin` checks commit messages, which CI now does for every pull request.
- Website workflow and the example workflows pin actions by commit SHA and check out with `persist-credentials: false`. The Docker image pins its node base by digest and installs `gh` from GitHub's apt repo.
- docs/CLAUDE-CODE.md: the suggested deny rules cover every command that deploys, rolls back or turns automation on.
- Settings: new tabs Projects (hidden projects plus pinned, notes, check paths, roll back on failure and ignored build triggers, each with a reset), Costs (budget as a currency field with a stepper and a line saying when the warning comes) and iPhone; the ⌥⌘K hot key moved to General. Each tab has its own height, the window keeps its place, and tabs with options get "Reset to defaults …" (asks first, never touches keys or project data).
- Settings: links into Settings open the right tab ("Open Settings" for hidden projects, the Claude nudge, the Autofix toast, which also scrolls to Autofix, without the private `showSettingsWindow:` selector). New link `deploycenter://settings/<tab>`.
- Settings fixes: notification and login-item hints are read again when the app becomes active; "Open at login" no longer registers twice after an error; a stored value a picker does not offer becomes the nearest one; "Copy diagnostics" has a line per platform, GitLab and Autofix; the Help text names GitLab and every platform; Help lists the keyboard shortcuts.
- Settings → Platforms: platforms the window cannot show yet say "command line only" and cannot be switched on; planned ones sit in a folded "Planned" list without a switch; the locked last switch says why; after a switch "Vercel: on, 35 projects loaded", a failure offers "Try again"; Vercel and Render show whether they are connected.
- Settings → Deploy: "Ask before a single deploy" (on by default) for the row menu and the palette alike.
- Demo mode: View → Demo Mode (⇧⌘D) and a DEMO badge in the window. The output of Autofix, Claude, Team and the guard shows stand-ins; the iPhone QR code cannot be shown in demo mode and closes when it is turned on, and its window is left out of screenshots and screen sharing.
- The menu bar and `deploycenter://select?project=` show exactly that project (by platform when one name is on two; `platform:name` works in the link). A link only shows: it never ticks or starts anything.
- "Changed" counts leave hidden projects out everywhere. One compare link for GitHub and GitLab (`Item.compareURL`).
- Status banner: the status pages come from the provider data (Netlify, Cloudflare Pages, DigitalOcean and others, plus a `statusPage` the script may report), only for platforms that are on.
- Latest messages: a line about a project opens its build log; "Clear" empties the list.
- GitHub budget spent: the app reloads by itself shortly after it resets.
- Costs and build triggers say "As of …" when the last read failed and the values are older.
- The guard's "Run now" reloads only the platforms that are on, in parallel; platform names come from the provider labels ("DigitalOcean App Platform", not "Digitalocean").
- Autofix: "Copy prompt" says why when it fails.

- `./build.sh --install` builds the widgets too when a signing identity is set, so a local install no longer removes the widgets from ~/Applications.
- Autofix: "Claude is fixing it" no longer sticks. The app runs `deploys autofix sync` (new: records merged, closed or open fix PRs, never fires) every few minutes while a hand-over is open, so a merged fix shows "Fix merged – deploy now" even when the 10-minute job is not running. `autofix --only` syncs its project first.
- Autofix: 90 minutes after a hand-over with no PR the row says "No fix PR from Claude – see session" (a cause outside the code, say) and links the session, instead of "fixing" for good.
- `autofix status` reports `scheduled` only when launchd has the job loaded; `autofix sync` loads a job file launchd dropped again.
- CLI tarball and Homebrew formula ship `lib/` next to `deploys`, so team files, the two-person rule, observers, GitLab, `simulate` and `ledger` work after install.sh or `brew install`.
- MCP server: build logs are masked (tokens, keys, passwords, emails) before the agent sees them; arguments are checked against each tool's schema, an unknown or wrong one is an error; `deploys_logs` keeps the real end of a long log; `deploys_changed`/`deploys_status` are never cut in the middle of the JSON (whole entries are left out, with `truncated`).
- Release: `release.sh` refuses untracked files too (build.sh takes `app/*.swift`, `providers/*.sh`, `lib/*.sh` by glob), creates the GitHub release as a draft and publishes it only after the uploaded files match their SHA-256, gives the appcast the app's own minimum macOS (one `MIN_OS` in build.sh), and fails instead of shipping an app without the MCP server. `build.sh` bundles a `.mcpb` only when it is in git, signs only `deploys` on its own in both branches, and `--install` copies next to the old app and swaps, so a failed copy keeps it. `scripts/bump.sh` also sets the MCP server and Claude Code plugin versions and fails when a site line is not found.
- MCP server: `deploys_deploy` and `deploys_rollback` work on every platform (`<platform> deploy-json`) and take `platform:name` for a name on two platforms. A client with elicitation asks the human itself before each one. At most `DEPLOYS_MCP_MAX_DEPLOYS` (default 3) starts per server process, and `DEPLOYS_MCP_ALLOW_PROJECTS` limits which projects. A timed-out start says the build may be running, and the next try reads `status` first. Notes, explain and logs come framed as `<untrusted-data>`. Ending the server stops the `deploys` it started.
- GitHub Action: the deploy step reads `deploy-changed --yes --json` instead of parsing a text line (an answer that is not JSON fails the step). `deploy-on-marker.yml` runs one at a time (`concurrency`).
- Digest: when nothing waits any more, open digest issues are closed, so a later `deploy-approved` label cannot deploy the morning's list. **Changed:** `approve-deploy.yml` reads the list from the digest's own newest, unedited comment (`DEPLOYS_DIGEST_BOT`, default `github-actions[bot]`), not from the editable issue body; it accepts `platform:name`, reads every platform (`deploys list --json`), refuses one platform of a name that is on two, and passes `repo: "*"` to the action (its projects deploy from app repos).
- GitHub Action: with `deploy: true` only the projects of the workflow's repository are started (new input `repo`, `*` for every repo); it fails and starts nothing when that cannot be made sure.
- Claude Code plugin: the push reminder also works for GitLab remotes (subgroups too) and for `cd dir && git push` and `git -C dir push` (the hook no longer has an `if: Bash(git push *)` rule, the script filters). The skills deploy every platform with `deploys deploy <p> --wait`, forbid `--force`, `autodeploy allow`, `guard` and `autofix --only`, and `deploys-ship` no longer calls a project "already live" when `changed` could not read it. The MCP example config runs the server the app ships, no clone needed.
- Claude Code plugin: the push reminder ignores `git stash push`, `--dry-run` and rejected pushes, and reads the right repo for `cd dir && git push` and `git -C dir push`.
- `examples/daily-deploy.yml` installs the checked release tarball (with providers/ and lib/), pins the vercel CLI and sets `permissions:`. CI runs `integrations/tests/run.sh` with `REQUIRE_ALL=1`; a skipped part is reported as skipped, not passed.
- Netlify, Cloudflare Pages, Coolify, DigitalOcean and Amplify keep the provider contract: `<p> has` prints the id, `_status`/`_latest` give `id<TAB>phase<TAB>state`, so `deploy --wait`, group deploys, `watch` and `verify` work for them. The contract tests now run for all five. **Changed:** a Cloudflare project's id is its name (the API paths need it), not the UUID; `netlify logs` exits 1 because Netlify has no build log API.
- `deploys deploy <p>` and group deploys respect the deploy window like `<p> deploy`; forced starts go to the journal.
- Observer mode: `deploy-changed … --yes` is refused wherever `--yes` stands; `autodeploy allow|revoke` and `verify` (unless `--no-rollback`) are refused too.
- `--when-green` no longer passes `--sha` to hosts that cannot build a given commit; it says the branch's newest commit is built.
- Projects without a git repo (image services, unsupported git hosts) are `noRepo`, not "state unknown": `changed` no longer exits 1 for them on every run.
- Render: `render_last_of` has timeouts; a keychain that cannot be read makes `changed` fail ("keychain could not be read") instead of "Nothing to deploy".
- App: hidden projects are never ticked or deployed; ⌘A ticks only the rows the search and filter show.
- App: single deploys (row menu, retry, palette, commit deploy in details) check the deploy window and "only when green" like the batch.
- App: "Deploy to production …" in the row menu asks first, like the palette; "Stop all" asks with the number of deploys it ends. The confirmation names the platform under "All" and marks risky projects.
- App: an empty reason for "Deploy anyway" says that nothing started; rollback and build log are offered only where the platform has them; "Deploy all changed", the palette and the footer's "+2 on …" use enabled platforms only; tab counts and "Changed only" leave hidden projects out.
- App: ⌘K is in the View menu; the ⌥⌘K hot key opens the palette in one main window and its arrow keys no longer act in Settings; a hot key taken by another app is reported and the switch goes back off. The palette says when more than 60 lines match.
- App: GitLab repos get GitLab links (merge requests `!12`, compare) and texts; the details compare against the branch head when the branch is unknown, show "reloading failed" instead of a silent stale view, and list 30 waiting commits first. The monorepo hint counts Vercel projects only and its Ignored Build Step compares with `VERCEL_GIT_PREVIOUS_SHA`.
- App: cancelled deploys show grey "cancelled" instead of a red failure; a failed row shows the first line of its error; "Copy the error" masks tokens; release notes, "Copy for Claude" and "Copy the error" use the stand-ins in demo mode.
- App: a closed provider notice stays closed across launches; "Ignore" on a build trigger can be undone; load errors have Details and Copy; the folded notice line shows how urgent each one is; the search marks domain and source matches and ignores accents; a menu-bar click shows exactly that project; repo headers show project and commit counts.
- App: the monthly cost pace counts whole days only (today is marked "so far" in the chart); the costs list the projects by cost; "Copied ✓" resets and a failed PNG save is reported.
- App: VoiceOver names the build log and says what PR and commit buttons open; error lines carry a mark with "Differentiate without colour"; banners follow "Increase contrast"; toasts and notices only fade with "Reduce motion".
- App: a build past 40 minutes is not shown as failed and keeps its row locked (polled every 30 s, at most 12 hours), so a second paid build cannot start by mistake.
- App: waiting for green CI no longer holds a build slot and can be cancelled; the auto-rollback is skipped when a newer deploy has started; allowances for all platforms or all projects show their badge; demo mode hides the favicon in details; "Copy" in the build log masks secrets (⌥ copies the raw log).
- App: the menu bar list leaves out hidden projects; waiting commits are counted per repo and branch (staging on `develop` and production on `main` no longer merge); the stale alarm skips projects that cannot deploy; the budget pace leaves out the unfinished day; a run's summary counts skipped rows; a second "Undo" toast (a rollback's Cancel) waits instead of replacing the first; a frontend held back by its failed backend is "skipped" in the journal, not "failed"; plural fixes ("1 project").
- App: observer mode keeps the ticks when it refuses a deploy, refuses rollbacks, does not tick merged fixes, and is read again hourly (no need to open Settings → Team). Errors of "turn off auto-deploy", a failed doctor after saving the Render key and a failed `guard status` no longer vanish or reset the state; a failed `providers --json` keeps the last list instead of switching platforms back on, and a switched-off platform's saved list is not shown at start.
- App: a new refresh interval and more parallel builds take effect at once; no doubled reloads after wake; reloads pause while the screens sleep and run half as often in Low Power Mode (costs and strays wait); status polls back off to every 15 s in the middle of a long build; no App Nap or idle sleep while deploys run. Render's `succeeded` records the build time and marks a rollback as behind. The daily reminder shows with the app in front. "Open Settings" in the Autofix toast works on macOS 14+; "Autofix not set up" is read from the exit code (`ToolError.exitCode`).
- App: the script is run without blocked threads and answers even when a detached child keeps a pipe open; `claude` (Settings → Claude) and `gh auth token` (iPhone link) end with their whole process tree at the timeout. The error log masks secrets, is written off the main thread and cannot crash the app on a full disk (journal too). The masker knows Stripe, GitLab, npm, Google, AWS session keys, `--token` and private key blocks.
- App: demo mode scrubs names in Mac notifications too. GitLab repos get GitLab compare links; an `{"error": …}` answer shows its text. Reconnecting Claude Code restores the old entry when the new one fails; an MCP entry pointing into a moved app is reported; only the newest three Claude config backups stay. iCloud Keychain is written only when a key changed. Platform names in simulator and ledger use the provider's label; the German estimate text follows the script's method. Favicon lookup reads at most 64 KB of the front page. Autofix, guard and team status tolerate missing fields.
- iPhone: a second tap cannot start a second deploy; demo deploys need no passcode; rollback refuses when the live deploy is unknown instead of guessing; a QR import keeps keys the QR code leaves empty; a rewritten history or a compare error shows "count unknown" instead of "0 commits".
- iPhone, reading: API answers are no longer cached (a fresh push could hide behind GitHub's `max-age=60`); GitHub's 403 rate limit and `Retry-After` are honoured, with the reset time shown instead of "HTTP 403"; the Vercel team is resolved once, not on every status poll; several Vercel teams without a team id say so instead of silently showing the personal account; a failed deployments read, a list cut at 1000 and GitLab/Bitbucket services ("only GitHub repos are compared") are shown, not swallowed.
- iPhone, deploys: a Vercel deploy that is ready but held off the domains after an Instant Rollback says so instead of "is live"; raw states like `build_failed` are shown in words; the widget's "since" for building or failed projects is the start of the attempt.
- iPhone, background: the refresh uses the app's own store (the list is fresh on return), replaces nothing when iOS cuts it off, keeps what it has seen in Application Support instead of Caches, and sends no notes when there is nothing to compare with yet.
- iPhone, language: texts, dates and the system dialogs (camera, Face ID, now also in German) follow the same language; the widget gets it from the app.
- iPhone, privacy: QR codes older than two minutes are refused; token fields no longer offer to save to Passwords; optional "Unlock on open", which also hides the list in the app switcher; "Remove all keys from this iPhone" (the Mac keeps its keys); a warning when the GitHub token can write; widget project names are hidden while the device is locked; the widget snapshot carries no commit texts; two projects of the same name no longer share a widget row id.
- iPhone, settings: changed fields are not lost by swiping the sheet away (Cancel discards), and a keychain that refuses a key is reported.
- iPhone, accessibility: notes are announced by VoiceOver and errors stay until closed (with a close button); rows have Deploy, Roll back and Open domain actions; the status icon is not read; texts name Face ID, Touch ID or the code as the device has it; the QR scanner explains itself and gives haptic feedback; "Updated …" and "Waiting since" keep ticking; the widget reads as one sentence and scales with the text size.
- Docs and site: README, FAQ and guides no longer call built features "coming"; the site takes its version from `VERSION`; SECURITY.md and UNINSTALL.md list every data flow, job and keychain entry. `install.sh` runs from `main()` (a cut-off download installs nothing) and stops on Ctrl-C.
- CLI: `deploy --wait` exits 3 (not 1, "did not go live") when the platform could not be asked, and follows the newest deploy when a start has no id yet (Netlify). `changed` with no platform on and set up is an error pointing to `deploys providers`, not "every project is on its newest commit"; `--platform` with an unknown name is refused.
- CLI: a keychain that cannot be read is named for Netlify, Coolify, DigitalOcean, Cloudflare and Amplify too, instead of their "no token".
- CLI: `verify`, `risk` and `ai` take `p:name`. **Changed:** `verify` exits 3 when nothing was checked (unknown project, not live, no address, a wrong option), so 1 always means "rolled back"; with `--path`, a 4xx fails the check too, and redirects are followed.
- CLI: `guard schedule`/`guard status` say "on" only when launchd has the job loaded, and load a dropped one again. Two projects of one name on one platform name their ids instead of suggesting `p:name` again. The name cache forgets deleted projects. The journal writes a provider's label ("Netlify"), not its id.
- CLI: keys piped to `set-key`/`ai set-key` lose a trailing CR and surrounding spaces; spaces, quotes or a backslash inside are refused. `logs <p> 0` is refused (it printed the whole log), `history` takes 1 to 100, `open` only `--dashboard`. Tables work without `column` (an awk fallback).
- CLI: `ignore vercel:api` leaves out only that platform's project. A name that is a group and a project is refused by `deploys deploy`; `group:<name>` picks the group.
- Vercel: deploys from GitLab or Bitbucket get their commit (`lastSha`, rollback, history, savings). Turning auto-deploy off keeps a link whose repo cannot be written down (Bitbucket) instead of losing it; turning a GitLab one back on points to the dashboard. `vercel deploy --wait` gives up like `watch` (exit 3) instead of asking for ever. Vercel and Render `deploy-json` refuse unknown options instead of deploying the newest commit.
- Bug scan: "Find bugs with Claude" (row menu and details) runs the Claude Code CLI on this Mac against the repo, fixes up to five real bugs, runs build and tests, and opens one PR with a report. Never merges or deploys. `deploys scan start|status|list|log`. See docs/SCAN.md.
- Security check: OSV-Scanner, gitleaks and Semgrep on a repo, free and local (`deploys check start|show`, "Security check" in the row menu and details). "Fix with Claude" hands the package and code findings to a bug scan (`scan start … --findings <id>`). Secrets are redacted, never stored as values, never sent to Claude or put in a PR; the app lists them as keys to rotate.
- `deploys` refuses every command that changes something when `lib/team.sh` is missing but this Mac uses a shared deploy-center.json (team repos, overrides.json or a cached shared file): an install without `lib/` no longer skips the two-person rule and the observers list. Reading still works.
- The shared `window` and `health` of deploy-center.json now count in the CLI: a deploy outside a project's allowed window (in its `tz`) is refused, or skipped by `deploy-changed`, unless `--force "why"` (journaled); `verify` without `--path` checks the shared `health` path. An unknown time zone is an error, not UTC.
- Guard and allowances cover every platform that can turn auto-deploy off (Netlify, Cloudflare, Coolify, DigitalOcean, Amplify), not only Vercel and Render. **An already scheduled guard now also turns auto-deploy off there** when it is on without an allowance. A switch-off that leaves auto-deploy on (Netlify waiting for its netlify.toml line) is reported as failed, not as done. Netlify gets no allowance, since auto-deploy cannot come back on from here.
- `deploys ci` and `deploy-changed --when-green` read every page of check runs (a red check past the first 100 is red), and GitLab pipelines; a GitLab repo nobody here can read, or a host deploys does not know, is skipped at once instead of waiting 30 minutes. `details` counts checks over every page too.
- GitLab: `risk` and the `risk` of `changed`/`pending` work for GitLab repos; a GitLab host with a port (`git.example.com:8443`) is asked on that port; `deploys gitlab set-token` (trimmed and tried before it is saved, like `render set-key`) keeps the token in the keychain instead of `GITLAB_TOKEN` in the shell profile, and `gitlab forget-token` removes it.
- `changed` says why a branch head is unknown (rate limit, not logged in, no such repo or no access, host not reachable) instead of always "is gh installed and logged in?".
- The two-person rule says when GitHub could not be read to check approvals, instead of "Found none".
- `details` (and `risk`, `ai`) without a branch use the repo's default branch, never a silent `main`; when it cannot be read, `details` says so.
- `deploys logs --masked` hides keys, tokens, passwords and email addresses (the same mask as autofix), for logs that go to an agent or a model.
- `doctor` puts the Netlify, Coolify, DigitalOcean, Cloudflare and Amplify fields under their provider name (`netlify.tokenOk`), so one provider no longer overwrites another's. Vercel, Render and hook keys stay at the top.
- `triggers` finds workflows that deploy to Netlify, Cloudflare, DigitalOcean, Amplify or Coolify, in the repos of every platform that is on.
- Coolify: Ctrl-C during a deploy with `--sha` puts the app's commit back instead of leaving it pinned for later auto-deploys.
- Savings (`simulate`, `ledger`) no longer ask Render about another platform's projects: a provider without its own `<p>_builds` is marked unsupported.
- Open pull requests: a full page (100) is marked `openPartial`, a floor and not the exact count. `xargs` no longer runs once on empty input on Linux. The launchd job files escape `&` and `<` in paths.
- iPhone app: tokens are stored in the app's own keychain group, not the team group the Mac link uses (which other apps of the same team could read); keys an older version stored there move over on first read.
- MCP server: `deploys_deploy` deploys the branch head the human confirmed, by its commit SHA (`--sha`) where the platform can pin one, and the question names that commit; a push between the question and the start is no longer deployed with it.
- Masking: the MCP server and the VS Code and Raycast add-ons now also mask cookies, signed-URL signatures (`sig=`, `X-Amz-Signature=` …) and `-key`/`AccountKey=` names, as the CLI does. One shared fixture (`ios/Tests/fixtures/mask-in.txt`) is checked against all of them, and `ios/Tests/run.sh` checks that `mask-out.txt` is still what `af_mask` prints.
- Action: the vercel CLI it installs is kept in the Actions cache per version and runner type, so later runs skip the npm install.

## 0.9.1

- Settings → General → Language: English, Deutsch or the Mac's language (the default). The app restarts to switch; the widgets follow it.

## 0.9.0

- `deploys status --json` carries the shared `phase` of each project. VS Code extension 0.2.0: every platform, not only Vercel and Render; failed and building from `phase`; a name on two platforms is passed as `platform:name`; a hint when no project matches the folder.
- Observer mode also refuses `guard` and `autofix --only` (without `--dry-run`); both change something. An approval check on a GitLab-linked Vercel project says that approvals are read from GitHub only.
- Command palette: in observer mode (Settings → Team) it offers no deploy, rollback or "deploy all changed", like the window.
- Ask Claude → Explain this failure: its button is now "Fix with Claude", the same as on the row (same caps, setup offer and toast).
- Updates via Sparkle 2: the app reads https://deploycenter.app/appcast.xml once a day (Settings can turn it off) and on "Check for Updates …", accepts a download only with a valid EdDSA signature and the same Developer ID, and installs once no deploy is running. Replaces the old GitHub release check and "Update now". The Homebrew cask says `auto_updates true`.

## 0.8.0

- Mac widgets ship with the app (small: PRs waiting; medium: top projects and the saving). Add them from the widget gallery.
- `deploys`: each platform is one file, `providers/vercel.sh` and `providers/render.sh`, behind one contract (`docs/PROVIDERS.md`). Nothing changes for Vercel and Render users. New: `deploys list --json` (every project on every platform), `deploys providers [--json]`, `deploys providers enable|disable <p>` (Vercel and Render are on by default, any later platform is off until turned on), and names as `render:web`. Every `json` entry has a `phase` (queued, building, ready, failed, canceled). `render deploy-json --preview` is refused instead of deploying production.
- `providers/hook.sh` (generic deploy hook) follows the same contract: off until `deploys providers enable hook`, then `deploys hook add|remove|list|deploy` route through `deploys`. `deploys hook status <name>` keeps its JSON; its doctor fields are `hookReady`, `hookStore`, `hookCurl` and `hooks`.
- Auto-deploy guard (`deploys guard`, Settings → Auto-deploy guard): every 30 minutes it turns auto-deploy off again wherever it is on without an allowance, and notifies. `deploys autodeploy allow <platform> <project>|--all <hours>` allows it for a while (emergencies); `deploys vercel|render autodeploy-on` turns it back on. The first run is a dry run.
- Window: each row shows what autofix does ("Claude is fixing", fix PR open/merged, "deploy the fix"), a "Fix with Claude" button on failed rows (`deploys autofix --only`), allowance badges, and the count in the menu bar.
- Self-update moved to `Updater.swift`: checks the folder is writable, swaps with a rollback, accepts only the same Team ID and no downgrade, runs off the main thread, asks before quitting during deploys, cleans up on every path.
- Fixed: after a deploy, rows return to idle, so new commits count as waiting again; "today" is the local day, not UTC; notifications are asked for at the first one, not only at the first deploy.
- Fixed: a timeout ends the whole process group; a deploy timeout no longer causes a double deploy; cancel cannot leave a row running forever; a load error keeps the cached list and shows above it.
- Build log: secrets are masked before "Copy for Claude", fewer false error lines, ANSI codes removed; one broken project no longer fails the whole list.
- Journal and saved state live in Application Support; CSV export is safe in spreadsheets.
- UI: demo mode masks names everywhere; one collapsible notice area; settings in sections; Help menu, Dock badge, VoiceOver labels and actions, clearer empty states, raw states like `build_failed` translated, build log selectable across lines.
- `deploys`: a Render read error no longer marks services changed, an unreachable API is an error instead of "Nothing to deploy", `changed --platform X --json` keeps the filter, only a real missing ancestor counts as rewritten history; `--help`, `--version`, `where`, `history`, `forget-key`, `deploy --wait`; timeouts and retries for Render.
- Release: `release.sh` passes `--repo` and `--target`, checks the tree, can publish an existing build; the cask depends on jq, quits the app on uninstall and explains `brew trust` and `--appdir`.
- Security: Autofix log masking keeps `Authorization: Bearer` tokens out (they used to pass, and a `$1[masked]` replacement emptied other matches) and now also masks AWS secret keys, Stripe, GitLab, npm and Google keys, private key blocks, `--token` arguments and `*_KEY=` values.
- Security: a Vercel team id or a temp folder path can no longer run as shell code in `costs`, `vercel json`, `render json` and `triggers`; team ids are checked. Project and repo names reach `jq` as `--arg`, never inside a filter; JSON from GitHub file names is built by `jq`.
- Security: project names and deploy ids with `/ ? # & % \` or control characters are refused before any API call; `logs` takes digits only for the line count; `autofix set-token` refuses tokens with spaces or quotes.
- `SECURITY.md`: threat model, what is sent where, rules for new code.
- GitLab as a source next to GitHub (gitlab.com and self-managed): waiting commits, merged and open merge requests, and `details`, through `glab` or `GITLAB_TOKEN` (+ `GITLAB_HOST`). Same JSON as for GitHub; `doctor` reports `gitlabCli` and `gitlabLoggedIn`. See `docs/GITLAB.md`.
- The CLI installs on its own (macOS, Linux, WSL, CI): `curl -fsSL https://deploycenter.app/install.sh | sh` (SHA-256 checked, `~/.local/bin`, sudo only for a prefix that needs it; `--prefix`, `--version`, `--uninstall`) or `brew install pschmetzer/tap/deploys`. Releases carry `deploys-cli-<version>.tar.gz` and `checksums.txt` next to the app zip. See `README-CLI.md`.
- Claude Code plugin in `integrations/claude-code/`: a skill, `/deploys-*` commands and a read-only reminder after `git push`; install with `/plugin marketplace add Pschmetzer/deploy-center`. See `docs/CLAUDE-CODE.md`.
- `providers/amplify.sh`: AWS Amplify Hosting, opt-in. Auto-build off per branch, deploy (`start-job RELEASE`, with `--sha`), cancel, logs, and rollback by rebuilding an earlier commit, through the `aws` CLI. See `docs/providers/amplify.md`.
- Claude in the app (opt-in, off by default, your own Anthropic API key): *Ask Claude* in the detail sheet and build log explains a failed build (with *Hand to Autofix*), writes plain release notes in English or German, and answers "Is this safe to ship?". Settings → Claude in the app: key in the keychain, Verify, model, monthly token cap and usage. CLI: `deploys ai explain|notes|ship <project>`. Only masked text is sent; the masker now also hides email addresses. See `docs/CLAUDE-IN-APP.md`.
- `examples/claude-pr-ship-check.yml`: on each PR, Anthropic's Claude Code GitHub Action comments "What this ships" from `deploys changed --json`.
- `integrations/mcp/`: an MCP server for AI coding agents. Read-only by default (`changed`, `status`, `explain`, `notes`, `logs`, `doctor`); deploy and rollback of one project per call only with `DEPLOYS_MCP_ALLOW_DEPLOY=1`.
- Safe deploys (see `docs/SAFE-DEPLOY.md`): `deploy-changed --when-green [--wait 30m]` deploys only commits whose CI passed (and waits for running checks); `deploys verify <project>` checks the site after a deploy and rolls back after a countdown; `window.json` closes deploy windows (`--force "why"` goes to the journal); `deploys risk <project>` scores the waiting diff green/yellow/red. New: `deploys deploy <project>`, `deploys ci`, `deploys window`.
- App: "Only when checks are green" in the deploy confirmation, "Roll back if the check fails" per project in the details (a countdown notification with Cancel), a warning with "Deploy anyway…" inside a closed deploy window, and a red dot for risky changes.
- Team mode, without a server (`docs/TEAM.md`): a shared `deploy-center.json` in each repo (project → repo/branch, health paths, deploy window, ignored projects, groups, approvals, observers), read with `gh` and cached, merged below this Mac's own files. `deploys config [--json]` shows each value and where it came from; schema in `docs/deploy-center.schema.json`.
- Observer mode: `DEPLOYS_READONLY=1`, `~/.config/deploys/readonly` (`deploys readonly on|off`, Settings → Team), or a login in `observers`. Every command that changes something is refused; the app hides its deploy buttons and shows "Observer".
- Two-person rule (optional per project): a production deploy needs an approving PR review or a `deploy-approved-by:<login>` label from someone else, on the exact commit, which is then pinned. `--force "reason"` overrides and is journaled (`deploys team journal`).
- `deploys deploy <project>|<group>`: one project on either platform, or a group in order, each waiting for the one before to be live.
- Fixed: file ages on Linux (`stat`), which the start lock and the Vercel team cache depend on.
- Window: the tabs come from the enabled providers (`deploys providers --json`; Vercel and Render with an older script). One provider has no tabs, two or three a segmented control with "All", four and more a menu; ⌘1, ⌘2 … follow the order, "All" takes the next digit (⌘3 with Vercel and Render, as before).
- Settings → Platforms: a switch per provider. Vercel and Render are on; others say "coming soon" until the script reports them, and switching runs `deploys providers enable|disable`.
- Calmer window: one summary line ("12 PRs waiting · $41 saved") instead of the waiting banner and sparkline; the cost bar is one number that opens a Costs sheet with the chart and "Share the saving"; "updated hh:mm" is in the reload tooltip; rows show one figure and sit under a small repo header instead of "same as above"; the footer has "More" (select all changed ⌘A, clear, preview deploy, history, messages) next to "Deploy N"; the row menu is Deploy, Build log, Open site, More.
- Agent digest (`integrations/digest/`): once a day, what waits per project with agent and human commits apart, pull requests and risk hints, as Markdown, an issue and a webhook message with an approve button. An example workflow deploys only the projects a listed person approved (button or `deploy-approved` label).
- `deploys details`: each commit carries its `Co-Authored-By` trailers as `coAuthors`.
- Savings, all marked as estimates (≈) with the method in the JSON: `deploys simulate [--days 30] --json` counts pushes to each deploy branch (GitHub) times the project's average build and puts "auto-deploy ≈ X a month" next to "once a day ≈ Y"; `deploys ledger --json` counts the pushes since auto-deploy was turned off that never built, in dollars, Vercel build minutes and Render pipeline minutes (logic in `lib/savings.sh`). The app has a Simulator sheet (a banner before anything is turned off, and Settings > Costs) and a Ledger ("≈ $X saved since …", per project, skipped pushes, share card).
- App: command palette (⌘K). Fuzzy search over the actions (deploy all changed, reload, stop all, journal, settings, costs) and per project deploy, log, open, dashboard, rollback and notes; recent commands first. Deploys and rollbacks ask first, as in the window. Optional global ⌥⌘K under Settings → Advanced (off by default).
- `deploys autofix`: a failed build (Vercel `ERROR`, Render `build_failed`) is handed to a Claude Code routine that opens a fix PR; after the merge it only notifies you; deploying stays a click (#51). Caps, no duplicates, never merges. See `docs/AUTOFIX.md` and `scripts/autofix.plist.example`.
- `deploys status --json` carries each project's `repo` (owner/name), so an editor can match it to the open folder.
- New: a VS Code / Cursor / Windsurf extension in `integrations/vscode/` (waiting count in the status bar, a project tree, deploy with confirmation, build log and "Copy for AI").
- `deploys logs <project> --id <deploy>` reads the log of one deploy; `vercel json` and `render json` carry `latestId` and `latestSha` of the newest attempt.

## 0.7.0

- Build log: a failed last deploy ("Last deploy … build_failed") has its own log button, not only a deploy started from the app.
- Settings: "Check for updates now", and "Update now" downloads the newest release, checks its signature, replaces the app and restarts it.
- Site: legal notice and privacy policy.

## 0.6.0

Includes everything listed under 0.5.0, which was not published as its own release.

- Rollback skips an older deploy of the same commit (Vercel and Render), so it really changes what is live.
- Menu bar: a line when auto-deploy is still on somewhere, and the current provider outages.
- "Share the saving" under the cost bar: copies a picture and a sentence with your build cost before and since auto-deploy was turned off, without project names.
- `deploys changed --platform vercel|render`; the completion names file no longer grows; the login-shell PATH is read once a day instead of at every start.
- `deploys explain <project>` says why a project is, or is not, counted as having changes.
- Tabs show "35 · 9" (projects · with changes); "Stand" reads "Aktualisiert".
- `release.sh` refuses an empty changelog and an already tagged version; issue template "A number is wrong"; `docs/ZAHLEN.md` explains the counts.
- Rows of one repo (frontend + backend) stay together; the later ones say "same changes as the row above" instead of repeating commits, oldest commit and open PRs.
- Fixed: costs, budget and provider outages refresh while the app runs (menu bar), not only at start; status feeds load in parallel.
- Fixed: the site check no longer holds a build slot of the queue.
- Fixed: after a deploy run the lists reload; a running deploy on one platform no longer pauses the other.
- Fixed: a rollback says "rolled back" and a preview "preview is ready" instead of "is live"; "1 Projekt" instead of "1 Projekte".
- Fixed: every queued deploy waits from its own click; a later selection no longer delays an earlier one.
- Fixed: the start lock cannot be taken twice at the same moment; Render rate limits (429) are retried (also in the parallel list read) and errors say what to do.
- Fixed: after a rollback the row no longer claims to be on the newest commit.
- Fixed: a repo shared by a frontend and a backend counts its PRs and commits once in the banner and the menu bar.
- Fixed: the banner says how many of the waiting projects are on the open tab.
- Fixed: a lost network or login is shown during a deploy instead of spinning silently.
- Fixed: the site check asks three times (fresh Render services answer 502 at first) and treats 401/403 as protected, not broken.
- `deploy-changed` starts Render services through the same lock as the app; `triggers` asks Render in parallel.
- Build log: failing lines in red, "Jump to the first error", "Errors only", "Copy for Claude".
- Demo mode (Settings): project names and domains are replaced, for screenshots.
- CI on GitHub (tests and type-check; no deploys).
- A wait before a deploy starts (Settings, default 8 s) with "cancel" in the row; "Stop all" in the footer; a summary when a run of several deploys ends.
- "Copy release notes" in the project details; "Page to check after deploy" per project (e.g. /health).
- Monthly build budget with a warning at 80 % of the pace; the cost bar also shows under "All".
- Tab and filters are remembered; the menu bar icon shows building and failed; lists reload after sleep.
- `deploycenter://select?project=name` shows a project (never starts a build).
- The script runs on Linux too (stat, date, base64).
- Hiding a project can be undone from the message; hidden projects are listed in Settings, one by one.
- A bell in the footer lists the latest messages; queued rows say "place 2 of 5".
- Settings: warn when commits wait longer than N days; "Copy diagnostics" (versions only, no names or keys).
- Deploy history (clock in the footer): every ended deploy with duration, "n of the last 10 failed", CSV copy.
- A banner when Vercel, Render or GitHub report a problem on their status pages; an empty state for accounts without projects.
- A build that takes twice as long as usual turns orange. `deploys status --watch`. Docs: security, contributing, launchd and deploy-on-label examples.
- `deploys diff <project>` and `deploys notes <project>` (release notes in Markdown).

## 0.5.0

- A deploy queue (at most N builds at once), a backend before the frontend of the same repo,
  cancel, retry, deploy up to a chosen commit, Render with a cleared cache, a lock against
  starting a project twice.
  Tested against Vercel: a preview build, the lock and following a build. Not yet: the queue
  in the app, cancel, Render.
- A daily reminder at a chosen hour (it never deploys by itself); search marks; Shift-click ranges.
- The code is split into a few files; tests for the script and the app.
- Project details: the waiting commits with their PRs, files changed, files worth a look
  (migrations, lockfiles, env, Dockerfile, workflows), CI of the branch, open PRs with CI.
- The last build log in the app and as `deploys logs <project>`.
- Costs over 14 days: per day before and since auto-deploy went off, a month at this pace,
  outlier days marked, about how much one build of a project costs.
- Settings (⌘,): reload interval, menu bar, no Dock icon, open at login, notifications, update check.
- An All tab with both platforms; pin, hide and a note per project.
- PRs waiting per day as a small line; elapsed time of a running deploy; a check that the site
  answers after going live; a note when a newer version is out.
- New commands: `status`, `watch`, `logs`, `open`, `ignore`, `completion`, `details`,
  `github-budget`, and `--json` on any command. `RENDER_API_KEY` works without a keychain.
- Fixes: a failed Render deploy no longer hides the changes; a Vercel build started elsewhere is
  not ticked again; rollback goes to the deploy before the live one; GitHub calls are cached and
  stop before the hourly budget runs out; the menu bar stays current with the window closed;
  `vercel` installed through nvm, volta or fnm is found.
- Errors are written to `~/Library/Logs/DeployCenter.log`.

## 0.4.0

- Counts what waits on GitHub: commits and merged PRs not live, per project and in total,
  and open PRs. A menu bar icon with the number.
- `deploys changed` and `deploys deploy-changed [--yes]`; `deploys vercel map`.
- The last lists show at once and are read again every 15 minutes; a notification when a
  deploy ends; changed projects first; the waiting commits on GitHub from the context menu.

## 0.3.0

- Build costs per day and project from Vercel's billing; a warning when something else
  (a workflow, a deploy hook, a Blueprint) still starts builds.

## 0.2.0

- Preview deploys, rollback, commit-based change detection, universal binary.

## 0.1.0

- Turn off auto-deploy on Vercel and Render; deploy the newest commit by hand from one window.

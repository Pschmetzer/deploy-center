# Ideas and fixes

A list of fixes and ideas found by reading the whole repository (December 2026, on top of `f3b2b5f`).
Each entry names the file and line it was found at (search by content, lines move), the problem or the idea,
the effort (**S** an hour or less, **M** a few hours, **L** a day or more, or a decision first) and the value
(**high**: wrong live actions, data loss, security; **med**: a visible bug or a confusing text; **low**: polish).

`[x]` means done, with the pull request that did it. Entries are checked against the code again before they are built:
one that turns out wrong is struck through with the reason.

Nothing here adds caps, limits, gates or new questions; nothing may start a build, deploy or rollback on its own.

## Providers

1. [ ] `providers/vercel.sh:472` — `vercel_latest` prints `none\t\t?` when a project has no deployment; the contract in docs/PROVIDERS.md wants `none\t\tnone`. Check for a missing deployment first. **S** · med
2. [ ] `providers/render.sh:345` — `render_latest` has the same `none\t\t?` for a service without deploys. **S** · med
3. [ ] `providers/vercel.sh:428` — `lastAt` is `0` instead of `null` when a project has no production deploy, so it reads as 1970. **S** · med
4. [ ] `providers/vercel.sh:662` — `vercel_cli_team` calls `vercel api` directly, skipping the keychain token and the timeout of `vercel_run`; with only a token set it says the team is unknown. **S** · med
5. [x] `providers/vercel.sh:683` — `vercel_cli_map` runs `jq … > tmp && mv`: a failing jq leaves the temp file and still prints success. **S** · med (#1203)
6. [x] `providers/vercel.sh:691` — `vercel_cli_map` rewrites the repo map without `file_lock`, while `remember_repo` locks the same file. **S** · med (#1203)
7. [ ] `providers/vercel.sh:471` — the project name goes into query strings unencoded (also lines 544 and 599). Encode with jq `@uri`. **S** · low
8. [ ] `providers/vercel.sh:585` — `doctor` runs `vercel api --help` without a timeout; a hanging CLI blocks doctor. **S** · low
9. [ ] `providers/render.sh:269` — `lastAt` comes from the newest attempt, not the live deploy, against the contract (same in netlify, cloudflare, amplify, coolify, digitalocean). Decide whether the field or the contract text changes. **M** · med
10. [ ] `providers/render.sh:61` — the key goes into the curl config without `curl_cfg_quote` (also line 236); the legacy keychain path skips `key_of`'s character check. **S** · high
11. [x] `providers/netlify.sh:130` — the fallback curl puts the JSON body on the command line with `--data`. Use a 0600 file like `http_call`. **S** · med (#1203)
12. [x] `providers/cloudflare.sh:137` — the same `--data` body on the command line in the fallback curl. **S** · med (#1203)
13. [x] `providers/digitalocean.sh:91` — the comment says `http_call` puts the body on the command line; it writes a 0600 file. Fix the comment. **S** · low (#1203)
14. [x] `docs/PROVIDERS.md` (HTTP calls) — says the body goes on the command line and that an HTTP date in Retry-After is not read; `lib/http.sh` does both differently. **S** · low (#1203)
15. [x] `providers/netlify.sh:63` — comment says "a mkdir lock", the code uses `file_lock`. **S** · low (#1203)
16. [x] `providers/netlify.sh:205` — the fast id check is a loose glob (`xxxxxxxx-xxxx-*-*-*`) that lets any text into an API path; use the strict pattern of `_id_of`. **S** · med (#1203)
17. [x] `providers/digitalocean.sh:185` — the same loose fast id glob. **S** · med (#1203)
18. [ ] `providers/cloudflare.sh:60` — a broken `cloudflare.json` breaks the state, self-tests and account calls with cryptic jq errors; Netlify moves such a file to `.bak`. **M** · med
19. [x] `providers/cloudflare.sh:414` — when `cf_patch_config` dies, the cleanup after `||` never runs: the lock, the toggling record and the trap stay. Run it in a subshell. **S** · high (#1203)
20. [x] `providers/cloudflare.sh:495` — `rollback <id>` does not check the id before it goes into the API path. **S** · med (#1203)
21. [ ] `providers/cloudflare.sh:478` — `cancel` (not supported) builds the dashboard URL through `cloudflare_account`, which can call the API. **S** · low
22. [ ] `providers/cloudflare.sh:557` — `doctor` reads the old global `.selftest` instead of the per-project self-tests. **S** · low
23. [x] `providers/cloudflare.sh:616` — the account id from `cloudflare account <id>` or `CLOUDFLARE_ACCOUNT_ID` is not checked before it goes into API paths. **S** · med (#1203)
24. [x] `providers/coolify.sh:400` — after pinning a commit, a 2xx answer that is not JSON makes jq fail under `set -e` before the unpin: the app stays pinned to the old commit. **S** · high (#1203)
25. [x] `providers/coolify.sh:593` — `coolify_set_url` prints "set" even when jq failed and nothing was saved. **S** · med (#1203)
26. [ ] `providers/coolify.sh:186` — an unknown Coolify status is shown as "building"; the contract says null. **S** · low
27. [ ] `providers/coolify.sh:105` — the `_call` wrappers drop stderr on success, so `DEPLOYS_HTTP_TRACE` never shows for Coolify, DigitalOcean, Fly, Deno, Koyeb, Northflank, Firebase and GitHub Pages. **S** · low
28. [x] `providers/coolify.sh:532` — `--id` as the last argument: `shift 2` fails and the command ends silently (also netlify.sh:593, digitalocean.sh:510). **S** · med (#1203)
29. [ ] `providers/firebase.sh:178` — "deploy" picks the newest finalized version, which can be a preview channel version, and puts it live. Pick from the live channel's releases. **M** · high
30. [x] `providers/firebase.sh:285` — `url --dashboard` without a project prints `/project//hosting`. **S** · low (#1203)
31. [ ] `providers/deno.sh:181` — redeploys the newest deployment of any branch to production, a preview branch included. Filter on the production branch. **M** · high
32. [x] `providers/koyeb.sh:83` — a service name matching more than one service takes the first; refuse and ask for the id, as Render does. **S** · high (covered by the open #1180)
33. [x] `providers/northflank.sh:120` — the same first-match for service names. **S** · high (covered by the open #1180)
34. [ ] `providers/northflank.sh:132` — rows for image services and fetch errors have no `latestId` key. **S** · low
35. [ ] `providers/northflank.sh:142` — services are fetched one after the other; the other providers fetch in parallel. **S** · low
36. [ ] `providers/heroku.sh:185` — the whole app list goes to jq as one `--argjson` argument (argument size limit on large accounts). **S** · low
37. [ ] `providers/fly.sh:131` — a paused app (no started machine) counts as deployable, then deploy dies. **S** · med
38. [ ] `providers/railway.sh:141` — a service without any deployment counts as deployable, but redeploy needs one (also koyeb.sh:92). **S** · med (Koyeb: #1234)
39. [ ] `providers/railway.sh:211` — `deploy_json` returns `id: null` right after the start, so `watch` cannot follow it (also netlify.sh:467, ghpages.sh:199). **M** · med
40. [ ] `providers/amplify.sh:269` — `off --all` takes `--all` as an app name ("no app --all"). **S** · low
41. [x] `providers/ghpages.sh:277` — a broken `ghpages.json` is replaced by a list with only the new site: every other site is lost. **S** · high (#1203)
42. [ ] ~~`providers/ghpages.sh:186` — the workflow runs are fetched in `deploy_json` and never used. **S** · low~~ Not done: the runs fetch is the access check: a token without Actions read fails here, before the deploy is reported.
43. [x] `providers/hook.sh:357` — `--allow-private` at `add` is not saved, so a hook to a private address can never fire (the error even suggests the flag). **S** · med (#1203)
44. [x] `providers/hook.sh:556` — `hook_remove` rewrites the state file without `file_lock`. **S** · low (#1203)
45. [ ] `providers/netlify.sh:244` — the ignore rule check misses a `[build] # comment` header or a comment after the rule. **S** · low
46. [ ] `providers/netlify.sh:634` — `doctor` does not count `<VAR>_CMD` as a key source, though `key_of` reads it (most providers). **S** · med

## Disk and performance

47. [x] `lib/disk.sh:451` — old dependency folders are guarded against `/` as the root, so the containment check passes everything. Guard each path against its own repository. **S** · high (#1199)
48. [x] `lib/disk.sh:297` — the search for old `node_modules` goes into nested git repos, which are judged on their own elsewhere. Prune folders with their own `.git`. **S** · high (#1199)
49. [ ] `lib/disk.sh:178` — `sed "s#^$HOME#~#"` breaks when the home path holds `#` or regex characters. Use `${p#"$HOME"}`. **S** · low
50. [ ] `lib/disk.sh:131` — `disk_du` needs perl for its time limit and has no fallback. **S** · low
51. [x] `lib/diskjunk.sh:315` — deletes with `rm -rf` after a plain prefix test, not through `disk_rm_guard` like every other list step. **S** · high (#1199)
52. [ ] `lib/perf.sh:209` — `perf_lock` breaks a lock older than 30 s even while its owner lives, and `perf_unlock` removes any lock. **S** · med
53. [ ] `lib/diskworktrees.sh:156` — the ignored-file probe runs without `-c core.quotePath=false`; names with umlauts come back quoted and are matched wrongly. **S** · med

## Command line

54. [x] `lib/stranded.sh:355` — `repos rescue --auto --yes` pushes branches and opens PRs without `require_write`, so a team observer is not stopped. **S** · high (#1201)
55. [x] `deploys:1406` — `journal_add` hashes the last line before repairing a missing newline; after a crash `journal verify` reports a broken chain. **S** · high (#1201)
56. [x] `deploys:1857` — the printed cron line is `*/120 * * * *` for intervals over 59 minutes, which cron does not accept. **S** · med (#1201)
57. [ ] `lib/autofixcfg.sh:42`, `deploys:4441` — on Linux it says "Autofix runs every 2 h" although only a cron line was printed. **S** · low
58. [x] `deploys:3873` — `deploys details`: when `gh` fails the checks become `null\nnull` and jq aborts the whole command. **S** · med (#1201)
59. [ ] `deploys:4120` — `deploys secrets` (and the pre-commit hook) flags e-mail addresses and long lines as secrets, because it compares against the full log mask. **M** · med
60. [x] `lib/http.sh:169` — the error message keeps the query string, so signed URLs land in stderr and logs. **S** · high (#1201)
61. [x] `lib/x-speed.sh:124` — `stat -f` is tried first; on Linux it prints file-system info before failing and breaks the JSON. **S** · med (#1201)
62. [x] `lib/prsfix.sh:254` — `date -r <epoch>` has no Linux fallback. **S** · low (#1201)
63. [x] `lib/x-speed.sh:44` — the Linux date fallback ignores the injected clock `speed_now`. **S** · low (#1201)
64. [x] `deploys:3214` — `deploy --wait --timeout 30x` is checked only after the build started; `--timeout` without `--wait` is ignored silently. **S** · med (#1201)
65. [ ] ~~`lib/verify.sh:62` — `watch a --and b --json` runs the others without `--json`, mixing text into the JSON. **S** · med~~ Not done: `watch` prefixes every line of each project's output, so `--json` lines stay separable; not a bug.
66. [ ] `lib/verify.sh:154`, `deploys:69` — redirects: the default follows 5, `--follow` 3, the help says 3. **S** · low
67. [ ] `lib/verify.sh:224` — `--warmup` counts only the sleeps, not the time of each try, so it can run far longer than asked. **S** · med
68. [ ] `deploys:4318` — `deploy-changed --when-green` checks the local deploy window once, then may start after it closed while waiting. **M** · high
69. [ ] `lib/githost.sh:357` — the GitLab list of risky files is its own copy, misses entries and matches `Dockerfile` anywhere in a path. **S** · med
70. [ ] `lib/githost.sh:339` — a failing GitLab compare shows 0 commits instead of "could not compare". **S** · med
71. [ ] `deploys:1569` — a cost row without `ServiceName` makes jq fail and the whole day counts as missing. **S** · low
72. [ ] `deploys:2806` — `ai_ask` retries after a curl timeout, when the request may already have been billed. Retry only connection errors. **S** · med
73. [x] `deploys:2872` — the message says `--lang` needs `en` or `de`, but anything is accepted. **S** · low (#1201)
74. [x] `deploys:4530` — `autofix set-token` saves characters that the fire step later refuses. Check on save. **S** · med (#1201)
75. [ ] `deploys:2338` — `scan` and `check` read the running count outside the lock, so two starts at once can both pass. **M** · low
76. [ ] `deploys:2526`, `lib/x-joblock.sh:24` — `mkdir` locks, which `file_lock`'s own comment calls unsafe on Rust coreutils. **M** · low
77. [ ] ~~`lib/ghcache.sh:15` — every process shares the temp names `$f.out` and `$f.out.e`, so concurrent calls can mix bodies. **S** · med~~ Not done: the shared names are on purpose (no mktemp and rm process per call), and with_heads asks for each path once, so no two readers share them.
78. [x] `lib/names.sh:38` — the typo check passes the list as one argument and silently skips on failure, so a mistyped `--exclude` excludes nothing. **S** · high (#1201)
79. [ ] `lib/completion.sh:39` — tab completion offers flags the commands refuse (`deploy --yes --no-cache`, `status --platform`, `changed --no-github`, `journal search`) and lacks `journal backup`/`restore`. **S** · low
80. [x] `deploys:111` — `report` is listed twice in the help; the journal usage lacks `restore`; the short deploy usage lacks `--timeout`. **S** · low (#1201)
81. [ ] `deploys` (logs) — `deploys logs app foo` says "Unknown option foo" instead of "the line count must be a number". **S** · low
82. [ ] `lib/locks.sh:33` — lock names refuse spaces, but Render service names may hold them. **S** · med
83. [ ] `lib/schedule.sh:84` — `schedule every` refuses `--wait` and `--wait-for-window`, which `schedule daily` takes. **S** · low
84. [ ] `deploys:4728` — `deploys certs` checks hosts one after the other (10 s each). Run six at a time. **S** · low
85. [ ] `deploys:4646` — `providers enable/disable` and `ignore` leave a temp file and the lock when jq fails. **S** · low
86. [x] `lib/stranded.sh` — the temp names `stranded-idx.*` and `dsess.*` are not cleaned by `tmp_sweep`; a crashed rescue leaves a git index of your code in TMPDIR. **S** · med (#1201)
87. [x] `lib/clean.sh:33` — `df -k` without `-P`: a long device name wraps and the free space is read wrongly. **S** · low (#1201)
88. [x] `deploys:1127` — `why` is not local in `all_json` and leaks into the caller. **S** · low (#1201)
89. [ ] `deploys:3424` — `rollback`/`cancel` run the provider again without the global `--json`/`--color` flags. **S** · med

## Mac app

90. [x] `app/Relief.swift:315` — the list of paused processes is decoded all or nothing; one unknown entry empties it and the file is deleted, so stopped processes can no longer be resumed. **M** · high (#1204)
91. [x] `app/Relief.swift:491` — one bad record empties the relief history, and the next entry overwrites the file. **S** · med (#1204)
92. [x] `app/DetailViews.swift:141` — "Build again" in the log sheet always builds production: a failed preview goes live, and the commit and cache choice are lost. Use the failed attempt like the row's retry. **S** · high (#1204)
93. [x] `app/MainWindow.swift:1909` — ⌥⌘R on a failed preview retries without asking, though the shortcut sheet says it asks first. **S** · med (#1204)
94. [x] `app/DeployConfirmSheet.swift:74` — removing a project in the sheet can flip the default button from Cancel to "Go live", so Return deploys. **S** · high (#1204)
95. [x] `app/Speed.swift:155` — risky alerts make the risky answer the Return default ("Switch on" speed mode, "Clear the Mac" at 168, automatic deploys at BackgroundJobs.swift:189, merge without asking at PullRequests.swift:173, remove account at PullRequests.swift:613). **S** · high (#1204)
96. [x] `app/ClaudeAI.swift:169` — Save stays off unless the untrimmed text starts with `sk-ant-`, so a pasted key with a leading space cannot be saved. **S** · med (#1204)
97. [x] `app/Autofix.swift:79` — the owner check reason says "every 10 minutes" whatever interval is picked. **S** · low (#1204)
98. [x] `app/Accounts.swift:196` — the last keychain failure is never cleared and shows again for unrelated errors. **S** · low (#1204)
99. [x] `app/Accounts.swift:69` — the doc says the first account becomes the active one; it never does. **S** · low (#1204)
100. [x] `app/Accounts.swift:153` — `.combine` merges the Switch and trash buttons into one VoiceOver element. **S** · med (#1204)
101. [ ] `app/SetupViews.swift:228` — reads the clipboard text on every redraw to offer "Paste key". Check the type only. **S** · med
102. [ ] `app/ScheduledTasks.swift:487` — the clipboard watch keeps running five minutes after the sheet closed. **S** · med
103. [ ] `app/ScheduledTasks.swift:501` — German says "Schlüssel" where the rest of the page says "Token". **S** · low
104. [ ] `app/ScheduledTasks.swift:308` — the tasks export is not written atomically, unlike the other exports. **S** · low
105. [ ] `app/Notify.swift:94` — with neutral notifications the repeat reads "Still failing: A deploy needs a look". **S** · low
106. [ ] `app/Shipped.swift:110` — every load starts a task that is never cancelled; an older one can finish last and show another project's PRs. **S** · med
107. [ ] `app/Store.swift:753` — cache writes run unordered, so an older answer can land after a newer one. **S** · low
108. [ ] `app/SpeedLive.swift:111` — every 2 s the whole speed journal is read and decoded on the main thread, and the days list is republished. **S** · med
109. [ ] `app/SpeedLive.swift:61` — a DateFormatter per row. **S** · low
110. [ ] `app/SpeedLive.swift:81` — German shows "merged" for "merging". **S** · low
111. [ ] `app/Speed.swift:266` — German help text "Ein ab so vielen Pull Requests …" is broken. **S** · low
112. [ ] `app/PullRequests.swift:320` — the Claude account watch timer runs every 30 s forever, even with the screen asleep. **S** · med
113. [ ] `app/AppQuit.swift:295` — quitting runs `ps` synchronously on the main thread, under memory pressure. **S** · med
114. [ ] `app/ReliefView.swift:335` — the relief history is read and parsed on every redraw of the performance panel; dates ignore the app language (336). **S** · med
115. [x] `app/Relief.swift:474` — German effect line shows "6.2" instead of "6,2". **S** · low (#1204)
116. [ ] `app/Journal.swift:276` — `load(limit:)` decodes every line, then keeps the last ones. **S** · med
117. [ ] `app/Report.swift:166` — the journal is read on the main thread (also HealthScore.swift:140, WeekGoals.swift:108, Journal.swift:634, Today.swift:146). **M** · med
118. [ ] `app/AutoshipSettings.swift:140` — `@State` initial values read files on every view init (also DeployWindowSettings.swift:7, RulesSettings.swift:178, PresetManager.swift:137, ScheduledTasks.swift:116). **S** · low
119. [ ] `app/DetailViews.swift:296` — `LogText.overlap` is quadratic; a long log with many blank lines stalls each reload. **M** · med
120. [ ] `app/Logos.swift:139` — blocking `getaddrinfo` inside an actor holds a pool thread for seconds. **S** · low
121. [ ] `app/AppQuit.swift:353` — clean.log is rotated without a lock while the script appends; a DateFormatter per line. **S** · low
122. [ ] `app/DiskMap.swift:148` — a failed move to the Trash shows only the system text, without "Could not move it to the Trash". **S** · low
123. [ ] `app/CoolingChart.swift:37` — chart labels "Time", "°C", "Pad" are English only (also CostsSheet.swift:224, PerfCharts.swift:125 "t"); VoiceOver reads them. **S** · low
124. [ ] `app/JournalStats.swift:273` — weekday names follow the system language, not the app's (also 282). **S** · low
125. [ ] `app/SpeedLive.swift:138` — dates formatted in the system language instead of the app's (also DiskJunk.swift:96, EveningReport.swift:40, DiskIdle.swift:173, DiskMap.swift:258, DiskSpace.swift:476, DiskClean.swift:137, PullRequests.swift:281, Report.swift:238). **S** · low
126. [ ] `widgets/TodayWidget.swift:91` — counts without plural: "1 warten", "3 baut", "1 Konflikt"/"2 Konflikt", "1 bauen gerade" (lines 91–127, MacLoadWidget.swift:77). **S** · med
127. [ ] `app/CommandPalette.swift:124` — "1 warten", "1 laufen" (also Sessions.swift:72 "3 wartet", Report.swift:149 "1 days", CostsSheet.swift:200 "1 builds", DiskLarge.swift:365 "1 apps"). **S** · low
128. [ ] `app/Row.swift:513` — German "in der Schlange"; elsewhere "Warteschlange". **S** · low
129. [ ] `app/MainWindow.swift:139` — the menu says "Select all changed", the palette "Tick all changed"; one verb. **S** · low
130. [ ] `app/DiskLarge.swift:346` — icon buttons without accessibility labels (DiskLarge 346/348/420/422, DiskDupes 214/217, DiskMap 198/308, DiskJunk 87, Sessions 168, SpeedLive 147, PresetManager 221). **S** · med

## iPhone app

131. [ ] `ios/App/Clients.swift:463` — "Vercel returned no deployment id." is English only (also 637 Render, 141 "bad URL"). **S** · low
132. [ ] `ios/App/Intents.swift:70` — Shortcuts titles and descriptions ("Open a project", "Prepare a deploy", "Project") have no German in Localizable.xcstrings. **S** · med
133. [ ] `ios/App/PhoneStore.swift:861` — `order[$0.status]!` crashes once the status gets a new case. **S** · low
134. [ ] `ios/App/FailureHint.swift:26` — help anchors built from headings with `<project>` and `<id>` do not match GitHub's slugs (also app/ErrorHelp.swift:19). **S** · low
135. [x] `ios/App/SettingsView.swift:147` — "Privacy policy" opens a German-only page; English users have no English privacy notice. Needs an English page. **M** · med (#1232)

## Integrations

136. [x] `integrations/raycast/src/lib/deploys.ts:464` — "Deploy changed" confirms a list, then runs `deploy-changed --yes` without `--only`: a push in between starts projects you never confirmed. Pass `--only` for each. **S** · high (#1205)
137. [x] `integrations/raycast/src/lib/deploys.ts:244` — a call ends only on `close`; a helper that keeps the pipes open turns a finished deploy into a timeout (also vscode/src/cli.ts:148). Copy the MCP server's exit grace. **S** · med (#1205)
138. [x] `integrations/claude-code/mcp/deploys.mcp.json:10` — the example turns on session control (`DEPLOYS_MCP_SESSION_CONTROL=1`), which the README calls off by default. **S** · high (#1205)
139. [x] `integrations/claude-code/skills/deploy-center/SKILL.md:25` — names `deploys autodeploy-on`, which does not exist (it is `deploys vercel|render autodeploy-on`). **S** · low (#1205)
140. [x] `integrations/mcp/README.md:141` — the tools table lacks `deploys_desktop_archive`; the environment table lacks `DEPLOYS_MCP_SESSION_CONTROL` (348); `DEPLOYS_MCP_SLOW_TIMEOUT` names only two of its tools (342). **S** · med (#1205)
141. [x] `integrations/README.md:7` — no row for `vercel-shim/` (also README.de.md); Raycast lists 6 of 15 commands; Claude Code skills are `/deploy-center:deploys-*`. **S** · low (#1205)
142. [x] `integrations/alfred/deploys-plan.sh:32` — runs `deploys plan --json` on every key press without the cache the other filters use. **S** · med (#1205)
143. [x] `integrations/notify/README.md:43` — `watch.sh` options `--journal`, `--routes`, `--state` are not documented. **S** · low (#1205)
144. [x] `integrations/VERIFY.md:3` — says a release is one zip; it also holds the CLI tarball and `checksums.txt`. **S** · low (#1205)

## Docs

145. [x] `docs/SECURITY-MODEL.de.md:37` — the German data-flow table and the lines after it (40, 44, 45) say nothing leaves the Mac, nothing builds without a click and nothing merges; the English page lists the exceptions (PR conflicts, rescue, tasks, schedule, deploy-at, autoship, speed mode, auto-merge). **S** · high (#1207)
146. [x] `docs/UNINSTALL.de.md:105` — the removal table lacks the tasks routine tokens. **S** · med (#1207)
147. [x] `docs/AUTOFIX.de.md:18` — lacks `autofix limits` and "until it is green" (`autofix persist`). **S** · low (#1207)
148. [x] `docs/TROUBLESHOOTING.de.md:373` — lacks "Speed mode does not start" and "A pull request is not merged"; one heading English (365). **S** · med (#1207)
149. [x] `docs/LOCAL-SESSIONS.de.md:105` — lacks waking stopped sessions (`desktop-sessions wake`). **S** · low (#1207)
150. [x] `docs/PERF.de.md:78` — lacks `disk clear <kind>` and `disk auto-all`, which delete or move files. **M** · med (#1207)
151. [x] `docs/SCAN.de.md:86` — lacks `nightly history`. **S** · low (#1207)
152. [x] `docs/FAQ.de.md:13` — links English pages "(englisch)" where a German page exists (also GLOSSARY.de.md, FIRST-START.de.md, GOOD-FIRST-ISSUES.de.md, CLI.de.md). **S** · med (#1207)
153. [x] `docs/ERSPARNIS.md` — `ERSPARNIS.md` and `ZAHLEN.md` are not built into `/de/docs/` because the build looks for `*.de.md`. **S** · med (#1207)
154. [x] `docs/CLI.de.md:40` — `deploys deploy-json … --yes` is not a command. **S** · med (#1207)
155. [x] `docs/GUARD.md:61` — says the guard does not cover Netlify, Cloudflare, Amplify, DigitalOcean, Coolify; it covers every host that can switch auto-deploy off (also 45, 89, GUARD.de.md:43). **S** · med (#1207)
156. [x] `docs/APP-STORE.md:54` — status table says 1.0 (2), the project is at 1.1. **S** · low (#1207)

## Website

157. [ ] `site/de/**` — the footer of the German pages is English and links English guides even where a German one exists. **M** · med
158. [x] `site/guides/vercel-ignored-build-step/` — four pages (this guide, ignored-build-step-or-auto-deploy-off, the agents build bill post, /claude-code/) have no German twin. **L** · low (#1236)

## Tests and scripts

159. [ ] `scripts/check-size.sh:8` — `app/MainWindow.swift` (2458 lines) and `app/Store.swift` (2439) are over the 2400-line limit on `main`, so precheck fails for everyone. Move a part of each into its own file. **M** · med
160. [x] `lib/prsfix.sh:282` — `DEPLOYS_PRS_CLONE_WAIT` is named in no docs page, so precheck fails on `main`. Add it to docs/CLI.md. **S** · med (#1201)
161. [x] `tests/cli/watch-hooks-tokens.sh:75` — `deploys window -- --json` dies with "Unknown option": the strict word check of `window` does not let `--` through. **S** · med (#1201)
162. [x] `tests/suites.txt` — `disk-archive-safety`, `disk-trash` and `disk-worktree` are in no list (suites.txt, suites-map.txt, ci.yml), so `tests/all.sh` never runs them; `welle10-tests.sh` fails on it. **S** · high (#1199)
163. [x] `lib/disklarge.sh:272` — `ps -axo args= | grep -qF "<app>/Contents/"` finds its own grep, so every app counts as in use and `disk apps trash` never moves one. **S** · high (#1199)
164. [x] `tests/perf-shed-tests.sh:81` — killed stand-in processes become zombies where PID 1 does not reap them (containers), and `kill -0` still says alive (also perf-finished, perf-guard, cli-misc). Check for state `Z`. **S** · med (#1234)
165. [ ] `tests/x/speed-focus.sh:14` — the plutil stand-in runs `/usr/bin/plutil -lint`, which Linux does not have. **S** · low
166. [ ] `tests/install-tests.sh:140` — "install without jq" links whatever `command -v rm` returns, which can be a shell wrapper that does not work in the reduced PATH. Take the tools from /bin and /usr/bin. **S** · low
167. [ ] `tests/install-tests.sh:350` — the "dead proxy" test sets only `HTTPS_PROXY`; curl prefers `https_proxy`, so the request can really go out. **S** · med
168. [ ] `tests/install-tests.sh:325` — compares `md5sum` outputs, and macOS has no `md5sum`: both sides are empty and the test can never fail there. **S** · med
169. [x] `tests/cli-misc-tests.sh:75` — `kill -0 "$(cat kid)"` passes when the file was never written. **S** · low (#1234)
170. [x] `tests/cli-misc-tests.sh:143` — "observer: freeze add is allowed" also passes when the command dies with a usage error (same for `limit`). **S** · low (#1234)
171. [x] `tests/cli-misc-tests.sh:153` — the list of commands for the observer read/write sort takes only the first label of a case line, so `unlock`, `domains`, `perf`, `disk`, `repos` and more are never checked. **S** · med (#1234)
172. [ ] `tests/repos-cleanup-tests.sh:107` — both `--scheduled` tests are skipped on Sundays; there is no weekday seam. **M** · low
173. [x] `tests/script-tests.sh:1790` — the three budget-brake tests are skipped without a word on the 1st of each month. **S** · low (#1234)
174. [ ] `tests/repos-tests.sh:134` — passes when `repos schedule on` writes no job file at all. **S** · med
175. [ ] `tests/repos-tests.sh:132` — the schedule tests run only with a real `launchctl` (also repos-cleanup, stranded); nightly-tests shows how to use a stand-in on Linux. **S** · med
176. [ ] `tests/control-tests.sh:100` — the quiet window is built from `date +%H` before the call: flaky at the full hour. **S** · low
177. [ ] `tests/evening-tests.sh:66` — "today" is computed apart from the run: flaky at midnight (also morning, handover-people, morning-people). **S** · low
178. [ ] `tests/cli12-unit.sh:206` — "doctor --fix writes nothing" compares `ls -lR`, which has minute resolution. **S** · low
179. [ ] `tests/providers/coolify.sh:99` — "all 14 functions defined" prints ok after a loop of fails (also netlify, digitalocean, hook). **S** · low
180. [ ] `tests/` — no test runs `ci --exit-code`, `scan start --findings`, `verify --max-time` and `--retry-connrefused`, `disk dupes --clone`, `prs check --install`, `deploys triggers`, or `nightly fix|review` through the CLI. **M** · med
181. [ ] `scripts/check-public.sh:52` — `/home/<name>` without a trailing slash is not caught. **S** · med
182. [ ] `scripts/check-public.sh:61` — `/Users/me/../<name>` passes the allow-list. **S** · low
183. [ ] `scripts/check-public.sh:139` — a line with one allowed address (`demo@example.com`) hides a real one on the same line. **S** · high
184. [ ] `scripts/check-public.sh:163` — `--commits` also counts the diff's context lines as added. **S** · low
185. [ ] `scripts/check-bash32.py:72` — a comment like `# cat <<END` switches the check off until a line `END` (also check-secrets.py:44). **S** · med
186. [ ] `scripts/check-bash32.py:16` — misses `declare -g`, `${x:0:-1}` and `exec {FD}>` with capitals. **S** · med
187. [ ] `scripts/check-bash32.py:47` — `\"` inside a string is not handled, so a later `# mapfile` comment is flagged. **S** · low
188. [ ] `scripts/check-secrets.py:21` — misses a header on a continuation line, a header in a variable and `wget --header=`. **S** · med
189. [ ] `scripts/check-strings.py:22` — interpolation with three levels of parentheses is not compared. **M** · low
190. [ ] `scripts/check-strings.py:30` — 41 `L(` calls are never parsed, and nothing says so. **M** · low
191. [ ] `scripts/check-docs.py:98` — an IndexError at 13 Settings tabs; tabs on a second `case` line are missed. **S** · low
192. [ ] `scripts/check-docs.py:174` — a code fence that is never closed hides the rest of the file from the checks. **S** · low
193. [ ] `scripts/check-links.py:34` — `srcset` is not checked (also check-site.py:55). **S** · med
194. [ ] `scripts/coverage.py` — a missing trace folder ends in a traceback; an empty one says 0.0 % with exit 0. **S** · low
195. [ ] `scripts/coverage.sh:20` — with the Mac's bash 3.2 (no `BASH_XTRACEFD`) the trace goes into the captured stderr. **S** · low
196. [ ] `scripts/precheck.sh` — `check-workflows.py`, `check-script-flags.py`, `check-build.py` and `export-strings.py --check` run only in the switched-off CI. Add them (seconds). **S** · med
197. [ ] `scripts/check-size.sh:5` — the comment says "raised to 4650", the limit is 4900. **S** · low
198. [ ] `scripts/check-disables.sh:8` — counts `node_modules` after `npm ci`, so the ceiling differs between machines. **S** · low
199. [ ] `scripts/new-provider.sh:79` — the generated test does not source `tests/isolate.sh`. **S** · low
200. [ ] `scripts/flaky-check.sh:31` — lines are sorted without their suite, so a flip can be blamed on the wrong test. **S** · low
201. [ ] `examples/config/validate.sh:60` — only one of the three example configs is checked against the schema. **S** · low
202. [ ] `examples/config/hooks.d/pre-deploy-backup:6` — backs up `journal.jsonl` in the config folder and ignores `DEPLOYS_JOURNAL`. **S** · low

## Feature ideas

Ideas for users that need a decision before they are built.

- [x] `deploys why <project>`: one answer to "why is this not live?" (auto-deploy off, waiting for a window, failed, held by a rule, frozen), from what `plan`, `window`, `freeze` and `rules` already know. **M**
- A "dry week" report: what would have shipped with auto-deploy on in the last 7 days, built from the journal and GitHub merges, to show the savings. **M**
- Menu bar: a small "next window opens in 2 h" line when a deploy window is closed. **S**
- iPhone: a lock-screen widget with only the count of commits waiting. **M**
- [x] `deploys pin <project> <sha>`: remember a known-good commit per project for a later rollback, shown in the rollback dialog. **M** (see New features)

## New features

Built end to end (CLI command, Mac app, tests, docs), one pull request each. `[x]` is done, with its pull request.

- [ ] `deploys pin`: a known-good commit per project; `rollback --dry-run` and the app's rollback question name it; `pin restore --yes` goes back to it. **M**
- [ ] `deploys why <project>`: one answer to "why is this not live?" (ignored, snoozed, locked, frozen, window closed, held by a rule, failed, CI red, auto-deploy off), with the command that clears each reason; the app's details show the same list. **M**
- [x] Daily tasks templates: ready-made prompts (dependency updates, flaky tests, docs drift, changelog) to add with one command or click. **M** (this PR)
- [x] `deploys pin`: a known-good commit per project; `rollback --dry-run` and the app's rollback question name it; `pin restore --yes` goes back to it. **M** (#1233)
- [x] `deploys why <project>`: one answer to "why is this not live?" (observer mode, ignored, snoozed, locked or over its limit, window closed, failed, nothing new, a hold rule), with the command that clears each reason; the app's details show the same list. **M** (this PR)
- [ ] Daily tasks templates: ready-made prompts (dependency updates, flaky tests, docs drift, changelog) to add with one command or click. **M**
- [ ] A first-run checklist (`deploys setup`): what is set up and what is next, step by step, read from doctor, providers, the guard and the schedule. **M**
- [x] Ready-made Daily Tasks presets (maintenance, quality, release prep, hardening): `deploys tasks presets`, `tasks add <repo> --preset <id>`, and a "Ready-made" menu in the Daily Tasks window. **M** (this PR)
- [ ] `deploys eta`: how long the waiting deploys take, from each project's median build time (one after the other and side by side); the deploy question in the app says "about 4 min". **S**
- [ ] `deploys since`: what happened since you last looked (deploys, failures, new waiting commits), with a mark that moves on each look; the app's window says it once after a long break. **M**

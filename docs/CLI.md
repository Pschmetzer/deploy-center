# Command line: `deploys`

The app is a window over one bash script, `deploys`. You can use it on its own. It is inside the
app at `Deploy Center.app/Contents/Resources/deploys`, and `./deploys` in this repo.
`deploys --help` prints every command, and at its end the commands of each provider that is on.
There is a manual page too: `man deploys` after a Homebrew or `install.sh` install, `man man/deploys.1` in a checkout (written by `scripts/build-man.py` from this help and the table below).
A mistyped command gets one line with the nearest ones (`Unknown command "chaged". Did you mean: changed?`).

A project is named the same way everywhere: by its name, or as `<platform>:<name>` when two
platforms have one of that name (`render:api`). Names that would change an API path (`/ ? # & %`)
are refused before anything is asked; only ids of Amplify, Northflank, Railway and GitHub Pages may have one `/` (`amplify:<appId>/<branch>`).
To pick one from a list instead of typing it, the [fzf picker](../integrations/fzf/README.md) prints
`<platform>:<name>`: `deploys logs "$(deploys-fzf.sh)"`.

## What do I want? Which command?

| I want to | Command |
|---|---|
| see what is connected, and what to fix | `deploys doctor --text` |
| see every project | `deploys list` |
| see what is merged but not live | `deploys changed` (why it waits: `--why`) |
| follow a build until it ends | `deploys watch my-project` |
| read why a build failed | `deploys logs my-project 200 --grep error` |
| see the last deploys, or only the failed ones | `deploys history my-project 30 --failed` |
| go back to the deploy before | `deploys rollback my-project --dry-run` shows which one; without `--dry-run` it asks first (without a terminal it needs `--yes`) |
| stop a running build | `deploys cancel my-project` |
| close the weekend for deploys | `deploys freeze add sat,sun 0 --reason "weekend"` |
| see what builds cost | `deploys costs` (Vercel) or `deploys cost-per-pr` (`deploys fail-cost`: only the failed ones) |
| check my keys, and how old they are | `deploys creds` |
| see which background jobs are on | `deploys jobs` |
| get one hint on something never used | `deploys tips` |

Every command, with its options, is listed below.

## Everyday commands

```bash
deploys doctor                          # what is connected (JSON)
deploys certs [--days 14] [--json]      # TLS certificate of every project's address (also the platform's own domain); exit 1 when one runs out within N days. A host that cannot be reached is "unknown", not a failure.
deploys domains [--warn 30] [--json]    # custom domains apart from the platform's own addresses, with the days their TLS certificate has left; exit 1 inside --warn (certificate only, no registration lookup)
deploys domains <project> [--json]     # the domains set on one project: whether the host has verified them, whether DNS points right, and the records to set (Vercel, Render: verification; Netlify: whether the certificate covers the name). Exit 1 when one is not right. Reads only
deploys domains-expiry [--warn 30] [--exit-zero] [--json]   # when the registration of each custom domain runs out, soonest first: the registered name (shop.example.com → example.com) is looked up once in RDAP (rdap.org, only the domain name is sent; answers kept a day in rdap-cache.json). Exit 1 when one runs out within --warn days or has run out (--exit-zero: 0 all the same); a name RDAP does not answer for is "unknown" (exit 1 only when none could be read). The Mac app checks the same in Settings → Platforms, "Domain registrations". Reads only
deploys dns-check [--exit-zero] [--json]   # whether each custom domain's DNS points at the host its project runs on: the CNAME (else the A records) from the Mac's own resolver (dig, else host) against each host's domains and published addresses. "elsewhere" when it names another host (a half-done move), "none" when nothing answers, "unknown" for a proxy or an address the table does not know. Problems first; a lookup that fails (no network, a timeout) is "not checked", not "none"; exit 1 on elsewhere, none or a failed lookup (--exit-zero: 0 all the same). The Mac app checks it in Settings → Platforms, "Site checks". Reads only
deploys seo-check [<project>...] [--exit-zero] [--json]   # whether a production site is hidden from search engines by accident: its home page (custom domain, else URL) and /robots.txt are fetched with curl; flagged are a noindex in the X-Robots-Tag header or a robots meta tag, and a robots.txt that disallows everything for every crawler (the staging setting that reached production). Also noted: no robots.txt, no sitemap in it. Previews are not checked. Hidden first; exit 1 on a hidden site (--exit-zero: 0 all the same). The Mac app checks it in Settings → Platforms, "Site checks". Reads only
deploys health-paths [<project>...] [--path /x]... [--save] [--json]   # which health endpoints each production site answers: /health, /healthz, /api/health, /api/healthz, /status, /_health, /ping, /up and each --path, a GET each; one counts when it answers 2xx with a small body that is not an HTML page (a single-page app answers every path). Also asks 3 addresses of the sitemap (pages in --json). Suggests the first as the address for verify and uptime checks; --save keeps it per project in health-paths.json, and `deploys verify` without --path asks it. Otherwise reads only
deploys autofix-stale [<project>...] [--json]   # open autofix pull requests whose project is green again: a later deploy is ready, so someone else fixed it. Each with the gh command that closes it; nothing is closed here. Reads only
deploys follow [--since 15m] [--timeout 30m] [--json]   # what the journal says was started in the last --since (the newest start per project), each followed until it is live or failed, all at once; one summary line ("8 live, 1 failed"). Exit 1 when one failed or was canceled. After a batch: deploys deploy-changed --yes && deploys follow. Only watches
deploys provider-check [<provider>...] [--json]   # each provider that is on, checked against its contract (docs/PROVIDERS.md) with your account: a JSON list, every key present, a known phase, a latestId with each phase, lastAt in seconds, repo as owner/name. Exit 1 on a problem. Reads only
deploys limits [--json]                            # the API rate limits of GitHub and of every platform that is on, in one table (a platform that sends no rate limit headers says "not reported"); reads only
deploys headers-check [<project>...] [--exit-zero] [--json]   # the security headers of each production site (custom domain, else URL; curl, HEAD else GET, the last response after redirects): Strict-Transport-Security with a max-age of 180 days or more, Content-Security-Policy, X-Content-Type-Options: nosniff, frame protection (X-Frame-Options or CSP frame-ancestors), Referrer-Policy, Permissions-Policy; graded A (all six) to F. Also noted: a Server or X-Powered-By header naming a version. Worst first; exit 1 when a site has neither HSTS nor frame protection (--exit-zero: 0 all the same). The Mac app checks it in Settings → Platforms, "Site checks". Reads only
deploys redirect-check [<project>...] [--exit-zero] [--json]   # whether http:// and the www/apex twin of each custom domain lead to one https address: curl follows http:// and https:// of the domain and of its twin (www.example.com for example.com, and back); "no https redirect" when http:// stays on http, "split" when the twin lands on another address. A twin that does not resolve is fine. Problems first; exit 1 on one (--exit-zero: 0 all the same). The Mac app runs it with dns-check, seo-check and headers-check under Settings → Platforms, "Site checks". Reads only
deploys site-check [<project>...] [--exit-zero] [--json]   # dns-check, seo-check, headers-check, redirect-check, mixed-content, cookie-check, cache-check, compress-check, meta-check, tls-check, notfound-check, security-txt, image-check, sitemap-check and access-check side by side, one line each with what needs a look (--json: each check's own JSON, null for one that could not run, and the problems added up). Exit 1 when one found a problem, else 3 when a check could not run (--exit-zero: 0 all the same). The same as the Mac app's "Site checks" card. Reads only
deploys page-weight [<project>...] [--no-save] [--json]   # how many bytes each production home page ships: the page and the same-site scripts and style sheets it names (at most 40), as sent (compressed where the server compresses), per kind. Each run is kept in page-weight.json (the last 60 per project, with the live commit from the journal), so the next run says how much it grew since the last run and since the first; --no-save leaves the history alone. Biggest first. The command palette measures and names the biggest growth. Reads only
deploys link-check [<project>...] [--max 60] [--external] [--markdown] [--exit-zero] [--json]   # broken links on the production sites: the home page's links and the addresses in /sitemap.xml (same site only, other sites too with --external), up to --max per site, asked one by one with curl (HEAD, else GET). Broken: any 4xx or 5xx, or no answer; 401, 403 and 429 count as behind a login or a limit. Most broken first; exit 1 on a broken link (--exit-zero: 0 all the same). The command palette copies the broken ones as Markdown. Reads only
deploys mixed-content [<project>...] [--path /x]... [--exit-zero] [--json]   # http:// resources on the https production sites: the home page (or each --path) is searched for scripts, style sheets, frames, images and media loaded over plain http://. Browsers block scripts, styles and frames ("blocked") and warn about images and media ("warned"); plain links are left out. Most first; exit 1 on a blocked one or a page that does not answer (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys video list --dir <folder>... | show <file> | open <file> | check <file> [--exit-zero] [--json]   # the video editor's cuts (edit_decisions.json): list every one below the folders, show the clips, open one in the app, check that sources exist and out is after in (exit 1 on a problem); changes no file ([Video editor](VIDEO-EDITOR.md))
deploys cookie-check [<project>...] [--exit-zero] [--json]   # the cookies the production home pages set (redirects included): Secure, HttpOnly and SameSite of each. Weak: no Secure on an https site, or a session-like cookie (session, sid, auth, token, jwt, login in the name) without HttpOnly; a missing SameSite and HttpOnly on other cookies are notes. Only names are kept, never a value. Most weak first; exit 1 on a weak cookie (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys legal-check [<project>...] [--exit-zero] [--json]   # imprint and privacy page of the production sites, and the trackers the home page loads (exit 1: a page is missing)
deploys unused-subs [--days 30] [--json]   # paid services (deploys subs) whose project of the same name has not shipped for 30 days, with the monthly cost
deploys quota-pace <name>=<used>/<limit>... [--warn <percent>] [--exit-zero] [--json]   # percent used and the projection to month end for quotas you name (bandwidth, calls, images); exit 1 on warn or over
deploys i18n-check <folder>... [--base <lang>] [--exit-zero] [--json]   # translation keys one language has and another lacks, from the language files of a folder (exit 1: a key is missing)
deploys cache-check [<project>...] [--exit-zero] [--json]   # Cache-Control of each production home page and up to six of its same-site scripts and style sheets: does a deploy reach browsers at once? A problem: HTML kept longer than five minutes without revalidation, or an asset without a content hash in its name kept a day or more. Notes: HTML without Cache-Control, a hashed asset kept less than a day. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys compress-check [<project>...] [--exit-zero] [--json]   # brotli or gzip on each production home page and up to six of its same-site scripts and style sheets (the ones cache-check reads). A problem: a text file of more than 1 KB sent uncompressed. A note: gzip where brotli would be smaller. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys meta-check [<project>...] [--path /x]... [--exit-zero] [--json]   # the <head> of each production home page (or each --path): title, viewport, <html lang>, description, the canonical link and the Open Graph tags link previews use. A problem: no title, no viewport, a canonical link to another host (often the platform's own address or staging), or an og:image that does not load. Notes: no description, lang, og:title or og:image. Most problems first; exit 1 on a problem or a page that does not answer (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys tls-check [<project>...] [--exit-zero] [--json]   # which TLS and HTTP versions each production address speaks: HTTP/2 or HTTP/1.1, HTTP/3 offered in Alt-Svc, TLS 1.3, and whether TLS 1.0 or 1.1 is still accepted (a problem; only an answer counts). Notes: no TLS 1.3, HTTP/1.1 only. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys notfound-check [<project>...] [--exit-zero] [--json]   # what a made-up path on each production address answers, following redirects. A problem: 200 (a soft 404: search engines index the error page and monitors see nothing wrong; common for single-page apps) or a server error. Notes: a redirect before the answer, a 404 page with no link back. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys security-txt [<project>...] [--exit-zero] [--json]   # /.well-known/security.txt (RFC 9116) on each production address: how researchers report a hole. An HTML answer counts as no file. Problems: no Contact field, no Expires field, past its Expires date. Notes: no file, Expires within 30 days or more than a year ahead. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys image-check [<project>...] [--exit-zero] [--json]   # the <img> tags of each production home page (the first 20 with a src), each image fetched once. Problems: no alt attribute (alt="" for a decorative one is fine), an image that does not load, over 500 KB. Notes: no width and height (the page jumps while loading), a JPEG or PNG over 100 KB. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys sitemap-check [<project>...] [--exit-zero] [--json]   # each production sitemap, found through robots.txt or at /sitemap.xml (an index: its first sitemap): its addresses counted and the first ten asked without following redirects. Problems: a sitemap named in robots.txt that does not load as XML, addresses on another host, addresses answering 404 or 5xx. Notes: no sitemap, addresses that redirect, no lastmod, the newest lastmod over 180 days old. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys access-check [<project>...] [--exit-zero] [--json]   # the accessibility basics of each production home page, from its HTML as served. Problems: links and buttons with no text a screen reader could say (no words, aria-label, title or image with alt inside), form fields with no label (a placeholder is not one), a viewport that blocks zooming. Notes: no <h1> or more than one, heading levels that skip, iframes without a title. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Also a row of the Mac app's "Site checks" card. Reads only
deploys runtimes [--warn 90] [--refresh] [--exit-zero] [--json]   # the Node and Python version each project's GitHub repo pins (.nvmrc, .node-version, package.json engines, .tool-versions, .python-version, runtime.txt; read with gh, kept a day in runtimes-cache.json, --refresh asks again) and when that version's support ends, ended first. For a Vercel project the Node.js version in its settings is compared too: `DIFFERS` marks a pin with another major than Vercel builds with (`engines.node` overrides the setting, `.nvmrc` and the like are not read by the build); it does not change the exit status, and a setting that could not be read is named. Exit 1 when one has ended or ends within --warn days, or a repo could not be read (--exit-zero: 0 all the same). The Mac app checks the same in Settings → Platforms, "Runtimes". Reads only
deploys vulns [--min low|medium|high|critical] [--exit-zero] [--json]   # the open Dependabot security alerts of each project's GitHub repo (read with gh, each repo once), worst first: counts per severity, the packages and their fix version, since when the oldest is open. An alert whose CVE is in CISA's catalog of known exploited vulnerabilities is marked "being exploited" and listed first, whatever its severity (the public catalog is downloaded at most once a day into kev-cache.json, with nothing of yours in the request). That is an order to work in, not a statement about CRA conformity. A repo whose alerts cannot be read (Dependabot off, no access) is listed as not readable. --min leaves out lower severities; exit 1 when an alert is left (--exit-zero: 0 all the same). The Mac app checks the same in Settings → Platforms, "Security alerts". Reads only: nothing is dismissed
deploys bot-prs [--stale 30] [--json]   # the open pull requests by Dependabot, Renovate and other bot accounts in each project's GitHub repo, oldest first, each with the state of its head commit's checks (green, failing, pending, none) and stale past --stale days. The green ones are the cheap wins to merge in GitHub; nothing is merged here. Also a card in the Mac app's Settings → Platforms. Reads only
deploys scan-alerts [--exit-zero] [--json]   # the open secret-scanning alerts (type, validity, age; the secret itself is hidden by GitHub and never read) and code-scanning alerts (rule, severity, tool, file) of each project's GitHub repo; a repo where a kind is off says so. Leaked secrets first. Exit 1 on a secret alert or a critical or high code alert, or when no repo's alerts could be read (--exit-zero: 0 all the same). Also a card in the Mac app's Settings → Platforms. Reads only
deploys repo-check [--markdown] [--exit-zero] [--json]   # vulns, scan-alerts, branch-protection, actions-audit, runtimes, repo-hygiene and bot-prs side by side, one line each with what needs a look; problems are the findings each check exits 1 on (a repo it could not read is not counted, but named in its line and marked), hygiene and bot pull requests only inform (--markdown: a list to paste; --json: each check's own JSON, null for one that could not run). Exit 1 when one found a problem, else 3 when a check could not run (--exit-zero: 0 all the same). In the Mac app: "Check the repos" in the command palette copies the Markdown. Reads only
deploys deps-drift [--package <name>] [--dev] [--refresh] [--markdown] [--json]   # the npm packages two or more of your projects' repos use at different major versions (package.json read with gh, kept a day in deps-cache.json; --refresh asks again), the widest spread first, with the repos behind the newest. 0.x keeps its minor (0.14); workspace:, file:, git and * are left out. --dev counts devDependencies too, --package shows one package wherever it is. The command palette copies it as Markdown. Reads only
deploys ci-minutes [--days 30] [--repo <owner/repo>]... [--price <usd per minute>] [--json]   # how many minutes GitHub Actions ran for your projects' repos (or the --repo given) in the last --days days, per repo and per workflow, the most first, with runs, failed runs and the average run (gh, at most 1000 runs per repo). Each run counts from its start to its last update, rounded up: an estimate, not the bill (public repos and a plan's free minutes are not charged). --price turns minutes into US dollars (Linux runner: 0.008). The Mac app checks it in the Costs sheet. Reads only
deploys stale-branches [--days 90] [--repo <owner/repo>]... [--markdown] [--json]   # branches in your projects' repos (or the --repo given) that are merged into the default branch (squash merges too: the branch tip is the head of a merged pull request) or whose last commit is older than --days days, per repo, merged first (gh; the default branch, protected branches and those with an open pull request are left out; a comparison is kept in stale-branches-cache.json while the branch points at the same commit). The command palette copies it as Markdown. Reads only: nothing is deleted
deploys actions-secrets [--days 365] [--all] [--repo <owner/repo>]... [--exit-zero] [--json]   # the GitHub Actions repository secrets of your projects' repos (or the --repo given) unchanged for --days days or more, the oldest first (gh; names and dates only, GitHub never gives a value). --all lists every secret with its age; a repo without admin access is "not readable". A reminder to rotate keys, like env-age for the hosts. The Mac app checks it in Settings → Platforms. Reads only
deploys branch-protection [--repo <owner/repo>]... [--exit-zero] [--json]   # is the default branch of each project's repo (or the --repo given) protected? Classic branch protection and the rulesets that apply to it (gh): protected or not, pull request required, status checks required, force pushes and deletion blocked. Unprotected is a problem; a protected branch without a required pull request or check is a note, and what only an admin may read is "unknown", not a guess. Unprotected first; exit 1 on an unprotected one or a repo that could not be read (--exit-zero: 0 all the same). The Mac app checks it in Settings → Platforms. Reads only: nothing is changed on GitHub
deploys repo-hygiene [--repo <owner/name>]... [--json]   # in each project's GitHub repo (or the --repo ones): a README, a LICENSE and a SECURITY.md (public repos), CODEOWNERS, a Dependabot or Renovate config and a .gitignore, looked for in the root, .github/ and docs/. Archived repos are skipped; the repos missing most first. Also a card in the Mac app's Settings → Platforms. Reads only
deploys org-hygiene [--org <name>]... [--json] [--min-score <n>]   # how each GitHub organization of the projects (or the --org ones) is set up: two-factor sign-in required (30 points) and used by every member (20), members' base permission read or none (20), at most 3 owners (10), members cannot create public repositories (10), no outside collaborators (10); a score of the checks that could be read (what only owners may read is "not known" for others). Counts only, never a name. The iPhone app scores the same way. Reads only
deploys identity [whoami] [--file f] [--login l] [--teams list] [--json] | of <vercel user> | map   # who you are for deploy-center.json: GitHub login, teams (gh api user/teams, kept an hour), the role "roles" gives (highest match; no match with a roles map: viewer; teams not readable: only the login's own role), "phoneUsers" and "breakGlassTeams" (which also bind --force); of: the GitHub login behind a Vercel user name ("identities"); map: adds byGithub to journal lines. Same rules as the iPhone app (ios/Tests/fixtures/identity). Reads only
deploys repo-access [--repo owner/name]... [--file f] [--json] [--exit-zero]   # deploy keys (how many, older than a year, able to write), the host names the webhooks send to (those not on "allowedWebhookHosts" marked) and the GitHub Apps on the organization; counts and host names only, never a key title, path or secret; admin-only lists are "not known". Exit 1 for a host not allowed or a key that writes. Reads only
deploys change-log [<project>] [--days 30] [--json]   # the changes to production of a project (or all) from the journal, newest first: deploys that went live or failed, rollbacks and every --force, with who, why and the change class; counts per kind. Read only. Same journal words as the iPhone app's change history (ios/App/ChangeLog.swift). DEPLOYS_CHANGE_LOG_NOW (tests)
deploys freeze-breaches [--file deploy-center.json] [--days 90] [--json] [--exit-zero]   # production deploys (live, rollback; not previews) the journal shows inside a freeze of deploy-center.json (top level: every project of the file; projects.<name>: that one; both ends included, in the freeze's tz) without a "forced" line of the same project in the 6 hours before: a deploy from the host's dashboard, a git push or another Mac. Forced lines are listed apart as break glass. Exit 1 when there is a breach. Same rules as the iPhone app (ios/Tests/fixtures/freeze-breaches). DEPLOYS_FREEZE_BREACHES_NOW (tests)
deploys phone-setup-link [--provider vercel|render|github]... [--vercel-team <id>] [--github-org <org>]... [--team-repo <owner/name>]... [--label <text>] [--from-config] [--json] | check <link> [--json]   # a deploycenter://setup link for the iPhone app (hosts, Vercel team, GitHub organizations, repos with a deploy-center.json, a label) that never holds a key: a key-like name or value, an unknown name or a value that does not fit refuses the whole link; check says what a link fills in. --from-config: the providers on here and the repos of deploys team. QR: qrencode -t ansiutf8 '<link>'. The app's rules are ios/App/SetupLink.swift (same cases); the app shows what such a link sets and asks before it applies it
deploys release-train [--file deploy-center.json] [--next 4] [--json]   # when the next release trains of deploy-center.json leave ("releaseTrain": days, at, tz, projects; docs/TEAM.md); a departure inside a top-level freeze is listed as skipped with its reason; only shows, nothing starts on its own. Same rules as the iPhone app (ios/Tests/fixtures/release-train). DEPLOYS_RELEASE_TRAIN_NOW (tests)
deploys actions-audit [--repo <owner/repo>]... [--exit-zero] [--json]   # risky patterns in the GitHub Actions workflows of your projects' repos (or the --repo given; gh). Problems: permissions: write-all, pull_request_target with a checkout of the pull request's code (a "pwn request"), and event text (a title, body, branch name, commit message) put straight into a run: script. Warnings: no permissions: block, third-party actions not pinned to a commit SHA (actions/* and github/* left out). Findings are kept in actions-audit-cache.json while a file is unchanged. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). The Mac app checks it in Settings → Platforms. Reads only
deploys ci-health [--days 14] [--repo <owner/repo>]... [--markdown] [--exit-zero] [--json]   # the GitHub Actions workflows on the default branch of your projects' repos (or the --repo given) over the last --days days (gh, at most 300 runs): each workflow's state now (its last finished run), how long it has been red, the share of finished runs that passed, and flaky runs (a failure that later passed on the same commit). Red first; exit 1 when one is red now or a repo could not be read (--exit-zero: 0 all the same). The command palette copies it as Markdown. Reads only: nothing is re-run
deploys unreleased [--repo <owner/repo>]... [--min 1] [--markdown] [--json]   # how many commits landed on each repo's default branch since its latest release (else its newest tag), since when, the newest few and the pull requests among them, most first (gh). With more than 250 commits (GitHub's limit for one answer) the newest 200 are read and the pull requests among them are a minimum ("at least"). --min leaves out repos with fewer commits; a repo with no release and no tag is "never released". The command palette copies it as Markdown. Reads only: nothing is tagged
deploys forecast [--warn 80] [--json]   # this month's build cost so far, projected to the end of the month (an estimate: Vercel billing, shared by the journal's deploys; Render's build minutes count only with `deploys price set render`), with a warning near the `budget` limit; exit 1 when over
deploys clients [list] | set <client> [--markup <percent>] [--included <n>] [--contact <mail>] [--lang <xx>] | remove <client> | invoice|quota|time [--month YYYY-MM] | report|mail <client> [--month YYYY-MM] | notes <client>   # per client (cost center): Vercel cost with your markup, deploys against the agreed number (exit 1: over), a monthly report, time entries for Toggl or Harvest, a mail draft, release notes in their language ([SAVINGS.md](SAVINGS.md#clients-of-an-agency))
deploys cost-centers [--by cost|deploys] [--days 30|--month YYYY-MM] [--json|--csv] | set <project> <center> | remove <project> | list   # Vercel build charges per cost center (cost-centers.json: an exact name or a prefix with *), with each center's share in percent; --by deploys splits by the deploys in the journal instead (Render, no price needed). A cell that starts with = + - @ is defused in the CSV
deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--by-author] [--json]   # the build minutes behind each pull request, the dearest first: a start that names its pull requests in the journal (`deploys shipped`) has its build seconds (failed builds too) split evenly over them, priced with your price of a build minute (`deploys price`, DEPLOYS_<P>_USD_PER_MIN) where one is set; the sum, the figure per pull request and the builds that name none. The Mac app shows the top five in the Costs sheet. Reads only; `--by-author` asks GitHub who wrote each one and sums agents and people apart
deploys cost-per-pr --pr <n> [--days 30] [--project <p>] [--json]   # one pull request, build by build: when, which project, how long, how many pull requests shared it, failed or not
deploys preview-cost [--project <p>] [--json]         # what the previews cost since each project last went to production: previews, build minutes and, with a price set, dollars, from the journal; failed previews are not told apart from other failed builds and are not in it; reads only
deploys claude-report [--yesterday] [--json] [--push] [--offline]   # one day of Claude Code: tokens and estimated cost by model, the pull requests the sessions linked and how many are merged (gh; not with --offline), failed builds, how long sessions waited for you, and the top 3 wasters with their hints; --push sends the line through deploys notify. Also in deploys morning (yesterday) and deploys digest. Reads only ([CLAUDE-WATCH.md](CLAUDE-WATCH.md))
deploys claude-quality [--days 30] [--repo <owner/name>]... [--prs] [--json]   # the pull requests of Claude Code sessions (claude/ branches in the repos of `deploys sessions`) by model (the Co-Authored-By line) and kind of task (from the title): merged, red build after the merge, reverted, Autofix needed, follow-up commits ([CLAUDE-CODE.md](CLAUDE-CODE.md)). Reads only
deploys claude-usage [--today|--days 7] [--project <p>] [--session <id>] [--top 10] [--json]   # the tokens (input, output, cache write, cache read) the Claude Code sessions on this Mac used, per model, project, day and session, from their transcripts (DEPLOYS_CLAUDE_PROJECTS), with an estimate at API list prices (own prices: claude-prices.json). The Mac app can show the day's sum in the menu bar. Reads only; no message text ([CLAUDE-WATCH.md](CLAUDE-WATCH.md))
deploys model-check [--days 1] [--all] [--json] | rule [--json]   # the Claude Code sessions whose model does not fit the task by your rule (Haiku for small things, Sonnet for normal implementation, Opus for architecture and hard or repeated errors): Opus to look something up, Haiku editing many files. Sorted by the first prompt's words, edited files, answers and failed tool calls; the rule in model-rule.json. Only a hint with a suggestion: nothing is switched ([CLAUDE-WATCH.md](CLAUDE-WATCH.md))
deploys long-sessions [--days 2] [--all] [--json] | limits [--json]   # Claude Code sessions that grew too long (context, tokens, answers, prompts, compactions) or took on several tasks (branches, pull requests, a long prompt after a pause), with the hint "archive it, start a new session"; limits in long-sessions.json. Only a hint ([CLAUDE-WATCH.md](CLAUDE-WATCH.md))
deploys fail-cost [--days 30] [--project <p>] [--top 10] [--json]   # the build minutes and cost of the builds that failed, per project, the most first, and their share of all build minutes (from the journal; priced with `deploys price` or DEPLOYS_<P>_USD_PER_MIN where one is set; reads only)
deploys pr-size [--days 30] [--project <p>] [--top 5] [--json]   # the pull requests named in the journal's builds, by size (lines added and deleted, from GitHub; S under 50, M under 400, L under 1000, XL beyond), with how many of each size's builds failed; the median size per repo and the biggest. Merged sizes are kept in pr-size-cache.json. Also a card in the Mac app's Costs sheet. Reads only
deploys more [<command>] [--json]   # the extra commands that live in lib/x-*.sh, one line each; with a name, its usage ([EXTRAS.md](EXTRAS.md))
deploys tips [--all] [--json]   # one hint per call on something this Mac has never used (read from the settings files and the journal); each hint comes once before any comes again
deploys env-diff <project> [--json]    # variable NAMES that exist in production but not in preview and the other way round (Vercel; values are never read into output). Exit 1 when they differ; hosts without a preview/production split say so
deploys env-diff <project> --cached [--json]   # the same from the names of the last 15 minutes (env-diff-cache.json, names only), always exit 0 (what the app reads)
deploys traffic <project>   # page views since the live deploy and in the same time before it (Vercel Web Analytics, vercel metrics); reads only
deploys attack-mode <project> on [--hours <n>]|off [--yes] | status [--json]   # Vercel's Attack Challenge Mode for some hours (default 1; visitors get a challenge page), or off; asks first
deploys ci-rerun <project> [--yes]   # start the failed jobs of the newest failed GitHub Actions run of the project's branch again (gh run rerun --failed); asks first
deploys render-scale <service> <instances> [--yes]   # set how many instances a Render service runs (billed per instance; ignored while autoscaling is on); asks first
deploys render-cost [--json]                          # what the running Render instances cost a month and so far this month: instance type × instances × time, with a dated price table (an estimate, not an invoice; cron jobs, databases, disks, bandwidth not in it); your own prices: DEPLOYS_RENDER_PRICES=<file>; reads only
deploys render-job <service> "<command>" [--yes]   # start a one-off job on a Render service (billed by Render); asks first
deploys crons [<project>...] [--json]   # Vercel cron jobs (path, schedule, switched off or not; switch them off at Vercel) and Render cron jobs with their last run of the past 30 days (exit 1 when it failed); reads only
deploys render-expiry [--days <n>] [--json]   # your free Render Postgres databases with the time left until they expire (deleted 14 days later); no date is "unknown"; exit 1 within 7 days
deploys render-failures [<service>...] [--days <n>] [--json]   # what crashed at Render in the last 7 days (time and reason), suspended services and used-up build minutes; a cause Render does not give is "not known"
deploys render-maintenance [--json]   # maintenance Render has planned or running for your services and databases
deploys comments <project> [--branch <name>]   # the unresolved Vercel preview comments of a project (vercel comments), to read before shipping; reads only
deploys retention [<project>...] [--json]   # how long Vercel keeps each project's deployments, by kind (retention settings); reads only, change them at Vercel
deploys purge <project> [--type cdn|data] [--yes]   # empty a Vercel project's CDN and Data cache without a deploy (vercel cache purge); asks first
deploys maintenance <service> [on|off] [--url <page>] [--yes]   # Render's maintenance mode of a web service: shows it, or switches it (asks first; --url: your own page)
deploys vercel-budget [<project>] [--set <dollars>] [--yes]   # Vercel's Spend Management budget and spend, team or project (vercel billing budgets); --set changes only the amount and asks first (--yes without a terminal)
deploys vercel-deployments [--json]   # Vercel deployments in the last 24 hours (all pages, approximate) next to the plan's documented daily limit; without a known plan the count alone
deploys env pull <project> [--target production|preview] [--out <file>] [--force]   # the project's environment variables into a .env file readable by you only (0600), default .env.<project>.<target>; prints names, never a value; sensitive values cannot be read back; warns when git would commit the file. Vercel and Render
deploys env push <project> <file> --target production|preview [--yes]   # lists what it would add and set; only with --yes it sets them on the host (nothing is deleted, no build starts). Variables shared with another environment or set for one git branch are left alone. Vercel
deploys prune <project> [--older-than 90d] [--keep 20] [--max 100] [--yes]   # delete old preview deployments: older than --older-than and not among the newest --keep; lists only, deletes (for good) only with --yes, oldest first, at most --max a run. Never production, never one still building, never one an alias of a branch or a domain of yours points at. Vercel, Netlify, Cloudflare Pages
deploys env-age [<project>...] [--days 180] [--all] [--json]   # environment variable NAMES not changed for --days (180) or more, per project, oldest first, from the hosts that say when a variable was last changed (Vercel); variables the host sets itself are left out; --all lists every variable with its age. Production variables changed after the live deploy are named too (they need a deploy to reach the site). A reminder to rotate keys; values are never read into output. The Mac app checks the same in Settings → Platforms, "Keys to rotate". Reads only
deploys env-diff warn on|off|status     # off by default: deploys preview and deploys plan (and the app on the project) name each project whose production and preview variable names differ, before a deploy; never a value, never a stop (also deploys jobs env-diff on)
deploys env-check <project> [--json]   # names the waiting code reads (process.env.X, os.environ, os.Getenv, env::var, getenv …) that production does not have; names only, exit 1 as a gate, 3 when not every file could be searched (Vercel, Render)
deploys env <project> list [--json]      # the environment variable names of a project and where each applies; never a value (Vercel, Render, Netlify, Coolify, DigitalOcean)
deploys env <project> diff .env.example   # names in that file that production lacks (exit 1), and names only the host has; without a file: production against preview, as env-diff
deploys env my-project set API_URL --target preview < value.txt   # the value comes from stdin, never the command line; asks first (--yes without a terminal). --target production|preview|development, repeatable; default production
deploys env my-project rm OLD_KEY         # asks first; without --target the name is removed everywhere. set and rm start no deploy: the change counts from the next one. DigitalOcean: list and diff only, a change through its API starts a deployment
deploys group list [--graph] | add <name> <p>... | remove <name> | run <name> [--preview] [--yes]   # your own ordered groups (groups.json in the config folder): `run` deploys one member after the other, waits until each is live and stops at the first failure. Without --yes it asks on a terminal and otherwise only shows the order. Team groups: `deploys deploy group:<name>`
deploys prepare on [HH:MM] [--weekdays] [--when-green] [--no-freeze] [--yes] [--only <p>]... [--exclude <p>]... [--platform <p>] [--max <n>] | off | status | show | run   # a conditional morning job: it checks its conditions (CI green, no closed deploy window), saves what would go live (`prepare show`) and starts NOTHING, unless --yes is stored in the entry; then it runs `deploy-changed --yes`. It never uses --force through a closed window
deploys creds [--max-age 90] [--json]   # per platform: where its key comes from (environment, keychain, login), whether the host accepts it (asked there; `state`: ok, missing, rejected, unreachable, incomplete), how old a keychain key is. Reads only; never shows a key.
deploys keys [age] [--json]             # per platform that is on: where its key comes from (environment, keychain, the platform's login, missing) and how old a keychain key is; offline, never a value (whether a key is accepted: creds)
deploys keys review [--every 90] [--max-age 90] [--json] [--exit-zero]   # the access review: that list, when it was last confirmed and by whom, what changed since; exit 1 when a review is due (never confirmed or --every days ago) or a keychain key is older than --max-age
deploys keys confirm --yes [--note "..."]   # record that you looked at the list and it is right: who, when, which keys and how old, in access-review.json (0600, the last 50) and as a note in the journal. The iPhone app keeps the same rule
deploys key-store [--json]              # where keys are kept, and the names of keys kept in files (delete the file to remove one). Without a macOS keychain, DEPLOYS_KEY_STORE=file deploys <host> set-key keeps a key in a file only you can read
deploys profile [list] [--json]         # a second set of accounts, keys, rules and history: deploys profile create work, then DEPLOYS_PROFILE=work deploys ...; observer mode of the main config holds in each one, scheduled jobs run for the main config only
deploys doctor --text                   # one line each (ok or the problem), with the fix; the settings files too, as the `lint` extra checks them, and the age of the newest journal backup
deploys doctor --fix [--yes] [--json]   # what to do about each problem, as commands for you to type (lock files a crashed run left in the settings folder, older than an hour, are named with the `rm` command, never removed); shows only. --yes runs the two harmless kinds: `chmod go-w` in the settings folder and `hooks install` in the remembered repo you are in
deploys demo [list|changed|why] [--json]   # the everyday commands with made-up projects: a look without an account; asks nobody and can start nothing
deploys init [<folder>] [--json]        # a repo made ready: which of deploy-center.json and the AGENTS.md rule is missing, and the command that adds it; writes nothing itself
deploys init config [<folder>] | agents   # the text of the two files on stdout
deploys setup [--offline] [--json]      # a first-run checklist in seven steps: tools, a platform, auto-deploy off, the guard, a deploy by hand, and (up to you) a deploy window and a daily deploy; each open step with the command for it. Reads only; Settings → Help shows the same
deploys morning [--hours 24] [--json] [--no-notify] [--no-file] [--offline] [--speak]   # overnight: what was deployed, failed, merged (deploys prs), handed to autofix and still waits, who is on call today, the open claims, the open Codex findings (deploys codex open) and open autofix PRs whose project is green again (deploys autofix-stale); writes ~/.config/deploys/morning/<date>.txt (the newest 30 stay) and sends one notification (also to DEPLOYS_NOTIFY_CMD). Starts nothing
deploys morning schedule on [08:00] | off | status [--json]   # the same every morning (launchd; off until you turn it on)
deploys evening [--hours N] [--json] [--no-notify] [--no-file] [--offline]   # the day since local midnight: PRs merged per GitHub owner (deploys merges, local day; offline: those merged by deploys prs), went live, failed, fixed by autofix (its fix PR merged), still open (deploys prs), and three lines about the load of this Mac when the perf agent runs; writes ~/.config/deploys/evening/<date>.json and .txt (30 days stay) and sends one notification. Starts nothing
deploys evening last [--json]           # the newest saved evening report (what the app shows)
deploys evening schedule on [20:00] | off | status [--json]   # the same every evening at that time (launchd; off until you turn it on; also deploys jobs evening on)
deploys codex [--only <repo>] [--full] [--dry-run] [--json] [--no-notify]   # OpenAI Codex (codex exec, read-only sandbox) reads the commits that landed on the default branch of each repo of deploys repos since its last scan (the first time the whole tree) and lists bugs: severity, file, line, what goes wrong. Runs on a temporary worktree, never in your checkout; writes ~/.config/deploys/codex/<date>-<time>.json and sends one notification. Fixes, merges and deploys nothing. Needs the Codex CLI signed in once; exit 3 without it
deploys codex open [--json]           # every Codex finding that is still open, over all scans (a merged fix PR or a not-a-bug settles one)
deploys codex mark <id>[,<id>] not-a-bug|accepted|open|later <YYYY-MM-DD> [--why <text>]   # your verdict on findings (ids: deploys codex open); open takes it back
deploys codex note <id> [<text>]   # a hint Claude gets with the finding; without text it is removed
deploys codex explain <id> [de|en] | ask <id> <question> | code <id> | blame <id> | issue <id>   # the finding in plain words, a question about it, the code, the commit behind it, a text for an issue (nothing is sent)
deploys codex similar <id>   # Codex looks for the same mistake in every repo; what it finds joins the list
deploys codex rules <repo> | semgrep <repo> [--save]   # rules for CLAUDE.md, or Semgrep rules, from the bugs fixed there
deploys codex pr <owner/repo> <number> | diff <PR URL> | revert <PR URL> --yes   # Codex reads an open pull request; what a fix changed; a pull request that takes a merged fix back
deploys codex stats [--json]   # found and settled per day, hit rate, time to merge, files with the most bugs
deploys codex settings [--json] | set model|effort|skip|secondOpinion|review|standIn|proof|parallel <value> [--repo <name>]   # how the scan and the fixes work; model, effort and skip also per repo
deploys codex night on [HH:MM] | off | status   # scan, second opinion, fixes and review every night; nothing is deployed
deploys leaks [<owner/repo>] [--all] [--json] | mark <owner/repo> <rule> <file> replaced|no-key|open   # the secrets the security check found: still in the code, same key in other repos, replaced (never a value)
deploys codex last [--json] [--repo <name>] [--severity high|medium|low]   # the newest saved bug scan, each finding numbered (n), narrowed to one repo or severity (the numbers stay)
deploys codex fix <n> [--preview]     # finding <n> of the newest scan to autofix like a failed build, with its engine (local: Claude on this Mac; cloud: the routine; see AUTOFIX.md): Claude checks it and opens a fix PR on claude/autofix-<repo>-<sha7>-codex<n>. GitHub repos only; exit 5 when the cloud engine has no routine. --preview shows the masked text and sends nothing
deploys codex fix-all [--only <repo>] [--auto] | status [--json] | stop | auto on|off   # scans the new commits, then Claude on this Mac works through all open findings in the background: one repo at a time, one fix PR per repo. Each finding ends as fixed (settled when the PR is merged), not a bug (settled, with the reason) or skipped (stays open). `auto on` does this after every scheduled scan (off until you turn it on; new findings only, like `--auto`). Merges and deploys nothing itself; waits while the Mac is overloaded
deploys codex schedule on [06:00] | off | status [--json]   # the bug scan every day at that time (launchd; off until you turn it on; waits while the load guard steps back)
deploys dispatch [list|tick|status|set|schedule]   # the idea lists and backlogs of your repos (IDEEN*.md, IDEAS*.md, BACKLOG*.md, TODO*.md, ROADMAP*.md, top level and docs/, read from origin's default branch) as one queue; `tick --yes` (or `schedule on`, every 10 minutes) starts bundled Claude sessions, 1 to 3 items of one repo each, as many as there is room for: on this Mac only what needs it (Xcode, a simulator, Swift, a Mac app, a local database) and only while the load guard is green (`set localMax`, default 2); everything else in the cloud, shared out over your saved Claude accounts by the quota each has left, or through a routine of `deploys tasks` (`set cloudMax`, default 25, at most 99). What stands first in a list goes out first. Left out: items whose `[dc-task:<id>]` marker is on main or that an open pull request has, and every line the list itself calls done or turned down (`[x]`, `1. [x]`, ✅, ~~struck~~, `[erledigt: …]`, `[rejected]`, `– done` at the end, a section "Done" or "Erledigt", a file `…archiv….md`). An item goes out whole, with the lines and open sub-items indented under it; the repos take turns. A local session that ends with an error or without a commit counts as failed: you are told the log, and its items go out again after an hour. `status` also shows what was refused to these sessions, with the line for `localTools` in dispatch.json. With no place free a tick ends without reading the backlogs. A send without a clear answer is not repeated for `ttlHours`. A cloud session gives its place back once its items are in a pull request or on main; `--dry-run` shows what would start. DEPLOYS_DISPATCH_SECONDS (a tick stops handing out after that many seconds, default 780), DEPLOYS_DISPATCH_FIRE, DEPLOYS_DISPATCH_CLAUDE and DEPLOYS_DISPATCH_NOFETCH (tests)
deploys dispatch start --repo acme/shop --yes "Fix the footer" "Add a sitemap"   # your own tasks as cloud sessions right away (`-` reads one per line from stdin; `--sessions 1`-`10`, else at most 3; `--model haiku|sonnet|opus`), each on the saved Claude account with the fewest sessions out for its free quota. What finds no room waits and goes out with the next tick, before the backlog: `dispatch waiting`, `dispatch drop <id>`. `dispatch accounts` lists use, new quota and sessions per account. `dispatch approve` (once, in Terminal) lets you answer the question of Claude whether it may work in the start folder, which holds no project files. In the app: All Sessions > Hand out tasks. DEPLOYS_DISPATCH_CLI and DEPLOYS_DISPATCH_ACCOUNTS (tests)
deploys dispatch show session_0123   # what a cloud session has to do and its pull requests, read from GitHub (no sign-in at claude.ai)
deploys dispatch rules [show|edit]   # your standing rules: the text of `~/.config/deploys/dispatch-rules.md` ends the brief of every session dispatch starts, on every account and also for a task that waited (read when the session starts), here and in the cloud. No file or an empty one changes nothing. A text that looks like a secret is refused: no session starts until it is gone (20000 bytes at most). `edit` opens `$VISUAL` or `$EDITOR`
deploys dispatch plan tasks.md [--repo acme/shop] [--out briefs]   # a list of tasks (a file, - for stdin, or --task "text") as 1 to 3 bundles of related tasks, each with a suggested model (haiku: small, sonnet: implementation, opus: architecture or a hard bug) and a ready session brief: [dc-task:<id>] markers, start from origin/main, full type check before each push, push and open a pull request, the checklist of each kind. Starts nothing; --bundles 1|2|3, --json
deploys tasks [list|blocks|templates|template add|presets|add|export|import|remove|enable|disable|run|tick|schedule|save|routine|set-token|forget-token|accounts|repos|prompt|status]   # your own prompts sent to a Claude Code routine for chosen repos, once, hourly, daily or weekly (~/.config/deploys/tasks.json), to the routine of the Claude account signed in now; nothing goes out without --yes or `deploys tasks schedule on`. `tasks templates` lists ready-made blocks (dependency updates, flaky tests, docs, changelog, security …), `tasks template add <id>… | --all` copies them in as blocks of your own; `tasks presets` and `tasks add <repo> --preset <id>` make a task from a ready-made set (maintenance, quality, release prep, hardening); `tasks export <task>` and `tasks import <file>|-` share one with someone (no account, routine or token; it comes in off). DEPLOYS_TASKS_TOKEN, DEPLOYS_TASKS_PER_DAY and DEPLOYS_TASKS_PER_TASK (no cap unless set), DEPLOYS_TASKS_LATE (360 minutes), DEPLOYS_TASKS_ACCOUNT and DEPLOYS_TASKS_CLOCK (tests) ([TASKS.md](TASKS.md))
deploys digest [--days 7 | --since <date>] [--json] [--no-savings]   # the last week from the journal: deploys, failures, rollbacks, busiest day, who started them, the team's approvals (approved, by whom, forced, asked), projects, and the saving of `ledger` (an estimate; --no-savings skips it, it needs the network)
deploys oncall set team-web [--from 2026-12-14]   # who is on call from that day; `oncall rota a,b,c [--weeks 8]` one week each from this Monday; `oncall` / `oncall list` [--json]; the digest names who is on call
deploys oncall swap 2026-12-24 sam       # one day with someone else, the rota stays (`swap 2026-12-24 --undo`); oncall, list, the digest and failing name it on that day
deploys oncall at 2026-12-24 [--json]    # who is on call that day, past or to come (a swap counted)
deploys oncall clear                     # remove the whole rota; the old one is kept in oncall.json.bak
deploys phone-feed [--refresh|--refresh-all] [--part <name>] [--json] | status [--json]   # what the iPhone app cannot read itself, as one versioned JSON document the Mac app passes on: deploys today and failed, deploys a day for 14 days, build minutes and cost of 7 days, the deploy window (closed now, why, and when it next opens or closes), who is on call, with a `deploys slo set` goal how each project stands against it (the worst 20, 30 days), observer mode (on, and whether from DEPLOYS_READONLY, `deploys readonly on` or the team's observers); with --refresh also the budget (and the project and team lines near or over), the savings, domain and certificate expiry, the custom domains whose DNS does not point at their host, the Claude session counts and how many added lines of each waiting project look like a secret (count and file names only) (kept between refreshes, null when unknown; `--part <name>` reads one part again, `status` says how old each part is and how big the feed is). Counts and dates only: no key, no env value, no commit text. DEPLOYS_PHONE_FEED_NOW and DEPLOYS_PHONE_FEED_SELF (tests)
deploys remote verbs|exec [--dry-run]|fingerprint|pair <device> --name <n> --fingerprint <fp>|devices|unpair <device>|classes [set <class> on|off]|journal [--last N] [--json]   # what the iPhone app may ask this Mac to do (docs/REMOTE.md): a signed command on stdin is checked (signature, time, seq, id, class, verb, arguments, and for live a pin plus window and secrets) and becomes a fixed `deploys` argv; classes read, session, ops and panic on, the others (live, shell, screen, control, mac, power, files) off by default; never `speed set deploy on` or `autoship on`, and a free command only through class shell. DEPLOYS_REMOTE_NOW, DEPLOYS_REMOTE_SELF and DEPLOYS_REMOTE_SHELL_TIMEOUT (tests)
deploys mac apps|open|front|quit <app>|volume|brightness <0-100>|dnd on|off|awake on|off|status|lock|sleep|restart|shutdown --yes   # fixed actions on this Mac, what the iPhone asks for through deploys remote (classes mac, power)
deploys digest --by-owner [--days 7] [--json] [--min-group 5]   # the same per owner of owners.json: deploys, failures and projects of each, "no owner" last; with --min-group (or DEPLOYS_MIN_GROUP) fewer owners than that show only the totals, no view per person
deploys owners set shop team-web        # who looks after a project (free text; a name, platform:name, or a prefix like shop-*); `deploys owners` lists every project seen with its owner, `owners remove <p>`
deploys deputies set team-web sam --until 2027-01-03   # who stands in for an owner while they are away (--from too); `deploys deputies` lists them, `deputies who <p>` names the one to ask today, `deputies remove <owner>`, `deputies prune` drops the ended ones
deploys mcp-policy set writes preview        # the MCP server's rule file for every client (writes off|preview|on, projects a,b, max-deploys, max-per-hour); it only narrows what the client's env allows; `mcp-policy` shows it, `mcp-policy clear [<rule>]`
deploys preview <project> [--json]       # what a production deploy would do: commits, files, risk, rule, deploy window, budget, your checklist points, verdict (`unknown` when the commits or rules could not be read). Starts nothing
deploys timeline [--days 3 | --since <date>] [--project <name>] [--limit 50] [--platform <p>] [--tz <zone>] [--json]   # what happened, newest day first: deploys, failures, rollbacks, forced starts, rules that refused one, and (CLI only) the guard, allowances, autofix hand-overs and settings changes (from the journal and events.jsonl; UTC, or --tz for the text; reads only)
deploys timeline --cost                 # with an estimated cost per deploy: a build with its length in the journal at your price of a minute (deploys price), else this month's Vercel spend shared by its deploys (the share of `forecast`); a sum at the end
deploys recovery [--days 30] [--project <name>] [--json]   # how long a failure lasted until the next deploy of that project; an outage without a later deploy is "open"
deploys health [--days 30] [--project <name>] [--no-ci] [--json]   # 0-100 per project, worst first (formula below); CI is read from GitHub/GitLab, --no-ci stays offline
deploys sessions [--hours 6] [--repo <owner/name>] [--json]   # Claude Code cloud sessions on GitHub: merged (a slot is free), closed, open, waiting (pull request open for `wait` min), stuck (no change for `idle` min), pushed (branch without pull request), orphaned (a branch that never had a pull request and no commit for `orphan` h, also older than the window); each row with lastActivity and local (a session on this Mac has the branch checked out; the others run only in the cloud, summary.cloudOnly); reads only
deploys sessions add|remove <owner/name> | repos | set prefix|wait|idle|hours|orphan <value>   # the watched repos and settings, in sessions.json in the config folder (prefix claude/, wait 3, idle 20, hours 6, orphan 24)
deploys prs [--json] | run --yes [--dry-run] | schedule on|off | set <key> <value>   # your open PRs in every repo: resolve conflicts, merge green ones (docs/PRS.md)
deploys outages [--days 30] [--project <name>] [--limit 20] [--open] [--csv] [--json]   # every outage (first failure until the next deploy of that project) with start, end and length, longest first; an open one lasts until now; only a deploy ends an outage, a rollback does not; --open: only those still going (from the journal; reads only)
deploys heatmap [--weeks 12] [--project <name>] [--json]   # the last weeks as a calendar, one block per day, Monday on top: darker = more deploys, ! = a failure that day (UTC, from the journal; reads only)
deploys merges [--days 14] [--owner <o>]... [--refresh] [--json]   # pull requests merged a day (local days) per GitHub owner and per deployed repo, and how many went out in a deploy (one GitHub GraphQL call a day of history: issueCount of `is:pr is:merged user:<owner> merged:<day>`; owners from vercel-repos.json, merges-repos.txt, the local checkouts, merges.json and --owner; each day cached in merges-cache.json)
deploys shipped [<project>] [--days 7] [--json]   # the pull requests each deploy took live: `deploy` and `deploy-changed` write them (number and title, between the live commit and the commit built) into the journal line of the start; `changed --json` lists the waiting ones as pendingList (reads only)
deploys is-live <commit>|'#<pr>' [--repo <owner/name>] [--project <p>]... [--exit-zero] [--json]   # is this commit (or the merge commit of pull request #42) live yet: per project whose repo holds it, GitHub's compare with the live commit says live or not yet; a live one names the first deploy after the commit from the journal ("live since"), one that waits names `deploys deploy`. A pull request needs one repo (--repo, --project, or projects that share one). Exit 1 while one waits (--exit-zero: 0). In the Mac app: type the commit or #42 into the command palette, "Is … live yet?". Reads only
deploys pr-lead '#<n>'|<owner/name>#<n> [--repo <owner/name>] [--markdown] [--json]   # one pull request's way: when it was opened and merged (gh), and for each project on its repo when the deploy that took it live went live (the journal's start lines that name it, `deploys shipped`), with the waits between. A project whose journal names it in no deploy that went live is "not live yet (by the journal)". In the Mac app: type #42 into the command palette, "Copy the way of …". Reads only
deploys trend [<project>] [--days 30] [--json]   # one sparkline per project (▁▂▃▄▅▆▇█): deploys a day, oldest first, ! under each day with a failure (UTC, from the journal; reads only)
deploys shortcuts [<word>...] [--lang en|de] [--markdown] [--json]   # the keyboard shortcuts of the Mac app, per window, read from the list the app shows on ⌘/; words narrow it (needs the app's copy next to the script; reads only)
deploys handover [--hours 24] [--json] | --issue <owner/repo> [--yes]   # for the next person on duty: projects whose newest start or failure is a failure, the notes of the period, the counts, and the deploy window (closed now? when does it close or open next?); the projects held back now (locked, snoozed, closed by their limit); with a budget set, a line when the month's forecast is near or over it (one read of Vercel's billing; --no-budget leaves it out, and then it asks no platform); --issue opens it as an issue in a private repository, only with --yes
deploys worklog [<pr|branch> [show|add <check> [ok|failed] "text"|post [--yes]]] [--repo <owner/name>] [--model <id>] [--json]   # what sessions checked on a pull request, kept in ~/.config/deploys/worklog: rebased (in a checkout it measures whether HEAD holds origin/main, or --base), typecheck, tests, lint, build, precheck, note, each with time and model; `show` says quietly when no "typecheck ok" entry is there, and nothing waits for it; `post --yes` puts the log on the pull request as one comment (gh) (docs/WORKLOG.md)
deploys state [<project> [show|add decision|error|rule|log "text"|edit|path]] [--repo <owner/name>] [--compact] [--lines N] [--json]   # the memory of a project on this Mac, one Markdown file in ~/.config/deploys/state (never in a repository): decisions, known errors and what fixed them (--fix, --pr, --commit), rules, and a log of the last 20 lines; a deploy from the terminal and a merged autofix PR add a line by themselves (DEPLOYS_STATE_AUTO=off stops that); --repo: the projects of a repository; the Claude Code plugin hands it to a session at its start (docs/STATE.md)
deploys recurring <project> [--line "error line"] [--offline] [--json]   # has this build error come before, and what fixed it: compares the newest failure's error line (or --line) with the known errors of the project memory, merged autofix PRs and the journal (a failure and the start that went live after it); the earlier fix with PR and commit, closest first; `why` shows it as a row and autofix adds it to the hand-over; reads only (docs/STATE.md)
deploys flaky [--days 30] [--within 30m] [--min 2] [--json]   # projects whose build fails and a start soon after works (a retry helped, no new commit in between): a flaky test, a slow registry (from the journal; reads only)
deploys besttime [--days 90] [--min 5] [--next] [--json]   # the weekday and hour (UTC) when your deploys went best and worst; --next: the next good slot that the deploy window (window.json) leaves open (from the journal; reads only)
deploys slo [--days 30] [--goal 95] [--project <name>] [--exit-zero] [--json]   # each project's share of deploys that worked against a goal (slo.json, or --goal); exit 1 when one is below it, for cron and CI (from the journal)
deploys slo --by-month [--months 6] [--exit-zero] [--json]   # the same per calendar month (UTC), side by side, * = below the goal; exit 1 when a project is below it in the running month
deploys slo set 99.5 | off               # write or remove the goal (refused in observer mode)
deploys overdue [--days 180] [--factor 3] [--min 4] [--project <name>] [--json]   # projects that deploy at a steady pace and now have not for more than 3x their usual gap (median); exit 1 when one is (from the journal; reads only)
deploys buildtimes [--days 30] [--project <name>] [--json]   # build time per project as median (p50), p90 and the longest, the slowest p90 first (from the journal; reads only)
deploys incident start "site is down" [--rollback shop] [--project shop] [--yes] | end [--yes]   # the first minutes of an incident in one step: close deploys every day, optionally put one project back to its previous deploy, one journal line, a postmortem template under config/incidents/ with the project's journal of the last 24 hours as its timeline; without --yes only the plan; `end` removes the closing rule (not the rollback) and adds end and duration to the postmortem
deploys export-iac [<project>...] [--keep-previews] [--json]   # the lines for vercel.json (git.deploymentEnabled false) or render.yaml (autoDeployTrigger: off) that keep auto-deploy off in the repository, for the projects where it is off now, so a re-import or Blueprint sync cannot switch it on quietly; --keep-previews (Vercel) instead switches off only the production branch, so Git stays connected and previews keep building; prints only, writes nothing
deploys preflight [<dir>] [--yes] [--timeout 600]   # the project's own build (buildCommand of vercel.json, else npm run build) on this computer before the paid build, so a compile error costs seconds; without --yes it only says what it would run; starts no deploy
deploys freeze-say "friday after 15:00" [--yes]   # a closed time in everyday words, English or German ("Freitag nach 15 Uhr nichts", "am 24.12.2026 nichts", "weekend", "friday until monday" with the days in between), read by a small fixed parser (not a model) into the `freeze add` line; shows it first, writes only with --yes; a sentence it cannot read fully is refused
deploys why-expensive [--days 7] [--json]   # why the last days cost what they did: the three biggest causes in one sentence each (the busiest project, minutes lost on failed builds, a busy day), against the days before; from the journal. `why` explains one deploy. Reads only
deploys provider-status [github] [vercel] [--all] [--components [--uses Builds,Git]] [--json]   # is a host in trouble right now? asks the public status pages (Atlassian Statuspage, no key) of your providers, GitHub and Claude before you start a build; exit 1 on an incident. Reads only; hosts without a feed (Heroku, Railway ...) show as "not checked"; your own pages: `provider-status add <name> <url>`, `remove`, `pages`, `suggest`
deploys footprint [--days 30] [--project shop] [--json]   # a rough energy (kWh) and CO2 estimate of the builds in the journal: build minutes times DEPLOYS_KWH_PER_MIN (default 0.01) and DEPLOYS_G_CO2_PER_KWH (default 400), both assumptions you can set; failed builds count. Reads only
deploys config-check [<dir>] [--json]   # reads vercel.json, render.yaml and netlify.toml for cost traps with file and line: a build that deletes the cache, no ignoreCommand / ignore, autoDeploy: true, several regions or instances; exit 1 on a finding. Plain-text checks; changes nothing
deploys repeat-failures [--times 3] [--days 7] [--json]   # the projects whose newest builds failed the same way N times in a row (same failure text, digits ignored, no success between): another start will most likely cost another build; exit 1 when there is one. Reads only
deploys sim status|ensure|test [--json] [--yes] [--ipad] [--repo <dir>]   # the fixed iPhone simulator for the iOS checks: Xcode and the iOS runtime fit (status), the device "Deploy Center iPhone" exists (ensure; a runtime download of several GB needs --yes), ios/test.sh, ios/build.sh and ios/smoke.sh on it, only when the Mac is green (test); screenshots in the cache folder, never in a repository
deploys after-hours [--days 30] [--hours 08-18] [--tz <zone>] [--project <p>] [--json]   # deploys outside working hours and at weekends (local time), per project, and the failure rate inside against outside (from the journal; reads only)
deploys by-platform [--days 30] [--json]   # per platform: projects, deploys, failures, failure rate and the median build time (from the journal; reads only)
deploys bursts [--days 90] [--factor 3] [--min 5] [--json]   # days (UTC) with 3x the usual number of deploys or more, with their failures and projects (from the journal; reads only)
deploys pairs [--days 90] [--within 10m] [--min 3] [--json]   # projects that are often deployed within minutes of each other, as candidates for deploys group (from the journal; reads only)
deploys failing [--unacked] [--all] [--json]    # the projects whose newest start or failure is a failure, with the time since and the reason; no network, exit 1 when one fails (for cron and the shell prompt); projects you ignore or their host no longer has are left out (`--all` shows them)
deploys ack my-project "looking at the lockfile"   # acknowledge a failure (one journal line); failing and handover show it, failing --unacked leaves it out; a new failure needs a new ack
deploys journal-check [--limit 50] [--json]   # the journal checked line by line: no JSON, empty, missing fields, no ISO time, in the future, unknown result, out of order, written twice; exit 1 on a problem (changes nothing)
deploys claim shop "looking at the build" [--for 4h]   # "I am on it" for a failure, so nobody else starts on it: runs out by itself (5m to 24h), `claim --done shop` sooner, `claim` lists them; `outages` shows the note next to an open outage
deploys quiet-days [--days 30] [--project <name>] [--json]   # days (UTC) without a deploy and without a failure, from the journal; reads only
deploys slowbuilds [--days 30] [--recent 3] [--threshold 40] [--project <name>] [--json]   # projects whose newest builds are more than 40% slower than their usual build time (median of the older ones); exit 1 when one is (from the journal; reads only)
deploys report [--week | --month | --quarter] [--json | --csv | --md | --html] [--no-savings]   # the last 7 (30 or 90) days in one report: deploys, failures and rate, build minutes, the slowest builds, the projects, the period before, the load of this Mac over the last 7 days when the perf agent runs, and the money saved by auto-deploy off (an estimate, needs the network; --csv is one line per project, --md Markdown for an issue or a wiki; reads only)
deploys settings export [--out <file>] | import <file> [--yes] | list   # this Mac's settings (rules, window, budget, groups, prices, Vercel repos, notes ...) as one JSON file for another Mac; never keys or webhook URLs; import shows what changes and writes only with --yes, keeping <name>.bak
deploys settings backup [--keep 14] [--dir <folder>]   # the same export as a dated file in config/backups (0600), only when something changed; the oldest over --keep go. `settings backups [--json]` lists them, `settings import <file>` brings one back, `settings backup schedule on [03:30] [--dir <folder>] [--keep 14]|off` once a day (give --dir a synced folder, e.g. in iCloud Drive, so losing the Mac or the config folder does not lose the backups too)
deploys settings diff <file> [--json]    # field by field, what importing an export or a backup would change here: ~ changed, + comes, - goes (an import replaces a whole file); files the export lacks stay as they are
deploys weeks [--days 7] [--project <name> | --by-project] [--json]   # the last --days days against the same number before: deploys, failure rate, typical recovery, open failures (from the journal; reads only)
deploys export [--format csv|json|ndjson|sql|atom] [--what journal|costs|all] [--days 30 | --since <date> [--until <date>]] [--project <name>] [--platform <p>] [--result <r>] [--out <file>]   # journal and Vercel costs with a fixed schema (below); ndjson: one journal row per line; sql: a script for sqlite3; atom: a feed of the newest 100 rows; --platform and --result keep only those journal rows; secrets in details masked, files 0600
deploys export --format sarif --check <id> [--out <file>]   # the findings of one `deploys check` as SARIF 2.1.0 for GitHub code scanning (below)
deploys clean [--root <dir>] [--days 2] [--worktrees] [--docker] [--min-free <GB>] [--yes] [--json]   # free disk space in old git worktrees: ignored build output, with --worktrees merged worktrees without changes, with --docker Docker's old build cache and dangling images (a report without --yes)
deploys startup [--json]                            # launch agents and daemons: what starts by itself
deploys startup off|on <label> [--yes] [--force]    # launchctl disable and back; daemons: shows the sudo command
deploys updates [--json]                            # Homebrew and App Store updates that wait (nothing is installed)
deploys prs claude plan [--probe] [--json]          # every account: week used, reset, which is next
deploys prs claude auto on|off|status               # switch to the Claude account with room whose week resets soonest
deploys prs drop-check <owner/repo> <branch> <check> --yes   # take a required check that never runs (GitHub Actions off) out of the branch protection; only by hand
deploys cloud-move [--yes] | on|off                   # ask sessions that need nothing of this Mac to continue in the cloud; the list shows what is still to commit or push
deploys best-account [--json]                         # the Claude account with the most free 7-day limit: start new sessions there
deploys limit-plan [--json]                           # per Claude account: where the 7-day limit is heading, full when, Sonnet or Opus; switches nothing
deploys waiting-sessions [--json] [--archive|--nudge --yes]   # sessions that wait for you: archive those with a merged or closed PR, send a "continue" to those that still take a step (one whose turn ended reads a message only once you type there); one that asks you something is left for you
deploys done-check [--hours 72] [--json] [--nudge --yes]   # sessions that claim "done" but left files uncommitted, unpushed or without a pull request (exit 1)
deploys since-incident <"YYYY-MM-DD HH:MM"|HH:MM|3h> [--project <p>] [--hours 48] [--offline] [--json]   # which deploys and commits went live before a bug was reported
deploys questions [--json] [--answer <id> "text" --yes]   # every open question of your sessions, longest wait first. An answer is kept for the session, copied to the clipboard and the session opened: a resting session reads it only once you send something there
deploys new-errors <project> [--json]               # runtime errors never seen before the live release (exit 1); the first run records
deploys live-errors [list [--all]|show <id>|resolve|ignore|reopen <id>|check <p:name> <path> <status|ok>|run|schedule [on|off]|fix [on|off]] [--json]   # errors of the running sites as issues (LIVE-ERRORS.md)
deploys todo [list [--all]|add "text" [--project <p>] [--url <u>] [--note "…"]|tick <id>|undo <id>|refresh|auto on|off|status|run --yes] [--json]   # what waits for a person, to tick off (LIVE-ERRORS.md)
deploys site-walk setup|run [<project>…] [--pages N]|schedule [on [HH:MM]|off]|skip|unskip <project>   # open every page, click everything, list what is broken
deploys twin-check <web> <api> [--json]             # does the waiting frontend use routes or fields the live backend lacks (exit 1: backend first)
deploys diff-check <project> [--json]                # debug leftovers, new external hosts, test keys and cron changes in the waiting code (exit 1)
deploys leak-check <domain> [--json]                # are .env, .git or source maps public, or test keys in the live scripts (exit 1)
deploys backup-check supabase|render <id> [--max-age <hours>] [--json]   # how old is the newest database backup (green, yellow, red; exit 1 if not green); at Render, point-in-time recovery is green
deploys local-apps [status|run <app> --yes|tick --yes|schedule on|off]   # your own Mac apps, built, installed and restarted after a merge ([below](#local-mac-apps)). DEPLOYS_LOCALAPPS_WAIT: seconds it waits for an app to quit or start (tests)
deploys migrate shop [--status|--dry-run|--yes] [--sha <commit>] [--allow-data-loss]   # the project's own database migration against production, commands from migrate.json ([below](#database-migrations)). DEPLOYS_MIGRATE_RETRY: seconds between the health tries (default 5)
deploys price-radar [--days 30] [--json]   # has the host changed its prices? billed price per build minute against the one you set (exit 1: it differs)
deploys plan-advisor [--json] | set <host> <plan> --usd <n> [--minutes <n>] [--over <usd>] | current <host> <plan> | remove <host> [<plan>]   # does your plan at a host still fit? The build minutes of the last three complete months (UTC) in the journal against the plans and prices you enter yourself (plans.json): your plan fits, a smaller one is enough, or a bigger one saves money. Only minutes Deploy Center saw; seats, bandwidth and terms of use are not compared. Changes nothing at a host
deploys mail-check <domain> [--selector <name>] [--json]   # SPF, DKIM and DMARC of a mail domain (exit 1: missing or weak)
deploys memo [<project>] ["text"|--clear] [--json]   # a sticky note per project ("do not deploy until the client says so"); `deploy`, `plan` and `changed` show it as a hint on stderr, it blocks nothing
deploys new-deps <project> [--json]                  # new npm packages in the waiting code, with licence and age (exit 1: very new or risky licence, or a lockfile changed without any package.json)
deploys affected <package>[@version] [--json]       # which live projects hold an npm package: resolved versions, direct or indirect, from the npm or pnpm lockfile at the live commit (gh; exit 1: found, 3: none found but a project could not be checked)
deploys build-machines [--json]                     # the build machine of each Vercel project and on-demand concurrent builds, the costly settings marked with their settings page (reads only; the app marks them in the Costs sheet)
deploys build-machines --compare [--days 30]        # the measured builds of each project priced on the other machine sizes (list price), and how much faster a size would have to be to cost less (one request per project; --json)
deploys ignored-builds [--days 30] [--json]         # how often the Ignored Build Step of a Vercel project skipped a build, and about how many build minutes that saved (reads only)
deploys runtime-jump [--days 14] [--factor 1.5]     # production deploys after which billed invocations, bandwidth or runtime dollars jumped: one billing day before against one after (--json; reads only, a hint and no proof)
deploys claude-perms [--accept] [--json]            # did Claude Code's permissions get looser: a deny rule gone, Bash(*) or mcp__* allowed for good, bypass as the default mode (user and project settings files, only read; exit 1: found; --accept takes the present state as meant)
deploys subs [add <name> <amount> month|year [--renews <date>]|remove <name>] [--json]   # the services you pay for, per month and by renewal date
deploys cache-cost [--days 7] [--minutes 60] [--json]   # tokens spent re-reading long sessions after the prompt cache went cold
deploys card [<project>] [set <field> <value>|todo "text"|drop <n>|remove] [--json]   # a profile per project: purpose, domain, revenue, contact, level (critical|normal|playground), goal date and what is left; critical first
deploys promise [add <project> <YYYY-MM-DD> "text"|kept <id>] [--json]   # what you promised per project and by when, soonest first, with the days left
deploys park [<project> <commit> ["reason"]|remove <project> <commit>|check [<project>]] [--json]   # mark a waiting commit "not yet"; check exits 1 when the next deploy would take one along; `deploy`, `deploy-changed`, `plan`, `changed --why` and the Claude Code plugin's question name it then (reads GitHub only, blocks nothing)
deploys effort [--days 7] [focus <project>|focus --clear] [--json]   # estimated work blocks and hours per project (session and deploy times), and the share of your focus project
deploys emergency <project> [--json]   # a printable page for a stand-in: what runs where, how to roll back, whom to call (reads only)
deploys whose <url> [--json]   # which project is behind an address: live commit, repo, next commands; exit 1 when none
deploys copies <folder> <folder>... [--json]   # files copied between projects that drifted apart, newest version first (reads only)
deploys retire [<project>] [check <step>|uncheck <step>] [--json]   # a checklist for shutting a project down: domain, database, crons, keys, hosting, repo (changes nothing)
deploys stale-flags [<folder>] [--days 30] [--json]   # feature flags in a repo unchanged for that long: candidates to remove (reads only)
deploys brief <project> [--offline] [--json]   # back after weeks: card, notes, promises, parked commits, last deploys, commits and open PRs of one project
deploys on-this-day [MM-DD] [--json]   # what went live on today's date in earlier years, from the journal
deploys depmap <folder> <folder>... [--json]   # which of your projects calls which, from the addresses in their code and env files (prints no values)
deploys recall <word>... [--days 90] [--top 5] [--json]   # search your Claude Code sessions for how something was solved: a message with all the words, newest and most hits first, masked
deploys decisions [<word>] [--project <p>] [--days 30] [--top 30] [--json]   # the lines of your sessions that name a decision and its reason, per project
deploys command-failures [--days 14] [--sessions 2] [--new] [--json]   # Bash commands that failed in several sessions, with the last error line; --new shows each one only once
deploys transcript-secrets [--days 14] [--json]   # keys that were printed into a session: kind, count and session, never the value; exit 1 when found
deploys env-reach [--days 14] [--json]   # live keys (Stripe live, host, GitHub, AWS, a database on another host) in the .env files of the folders your sessions worked in: folder, file and kind, never the value; exit 1 when found
deploys session-actions [--days 7] [--kind push] [--session <id>] [--top 50] [--json]   # what sessions deleted, pushed, merged, deployed, published or reset, and whether it ran, failed or was denied
deploys session-proof [<session>] [--hours 24] [--json]   # per session: the task, files edited, commits, pull requests, checks run, and claims without proof (exit 1)
deploys revive [<session>] [--days 7] [--json]   # sessions that stopped in the middle (limit, unanswered, cut off); with a session: a handover note for a new one
deploys session-budget [set <tokens|2m|off>] [--hours 24] [--json] [--nudge --yes]   # a token mark per session, a hint only: who is over it; --nudge asks the running ones whether it is still worth it
deploys task-estimate "<task>" [--days 30] [--json]   # guess minutes and tokens of a task from the 5 most similar sessions before
deploys prompt-stats [--days 30] [--top 5] [--save] [--json]   # your task prompts: how often each way of writing them ended in a commit; --save keeps them
deploys sleep-session <id> --until 09:00 | --for 2h | --wake <id> [--json]   # put a waiting session aside: it is left out of `deploys questions` until then
deploys answers [suggest] [add "<words>" "<answer>" | remove "<words>"] [--days 30] [--min 2] [--json]   # questions your sessions ask again and what you answered; `suggest` proposes an answer for each open one it knows one for
deploys line-cost [--days 14] [--top 10] [--json]   # tokens per merged line of each session, and the dearest ones with nothing merged (gh)
deploys claude-md [<folder>] [--days 14] [--json]   # what your CLAUDE.md rules cost in tokens, lines written twice, possible contradictions, sections never used
deploys ports [--json]   # which dev server of which session listens on which port; conflicts with .claude/launch.json and a free port
deploys rate-check [--min-percent 10] [--json]   # how many GitHub calls are left per budget and which jobs can wait when one runs low (exit 1: low, 2: GitHub not answering); pauses nothing
deploys webhook-check <domain> [--path /p]... [--save] [--json]   # does each webhook path refuse an unsigned POST (400, 401 or 403)? A 2xx is an alarm (exit 1); the paths can be saved per domain (webhook-check.json)
deploys route-check <domain> [--save] [--path /p]... [--json]   # status codes of the main routes before (--save) and after a deploy, only what changed (exit 1); GET only, kept in route-check.json
deploys sibling-hold <backend> <web> [--json]   # whether the web stays out of the queue because the backend newest build failed or is still running (exit 1: hold, 2: unknown); starts and stops nothing
deploys undo-window <project> [--seconds 60] [--json]   # whether the deploy just started can still be taken back, cancel while building or rollback within the window; prints the command, runs nothing (exit 1: closed, 2: unknown)
deploys launch-check <domain> [--json]   # the traffic light before a new site goes live: imprint, privacy, favicon, a real 404, analytics, robots.txt, sitemap (exit 1: red)
deploys dns-watch [<domain>...] [--save] [--json]   # DNS records (A, AAAA, CNAME, MX, TXT, NS) of every custom domain (of a name with a CNAME only the CNAME) against the saved copy, before and after; --save accepts a change (exit 1: changed)
deploys release-name [<seed>] [--days 7] [--json]   # a short stable name (like "Calm Heron") for a deploy or any SHA, from the journal; the same seed always gives the same name
deploys move-cost --minutes N --gb N --current-min R --current-gb R --target-min R --target-gb R [--current-flat R] [--target-flat R] [--json]   # the same month priced at another host from your own rates, difference and percent (exit 1: target costs more); --current-flat/--target-flat add a flat fee per month to that side; no network
deploys render-usage [<service>...] [--days 30] [--json]   # per Render service: plan, deploy minutes of the period (an estimate from the deploys; priced with `deploys price set render`) and bandwidth from Render's metrics, "not known" where Render does not give it (reads only; exit 2: not all read)
deploys ignore-step <project> [--command <cmd>|--remove] [--yes] [--json]   # a Vercel project's Ignored Build Step: what it is and what it would be (without --command: skip when nothing in the project's folder changed); written only with --yes, starts no build; an `ignoreCommand` in vercel.json wins over it
deploys branch-cost [--days 30] [--project <p>] [--top 20] [--json]   # Vercel build minutes per branch, production and previews apart, priced with `deploys price set vercel`: an estimate from the deployment list, the bill does not split it (reads only; exit 2: not all read)
deploys api-shape [<url>] [--save] [--json]   # does each saved JSON endpoint still answer with the same fields and types? --save remembers the shape (names and types, no values); a missing field or changed type is exit 1
deploys rollback-drill [<project>...] [--json]   # a dry run of the rollback of every project: is there a deploy to go back to? Rolls nothing back (exit 1: a project has nothing); run it monthly
deploys uptime-badge <project> [--days 7] [--json]   # the share of the last days with no failed deploy open, as 99.98 %, from the journal (deploys, not a site probe); a name with no deploy or failed deploy there is "no data" (exit 1); sends nothing
deploys release-page <project> [--days 30] [--title "..."] [--out <file>] [--json]   # a static "what is new" HTML page for one project from the pull requests its deploys took live (titles only, escaped); written to a file here, never uploaded
deploys build-in-public [<project>] [--days 7] [--json]   # a draft post about what went live this week, from the journal; printed only, nothing is posted
deploys user-view [--range <from>..<to>] [--json]   # waiting commits in at most three sentences of what the user notices; chore, docs, ci, tests and bumps are left out (subjects on stdin without --range)
deploys task-export "<line>" [--to text|reminders|things|linear] [--link <https url>] [--json]   # a problem line as a task: a Markdown checkbox, an osascript command, a things:/// URL or a Linear new-issue URL; printed only, nothing is created
deploys beta-invite <project> --link <https url> [--to Ann,Ben] [--ask "..."] [--json]   # draft messages that give testers a preview link and ask for feedback; printed only, nothing is sent
deploys idea-dice <file>... [--seed N] [--any] [--json]   # one small open idea from your idea files for a quiet day, with a "done when" (the day of the year rolls it unless --seed is given)
deploys backlog-check <file> [--root <dir>] [--json]   # an idea list against the commands that exist: what looks done (a guess) and the rest sorted by priority and effort; the file is never edited
deploys mute-error add|check|list|clear <project> "<error>" [--sha <commit>] [--json]   # mute one known error for a project until its next commit (check exits 0 when muted, 1 when not)
deploys start-day [--json]                            # the first look of the day: sign-ins, failed builds, fix pull requests, account with room (reads only)
deploys fix-job <platform> <project> [--json]         # a failed build as one job for Claude: log link, error text, project and account (starts nothing)
deploys opus-saver [--yes] [--json] | on|off|status   # on by default: while the week's usage is over the elapsed share + 10 points (or 70 %), ask idle Opus sessions to use Sonnet, and back afterwards
deploys idle-archive [--yes] [--minutes 60] | on|off   # end Claude sessions that only wait and queue them for archiving
deploys idle-archive duplicates [--yes] | on|off      # two sessions in one folder: end the idle one, tell the one that stays
deploys login-items [--json] | off|on <label> [--yes]  # what starts with the Mac, with a switch for your agents
deploys sys-watch [--json] [--top N] [--root <folder>]  # disk, memory, swap, battery, containers, the biggest node_modules; suggests, deletes nothing
deploys journal-ask "When did shop-api last fail?" [--json]   # a question in English or German answered from the journal by rules, no model: project or client, time (today, last week, last 10 days, a date), live, failed or rolled back
deploys way-back <project> [--offline] [--json]   # after a bad deploy: go back or fix forward, with the reasons (migrations, a failed build) and the command; does nothing itself
deploys suggest-checks [<dir>] [--max 8] [--save <platform:project>] [--json]   # paths and texts to check after a deploy, read from the routes in the code; --save keeps the health route for `verify`
deploys off-check [--repo <owner/repo>]... [--exit-zero] [--json]   # before auto-deploy goes off: is the host's own check required on the branch, so that no pull request could be merged any more (exit 1)
deploys unsigned <project> [--json]   # the waiting commits GitHub does not show as verified (exit 1: some, 3: not all read); a gate for a pre-deploy hook
deploys site-regress [<project>...] [--accept] [--max 60] [--json]   # what got worse on the production sites since last time: links that broke, security headers that disappeared (exit 1); --accept takes the present state as the one to compare with
deploys all-clear [--notify] [--json]   # did anything build by itself in the last 7 days? also says when nothing did (and on how many days it looked); --notify: a notice once a week, at once when something did (exit 1)
deploys bundles [--wait 30m] [--late 16] [--json]   # everything that waits, sorted by rules into now, a preview first, still collecting (the newest change is younger than --wait) and rather in the morning, with the reason; starts nothing
deploys preview-label [--label preview] [--yes [--max 5] [--comment]] [--json]   # your open pull requests with the label `preview`: builds a preview of each newest commit once, only with --yes; --comment writes the address into the pull request; a fork's code is never built
deploys openapi-check <url|file> [--save] [--against <url|file>] [--used-in <dir>] [--json]   # what the backend's OpenAPI document (JSON) no longer offers since the saved one: endpoints, answer fields, new required input (exit 1), and which files of a frontend still use it
deploys own-hook [<service> [--off]] [--json]   # this Render service's deploy hook is yours (a shortcut, a cron job): deploys triggers leaves its builds out; pushes that build are still shown
deploys rhythm [--days 30] [--at 18] [--project <p>] [--json]   # what deploying daily, every 2 days, Mon and Thu or weekly would have cost with the pushes of the last days, and how long a change would have waited (an estimate, as `simulate`)
deploys currency set EUR | [--json] | <usd> | costs [days] | off   # dollar amounts in your currency at the ECB's daily rate, the day of the rate shown; `costs` lists build charges per project in both
deploys build-steps <vercel project> [--id <deployment>] | --file <log>|- [--json]   # how long clone, install, build and upload of a build took, from its log, the longest marked
deploys invoice-check <file.csv> [--month 2026-11] [--tolerance 5] [--exit-zero] [--json]   # Vercel's invoice or usage as CSV against the measured charges, per project; exit 1 when they differ
deploys notify-rule set <project> all|failures|none [--until <date>] | remove <project> | [list] [--json]   # which notices one project sends (chat, e-mail and `notify check`): all, only what went wrong, or none until that day; `shop-*` for several
deploys vacation start --until <date> [--owner <name> --deputy <name>] | [status] [--json] | end   # while you are away: observer mode on, no reminders, and who stands in; the end never turns observer mode off by itself
deploys notify "<text>" | check [--hours N] [--dry-run] | status   # a notice on this Mac and a push webhook; check tells about a red build, a signed-out Claude account, a waiting session
deploys stuck-checks [--json] [--min N] [--pid N] [--yes]  # vitest, tsc, playwright ... of your Claude sessions that run too long; ends them only with --yes
deploys mcp                                          # the MCP server over stdio, for an MCP client's entry: claude mcp add deploys -- deploys mcp
deploys mcp-shared on|off|status                     # one MCP server for all Claude Code sessions instead of a node process each
deploys git-tune [--yes]                             # faster git status in repos over 200 MB (also done by the weekly upkeep)
deploys cpuhog [--json]                              # processes that keep a core busy for 15 min or more (also in perf status)
deploys pg-idle [--yes] | on|off                      # stop local Postgres servers nobody used for 60 min (data stays)
deploys memhog [--mb <MB>] [--json]                 # processes over memAlertMB (6144); the perf agent notifies once a day
deploys clean schedule on|off|status [--min-free 60]   # daily at 04:30, build output and Docker's old build cache, when less than <GB> are free
deploys clean schedule worktrees on|off             # merged, unchanged worktrees too: daily and every few hours (perf agent)
deploys disk [--refresh] [--json]   # where the disk space goes: worktree build folders, Docker, package caches, Xcode, ~/Library/Caches, Trash, Claude folders (measured in parallel with a time limit, cached 6 hours)
deploys disk free [--yes] [--dry-run] [--top <n>] [--json]   # --dry-run never deletes (also with --yes), --top shows the n biggest steps of the preview; a report without --yes; with it: clean --docker --worktrees, package caches, old DerivedData and temp files, unavailable simulators and Xcode's test devices, finished worktrees, dependencies of idle projects, old worktrees and scratch folders, old Claude transcripts (packed, kept 7 days; docs/PERF.md)
deploys disk dupes [--min-mb 500] [--refresh] [--json]   # big files under the home folder that are there more than once (same size, then same SHA-256), with the GB in extra copies; deletes nothing (APFS clones share blocks, so the real gain can be smaller)
deploys disk dupes --clone [--yes]   # every extra copy becomes an APFS clone of the first one (compared byte by byte); every path stays, without --yes only the plan
deploys disk putback [<name>] [--json]   # what Deploy Center moved to the Trash and is still there; with a name or path it goes back
deploys disk idle [--days 14] [--refresh] [--json]   # project folders under the clean roots unchanged for --days days, each rated red "keep" (marker file, git changes/stash/unpushed commits, named by an active folder, unique trained weights), green "safe" (intermediate checkpoints next to a final file, weights identical elsewhere or in the Hugging Face cache (never a hard link to a file elsewhere; APFS clones cannot be told apart, so they can make the freed GB too high), caches, venvs, node_modules, build output, data of a benchmark with a written result) or yellow "your call" (media in out/, measurement data, the rest), with reasons and a plan (what goes, what stays, GB); cached 6 hours, refreshed daily by the perf agent; while it searches it says on stderr what it is doing; deletes nothing
deploys disk idle apply <folder> [--yes] [--include-yellow] [--json]   # rate the folder again and move exactly its plan to the Trash (never rm): red refused, yellow only with --include-yellow, refused when the plan changed since the list; without --yes only the plan
deploys disk backups [--json] | trash <name>... [--yes]   # the copies made before something was removed (.env files, databases), with size and age; `trash` moves the named ones to the Trash
deploys disk large trash <path>... [--yes]   # files the list shows go to the Trash (not while open); `disk putback` brings them back
deploys disk apps trash <app>... [--yes]     # the same for an app of the list (not while it runs); --with-data: its settings and data too
deploys disk large [--min-mb 200] [--limit 100] [--older-than <days>] [--refresh] [--json]   # the biggest single files under the home folder: size, kind (video, image, archive, disk image, model, app data, other), last opened and modified, folder (Downloads, Movies, Documents, Desktop, other); without the Trash, .git, node_modules, app bundles, media libraries, virtual machine bundles, Apple's containers and Docker/OrbStack disks; deletes nothing (cached a day, refreshed daily by the perf agent at the lowest priority)
deploys disk apps [--refresh] [--json]   # every app in /Applications and ~/Applications: size, last used (Spotlight), unused for 90 days, installed twice (same bundle id), and its cache and old updater downloads outside the bundle; changes nothing, never edits an app bundle (cached a day)
deploys disk cache-keep [add|remove <folder>...]   # ~/Library/Caches folders that `disk clear caches` leaves alone (the app's unticked ones); without add/remove they are listed. `disk clear caches --json` without --yes lists every folder with size and keep
deploys disk clear sim-runtimes [--yes] [--json]   # simulator runtimes that are not the newest of their platform (a list without --yes; not while Xcode runs)
deploys disk clear hf-old [--yes] [--json]   # Hugging Face hub cache: snapshot revisions and blobs no ref in refs/ points to; the current revision of each model stays (a list of models and GB without --yes)
deploys disk clear installers|app-leftovers|mail-downloads|ios-leftovers|xcode-archives|logs [--yes] [--json]   # old installers, data of removed apps (both to the Trash), Mail attachment copies, old device support and iOS updates, Xcode archives older than 90 days (to the Trash), logs older than 14 days (a plan without --yes; docs/PERF.md)
deploys disk clear ios-backups [--json] | --yes --only <folder>   # iPhone and iPad backups with device and date; one at a time to the Trash
deploys disk clear ai-models [--json]   # local AI models (Ollama, LM Studio, torch, Whisper, Hugging Face) with the command of each tool to remove one; shown only
deploys disk clear media-caches [--yes] [--json]   # Render Files and Proxy Media in Final Cut Pro libraries, Previews and Smart Previews next to Lightroom catalogs, of those unchanged for 30 days (DEPLOYS_MEDIA_DAYS); never while the app runs; the app makes them again
deploys disk clear dev-caches [--yes] [--json]   # Gradle caches, Cargo registry, Go module and build caches (go clean -modcache, go clean -cache), Swift package download cache, Xcode documentation cache and SwiftUI preview simulators; a tool is skipped while it builds (a plan without --yes)
deploys disk clear android-avds [--json] | --yes --only <folder>   # Android virtual devices with their app data; one at a time to the Trash, not while an emulator runs
deploys disk clear derived-data [--json] | --yes [--only <folder>]   # Xcode DerivedData listed by project; --yes deletes the folders of projects that are gone, --only one folder; not while Xcode or a build runs
deploys dev start <project> [<folder>] | list | stop      # runs "run" of your own ~/.config/deploys/test-logins-config.json ({"<project>": {"run": "npm run dev", "path": "~/Code/x"}}) in a worktree with a free port (PORT, {port}); stop ends only what it started
deploys worktree-deps <worktree> | --hook [--json]   # a linked worktree gets the main checkout's node_modules as an APFS clone (cp -c -R) when its lockfiles are byte-identical (macOS; docs/CLAUDE-CODE.md has the hook)
deploys disk clear docker-volumes [--yes] [--json]   # docker volume prune -f: volumes no container uses, with their data (a plan without --yes; never automatic)
deploys disk clear tm-snapshots [--yes] [--json]   # local Time Machine snapshots (com.apple.TimeMachine.*) one by one with tmutil deletelocalsnapshots <date>; update snapshots stay; may need an administrator (the command is then shown, never run with sudo); never automatic
deploys disk clear repo-copies [--yes] [--json]   # extra clones of a repository under the clean roots (same origin as another checkout; the newest-touched copy stays), untouched for 14 days, without changes, stash, submodules or worktrees; commits on no remote branch go into a verified git bundle in <config>/disk/backup/ first (notes and reflog-only commits too), .env into the backup folder; `deploys disk restore <name>` clones it back with the bundle (also in the daily run with auto-all)
deploys disk clear app-copies [--yes] [--json]   # folders under the clean roots that hold only .app bundles (old app versions kept as a backup), untouched for 14 days, none running, never /Applications or ~/Applications; moved to the Trash (also in the daily run with auto-all)
deploys disk schedule on|off|status [--min-free 100] [--yes]   # the perf agent runs `disk free --yes` when less than <GB> are free (docs/PERF.md)
deploys disk history reset   # starts the history again (a wrong forecast); the old points stay as history.jsonl.bak
deploys disk history [--json]   # the free space the perf agent records once an hour (90 days kept), GB/day over the last 7 days and the days until full (null while space grows)
deploys repos status [--no-fetch] [--json]   # local checkouts against origin/main: what a sync would do (changes nothing; docs/REPOS.md)
deploys repos sync [--yes] [--json]           # fast-forward clean checkouts, back to main from merged branches; never one with changes
deploys repos unpushed [--json]               # local branches, stashes and detached checkouts on no remote (changes nothing)
deploys repos status --only needs-hand        # one state only; --name <repo> for one checkout
deploys repos last [--json] | repos schedule on|off|status   # the last result; every 30 minutes and at login
deploys agents [--json]                       # the Claude Code subagents (.claude/agents) of every repo: model, tools, same/changed/own
deploys agents diff <repo> <name>             # the repo's file against the template
deploys agents install <repo>|--all <name> [--yes]   # a PR per repo that adds the template; update replaces it, remove deletes it (one repo)
deploys agents health [--json]                # per repo: agents that differ from their template, recorded ones missing
deploys agents sync [--yes]                   # one PR per repo that brings its agents back to the templates (app: Match all)
deploys agents runs [--days 7] [--json]       # subagent runs the plugin recorded: repo, agent, model, tokens, cost at API prices (estimate) (DEPLOYS_AGENT_RUNS=off: the plugin records none)
deploys agents learn <repo>|--all [--days 30] [--yes]   # a PR per repo with .claude/rules/build-lessons.md: error kinds and hot files from its merged autofix and build-fix PRs
deploys agents eval [<name>] [--live] [--json]   # templates: front matter, model, read-only tools; --live runs the cases in lib/agent-evals through claude -p (costs tokens)
deploys agents suggest [<repo>] [--json]      # templates a repo's files call for: schema -> migration-check, locales -> copy-check, routes -> route-check
deploys agents setup [<repo>] [--json]        # per repo: CLAUDE.md, rules, hooks, skills, MCP servers and permissions; marks blanket allows and bypassPermissions. Names and counts only, reads only; from the fetched default branch, so uncommitted files are not in it
deploys streak [--days 90] [--project <name>] [--json]   # deploys in a row without a failure per project: now and longest, and the round number (10, 25, 50, 100 …) it just reached (from the journal; reads only)
deploys dora [--days 30] [--project <p>] [--offline] [--markdown] [--json]   # the four DORA metrics with their band (elite, high, medium, low): deployment frequency (deploys that went live a day), lead time for changes (median from a pull request's merge to the deploy that took it live: the pull requests from the journal, their merge time from gh, kept in dora-cache.json; --offline asks gh nothing and uses only the cached times), change failure rate (live deploys rolled back before the next one), time to restore (median from a failed deploy to the next live one). The Mac app copies them from the command palette (⌘K). Reads only
deploys wrapped [--year 2026] [--compare] [--markdown] [--json]   # --compare: beside the year before (a running year: up to the same day); the year in deploys, from the journal: how many went live, were started from a terminal (outcome not in the journal), failed and were rolled back, the project shipped most, the busiest day, month and weekday, the fastest and slowest build, the build time in all, the longest run without a failure, the first and the last deploy (local dates; the current year without --year). The Mac app copies it from the journal's Markdown menu. Reads only
deploys note <project> "text"           # one line in the journal (result `note`, 200 characters); it shows in `timeline`. A text that looks like a secret is refused. Touches no platform.
deploys when [--days 90] [--by weekday|hour] [--json]   # on which weekday or hour of the day your deploys failed more often (this machine's time, like the deploy window); a slot needs 5 tries to count
deploys list --format tsv               # platform, project, auto or manual, last state: tabs, no header, for scripts without jq
deploys list --fields name,platform,auto   # JSON with only these fields, in this order (implies --json; also on `changed`); a field no project has is null, with a warning
deploys list --platform render --manual   # narrow it: one platform; --auto (a push builds by itself) or --manual
deploys list --repo acme/shop            # only the projects that deploy from that repository
deploys list --state failed --sort age --limit 5   # newest deploy failed (or building, live), newest first (or by name), at most 5
deploys idle [--days 90] [--json]       # projects with no deploy for N days: candidates to pause (read only)
deploys now [--json]                    # five lines: what waits, what fails, speed mode, disk and the next command
deploys prompt [--hours 24] [--json] [--format plain|tmux|zsh|starship]     # one short line for a shell prompt (PS1, Starship, tmux): failed deploys of the last 24 h, a closed window, observer or speed mode that also deploys; nothing when all is well. `--format tmux` or `zsh` colours the parts (red: failed, yellow: window closed or observer), `--format starship` prints the snippet for `~/.config/starship.toml`. No network, so it can run before every prompt
deploys cache [ls] [--json]             # what the CLI keeps to be quicker (copies of what a host or GitHub said, the kept completion script): size and age of each; all of it is made again by the next call that needs it. Reads only
deploys cache clear <name>...|--all [--yes]   # remove those caches; without --yes it only says what would go. A name not in the list is refused; no setting, key or journal is in it
deploys notify-test [--json]            # one test message through the desktop notification, `DEPLOYS_NOTIFY_CMD` (the message on its stdin and in `$DEPLOYS_MESSAGE`) and the push webhook, with the exit code and the time of your command (20 seconds at most) and `ok` or the HTTP code of the webhook (never its URL); `--json` has a `webhook` object; exit 1 when one fails or does not answer. Starts nothing, changes no file
deploys changed --why                   # per project why it waits (observer, closed window, rule, running or failed build, speed mode) and the command that moves it on; `--json` adds `why` {code, text, fix}
deploys prs-usage [--days 7] [--json]   # Claude runs, tokens and cost of the conflict fixes of `prs`, per repo
deploys speed deploy-now [--yes]        # ship what is merged and not live without waiting for a speed round (without --yes only the list)
deploys sessions --summary              # today's cloud sessions: started, with a pull request, merged, live
deploys changed [--min-age 1d] [--since 6h] [--sort age|commits|name]   # what is merged on GitHub and not live: commits, PRs, open PRs, age and risk per project ("docs only" when every waiting file is a docs file; in --json: risk.docsOnly); --since keeps what got a commit in that time, --min-age keeps what has waited that long, --sort age puts the longest wait first
deploys plain [--lang en|de] [--json]   # how things stand in short sentences without technical words, and the one thing to do next (for whoever does not know what a build is)
deploys readiness [<project>...] [--min-score <n>] [--json]   # how well each project is protected, 0 to 100: a health path, a way back, a deploy window, a budget, an approval (20 points each), with the next step; read from this Mac only. exit 1 below --min-score
deploys saved [--coffee <usd>] [--domain <usd>] [--watts <n>] [--grid <g per kWh>] | --by-repo   # the savings of the ledger as coffees or domain years, a rough CO2 figure with its method, or which repos (never people) skipped the most builds
deploys trial start [--days 7] [--yes] | [status] | end [--yes] | keep   # try a week without auto-deploy: off everywhere it is on, then the balance, and `end --yes` turns on exactly those projects again
deploys config-read [<dir>] [--save] [--json]   # what vercel.json, render.yaml, netlify.toml and the workflows of a repo already say about deploys: branch, ignored build step, health path, auto-deploy; --save keeps Render's health paths for `deploys verify`
deploys capabilities [--json]                        # for scripts and agents: the version, every command with its flags (read from the help lines) and the platforms with what they can do
deploys star [<project>...] [--off] [--clear] [--json]   # favourites: starred projects come first in changed, plan and deploy-changed (in the order they had otherwise, `"starred": true` in --json); `--starred` on those three looks at only them. The Mac app pins starred projects to the top and stars what you pin there. Kept in stars.json; starts nothing
deploys practice [<name>] [--dir <folder>] [--yes] [--json]   # a small example project (private repository and Vercel project) to try deploy, rollback and autofix safely; without --yes only what it would create; starts no build and no deploy
deploys deploy-changed                  # the daily deploy: shows the list; add --yes to start it
deploys deploy-changed --when-green --yes  # only commits whose CI passed, or that have no checks after DEPLOYS_CI_GRACE (waits for running checks)
deploys deploy-changed --yes --max-concurrent 2   # the next start waits while 2 builds of this run are still queued or building
deploys deploy my-project               # one project to production, on whichever platform it is
deploys deploy my-project --wait --verify   # once live, ask the site (as deploys verify --no-rollback): exit 1 when it fails, nothing is rolled back
deploys redeploy my-project             # build the live commit once more, without a new push; --no-cache (Render, Coolify): without the build cache. Asks first (--yes without a terminal); the gates of deploy apply. Hosts that can only build the newest commit are refused
deploys render deploy my-service --no-cache  # build without the host's cache (Render, Netlify, DigitalOcean, Coolify; other hosts refuse it)
deploys deploy my-group                 # a group from deploy-center.json, in its order (TEAM.md)
deploys deploy-changed --skip-failed      # also leave out a failed build whose commit is not known. Always: a commit that failed to build is not built again by itself (deploy, deploy-changed, autofix, autoship; failed-shas.json), a newer commit (a fix) still goes; --force "why" builds it anyway
deploys deploy-changed --only-green-risk  # only what compares as green (no migration, lockfile or config change); what is left out is named. A selection for this run, not a rule
deploys deploy my-project --ref my-branch   # the newest commit of that GitHub branch, on platforms that deploy a given commit (also with --preview)
deploys deploy-changed --between 03:00-05:00 --yes  # outside these local times --yes starts nothing and ends with exit 0
deploys plan [--when-green] [--status] [--skip-failed] [--only-green-risk] [--since 1d] [--only <p>] [--exclude <p>] [--platform <p>] [--max <n>]  # the same list with an estimate per build and the sum (starts nothing); --since: only what changed in that time; --status: asks the public status pages of these hosts and GitHub and names an incident (incidents in --json), the plan stays as it is
deploys status                          # what is building now, and what failed last
deploys status --watch [--interval 10]  # redraw every 10 s in place (or --interval, or DEPLOYS_WATCH_EVERY); GitHub is asked about every 100 s; Ctrl-C ends it
deploys watch my-project [--timeout 30m] [--interval 6s] [--quiet] [--json]  # follow the newest deploy until live or failed (Vercel: "built, not live" is exit 1 and names promote)
deploys watch my-project --notify --then "open https://example.com"   # a notification at the end; the command runs after it is live (DEPLOYS_PROJECT set)
deploys watch a --and b --and c            # several at once (six at a time); Ctrl-C stops them all
deploys ticket-status set my-project --linear --status Done   # tickets of what went live ([EXTRAS.md](EXTRAS.md#ticket-status-linear-and-jira)); off by default
deploys ticket-status my-project [--yes]     # without --yes a dry run: which tickets would change
deploys otel [--days 1] [--project <p>] [--send [--again] [--yes]]   # finished deploys as OpenTelemetry spans, printed; --send --yes sends them to your own collector ([EXTRAS.md](EXTRAS.md#otel-deploys-as-opentelemetry-spans))
deploys sentry set my-project --org my-org --project web   # report its finished deploys to Sentry ([EXTRAS.md](EXTRAS.md#sentry-finished-deploys)); off by default
deploys sentry report my-project [--yes]         # report what is live now; without --yes only what would be sent
deploys vitals my-project --save             # before a deploy: keep the Lighthouse figures ([EXTRAS.md](EXTRAS.md#vitals-before-and-after-a-deploy))
deploys vitals my-project [--json]           # after it: what got worse; exit 1 when something did
deploys logs my-project                 # the end of the newest build log, keys and tokens always masked
deploys logs my-project 200 --id <deploy>   # the log of that deploy instead of the newest, 200 lines
deploys logs my-app --component web       # only that component's build log (DigitalOcean)
deploys logs my-project 500 --grep error    # only the lines with that text (case does not count; searched after masking); exit 1: none
deploys logs my-project --errors         # only the part around the first error line (of the last 300 lines); the end of the log when there is none
deploys logs my-project --json          # the same lines (masked, with --grep, --errors, --id, --runtime as above) as one object: project, platform, deploy, runtime, lines
deploys open my-project [--dashboard] [--print]   # the site, or its page at the platform; --print only writes the address
deploys open my-project --repo          # the repository it deploys from (GitHub or GitLab)
deploys ignore my-project               # leave it out of changed / deploy-changed
deploys ignore my-project "moving away" --for 7d   # with a reason and an end (or --until 2026-12-24: counted again from 00:00 that day); --list shows both
deploys snooze my-project 2d            # leave it out of changed / deploy-changed for 30m, 6h, 2d (at most 30 days); back by itself (--undo, --list, --json)
deploys snooze my-project --until 2026-12-14T07:30   # the same until a fixed local time (a day alone: 00:00)
deploys changed --watch [--every 5m]     # looks again and again and notifies when a project gets new commits that are not live; starts nothing
deploys diff my-project --files          # only the names of the changed files (GitHub); --stat with added and removed lines, --only risky config, CI and migrations
deploys gh-token [--warn 14] [--json]    # when the GitHub token in use ends, and which of its rights Deploy Center does not need; exit 1 when it ends soon
deploys timers [--json]                  # Linux: the scheduled jobs that run as systemd timers, and when each runs next. `DEPLOYS_SYSTEMD=1 deploys schedule daily 09:00` installs one instead of printing a cron line
deploys list                            # every project on every provider that is on
```
`login-items` lists the launch agents and daemons, the agents inside apps and the app login items, with memory and CPU while they run. `off` runs `launchctl disable` and `bootout` for your user and remembers the entry in `login-items.json`; `on` undoes it. System daemons and app login items are switched in System Settings → General → Login Items & Extensions. Apple's own jobs are left out, and `sudo` is never used.

`sys-watch` reads how full this computer is: the disk of your home folder, memory and swap, the battery, the running containers (OrbStack or Docker, `docker stats`) and the biggest `node_modules` and build cache folders (`.next`, `.turbo`, `.nuxt`, `.svelte-kit`, `.parcel-cache`, `.vite`, `.angular`, `.cache`, `DerivedData`) under `~/Documents/Claude` or each `--root`. The status is `ok`, `warn` or `crit`. It prints suggestions for a cleanup, such as the `rm -rf` line for a folder that can be made again, and never deletes, stops or changes anything itself. The limits are in `~/.config/deploys/sys-watch.json`: `diskWarnPct` (85), `diskCritPct` (95), `diskMinFreeGB` (20), `swapWarnMB` (3072), `batteryWarnPct` (20), `folderMinMB` (200), `top` (10), `roots`. It works on a Mac and, with fewer sources, on Linux. `--json` has the same facts for a script; `--no-folders` and `--no-containers` skip the slow parts.

`stuck-checks` lists runs of `vitest`, `jest`, `tsc`, `eslint` and `playwright` (more names under `"names"`) that have run longer than the limit and were started under one of your Claude Code or Claude desktop sessions. Processes of other users, and anything that does not hang below a Claude session (your terminal, an editor, a service), are never listed or touched. The limit is 30 minutes, set with `--min N` or in `~/.config/deploys/stuck-checks.json`: `{"limitMin": 30, "perName": {"playwright": 60}, "names": ["bazel"]}`. Without `--yes` it only lists, with the tool, the process id, the times and the memory (never the command line: it can hold a token). `--yes` ends the listed runs and what they started (TERM, and KILL after 5 seconds for what stayed); `--pid N` ends one. A run that stays on purpose (`--watch`, `-w` of tsc and vitest, `--ui`, playwright `show-report` or `test-server`) is marked `(watch)`: `--yes` leaves it, only `--yes --pid N` ends it. `deploys perf reap` does the same on a schedule, see [PERF.md](PERF.md).

`notify` sends a notice and nothing else: it starts no build, deploy or rollback. `deploys notify "text"` goes to the macOS notification (`osascript`; `DEPLOYS_NOTIFY=0` turns it off), to `DEPLOYS_NOTIFY_CMD` (the text on its stdin) and to a push webhook. The webhook URL (https only) is `DEPLOYS_NOTIFY_URL` or the first line of `~/.config/deploys/notify-webhook` (`chmod 600`); a second line `plain` posts the bare text as ntfy wants it; otherwise the format follows the host (`DEPLOYS_NOTIFY_FORMAT` sets it by hand: Slack, Discord, ntfy, Teams, Telegram and more, as for `integrations/notify`), and the text is cut to the service's limit and escaped, so `@everyone` or `<!channel>` in a session title pings nobody. The shared code is `integrations/lib/post.sh`, shipped next to `deploys`. The URL is given to `curl` on its standard input, so it is on no command line, and it is never printed, logged or written to the journal: a failure names the HTTP code or curl's exit code only. `notify status` shows which channels are set up; `notify-test` sends a test message through all of them, the webhook included (`ok` or the HTTP code, never the URL; exit 1 when it fails). `notify check` reads what is already there and tells about each finding once: a project whose newest build in the journal is red (within `--hours`, default 6), a named Claude account that is signed out (`deploys prs claude accounts`; only when the `claude` program is found) and a Claude desktop session that waits for you. What was told is kept in `notify-state.json`, so the next run is quiet; `--dry-run` only prints. Run it on a schedule: [examples/scheduled/](../examples/scheduled/README.md).


`idle-archive` leaves a session alone while a shell runs under it. Not counted: Claude Code's git watcher shells, and a shell that has run as long as the idle minutes and used under a second of CPU. The idle time is the last real work in the transcript: a message from another program (a nudge, a notice) answered without an edit, commit, push, pull request or new session does not reset it.

`idle-archive duplicates` looks for two or more live sessions with the same folder (worktrees of their own do not count). The busy, asking or last used one stays. Another one goes only when it is idle for `bundleIdleMin` minutes (10), not busy, asking or pinned, runs no background command, has no pull request that needs work, is not of one family with a session there (side sessions), and the one that stays can be told (`deploys control`). `duplicates on` sets `bundleDuplicates` in `desktop-sessions.json`; the perf agent then does it every 5 minutes.

`freeze` writes only the `deny` list of `window.json` (its `tz` and other keys stay) and starts nothing. In observer mode `freeze add` and `import` are allowed, since they only close times; `freeze clear` and `remove`, `unlock` and `limit <project> off` open one again and are refused. A `window.json` that cannot be read is never overwritten.
`--json` is on every command that lists something: `list`, `idle`, `certs`, `creds`, `plan`, `history`, `providers`, `window`, `freeze`, `digest`, `timeline`, `recovery`, `outages`, `quiet-days`, `journal-check`, `failing`, `pairs`, `bursts`, `by-platform`, `after-hours`, `heatmap`, `trend`, `shortcuts`, `handover`, `flaky`, `besttime`, `slo`, `overdue`, `buildtimes`, `slowbuilds`, `when`, `health`, `weeks`, `export --format json`, `streak`, `doctor --fix`, `ignore --list`, `team list`, `scan list` and `autofix list`.

What can be switched on and off answers `{"on": true|false}` with `--json`: `schedule status` of `repos`, `repos clean`, `repos rescue`, `clean`, `disk`, `prs` and `night-queue`, `nightly schedule`, `guard schedule`, `status` of `pg-idle`, `cloud-move` and `idle-archive`, `prs claude auto status`, `env-diff warn status`, `disk auto-all`. Where there is more to say it is next to it: the `minutes`, `minFreeGB`, the `last` run. `autofix engine --json` is `{"engine": "local"|"cloud"}`, `mcp-shared status --json` is `{"registered", "shared", "answers", "processes", "mb"}`, `settings list --json` is `{"files": […]}`.

## Local Mac apps

`deploys local-apps` keeps Mac apps you build yourself up to date with their main branch. It is off without `~/.config/deploys/local-apps.json`:

```json
{"apps": [{"name": "Shop Helper", "repo": "~/Code/shop-helper", "branch": "main",
  "build": "./build.sh", "product": "build/Shop Helper.app", "install": "~/Applications/Shop Helper.app"}]}
```

`name` is the app's name as macOS knows it, `repo` a local checkout, `build` the command that leaves the app at `product` (default `build/<name>.app`), `branch` defaults to `main`. Turn updates on with `deploys local-apps schedule on` (or in Settings in the app; it needs the file). `status` shows each app; `run <app> --yes` updates one now, also in front of you and on a busy Mac.

Every minute it looks (and fetches every 10 minutes): a newer commit than the one installed is built in a temporary worktree while the load guard is green, then put in place with a rename, and the version before stays beside it as `.<app>.app.previous`. A running app is asked to quit once you have not used it for 5 minutes (it is not in front, or you have not typed or moved the mouse) and is opened again. It is never force-quit: one that does not quit is asked again 10 minutes later. If the new version does not stay open, the version before comes back and that commit is left alone. An app that is closed is not opened.

## Database migrations

`deploys migrate <project>` runs a project's own migration against production without writing a credential to disk. The commands come from `~/.config/deploys/migrate.json`, never from the repository:

```json
{"projects": {"shop": {
  "folder": "apps/web",
  "setup": "npm ci",
  "status": "npx prisma migrate status",
  "dryRun": "npx prisma migrate status",
  "dryRunExit": 1,
  "run": "npx prisma migrate deploy",
  "health": "https://shop.example.com/health"
}}}
```

`status`, `dryRun` and `run` are required. `folder` (default: the top), `setup` (runs without the production variables), `health` (default: the project's site), `repo` (`owner/name`), `dryRunExit` (an exit code of the dry run that is no failure) and `env` are optional. `env` is `vercel` for a Vercel project: each command runs under `vercel env run -e production`; with `none` (the default elsewhere) your command loads its own variables.

It checks out the live commit (or `--sha`, which must be on the project's branch) into a temporary folder, runs the status and the dry run, and stops there unless you add `--yes`. The commands get only basic shell variables (`PATH`, `HOME` …), not your shell's tokens. With `--yes` it writes the UTC time as restore point into the journal, runs the migration and asks the health URL. The values of secret-looking variables are cut out of all output.

When what the dry run prints, or a `.sql` file it names, holds `DROP TABLE`, `DROP COLUMN`, `DROP SCHEMA`, `DELETE` or `TRUNCATE`, nothing runs without `--allow-data-loss`. This reads text: make `dryRun` print the SQL or the names of the pending migration files, and keep a backup (`deploys backup-check`).

`deploys deploy` and `deploy-changed` say when the commits to deploy add migration files of a configured project, and name the command. The status command and the dry run also run your repository's code with the production variables.

## Disk: what is gone for good, what can come back

`deploys disk free` and `disk clear <id>` delete nothing without `--yes`.

| What (`id`) | What happens | How to get it back |
| --- | --- | --- |
| Package and build caches: `npm`, `pnpm`, `yarn`, `brew`, `pip`, `bun`, `caches`, `xcode`, `node-cache`, `hf-old`, `media-caches`, `dev-caches` | deleted | downloaded or built again |
| Docker: `docker` (images and build cache), `clean` (Docker leftovers; with `clean` roots set also build folders of old worktrees and merged, unchanged worktrees) | deleted | pulled or built again |
| Docker volumes (`docker-volumes`, only by itself) | deleted with their data | not possible |
| Local Time Machine snapshots (`tm-snapshots`, only by itself) | deleted one by one | made again by Time Machine |
| `simulators`, `sim-runtimes` | deleted | made or downloaded again in Xcode |
| `tmp`, `own-temp`, `scan-mirrors`, `scratch-dirs` | deleted | not possible (scratch folders: only unused ones, never with unpushed git work) |
| `node_modules` and build output of idle projects (`deps`, also Rust `target` and SwiftPM `.build`) | deleted | `npm install`, next build |
| Claude Code transcripts (`transcripts`) | packed, then deleted | 7 days: the archive in `disk/backup/transcripts` |
| Old, idle, merged or finished worktrees | removed; branches stay | changes: `refs/deploy-center/backup/<name>`; ignored files such as `.env`: `disk/backup/<name>` |
| `archive-projects`, `repo-copies` | folder deleted | `deploys disk restore <name>` (remote, kept files, bundle of local commits) |
| `installers`, `app-leftovers`, `xcode-archives`, `ios-backups`, `app-copies`, `disk idle apply` | moved to the Trash | from the Trash |
| `mail-downloads`, `ios-leftovers`, `logs` | deleted | Mail loads attachments again; the rest not |
| `trash` | `~/.Trash` is emptied (only that one, never the Trash of other volumes); what cannot be removed stays | not possible |
| `dedupe`, `compress`, `git-repack`, `git-share`, `wt-deps` | same files, less space | nothing is lost |

`disk/` is the folder in `~/.config/deploys`. Sizes come from `du`: files that APFS shares as clones count once each,
so after `dedupe` a category can look as large as before while `df` shows more free space.

## Safe deploys ([SAFE-DEPLOY.md](SAFE-DEPLOY.md))

```bash
deploys verify my-project [--path /health] [--no-rollback]   # ask the site; roll back on 5xx
deploys verify my-project --rollback-after 10 --watch-timeout 30m   # count down 10 seconds before the rollback (Ctrl-C stops it); wait at most 30 minutes for the newest deploy to finish before checking
deploys verify my-project --match "ok" --not-contains "Application error" --header "Cache-Control: no-store" --cert-days 14 --warmup 30s   # body (must have, must not have), header, certificate, a fresh service; each request asks past a CDN cache (Cache-Control: no-cache)
deploys verify my-project --path /health --json-path .status --json-equals ok --bypass   # the answer is JSON with "ok" at .status; --bypass sends the deployment-protection token (DEPLOYS_BYPASS_TOKEN or keychain entry deploy-center-bypass-<project>) so a protected page is really checked
deploys verify my-project --blank-check   # also say when the home page answers 200 but lost most of its text or HTML (or its title) since the last good run; it only reports, --accept-page keeps the page as it is now
deploys verify my-project --console   # also open the home page in a browser without a window and say which console errors are new since the last good run (needs deploys site-walk setup); it only reports and changes nothing on the site
deploys verify my-project --script ./click-path.cjs   # once the site answers, run a click path of your own (sign in, cart, form; it gets DEPLOYS_URL and DEPLOYS_PROJECT): a failure is a failed check, with the same countdown and rollback (--no-rollback: only say it)
deploys verify my-project --no-rollback --notify pagerduty   # a failed check opens a PagerDuty incident, the next healthy one resolves it; routing key from DEPLOYS_PAGERDUTY_KEY or the keychain item deploy-center-pagerduty (never on the command line); EU accounts set DEPLOYS_PAGERDUTY_URL=https://events.eu.pagerduty.com/v2/enqueue
deploys risk my-project                 # green/yellow/red for what waits: red for migrations and destructive SQL in them (DROP, TRUNCATE, DELETE FROM, a NOT NULL column without a default); yellow for dependencies, a lockfile changed without its manifest, runtime, env files, config, an added CI step that deploys by itself (vercel --prod, a deploy hook URL), an API description that loses lines, a commit that reverts the live one, and a large diff
deploys secrets my-project              # added lines that look like a key or token; exit 1 if any (a gate), 3 when GitHub sent no patch for a file (not scanned)
git diff A..B | deploys secrets --stdin # the same on a diff you pipe in (for GitLab or any repo)
deploys ci owner/repo [<ref>] [--wait 30m]   # the CI verdict of a commit (a project name instead of owner/repo reads its repo)
deploys window                          # is the deploy window (window.json) open now?
deploys zones --zones Europe/Berlin,America/New_York,Asia/Tokyo   # the closed times of the deploy window for the next 7 days (--days) in each zone side by side; the team's zones can live in zones.json {"zones":[...]} (--json)
deploys zones --at 18:00 [--date 2026-12-14]   # one time of this machine in every zone, and whether the deploy window is open then (--json)
deploys window test "fri 16:00"         # would it be open then (the next Friday; also "16:00", "tomorrow 16:00", "next fri 16:00" or "2026-12-24 16:00"), and which rule closes it; exit 1 when closed, --json
deploys window next [--json]              # when the window closes or opens next (window.json, within 8 days); exit 0
deploys freeze                          # the closed times of window.json, numbered, and whether deploys are closed now (--json too)
deploys freeze add fri 15:00            # close Fridays from 15:00 (<days>: fri, fri,sat, mon-fri, weekend, weekdays, daily; <to> is 24:00 unless given; the same times twice are not added again)
deploys freeze add sat,sun 0 --reason "weekend"   # a reason is shown in the refusal
deploys lock api "migration running"    # close one project for starts until it is unlocked (a start then needs --force "why"; the journal says so)
deploys lock api "migration" --for 2h   # the same, and it opens by itself after two hours
deploys limit api 3/h                   # at most 3 production starts of api per hour (10/d per day); over it a start needs --force "why" like a lock; `limit` lists them with the starts counted now, `limit api off` removes it; `limit '*' 20/d` caps all projects together
deploys unlock api                      # open it again; `deploys lock` (or `lock list --json`) shows what is locked
deploys freeze import holidays.ics [--dry-run]   # closed dates from a calendar file (all-day events close their days; repeating events are skipped)
deploys freeze add 2026-12-24 --reason "holiday"   # one date (or a list), the whole day unless <from> [<to>] is given
deploys holidays [<year>] [--country DE|AT|CH|US] [--region <Land>] [--upcoming] [--dates] [--observed] [--json]   # the public holidays of a year, computed here (no network): Germany (--region: a Land, BW … TH), Austria, Switzerland (the days most cantons keep), the United States (federal days on their own date; --observed adds the Friday or Monday of a weekend date). --upcoming: today and later (into next year); --dates: one date a line. The iPhone app uses the same rules
deploys freeze add "$(deploys holidays 2027 --region BY --dates | paste -sd, -)" --reason "holiday"   # close the holidays of a year
deploys schedule skip $(deploys holidays --region BY --upcoming --dates)   # or let the daily deploy skip them
deploys freeze remove --match "fri 15:00"   # the rule with these days or date and start, so no number can be stale
deploys freeze remove 2 | clear         # take away rule 2 (the numbers `freeze` shows), or every rule
deploys deploy my-project --force "hotfix"   # inside a closed window; the reason is journaled
```

## Platforms

Vercel and Render are on by default; Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean App
Platform, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Deno Deploy, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh and deploy hooks are off until `deploys providers enable <p>`
([PROVIDERS.md](PROVIDERS.md), and one page each in [providers/](providers/)).

```bash
deploys providers [--json]              # every platform: on or off, set up or not
deploys providers enable netlify        # on; says the next step when it is not set up yet
deploys <p> list                        # its projects (JSON where it has no table)
deploys <p> autodeploy-off <name>|--all # pushes stop building
deploys <p> autodeploy-on <name>        # back on (--all: only what Deploy Center switched off)
deploys <p> deploy <name> [--preview]   # start one deploy
deploys <p> rollback <name>
deploys <vercel|netlify|cloudflare|firebase|render> previews <project>   # newest preview per pull request (Cloudflare: per branch; Firebase: per preview channel, with its expiry; Render: each preview instance of the service), with its URL (JSON, read only)
deploys preview-links [--pr <n>|<owner/name>#<n>|--branch <b>] [--repo <owner/name>] [--all] [--project <p>]... [--markdown] [--json [--count-unreadable]]   # the preview address of every project in one list: the newest ready preview of each, or with --pr 42 that pull request across every project (--branch the same for a branch; not-ready ones then show with their state; a number is per repo, so with several repos it asks for --repo or owner/name#42); --all every ready preview, not only the newest; --markdown a list to paste into a pull request. The Mac app copies the same list from the command palette (⌘K, "Copy preview links"). Reads only
deploys shot-diff <project|url> [<other url>|--preview] [--no-save] [--json]   # pictures of the live page and a preview (or the last picture) and how much differs; top 1280x1600 pixels, a headless browser already installed, never your profile
deploys conflicts [--repo <owner/name>]... [--json]   # your open pull requests that change the same files (the first 100 files of each are compared, same repo and base branch), with a suggested merge order: smallest first (lines added and deleted), then oldest. A display and a suggestion only: nothing is held back, merged or rebased. The Mac app shows it in Settings → Deploy, "Pull requests in each other's way". Reads only
deploys overlap [--repo <owner/name>]... [--similar 0.5] [--hours 72] [--notify] [--json]   # double work (also two that add a migration with the same number to one folder): your open pull requests, session branches without one (claude/ in the repos of `deploys sessions`) and the Claude Code sessions on this Mac that share a file or have a similar title (Jaccard of the words, --similar); --notify tells each new pair once (Mac, DEPLOYS_NOTIFY_CMD, the push webhook). The Mac app shows it in Settings → Claude, "Double work" ([PRS.md](PRS.md)). Reads only
deploys main-check [run|status|prompt <owner/name>] [--repo <owner/name>]... [--force] [--json]   # after merges: does the newest origin/main of each configured repo still pass its typecheck (`./build.sh --typecheck` unless the config says otherwise)? Configured in main-check-config.json in the config folder: {"repos": {"owner/name": {"dir": "/path/to/clone", "cmd": "…"}}}. Runs in a temporary worktree, once per main commit, and waits while `deploys perf status` is not green (--force overrides). Red: the pull requests merged since the last green main are named as suspects, a notification goes out, and `main-check prompt <owner/name>` gives the brief for a fix session. The worktree is fresh, without installed packages, so `cmd` installs them itself (`npm ci && npm run typecheck`). A command that is not found or cannot start (exit 127, 126) or runs longer than 20 minutes (`DEPLOYS_MAIN_CHECK_SECS`) is "could not be checked" (exit 1), not red. A warning only, never a gate: nothing is held back or reverted. Results in main-check.json; also a card in Settings → Deploy
deploys companion-sync [--json]   # for repos that are built twice: the pull requests of a main repo that have neither a companion pull request (naming the main one as owner/repo#12 or by address, or on a branch of the same name) nor a section with a given heading (by default the name of the companion repo) in their description. Open and merged ones are looked at. The pairs come from companion-sync.json in the config folder: {"pairs": [{"main": "owner/main-repo", "companion": "owner/companion-repo", "section": "Companion"}]}. Reads only (gh); also a card in Settings → Deploy
deploys siteshot <project> [--json]   # where the pictures the Mac app took of a site before and after going live lie, with their times, so an agent can look at them (reads only, nothing is uploaded)
deploys stale-previews [--days 14] [--project <p>]... [--json]   # previews nobody needs any more: their pull request is merged or closed (asked with gh for a project whose repo is on GitHub), or their newest deploy is older than --days and they have no pull request. An old one whose pull request cannot be read (gh not logged in, rate limit, not GitHub) is listed apart as "State unknown" (--json: why "unknown"), not as removable. Deletes nothing: tidy them up on the host. The Mac app checks the same in Settings → Platforms, "Previews to tidy up". Reads only
deploys review-queue [--all] [--no-drafts] [--project <p>]... [--markdown] [--json]   # the open pull requests of your projects' repos that have a ready preview, newest first, each with the address of every preview it has (open pull requests from gh, cached 5 minutes; previews from the hosts that have them); --all also those without a ready preview, --no-drafts leaves drafts out, --markdown a list to paste. The Mac app copies it from the command palette (⌘K, "Copy the review queue"). Reads only
deploys <p> set-key                     # store its key in the keychain (reads stdin)
```

Each platform's own commands, for example:

```bash
deploys vercel map my-project me/my-repo main   # where a project deploys from (--no-check: offline)
deploys vercel team [<id>]              # show or set the Vercel team (checked with Vercel)
deploys vercel team --list              # your teams as JSON, the chosen one marked (the app's team menu)
deploys render workspaces [--json]      # the services grouped by the workspace (owner) that owns them; reads only
deploys render blueprints [--json]      # Render Blueprints and whether auto-sync is on; reads only
deploys render blueprint-off <name|exs-id> [--dry-run]   # auto-sync off for one Blueprint, so a push no longer applies render.yaml; on again in the dashboard
deploys render env-groups [--json]      # environment groups and the services that use them; reads only
deploys render status my-service <deploy id>
deploys render restart my-service [--yes]   # the running service again without a build; `resume` a suspended one, `run-cron <cron job>` one run now; without --yes each only says what it would do
deploys render suspend my-service [--yes]   # the service off the air (Render stops billing it) until `resume`
deploys cloudflare selftest <project> --yes     # one real build: does deploying with push-builds off work?
deploys cloudflare account [<id>]
deploys coolify set-url https://coolify.example.com [--allow-http] [--cacert <file>]
deploys netlify autodeploy-off my-site [--rule-added]
deploys netlify lock|unlock my-site [--yes]   # lock the published deploy (later builds do not go live) or unlock it; without --yes it only says what it would do
deploys hook add <name> <url> [--header 'Authorization: Bearer $TOKEN'] | remove <name> | list   # add and list name each variable a hook's headers send, and to which host; $DEPLOYS_* settings are never sent
# An https hook is sent only to the public address its name had when checked, also through a proxy (it is asked for that address, not the name). A proxy that only takes names: add the hook with --allow-private, which turns the address check off.
```

## Team ([TEAM.md](TEAM.md))

```bash
deploys config [--json] [--refresh]     # the effective config, and where each value came from
deploys config --report [--json]        # which shared files were read and when, and where this Mac differs from the team
deploys config --diff [--json]          # only what this Mac sets differently from the shared files: shared value, value here, which file
deploys team add|remove owner/repo | pin owner/repo [commit|--remove] | list | refresh | journal | ask <project>
deploys team ask <project> [--no-journal] [--json]   # what a deploy still needs in approvals, to send to who can give them; --no-journal only looks, nothing is written to the team journal
deploys team validate deploy-center.json    # unknown keys and wrong types, before you commit the file
deploys team validate owner/repo            # the same check for the file GitHub has on the default branch
deploys team explain [approvals] [--json]   # what a key of the file means and takes (iphone.allowDeploy for a nested one); no key: all of them; offline
deploys team doctor                         # every shared repo: sign-in, file readable, what is wrong in it
deploys team invite [me/my-repo]            # the lines to send a teammate: install, team add, team doctor (installs nothing)
deploys team ack <at|last> "rotated the key, PR 42"   # a follow-up note to a forced deploy (break-glass) in the team journal; <at> from team journal --json
deploys changes <project> [--days 90] [--json]   # one project's change history, newest first: deploys, rollbacks, approvals, --force, refusals, notes, iPhone entries, with the hash of the rules now (the `policy` of each journal line) and the escalation chain
deploys hygiene [--online] [--min-score <n>] [--json]   # one score for what needs tidying: projects (no deploy, no owner, no approval rule, failing), keys due, and with --online unprotected branches and stale previews (pull request merged or closed, or untouched for 30 days); no score when no section could be looked at; exit 1 below --min-score. Reads only
deploys freeze ics > freezes.ics            # the closed times of window.json and the shared freezes and quiet days of deploy-center.json as a calendar (weekly rules repeat); reads only
deploys calendar --month [YYYY-MM] [--project <name>] [--json]   # one month on the terminal: per day F (a shared freeze), x (closed by window.json or a shared window) and D (a planned deploy), then a line per marked day; reads only
deploys team whoami                         # your GitHub login, teams, the role they give, phone and break-glass rights
deploys journal verify [--expect <hash>] | head | export [--since D] [--project p] | report [--month YYYY-MM]   # see JOURNAL.md
deploys audit verify <file> [--json]    # the hash chain of a journal or of an iPhone audit log (the phone writes the journal's format); exit 1 on a broken link
deploys audit import <file>             # keep a log (an iPhone audit log, a journal or team journal of another Mac, or the file of export --logs) in <config>/audit (0700/0600): only when its chain holds and no text looks like a key; a log seen before is not added twice, a longer copy replaces the shorter
deploys audit list [--days 30 | --since <date>] [--until <date>] [--by <login>] [--project <p>] [--action deploy,rollback] [--source mac|iphone|team] [--json|--csv|--ecs]   # who did what, from the journal, the team journal (approvals, --force) and imported logs, oldest first; --csv defuses formulas, --ecs is one JSON line per entry with Elastic Common Schema names for a SIEM. `audit imports` lists the imported logs
deploys audit summary [--month YYYY-MM] [--json]   # the month: entries per action and source, refusals, --force deploys, how many people
deploys audit gaps [--days 30 | --since <date>] [--until <date>] [--project <p>] [--json] [--exit-zero]   # production deploys of projects that need approvals with no approval within 15 min before or 5 min after in the team journal, from the journals and the hosts' last 100 deploys (a --force is listed apart, with its reason); exit 1 on a gap, 3 when a host could not be read for the whole period
deploys audit approvals [--days 90] [--names] [--json|--csv]   # approvals from the team journal: per project how many and the median and longest wait (from the first "Waiting for approval" of a commit to its approval), how many each person gave (numbered unless --names); --csv lists each approval
deploys audit retention [--days 365] [--json] [--prune --yes]   # the imported logs by the age of their newest entry; --prune --yes deletes those older than --days
deploys audit export --from <date> --to <date> [--project <p>]   # the audit list as CSV for an auditor, after three # lines that name the period, the count and how to check the chains
deploys audit export --logs [--out <file>]   # this Mac's journal and team journal in one file, for `audit import` on another Mac; imported approvals and deploys count in gaps, approvals and compliance
deploys change verify [--json]          # the hash chain of the team journal (each line carries prevHash, as the deploy journal); exit 1 on a broken link
deploys change breakglass [--hours 48] [--all] [--json]   # --force deploys without a follow-up note; exit 1 when one is older than --hours (the emergency policy in COMPLIANCE.md)
deploys change ack <id> "what was checked"   # the follow-up note of a --force deploy (the id from breakglass), in the team journal
deploys change sod [--days 90] [--json]  # deploys of a commit of one's own without a second person's approval (segregation of duties; asks GitHub for the authors of everything since the deploy before)
deploys change tickets [--days 90] [--json]   # the approved and forced deploys of the team journal grouped by ticket
deploys deploy <p> --ticket OPS-123     # name the change ticket of a deploy (or DEPLOYS_TICKET): written into the team journal; needed when deploy-center.json says requireTicket
deploys journal-tail [--project shop] [--result failed] [--lines 20] [--no-follow]   # read the journal live like tail -f: one coloured line per entry (time, result, platform/project, detail), filtered; for a second screen. Reads only
deploys journal prune --before YYYY-MM-DD [--dry-run]   # older lines move to journal-archive-YYYY-MM.jsonl beside the journal (nothing is deleted, the chain stays); for a journal the app does not shorten, on Linux
deploys journal backup [--keep 30] [--dir <folder>]   # a copy of the journal (with its monthly archives and the app's comments) in config/backups (0600), checked first like verify: a broken chain is copied all the same, named "-broken" and said (exit 1); no copy when nothing changed; the oldest over --keep go
deploys journal restore <file|name|latest> [--yes] [--allow-broken]   # a copy back in place, with any archive that is missing or cut off: without --yes only what would change (lines, how many would be gone); the chain must hold; --yes backs up the journal now first
deploys compliance [--days 90] [--json] [--exit-zero]   # how the deploy controls stand: approvals needed and expiring, freeze or window, journal chain and copy, who ran each line, --force deploys, production deploys with no approval near them; each with its SOC 2 / ISO 27001 control; exit 1 when one fails. A help for an audit, not a certification
deploys compliance check --profile small|agency|regulated [--file deploy-center.json] [--json] [--exit-zero]   # which points of a profile (docs/POLICY.md) each project of a team file misses, as the iPhone app shows it; offline, exit 1 when one is missing
deploys compliance evidence --dir <new folder> [--days 90] [--sample 10] [--seed <n>] [--tar]   # a folder for an auditor: journal CSV, chain check, team journal (masked) and its chain, the rules that applied, the check as JSON, a reproducible sample of production deploys with their approvals, --force deploys with their follow-up notes, deploys by ticket, freeze breaches, the key access review, the audit log with imported iPhone logs, README.txt with SHA-256 of each file; --tar: also as one .tar.gz
deploys project-hygiene [--days 90] [--failing-days 7] [--min-score <n>] [--json]   # the projects of the last year to tidy up: no deploy for --days (a clean-up candidate), no owner in owners.json, in the team config with no approval rule, the newest deploy failed more than --failing-days ago; a score (share of tidy projects). From the journal, owners.json and the cached team config, no network. --min-score: exit 1 below it. Reads only
deploys readonly [on|off]               # observer mode: every command that changes something is refused (readonly --json: {readonly, from})
```

## More

```bash
deploys explain my-project              # why a project is (not) counted as changed
deploys diff my-project                 # commits and files between what is live and the branch, and the GitHub compare link
deploys compare shop-staging shop-prod   # two projects side by side: branch, live commit, state, age; differing rows marked (read only, --json)
deploys waiting [--out waiting.md] [--json]   # everything merged but not live as one Markdown report to paste: commits, risk and pull requests per project; --json: the rows of `changed --json`, riskiest first
deploys cab [--markdown] [--json]       # what waits to go live, sorted as a Change Advisory Board reads it (ITIL): emergency (a title says hotfix, emergency, urgent, incident, SEV-1/2, P0), normal (risk not known, migrations, config, environment files, runtime, workflows, API descriptions, a revert, a large diff or more than 50 files), standard (the rest: low risk or dependencies only); each with the approvals the team config asks for. --markdown: to paste (titles of others defused). The iPhone app uses the same rules. Reads only
deploys control list|send|abort|clean   # Claude Code sessions on this Mac (plugin option session_control): stuck ones, a message at their next step, end a hung test (--yes)
deploys hook-stats [--days 7] [--hook <name>] [--json] | --setup   # how often your Claude Code hooks (perf-gate, stale-guard, your own) blocked, waited or asked, from the lines integrations/hooks/hook-log.sh writes to hook-events.jsonl: per hook and decision, per day, the most frequent reasons; --setup prints the settings entries ([CLAUDE-CODE.md](CLAUDE-CODE.md)). Reads only
deploys approvals [--min 2] [--notify] [--json]   # the Claude Code sessions on this Mac that wait for your approval or answer now (plugin heartbeats and hook-log.sh marks); --notify pushes each wait of --min minutes once through the channels of `deploys notify` (Mac, DEPLOYS_NOTIFY_CMD, the push webhook to the phone). Approves nothing
deploys control list --json            # per session also waitingS: how long one that ended its turn waits for you (the list says "waits for you 12 min")
deploys control list                   # a session that waits for your answer to a permission question is marked ? (asking in --json); Deploy Center never answers it
deploys control watch [--every 5]      # the session list again every few seconds until Ctrl-C (--count N for scripts, --json: one array per round; --stuck, --waiting and --folder as in list)
deploys control alert                  # one desktop notification per stuck session, with its folder; the same hang only once (watch --notify runs it each round; none in DEPLOYS_CONTROL_QUIET hours, e.g. 22-7)
deploys control list                   # also CPU and memory per session (cpu, mb in --json): its Claude Code process and what runs under it, as in deploys local-sessions
deploys control clean --days 1         # records of sessions that ended over a day ago; deploys nightly run does this too; each leaves a line for history
deploys control alert --waiting-min 30 # also once per finished turn that waits for you over 30 min ("shop: done, waits for you for 31 min"); off unless set
deploys control loops [--n 3] [--min 10] [--json]   # sessions that turn in circles, with or without the plugin: the same error text (numbers aside) or the same tool call 3 times within 10 minutes (DEPLOYS_CONTROL_LOOP_N, DEPLOYS_CONTROL_LOOP_MIN); `list` marks them with ↻ (`--loops`: only those, exit 1), `alert` tells each once. Only shown ([CLAUDE-WATCH.md](CLAUDE-WATCH.md))
deploys control alert --asking-min 10  # also once per permission question open over 10 min (the default): "shop: a permission question is open for 12 min (answer it in the session)"; Deploy Center never answers it
deploys control history --days 7 [--summary] [--csv]   # only what ended in the last 7 days; --csv: a table for a spreadsheet; --summary ends with a total
deploys control history [--last N] [--folder shop]   # the sessions that ended and were cleaned: folder, start, how long, tool calls and prompts (read only)
deploys control history --summary --last 200   # per folder: sessions, time, tool calls and failed ones, the most time first
deploys control nudge [--yes]          # act on sessions that hang on their own: "stop repeating" to one that makes the same call 4 times, a Bash call over its limit ended; still no step 30 min later: journal (stalled) and a notification. Never one that waits for your answer or whose turn ended: that one reads a message only once you type there. Without --yes it only shows
deploys control watch --nudge          # the same each round; nudge --on-stop on: the plugin hook lets a turn that ends right after announcing its next step go on once
deploys control show <session>         # everything about one session: folder, state, steps, Bash calls with pid and age, its limit, unread messages, the last handover (read only)
deploys control log <session> [--last N]   # what Deploy Center handed that session, when and at which step (read only)
deploys control unsend <session>       # withdraw the messages that session has not read yet (list shows how long one waits: pendingS)
deploys control list --stuck [--folder shop]   # only stuck sessions (exit 1 while one hangs, for scripts), or only those of one folder
deploys control list --failed [--folder shop]   # only live sessions with at least one failed tool call
deploys control list --waiting         # only sessions that wait for you: their turn ended, or a permission question is open (exit 1 while one does)
deploys control limit xcodebuild 60     # a Bash call whose command contains the word counts as stuck after 60 min; no arguments: the rules (built in: xcodebuild 45, docker build 30 ...; when several words match, the largest limit counts); <word> --unset
deploys control count [--json]         # only the numbers: "2 live · 1 stuck · 1 waiting" for a status bar or tmux; --json: live, working, waiting, asking, stuck, pending
deploys notes my-project                # the same as release notes (Markdown)
deploys notes my-project --format slack   # slack, markdown or html, grouped by kind (features, fixes, security, docs)
deploys notes my-project --since v1.4.0  # everything since that commit or tag instead of what is live (for a release)
deploys history my-project [n]          # the last n deploys
deploys history my-project 30 --failed  # only the failed ones among the last 30
deploys logs my-project [lines] [--follow]  # the end of the newest build log; --follow reads it again (DEPLOYS_FOLLOW_EVERY) until the build ends
deploys rollback my-project [<id>]      # production back to the deploy before, on whichever platform it is on (asks [y/N] first; a script passes --yes; run --dry-run first)
                                        # a rollback notes the commit it took off (rolled-back.json): deploy-changed, the schedules, autoship and "Deploy all" leave exactly that commit out until there is a newer one; `deploys deploy my-project` still starts it
deploys rollback my-project --dry-run   # which deploy that would be (id, commit, age, whether it was live) and what is live now; rolls nothing back, allowed in observer mode (--json)
deploys pin my-project --live ["before the refactor"]   # remember the commit of the newest production deploy that worked as known good (or `pin my-project <sha>`); `rollback --dry-run` and the app's rollback question name it; `pin` lists them, `pin my-project --remove` forgets one (pins.json)
deploys pin restore my-project [--yes]   # back to the pin: a rollback to its deploy when the journal knows the deploy id and the platform can roll back to it, else a new build of that commit (deploy --sha); without --yes it only says what it would do
deploys why my-project [--offline] [--json]   # why it is not live, one check a line: observer mode, ignore, snooze, lock and limit, the deploy window, a failed newest deploy, a planned deploy-at, a claim, and (without --offline) whether there is anything new at all and a hold rule; each reason with the command that clears it. A project whose live commit is the branch head (or whose waiting commits change nothing under its folder) reads "is up to date: nothing new to deploy", and that is not counted as holding it back. Reads only, exit 0; the app's details show the same
deploys eta [my-project ...] [--days 90] [--json]   # how long the waiting deploys take (without names: what `changed` lists), from each project's median build time in the journal: one after the other and all at once; a project without a timed build counts with the median of the others. The app's deploy question says the same ("about 4 min")
deploys since [--peek] [--hours N] [--json]   # what happened since you last looked (the first time: the last 24 hours): deploys that went live, terminal starts without an outcome, failures, rollbacks, forced and cancelled starts, notes, and what fails now; offline, from the journal. The mark (since-mark) moves to now unless --peek; --hours looks back that far and leaves it. After a break of 8 hours the app says the same once as a toast
deploys repo-match my-project | --all [--json]   # which of your GitHub repos (and your organisations', from gh) a project without a Git source most likely deploys from, the best three by name with a score; --all takes every project the platforms list without a repo. Links nothing: it names `deploys vercel map`, and the app's "Link repo" sheet shows the same as buttons
deploys cancel my-project [<id>]        # stop a build that is running, on whichever platform
deploys metrics --out /var/lib/node_exporter/deploys.prom   # waiting commits, their age, failures: Prometheus text
deploys github host [<host>|--clear]    # the GitHub Enterprise Server every gh call asks; without an argument, the one in use (GITHOSTS.md)
deploys bitbucket set-token             # a Bitbucket token into the keychain, read from stdin (GITLAB.md; forget-token removes it)
deploys gitlab set-token                # a GitLab token into the keychain, read from stdin (GITLAB.md)
deploys costs [days]                    # Vercel charges per day (Vercel only); names each service and project far above usual (3 times the median of the 14 days before and $1 more; needs 8 days), as does `deploys morning`
deploys simulate [--days 30]            # estimate: auto-deploy a month vs. once a day, see SAVINGS.md
deploys ledger                          # estimate: builds and money saved since auto-deploy was off
deploys ledger --project web            # one project only (simulate and ledger; also --platform vercel)
deploys ledger --card saved.svg         # the totals as a card to share (SVG, 1200×630, no project names)
deploys price set vercel 0.008          # your price of one build minute, where no billing says it (prices.json)
deploys budget set 50 [--strict]        # deploy-changed --yes stops before going over $50 a month (Vercel billing, plus Render's build minutes where you set `deploys price set render`); without one, `budget` in deploy-center.json only warns
deploys team-budget set team_abc123 20 --name "Shop team"   # a monthly limit per Vercel team next to the shared budget; `deploys team-budget` shows each team's spend and forecast, warns near (--warn 80) and over it, exit 1 when over (a warning: it stops nothing)
deploys project-budget set shop 10       # a monthly warning line per project, from the forecast of `deploys forecast`; `deploys project-budget [--warn 80] [--json]` shows each one, exit 1 when one is over (a warning: it stops nothing); `set group:acme 15` is one line for all members of that `deploys group` (a client)
deploys share [--project shop] [--demo]  # what is red and what waits as one masked Markdown block for a chat or a ticket; --demo puts made-up names in place of the projects, --offline reads only the journal
deploys quiet-hours [--days 60]          # the hours of the week nobody deployed in, as `deploys freeze add` lines to copy (only shown, nothing is written)
deploys deploy-diff shop 2 1             # two deploys of one project from the journal (1 = newest, or a commit prefix): time between, commits and files, migrations and lockfiles named; --markdown for a ticket or pull request
deploys double-builds [--days 30]        # the same commit of a repository built on two platforms or by two projects; exit 1 when there is one
deploys rebuilds [--days 30] [--min 2]     # the commits one project built more than once (re-runs cost build minutes), from the journal; reads only
deploys issue-report [--out report.md]  # version, system, tools, platforms and doctor as one Markdown block for a bug report; keys masked, home folder as ~, no project names; sends nothing
deploys asof 7d [--project shop]         # what was live 7 days ago (or 36h, or a date) and what went live since, per project, from the journal
deploys error-kind shop                  # the kind of a build failure by fixed rules (memory, lockfile, missing module, types, env …) with the usual fix; offline, also `--stdin`; exit 1 when nothing matches
deploys spikes [--days 30] [--factor 3]  # days on which one project built far more often than its own normal; exit 1 when there is one
deploys host-compare [--price netlify=0.007]  # each project's build minutes a month (journal) priced on every platform you have a price for; an estimate of the minutes alone
deploys tag-live shop [--yes]            # a Git tag on GitHub for the commit the newest deploy took live (deploy-shop-<UTC time>; --name to choose); without --yes only says what it would do. Refuses when the host does not serve that commit
deploys who shop [--limit 5] [--json]    # who started the last deploys of a project, from where and which commit (the journal of this machine, plus the person the host names for the newest one); "not recorded" when the journal has no name
deploys thanks shop [--yes]              # a heart on each approved pull request the newest deploy took live, for whoever approved it; writes only with --yes
deploys approval-wait [--hours 4] [--remind [--yes]] [--json]   # deploys that wait for an approval longer than that, and for whom; --remind --yes asks again in the team chat (once per commit and span); exit 1 when something waits
deploys comment-live shop [--yes]        # "Live on … since …" on each pull request the newest deploy took live, once per pull request and commit; without --yes only lists them. Same check as tag-live
deploys check-run shop [--name <name>] [--yes]       # a GitHub check run on the branch head: neutral "Not live, 3 commits waiting", green once live (earlier neutral ones too). Only a GitHub App may write checks: in Actions use its GITHUB_TOKEN with `checks: write`, elsewhere an installation token in GH_TOKEN; without --yes it only says what it would set
deploys commit-status shop [--yes]       # the commit status "deploy-center/live" on the commit the newest deploy took live, for branch rules and tools that read statuses (--context to rename); without --yes only says what it would do
deploys comment-next shop [--yes]        # before a deploy: "goes live with the next deploy" on each waiting pull request, once; without --yes only lists them
deploys savings-card [--svg]             # builds skipped and money saved since auto-deploy is off (deploys ledger) as a card to share; totals only, no names
deploys error-watch shop [--minutes 10]  # after a deploy, count new error lines in the runtime log; exit 1 over --max 5, exit 3 when the log could not be read after the first time (rolls back nothing)
deploys new-projects [--peek]           # projects that appeared on a platform since the last look, and whether a push deploys them; exit 1 when one does
deploys rollback-prs shop [--to 3]       # the pull requests a rollback would take out of production again, from the journal; rolls back nothing
rolls back nothing
deploys rollback-prs shop --revert 12 --yes   # open the revert pull request of #12 (your own PR: with autoMerge on, the next pass merges it)
deploys checklist shop --after           # the points for after a deploy (add them as after:shop or after:*)
deploys checklist kind "Add a column for the invoice number" --git   # the kind of a task (migration, auth, ui, build-fix, api, docs or small) from its text and changed files, and its checklist; `checklist kinds` lists them
deploys error-kind --failing             # the kind of failure for every project that fails now, one line each
deploys share --copy                     # the same text, also in the clipboard (pbcopy, wl-copy or xclip); `issue-report --copy` too
deploys quiet-hours --apply [--yes]      # write the suggested quiet hours as closed times of window.json (only with --yes; a closed time makes deploys rarer)
deploys triggers                        # builds nobody started from here, deploying workflows, Blueprints
deploys details <owner/repo> [<live sha>] [<branch>]  # one repo in depth: commits not live, their PRs and files, CI, open PRs, issue keys (ENG-123) named in the commits (JSON)
deploys github-budget                   # the GitHub API calls left this hour (a sentence on a terminal; JSON when piped or with --json)
deploys where                           # config folder, version, key source, logins (--json: version, paths, providers, logins as one object)
deploys where --support                 # a Markdown block for an issue: versions, system, which logins work; no names or keys
deploys compact [status|set <tokens>|off|apply] [--json]   # one auto-compact limit for every saved Claude account (written to each account folder's settings.json)
deploys autofix [--dry-run]             # see AUTOFIX.md
deploys autofix engine [local|cloud]    # where the fix runs: this Mac (default) or the cloud routine
deploys autofix --only vercel my-project  # this one failure now
deploys autofix --only vercel my-project --again   # hand it over again when a session ended without a fix PR, at least 90 minutes after the latest hand-over
deploys autodeploy allow vercel my-project 4   # auto-deploy on for 4 hours (see GUARD.md)
deploys autodeploy allowed | revoke vercel my-project
deploys guard [--dry-run] | status | schedule on|off   # auto-deploy off wherever it is on without an allowance
deploys guard report [--days N] [--json]   # how often the guard stepped in, from the history it keeps for 90 days (counts only, no cost)
deploys perf status [--json]            # how full the Mac is: green, yellow, red, and the biggest consumers (PERF.md)
deploys perf history [--since 6h] [--json|--csv|--summary]   # minutes green, yellow and red, peaks and what filled the Mac (PERF.md)
deploys perf export [--day YYYY-MM-DD] [--out <file>|-] [--lang en|de]   # one day as a static HTML page, without names or paths
deploys perf usage [--today|--days 7] [--json]   # the Claude Code sessions, projects and apps with the most Mac time (CPU, GB hours, test runs)
deploys perf commands [--days 7] [--json]   # tsc, vitest, next build …: median and P95 time, CPU, peak RAM, and the gate's weight against the measured one
deploys perf causes [--since 24h] [--json]   # what caused the red minutes and load spikes
deploys perf at 14:32 [--json]          # what ran then: check runs, causes, stops, journal (also "2027-01-31 14:32")
deploys perf builds [--days 7] [--json]   # deploys and builds of the journal with the load of the Mac at their start
deploys perf gate-stats [--days 7] [--json]   # the load brake: commands a day, how many waited and how long, time lost today, the line, a suggestion for maxChecks
deploys perf balance [--days 7] [--json]   # what was stopped, paused and quit and what it brought, MCP servers nobody uses, busy cores, night share
deploys perf calibrate [--days 14] [--json]   # were check runs really slower on a yellow or red Mac? limits that would fit
deploys perf metrics                    # the load of the Mac in Prometheus' text format, no names in it
deploys perf advice [--json]            # a full test run now or later, and why
deploys perf warn [--json]              # what is about to go wrong (red soon, throttling, a leak, a full disk), with the cause; on|off, quiet 22-7|off, red-message on|off
deploys perf bench [--pad on|off] [--json]   # 50 seconds of full load and a score, only while the Mac is green; history: the best of 90 days, with and without cooling pad; monthly on|off
deploys perf battery [--json]           # charge cycles and capacity by week, and whether it drains on mains
deploys perf stacks [--days 7] [--json]   # memory of each Docker stack over time, the virtual machine, open simulators, hit rate of the build cache
deploys perf cloud [--days 30] [--json]   # sessions moved to the cloud, build time here and at the host, power in kWh (price 0.30), which sessions to move
deploys perf selftest [--json]          # our figures next to what `top` says; exit 1 when one is off
deploys perf gate -- npm run verify     # start a heavy command only when there is room (perf wait: without a command)
deploys night-queue add -- xcodebuild -scheme MyApp test   # heavy local runs wait for the night window (01:00-06:00) and run one after the other at full load (`schedule on`, `run --yes`); results in the journal, a failure becomes a fix task (list, remove, clear, window, autofix; PERF.md)
deploys perf brake pause 30m            # let heavy commands start at once for a while (perf brake on: now)
deploys perf clean [--yes] [--dev]      # orphaned dev processes and test browsers; a dry run without --yes
deploys perf reap [--all] [--yes] [--pid N]   # hung and orphaned process trees by class (PERF.md)
deploys perf consumers | docker | stop <stack> --yes | wake <stack>   # Docker stacks, simulators, caches
deploys perf shed [--yes]               # unused dev servers (rule S), stopped only under memory pressure (PERF.md)
deploys perf mcp [--days 7] [--json]   # MCP servers by name: memory, sessions, tool calls, where they could be off
deploys perf finished [--yes]           # dev servers of archived or done sessions and merged branches (PERF.md)
deploys perf maint [--yes] [--json]     # weekly upkeep the perf agent runs: own logs, Docker/OrbStack images and cache, DerivedData, pnpm/npm/brew (PERF.md)
deploys perf install [--reap] [--clean] [--docker] [--shed] [--stop-finished] [--pause-checks] --yes | uninstall | hook   # the launchd agent; the Claude Code hook entry
deploys cloud-fit [--json]              # local Claude Code sessions that need nothing of this Mac (no Xcode, simulator, local database): could run in the cloud (LOCAL-SESSIONS.md)
deploys build-cache setup vercel --team <slug>   # one Turborepo remote cache for this Mac, cloud sessions and night runs (Vercel's free one, or `setup self --url`); token: `pbpaste | deploys build-cache set-token` (keychain); on|off <owner/repo>, exec -- <cmd>, env, cloud, check, status (PERF.md)
deploys local-sessions [--json]         # Claude Code sessions on this Mac: tasks started together on one repo, twins, idle ones (LOCAL-SESSIONS.md)
deploys local-sessions stop <pid> --yes # end one session (its transcript file stays); without --yes only what it would do
deploys desktop-sessions [--json]       # the desktop app's Code sessions per account: done but not archived yet (LOCAL-SESSIONS.md)
deploys desktop-sessions today [--json]   # the desktop sessions that finished today (archived ones too): time, title, project, the app's one-line summary, PRs; the "Done today" bar in the main window (LOCAL-SESSIONS.md)
deploys desktop-sessions close [--idle-hours N] [--yes]   # ends the process of finished sessions idle for N hours (default 4); without --yes it only lists them; archives nothing (LOCAL-SESSIONS.md)
deploys desktop-sessions nudge on|off   # the switch for keeping idle sessions going, in nudge.json (LOCAL-SESSIONS.md)
deploys desktop-sessions wake on|off|status   # every 10 minutes (launchd; off by default): one "weiter" in the session control inbox of stopped sessions (limit, API error, cut off; never one you stopped) once the limit reset or wakeAfterMin (30) passed; it does not start them (LOCAL-SESSIONS.md)
deploys desktop-sessions wake run [--yes] [--json]   # which sessions are due now and when; --yes leaves the "weiter" (what the job runs)
deploys desktop-sessions warn on|off|status   # one notification per Claude account whose auto-archive after a PR merge is off; again only after it was on in between (off by default; LOCAL-SESSIONS.md)
deploys local-sessions set max-local 30 | bundle-to 3 | burst-min 10 | idle-min 60   # yellow count, what counts as started together, idle
deploys ai explain|notes|ship my-project   # ask Claude with your own key, see CLAUDE-IN-APP.md
deploys scan start owner/repo           # Claude Code looks for bugs and opens one fix PR (SCAN.md)
deploys scan status | list | log <id>   # installed and logged in, the newest scans, one report
deploys check start owner/repo [branch] # OSV-Scanner, gitleaks and Semgrep on a fresh copy, on this Mac; GitLab: gitlab.com/group/name (SCAN.md)
deploys nightly history [--limit N]      # the last runs: when, repos, new findings, failures (--json too)
deploys nightly schedule on [HH:MM]     # the check on every repo each night, only new findings count; `nightly fix on`: Claude opens fix PRs (SCAN.md)
deploys nightly-tests on <owner/repo> | --all   # every night one cloud session per repo tests its branch fully (lint, typecheck, test, build), fixes real failures and opens a PR; times spread over 00:00-06:00 (`window`), sent by `deploys tasks` with the Claude account in use (list, sync, off, prompt, status --json; also `deploys nightly tests`)
deploys check show <id>                 # the findings, secrets redacted
deploys check-sarif <id> [--out f.sarif] # the same as SARIF 2.1.0 for GitHub code scanning; the places of leaked keys only with --with-secrets. Sends nothing
deploys overview [--no-prs] [--json]    # what the checks found per repo and the fix pull requests (reads only)
deploys overview refresh                # saves a new look: first what is on this Mac, then the pull requests; one at a time
deploys findings owner/repo [--all] [--json]   # every finding of a repo with its fingerprint, since when, and what became of it (SCAN.md)
deploys findings set owner/repo <fp> ignored|falsePositive|accepted|open [--note <text>]   # your decision on a package or code finding; open takes it back
deploys config [--json] [--refresh]     # every setting in effect (shared files, this Mac) and where each came from
deploys config --report [--json]        # which shared files were read and when, and where this Mac differs from the team
deploys ai ask my-project --question "will this run a migration?"   # your own question; its commits and log go along
deploys ai slow my-project              # why its builds take long (ai risk = ai ship)
deploys autofix --preview --only vercel my-project --json   # what a hand-over would send; sends nothing
deploys team init me/my-repo > deploy-center.json   # a shared config from this Mac's settings (writes nothing itself)
deploys team propose me/my-repo            # the same file, checked; add --yes to open a draft pull request that adds it (an existing deploy-center.json is never touched)
deploys schedule daily 09:00 [--when-green] [--by-rules]   # deploy-changed --yes once a day (launchd, or the cron line)
deploys schedule daily 03:00 --when-green --skip-failed --between 03:00-05:00   # a nightly batch: what failed at the same commit waits, and a run launchd starts late (the Mac slept) starts nothing
deploys schedule daily 09:00 --weekdays   # Monday to Friday only
deploys schedule daily 03:00 --name night --only my-project   # one more daily deploy with its own time and options; `schedule off --name night` ends it, `schedule off` ends all
deploys schedule skip-next [--days 3]   # the next run (or the next 3) of the daily deploy starts nothing, the job stays on (a holiday); `schedule status` names the days, `schedule skip-clear` undoes it
deploys schedule skip 2026-12-24 2026-12-31   # fixed days (holidays) start nothing, the job stays on; `--undo` takes a day back, `schedule skip-clear` all
deploys agenda [--days 7] [--json]      # everything planned, soonest first: the daily deploy (with skipped days), prepare, deploy-at, the nightly check; a run that would deploy while the deploy window is closed is marked CLOSED with the rule
deploys agenda --zones [America/New_York,Asia/Tokyo]   # each time in those zones too (without names: the ones of zones.json); --json: zones
deploys deploy-at shop 18:00 --yes        # one production deploy later today (or +2h, or "2026-12-24 18:00", at most 7 days ahead): the --yes now agrees to the commit at the head now; a moved branch or a missed time (--grace 30m) starts nothing, a host that cannot be read is asked again until then; list, cancel <p>, --any-commit
deploys autoship on | off | status          # deploy by itself when every waiting commit matches your patterns (autoship.json; off by default)
deploys autoship run --dry-run              # one check now: what would start, and why the rest waits (run --yes deploys)
deploys schedule every 30m [--skip-failed] [--wait-for-window 3h]   # deploy-changed --yes every 15 minutes to 24 hours instead, with the options of schedule daily (off by default; replaces the daily one, and the daily one replaces it); `schedule every off`, `schedule every status [--json]`
deploys schedule off | status [--json]   # off: the daily and the interval deploy; `status --json` has `every` {minutes, args, scheduled}
deploys jobs [--json]                    # every background job (auto-deploy, prepare, autoship, prs, autofix, tasks, guard, nightly, morning, repos, rescue, clean, perf, disk, settings backup and more): on or off, and whether it can deploy or merge
deploys jobs deploy-every on | off       # one job on or off: runs the job's own command (here `schedule every 1h` and `schedule every off`); all but opus-saver are off until turned on
deploys prs set cloudResolve on          # conflicts `prs run` cannot resolve here go to a Claude routine (`prs cloud routine <trig_id>`, `prs cloud set-token`, `prs cloud prompt`, `prs cloud status [--json]`; DEPLOYS_PRS_ROUTINE_TOKEN; off by default; [PRS.md](PRS.md))
deploys prs set cloudTypecheck off       # on by default: a resolved merge conflict is not merged before a Vercel preview build of the branch is green; a red one goes to the routine or is fixed here; no Vercel project or no result after 2 hours: merged as before ([PRS.md](PRS.md))
deploys ship-dates [--json]              # open pull requests with a day to go live on (label `ship:2026-12-01`), due ones first; a list only: keep one that must wait as a draft; exit 1 when one is due
deploys prs set readyDrafts on           # `prs run` marks your draft pull requests as ready, later passes check and merge them like the rest; not `rescue/` branches or branches a busy Claude Code session on this Mac is on (off by default; [PRS.md](PRS.md))
deploys speed on | off | status [--json]   # the speed mode for a PR backlog (off by default): rounds without a pause, one worker per repo (as many at once as CPU cores, a lock per repo), no caps; after a round that merged: autofix without caps (`deploy-changed --yes --skip-failed` only with `speed set deploy on`, off by default); waits only while memory or swap is tight ([PRS.md](PRS.md))
deploys speed log [-n N] [--follow] [--json] [--day YYYY-MM-DD]   # the speed mode's journal, oldest first: today's last 200 entries (-n), --follow keeps printing; kept 14 days
deploys speed auto on --threshold 50      # on by itself at 50 pull requests to merge or bring up to date, off again below half; `speed auto off`
deploys speed focus on --yes             # clear the Mac: the speed job quits Claude (busy sessions get 3 min) and other Claude Code sessions, opens them again when the backlog is worked off; `focus off`, `focus status`, `focus apps <A,B>` ([PRS.md](PRS.md))
deploys speed set deploy off             # after a round: no deploy (`set autofix off`: no autofix); `set threshold <n>`, `set workers <n>` (0 = one per core)
deploys speed set loadguard on          # while `deploys perf` says RED or memory gets tight: a quarter of the speed workers, conflicts to the Claude routine (`prs set cloudResolve`) or paused, local checks paused; full power again with room (off by default; [PRS.md](PRS.md))
deploys autofix schedule on 30m          # the autofix job every 30 minutes (5m to 24h; 10 minutes by default; kept in autofix-schedule.json)
deploys autofix limits [--json] | limits perProject 3 | limits perDay 0   # the autofix caps per 24 h, written to autofix-limits.json (0 = no cap)
deploys autofix stats [--days N] [--json]   # the balance from autofix.json: hand-overs per project, how many ended in a merged fix, median time to the merge, how many fixes were deployed and after how long, and the same per kind of error (env, auth, quota, outage, dependency, code)
deploys autofix merge <platform> <project> [--pr <n>] [--dry-run] [--yes]   # merge the fix PR when its checks are green and it is small (asks first; AUTOFIX.md)
deploys autofix dismiss <platform> <project>         # no more automatic hand-overs of this project until its build is green
deploys autofix never add|remove <platform> <project> | list [--json]   # a project that is never handed over automatically; it stays when the build is green, `--only` still works
deploys autofix main on | off | status [--json]      # preview build of main after merges, a red one goes to autofix (on; costs build minutes, off stops them)
deploys hooks install [<repo>] [--hook pre-commit] [--yes]   # before each push: which builds it would start (integrations/hooks); --hook pre-commit stops a commit that adds a key
deploys hooks uninstall | status [<repo>]
deploys hooks install --global [--yes]  # for every repo cloned or created from now on (git's init.templateDir); uninstall/status --global
deploys hooks test <name> [--project P --sha S --target T] [--yes]   # one hooks.d script with a sample environment; without --yes it only shows what would run
deploys self-update --check              # is a newer release out? (DEPLOYS_UPDATE_BASE: another release folder or mirror) prints the command to update and what changed since yours (the `whatsnew --since` extra) (`--json`: `command`, `whatsnew`), installs nothing
deploys self-update --install            # updates a copy made by install.sh: downloads the release tarball, checks its SHA-256 against checksums.txt, then swaps the folder with mv; for Homebrew, the Mac app, Docker and git checkouts it changes nothing and names their own command
eval "$(deploys completion zsh)"        # tab completion (also: bash; fish: deploys completion fish | source), in zsh and fish with a line about each command; `deploys completion install [zsh|bash|fish] [--yes]` adds that line to ~/.zshrc or ~/.bashrc (fish: writes its completions file; without --yes: only shows it); `deploys completion uninstall [--yes]` takes it out again
deploys deploy --help                   # the help lines of one command
```
`DEPLOYS_CLAUDE_HOME` (default `~/.claude`): the Claude Code folder `deploys compact` writes to besides the saved accounts.

`deploys balances`: the prepaid credit of every service account (Anthropic, OpenAI, Gemini, OpenRouter, DataForSEO), the projects that spend it and its state. `scan` finds the services by the variable names of your Vercel projects; `set <id> --amount <n> --account <name> --projects <a,b>` records what the billing page says (`open <id>`); in the app, "Connect" reads the amount from the billing page you signed in to, every hour (`set <id> --read <n>`). `key <id> <project>` takes a new key from stdin, asks Anthropic whether it works and has credit, and changes the variable the project already has at Vercel, in every environment that variable covers; it does not deploy. `watch` looks for "out of credit" answers in the production logs and warns, `schedule on` does so every hour. `DEPLOYS_BALANCES_FIXTURE` (tests): a folder with variable names and log lines instead of Vercel.

`deploys logins` is the login hub: it shows where you are signed in (GitHub, the platforms, your apps) so that you can sign in again when needed. It never types a password and never shows a secret.

```bash
deploys logins list [--json]             # every platform and app with its state: signed-in, expiring, expired or missing
deploys logins check [<id>] [--json]     # asks GitHub, Vercel or Render whether the key is accepted (without <id>: every platform in the list)
deploys logins open <id>                 # opens the sign-in page in Chrome (macOS); you sign in there yourself
deploys logins mark <id>                 # you say "I am signed in there", for apps that cannot be asked; starts the clock
deploys logins watch                     # for a schedule: notification and exit 1 when a sign-in is about to run out or has run out
deploys logins schedule on [hours]|off|status   # runs watch by itself (default every 4 hours)
```

`deploys logins account` keeps which account belongs to which service, so nobody has to ask twice. The Claude Code plugin hands the list to every new session (off: plugin option `accounts_hint`). Names and addresses only, never a password.

```bash
deploys logins account                                          # the list (--json for scripts)
deploys logins account shop-a owner@example.com --url https://admin.example.com/a --note "orders"
deploys logins account shop-a -                                 # forget it
```

`DEPLOYS_LOGIN_DAYS` (default 14): how many days a sign-in counts as current in `deploys logins`.

`deploys logins request <id> [/path]` asks you, in Deploy Center, to let it fill in a sign-in; `page <id> [/path]` reads a page of that app in the built-in browser, `click <id> <text> [<row>]` (`<row>`: another text in the same row, when several buttons have the same name) and `type <id> <field> <text>` use it. The app has to run and asks you first ([SECURITY-MODEL.md](SECURITY-MODEL.md#what-it-will-not-do-on-its-own)). `--session NAME` is the name shown to you (default: the folder). `request` also takes an address (`https://shop.example.com`): a site not listed yet becomes an entry and the app asks you for its login once; what you discard is not proposed again. On sites chosen for the automatic sign-in nothing is asked. The column ACCESS in `deploys logins list` says whether a login is stored in the keychain: yes, no, or unknown while the app is closed. The addresses of your apps go into `~/.config/deploys/logins.json`.

`deploys logins handover <from> </path> <to> </path> --show <button> --field <field> --save <button>` lets the app take a key from one signed-in page to another, for example a webhook secret from a shop into your own tool. A window shows both addresses, you confirm every handover with Touch ID, and Deploy Center presses the button that shows the key, puts it into the password field of the second page and saves. The session learns only whether it worked; the key is never in its output, the clipboard, a file or the log.

### Test logins

`deploys logins test` makes a test account for each of your projects and keeps its password in the keychain, so nobody has to sign in to test.

```bash
deploys logins test list [--json]          # project, user name, address, state, date; never a password (--json adds "why" for a project that is not ready)
deploys logins test show <project> [--json]  # what the project says: command, address, user and a hash of that text; runs nothing
deploys logins test suggest [<project>|--all] [--json]  # what a repo could say, from its local files only; runs nothing, reads no .env
deploys logins test init <project>|--all   # writes that suggestion to <checkout>/.deploy-center/test-login.json (never over a file, no commit)
deploys logins test approve <project>      # read the repo's command once and confirm exactly that text (--yes without a terminal)
deploys logins test create <project>|--all # user name + random password; the password goes into the keychain only
deploys logins test remove <project>       # deletes this test account's keychain item and its line, nothing else
```

`suggest` looks only at the checkout (file names, `package.json` scripts and dependency names, the port of the dev script, `prisma/schema.prisma`, `supabase/config.toml`) and proposes a description: a seed script (`seed:test-user`, `db:seed`, `create-user` …), `prisma db seed`, or the console of Django, Laravel or Rails. A repo with no login page, auth package, user model or seed script is reported as "no sign-in found" (a plain website). `init` shows the suggestion and writes it as `.deploy-center/test-login.json` (`init --all` does so for every project that has a command to suggest and names why it left the others alone); it never overwrites a file and never commits. The command still runs only after `approve`. A general seed (`db:seed`, `seed`, `prisma db seed`) is proposed only when the repo's code reads `DEPLOY_CENTER_TEST_USER`; otherwise it would run without making the account. The checkout is the folder named like the project, else the one of the repo it deploys from, else one with the same name in other letters or a repo of that name.

A project says how its account is made in `<checkout>/.deploy-center/test-login.json` or in `~/.config/deploys/test-logins-config.json` (yours wins):

```json
{"command": "npm run seed:test-user", "url": "http://localhost:3000"}
```

`command` runs in the checkout (`bash -c`) with the password as its first line on stdin; `passwordEnv` also puts it into that variable of this one process. `DEPLOY_CENTER_TEST_USER` and `DEPLOY_CENTER_TEST_URL` are set. Optional: `user` (must contain `test`), `path` (the checkout, in the personal file). A command runs only after `approve` of exactly this text, address and user name; a change asks again. Without a description `create` says what is missing and makes nothing. If the command fails, the keychain item is removed again. A login that already exists for that host and user is never overwritten or taken. States: `ready`, `missing` (can be created), `needs-approval`, `changed`, `no-description`, `no-login` (the checkout has no sign-in at all, so nothing is open for it), `address-refused`, `lost`. `list` ends with a line "N ready, N open, N without sign-in".

The address must be a test address: `localhost`, `127.0.0.1`, `[::1]`, `*.localhost`, `*.test`, or a name with `staging`, `dev`, `test`, `qa`, `sandbox` or `preview` as a part of its own (the ending, like `.dev`, does not count). Production addresses and other services are refused in code. In the app, the window Logins has a "Test accounts" section: the state of each project and two buttons, one to make a project's account (it shows the command first and asks once; `approve --hash` makes sure the text you saw is the text that runs) and one for all accounts that are ready to be made; "Use for sign-in" copies a ready account on an https test address, or on `http://localhost`, `127.0.0.1`, `*.localhost` or `*.test`, into the built-in browser's logins, where you can tick it under "Automatic sign-in …" (off until you do). Details: [SECURITY-MODEL.md](SECURITY-MODEL.md#what-it-will-not-do-on-its-own).


## Autoship: who may approve

A pattern in `autoship.json` such as `Approved-by: release-bot` is only text in a commit message: **anyone with push
rights (or the author of a pull request) can write it**. Two optional fields make the approval stricter. Both apply to
every waiting commit, and a wrong value is never ignored: a bad `authors` list deploys nothing, and any `requireVerified` other than `false` counts as on.

```json
{"projects": ["vercel/site"], "patterns": ["^docs:"], "authors": ["octo-dev"], "requireVerified": true}
```

- `authors`: GitHub logins. GitHub finds the login by the commit's email, which anyone can set, so on its own this
  only guards against mistakes.
- `requireVerified`: the commit has a signature GitHub verified. With `authors` as well, the committer must be listed
  too (or be GitHub's `web-flow`, its merge button). A squash merge carries the pull request author's login, so whoever
  can push to that author's branch is part of it.

`deploys autoship status` says which of these are checked.

## Hooks: scripts around a start (`hooks.d`)

Executable files named `pre-deploy*`, `post-deploy*`, `on-failure*`, `on-rollback*` or `on-freeze*` in `~/.config/deploys/hooks.d` (the config
folder, see `DEPLOYS_CONFIG`) run around every start from the terminal, `deploy-changed` and the
scheduled job. They get `DEPLOYS_HOOK` (`pre-deploy`, `post-deploy` or `on-failure`), `DEPLOYS_PLATFORM`,
`DEPLOYS_PROJECT`, `DEPLOYS_SHA` and, after the start, `DEPLOYS_STATE` and `DEPLOYS_DEPLOY_ID` (the host's id of
the deploy). `on-failure` runs when a start of `deploy-changed` itself failed, with `DEPLOYS_STATE=failed`.
`on-rollback` runs after a rollback went through (`DEPLOYS_STATE=rolledback`). `on-freeze` runs after `deploys freeze` changed the closed times,
with `DEPLOYS_STATE` as `add`, `remove`, `match`, `clear` or `import` and no project. Their output goes to stderr.

```bash
mkdir -p ~/.config/deploys/hooks.d
cat > ~/.config/deploys/hooks.d/pre-deploy-smoke <<'SH'
#!/bin/sh
# no deploys from Friday 15:00 until Sunday night: a non-zero exit stops this start
[ "$(date +%u%H)" -lt 515 ] || { echo "no deploys from Friday 15:00 to Sunday night" >&2; exit 1; }
SH
cat > ~/.config/deploys/hooks.d/post-deploy-ping <<'SH'
#!/bin/sh
curl -fsS -d "$DEPLOYS_PLATFORM/$DEPLOYS_PROJECT started at ${DEPLOYS_SHA:-?}: $DEPLOYS_STATE" https://ntfy.example.com/deploys >/dev/null
SH
chmod 700 ~/.config/deploys/hooks.d/*
```

- A `pre-deploy` hook that exits non-zero stops that start (the rest of a group goes on); a `post-deploy` hook cannot stop anything.
- A hook that runs longer than `DEPLOYS_HOOK_TIMEOUT` seconds (default 300, `0` no limit) is stopped and counts as failed.
- A file that the group or others can write to, or that belongs to another account (root excepted), is never run; the line says what to `chmod`.
- Symlinks and backup or leftover files (`*~`, `.bak`, `.orig`, `.swp`, `.disabled`, `.dpkg-*`, `.rpmsave`, `.rpmnew`) are not run either, and no hook runs while the `hooks.d` folder is group- or world-writable. An access control list on macOS that lets others write counts the same.
- **Pin them (optional):** with a file `hooks.d/sha256sums` only the files listed there with their hash run, and a `pre-deploy` hook that does not match stops the start. Write it again after each change of yours: `cd ~/.config/deploys/hooks.d && shasum -a 256 pre-* post-* on-* > sha256sums`
- Hooks are yours: they are read from your config folder only, never from a repo or a shared `deploy-center.json`.
- A hook does not get Deploy Center's own keys: the hosts' tokens (`RENDER_API_KEY`, `VERCEL_TOKEN` …), `GITLAB_TOKEN`, the AI and routine keys, and their `<NAME>_CMD` variables are taken out of its environment. `GH_TOKEN` and `GITHUB_TOKEN` stay, for hooks that call `gh`. To hand one over on purpose: `export DEPLOYS_HOOK_KEEP="RENDER_API_KEY VERCEL_TOKEN"`.

**For one call only:** `deploys deploy my-project --wait --on-success './notify.sh ok' --on-failure './notify.sh failed'`. Success means exit 0 (with `--wait`: live; without: the start was taken); failure is every other end of the command, a refused start too, but not a wrong call or Ctrl-C. The command runs with `bash`, sees `DEPLOYS_PROJECT` and `DEPLOYS_EXIT`, writes to stderr, and does not change the exit status. `--dry-run` runs neither. The `hooks.d` scripts run as well.

**What a script sees.** Your environment, without deploys' own keys (`DEPLOYS_*_TOKEN`, `DEPLOYS_*_KEY`,
`DEPLOYS_*_SECRET`). Keys of the hosts (`VERCEL_TOKEN` and the like) are passed on, because scripts use them. With
`DEPLOYS_HOOK_ENV=minimal` a script gets only `PATH`, `HOME`, the locale, proxy settings, `DEPLOYS_*` and the variables
named in `DEPLOYS_HOOK_KEEP="SLACK_WEBHOOK_URL GH_TOKEN"`.

**Not the same as `deploys hooks install`.** That puts a Git `pre-push` hook into one repo (it shows which builds a push would start). `hooks.d` has nothing to do with Git: it holds scripts that run around a deploy started here.

## JSON

`--json` gives the machine answer of: `changed`, `deploy-changed`, `deploy` (one object; for a
group one array of the starts), `status`, `list`, `providers`, `config`, `team journal`, `risk`,
`ci`, `window`, `verify`, `simulate`, `ledger`, `autodeploy allowed`, `guard status`,
`scan status`, `autofix status`, `ai explain|notes|ship|ask|slow|risk`, `plan`, `rules check`,
`schedule status`, `history`, `notes`, `autofix --preview`, and `deploys <p> list|deploy`.
`doctor`, `details`, `costs`, `triggers` and `github-budget` always answer JSON (the app reads
them); in a terminal without `--json`, `costs` and `github-budget` print a short summary instead.
`logs`, `explain` and `diff` are text only; `watch --json` prints its result as one JSON line on stdout
(`project`, `id`, `phase`, `state`, `url`). With `--json` an error goes to stderr as text,
with a non-zero exit code, and also to stdout as one line `{"error":{"code":"usage|auth|limit|network|conflict|not_found|error","message":"…"}}`.
`deploy` and `deploy-changed` leave that line out: their stdout holds only what was done before the error
(a group that stopped halfway prints the array of the starts so far), else nothing.
Everything after `--` is passed on as it is (a value `--json` stays a value).

An example (made-up names), `deploys changed --json`: one object per project that has commits
which are not live. The fields are those of [PROVIDERS.md](PROVIDERS.md) (`_json` fields); unknown values are `null`.

```json
[{"name":"shop-web","platform":"vercel","id":"shop-web","repo":"acme/shop-web","ref":"main",
  "auto":false,"deployable":true,"lastState":"READY","lastSha":"3f9c2ab","lastAt":1767225600,
  "lastMsg":"Fix cart total","changed":true,"headSha":"a41d7e0","pendingCommits":3,
  "pendingPRs":2,"compareStatus":"ahead","phase":"ready","fetchError":null,
  "risk":{"level":"green","reasons":[],"files":2,"lines":31,"partial":false}}]
```

`jq -r '.[] | "\(.platform)/\(.name): \(.pendingCommits) waiting"'` turns it into one line per project.

There is a JSON Schema for the answers scripts read most, to generate types or to check an answer. Each one is held to
what the command really prints (`tests/json-schema-tests.sh`). New fields may be added; ignore the ones you do not know.

| Command | Schema |
|---|---|
| `changed`, `list` | [projects.schema.json](schema/projects.schema.json) |
| `status` | [status.schema.json](schema/status.schema.json) |
| `deploy` (one project) | [deploy.schema.json](schema/deploy.schema.json) |
| `deploy-changed` | [deploy-changed.schema.json](schema/deploy-changed.schema.json) |
| `history` | [history.schema.json](schema/history.schema.json) |
| `ci` | [ci.schema.json](schema/ci.schema.json) |
| `window` | [window.schema.json](schema/window.schema.json) |

They are also at `https://deploycenter.app/schema/<name>.schema.json`.

`deploys <platform> json --one <project>` asks the git host about that one project only (the app's "Reload this project"); the answer holds only that project (the app keeps its other rows).

Global options, before or after the command: `--json` (the answer as JSON), `--quiet` (progress lines off: only the result),
`--debug` (the calls to the platforms as a trace, secrets masked), `--retries <n>` and `--http-timeout <seconds>` (how often a platform call is asked again and how long one try may take), `--force "why"` (a deploy inside a closed window).
Every command with a JSON answer also takes `--jq '<filter>'` (the answer through jq, text without quotes), `--fields name,phase`
(only these fields of each entry; an unknown one is an error that names the others) and `--output-file list.json` (the answer into
a file, whole or not at all, mode 600; a command that fails, or a host that could not be read, leaves the old file). `--json` is implied and the exit code stays the
command's: `deploys list --fields name,phase --jq '.[] | select(.phase == "failed") | .name'`. `list` and `changed` print
null and a warning for a field no project has. On a terminal that is too narrow the widest cells of a table are cut
with "…", the name last; a pipe or a file gets every cell whole.
`digest`, `timeline` and `export` take `--since 2026-12-01 --until 2026-12-07` instead of `--days`: whole UTC days, both included
(`--since 30d` counts back; without `--until` up to today). A digest with `--until` leaves out what is only known for now: savings,
who is on call, tokens. `doctor --text` names a newer release when the last `deploys self-update --check` found one.
`deploys exit-codes` prints the table below in short; `deploys exit-codes 3` explains one code and the commands that use it; `--json` gives the same as `{general, commands}`.
`deploys explain-error 429` (or the whole message in quotes) says what an error of a host means and what to do; without an argument it lists them, `--json` for scripts.

`deploys config export [<file>]` writes this Mac's settings (prices, rules, budget, window, providers, overrides, Vercel
repos) as one JSON file, without keys, journal or hook URLs; `deploys config import <file> [--yes]` checks it (every part
JSON, nothing that looks like a key or token), says what would change and writes it only with `--yes` (the old file stays
as `<name>.bak.<UTC time>`). `deploys digest`, `simulate` and `ledger` take `--format markdown` (`digest` also `--format sentences`: the week in three plain sentences). `deploys metrics` also writes
`deploycenter_up` (0 when a platform did not answer) and `deploycenter_scrape_timestamp_seconds`.

`watch --json` prints one line at the end: `{project, id, phase, state, url}`; `phase` is `ready`, `failed`, `canceled`,
`timeout` or `unreachable`. `verify` can also check the answer's text (`--match`), a response header (`--header 'Name: part'`),
the TLS certificate (`--cert-days N`), wait for a fresh service (`--warmup 30s`) and ask again while the connection is
refused (`--retry-connrefused`); with several checks they run at the same time, and a check that got no answer says why
(DNS, refused, timeout, TLS) in `checks[].why`.

## Health score and export schema

`deploys health` gives each project 0-100 from four parts of the journal (and CI):

| Part | Points | Full points | Zero points |
| --- | ---: | --- | --- |
| Failures | 40 | no failed deploy in `--days` | 50% or more of the tries failed (linear between) |
| Recovery | 25 | no failure, or a typical recovery of 1 hour or less | a failure still open, or 72 hours or more |
| Freshness | 20 | last deploy 7 days ago or less (whole journal) | 90 days or more |
| CI | 15 | CI of the branch head green, or no checks | red (pending gives 10) |

A part without data (no deploy in the window, no deploy ever, CI unknown or `--no-ci`) is left out and the others are scaled to 100; with no part at all the score is `null`. 80 or more is `good`, 50 or more `watch`, below `poor`. Projects without a deploy or failure in the last 365 days are not listed. The score is a hint from your own history, not a verdict.

A walk-through: [Deploys and Vercel costs in a spreadsheet](https://deploycenter.app/guides/deploys-and-costs-in-a-spreadsheet/).

`deploys export` writes these columns, always in this order (new columns are only added at the end):

- `journal`: `at`, `platform`, `name`, `result`, `detail` (UTC; keys and tokens in `detail` are masked like a log; a cell that starts with `=`, `+`, `-` or `@` gets a `'` in front in CSV).
- `costs`: `day`, `total_usd`, `build_usd` (Vercel billing, up to 90 days; without Vercel the rows are empty and the JSON says why).

JSON is `{"kind":"deploys-export","schema":1,"journal":[...],"costs":{"rows":[...],"reason":null}}`, with only the parts `--what` asks for (the default, `journal`, has no `costs`). With `--out` the file is written with mode 0600; `--what all --format csv` writes `journal.csv` and `costs.csv` into the folder given.

For SQL, Datasette or a chart tool: `deploys export --format sql --what all --days 365 | sqlite3 deploys.db` makes the tables `journal` and `costs` with these columns; run again, it replaces them.

## Exit codes

Examples for scripts: [Use deploys in scripts: exit codes and JSON](https://deploycenter.app/guides/use-deploys-in-scripts-exit-codes-and-json/).

| Command | Codes |
|---|---|
| every command | `0` done (also "nothing to deploy"); `2` a wrong call (`Usage: …`, a missing argument); `1` an error, something failed to start, or the state of some project could not be read (it is named and left out, never counted as current) |
| `watch` | `0` live, `1` failed or canceled (`--json` tells which: `phase`), `3` the platform could not be asked (or its answer read) five times in a row, or it refused the key (401/403: no waiting), `4` `--timeout` passed first (it may still go live) |
| `deploy --verify` | also `1` the site fails its check once live (nothing is rolled back), `3` it could not be checked |
| `deploy --wait`, `deploy <group>` | as `watch` for the member that stopped: `1` it failed, `3` it could not be followed, also when the platform accepted the start but named no deploy id (a group stops there), `4` `--timeout` passed first (it may still go live) |
| `verify` | `0` healthy, `1` failed and rolled back, `2` failed and not rolled back, `3` nothing was checked |
| `ci` | `0` green (or no checks), `1` red, `2` still pending or GitHub not reachable; with `--json` always `0`, unless `--exit-code` is given |
| `self-update --check` | `0` up to date, `10` a newer release exists, `1` the release list could not be read (offline, proxy); it only checks and prints, it installs nothing |
| `self-update --install` | `0` updated or already up to date, `1` nothing was changed (the reason is printed) |
| `env-check` | `1` a name is missing in production; `3` none is, but not every file could be searched |
| `certs` | `1` a certificate ends soon |
| `creds` | `1` a key is there but not confirmed: refused, the host not reachable, or the setup incomplete |
| `secrets` | `1` something that looks like a secret was found, `3` none, but GitHub sent no patch for some file (too large, binary, or past 300 files), so it was not scanned |
| `journal verify` | `1` the hash chain is broken |
| `doctor --text --strict` | `1` when a line says `FIX`; without `--strict` (and with the JSON) always `0` |
| `idle` | always `0` |
| `window` | `0` open, `1` closed, `2` window.json could not be read; with `--json` `0` unless it could not be read |
| `autofix --only` | `2` the build did not fail, `3` a fix is already under way, `4` a cap is reached, `5` no routine set up (cloud engine only), `6` another autofix run holds the lock ([AUTOFIX.md](AUTOFIX.md)) |
| `deploy-changed --strict` | also `2` when a project was skipped (red or pending CI) |
| `deploy-changed --yes` with a budget | `1` over budget (or, with a strict budget, spending unknown) without `--force "why"` |
| a GitHub or Vercel CLI call | `124` when it gave no answer within `DEPLOYS_CLI_TIMEOUT` seconds (GitLab: `DEPLOYS_GITLAB_TIMEOUT`, asked three times in all, then 1) |
| `with_timeout` (a hook, a provider call) | `124` when the time ran out |

## Your own certificate authority, a proxy

The CLI talks to hosts with `curl`, so curl's own settings apply. For an instance with a company certificate
(a Coolify server, for example) set `CURL_CA_BUNDLE=/path/to/ca.pem`; a proxy is `HTTPS_PROXY`. Scheduled jobs do not
inherit these variables: put `cacert = /path/to/ca.pem` or `proxy = "http://proxy.example:3128"` into `~/.curlrc`.
Certificate checks stay on; there is no switch to turn them off.

## Environment variables

| Variable | What |
| --- | --- |
| `DEPLOYS_CONFIG` | the config folder (default `~/.config/deploys`) |
| `DEPLOYS_PROFILE` | a second account per platform: the profile to use (`deploys profile`); its config folder is `<config>/profiles/<name>` and it has its own keychain items ([Profiles](#profiles-a-second-account)) |
| `DEPLOYS_KEY_STORE` | `file`: keep keys in files (0600) where there is no macOS keychain. A keychain that exists is always used |
| `DEPLOYS_DIR` | where `providers/` (and, without one next to the script, `lib/`) are |
| `DEPLOYS_READONLY` | observer mode: any value but `0`, `false`, `no`, `off` turns it on |
| `DEPLOYS_NO_GITHUB` | ask no git host (as `status --no-github`) |
| `DEPLOYS_NO_SHIP` | `1`: a start writes no pull request list into the journal (`deploys shipped`) |
| `DEPLOYS_MERGES_TTL`, `DEPLOYS_MERGES_PAUSE`, `DEPLOYS_MERGES_NO_CHECKOUTS` | `deploys merges`: seconds before today's count is asked again (900), seconds between two calls (2), `1` to leave the local checkouts out of the owners |
| `DEPLOYS_MCP_ALLOW_DEPLOY`, `DEPLOYS_MCP_ALLOW_PROJECTS` | The MCP server (`integrations/mcp`), not the CLI: what an agent may deploy (see its README). `deploys mcp-policy` narrows it for every client |
| `DEPLOYS_MCP_SERVER` | The `server.mjs` that `deploys mcp` runs, instead of the one of the app or the checkout |
| `DEPLOYS_DISK_FIND_SECS` | seconds the disk commands give one folder check (default 20): a folder that cannot be judged in time counts as in use and is not deleted |
| `DEPLOYS_DISK_DU_SECS`, `DEPLOYS_DISK_LSOF_SECS` | seconds the disk commands give one size (60) and the list of open files (30): a size not measured in time is shown as unknown (`?`; in JSON `"kb": 0` with `"sizeUnknown": true`), and without the list of open files nothing is deleted that needs it |
| `DEPLOYS_DOCKER_PRUNE_SECS` | seconds one Docker prune of `clean`, `disk free` and `perf maint` may take (default 600); a hung engine is left after that |
| `DEPLOYS_BG_MAX_SECS` | seconds a run in the background may take (default 21600, 6 hours; scheduled jobs and `codex fix-all` 43200): then it and everything it started is ended |
| `DEPLOYS_GIT_NET_SECS` | seconds one `git fetch`, `push` or `ls-remote` may take in `prs`, `repos`, `scan`, `autofix` and the like (default 900; `0` no limit) |
| `DEPLOYS_GIT_CLONE_SECS` | the same for a clone (default 14400, 4 hours) |
| `DEPLOYS_CODEX_WAIT` | seconds `codex fix-all` waits for a running bug scan (default 7200) |
| `DEPLOYS_QUEUE_WAIT` | seconds a session that was ended waits for its place in the archive queue (default 30) |
| `DEPLOYS_GIT_FETCH_SECS` | seconds `deploys clean` waits for one `git fetch` (default 120) |
| `DEPLOYS_PERF_CACHE_SECS` | seconds `perf status --json` reuses its last answer (default 10, 0 in test runs; 0 turns the cache off) |
| `DEPLOYS_CHROME_DIR` | the Chrome folder `deploys logins` reads cookie names and expiry dates from (default `~/Library/Application Support/Google/Chrome`) |
| `DEPLOYS_JOURNAL` | the deploy journal file (default: the app's, on Linux in the config folder) |
| `DEPLOYS_JOURNAL_SYSLOG` | `1`: also send each journal line to the system log (`logger -t deploys`) |
| `DEPLOYS_NOTIFY` | `0`: no macOS notifications from autofix and guard |
| `DEPLOYS_TICKET` | the change ticket of a deploy (as `--ticket OPS-123`): written into the team journal, needed when `requireTicket` is set |
| `DEPLOYS_MASK_IPS` | `1`: masked texts (logs to Claude, evidence, audit lists) also hide IPv4 and IPv6 addresses as `[ip]`; email addresses are always hidden |
| `DEPLOYS_MIN_GROUP` | `deploys digest --by-owner` with fewer owners than this shows only the totals (as `--min-group`) |
| `DEPLOYS_TEAM_TTL` | seconds a shared `deploy-center.json` is cached (default 600) |
| `DEPLOYS_TEAM_FILE_REPO` | `owner/name`: this repo's `deploy-center.json` is the shared file of every project, no project repo's file is read (else the first line of `team-file-repo` in the config folder; [TEAM.md](TEAM.md)) |
| `DEPLOYS_LOCKS` | the file of `deploys lock` (default `project-locks.json` in the config folder) |
| `DEPLOYS_DISK_MAP_ROOTS` | folders (`:`-separated) the disk map scans instead of the home folder and the system |
| `DEPLOYS_TRASH_DIR` | the Trash folder `deploys disk` moves files and folders into, `disk idle apply` and `disk clear app-copies` included (default `~/.Trash`; tests point it at a made-up folder) |
| `DEPLOYS_APP_ROOTS` | folders (`:`-separated) where `deploys disk clear app-leftovers` looks for installed apps (default `/Applications`, `~/Applications`, `/System/Applications` and its Utilities) |
| `DEPLOYS_DISK_MAP_TIMEOUT` | seconds the disk map may scan (default 1800) |
| `DEPLOYS_DISK_DUPES_TIMEOUT` | seconds `deploys disk dupes` may search for big files (default 1800) |
| `DEPLOYS_IDLE_MIN_MB` | idle folders smaller than this are left out of `deploys disk idle` (default 100); `idleDays` in disk.json sets the default days (14) |
| `DEPLOYS_DISK_LARGE_TIMEOUT` | seconds `deploys disk large` may search for big files (default 1800) |
| `DEPLOYS_DISK_UNUSED_DAYS` | days without use before `deploys disk apps` calls an app unused (default 90) |
| `DEPLOYS_DEPS_DAYS` | days a dependency folder (node_modules, .next …) must be untouched before `deploys disk` offers it (default 14) |
| `DEPLOYS_WT_IDLE_DAYS` | days without a Claude Code transcript before `deploys disk` offers a worktree (default 2) |
| `DEPLOYS_CLAUDE_SESSIONS_DIR` | where the Claude desktop app keeps its sessions; `deploys disk` keeps the worktrees of open ones (default `~/Library/Application Support/Claude/claude-code-sessions`) |
| `DEPLOYS_GIT_BLOAT_MIN_KB` | how many KB a repo's packs must exceed twice its objects before `deploys disk` offers to repack it (default 1048576, 1 GB) |
| `DEPLOYS_ARCHIVE_DAYS` | days a project must be untouched before `deploys disk clear archive-projects` offers it (default 60) |
| `DEPLOYS_ARCHIVE_MAX_KEEP_MB` | MB of ignored files (`.env`, local databases) `archive-projects` copies aside before it removes a project; a project with more stays (default 200) |
| `DEPLOYS_COPIES_DAYS` | days an extra clone or a folder of app copies must be untouched before `repo-copies` or `app-copies` offers it (default 14) |
| `DEPLOYS_COMPRESS_DAYS` | days a project must be untouched before `deploys disk clear compress` compresses its files (default 30) |
| `DEPLOYS_CONTROL_QUIET` | hours in which `deploys control alert` (and `watch --notify`) tells nothing, e.g. `22-7` (22:00 to 6:59) or `12-13`; a hang that lasts is told once they are over. The Mac app has its own hours for session notifications (Settings) and starts with this value when it is set |
| `DEPLOYS_CONTROL_LOOP_N`, `DEPLOYS_CONTROL_LOOP_MIN` | when `deploys control loops`, `list` and `alert` count a session as turning in circles: the same error or tool call this many times (3) within this many minutes (10); `DEPLOYS_CONTROL_LOOP_NOW` fixes their clock for tests |
| `DEPLOYS_CONTROL_WAITING_MIN` | minutes after which `deploys control alert` (and `watch --notify`) tells once that a session finished its turn and waits for you; off when not set (`alert --waiting-min N` sets it for one run) |
| `DEPLOYS_CONTROL_STUCK_MIN` | minutes after which `deploys control list` calls a session stuck (default 20; a command with its own rule in `deploys control limit` gets that) |
| `DEPLOYS_PRSCHECK_MERGE_RETRY` | `deploys prs check`: seconds a pull request GitHub refused to merge (a required review, a rule, a merge queue) waits before it is built again, unless a new push comes (default 21600) |
| `DEPLOYS_PRS_TRAIN_WAIT` | `deploys prs` merge train: seconds between the tries of a merge GitHub refuses right after the push of the base into the branch (default 5) |
| `DEPLOYS_PRS_TRAIN_TRIES` | `deploys prs` merge train: how often such a merge is tried (default 4) |
| `DEPLOYS_PRSCHECK_FIXES` | how often a day `deploys prs check` tries to fix the same red pull request (default 3) |
| `DEPLOYS_WATCH_EVERY` | seconds between the redraws of `status --watch` (default 10) |
| `DEPLOYS_CHECK_TIMEOUT` | seconds a `check` may run (default 900) |
| `DEPLOYS_SEMGREP_CONFIG` | the semgrep rule set `check` uses (default `p/default`) |
| `DEPLOYS_SCAN_TIMEOUT` | seconds a `scan` session may run (default 5400) |
| `DEPLOYS_SCAN_PER_DAY` | scans per account per 24 hours (default 4) |
| `DEPLOYS_SCAN_LOCK_WAIT` | seconds a change of the scan state waits for a running process that holds its lock (default 120); a dead holder loses the lock at once |
| `DEPLOYS_REPO_LOCK_WAIT` | seconds a scan or fix waits for the lock of a repo clone that a running process holds (default 3600) |
| `DEPLOYS_SCAN_MAX_FIXES` | fixes one scan may hand over (default 5) |
| `DEPLOYS_SCAN_MODEL` | the model of a scan (default Haiku); runs that repair code (autofix, conflicts, red checks) default to Sonnet, or to this variable when it is set. Per kind: `models.json` in the config folder, `{"scan":…,"autofix":…,"conflicts":…,"checkfix":…}` |
| `DEPLOYS_SCAN_DIR` | where scan results are kept (default `scan/` in the config folder) |
| `DEPLOYS_NIGHTLY_MAX_SCANS` | scans one nightly check may start (default 2) |
| `DEPLOYS_BUILD_CACHE_TOKEN` | the token of `deploys build-cache` instead of the keychain (PERF.md) |
| `DEPLOYS_AMPLIFY_LOG_BYTES` | bytes read from the end of each Amplify step log (default 262144) |
| `DEPLOYS_AMPLIFY_PARALLEL` | Amplify apps read at once (default `DEPLOYS_PARALLEL`, else 4) |
| `DEPLOYS_GHPAGES_SITES` | GitHub Pages sites, space separated: `owner/repo[:workflow.yml[@branch]]` |
| `DEPLOYS_GHPAGES_POLLS` | how often `ghpages deploy` looks for its run (default 6, 3 s apart) |
| `DEPLOYS_RAILWAY_POLLS` | how often `railway deploy` looks for the new deployment (default 5) |
| `RAILWAY_ENVIRONMENT` | the Railway environment a service stands for (default `production`, else the project's first) |
| `DEPLOYS_RENDER_NAME_TTL` | seconds the Render name list is kept (default 60) |
| `DEPLOYS_RENDER_ANY_SHA` | set to `1`: `render deploy --sha` also takes a commit that is not on the service's branch (default: refused) |
| `DEPLOYS_NETLIFY_RULE_TTL` | seconds between two reads of a Netlify site's build rule (default 600) |
| `DEPLOYS_HOOK_STORE` | `keychain` or `file`: where deploy hook URLs are kept (default: keychain on a Mac) |
| `DEPLOYS_GITLAB_TIMEOUT` | seconds a `glab` call may take before it is asked again (default 60) |
| `DEPLOYS_GITLAB_CURL` | `1` uses curl for GitLab even when `glab` is installed |
| `DEPLOYS_GITLAB_CACHE_SECS` | seconds GitLab comparisons and open-MR lists are kept (default 300; `0` asks every time) |
| `DEPLOYS_VERCEL_NO_KEYCHAIN` | any value: the Vercel token of the keychain is not put in the CLI's environment |
| `DEPLOYS_VERCEL_ANY_SHA` | `1` lets `vercel deploy --sha` take a commit that is not on the project's branch |
| `DEPLOYS_CHANGELOG_URL` | where the `whatsnew` extra reads the changelog when there is no CHANGELOG.md next to `deploys` (default: the one of this version's tag on GitHub) |
| `DEPLOYS_BACKUP_DAYS` | after how many days `doctor --text` calls the newest journal backup old (a FIX line); default 14 |
| `DEPLOYS_UPDATE_BASE` | where `self-update --check` looks for releases (another folder or mirror) |
| `DEPLOYS_UPDATE_HINT` | `off`: `--version` and `doctor` never ask for a newer release (they ask at most once a day, only at a terminal, and say it on stderr) |
| `DEPLOYS_PERF_GATE` | `0` turns the Claude Code performance hook off |
| `DEPLOYS_PERF_KILL_AFTER` | seconds between TERM and KILL when `perf clean` or `perf reap` stop a process (default 10) |
| `DEPLOYS_PERF_DB_WAIT` | seconds to wait after starting a Docker stack's databases (default 3) |
| `DEPLOYS_PERF_NORECORD` | `1`: `perf status` does not record its sample |
| `DEPLOYS_PERF_FAST_SECS`, `DEPLOYS_PERF_FAST_EVERY` | while the Mac is yellow or red, the perf agent looks again every `EVERY` (5) seconds until `SECS` (50) seconds after its start; `SECS` 0 turns that off |
| `DEPLOYS_PERF_LABEL` | the launchd label of the performance agent (default `app.deploycenter.perf`) |
| `DEPLOYS_PERF_TASKPOLICY` | the `taskpolicy` program `perf gate` runs a heavy command through at background priority (default /usr/sbin/taskpolicy; tests point it at a fake) |
| `DEPLOYS_PERF_NOTIFY_CMD` | a program called with a title and a text instead of a Mac notification (no shell) |
| `DEPLOYS_ROUTINE_TOKEN` | the token of a Claude routine, instead of the keychain (for CI; never put it on a command line) |
| `DEPLOYS_CLAUDE_PROJECTS` | where Claude Code keeps its project folders (default `~/.claude/projects`) |
| `DEPLOYS_CLAUDE_USAGE_NOW` | a fixed clock (epoch seconds) for `deploys claude-usage` and the other Claude session checks; for tests |
| `DEPLOYS_AUTOFIX_PER_DAY`, `DEPLOYS_AUTOFIX_PER_PROJECT` | autofix caps per 24 h (default 6 and 2; `0` = no cap); also `~/.config/deploys/autofix-limits.json` with `perDay` and `perProject`, the variables win |
| `DEPLOYS_ENVDIFF_TTL` | how long `env-diff --cached`, `preview` and `plan` keep the variable names of a project, in seconds (default 900) |
| `DEPLOYS_CLAUDE_BIN` | the `claude` CLI that `deploys desktop-sessions` asks for the signed-in account (default: found on PATH) |
| `DEPLOYS_PRS_REPO`, `DEPLOYS_PRS_REPORT`, `DEPLOYS_PRS_STATE_FILE`, `DEPLOYS_PRS_SPEED`, `DEPLOYS_PRS_OFFLOAD` | set by `deploys speed` for its workers: one repo (`owner/name`, with its own lock), the GitHub answer the round read, the worker's state file, `1` for no caps and several merges per base, and `1` while the load guard has stepped back (conflicts to the routine or paused, local checks paused) |
| `DEPLOYS_LOADGUARD_SNAPSHOT` | tests only (with `DEPLOYS_TESTING=1`): the `deploys perf` status JSON the load guard reads instead of the Mac |
| `DEPLOYS_SPEED_FOCUS_APPS_DIR`, `DEPLOYS_SPEED_FOCUS_GRACE`, `DEPLOYS_SPEED_FOCUS_WAIT` | `deploys speed focus` (tests): where apps are looked up (default `/Applications` and `~/Applications`), the seconds busy sessions get (default 180) and the seconds an app gets to quit (default 60) |
| `DEPLOYS_SPEED_CPUS`, `DEPLOYS_SPEED_LOAD`, `DEPLOYS_SPEED_MAX`, `DEPLOYS_SPEED_IDLE`, `DEPLOYS_SPEED_DIR` | `deploys speed`: the number of cores and the load to assume (tests), the longest stretch of rounds one job start runs (default 3000 s), the wait after a round with nothing to do (default 30 s), and the workers' folder (set by the round) |
| `DEPLOYS_SPEED_JOB_SECONDS`, `DEPLOYS_SPEED_ROUND_SECONDS`, `DEPLOYS_SPEED_POLL` | `deploys speed`: hard limits for one job (default 600 s) and one round (default 900 s), which take precedence over `jobSeconds` and `roundSeconds` in `speed.json`; and the seconds between checks while waiting for a job (default 1, lower in tests) |
| `DEPLOYS_KEEP_CLAUDE_CONFIG` | `1`: keep the `CLAUDE_CONFIG_DIR` of the environment instead of the saved Claude account chosen with `deploys prs claude use` ([PRS.md](PRS.md#several-claude-accounts)) |
| `DEPLOYS_PRS_SHARD` | set by `deploys speed` with `DEPLOYS_PRS_REPO`: `k/n`, the worker takes only its share of that repo's pull requests, so several workers resolve conflicts in one repo side by side |
| `DEPLOYS_PRS_CLONE_WAIT` | seconds `deploys prs` waits for the first clone of a repo before it goes on with the others and leaves the clone in the background (default 120) |
| `DEPLOYS_PRS_FORCE` | `1`: `deploys prs run` runs even while speed mode is on (its rounds otherwise do this work, and a plain run stops with a note) |
| `DEPLOYS_PRS_EVERY`, `DEPLOYS_PRS_TIMEOUT` | `deploys prs`: seconds between scheduled runs (default 300) and the most a conflict fix by Claude may take (default 1800); docs/PRS.md |
| `DEPLOYS_GITLAB_HOSTS` | self-managed GitLab hosts (docs/GITLAB.md) |
| `GH_HOST` | `gh`'s own variable: a GitHub Enterprise Server instead of github.com; wins over `deploys github host` |
| `DEPLOYS_HTTP_TRACE` | `1`: one line per call to a platform on stderr (method, path without query, status, time; no header, no body); `--debug` sets it |
| `DEPLOYS_TABLE_FIT` | `1`: tables are cut to `COLUMNS` even when the output is no terminal (for tests) |
| `DEPLOYS_QUIET`, `DEPLOYS_DEBUG` | what the global `--quiet` and `--debug` set: only the result; the trace of the calls |
| `DEPLOYS_PARALLEL` | how many platform or git host reads run at once in a list (default 8, at most 32; 3 while GitHub's budget is under 1000) |
| `DEPLOYS_REPOS_PARALLEL` | how many repos `deploys repos` looks at at once (default 6) |
| `DEPLOYS_REPOS_IDLE_MIN` | minutes a linked worktree must be unused before `deploys repos sync` removes it (default 1440) |
| `DEPLOYS_REPOS_NO_GH`, `DEPLOYS_REPOS_NO_LSOF` | `1`: `deploys repos` asks no `gh` for merged pull requests / no `lsof` for processes inside a worktree |
| `DEPLOYS_COMPLETION_REFRESH` | hours after which Tab completion reads the project names again in the background (default 24; `0` never) |
| `DEPLOYS_HOOK_ENV` | `minimal`: a `hooks.d` script gets only the basics of your environment (see "Hooks" below) |
| `DEPLOYS_HOOK_KEEP` | names of variables a `hooks.d` script gets anyway, space or comma separated |
| `DEPLOYS_HTTP_TIMEOUT` | seconds one try of a platform call may take (default 60); `--http-timeout` sets it |
| `DEPLOYS_RETRIES` | how often a platform call is asked again after a rate limit, a 5xx or no answer (0 to 5, default 2); a start that may have arrived is never sent again; `--retries` sets it |
| `HTTP_DEADLINE` | seconds one platform call may take in all, tries and waits included (default 120) |
| `DEPLOYS_CLOUDFLARE_PER_PAGE` | page size of the Cloudflare project list (default 10) |
| `DEPLOYS_ANTHROPIC_API_KEY` | the key for `deploys ai`, before `ANTHROPIC_API_KEY` and the keychain |
| `DEPLOYS_ANTHROPIC_API` | the base address of the Anthropic API for `deploys ai` (default `https://api.anthropic.com/v1`); it must be `https`, because it receives your key |
| `DEPLOYS_VERCEL_USD_PER_MIN`, `DEPLOYS_RENDER_USD_PER_MIN` | build-minute prices for `simulate` and `ledger` |
| `DEPLOYS_AGENT_AUTHORS`, `DEPLOYS_AGENT_LABELS`, `DEPLOYS_AGENT_BRANCHES` | who counts as an agent in `cost-per-pr --by-author` and in the [digest](../integrations/digest/README.md): logins and co-authors (`*` and `?` allowed), labels, branch prefixes; each replaces its built-in list |
| `DEPLOYS_SAVINGS_TTL` | seconds `simulate` and `ledger` reuse the pushes and builds they read (default 3600, `0` reads again) |
| `DEPLOYS_TIMEOUT` | the older name of `DEPLOYS_CLI_TIMEOUT`, used where that is not set |
| `DEPLOYS_LOG_MAX_BYTES` | size past which a job log is renamed to `.1` (default 1 MB); runs from launchd rotate by themselves, others with `DEPLOYS_LOG_ROTATE=1` |
| `DEPLOYS_CLI_TIMEOUT` | seconds a `gh api` or `vercel api` call may take (default 90; `0` no limit; three times that for `gh pr create`, `merge` and the like; `glab api` follows `DEPLOYS_GITLAB_TIMEOUT`). The Vercel CLI asks `DEPLOYS_VERCEL_TIMEOUT` first (default 60), then this one |
| `DEPLOYS_MAX_CONCURRENT` | at most this many builds of one `deploy-changed` run at once, over all platforms (`--max-concurrent` wins; else the number in `~/.config/deploys/max-concurrent`, which the scheduled job reads too; `0` none) |
| `DEPLOYS_MAX_CONCURRENT_WAIT` | seconds `deploy-changed` waits for a free place under that cap before it skips a project (default 1800) |
| `DEPLOYS_PROVIDER_TIMEOUT` | seconds one provider may take to list its projects for `changed`, `plan` and the app (default 600; `0` no limit); after that it is named as unreadable and the others still count |
| `DEPLOYS_CONFIRM_TIMEOUT` | seconds the question before a live change waits for an answer on the terminal (default: no limit); after that the answer is "no" and nothing is changed |
| `DEPLOYS_JOURNAL_STRICT` | `1`: when a line cannot be written to the history (full disk, read-only file), the command stops with an error instead of a warning, for setups that must keep a complete record |
| `DEPLOYS_VERCEL_TIMEOUT` | seconds one `vercel` call may take (default 60; falls back to `DEPLOYS_CLI_TIMEOUT` when that is set) |
| `DEPLOYS_VERCEL_REST` | `1` sends Vercel calls straight to `api.vercel.com` with the token (keychain or `VERCEL_TOKEN`) instead of through the `vercel` CLI: no Node start per call. Needs `curl` and a token; without them the CLI is used. Without the `vercel` CLI this is what happens anyway (no Node needed for lists, deploys, rollback, logs and costs); `0` turns it off |
| `DEPLOYS_VERCEL_TEAM` | the Vercel team id, if the token sees several teams |
| `DEPLOYS_AMPLIFY_PROFILE` | the aws CLI profile for Amplify |
| `DEPLOYS_AMPLIFY_REGIONS` | AWS regions to look in for Amplify apps, like `eu-central-1,us-east-1` (else `deploys amplify regions`, else the one region of `AWS_REGION` or the profile) |
| `DEPLOYS_CLOUDFLARE_TOGGLE` | `1`: Cloudflare deploys switch push-builds on for the start ([providers/cloudflare.md](providers/cloudflare.md)) |
| `DEPLOYS_COOLIFY_ALLOW_HTTP` | `1`: the Coolify token may go to a plain `http://` instance that is not this machine |
| `DEPLOYS_COOLIFY_CACERT` | the CA file of a Coolify instance with its own certificate authority (else what `coolify set-url --cacert` kept; [ENTERPRISE.md](ENTERPRISE.md#own-ca-and-proxy)) |
| `DEPLOYS_ALLOW_HTTP` | `1`: API calls may use a plain `http://` address that is not this machine (they are `https` only otherwise; a typo in an API address must not send a key unencrypted) |
| `DEPLOYS_NETLIFY_POLLS` | how often a Netlify start looks for its new build (default 15) |
| `<NAME>_CMD` | a command that prints a key, asked after the variable `<NAME>` and before the keychain (`RENDER_API_KEY_CMD='op read op://vault/render/key'`; 1Password, pass, Vault, a company tool). First line of its output, 20 s limit. For CI and for Macs where the keychain is off limits. Started from the MCP server, VS Code or Raycast, `deploys` gets only an allowlist of their environment: name what the command needs in `DEPLOYS_PASS_ENV` (`OP_SERVICE_ACCOUNT_TOKEN`, `VAULT_ADDR,VAULT_TOKEN`) |
| `DEPLOYS_NOTIFY_CMD` | your own command for notifications (ntfy, a webhook through `curl`, `notify-send` on Linux): the text is on its stdin and in `DEPLOYS_MESSAGE`, 20 s limit. `deploy-changed` sends one at its end when it started something and nobody watches the terminal (the scheduled job) |
| `DEPLOYS_CODEX` | the Codex CLI `deploys codex` runs (default `codex` on the PATH) |
| `DEPLOYS_CODEX_MODEL` | a model for `codex exec --model` in `deploys codex` (default: what Codex is set to) |
| `DEPLOYS_CODEX_TIMEOUT` | seconds one Codex run of `deploys codex` may take (1800) |
| `DEPLOYS_CODEX_FILES` | from this many files on, the first scan reads a repo folder by folder (1500) |
| `DEPLOYS_CI_GRACE` | seconds a young commit without any check counts as "CI not started yet" for `--when-green` (default 90; [SAFE-DEPLOY.md](SAFE-DEPLOY.md)) |
| `DEPLOYS_CI_IGNORE` | a regex for check names that do not count for `--when-green` (an optional check that is always red) |
| `DEPLOYS_NO_JOURNAL` | `1`: a start from the terminal writes no journal line (tests, containers) |
| `DEPLOYS_CALLER` | `app`: set by the Mac app when it runs `deploys`; the terminal journal line is skipped because the app writes its own (do not set it in scripts: you would lose the journal entry) |
| `DEPLOYS_LIB` | `1`: `source deploys` only loads the functions and runs nothing (what `providers/hook.sh` and the tests do) |
| `DEPLOYS_TARGET` | set for `hooks.d` scripts: `production` or `preview` |
| `DEPLOYS_HOOK_TIMEOUT` | seconds one `hooks.d` script may run (default 300; `0` no limit; see "Hooks" below) |
| `DEPLOYS_SYSTEMD` | `1`: on Linux the scheduled jobs become systemd user timers (needed only for the first one) |
| `DEPLOYS_STATE_AUTO` | `off`: a deploy from the terminal and a merged autofix PR add no line to the project's memory (`deploys state`, [STATE.md](STATE.md)) |
| `DEPLOYS_ACCOUNTS_HINT` | `off`: the Claude Code plugin hands no account list to a session at its start (as the plugin option `accounts_hint`) |
| `DEPLOYS_STATE_HINT` | `off`: the Claude Code plugin hands no project memory to a session at its start (as the plugin option `state_hint`) |
| `DEPLOYS_STATE_LINES` | how many lines of the project memory the plugin hands to a session at its start (default 40) |
| `DEPLOYS_KEY_MAX_AGE_DAYS` | `deploys doctor --text` warns when a key in the keychain was saved longer ago than this (default 180; `0` turns it off) |
| `DEPLOYS_LOG_ROTATE` | `1`: rotate the job log of this run (the jobs from `schedule`, `guard schedule` and `autofix schedule` set it; `DEPLOYS_LOG_MAX_BYTES` is the size) |
| `DEPLOYS_NET_PROBE` | address `verify` asks before a rollback when no check got any answer: no answer there means this Mac is offline and nothing is rolled back (default `http://captive.apple.com`) |
| `DEPLOYS_FOLLOW_EVERY` | seconds between two reads of `logs --follow` (default 5) |
| `DEPLOYS_STRIP_ESC` | `1`: cut colors and control characters out of build logs also on a pipe or into a file (for text that goes into a ticket) |
| `DEPLOYS_AUTOFIX_ENGINE` | where autofix runs: `local` (default, the `claude` CLI on this Mac) or `cloud` (the routine); wins over `~/.config/deploys/autofix-engine` ([AUTOFIX.md](AUTOFIX.md)) |
| `DEPLOYS_ROUTINE_API` | where autofix hand-overs go (default Anthropic's routines API; https only, it receives your token) |
| `DEPLOYS_ROUTINE_BETA` | the `anthropic-beta` header of those calls (default `experimental-cc-routine-2026-04-01`); set it when Anthropic renames the beta and autofix answers with an API error ([AUTOFIX.md](AUTOFIX.md)) |
| `DEPLOYS_SCAN_FOREGROUND` | `1`: `scan start` and `check start` run in the foreground instead of a background process, so a CI job ends after the scan ([SCAN.md](SCAN.md)) |
| `PAGER` | on a terminal, `history`, `timeline`, `journal export`, `journal report` and `config` go through this pager (default `less -FRX`: what fits on the screen stays on it). `PAGER=cat` or `PAGER=` turns it off; a pipe and `--json` are never paged |
| `DEPLOYS_TEAM_REFRESH` | `1`: read the shared files from GitHub again whatever the cache's age (as `team refresh`; the age is `DEPLOYS_TEAM_TTL`) |
| `DEPLOYS_LAUNCH_DIR` | another folder for the launchd job files (default `~/Library/LaunchAgents`; for tests and sandboxed accounts) |
| `NO_COLOR` | no color |
| `--color=always`, `--color=never`, `--color=auto`, `--no-color` | on the command line, anywhere; the last one wins and beats `NO_COLOR` and `CLICOLOR_FORCE` (`auto` clears both: a terminal gets color, a pipe does not) |
| `--plain` | on the command line, anywhere | tables as tab-separated lines: no header row, no padding, no color, and no summary line under `changed`, `status` and `idle`. For scripts (`deploys changed --plain \| cut -f2`); not `--no-header`, which `hook add` uses for an HTTP header |

**Budget brake.** `budget.json` (`deploys budget set 50`) holds dollars a month of Vercel build
charges. Before `deploy-changed --yes` starts anything it adds this month's charges up to yesterday
(`deploys costs`) and the plan's estimate for the run; over the budget it stops unless
`--force "why"`, and the reason goes to the journal. When the charges cannot be read (no Vercel,
billing down) it warns and goes ahead; with a strict budget (`deploys budget set <usd> --strict`) it
stops instead. Render has no billing API, so its month-to-date charges are not in the sum (the plan's
estimate counts Render builds with a known price). `deploys costs --json` names days it could not read (`missingDays`) and
sums per month (`months`).

`DEPLOYS_NOW` (the time the window rules read) counts only with `DEPLOYS_TESTING=1`: it is for tests. The same holds for `DEPLOYS_TEST_TODAY` (the UTC day `costs` and the budget count from). `DEPLOYS_DISK_BG=1` lets a test start the disk runs in the background, which tests otherwise leave out.

`deploys hooks install` puts a small `pre-push` into the repo's hooks folder (git's own, or
`core.hooksPath`). A `pre-push` that was there is kept as `pre-push.local` and runs first; its
"no" still stops the push. `deploys hooks uninstall` puts it back. With Husky it prints the line
to add to `.husky/pre-push` instead; with lefthook, pre-commit or simple-git-hooks the lines for their own config. The check itself reads GitHub remotes only.

`deploys hooks install --global --yes` puts the check into git's template folder (`init.templateDir`; when you have none,
`<config>/git-template` is set), so every repo you clone or `git init` from then on has it. Repos that are already there
stay as they are: run `git init` in one (a hook it has is kept), or `deploys hooks install <repo>`. It does not use a
global `core.hooksPath`, which would switch off every repo's own hooks; when you have one set, nothing is installed.
`uninstall --global` takes it out again.

`window.json` may name a time zone: `{"tz":"Europe/Berlin","deny":[…]}`. `deploys window` warns
about keys and times it does not understand. A rule over midnight (`"from":"22:00","to":"06:00"`)
belongs to the day it starts.

## Rules

`rules.json` in the config folder (the app's rule editor writes it) says "when … then …" for the
daily deploy:

```json
{"rules":[{"name":"docs ship by themselves","enabled":true,
           "when":{"projects":["vercel/*"],"paths":["docs/**","*.md"],"onlyPaths":true,"ciGreen":true},
           "then":"deploy"},
          {"name":"api waits a day","when":{"projects":["render/api"],"minAgeHours":24},"then":"hold"}]}
```

Every condition given must hold. `projects` are `<platform>/<name>` (`*` matches any part).
`paths` are globs (`**` any folders, `*` within one; without `/` the file name anywhere);
`onlyPaths: true` means every changed file matches, otherwise one is enough. The changed files are
read from GitHub (under 300 files), GitLab or Bitbucket. `labels`: a pull request of the head commit has one (GitHub and GitLab;
Bitbucket has none). When the files or labels cannot be read, a `hold` rule that asks for them holds and says so
("changed files could not be read"); a `deploy` or `notify` rule does not match then. `minAgeHours`: the oldest
waiting commit is that old; `minAgeDays` is the same in days. `minCommits` and `minPRs`: at least
that many commits or pull requests wait (collect first, then ship). Conditions are AND: `{"minAgeDays":3,"minPRs":200}`
means three days and 200 PRs; for "50 commits or 3 days" write two rules. `ciGreen`: CI of the head is green or has no checks.

The first enabled rule that matches a project decides: `hold` leaves it out of `deploy-changed`
and `plan` (named, counted as skipped); `deploy` is what `deploy-changed --by-rules` starts (the
deploy window and the budget still count); `notify` only shows in `rules check`. A `deploy` rule
without a condition is ignored. `deploys rules check [--json]` shows each rule against each
waiting project: `[{rule, index, project, platform, name, matched, action, unmet}]`.

Per-project overrides tune one project without a second rule: `"overrides": {"vercel/docs": {"minAgeHours": 1, "skip": ["api waits a day"]}}`.
The key is `<platform>/<name>` (`*` matches any part; every match applies, in file order). A number or flag the rule already has
(`minAgeHours`, `minAgeDays`, `minCommits`, `minPRs`, `ciGreen`, `onlyPaths`, `paths`, `labels`) is replaced for that project, with the same type only;
an override never adds a condition. `skip` lists rule names that do not apply to the project.

## New JSON fields

- `deploys domains --json`: `complete` (false when a host could not be listed: its domains are missing from the list). `deploys phone-feed --refresh` keeps the older domains part then, and its savings are null (not $0) while no saving has a price. The `actions` part (daily, from `deploys actions-audit --json --exit-zero`) carries only counts and repo names: workflows with `permissions: write-all`, actions not pinned to a commit, the worst 10 repos; unreadable repos are counted, never guessed.
- the `details` of a project (an internal call `<owner/repo> <live sha> [<branch>]`): `secrets` (`[{file, line, kind}]`, lines
  added in the diff that look like a key or a password assignment; the value is never printed),
  `lockfiles` (`[{file, additions, deletions}]`), `unverified` (commits without a verified
  signature) and per commit `verified` / `verification`.
- `deploys autofix status --json`: `summary` `{handedOver, opened, merged, redeployed}`.
- `deploys costs --json`: `missingDays`, `months`. `services` (cost per kind of service over the window) and `newServices` (billed, but not in the older half of the days read). Shown only; nothing is capped or blocked.
- `deploys doctor`: `githubRateLimit` `{remaining, limit, resetAt}` (null without a GitHub login).
- The journal: lines the CLI writes carry `prevHash`, the SHA-256 of the line before as it stands in the file, its newline included (a CR before the newline is part of the line, so a rewrite with other line endings shows as a change).
- The journal, after `deploy --wait`: when the end is seen (live, failed or cancelled), a second line follows the "Started …" one, with `seconds` (the time the deploy took), `deployId`, `sha` and `followUp:true` (not counted as another deploy). A `--timeout` writes none.
- The journal, while another run holds its lock: the entry waits in `journal.jsonl.pending` and is added by the next entry or the next `deploys journal …` command, so two lines never link to the same one.
- `deploys schedule status --json`: `{at, args, scheduled, pathMissing, skipped, every, named, last}` (`every` is the interval job, `named` the named daily jobs).
- `deploys autofix --preview --only <platform> <project> --json`: `{project, platform, repo, deployId,
  sha, routine, prompt, payload, masked_log, class, reason}`. The routine id only, never its token;
  nothing is sent or recorded. Without perl (no masking) it stops.
- `deploys autofix status --json`: per fire `class` (`env`, `auth`, `quota`, `outage`, `dependency`,
  `code`, `unknown`) and `reason` (the masked log line that says so); `null` for older fires.
- `deploys triggers --json`: build entries carry `minutes` and `usd` (minutes × your price per minute
  from `deploys price`; `null` when either is unknown).
  An entry `{kind: "unchecked", where, detail}` means that place could not be read, so it is not
  known to be quiet. It is listed only when the same place also failed on the run before; when three
  in four reads or more fail, the check waits 20 s (`DEPLOYS_TRIGGERS_RETRY_S`), reads again and, still failing, gives one entry
  `{kind: "retry", where: "all", detail}` in place of the "unchecked" ones.
- `deploys team add` takes `https://github.com/owner/repo(.git)` and `git@github.com:owner/repo.git` too.
- `deploys verify <p> --json` when nothing was checked (exit 3, after the newest deploy was looked for): `{project, checked:false, reason}` with `reason` `watch-timeout`, `unreachable`, `not-live`, `no-address`, `network` (this Mac is offline) or `script` (`--script` could not run). With `--blank-check`, `--console` or `--script` the answer also holds `page`, `console` or `script`.
- `deploys verify <p> --json`: `checks` `[{url, codes, healthy}]`, one per check asked. `url` and
  `codes` stay those of the first failing check (else the first).

- `deploys <p> autodeploy-on … --dry-run` is passed on only to a provider whose meta says
  `"onDryRun": true`; an older provider file would ignore the flag and really turn auto-deploy on,
  so `deploys` stops with an error instead.
- `deploys logs <p> --runtime`: the running service's log, for providers with `"runtimeLogs": true`
  (masked like build logs); others say so.
- `lib/http.sh`: `HTTP_HEADERS=<file>` keeps the response headers; a body `@<file>` is read from it.

## Checks, groups and observers in deploy-center.json

- `projects.<name>.checks`: `["/health", {"path": "/api/ping", "expect": "2xx"}]`. Without `--path`,
  `deploys verify` asks each of them (three times, as before); one failing fails the check. Only
  HTTP paths: a shared file never names a command that runs on your Mac.
- `groups.<name>` may be `{"order": ["api", "web"], "checks": true, "stopOnFail": true}`. With
  `checks`, `deploys deploy <group>` runs `deploys verify <member> --no-rollback` once each member
  is live (the last one too); with `stopOnFail` a failed check stops the rest of the group. A
  group as a plain list works as before.
- `observers` may hold `{"login": "a-login", "until": "2026-12-31"}`: an observer until that day
  ends (UTC); a full ISO time counts to the second. A date that cannot be read keeps the observer.

## On a server or in CI

- `RENDER_API_KEY` takes the place of the keychain; each other provider has its own variable
  (README-CLI.md lists them).
- `VERCEL_TOKEN` is read by the Vercel CLI instead of `vercel login`. Install the CLI in the
  runner (`npm i -g vercel`): without it Vercel is not "ready" and is left out.
- `GH_TOKEN` for `gh`. Without it no branch head is known, and nothing counts as changed.
- `DEPLOYS_CONFIG`: a folder with your `vercel-repos.json`. Keep it between runs (a cache step):
  without it no Vercel project is deployable.

See [examples/](../examples/) for a daily deploy from GitHub Actions.

## Profiles: a second account

Two Vercel teams, or two Render accounts: `DEPLOYS_PROFILE=<name>` (letters, digits, `-`, `_`) gives the CLI a second
set of accounts.

```bash
DEPLOYS_PROFILE=work deploys render set-key < key.txt
DEPLOYS_PROFILE=work deploys changed
```

- Config, caches, locks and settings are in `<config>/profiles/<name>/` (platforms on or off, `vercel-team`, windows ...).
- Keys of the platforms are keychain items of their own, `deploy-center-<platform>@<name>`. There is no fallback to the
  default key: a missing key is missing.
- A key in the environment (`RENDER_API_KEY`, `VERCEL_TOKEN` ...) still comes first, so unset the ones of your other account.
- Logins of other tools are not separated: without a token, Vercel uses the `vercel` CLI's login (set the team per profile
  with `deploys vercel team <id>`). The Anthropic key, routine tokens and `gh` stay shared.
- Background jobs exist once per Mac: turning one on with a profile set makes it run with that profile.
- The Mac and iPhone apps use the default profile.

## Settings

Settings live in `~/.config/deploys/` (or `$DEPLOYS_CONFIG`):

- `vercel-repos.json`: which repo and branch each Vercel project deploys from. Written when
  auto-deploy is turned off. Keep it: it is the only record of where a disconnected project came from.
- `vercel-team`: the team id, detected automatically (empty for a personal account).
- `vercel-slug`: the team's (or your user's) name in dashboard addresses, read once and kept with the team id it belongs to.
- `providers.json`: which providers are on, once changed with `deploys providers`.
- `window.json`: when deploys are closed ([SAFE-DEPLOY.md](SAFE-DEPLOY.md)).
- `overrides.json`, `readonly`: this Mac's team settings ([TEAM.md](TEAM.md)).

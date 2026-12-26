# The iPhone app: data flow, network and what stays on the device

For a data protection officer, an IT department or a security review: what the iPhone and iPad app of Deploy Center sends,
to whom, what it keeps on the device, how long, and what a company network has to allow. The plain-language model of the
whole product is [SECURITY-MODEL.md](SECURITY-MODEL.md); a template for the GDPR records is
[PRIVACY-ENTERPRISE.md](PRIVACY-ENTERPRISE.md).

Short version: the app talks to three API hosts with the keys you typed in, and, only with the optional
[Mac remote control](REMOTE.md), to your own Mac (iCloud Keychain and your own network or Tailscale). There is no server of
ours, no account, no analytics, no crash reporting service and no push service. `ios/Tests/check-hosts.py` and
`ios/Tests/check-gates.py` hold that in the code: a new host or an API call missing from the tables below fails the checks.

## Data flow

| Source | Target | Data | Purpose | Protection |
|---|---|---|---|---|
| iPhone app | Vercel API (`api.vercel.com`) | your Vercel key; project, deployment and env-name requests | the list, history, build logs, deploy, cancel, rollback | TLS (App Transport Security, no exceptions), key in the `Authorization` header only |
| iPhone app | Render API (`api.render.com`) | your Render key; service and deploy requests | the same for Render | as above |
| iPhone app | GitHub API (`api.github.com`) | your GitHub token; commit, compare, pull request and check requests | what is waiting, CI state | as above |
| Mac (Deploy Center) | iPhone, through iCloud Keychain or a QR code | the keys you chose to hand over | setting up the phone | iCloud Keychain end-to-end encryption; the QR code is not encrypted ([SECURITY.md](../SECURITY.md#iphone-link)) |
| Mac | iPhone, through iCloud Keychain (the link item) | a small snapshot: projects, states, team rules, how busy the Mac is (level and number of waiting checks) | the Mac's view on the phone | as above; only known fields are decoded (`shared/PhoneLink.swift`) |
| iPhone app | your Mac, through iCloud Keychain (remote control) | commands signed by the phone's device key, and the Mac's answers | [remote control](REMOTE.md), optional | iCloud Keychain end-to-end encryption; signed |
| iPhone app | your Mac, over your own network or Tailscale | the Mac's screen as pictures, taps and typed text back; the Wake-on-LAN packet (UDP 9 and 7) | seeing the Mac screen, waking the Mac | screen: TLS 1.3 to exactly the Mac's certificate; the wake packet carries no command |
| iPhone app | widgets, Live Activities (App Group) | a snapshot of project names and states, and how busy the Mac is | Home and Lock Screen | on the device only, `snapshot.json` in the App Group, left out of backups |
| iPhone app | iOS (local notifications, Spotlight, Siri, Handoff) | project names, states, the project key | notifications, search, shortcuts | on the device; see below |
| iPhone app | Safari / your browser, or a Safari view inside the app (previews, pull requests) | a link you tapped (dashboard, domain, preview, status page, help) | opening a page | the app does not fetch these pages itself; the Safari view has its own data, apart from the app's |

Nothing goes to Deploy Center, to Anthropic or to any other party from the phone.

## API calls

Every call the app makes. `{}` stands for an id, a repo or a commit. Calls that change something (POST, PATCH) run only
after a tap and Face ID (or the device code); `ios/Tests/check-security.py` checks that every one of them sits behind
`authenticate(`, and `ios/Tests/check-gates.py` checks that this table and the code agree.

| Method | Host | Path | What | Asks first |
|---|---|---|---|---|
| `GET` | api.vercel.com | `/v2/user` | who the key belongs to | - |
| `GET` | api.vercel.com | `/v2/teams` | your role in the chosen team and its plan, when you test the key | - |
| `GET` | api.vercel.com | `/v2/teams/{}` | the team's name | - |
| `GET` | api.vercel.com | `/v10/projects` | the projects | - |
| `GET` | api.vercel.com | `/v9/projects/{}` | the live production deployment | - |
| `GET` | api.vercel.com | `/v1/projects/{}/rolling-release` | whether a Rolling Release is active, and its percentage | - |
| `GET` | api.vercel.com | `/v10/projects/{}/env` | names of env variables (`decrypt=false`, never values) | - |
| `GET` | api.vercel.com | `/v6/deployments` | deployments and history | - |
| `GET` | api.vercel.com | `/v13/deployments/{}` | one deployment's state | - |
| `GET` | api.vercel.com | `/v3/deployments/{}/events` | the build log (masked before it is shown or kept) | - |
| `POST` | api.vercel.com | `/v13/deployments` | start a production deploy | tap, confirmation and Face ID |
| `PATCH` | api.vercel.com | `/v12/deployments/{}/cancel` | cancel a running build | tap, confirmation and Face ID |
| `POST` | api.vercel.com | `/v1/projects/{}/rollback/{}` | roll back to an earlier deployment | tap, confirmation and Face ID |
| `POST` | api.vercel.com | `/v1/projects/{}/rolling-release/approve-stage` | approve the next stage of a Rolling Release | tap, confirmation and Face ID |
| `GET` | api.render.com | `/owners` | the workspace names | - |
| `GET` | api.render.com | `/services` | the services | - |
| `GET` | api.render.com | `/services/{}` | one service | - |
| `GET` | api.render.com | `/services/{}/env-vars` | names of env variables (values are not shown or kept) | - |
| `GET` | api.render.com | `/services/{}/deploys` | deploys and history | - |
| `GET` | api.render.com | `/services/{}/deploys/{}` | one deploy's state | - |
| `GET` | api.render.com | `/logs` | build and app log of one deploy | - |
| `POST` | api.render.com | `/services/{}/deploys` | start a deploy | tap, confirmation and Face ID |
| `POST` | api.render.com | `/services/{}/deploys/{}/cancel` | cancel a running deploy | tap, confirmation and Face ID |
| `POST` | api.render.com | `/services/{}/rollback` | roll back | tap, confirmation and Face ID |
| `POST` | api.render.com | `/services/{}/{}` | suspend, resume or restart a service | tap, confirmation and Face ID |
| `PATCH` | api.render.com | `/services/{}` | turn auto-deploy off or on | tap and Face ID |
| `GET` | api.github.com | `/user` | who the token belongs to | - |
| `GET` | api.github.com | `/rate_limit` | how much of the hourly limit is left | - |
| `GET` | api.github.com | `/user/teams` | your teams, for the approvals list | - |
| `GET` | api.github.com | `/repos/{}/pulls/{}/files` | the files of a pull request waiting for you, for its change class | - |
| `GET` | api.github.com | `/user/orgs` | the organizations the token sees, to name the one a repository needs | - |
| `GET` | api.github.com | `/repos/{}/commits/{}` | the newest commit of the branch | - |
| `GET` | api.github.com | `/repos/{}/compare/{}...{}` | the commits waiting since the live one | - |
| `GET` | api.github.com | `/repos/{}/commits/{}/pulls` | the pull request of a commit | - |
| `GET` | api.github.com | `/repos/{}/pulls` | open pull requests of the branch | - |
| `GET` | api.github.com | `/repos/{}/dependabot/alerts` | how many critical and high alerts are open (only counted), while the search has `is:vulnerable` | - |
| `GET` | api.github.com | `/repos/{}/tags` | which tags are on the newest commit, when a project is opened | - |
| `GET` | api.github.com | `/repos/{}/git/ref/tags/{}` | whether such a tag is annotated or lightweight | - |
| `GET` | api.github.com | `/repos/{}/git/tags/{}` | whether GitHub verifies the tag's signature | - |
| `GET` | api.github.com | `/repos/{}/secret-scanning/alerts` | how many secret scanning alerts are open (only counted, secrets asked to be hidden), while the search has `is:vulnerable` | - |
| `GET` | api.github.com | `/repos/{}/code-scanning/alerts` | how many code scanning alerts are open (only counted), while the search has `is:vulnerable` | - |
| `GET` | api.github.com | `/repos/{}/releases/tags/{}` | the digests of that release's files | - |
| `GET` | api.github.com | `/repos/{}/attestations/{}` | whether such a file is attested | - |
| `GET` | api.github.com | `/repos/{}` | whether the repo can be read, when it shows no team file | - |
| `GET` | api.github.com | `/repos/{}/contents/{}` | the repo's deploy-center.json (in the project's folder, else at the root): team rules checked before a deploy, runbook, monitoring and incident links, severities | - |
| `GET` | api.github.com | `/repos/{}/commits/{}/check-runs` | CI checks | - |
| `GET` | api.github.com | `/repos/{}/environments` | environments and their protection rules, on "Policy in force" | - |
| `GET` | api.github.com | `/repos/{}/deployments` | the newest deployments, to find those waiting for a review | - |
| `GET` | api.github.com | `/repos/{}/deployments/{}/statuses` | whether such a deployment waits for a review | - |
| `GET` | api.github.com | `/repos/{}/commits` | the newest commit of deploy-center.json, to say a change of the last 24 hours | - |
| `GET` | api.github.com | `/repos/{}/commits/{}/status` | commit statuses | - |
| `GET` | api.github.com | `/repos/{}/pulls/{}/reviews` | the reviews of the commit's pull requests, before a production deploy (approvals, changes requested) | - |
| `GET` | api.github.com | `/repos/{}/issues` | open issues that name the commit, for their deploy-approved-by: labels | - |
| `GET` | api.github.com | `/repos/{}/issues/{}/events` | who added a deploy-approved-by: label | - |
| `GET` | api.github.com | `/repos/{}/collaborators/{}/permission` | whether an approver may push (only they count) | - |
| `GET` | api.github.com | `/orgs/{}/members/{}` | whether a label's approver is a member (only with membersOnly) | - |
| `GET` | api.github.com | `/orgs/{}` | two-factor requirement and base permission, on "Organisation hygiene" | - |
| `GET` | api.github.com | `/orgs/{}/members` | how many members, owners and members without two factors (counted); who of the waiting authors is a member | - |
| `GET` | api.github.com | `/orgs/{}/teams/{}/members` | who is in a GitHub team, for the approvals list | - |
| `GET` | api.github.com | `/orgs/{}/outside_collaborators` | how many outside collaborators | - |
| `GET` | api.github.com | `/orgs/{}/installations` | how many GitHub Apps are installed, and how many see every repository | - |
| `GET` | api.github.com | `/repos/{}/branches/{}` | whether the production branch is protected, on "Repository protection" | - |
| `GET` | api.github.com | `/repos/{}/branches/{}/protection` | the classic protection rules | - |
| `GET` | api.github.com | `/repos/{}/rules/branches/{}` | the rulesets that apply | - |
| `GET` | api.github.com | `/repos/{}/keys` | how many deploy keys, their age and whether they can write | - |
| `GET` | api.github.com | `/repos/{}/hooks` | the webhooks' host names (addresses are not kept) | - |
| `GET` | api.vercel.com | `/v5/user/tokens/current` | whether the key is a team's or a personal one, and when it ends (key test) | - |
| `GET` | api.vercel.com | `/v3/events` | the newest account or team events, shown with secrets masked | - |
| `GET` | api.vercel.com | `/v3/teams/{}/members` | the team's members counted by role (no names kept) | - |

The organisation and repository reads need more than the recommended read-only key may have; then the page says
"not readable with this key". Nothing asks for a wider key.

So the full answer to "what can the app change at the hosts": start, cancel and roll back a deploy, suspend, resume and restart a
Render service, and switch Render's auto-deploy. It cannot create or delete projects, change env variables, domains,
members or keys, and it never creates a Vercel share link or a protection bypass.

How the app talks to them:

- One `URLSessionConfiguration.ephemeral` session: no cookie store, no URL cache on disk. No background URLSession (that
  would hand the data to a system daemon); background refresh uses `BGTaskScheduler` and the same session.
- User-Agent `DeployCenter-iOS/<version>`, no device model, no system version.
- A read (GET) that fails with a timeout or a lost connection is tried again up to three times; a write is never repeated
  by the app (it may already have started a build). `Retry-After` and GitHub's `x-ratelimit-reset` are respected.
- GitHub answers with an ETag are cached in memory only, so a repeated request costs no limit.
- Requests start only after the first key is saved: without a key the app makes no request at all.
- No IP literals, so the app works on IPv6-only networks. No certificate pinning: the hosts change certificates
  without notice, and a pinned app would stop working.

## Data on the iPhone

| What | Where | Protection | Removed |
|---|---|---|---|
| Your API keys | Keychain, service `app.deploycenter.ios` | `…ThisDeviceOnly` (not in iCloud, not in a backup); with `strictKeys` only while the device is unlocked | Settings → "Remove all keys from this device", deleting the app |
| The Mac's link (keys and snapshot handed over) | iCloud Keychain item of the Mac | end-to-end encrypted by Apple | on the Mac (turn the iPhone link off) |
| Last project list for a start without network | `last-projects.json` (Application Support) | until first unlock, left out of backups | replaced at each refresh; "Remove all keys" |
| Last failed build log of up to 8 projects, masked | `failed-logs.json` (Application Support) | until first unlock, left out of backups | oldest dropped; "Remove all keys" |
| Crash and hang reports iOS hands the app (kind, versions, stack; no free text), at most 10 | `crash-reports.json` (Application Support) | until first unlock, left out of backups | after 30 days; "Remove all keys"; leave the phone only with "Share reports" |
| Widget snapshot | `snapshot.json` (App Group) | until first unlock, left out of backups | replaced at each refresh |
| Number of pull requests waiting for your approval, and when it was read (no names) | `approvals.json` (App Group) | until first unlock | replaced at the next read; without a GitHub token; "Remove all keys" |
| Approvals list: the filter "only mine" and the clients you picked | `approvalsOnlyMine`, `approvalsMyClients` | app preferences | by you; "Remove all keys" |
| The deploy report you share | `deploy-report.pdf` | temporary folder, not in backups | replaced by the next report; iOS clears the folder |
| Deploy history (metadata such as who started each deploy, no log text), up to 300 projects | `history-cache.json` (before: `historyCache.v1`) | file in Application Support, out of backups | oldest dropped; after 30 days (7/30/90 in Settings, MDM retentionDays); "Remove all keys" |
| Names of environment variables per project (never a value), for offline | `envNameCache.v1` | app preferences | replaced at the next read; "Remove all keys" |
| Profile points per project and month (numbers only), up to 24 months | `profileHistory` | app preferences | oldest months dropped; "Remove all keys" |
| Notification inbox, at most 100 entries | `noteInbox` | app preferences | after 30 days; "Remove all keys" |
| Incidents (timeline, notes, impact, cause; masked), at most 50 | `incidents` | app preferences | the oldest ended first; "Remove all keys" |
| Which incidents were reminded about today | `incidentsReminded` | app preferences | last 100 |
| When a project was last rolled back from this iPhone, and to which commit (offers the postmortem template for a week) | `lastRollbacks` | app preferences | a week, at the next rollback |
| "I am on call" until | `onCallUntil` | app preferences | ends by itself |
| Client label per project (only on this iPhone) | `clientLabels` | app preferences | by you; "Remove all keys" |
| Clients that ask for Face ID first | `clientsFaceID` | app preferences | by you; "Remove all keys" |
| Wall display: screen stays on, and whether the offer was answered | `wallMode`, `wallModeOffered` | app preferences | until changed |
| Audit log of this iPhone (what was done here, incidents), hash-chained, masked | `audit-YYYY-MM.jsonl` (older versions: `audit.jsonl`); `audit.probe` for a moment, blanks only, to see whether the log can be written | Application Support, not in backups | kept; with 90 or 365 days chosen (or set by MDM), older monthly files go |
| Notes per project and their dates | `projectNotes`, `projectNotesAt` | app preferences | by you; "Remove all keys" |
| Mac remote control: the outbox and the commands you ran, favourites | `remoteLog`, `remoteShellHistory`, `remoteFavs` | app preferences | "Delete history", "Clear" in Data of this app, "Remove all keys" (favourites: deleting the app) |
| Followed builds | `followedRuns` | app preferences | when the build ends |
| Recent searches | `recentSearches` | app preferences | by you |
| Lock and privacy settings | `lockGraceMinutes`, `lockOnOpen`, `biometricsOnly`, `strictKeys`, `typeToConfirm`, `holdToConfirm`, `lastSeenRole` (to tell when the role changed), `roleLocal` (the "Look only" switch), `approvalNoteAt` (when pull requests waiting for your approval were last asked for a notification), `keyStrict.*` (whether a key was written with strict protection), `keyTestAttempts.*` (refused key tests), `keyHealth.expiry.*` and `keyExpiryNoted.*` (when a token ends and what was told), `maskNames`, `noSpotlight`, `maskIPs`, `historyRetentionDays`, `hideAuthors`, `noCommitCache` (commit texts are not written to this device), `alwaysCover`, `roleLocal`, `undoSeconds`, `idleLockMinutes`, `biometryStateHash`, `auditLogCommitTitles`, `auditRetentionDays`, `auditInstallID` (a random id; its hash names this device in an audit export), `screenshotHintAt`, `securityCheckLast` (the security check's lights at the last app update) | app preferences | deleting the app |
| Notification settings | `notify`, `backgroundWifiOnly`, `notifyFailuresOnly`, `notifyMutedProjects`, `focusFailuresOnlySince`, `focusMuteAllSince`, `focusPinnedOnlySince`, `noteFailureTimes`, `notesMutedUntil`, `quietOn`, `quietFrom`, `quietTo`, `quietWeekend`, `summaryOn`, `summaryTime`, `eveningOn`, `eveningTime`, `focusFailuresOnlySince`, `liveForForeignBuilds`, `badgeFailed`, `badgeApprovals`, `notesAskDeclined`, `enterpriseNotesOff` | app preferences | deleting the app |
| What was already notified (so nothing comes twice) | `failureReminded`, `staleNoted`, `queueNoted`, `feedNoted`, `causeMemo`, `lastChangeAt`, `lastSeenAt`, `healthSeenOutages`, `healthTrend` | app preferences | overwritten; "Remove all keys" |
| List settings | `costLine`, `listSort`, `swipeOff`, `recentDays`, `linksInApp`, `envSort`, `envGrouping`, `logWrap`, `logLineNumbers`, `logFontStep`, `logJumpToError`, `hintFeedback`, `badgeOff`, `resetTipsOnLaunch`, `groupByRepo`, `onlyChanged`, `collapsedRepos`, `rowDensity`, `pinnedProjects`, `snoozedProjects`, `todayCardDark`, `hapticsOff`, `showTips`, `showHealthCard`, `liveSectionCollapsed`, `autopilotCollapsed`, `insightsTipHidden`, `pullsHideBots`, `pullsOrder`, `autoHintDismissedCount` | app preferences | deleting the app |
| Key and limit health | `keyHealth.limits`, `accessReview.confirmedAt`, `keySavedAt.<host>`, `githubLimitUntil`, `keyRefusedNotedOn`, `leakedKeys` (host and fingerprint of keys you reported as known, never a key), `providerLoadedAt`, `keyHealth.reminderAt`, `keyHealth.expiry.` + host (when a token ends), `keyExpiryNoted.` + host (which reminder was given), `keyStrict.` + key (whether a key was saved under strict protection) | app preferences | with the key; "Remove all keys" |
| Setup and tour state | `setupPending`, `setupLaterNoted`, `demo`, `demoTourDone`, `demoTourOpened`, `demoTourLog`, `adminCardClosed`, `whatsNewSeen`, `ignoreLink`, `ignoreMacLink`, `usedQRCodes` (ids of the last 20 QR codes, no keys) | app preferences | deleting the app |
| Background and widget timing | `backgroundLastRun`, `widgetReloadAt` | app preferences | overwritten |
| Headphone talk settings | `talkLanguage`, `talkMusic`, `talkHeadsetMic` (language, music and microphone choice; no audio, no text) | app preferences | delete the app |
| Settings your company set (MDM) | `com.apple.configuration.managed` (read), `com.apple.feedback.managed` (written: problems with those settings and the result of the security check) | app preferences, set by iOS | with the MDM profile |

"Remove all keys" is Settings → "Remove all keys from this device": it also clears the list, the caches, the widget
snapshot, notifications and the notes. Settings stay until the app is deleted. "App preferences" is the app's own
UserDefaults file. iOS protects it with the app's default Data Protection class
(readable after the first unlock since the phone started). `scripts/check-device-data.py` checks that every key and file
the code uses is a row of this table.

What the App Group holds: only `snapshot.json` (project names, states, the next steps of a few builds), `approvals.json`
(a number and its time) and the widgets' filter. Widgets and Live Activities read it; they have no keys and make no requests.

### Backups and a new iPhone

An iCloud or Finder backup holds the app preferences. It holds no key (`ThisDeviceOnly`), no cached list, no build log
and no widget snapshot (all left out of backups). On a new iPhone from a backup you get your settings, notes and
notification inbox back, and enter or hand over your keys again (the Mac's iPhone link, a QR code or typing).

### Team data from the Mac (snapshot version 2)

The Mac app writes a small snapshot file for its widgets. Version 2 can carry an optional `team` block (role, freeze,
change window, on-call, budgets, approvals per waiting project, owners and cost centers, savings, hygiene score) and a
`widgetPolicy` (hide names, commits or costs). Readers of version 1 skip both blocks; a version-1 file reads as
`team == nil`. The file stays under 64 KB: projects are cut, the team block is kept.

- The iPhone fetches the team file itself (`deploy-center.json` in the project's folder, else at the root of the repo); that is the main way. The pairing item in the
  keychain carries keys only, never team data, and there is no iCloud container for the snapshot, so the Mac's team
  block is only a supplement.
- A team block older than one hour is not used. Without a fresh source the app refuses (fail closed), with the reason.
- When the Mac's rules and the iPhone's rules differ (different fetch times), the app shows the difference per project.
- `deploys policy rules <file>` prints the rules a team file gives each project; a test checks that the iPhone app
  reads the same file to the same rules.

## Local features: notifications, Live Activities, Siri, Spotlight, Handoff

- **Notifications** are local: the app schedules them itself after a background refresh. There is no push service and no
  device token; `registerForRemoteNotifications` is not in the code (`check-gates.py`). With "Unlock on open" or hidden
  names they carry no project name.
- **Live Activities** are started with `pushType: nil` and updated by the app; no push token leaves the phone.
- **Siri and Shortcuts** answer on the device from the app's data. iOS may process what you say to Siri; the app
  hands it nothing.
- **Spotlight**: the index lives on the device (not in iCloud) and holds the project name, the platform, the domain and
  a client label you set (not one that asks for Face ID),
  no commit text. Turn it off under Settings → Privacy (`noSpotlight`), or by MDM; hidden names remove it.
- **Handoff** and notification taps carry the project key only (`userInfo` = `project`), checked by `check-gates.py`.

## For IT: networks, VPN and device management

- **Firewall and proxy**: allow `api.vercel.com`, `api.render.com` and `api.github.com` over HTTPS (443). Links the person
  taps open in the browser (`vercel.com`, `dashboard.render.com`, `github.com`, status pages, `deploycenter.app`). The Mac
  side needs more hosts (the CLI, update check, opt-in hosts): see [SECURITY.md](../SECURITY.md); keep the rules apart.
- **TLS inspection**: a company proxy that re-signs TLS needs its root certificate installed and trusted on the device
  (by MDM). Without it the app shows a certificate error; it has no exception for it.
- **Per-app VPN**: the app uses the standard URL loading system, so a per-app VPN or an always-on VPN applies without
  anything special in the app.
- **DNS over HTTPS / TLS profiles** set by MDM apply as well; the app does its own DNS nowhere.
- **Wi-Fi and cellular**: the same requests go over both. The refresh in the background is up to iOS (Background App
  Refresh, Low Data Mode); a typical refresh of 20 projects is a few dozen requests and a few hundred kilobytes, a day of
  background refreshes well under 10 MB. Build logs are the large answers (up to a few MB) and load only when opened.
- **Managed Open In**: sharing uses the standard share sheet, so a "managed open in" restriction of your MDM applies to
  exported files and shared logs.
- **iCloud Keychain**: the Mac's iPhone link uses an iCloud Keychain item, end-to-end encrypted by Apple. A company that
  forbids iCloud Keychain on managed devices can hand keys over by QR code or have them typed in.
- **Data residency**: the app stores nothing outside the device. Where Vercel, Render and GitHub keep your project data is
  set in your accounts there; the app changes nothing about it.
- **Status pages and dashboards** are only opened in the browser when you tap them, never fetched by the app.
- **Captive portals and offline**: without a network the app shows its last list with its age and one offline banner,
  not an error per project. A Wi-Fi login page that answers instead of the API is named as such ("sign in to the Wi-Fi").
- **Guards on every call**: a redirect is followed only to the same host over HTTPS (the key never goes elsewhere), an
  answer over 8 MB is not read, only reads are tried again (with backoff and jitter, honouring `Retry-After`), a write never.
- **Network log**: the last 200 calls (host, method, the path with every id replaced, status, time, bytes; no header, no
  query, no body) are kept in memory only and go into the diagnosis text with calls per refresh and failures by kind (DNS,
  TLS, timeout, HTTP). "Remove all keys" empties it.
- **MDM limits**: `requestTimeoutSeconds` (10–120, for slow proxies), `minRefreshMinutes` (the shortest automatic
  refresh, to spare the team's API limit), `retentionDays` (how long the deploy history stays) and `maskIPs`.

The settings an MDM can set for the app (role, lock, hidden names, what may be done from the phone) are described in
`ios/Config/managed-app-config.xml`. Network trouble in a company network: [TROUBLESHOOTING.md](TROUBLESHOOTING.md#iphone-in-a-company-network).

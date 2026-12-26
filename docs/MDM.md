# Managed iPhones (MDM)

Deploy Center for iPhone reads a managed app configuration from your device management (Jamf, Intune, Kandji, Mosyle or any MDM that supports AppConfig). Your IT sets the rules once; every managed iPhone follows them. A managed value only tightens: it can turn the app lock on, never off, and it shortens the lock grace, never lengthens it. A value of the wrong type is ignored and named in the app's diagnostics, so a typo does not silently loosen a phone.

German: [MDM.de.md](MDM.de.md).

## Set it up

1. Distribute the app as a Custom App or from the App Store through Apple Business Manager (see [Distribution](#distribution)).
2. Import [ios/Config/managed-app-config.xml](../ios/Config/managed-app-config.xml) into the MDM console. It is the AppConfig Specfile format (appconfig.org) and gives a form for every key below, in English and German.
3. Or upload the values as a plist: [docs/examples/managed-app-config.plist](examples/managed-app-config.plist) is a strict starting point; remove what you do not need. Bundle ID: `app.deploycenter.ios`.
4. Each person still adds their own API keys on the phone. You can send a setup link (below) that fills in the Vercel team without a key.

In the consoles the configuration is called:

| MDM | Where |
| --- | --- |
| Jamf Pro | Mobile Device Apps › Deploy Center › App Configuration (paste the plist dict) |
| Microsoft Intune | Apps › App configuration policies › Managed devices (configuration designer, or XML from the plist) |
| Kandji | Library › App Store App › Deploy Center › Managed App Configuration |
| Mosyle | Management › App Configuration › Deploy Center |
| Others | Any MDM that sends `com.apple.configuration.managed` (AppConfig) |

Menu names change between versions of the consoles; the key is always the managed app configuration of the bundle ID above.

## Keys

| Key | Type | What it does |
| --- | --- | --- |
| `organizationName` | text | Shown as "Managed by …" in the settings and in refusals. |
| `supportURL` | text | An https:// or mailto: address of your IT, shown instead of the project's issue tracker. |
| `role` | text | viewer (look only), deployer or admin. Viewer hides deploy, rollback and cancel. |
| `requireAppLock` | true/false | Face ID or the passcode when the app opens; the person cannot turn it off. |
| `maxLockGraceMinutes` | number | 0 to 60. The person can choose shorter, not longer. |
| `biometricsOnly` | true/false | The device passcode does not confirm a deploy. |
| `strictKeyProtection` | true/false | Keys readable only while the device is unlocked (no background checks). |
| `typeToConfirm` | true/false | Before the app deploys, the project name (for several: their number) has to be typed. Not for a command sent to the Mac. |
| `allowDeployFromPhone` | true/false | false: the app only shows; rollbacks follow allowRollbackFromPhone. |
| `allowRollbackFromPhone` | true/false | false: no rollback from this device. |
| `allowSettingsExport` | true/false | false: the settings file cannot be shared (it never holds keys). |
| `allowDiagnosticsShare` | true/false | false: the masked diagnostics text cannot be shared. |
| `hideProjectNames` | true/false | Names are masked in the app, widgets and notifications. |
| `allowSpotlight` | true/false | false: projects stay out of Spotlight. |
| `allowMacLink` | true/false | false: keys are not taken from a Mac over iCloud Keychain. |
| `allowMacRemote` | true/false | false: the [Mac remote](REMOTE.md) is off: no commands to a Mac and no pairing. When it is on, a remote deploy or rollback follows the role, `allowDeployFromPhone`, `allowRollbackFromPhone`, `blockedProjects`, `freezeCalendar` and `workHours` as a direct one does, and is written to the audit log. It is sent only for a project this iPhone lists, so `allowedProviders`, `vercelTeamIds`, `renderOwnerIds` and the team rules apply to it too. |
| `allowDemoMode` | true/false | false: the demo mode with made-up projects is off. |
| `allowedProviders` | list | Any of vercel, render, github. Keys for others are not used. |
| `vercelTeamIds` | list | Only these team IDs are read (no personal projects). With exactly one, it is used while no team is entered: people type only their key. |
| `githubOrgs` | list | Only repositories of these owners are read. |
| `blockedProjects` | list | Names, or a prefix ending in * (shop-*). |
| `keyMaxAgeDays` | number | 1 to 3650. An older key is reported and named in the app. |
| `maxBulkDeploy` | number | 1 to 500, for "Go live" with several projects. |
| `undoWindowMinSeconds` | number | 0 to 30 before a deploy really starts. The person can choose longer. |
| `minimumAppVersion` | text | Like 1.2, 1.2.3 or 1.2.3 (45) with a build. An older app does not deploy or roll back and says to update (code `DC-P001`). |
| `notificationPreview` | text | none, counts or full. The stricter of this and the person's choice counts. |
| `githubFineGrainedOnly` | true/false | true: a classic GitHub token (ghp_) is refused; fine-grained tokens end and can be limited to read. |
| `allowLinkedKeys` | true/false | false: keys that came with the Mac link are not used; each device needs a key of its own. |
| `githubOAuthClientId` | text | The client ID of your organization's GitHub App or OAuth app (public, not a secret). Turns on the sign-in with a code. |
| `allowKeyEdit` | true/false | false: a key that is set on the device cannot be replaced there; deleting it stays possible, and a missing key can be entered. |
| `allowedEmailDomains` | list | Not in effect: the app reads no e-mail addresses from the hosts. Use `vercelTeamIds`, `renderOwnerIds` and `githubOrgs` to keep private accounts out. |
| `allowedLinkHosts` | list | The links of deploy-center.json (runbook, monitoring, incident tool, contact) may only point to these hosts (`example.com` or `*.example.com`); others are not shown. |
| `ticketBaseUrl` | text | A ticket key in a commit message (`OPS-123`) links to this https address with the key appended (Jira: `https://example.atlassian.net/browse/`; Linear works the same way). Without it the key is shown as text. |
| `changeBaseUrl` | text | A ServiceNow change number in a commit message (`CHG0012345`) links to this https address with the number appended. |
| `allowShareSheet` | true/false | Off: no share sheet for lists, logs or the review. |
| `allowWidgetsDetails` | true/false | Off: widgets show numbers only, no project names or commit texts. |
| `allowLiveActivities` | true/false | Off: no build on the lock screen or in the Dynamic Island. |
| `allowQRLink` | true/false | Off: keys are not taken from a Mac's QR code. |
| `renderOwnerIds` | list | Only these Render workspaces (tea-…), comma-separated. Empty: all. |
| `teamFileRepo` | text | owner/name of the one repo whose deploy-center.json holds the team rules for every project. |
| `auditRetentionDays` | number | 1 to 3650. The person can keep it longer, not shorter. |
| `auditLogLocked` | true/false | On: the audit log on the phone cannot be cleared. |
| `supportEmail` | text | Your IT's e-mail address, used when no support address is set. |
| `workHours` | text | Like mon-fri 08:00-18:00: production deploys from the phone only then. |
| `timeZone` | text | Like Europe/Berlin, for the work hours and the freeze calendar. Empty: UTC for freezes, the phone's for work hours. |
| `jailbreakPolicy` | text | warn (a banner) or block (no deploys) when the phone shows signs of a jailbreak. |
| `complianceProfile` | text | small, agency or regulated: "Policy in force" shows how many points of this profile the team file meets ([POLICY.md](POLICY.md)). Without it, all three are shown. Blocks nothing. |
| `minimumOSVersion` | text | Like 17.5. An older iOS does not deploy and says to update. |
| `screenshotProtection` | true/false | On: names and logs are covered while the screen is recorded or mirrored. |
| `managedPasteboard` | true/false | On: copies from the app expire after 2 minutes instead of up to 10 (not those made in the build log view: 10 minutes); set the iOS restriction for managed paste too. |
| `feedbackDisabled` | true/false | On: the app shows no link to send feedback to the project. |
| `allowedDeployTargets` | list | preview, production. Only preview: production deploys stay on the Mac. |
| `readOnlyProjects` | list | Names or patterns (shop-*, *-prod): shown, never deployed or rolled back from the phone. |
| `requireApprovals` | number | 0 to 5 approvals for a production deploy, at least; deploy-center.json can ask for more. |
| `freezeCalendar` | list | Spans like 2026-12-20/2027-01-02 or 2026-12-20T18:00/2027-01-02T08:00: no production deploys then. |
| `showCosts` | true/false | false: build costs, budgets and savings are not shown on the device. |
| `retentionDays` | number | 1 to 365: days the deploy history stays on the phone; older ones are deleted at start. Empty: 7/30/90 as the person chose, 30 by default. |
| `requestTimeoutSeconds` | number | 10 to 120: how long one request waits, for slow company proxies. Empty: 30. |
| `minRefreshMinutes` | number | 1 to 1440: the shortest automatic refresh when the app comes back, to spare the team's API limit. Pull to refresh still works. |
| `maskIPs` | true/false | On: shared build logs and error texts hide IPv4 and IPv6 addresses. The person cannot turn it off. |
| `reportRecipients` | list | E-mail addresses the shared deploy report is addressed to (at most 20). |
>
Lists can be a real list or one text with commas (some consoles have no list type). Patterns in `blockedProjects` and `readOnlyProjects` work like the roles in deploy-center.json: the exact name in any case, `shop-*` (starts with), `*-prod` (ends with) or `*` (all).

There is no key for an API key or token, on purpose (`githubOAuthClientId` is a public client ID, not a secret): every MDM admin can read every value, and many consoles store them unencrypted. Keys are typed on the phone and stay in its keychain (this device only). There is no `analyticsDisabled` key either: the app has no analytics, telemetry or crash upload to switch off.

What a person chose stays when it is stricter than the managed value. The settings show a managed switch greyed out with "Set by your organization"; the page "Managed settings" lists every key that is set.

## What the person sees

- Settings › Protection starts with "Managed by <organizationName>", which opens a page with every value you set (keys this version does not know are listed by name, wrong values with why). The same page links your `supportURL` or `supportEmail`, and Settings › About offers "Contact your IT" in place of the project's issue form.
- A switch you hold (`requireAppLock`, `biometricsOnly`, `hideProjectNames`) is shown on and greyed, with "Set by <organizationName>"; `maxLockGraceMinutes` shortens the wait before the lock.
- Above the project list: the most urgent policy code as a banner (a `block` code rests deploy and rollback until it is fixed), a freeze from `freezeCalendar` with its end, and signs of a jailbreak.
- Settings › Security check shows passcode, Face ID, the lock, strict protection, the age of the keys, the iOS version and signs of a jailbreak as a traffic light, and sends the list to you without names.
- The app reads a new configuration as soon as the MDM sends it: names hide, widgets and Spotlight follow, the banner and the feedback are new.

## The setup link

Instead of a key in AppConfig, send a link like `deploycenter://setup?v=1&providers=vercel,github&vercelTeam=team_acme&githubOrg=acme`. The iPhone asks first and names what it saves: only the Vercel team (hosts, organizations and team repos are checked against the managed configuration, not stored); another saved team is replaced only when you say so. Then it opens Settings, where each person adds their own keys. A link that carries anything that looks like a key (`token=`, a known key prefix, a long random value) is refused as a whole. On a managed phone a link cannot ask for more than the managed configuration allows. `deploys phone-setup-link` writes such links.

## Policy codes

The app checks the managed rules against the phone and shows the most urgent finding as a banner with what to do. "block" turns the deploy and rollback buttons off until it is fixed; "warn" only shows the banner. The codes go back to the MDM (below) and are stable, so your support can search for them.

| Code | Severity | Meaning |
| --- | --- | --- |
| `DC-P001` | block | app version below minimumAppVersion |
| `DC-P002` | block | iOS version below minimumOSVersion |
| `DC-P003` | warn | a key older than keyMaxAgeDays |
| `DC-P004` | block | no device passcode |
| `DC-P005` | warn or block (jailbreakPolicy) | signs of a jailbroken device |
| `DC-P006` | block | classic GitHub token while githubFineGrainedOnly is on |
| `DC-P007` | warn | a key for a provider that allowedProviders leaves out |
| `DC-P008` | warn | the audit log's chain is broken |
| `DC-P009` | warn | managed settings with wrong values |
| `DC-P010` | block | biometricsOnly without Face ID or Touch ID set up |
| `DC-P011` | warn | a key reaches a Vercel team or Render owner outside the allowed ones |
| `DC-P012` | warn | requireAppLock is on, the lock is not active yet |

## Feedback to the MDM

The app writes its state to `com.apple.feedback.managed` each time it comes to the front and when the configuration changes; most MDMs show it per device. Only state, never names, logins or keys:

| Field | Meaning |
| --- | --- |
| `appVersion`, `appBuild`, `versionOK` | The version, its build and whether they meet `minimumAppVersion` |
| `providersWithKey` | Which hosts have a key (vercel, render, github), not the key |
| `keyAgeDaysMax`, `keyTooOld` | Age of the oldest key, and whether it is older than `keyMaxAgeDays` |
| `keyEndsInDays` | Days until the soonest key stops working (GitHub fine-grained, Vercel) |
| `auditChainOK` | Whether the audit log's hash chain holds |
| `policyViolations` | The policy codes that apply now |
| `securityCheck` | The result of the security check: `green`, `yellow` or `red` |
| `securityFindings` | Which checks are not green (`passcode`, `biometrics`, `lock`, `strict`, `keys`, `os`, `integrity`), no texts |
| `configProblems`, `unknownKeys` | How many values were wrong, and keys this version does not know (names only) |
| `reportedAt` | When the app wrote it |

## Network

The app talks to three hosts only, all over HTTPS (TLS 1.2 or newer, no App Transport Security exceptions):

- `api.vercel.com`
- `api.render.com`
- `api.github.com`

With `githubOAuthClientId` set, the sign-in with a code also talks to `github.com` (`/login/device/code`, `/login/oauth/access_token`).

Allow these in a firewall or proxy. The iCloud link to a Mac uses the iCloud Keychain, which your Apple settings govern; turn it off with `allowMacLink`. A per-app VPN is not needed (the APIs are public), but works if your policy routes all managed apps through one. A TLS inspection proxy with its own certificate works when the device trusts that certificate; the app does not pin certificates, because the hosts change theirs without notice.

## Sharing and copying

With `allowShareSheet` off nothing is shared from the app. When sharing is on, set "Managed Open In" in your MDM so logs and lists can only be opened in managed apps. Copies from the app stay on this phone (no Universal Clipboard) and expire: logs, diagnostics and lists after 2 minutes; names, domains, SHAs and copies from the build log view after 10. `managedPasteboard` shortens them to 2 minutes (not those from the build log view), and the iOS restriction `requireManagedPasteboard` (with "Allow documents from managed sources in unmanaged destinations" off) keeps pastes inside managed apps.

## Distribution

Through Apple Business Manager: buy the free app in Apps and Books and assign it by device or user, or ask for it as a Custom App for your organization. Managed distribution lets the MDM install, update and remove the app and send the configuration above.

- **App Store app with volume purchase (VPP).** The usual way: in Apps and Books "buy" the free app for the number of licenses you need, sync the location token to your MDM and assign the app to devices (no Apple Account needed on the phone) or to Managed Apple Accounts. Updates come with the App Store; `minimumAppVersion` holds back an app that is too old.
- **Custom App.** Worth it only when your organization needs a build of its own (an own name, an own icon, settings fixed at build time). It is private to your Apple Business Manager organization, built from this repository (MIT), signed with your team and uploaded by you; you then also ship its updates. Most companies do not need it: the managed configuration above covers the settings.
- **TestFlight for a pilot group.** For a new version before everyone: a build you upload yourself (a Custom App) goes to TestFlight testers by e-mail or public link; testers need the TestFlight app and their own Apple Account, and a TestFlight build ends after 90 days. Managed configuration does not reach TestFlight builds on every MDM; test the policy keys with the App Store app on a test device.
- **Supported versions.** The app runs on iOS and iPadOS 18 and newer (the Xcode project's deployment target). A new major iOS raises the minimum at the earliest a year after its release; the release notes say so in advance. Set `minimumOSVersion` to ask for more.
- **Security updates.** Releases that fix something security-relevant are listed in a feed of their own: [deploycenter.app/security.xml](https://deploycenter.app/security.xml) (Atom). The app itself fetches nothing for it; subscribe in your feed reader or ticket system, then raise `minimumAppVersion`.
- **Team iPads on the wall (kiosk).** Supervise the iPad, assign the app and turn on Single App Mode for it (or let a person start Guided Access). The app then offers once to keep the screen on ("Wall display", also in Settings next to "I am on call"), only while it is in front and unlocked. Set `requireAppLock` off for such a device only if the room is closed, and `hideProjectNames` on if visitors pass by.

## When a phone leaves

- Removing the app through the MDM deletes the app and its files. Keychain items (the API keys) can stay on the device until it is erased. When a phone is handed over, erase it, or remove the keys in the app's settings first.
- Revoke the person's keys at the hosts in any case: Vercel › Account Settings › Tokens, Render › Account Settings › API Keys, GitHub › Settings › Developer settings › Personal access tokens.
- A lost phone: lock or erase it with the MDM or Find My, then revoke the keys as above. The app needs Face ID or the passcode for every deploy, so a locked phone does not deploy.

More on what the app stores: [SECURITY-MODEL.md](SECURITY-MODEL.md); every API call: [IPHONE-DATA.md](IPHONE-DATA.md); the order of the checks before a deploy: [POLICY.md](POLICY.md); keys in a company: [KEYS.md](KEYS.md).

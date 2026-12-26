# Data protection in a company (GDPR): templates for the iPhone app

For a company that hands the Deploy Center iPhone app to its staff: what personal data the app touches, who is
responsible for what, and templates for the records of processing (Art. 30 GDPR), a data protection impact assessment and
a deletion concept. These are starting points to adapt, not legal advice; your data protection officer decides.

The technical facts behind this page (hosts, API calls, every place data is kept on the device) are in
[IPHONE-DATA.md](IPHONE-DATA.md); for the Mac app and the CLI see [SECURITY-MODEL.md](SECURITY-MODEL.md).

## Who is responsible

- **Deploy Center (the project)** runs no server and receives no data from the app: no account, no telemetry, no crash
  reports of its own, no push service. It is neither controller nor processor for your use of the app.
- **Your company** is the controller when it has staff use the app for work: it decides the purpose (release work) and
  the means (which accounts, which devices, which MDM settings).
- **Vercel, Render and GitHub** process the project data in your accounts there. Your contracts with them (their data
  processing agreements) cover that; the app only reads and writes through their APIs with the keys you give it.
- **Apple** provides iOS, iCloud Keychain (end-to-end encrypted), Spotlight, Siri and the App Store. Crash reports Apple
  collects with the person's consent go to Apple and to the developer in anonymised form through App Store Connect; the
  app itself sends none.

## Personal data the app touches

| Data | Where it comes from | Shown | Kept on the device |
|---|---|---|---|
| Commit authors (names, logins) | GitHub, Vercel, Render | in the waiting commits and the history | in the history cache (metadata) |
| Commit messages (may name people or tickets) | GitHub, Vercel | in the waiting commits | not in the history cache; in delivered notifications only as the first line, if at all |
| Who started a deploy (login, name) | Vercel, Render | in the history | in the history cache |
| Email domains or addresses in build logs | the build log | in the log, masked where the mask catches them | the last failed log of up to 8 projects, masked |
| The person's own account name at each host | the key check | in Settings | key health (no key) |
| Notes the person types per project | the person | in the project | until deleted |

No location, contacts, photos, health data, identifiers for advertising or device identifiers are read or kept. The App
Store answer is "Data Not Collected" (`docs/APP-STORE.md`), and the privacy manifest `ios/App/PrivacyInfo.xcprivacy`
declares no tracking and no collected data; `ios/Tests/check-hosts.py` fails if that changes.

## Template: record of processing (Art. 30 GDPR)

| Field | Entry (adapt) |
|---|---|
| Name of the processing | Release management on mobile devices with Deploy Center |
| Controller | <your company, address, contact> |
| Data protection officer | <name, contact> |
| Purpose | Watching builds and deploys of the company's web projects; starting, cancelling and rolling back deploys on call |
| Legal basis | Art. 6(1)(f) GDPR (legitimate interest in running the company's services), for employees also Art. 88 GDPR with § 26 BDSG or the applicable national rule; a works agreement where one applies |
| Data subjects | Employees and contractors who commit code or deploy |
| Categories of data | Names and logins of commit authors and deployers, commit messages, times of deploys, build logs (masked) |
| Recipients | None from the app. The hosts (Vercel, Render, GitHub) as processors of the company under their own agreements |
| Transfers to third countries | Through the hosts the company chose (see below); none from the app |
| Retention | On the device: see the deletion concept below |
| Technical and organisational measures | Keys only on the device (`ThisDeviceOnly`), Face ID before every change, app lock, hidden names, no server, TLS only, MDM settings, audit log on the device ([IPHONE-DATA.md](IPHONE-DATA.md)) |

## Template: data protection impact assessment (short)

A DPIA is usually not mandatory for this processing (no large-scale monitoring, no special categories). If your company
does one anyway, these are the risks and measures to start from:

| Risk | Likelihood without measures | Measures in the app | Measures of the company |
|---|---|---|---|
| A lost phone shows project and author names | medium | app lock with Face ID, "Unlock on open" for notifications, hidden names, widgets redact when locked | MDM: require a device code, `requireAppLock`, `hideProjectNames` |
| A stolen key deploys or rolls back | low | keys `ThisDeviceOnly`, Face ID before every change, no key in backups, logs or exports | keys made only for the phone with the least rights, rotation, revoke on leaving |
| Use of the app to watch individual employees | low | no statistics per person by default; numbers per person only above a group size | works agreement; no evaluation per person |
| Data in an unmanaged app through sharing | medium | shared logs masked; export only after a tap | MDM "managed open in" |
| Transfer to a third country | depends on the hosts | the app talks to the three hosts only | contracts with the hosts (SCCs / Data Privacy Framework) |

## Hosts and where they are

The app sends data only to the hosts the person connected. In general (check the current terms of each):

| Host | Company seat | Note |
|---|---|---|
| Vercel | USA | data processing agreement and EU transfer terms in Vercel's legal pages |
| Render | USA | data processing agreement in Render's legal pages |
| GitHub | USA (Microsoft) | data protection agreement in GitHub's customer terms |

## Deletion concept

| Data | Kept for | Deleted by |
|---|---|---|
| Keys | until removed | Settings → "Remove all keys from this device", deleting the app, the MDM removing the app |
| Project list, widget snapshot | until the next refresh | replaced; "Remove all keys" |
| Deploy history (metadata) | the last entries of up to 300 projects | oldest dropped; "Remove all keys" |
| Last failed build logs (masked) | up to 8 projects | oldest dropped; "Remove all keys" |
| Notification inbox | 30 days, at most 100 entries | automatically; "Remove all keys" |
| Notes | until deleted | the person; "Hand the device back" |
| Settings | until the app is deleted | deleting the app |
| Mac side: journal, team journal, imported iPhone audit logs | as set on the Mac (`deploys journal`, `deploys audit`) | the Mac's owner |

Data subjects' rights: everything is on the person's own device, so access (Art. 15), erasure (Art. 17) and portability
(Art. 20) are in their hands: Settings shows the data and its size, "Hand the device back" erases it, and the settings export
writes a JSON file. Commit authors' data at the hosts is the company's to answer for there.

## Evaluations per person and the works council

Numbers per person (who deployed how often, who broke builds) can be read as performance monitoring. In Germany a works
council has a say in technical systems suited to monitor behaviour or performance (§ 87(1) no. 6 BetrVG), whether or not
anyone means to. Deploy Center therefore shows team numbers, not ranking lists, and keeps evaluations per person off by
default. Before turning them on in a company, involve the works council; a works agreement can name what is evaluated and
who sees it. On the Mac, `deploys digest --by-owner --min-group 5` (or `DEPLOYS_MIN_GROUP=5`) shows only the totals
while fewer than five owners are named, so no number points at one person.

## Masking email and IP addresses

Texts that leave the Mac (a build log for Claude, the evidence folder, `deploys audit list`) are masked: keys always,
email addresses always (`[email]`, except GitHub no-reply addresses and `git@`). IP addresses are masked as well with
`DEPLOYS_MASK_IPS=1` (IPv4 and IPv6 as `[ip]`), for a company that counts them as personal data. The test fixture
`ios/Tests/fixtures/pii-in.txt` shows what is caught.

## Screenshots and support

For tickets and slides use demo mode (Settings → Demo mode): it shows made-up projects and sends nothing. A diagnostics
text names no key and no login. Masking of build logs is a help, not a guarantee: read a log before you share it.

## Contact

Questions about the app itself: the contact in the [privacy policy](https://deploycenter.app/privacy.html). Questions
about a company's use of the app go to that company's data protection officer; the MDM setting `supportURL` shows the
company's own help page in the app.

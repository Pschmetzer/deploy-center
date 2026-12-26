# Security questionnaire: short answers for a purchasing or security team

The questions a vendor security review (CAIQ-lite, SIG-lite or a company's own sheet) usually asks, answered for the
Deploy Center iPhone app and, where it differs, for the Mac app and the CLI. Copy the answers you need; the linked pages
hold the details. Deploy Center is open source (MIT), so every answer can be checked in the code.

## Company and product

| Question | Answer |
|---|---|
| What is it? | A Mac app, a bash CLI and an iPhone/iPad app to see and start deploys on Vercel, Render and other hosts, with the person's own keys |
| Hosted service? | No. There is no server of ours, no account and no tenant; everything runs on the person's devices |
| Source code | Public on GitHub, MIT licence |
| Certifications | None. Deploy Center is a tool, not a service; see [COMPLIANCE.md](COMPLIANCE.md) for how it helps with your controls |
| Sub-processors | None. The hosts you connect (Vercel, Render, GitHub) are your own suppliers |

## Data

| Question | Answer |
|---|---|
| What data does the vendor receive? | None. No telemetry, analytics, crash reporting or push service ([IPHONE-DATA.md](IPHONE-DATA.md)) |
| Where is customer data stored? | Only on the person's devices; the hosts keep your project data in your accounts there |
| Personal data processed | Names and logins of commit authors and deployers, commit messages, on the device only ([PRIVACY-ENTERPRISE.md](PRIVACY-ENTERPRISE.md)) |
| Encryption in transit | TLS to the hosts' APIs, App Transport Security without exceptions |
| Encryption at rest | iOS Data Protection; keys in the keychain (`…ThisDeviceOnly`), caches protected until first unlock and left out of backups |
| Data retention and deletion | [PRIVACY-ENTERPRISE.md](PRIVACY-ENTERPRISE.md#deletion-concept) |
| Data residency | The app keeps nothing outside the device; the hosts' regions are set in your accounts |

## Access and authentication

| Question | Answer |
|---|---|
| How do users authenticate? | With the hosts' own API keys or tokens, made by each person; single sign-on and MFA are the hosts' (their SAML/SSO applies to those keys) |
| Privileged actions | Deploy, cancel and rollback need a tap, a confirmation and Face ID or the device code on the phone |
| Roles | Team config (`deploy-center.json`) with approvals and observers; on managed phones a role set by MDM (viewer, deployer, admin) |
| Session handling | No session with us. The app can lock itself with Face ID after a set time |
| Key storage | Keychain only; never in logs, exports, the journal or a command line |

## Application security

| Question | Answer |
|---|---|
| Secure development | Every change through a pull request; automated checks for hosts, Face ID before writes, keys on the device, no log of secrets (`ios/Tests/check-*.py`), lint and tests ([CONTRIBUTING.md](../CONTRIBUTING.md)) |
| Third-party components in the iPhone app | None; only Apple's frameworks (below). `ios/Tests/check-deps.py` fails on a package |
| Penetration tests | None commissioned. The threat model and the hosts it talks to are in [SECURITY.md](../SECURITY.md) |
| Vulnerability reporting | A private security advisory on GitHub ([SECURITY.md](../SECURITY.md#report-a-problem)). Aim: a first answer within 7 days, a fix in a new release as soon as one is ready; disclosure after the fix, or after 90 days |
| Security fixes visible? | Changelog lines for security fixes start with `Security:` |
| Certificate pinning | No: the hosts change certificates without notice; TLS is validated by iOS |
| Mobile device management | Managed App Configuration (`ios/Config/managed-app-config.xml`), per-app VPN, managed open-in work as usual |

## Software bill of materials (iPhone app)

No third-party libraries, no Swift packages, no CocoaPods or Carthage. The app and its widgets link only Apple's
frameworks: `ActivityKit`, `AppIntents`, `AVFoundation` (camera for the QR code; microphone and voice of Talk), `MediaPlayer` (the headphone button), `NaturalLanguage` (which voice reads a text), `Speech` (speech to text, on the device where iOS can do the language there, else by Apple), `BackgroundTasks`, `CFNetwork` (only whether a proxy is set, for the diagnosis), `Charts` (draws the deploy history chart), `CoreImage` (draws a QR code), `CoreSpotlight`,
`Combine` (observes changes in the groups column), `CommonCrypto` (derives the key of a password-locked QR code), `CoreTransferable` (shares a log as a file), `CryptoKit`, `Foundation`, `GameController` (is a hardware keyboard connected), `LocalAuthentication` (Face ID), `MetricKit` (crash reports that stay on the iPhone), `Network` (network
state), `os` (logging without secrets), `SafariServices` (opens a preview inside the app), `Security` (keychain), `SwiftUI`, `TipKit`, `UIKit`, `UniformTypeIdentifiers`,
`UserNotifications`, `WidgetKit`. `ios/Tests/check-deps.py` holds this list and the code together.

## Build

The iPhone app is built with Xcode from `ios/DeployCenter.xcodeproj`: iOS 18.0 and later, Swift language mode 5, user
script sandboxing on, no build phase that downloads anything. The same sources and the same Xcode version give the same
code; App Store builds are signed by Apple's distribution process, so their bytes differ from a local build. The Mac app's
release builds are notarized and can be verified ([integrations/VERIFY.md](../integrations/VERIFY.md)).

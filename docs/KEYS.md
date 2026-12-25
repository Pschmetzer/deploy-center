# Keys and tokens

How Deploy Center holds the API keys of Vercel, Render and GitHub on a Mac and an iPhone, which permissions to give
them, how to rotate and revoke them, and what a company sets up. German: [KEYS.de.md](KEYS.de.md).

The short version: **one key per device**, **read-only where the host allows it**, **an end date**, and **revoke the
old key once the new one works**.

On the iPhone the screens are under *Settings → Limits and keys → Key care*: the keys with where they came from and a
fingerprint, *Copy inventory*, *Share end dates*, the access review, a name for a new key, the guided rotation,
*This key might be known* and the checklist to hand a device in. The sign-in with a code, the warnings at each end-date
step, the SSO link and the MDM keys below (except `allowLinkedKeys` and `allowKeyEdit`) are in the app's logic and its
tests (`KeyPolicy.swift`, `DeviceFlow.swift`, `GitHubSSO.swift`, `ManagedConfig.swift`) and come to the screens in a
later version.

## Where keys live

- **Mac**: in the login keychain (`deploys <host> set-key` reads it from the clipboard or standard input, never from
  the command line), or in an environment variable. `deploys keys` lists where each key comes from and how old it is,
  never the value.
- **Linux, a server**: in an environment variable, or printed by a command of yours (`RENDER_API_KEY_CMD='op read …'`),
  which is the better way. With `DEPLOYS_KEY_STORE=file` `set-key` keeps them in `~/.config/deploys/keys/`, plain text in
  files only you can read; `deploys key-store` lists the names.
- **iPhone**: in the app's own keychain group, "this device only", so a key never leaves the phone, not even in a
  backup. With *Strict protection* it is readable only while the phone is unlocked. Widgets read no key: the App Group
  holds the snapshot of the list only.
- Never: in the settings file, the diagnostics, the audit log, a notification, or a file you import. The iPhone app has no document type, so no file can bring a key in, and it does not take keys over
  AirDrop. Keys are personal: do not pass yours on to a colleague; each person creates their own.
- The clipboard: `pbpaste | deploys <host> set-key` on the Mac does not clear it, and the iPhone clears it only after
  a key was saved. Copy something else afterwards, or clear the clipboard yourself.
- The key of the Mac link (iCloud Keychain, or the QR code of the Mac) is *borrowed*: the same key on two devices.
  The iPhone app says so and recommends a key of its own, so a lost phone is revoked without stopping the Mac. A
  company can forbid borrowed keys (`allowLinkedKeys = false`).

## Permissions to tick

The iPhone app reads and starts deploys on Vercel and Render; from GitHub it only reads. Give it exactly this:

| Host | Permission |
| --- | --- |
| github | Contents: read |
| github | Pull requests: read |
| github | Checks: read |
| github | Commit statuses: read |
| github | Metadata: read |
| github | Actions: read |
| github | Deployments: read |
| vercel | Scope: the team (not Full Account) |
| vercel | Expiration: 90 days |
| render | One key per device (Render keys have no scopes) |

`scripts/check-token-scopes.py` checks that this table and the app's copy (`ios/App/KeyPolicy.swift`) agree.

- **GitHub**: prefer a *fine-grained* token (`github_pat_…`): it ends, it is limited to the repositories you pick and
  to read. A *classic* token (`ghp_…`) with the `repo` scope can change every repository it reaches; the app says so.
  A company can allow fine-grained tokens only (`githubFineGrainedOnly = true`).
- **Vercel**: a token is team-wide. Vercel has no token for previews only and another for production: whoever holds a
  team token can deploy every project of the team. Keep production in its own team if that matters.
- **Render**: an API key has the rights of the person who made it, in every workspace. Make one per device, so each
  can be revoked on its own.

### Where the token pages are

- GitHub: your picture → Settings → Developer settings → Personal access tokens → Fine-grained tokens.
- Vercel: your picture → Account Settings → Tokens.
- Render: your picture → Account Settings → API Keys.

Name a new token so you know later which device uses it. The iPhone app suggests one, like
`deploy-center-iphone-2026-12`: the kind of device and the month, never the device's or your name.

## End dates and warnings

- GitHub tells the end of a fine-grained token in every answer; Vercel in `expiresAt`. Under *Limits and keys* the app
  shows when a GitHub token ends and can remind you 7 days before; warnings 14, 7 and 1 day before, once per step,
  are prepared.
- Render keys do not end. The app counts the days since you saved the key and recommends a new one after 90 days
  (`keyMaxAgeDays` is read, but the screens still use 90).
- *Share end dates* makes a calendar file (`.ics`) with one all-day event per key that ends and an alarm a week
  before, for a team calendar. It names the host and the kind, never the key.

## Rotation

The app leads through it, step by step, and remembers where you are:

1. Create the new key at the host (the app opens the token page).
2. Paste it in Settings and tap *Test the keys*. The guide goes on only when a new key is saved and you confirm that
   the test passed, so you never lock yourself out.
3. Revoke the old key at the host.

The guide keeps fingerprints only, never a key, and shows the old one replaced by the new one. A fingerprint is the first 12 characters of
the key's SHA-256: enough to tell keys apart, not enough to find one.

## When a key may be known

Tap *This key might be known*: the app deletes the key on the device and opens the host's token page to
revoke it. Then create a new one.

GitHub scans public repositories for tokens. If it finds yours, it revokes it and sends you an email: create a new
token and look for where the old one was written (a commit, a log, a screenshot). Vercel and Render do the same for
some partners' scans; treat their email the same way.

## Sign in to GitHub with a code

Instead of copying a token, the iPhone app can sign in to GitHub with a short code (the *device flow*): it shows a
code, you enter it on github.com, and the token comes straight into the keychain. This is the only time the app talks
to github.com itself, and only to `/login/device/code` and `/login/oauth/access_token` (`ios/Tests/check-hosts.py`).

It needs the client ID of a GitHub App or OAuth app. A client ID is public, not a secret. A company uses its own
(`githubOAuthClientId`): best a GitHub App with read-only permissions as in the table above, which the organization
approves once. Without one the sign-in with a code is not offered.

Why not a GitHub App installation with short-lived tokens? Those tokens are made with the app's private key, which
would need a server. Deploy Center has none. And signing out does not revoke a token through the API, because that
needs the app's secret: revoke it on GitHub under Settings → Applications.

## Single sign-on (SAML)

- **GitHub**: a token must be *authorized* for every organization that uses SAML single sign-on, once, after it was
  created. Until then GitHub answers 403 with the page to do it (header `X-GitHub-SSO`); the app shows the link, and
  only when it is a github.com page. A list that left organizations out says how many.
- **Vercel**: a team with enforced SAML needs a token created after you signed in with SSO. An older token is refused
  with `saml_required`; the app says so.
- An SSO session in the browser is not an API token: signing in with SSO does not let the app in, and signing out of
  SSO does not stop a token. What stops a token is revoking it, or the person leaving the organization at the host.

## Access review

Every 90 days the app asks you to look at the list of keys (host, kind, age, end, where it came from, fingerprint)
and confirm it; confirming sets a reminder for the next review. On the Mac, `deploys keys review` follows the same rule and
`deploys keys confirm --yes` records it. *Copy inventory* gives the list as text for the IT. This is the evidence an
auditor asks for under SOC 2 CC6.2 and CC6.3 and ISO 27001 A.5.18.

## For auditors: SOC 2 CC6.1

Logical access to the hosts goes through personal API keys only. Deploy Center has no account system and no server of
its own, so it adds no new identity: the hosts' own users, roles and SSO decide who may do what.

| Control | How |
| --- | --- |
| Keys stored protected | Keychain, this device only; optional strict protection; never in files, logs or backups |
| Least privilege | Read-only GitHub tokens; fine-grained only can be enforced; the app names a classic token with write scopes |
| Ending and rotation | End dates read and warned; maximum age by MDM; guided rotation tested before it replaces |
| Revocation | One key per device; borrowed keys can be forbidden; *This key might be known* |
| Review | Access review every 90 days, confirmed on the device, inventory for the IT |
| Evidence | Audit log in the Mac journal's format, chained by SHA-256 (`deploys audit`) |

## When someone leaves

1. Remove them from the Vercel team, the Render workspace and the GitHub organization. Their tokens stop working
   there at once, whatever device holds them.
2. Have them hand in the company phone: *Key care → Hand in this device* is the checklist to tick, and *Remove all
   keys from this device* in Settings deletes the keys.
3. Revoke tokens that were made for shared machines (a CI, a Mac mini) and that they created.

## For the IT (MDM keys)

The screens enforce `allowLinkedKeys` and `allowKeyEdit`. The other keys are read and checked, but not every screen
enforces them yet (see the top of this page): also use the hosts' own settings (token expiry, team roles, SSO).

| Key | Effect |
| --- | --- |
| `keyMaxAgeDays` | Recommend a new key after this many days |
| `strictKeyProtection` | Keys readable only while the phone is unlocked |
| `githubFineGrainedOnly` | Refuse classic GitHub tokens |
| `allowLinkedKeys` | `false`: no keys borrowed from the Mac link |
| `githubOAuthClientId` | Your GitHub App's client ID for the sign-in with a code |
| `allowKeyEdit` | `false`: a set key cannot be replaced; deleting and entering a missing one stay possible |

The app reports back (managed app feedback) which hosts have a key, the oldest key's age and the soonest end in days,
never a key, a login or a name. A key itself is never set by MDM: every MDM admin could read it.

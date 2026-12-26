# Releasing the Mac app and the CLI (maintainer)

How a version goes from `main` to the people who use it: the signed and notarized app on GitHub, the update in
Sparkle, the Homebrew cask and formula, the CLI tarball. The iPhone app has its own page: [APP-STORE.md](APP-STORE.md).
The commands that do the work are `scripts/bump.sh` and `release.sh`; this page says what they need, in which order,
and what to do when a step fails. Checking a release as a user: [integrations/VERIFY.md](../integrations/VERIFY.md).

## Once per Mac

| What | How |
| --- | --- |
| Developer ID certificate | A "Developer ID Application" certificate in the login keychain (Xcode → Settings → Accounts → Manage Certificates). `security find-identity -v -p codesigning` lists it. |
| Notarization profile | `xcrun notarytool store-credentials deploy-center` with an app-specific password or an App Store Connect API key. Only the profile name goes into the release, never the password. |
| Sparkle signing key | `"$(scripts/sparkle.sh)/bin/generate_keys --account deploy-center"` once; the private key stays in the login keychain. Its public half is `PUBLIC_ED_KEY` in `build.sh`, and every release checks that the built app carries that one. |
| `.release.env` | Not tracked, `chmod 600`. `DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"` and `NOTARY_PROFILE=deploy-center`; optional `SPARKLE_ACCOUNT`, `RELEASE_REPO`, `TAP_DIR`, `NOTARY_DEADLINE`. If `DEVELOPER_ID` is not set there, `release.sh` reads `~/.config/deploys/signing-identity`, the file `build.sh` reads; a difference between the two is said. |
| `gh` | Logged in with the rights to create releases in the repo and pull requests in the Homebrew tap. |

## Each release

1. **Everything green on `main`.** `scripts/ci-local.sh` (CI does not run on GitHub here).
2. **Version.** `scripts/bump.sh patch` (or `minor`, `major`, `x.y.z`) sets `VERSION` and turns `## Unreleased` in
   `CHANGELOG.md` into the new version. For a minor or major release, first rewrite the "New in X.Y" pill in
   `site/index.html` and `site/de/index.html`; the script stops while it names another version. Add-ons (`integrations/mcp`, `integrations/vscode`, the Claude Code plugin)
   have their own version: `./release.sh --check-addons` says which changed without a new one. Commit and merge.
3. **Look first.** `./release.sh --publish --dry-run` runs the checks and prints what would be built, tagged and
   uploaded.
4. **Build, notarize, publish.** `./release.sh --publish`. It builds the universal app with the widgets, has Apple
   notarize it (the first answer can take an hour), staples the ticket and zips it into `dist/`. Then it makes the
   GitHub release as a draft with the zip, the CLI tarball and `checksums.txt`, downloads them again and compares
   every byte, unpacks the zip, quarantines it as a browser would and asks Gatekeeper; only then is the release made
   public. Before building it runs `scripts/precheck.sh` and every test suite (`tests/all.sh`). Just before making the
   release public it pushes the tag `v<version>` as an annotated tag, signed when git has a signing key
   (`git config user.signingkey`); without one it says so and the tag is annotated only. Apple's notarization log is kept as `dist/notarization-<version>.json`, also when it accepted.
5. **Appcast.** `release.sh` signs the zip for Sparkle and writes `site/appcast.xml` (the minimum macOS comes from
   the app in the zip). It prints the commands for an `appcast-<version>` pull request; installed copies see the update
   once that is merged and the website is published (see below; `./release.sh --publish --open-prs` opens that pull request and the tap's
   itself; it merges nothing). The feed carries the `### Highlights` of the notes (without that section the first ten bullets)
   and a link to the full notes, not the whole list; `scripts/appcast.py --appcast site/appcast.xml --short-notes` shortens
   entries already in the feed.
6. **Homebrew.** It writes `Casks/deploy-center.rb` and `Formula/deploys.rb` into a clone of the tap and prints the
   commands for the pull request there. Nothing is pushed by itself.
7. **Check.** `python3 -I scripts/check-release.py` (VERSION, website and appcast agree), then the three checks of
   [VERIFY.md](../integrations/VERIFY.md) on the downloaded zip.
8. **Command list.** `git fetch --tags && python3 scripts/command-versions.py` adds the new release to docs/COMMAND-VERSIONS.md.

## Publishing the website without GitHub Actions

`.github/workflows/pages.yml` runs only after the CI workflow, so with Actions off nothing publishes `site/`, the
appcast or the docs. `scripts/publish-site.sh` is the local way:

```bash
scripts/publish-site.sh          # build and check a fresh copy of origin/main; publishes nothing
scripts/publish-site.sh --yes    # the same, then push the built site/ to the gh-pages branch
```

It refuses while `v$(cat VERSION)` is not released (the home page would announce a version nobody can download) and
while any site check fails. Once, before the first `--yes`, set Settings, Pages, Build and deployment to
"Deploy from a branch", `gh-pages`, `/`. GitHub says branch publishing also runs on Actions, so whether it publishes
with Actions disabled is **untested**; if it does not, the built folder can go to any static host. IndexNow is not
pinged this way.

## Privacy check before an iPhone release

Before an App Store build of the iPhone app, answer these; a "yes" means a change in the same release:

1. Does the app keep a new kind of data (a new `UserDefaults` key, a new file)? Add it to the table in
   [IPHONE-DATA.md](IPHONE-DATA.md#data-on-the-iphone) and its German twin; `scripts/check-device-data.py` fails until then.
2. Does it call a new API path or host? The tables of [IPHONE-DATA.md](IPHONE-DATA.md#api-calls) (`ios/Tests/check-gates.py`)
   and `ios/Tests/check-hosts.py`; a new host also needs the privacy policy (`site/datenschutz.html`, `site/privacy.html`).
3. Does it use a new required-reason API (file timestamps, disk space, boot time, keyboards)? Add the reason to
   `ios/App/PrivacyInfo.xcprivacy` (`ios/Tests/check-privacy.py`).
4. Does anything leave the device that did not before? Then the App Store answer "Data Not Collected" ([APP-STORE.md](APP-STORE.md))
   and [PRIVACY-ENTERPRISE.md](PRIVACY-ENTERPRISE.md) need a look before the release, not after.
5. Is a new framework linked? `ios/Tests/check-deps.py` and the bill of materials in
   [SECURITY-QUESTIONNAIRE.md](SECURITY-QUESTIONNAIRE.md).

## Backing up and changing the Sparkle key

The private EdDSA key exists once: in the login keychain of the releasing Mac, account `deploy-center`. If that Mac is lost
and there is no copy, nobody can sign updates any more, and every installed app (which trusts only the public half) has to be
replaced by hand. So, once and again after every change of Mac:

- Export it: `"$(scripts/sparkle.sh)/bin/generate_keys" --account deploy-center -x deploy-center-sparkle.key`. The file is the key;
  keep it in a password manager or on an encrypted disk, never in the repo, never in a chat or a ticket. Import on another Mac with
  `generate_keys --account deploy-center -f deploy-center-sparkle.key`.
- Check that the copy matches: `generate_keys --account deploy-center -p` prints the public half, which must be `PUBLIC_ED_KEY` in `build.sh`.
- Changing the key is a release of its own: Sparkle accepts an update signed with a new key only when the app also carries the
  Developer ID team that signed it (the app pins the team). Ship one release signed with the old key that carries the new public
  key (`PUBLIC_ED_KEY`), then sign the following ones with the new key. Never change both in the same release.
  `release.sh` does not support that first release yet: it stops when the key in the keychain is not the one in `build.sh`. Until it does, a new
  key means replacing the app by hand once.

## The update settings in the app

`build.sh` writes `SUScheduledCheckInterval` (86400 seconds: one check a day) and `SUAllowsAutomaticUpdates` (true: the update
window offers to download in the background) into `Info.plist`; both were Sparkle's defaults and are now set where the behaviour can
be read and tested. Whether the app checks at all is the user's setting (Settings → General).

## The disk image

Next to the zip, `release.sh` builds `DeployCenter-<version>-universal.dmg` (`scripts/make-dmg.sh`): the app beside a link
to Applications, so it is not started from Downloads, where Sparkle cannot update it. It is signed, notarized and stapled,
and attached to the release also as `DeployCenter-universal.dmg`. The zip stays what Sparkle, Homebrew and the website use.
If the image fails, the release goes on without it.

## Debug symbols

`release.sh` keeps `dist/DeployCenter-<version>-dSYM.zip` (not uploaded). Keep it with the release: without it a crash
report of that version cannot be read. Unzip it, then:

```bash
atos -arch arm64 -o DeployCenter.dSYM/Contents/Resources/DWARF/DeployCenter -l <load address> <address>...
```

## Download addresses without a version

Every release carries the same zip a second time as `DeployCenter-universal.zip`: for scripts and for provisioning (MDM)
that need an address which does not change, `https://github.com/<owner>/<repo>/releases/latest/download/DeployCenter-universal.zip`.
`install.sh` of the release commit is attached with `install.sh.sha256` (`shasum -a 256 -c install.sh.sha256`), so `curl | sh` can be
pinned like the tarball. `build-info-<version>.json` (tool chain) and `notarization-<version>.json` (Apple's answer) are attached too.

## When Intel ends

Apple ends macOS on Intel with macOS 27. The app is built universal (`arm64` and `x86_64`, `build.sh`), and the Intel slice is
about half of the zip. The plan: the first release after macOS 27 comes out builds `arm64` only (`archs` in `build.sh`, the
`arm64 x86_64` check in `release.sh` and `scripts/verify-app.sh`); the feed's `minimumSystemVersion` stays as it is, and the last universal
release stays in the appcast for Intel Macs (Sparkle offers an Intel Mac only releases whose binary runs there, so keep that item
until nobody asks). Decide with the download numbers of the last universal release; write the decision here.

## Updates are full downloads

Sparkle can offer delta updates (only the changed bytes). This feed has none: `scripts/appcast.py` writes one full
zip per version and keeps the last ten (`--keep 10`), so every update downloads the whole app (about 16 MB). Deltas
would need Sparkle's `generate_appcast` with the old zips at hand on the releasing Mac; until then the full download
is the simple and safe choice.

## When a step fails

| What you see | What to do |
| --- | --- |
| "Still waiting for Apple" for a long time | Normal on the first submission of a new certificate. The script waits until `NOTARY_DEADLINE` (default 6h) is over, also while the network is down; if the network drops, run `./release.sh --publish` again: it resumes the same submission of the same commit instead of sending a new one. `xcrun notarytool history --keychain-profile deploy-center` shows what Apple has. |
| "Apple refused the app (Invalid)" | The log is printed. Usual causes: a binary without the Hardened Runtime, a helper signed without a timestamp, a debugging entitlement. Fix, then run again. |
| "is signed with com.apple.security.get-task-allow" | A debugging entitlement got into `build/app.entitlements` or the widgets' file. A release refuses it. |
| "does not pass Gatekeeper once quarantined" | The uploaded zip lost its ticket or seal on the way. The release stays a draft; `./release.sh --publish-only` uploads the zip in `dist/` again. |
| "the built app does not carry the Sparkle key" | `SPARKLE_PUBLIC_KEY` or `SPARKLE_FEED_URL` was set for a local update test. Unset them (release.sh ignores them, but a build from before may be in `build/`). |
| `sign_update failed` | The Sparkle key is not in this Mac's login keychain under `SPARKLE_ACCOUNT` (default `deploy-center`). |
| The upload failed half way | `./release.sh --publish-only` publishes the zip already in `dist/` without building again. |
| Published, but the appcast or the tap step failed | `./release.sh --finish` writes the appcast, cask and formula for the zip in `dist/` and changes nothing on GitHub. |
| The files of a public release must be replaced | `./release.sh --publish-only --force-republish`, only when you are sure: people may have downloaded the old ones. |

## The IndexNow key file is public

`site/4747785d1fcf908f9504c58a9a66de5a.txt` holds the IndexNow key. IndexNow requires the key to be served from the site so
that search engines can check it, so it is public on purpose and not a secret. `scripts/check-secrets.py` does not report it.
Do not reuse it for anything else.

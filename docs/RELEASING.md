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
| `.release.env` | Not tracked, `chmod 600` (start from `.release.env.example`). `DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"` and `NOTARY_PROFILE=deploy-center`; optional `SPARKLE_ACCOUNT`, `RELEASE_REPO`, `TAP_DIR`. |
| `gh` | Logged in with the rights to create releases in the repo and pull requests in the Homebrew tap. |

## Each release

1. **Everything green on `main`.** `scripts/ci-local.sh` (CI does not run on GitHub here).
2. **Version.** `scripts/bump.sh patch` (or `minor`, `major`, `x.y.z`) sets `VERSION` and turns `## Unreleased` in
   `CHANGELOG.md` into the new version. Add-ons (`integrations/mcp`, `integrations/vscode`, the Claude Code plugin)
   have their own version: `./release.sh --check-addons` says which changed without a new one. Commit and merge.
3. **Look first.** `./release.sh --publish --dry-run` runs the checks and prints what would be built, tagged and
   uploaded.
4. **Build, notarize, publish.** `./release.sh --publish`. It builds the universal app with the widgets, has Apple
   notarize it (the first answer can take an hour), staples the ticket and zips it into `dist/`. Then it makes the
   GitHub release as a draft with the zip, the CLI tarball and `checksums.txt`, downloads them again and compares
   every byte, unpacks the zip, quarantines it as a browser would and asks Gatekeeper; only then is the release made
   public. Apple's notarization log is kept as `dist/notarization-<version>.json`, also when it accepted.
5. **Appcast.** `release.sh` signs the zip for Sparkle and writes `site/appcast.xml` (the minimum macOS comes from
   the app in the zip). It prints the commands for an `appcast-<version>` pull request; installed copies see the update
   once that is merged and the website is published.
6. **Homebrew.** It writes `Casks/deploy-center.rb` and `Formula/deploys.rb` into a clone of the tap and prints the
   commands for the pull request there. Nothing is pushed by itself.
7. **Check.** `python3 -I scripts/check-release.py` (VERSION, website and appcast agree), then the three checks of
   [VERIFY.md](../integrations/VERIFY.md) on the downloaded zip.

## Updates are full downloads

Sparkle can offer delta updates (only the changed bytes). This feed has none: `scripts/appcast.py` writes one full
zip per version and keeps the last ten (`--keep 10`), so every update downloads the whole app (about 16 MB). Deltas
would need Sparkle's `generate_appcast` with the old zips at hand on the releasing Mac; until then the full download
is the simple and safe choice.

## When a step fails

| What you see | What to do |
| --- | --- |
| "Still waiting for Apple" for a long time | Normal on the first submission of a new certificate. The script waits up to 30 rounds; if the network drops, run `./release.sh --publish` again: it resumes the same submission of the same commit instead of sending a new one. `xcrun notarytool history --keychain-profile deploy-center` shows what Apple has. |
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

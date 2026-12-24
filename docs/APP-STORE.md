# The iOS app on the App Store: checklist

[English](APP-STORE.md) · [Deutsch](APP-STORE.de.md)

Deploy Center for iPhone and iPad is free, with no in-app purchases. This list has two parts: what
is ready in the repo, and what only the owner can do in the Apple Developer account. The decisions
behind the app are in `docs/WIDGETS-IOS.md`.

## Ready in the repo

| Item | Where |
|---|---|
| Xcode project (app + widget extension) | `ios/DeployCenter.xcodeproj` (folders `ios/App`, `ios/Common`, `widgets`, `shared`) |
| Simulator build, archive and export | `ios/build.sh`, `ios/build.sh --archive` (build number from the UTC time) |
| Logic checks without a device | `ios/test.sh`: the "waiting" rule, rollback targets, GitHub reads, against made-up answers |
| Not offered on Mac or Apple Vision Pro | `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO`, `SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD = NO`; the store switch is separate, see below |
| Privacy manifest | `ios/App/PrivacyInfo.xcprivacy`: no tracking, no collected data, UserDefaults reason `CA92.1` (the app's own settings) and file timestamp reason `C617.1` (the age of the saved list in the app's own container, `Background.loadLast`). Checked against the code in round 12: both are used, no other required-reason API is. The widget extension has no manifest of its own: it reads one JSON file from the App Group container and uses no API that needs a reason. When the app or the widgets start using another such API (file timestamps, system boot time, disk space, active keyboards), add its reason to the manifest of that target |
| Face ID usage text | `NSFaceIDUsageDescription` in the target's build settings |
| Background refresh | `ios/Config/Info.plist` (`BGTaskSchedulerPermittedIdentifiers`, `UIBackgroundModes: fetch`) |
| Export compliance | `ITSAppUsesNonExemptEncryption = NO` (only HTTPS through the system) |
| App icon | `ios/App/Assets.xcassets/AppIcon.appiconset`, 1024 px, no alpha, made from the Mac icon |
| Launch screen | generated (`UILaunchScreen`), system background |
| iPhone and iPad layout, dark mode | `NavigationSplitView`, system colors; checked in the simulator (`ipad-13-4-dark.png`) |
| Dynamic Type, VoiceOver | system text styles, scaled icons, the summary in two rows at accessibility sizes (checked); combined accessibility elements, **VoiceOver not yet checked** |
| Demo mode for review (Guideline 2.1) | "Try the demo" on the first screen, or Settings → Demo mode |
| Store texts, English and German | `ios/AppStore/en.md`, `ios/AppStore/de.md` |
| Review notes | `ios/AppStore/en.md`, section "Notes for App Review" |
| Screenshots, 6.9" and 6.3" iPhone, 13" iPad | `ios/AppStore/screenshots/` (demo data, native size) |
| Privacy policy with an iOS section | `site/datenschutz.html` (German, binding), URL https://deploycenter.app/datenschutz.html; English translation `site/privacy.html`, URL https://deploycenter.app/privacy.html |

### Review risks and how they are handled

- **2.1 App completeness:** a reviewer has no Vercel or Render account.
  - The demo mode shows every screen.
  - In the demo, a deploy or rollback is simulated after Face ID.
  - The review notes say so.
- **4.2 Minimum functionality:** the app deploys, rolls back, follows builds, has widgets and sends
  notes. It is not a wrapped website.
- **5.1.1 Data collection:** there is no account and no server, and tokens stay on the device. The
  privacy answer is "Data Not Collected".
- **5.2 / 2.3.7 Intellectual property and metadata:**
  - there are no Vercel, Render or GitHub logos in the app or in the screenshots;
  - the name, subtitle and keywords leave out third-party names (`scripts/check-appstore.py` checks it); the promotional text and the description name them, since the store does not search those; adding them to the name is the owner's call;
  - the names are used only to say what the app works with;
  - the store text says the app is not affiliated with them.
- **2.5.1 Software requirements:** public APIs only, no private frameworks, no downloaded code.

## Status (2026-11-10)

| Item | State |
|---|---|
| App IDs `app.deploycenter.ios` and `app.deploycenter.ios.widgets`, App Group `group.app.deploycenter`, App Store profiles | done |
| App Store Connect record | done: **"Deploy Center: Hand Deploys"** ("Deploy Center" is taken on the store; the name can change before review, the name under the icon stays "Deploy Center"). SKU `deploycenter-ios`, English (U.S.) |
| Store page, English (U.S.) and German | done: subtitle, promotional text, description, keywords, support and marketing URL, copyright, 3 screenshots each for the 6.3" iPhone and the 13" iPad (the German page uses the English ones). Developer Tools, secondary Productivity. Age rating 4+ (all "None"). Free, in all 175 countries. "Sign-in required" off |
| App Privacy | privacy policy URL for each language; answer "Data Not Collected" |
| Builds | 1.0 (1) uploaded; 1.0 (2), with the Mac connection, uploaded and submitted for review (see [Submissions](#submissions)). The project is now at 1.1, so new builds reach TestFlight again; 1.1 is not submitted yet |
| Checked on a device | the QR connection, on a real iPhone (TestFlight build 2, 2026-11-10, owner: maintainer). Not yet: the iCloud Keychain connection, VoiceOver, and every point of the test list in [WIDGETS-IOS.md](WIDGETS-IOS.md#test-list-before-the-next-version) (open since 2026-11-10, owner: maintainer; tick a point with the date when it was tried) |

These owner steps were open before the first submission. Check in App Store Connect that they are
saved:

- App Privacy → **Publish** (your statement that the answers are correct).
- App Information → **Content Rights** (a legal statement about third-party content).
- Version page → App Review: your contact (name, phone, email) and the review notes from
  `ios/AppStore/en.md`. The notes cannot be saved without the contact.

The team has no registered devices, so the archive is unsigned and signed ad hoc with the
entitlements before the export (see the comment in `ios/build.sh`).

## Upload data, saved once (`deploys apple`)

Every iPhone app of the team uploads with the same three App Store Connect values. Save them once; after that neither
an Apple ID in Xcode nor a question to the owner is needed, and xcodebuild creates a missing distribution certificate
itself.

| What | Where it comes from | Save it with |
|---|---|---|
| Team ID (10 characters) | App Store Connect → Membership | `deploys apple set team <TEAMID>` |
| API key `AuthKey_<id>.p8` | App Store Connect → Users and Access → Integrations → App Store Connect API (download once, role Admin or App Manager) | `deploys apple import-key ~/Downloads/AuthKey_<id>.p8` |
| Issuer ID (a UUID) | the same page, above the key list | `deploys apple set issuer <id>` |

The Mac app has the same under Settings → iPhone → "iPhone app uploads (Apple data)" (choose the key, enter the IDs,
see what is missing). Once something is saved, the menu bar menu shows it too. `deploys apple status` says what is still missing. The values live in `~/.config/deploys/apple.json`; the
key is copied to `~/.appstoreconnect/private_keys/` with mode 600 and is never printed. Nothing of it belongs in a repo.

Then: `ios/build.sh --archive && ios/build.sh --upload`. Another app's build script gets the three flags with
`xcodebuild -exportArchive … -allowProvisioningUpdates $(deploys apple flags)`.

### A new iPhone app, checklist

1. Bundle ID registered (Certificates, Identifiers & Profiles → Identifiers), App Group and capabilities set.
2. App record in App Store Connect → Apps → "+" with that bundle ID.
3. `deploys apple status` says ready.
4. Archive with `DEVELOPMENT_TEAM` set, export with `method app-store-connect` and the three flags above.
5. After processing, the build shows in TestFlight; on the iPhone, update it in the TestFlight app.

## Steps only the owner can do (ask before each)

Steps 1 to 3 are done for this app (see the status above). They stay here for a new account or a
second app.

1. **App IDs and the App Group.** Register `app.deploycenter.ios` and `app.deploycenter.ios.widgets`,
   with the App Group `group.app.deploycenter` on both. `ios/build.sh --archive` uses
   `-allowProvisioningUpdates` and can create them itself, so the first archive is itself an
   account action.
2. **App Store Connect record.** New App → iOS, with these values:

   | Field | Value |
   |---|---|
   | Name | Deploy Center: Hand Deploys ("Deploy Center" alone is taken) |
   | Primary language | English (U.S.) |
   | Bundle id | `app.deploycenter.ios` |
   | SKU | your choice |
   | Price | free |
   | Category | Developer Tools; secondary: Productivity |
   | App Privacy | "Data Not Collected" |
   | Privacy policy URL | English: https://deploycenter.app/privacy.html, German: https://deploycenter.app/datenschutz.html |
   | Age rating questionnaire | all "None", which gives 4+ |
   | Pricing and Availability | turn off "iPhone and iPad Apps on Apple Silicon Macs" and "Apple Vision Pro": the Mac has its own app |

3. **Archive and upload.** Archive with:

   ```bash
   ios/build.sh --archive
   ```

   Upload with the saved App Store Connect key (`deploys apple`), else the Apple ID signed in to Xcode:

   ```bash
   ios/build.sh --upload
   ```

   Or upload `build/ios-export/DeployCenter.ipa` with the Transporter app, or with an App Store
   Connect API key:

   ```bash
   xcrun altool --upload-app -f build/ios-export/DeployCenter.ipa -t ios --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>
   ```

   - The key belongs outside the repo, in `~/.appstoreconnect/private_keys/`.
   - The build number is the UTC time (`YYYYMMDDHHMM`), so it grows with every archive, on any branch.
     `BUILD_NUMBER=… ios/build.sh --archive` sets one by hand.
4. **TestFlight.** Install the build on your own iPhone and add a real token. Then check:
   - deploy one project and roll it back;
   - a widget;
   - a background note. To run the background refresh at once, pause the app in Xcode's debugger
     and type:

     ```
     e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"app.deploycenter.ios.refresh"]
     ```

     then continue. This works on a device or simulator run from Xcode, not in a TestFlight build.
5. **Submit.** Paste the texts and the review notes, add the screenshots, then submit for review.

## Before each release

1. Raise `MARKETING_VERSION` in the project (the build number comes from `ios/build.sh --archive`). The iPhone app
   counts its versions on its own (1.0, 1.1 …): App Store Connect wants a new version for each review, while the Mac
   app and the CLI follow `VERSION`. `scripts/bump.sh` leaves `ios/` alone on purpose. Then write
   `ios/AppStore/whatsnew.en.md` and `whatsnew.de.md` for that version (first line `# 1.2`, then the text for
   "What's New"); `python3 -I scripts/check-appstore.py` fails until they match, and checks every store field
   against Apple's limits (name and subtitle 30, promotional text 170, keywords 100, description 4000).
2. Run `ios/test.sh` and `ios/build.sh`, and check the demo on an iPhone and an iPad simulator. `ios/smoke.sh <DeployCenter.app>` does the launch part at the standard and the largest text size on both and keeps a screenshot of each (CI runs it too).
3. When a screen has changed, make new screenshots. Launch with `-demo`; `-open <project>` and
   `-settings` open a screen directly:

   ```bash
   xcrun simctl launch booted app.deploycenter.ios -demo -open Harbor-307
   ```

   For the German store page, the same in German:

   ```bash
   xcrun simctl launch booted app.deploycenter.ios -demo -open Harbor-307 -AppleLanguages "(de)" -AppleLocale de_DE
   ```

   Then capture it:

   ```bash
   xcrun simctl io booted screenshot shot.png
   ```

   Screenshots 4 to 6 (the store page has room for ten): the Live Activity on the lock screen
   (start a demo deploy, lock the device), the widgets on the Home Screen (small, medium, large), and
   the Shortcuts app with "What waits to deploy". Take the German set with the German launch line
   above; the German store page should use German screenshots, not the English ones.

4. Record the app preview (up to 30 seconds, one per device size): the list, a demo deploy with
   Face ID, the Live Activity. `xcrun simctl io booted recordVideo preview.mov` records it; App
   Store Connect wants the exact pixel size of the device class. Re-record it when the first
   screens change.

5. Accessibility, with a person at a device (a simulator does not do this): turn on VoiceOver and
   move through the list with the **rotor** set to Headings and to Actions. Each project row must
   offer Deploy, Roll back and Open domain as actions; the log must read "Error:" before its first
   error line; "Copied" must be announced once. Then Switch Control or Voice Control: the toast
   stays long enough to be closed.

6. Check that the pbxproj holds no team id:

   ```bash
   grep -nE "DEVELOPMENT_TEAM = [A-Z0-9]{10}" ios/DeployCenter.xcodeproj/project.pbxproj
   ```

   It must print nothing.

7. In App Store Connect → App Privacy, check that every language of the store page has its own
   privacy policy URL. Without one, "Add for Review" is blocked.

## Submissions

| Date | Version (build) | Status |
|---|---|---|
| 2026-11-10 | 1.0 (2), with the Mac connection | Submitted for review; released automatically after approval |

Each localization needs its own privacy policy URL (App Privacy → language menu); German had none
at first and blocked "Add for Review" (now step 7 of "Before each release").

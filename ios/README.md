# iPhone app

Deutsch: [README.de.md](README.de.md)

The iPhone and iPad app and its widgets. For users: [docs/IPHONE.md](../docs/IPHONE.md). How the widgets get their
data: [docs/WIDGETS-IOS.md](../docs/WIDGETS-IOS.md). Releasing it: [docs/APP-STORE.md](../docs/APP-STORE.md).

## Folders

| Folder | What is in it |
|---|---|
| `App/` | The app: SwiftUI views, the Vercel and Render clients (`Clients.swift`), the store, the connection to the Mac |
| `Common/` | Code the app and the widget extension both build: the Live Activity and the cancel-build intent |
| `../widgets/` | The widgets, shared with the Mac app's widgets |
| `../shared/` | Code the Mac app uses too: the deploy rule, the snapshot, the phone link, the widget words |
| `Config/` | Info.plist and entitlements of the app and the widget extension |
| `Tests/` | The checks that run without a simulator, with made-up JSON in `Tests/fixtures` |
| `AppStore/` | The store texts in English and German, and the screenshots |

## Build and test

```bash
bash ios/test.sh            # the code without UIKit (rule, clients, snapshot, log masking), compiled for macOS; needs swiftc
bash ios/Tests/run.sh       # the log masking against the CLI's, no simulator
ios/build.sh                # build for the simulator; needs Xcode
ios/build.sh --run          # build, then start it in a simulator in demo mode
ios/smoke.sh <path to .app> # small and usual iPhone, iPad and large iPad: text sizes, dark mode, the app's links, screenshots
SMOKE_RECORD=1 ios/smoke.sh <app>   # keep the screenshots as local references (build/ios-smoke-ref)
SMOKE_COMPARE=1 ios/smoke.sh <app>  # compare with them; differences go to build/ios-smoke/*.diff.png
python3 -I scripts/check-appstore.py # store texts within Apple's limits, What's New for this version
python3 -I ios/Tests/check-security.py # security and privacy rules (below), no Mac needed
python3 -I ios/Tests/check-security-mutants.py # proves each of those rules fails on a broken copy
```

Nothing here needs an account: the tests use fixtures, and the simulator runs the app in demo mode with made-up
projects. `ios/build.sh --archive` and `--upload` are for releases only (see docs/APP-STORE.md); the team id comes
from your signing identity, never from the repository.

## Rules

- Every text a person sees is English and German: `L("English", "Deutsch")`. `scripts/check-strings.py` checks the
  pairs.
- A deploy, a rollback or a cancelled build needs an explicit tap and Face ID (or Touch ID or the device code); nothing starts on its own.
- Keys stay in the keychain (`Keychain.swift`); logs pass through `LogMask.swift` before they are shown.
- `ios/Tests/check-security.py` keeps ten of these rules (also on Linux): requests that change something only in the
  clients, Face ID before each of them, deep links that only open a question, intents for a deploy or a cancel that
  open the app, keys `…ThisDeviceOnly`, no project names on the lock screen, `.privacySensitive()` in widgets, no
  `print`, masked sharing, no App Transport Security exceptions. A new rule gets a mutant in `check-security-mutants.py`.
- The error topics are the Mac app's (`app/ErrorHelp.swift`): same phrases, same anchors into
  docs/TROUBLESHOOTING.md. `ios/test.sh` checks that.

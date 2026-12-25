[English](GOVERNANCE.md) · [Deutsch](GOVERNANCE.de.md)

# Who decides, and what happens if the maintainer is away

## Who decides

Deploy Center has one maintainer, [@Pschmetzer](https://github.com/Pschmetzer), who works on it in spare time.
The maintainer decides what is built, merges pull requests and publishes releases. Anyone can propose a change
with an issue or a pull request ([CONTRIBUTING.md](CONTRIBUTING.md)).

## What depends on the maintainer

This is the "bus factor" of the project: it is one.

- Merging into this repository.
- Signing and notarizing the Mac app, and signing its updates ([docs/RELEASING.md](docs/RELEASING.md)).
- Publishing the website `deploycenter.app`, which also serves the update feed, and the Homebrew tap.
- Answering security reports ([SECURITY.md](SECURITY.md)).

No successor and no second person with these accesses is named here.

## If the project goes quiet

- There is no server of ours. The app and the CLI talk to your hosts with your own logins, so turning
  auto-deploy off and deploying do not depend on the project being maintained. A change in a host's API
  would stay unfixed, though.
- Updates would stop. If the website goes away, the app's update check finds nothing.
- The code is [MIT licensed](LICENSE): anyone may fork it and go on. `./build.sh` builds the app; a fork that
  ships updates needs its own Developer ID, update feed and update key (`build.sh`, `app/Updater.swift`).
  Installed copies do not trust another key, so people would install the fork by hand.
- Your settings and keys stay with you: for example the config folder, the app's settings and the keychain on
  your machine, and `deploy-center.json` in your repos.

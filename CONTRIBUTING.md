# Contributing

[English](CONTRIBUTING.md) · [Deutsch](CONTRIBUTING.de.md)

Thanks for helping. Small, focused pull requests are easiest to review. For a bigger change,
open an issue first. Who decides, and what happens if the maintainer is away: [GOVERNANCE.md](GOVERNANCE.md).

## Rules

- No personal project names, team IDs, domains or paths in commits, issues or screenshots (the repo
  is public). Take screenshots in **demo mode** (Settings → General → "Demo mode"): it replaces project names,
  repos and domains with stand-ins.
- Texts are English and German: use `L("English", "Deutsch")`.
- Nothing may start a build without an explicit click or a command with `--yes`.
- Shell: the CLI stays bash 3.2 compatible (no `declare -A`, `mapfile` or `${x,,}`; `scripts/check-bash32.sh` checks). Declare and assign apart when the value comes from a command (`local x; x="$(cmd)"`, shellcheck SC2155), or a failing command goes unnoticed.
- For anything a user would notice, add a file `changes/<branch>.md` with a `- ` line under 500 characters (see [changes/README.md](changes/README.md)); `scripts/bump.sh` moves it into `CHANGELOG.md`. The notes go into the update dialog and the GitHub release as they are (`scripts/check-docs.py` warns about long ones).
  A release with many lines may start with `### Highlights` (three to five bullets for the update window) and put the rest under `### All changes`. The update window shows only the first block of bullets under `### Highlights` (no blank lines between them) and a link; the GitHub release takes the whole section, cut with a link to `CHANGELOG.md` before GitHub's size limit. A heading may carry a date (`## 0.11.0 - 2027-01-05`).

## License of your contribution

Deploy Center is MIT licensed. With a pull request you agree that your contribution is under the same
license (inbound = outbound). There is no CLA.

## Build

The Python scripts (`scripts/*.py`) need **Python 3.9 or newer** (the `python3` of the Command Line Tools is 3.9; the checks were run on 3.9.6 and CI uses the runner's newer Python, since no 3.9 is offered for Ubuntu 26.04). Only the standard library is used.

Needs macOS 15 and `swiftc` (Xcode or the Command Line Tools), plus `jq`.
The other tools (`gh`, `node`, `shellcheck`, `actionlint`, `ruff`) are in the `Brewfile`: `brew bundle`.
There is no Xcode project: `build.sh` compiles `app/*.swift` and `shared/*.swift` into a universal app (widgets and the iOS app: docs/WIDGETS-IOS.md).

```bash
./build.sh
```

```bash
./build.sh --install
```

The first builds `build/Deploy Center.app`; `--install` also copies it to `~/Applications`. It builds only for this
Mac's architecture and packs no zip (`--universal` builds both and packs it).
`./build.sh --typecheck` only type-checks `app/`, `widgets/` and `shared/` for this Mac's architecture (seconds: no link, no signature, nothing in `build/`);
`./build.sh --prune` keeps only the two newest zips in `build/`.
Without a Developer ID certificate the app is signed ad hoc: it runs, but macOS refuses it as a
login item.

In `deploys`, clean up temp files and locks with `trap_fn` (it runs functions at exit), not with text passed to `trap` or `eval`. Write state files through `atomic_write`.

The logic lives in one bash script, `deploys`, which the app calls; it also works alone
(`./deploys` without arguments prints the help). Each platform is one file in `providers/`
(such as `vercel.sh` or `netlify.sh`), sourced by `deploys`. To add a platform, add one file there and its
fixtures; nothing else changes. See [docs/PROVIDERS.md](docs/PROVIDERS.md). Keep `providers/` next to
`deploys` (or set `DEPLOYS_DIR`).

## Tests

All suites at once, with a summary at the end (no network, no real projects):

```bash
bash tests/all.sh            # CLI, team, install, release, app (on macOS) and integration tests
bash tests/all.sh --quick    # without the app and integration tests (no Swift build, no node)
bash tests/all.sh --list     # the suites, one per line (the list is tests/suites.txt)
# A new suite also needs a line in tests/ok-baseline.txt (80 % of its `ok` lines); scripts/check-tests.py asks for it.
bash tests/all.sh --only team   # only the suites whose path contains "team"
bash tests/all.sh --changed  # only the suites whose sources changed against origin/main (tests/suites-map.txt)
```

The integration tests need `npm ci` in `integrations/mcp` and `integrations/vscode` first.

**Only your change:** `scripts/precheck.sh`, then `bash tests/all.sh --changed` (or `--only <name>`). Pull requests
here are often merged before CI has run, so run these yourself. On a busy Mac run one check after the other, not in
parallel ([docs/PERF.md](docs/PERF.md) holds heavy commands back). A test that passes only sometimes:
`scripts/flaky-check.sh --runs 3 --only <name>` runs it several times and lists the lines that differ.
`scripts/coverage.sh` needs bash 4.1 or newer: on a Mac `brew install bash`, then `bash scripts/coverage.sh` with
the Homebrew bash before `/bin` in `PATH`.

`scripts/ci-local.sh` runs these before a merge, and they must pass. GitHub Actions is off for this repo, so nothing else runs them. The workflow `.github/workflows/ci.yml` lists the same checks (the two for personal data and file sizes on Ubuntu, shellcheck and the tests on macOS):

```bash
scripts/precheck.sh                 # before a pull request (about two minutes): lint.sh and the docs, man page and text checks
scripts/lint.sh                     # all lint steps at once: shellcheck, actionlint, check-public, check-size, plutil
scripts/check-public.sh             # no personal data in tracked files
scripts/check-size.sh               # line ceilings for deploys, lib/, providers/ and the Swift files
actionlint .github/workflows/*.yml docs/deploy-on-label.yml examples/*.yml integrations/*/examples/*.yml
scripts/lint.sh shellcheck          # shellcheck, one file per process and several at once (seconds, not minutes)
plutil -lint scripts/*.plist.example
swiftc -typecheck scripts/make-icon.swift
bash tests/script-tests.sh          # the rules in deploys, and tests/providers/*.sh
scripts/coverage.sh --only perf     # which lines of deploys, lib/, providers/ those suites run (bash 4.1+; COVERAGE_FUNCTIONS=1 lists untested functions)
bash tests/team-tests.sh            # team mode
bash tests/install-tests.sh         # install.sh, the release tarball, the Homebrew formula
bash tests/release-tests.sh         # release gate, bump.sh, site checks, check-public, Homebrew cask
bash tests/app-tests.sh             # the rules in the app, in English and German
bash tests/ios-rule-tests.sh        # the "waiting" rule in deploys and in the iPhone app agree
REQUIRE_ALL=1 bash integrations/tests/run.sh   # needs npm ci in integrations/mcp and integrations/vscode; --only mcp,action runs single parts
./build.sh --widgets                # ad hoc signed, universal, with the widgets
```

The other CI jobs:

- **ios:** the iPhone app and its widgets ([ios/README.md](ios/README.md)), built for the simulator without signing (`xcodebuild … -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build`), and `bash ios/Tests/run.sh` (the log masking against the script's, no simulator).
- **linux-cli:** `script-tests.sh`, `team-tests.sh`, `release-tests.sh` and `ios-rule-tests.sh` on Ubuntu (GNU tools, bash 5).
- **cli-install:** `tests/install-tests.sh` with `dash` and with bash as `sh`.
- **integrations:** `REQUIRE_ALL=1 bash integrations/tests/run.sh` on Ubuntu (MCP server, Action, notify, digest, statuspage, badge, hooks, Claude Code plugin). A part that cannot run fails the job.
- **docker:** the image in `integrations/docker/` builds and finds its providers.
- **vscode:** `integrations/vscode`: `npm ci`, `npm run typecheck`, `npm test`, `npm run package`.
- **raycast:** `integrations/raycast`: `ray build` (offline), ESLint and Prettier.
- **docs:** `python3 scripts/build-docs.py`, `python3 scripts/check-links.py site`, `python3 scripts/check-site.py` (titles, canonical links, JSON-LD, sitemap), `python3 -I scripts/check-strings.py` (every `L(English, Deutsch)` has both texts), and `python3 -I scripts/check-release.py` (`VERSION`, the home page and the appcast name the same release; a mismatch fails the job).
- **public-commits:** on a pull request, `scripts/check-public.sh --stdin` over the commit messages.
- **changelog:** on a pull request that changes `deploys` or `app/` but not `CHANGELOG.md`, a warning. The label `no-changelog` silences it.

The app's sources are compiled by CI (`./build.sh --widgets`). For a faster check while you work on the app, only the type check:

```bash
swiftc -parse-as-library -swift-version 5 -typecheck app/*.swift shared/*.swift
```

`script-tests.sh` checks the rules in `deploys` with a stand-in for `gh`, without network. It also
runs `tests/providers/*.sh`, the provider contract, against the fixtures in `tests/fixtures/<p>/`.
`app-tests.sh` compiles the app's sources (without `App.swift`) with the files in `tests/app/` (one per topic, `main.swift` runs them; `tests/cli/` holds the CLI e2e tests the same way).
The same tests run in Xcode: `open Package.swift`, scheme `AppTests` (or `swift run AppTests`), sandboxed like the shell suite; the contract tests are skipped there.

The rules of [safe deploys](docs/SAFE-DEPLOY.md) (`--when-green`, the window, `verify`, the risk light) run in `script-tests.sh`
with stand-ins for `gh`, `curl` and `vercel`. `DEPLOYS_NOW="fri 16:00 2026-11-13"` sets the time the window rules read (only with
`DEPLOYS_TESTING=1`), `DEPLOYS_JOURNAL` where journal lines go.

A field added to or renamed in a `--json` answer goes into its schema in `docs/schema/` too: `bash tests/json-schema-tests.sh`
compares them with what the commands print.

## Adding an integration

- A folder `integrations/<name>/` with `README.md` and `README.de.md`.
- Tests in `integrations/tests/run.sh` with its stand-ins (no network, no real accounts).
- A row in `integrations/README.md` and `integrations/README.de.md`; a page on the website also needs an
  entry in `PAGES` in `scripts/build-docs.py`.
- It starts a build, deploy or rollback only after an explicit click or with `--yes`.
- With its own dependencies (a `package.json`): a lockfile and an entry in `.github/dependabot.yml`.
  Check `.github/CODEOWNERS` too.

## Website

`site/` is the static website (deploycenter.app), published by the Website workflow. The docs
pages under `site/docs/` are generated from the Markdown in this repo and are not tracked.

```bash
python3 scripts/build-docs.py
python3 scripts/check-links.py site
python3 scripts/check-site.py
python3 -m http.server -d site 8000
```

The first writes `site/docs/` and the docs part of `site/sitemap.xml`, and puts `VERSION` into
`site/index.html`. The checks need no network. The last serves the site at http://localhost:8000.

A new guide starts as one text file, English and German: copy `examples/guide-template.md` (it says what a guide needs),
fill it in and run

```bash
python3 scripts/new-guide.py my-guide.md
```

That writes both pages with their JSON-LD, the cards, both sitemap entries and the `llms.txt` line. Guests are welcome:
topics are in `docs/MISSING-GUIDES.md`, and `author: Your Name` in the file puts your name under the guide. Do not commit
your text file. What the script writes, for a change by hand:

- a folder `site/guides/<slug>/index.html`, in the frame of the other guides;
- a card in `site/guides/index.html` and a `ListItem` for it in that page's ItemList JSON-LD;
- its German twin in `site/de/anleitungen/<slug>/index.html`, with a card in `site/de/anleitungen/index.html`, and
  `hreflang` links between the two pages;
- both addresses in `site/sitemap.xml`, and one line in `site/llms.txt`;
- the related links of the guides on the same topic.

The footer's guides list is a fixed choice and does not grow with every guide. `check-site.py` names a missing card,
ItemList entry, sitemap entry or `llms.txt` line. A new docs page is one line in `PAGES` in `scripts/build-docs.py`.

## Translations

Deploy Center speaks English and German. Help with either needs no Swift. Which German word goes with which English one, and
when to write "Deploy Center" or `deploys`: [docs/i18n/TERMS.md](docs/i18n/TERMS.md).

- **A German text in the app reads wrong:** search for the English text in `app/`, `shared/`,
  `widgets/` or `ios/App/`; it sits next to the German one in `L("English", "Deutsch")`. Change the
  German half. `python3 -I scripts/check-strings.py` checks that both halves are there.
- **A docs page has no German version:** copy `docs/X.md` to `docs/X.de.md`, translate it and list it
  in the German part of `docs/README.md`. `scripts/build-docs.py` publishes it under `/de/docs/`.
  Keep commands, flags and file names as they are; translate only the prose.
- **A third language:** the app has no place for one yet. Start with the word list:

  ```bash
  python3 -I scripts/export-strings.py --json > strings.json   # every pair: file, line, English, Deutsch
  ```

  Open a discussion in the Ideas category with the language and how many texts you would take on.
  Adding the language is a change to the app (today `L(…)` takes two texts); it starts once
  someone is ready to keep the translation current.

## Releases (maintainer)

`release.sh` reads `DEVELOPER_ID` and `NOTARY_PROFILE` from the environment, or from `.release.env`
in the repo root (ignored by git):

```bash
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"
NOTARY_PROFILE=deploy-center
```

The file is sourced, so whatever is in it runs as shell code: keep only these two lines in it,
and make it yours alone with `chmod 600 .release.env`. It holds no secret itself (the notary
password stays in the keychain profile), but the team id in it is personal: never commit it.

First release on a new Mac, once: install the "Developer ID Application" certificate in the login
keychain, `xcrun notarytool store-credentials deploy-center` (asks for the Apple ID, the team id and an
app-specific password), bring the Sparkle private key over (`generate_keys --account deploy-center -f <file>`
from `$(scripts/sparkle.sh)/bin`; a new key would not be trusted by installed copies), `gh auth login`,
then `./release.sh --publish --dry-run`. The old Mac exports the key with `generate_keys --account deploy-center -x <file>`
(the same folder). The file is the private key: delete it once the new Mac has it (`rm -P <file>`), and
never commit it.


1. `scripts/bump.sh patch|minor|major` (or a version) sets `VERSION`, moves the lines under
   `## Unreleased` in `CHANGELOG.md` to the new version and changes the version in
   `site/index.html`. Commit that.
2. `./release.sh` refuses to run if `CHANGELOG.md` has nothing for the version in `VERSION`, and
   (with `--publish`) if the tag `vVERSION` already exists.
3. It builds and signs with `build.sh`, using `DEVELOPER_ID` (from the environment or
   `.release.env`, which is not tracked).
4. It submits to Apple's notary service with the `NOTARY_PROFILE` keychain profile and waits; if
   the wait breaks off, it waits again for the same submission.
5. It staples the ticket, checks it with `stapler validate` and `spctl`, zips the app into `dist/`
   and prints its SHA-256.
6. With `--publish`:
   - packs the CLI tarball `deploys-cli-VERSION.tar.gz` and `checksums.txt` from the same commit
     (`scripts/package-cli.sh`);
   - creates the GitHub release `vVERSION` with the zip, its `.sha256`, the tarball and
     `checksums.txt`; the notes are that version's section of `CHANGELOG.md` plus the checksums;
   - downloads both files again and compares the SHA-256;
   - signs the zip for Sparkle (EdDSA, key in the login keychain) and adds it to
     `site/appcast.xml` (`scripts/appcast.py`);
   - writes the Homebrew cask and formula into a clone of the tap (`scripts/homebrew-cask.sh`,
     `scripts/homebrew-formula.sh`). Nothing is pushed.
7. By hand: a pull request with `site/appcast.xml` (installed apps see the update once it is on
   `main`), and one in the tap with the cask and the formula. `release.sh` prints the commands.

`./release.sh --publish-only` publishes the zip already in `dist/` after a failed upload.

If the run stopped after the GitHub release was published but before the appcast was written, run
`./release.sh --publish-only --force-republish`. Without `--force-republish` the run stops, because a published
release is not replaced by default. With it, the files of the release are replaced by the same notarized zip and
`checksums.txt` (the script checks them against the local build first) and the run goes on to the Sparkle step
(signing and `site/appcast.xml`). Then open the appcast pull request (step 7).

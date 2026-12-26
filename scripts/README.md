# scripts/

One line per script, written by `python3 scripts/build-scripts-readme.py` from the comment at the top of
each file (`--check` is part of `scripts/check-docs.py`). Edit the comment in the script, not this table.
Where to start: `precheck.sh` before a pull request, `ci-local.sh` before a merge, `install-hooks.sh` once per clone.

| Script | What it does |
| --- | --- |
| `appcast.py` | Adds a release to Sparkle's appcast (site/appcast.xml), newest first. |
| `bench.sh` | scripts/bench.sh — how fast is the CLI with a large account? |
| `build-docs.py` | Build site/docs/ from the repo's Markdown. |
| `build-examples.py` | Writes the example outputs in docs/*.md that the deploys CLI can print itself, from tests/fixtures/examples. |
| `build-facts.py` | Writes the facts to quote: site/facts.json and the pages site/facts/ and site/de/fakten/. |
| `build-man.py` | Writes man/deploys.1, the manual page of the deploys CLI, from `deploys --help` and docs/CLI.md. |
| `build-mcpb.sh` | Builds the Claude Desktop extension (.mcpb) of the MCP server: manifest, server and its locked packages in one file. |
| `build-scripts-readme.py` | Writes scripts/README.md: one line per script, taken from the comment at the top of each file. |
| `bump-vercel-cli.sh` | bump-vercel-cli.sh [<version>\|latest] [--check] — the pinned version of the Vercel CLI, moved in one go: the Action's default (the source), its README, the Dockerfile and the CI examples. |
| `bump.sh` | Starts a release: sets VERSION and turns "## Unreleased" in CHANGELOG.md into "## <version>", with a new empty "## Unreleased" above it. |
| `changelog.py` | Moves the changelog fragments (changes/*.md, without README.md) under "## Unreleased" and removes the files. |
| `check-a11y.py` | Accessibility checks for the static website in site/ (WCAG 2.2 AA), no network, standard library only: - colors: every text/background pair of the tokens in css/tokens.css (dark, light) keeps its contrast (4.5:1 for text, 3:1... |
| `check-approval-texts.py` | The CLI and the iPhone app say the same things about approvals. |
| `check-appstore.py` | The App Store texts of the iPhone app (ios/AppStore/en.md and de.md) fit Apple's limits: every section headed "## <field> (<limit>)" holds at most that many characters (name 30, subtitle 30, promotional text 170, keywords 100,... |
| `check-audit-events.py` | The events of the iPhone audit log are named the same everywhere: |
| `check-bash32.py` | Bash 3.2 compatibility: the CLI runs on the bash macOS ships (3.2), so deploys, lib/, providers/ and the integration scripts must not use bash 4+ features. |
| `check-bash32.sh` | The CLI must run on the bash that macOS ships (3.2). |
| `check-build.py` | Package.swift (the editor's view) and build.sh / scripts/sparkle.sh (the release build) must agree: the same minimum macOS and the same pinned Sparkle. |
| `check-cli-docs.py` | Checks that docs/CLI.md and `deploys help` name the same commands, and that docs/CLI.de.md has them too. |
| `check-defaults.py` | The table "iPhone defaults" in docs/SECURITY-MODEL.md (and its German twin) against the app's code. |
| `check-device-data.py` | Every place the iPhone app keeps data is in the table "Data on the iPhone" of docs/IPHONE-DATA.md (and its German twin), so a data protection impact assessment built on that table misses nothing |
| `check-disables.sh` | A `# shellcheck disable=` silences a warning for good. |
| `check-docs.py` | Checks that the docs agree with each other, without a network: - every docs/*.md (not maintainer notes) is linked from docs/README.md, and linked once - README.md and README.de.md have the same number of "##" sections and the... |
| `check-fixture-age.py` | Names the recorded host answers (tests/fixtures/<provider>/) that are older than six months. |
| `check-ios-pure.py` | A file in ios/App that imports only Foundation holds logic ios/test.sh can run on a Mac: it must be in the list there, so new pure code is not left untested. |
| `check-links.py` | Check every link in site/: pages, files and #anchors. |
| `check-phone-feed.py` | The phone feed's Swift model (shared/PhoneFeed.swift) reads only fields `deploys phone-feed --json` sends. |
| `check-policy-codes.py` | The reason codes of the policy (docs/POLICY.md) are the same in the iPhone app (ios/App/Policy.swift, Policy.codes), the CLI (lib/x-policy.sh, POLICY_CODES) and both docs pages: the same codes, stages and sources, the same... |
| `check-privacy-page.py` | The privacy pages name every kind of data the iPhone app keeps, and the app's inventory lists every file the code writes (J781). |
| `check-provider-curl.py` | Every curl a provider starts has a time limit, so a host that stops answering cannot hang `deploys` for good. |
| `check-public.sh` | This repo is public. |
| `check-release.py` | Release gate: VERSION, the website and the Sparkle appcast name the same release. |
| `check-report-sections.py` | The weekly report of the iPhone app has the sections of `deploys report`, in the same order. |
| `check-roles.py` | The role matrix (who may do what) is the same in docs/TEAM.md, docs/TEAM.de.md and ios/App/Roles.swift. |
| `check-schema.py` | Checks JSON files against docs/deploy-center.schema.json with the standard library only (no jsonschema needed). |
| `check-script-flags.py` | Every scripts/*.sh sets `set -e` or `set -u` (any flag group containing e or u, or -o errexit/nounset), so a typo or a failed step cannot slip through silently. |
| `check-secrets.py` | Secrets stay off command lines and out of traces. |
| `check-shortcuts.py` | The Siri phrases of the iPhone app: every phrase in ios/App/Intents.swift is in AppShortcuts.xcstrings in English and German, and contains ${applicationName} (iOS rejects a phrase without it). |
| `check-site.py` | Checks the static website in site/ without a network: - every internal link (href/src) resolves to a file, and #anchors exist on the target page - every JSON-LD block is valid JSON with @context and @type - every indexable... |
| `check-size.sh` | Keeps the big files from growing without anyone noticing: `deploys` and the Swift files have a line ceiling. |
| `check-strings.py` | Checks every L("English", "Deutsch") pair in the Swift sources: - neither text is empty - both interpolate the same values: \(n) in one needs \(n) in the other (string literals inside an interpolation, such as n == 1 ? |
| `check-team-schema.py` | Every key of docs/deploy-center.schema.json has a description (English; the German text is in docs/TEAM.de.md), and docs/TEAM.md and its German twin keep up with it: every key of the file (top level and a project's entry) is... |
| `check-tests.py` | The tests of the enterprise logic stay honest: |
| `check-token-scopes.py` | The permissions to give a token, in the docs and in the iPhone app, are the same. |
| `check-workflows.py` | Policy for .github/workflows/*.yml, so the hardening cannot be undone by a later edit: every `uses:` of an outside action is pinned to a 40-character commit SHA, every job has timeout-minutes, every actions/checkout sets... |
| `ci-local.sh` | The gate before a merge, on your own Mac: CI does not run for every pull request. |
| `ci-mac-needed.sh` | Does a pull request need the macOS jobs? |
| `ci-step-times.py` | The slowest steps of a GitHub Actions run, as a Markdown table for the job summary. |
| `clean-worktrees.sh` | Lists the stale agent worktrees in .claude/worktrees/ and, only with --remove, removes the safe ones. |
| `command-versions.py` | Since which release each `deploys` command is there: docs/COMMAND-VERSIONS.md and its German twin. |
| `coverage.py` | Line and function coverage of the bash code (deploys, lib/, providers/) from xtrace files. |
| `coverage.sh` | Which lines of deploys, lib/ and providers/ the tests run: the suites run with a bash xtrace into files, and scripts/coverage.py counts the lines and lists the functions no test reaches. |
| `dsym.sh` | Debug symbols of the app, so a crash report can still be read after build/ is gone. |
| `export-strings.py` | Exports every L("English", "Deutsch") pair of the Swift sources for translators, and finds user-visible texts that are not in a pair. |
| `flaky-check.sh` | Finds flaky tests: runs the suites twice (or --runs N times) and reports every test line that came out differently. |
| `homebrew-cask.sh` | Prints the Homebrew cask for a release, or writes it into a clone of the tap repo (github.com/Pschmetzer/homebrew-tap, file Casks/deploy-center.rb). |
| `homebrew-formula.sh` | Prints the Homebrew formula for the CLI (macOS and Linux), or writes it into a clone of the tap repo (github.com/Pschmetzer/homebrew-tap, file Formula/deploys.rb). |
| `image-meta.py` | The text an image carries besides its pixels, one item per line (for scripts/check-public.sh). |
| `import-strings.py` | Puts edited German texts back into the Swift sources: the way back of scripts/export-strings.py. |
| `indexnow-urls.py` | Which URLs to tell IndexNow about: only the pages a push changed, as a JSON array. |
| `install-hooks.sh` | Turns on the hooks in .githooks/ for this clone and its worktrees (git config core.hooksPath). |
| `intents-metadata.sh` | Writes Metadata.appintents into a bundle's Resources. |
| `lint.sh` | The lint steps of CI in one command: shellcheck, actionlint, the checks for personal data and file sizes, and plutil on the example LaunchAgents. |
| `make-dmg.sh` | The .dmg of a release: the app next to a link to Programme/Applications, so it is dragged there and not run from Downloads (where Sparkle cannot update it). |
| `make-icon.swift` | Draws the app icon: a paper plane on a blue gradient, and writes app/AppIcon.icns. |
| `new-guide.py` | One text file in, a guide (or blog post or comparison) on the website out: the English page, its German twin, the card and the ItemList entry on both index pages, both sitemap entries and the line in llms.txt. |
| `new-provider.sh` | Scaffolds a new host: providers/<host>.sh with every function of the contract (docs/PROVIDERS.md) as a stub that says "not implemented", its own test tests/providers/<host>.sh and the fixture folder the contract test reads... |
| `package-cli.sh` | Builds the CLI release tarball and its checksums, for GitHub Releases, install.sh and the Homebrew formula. |
| `precheck.sh` | The checks of CI that need no Mac, no network and no test suite, in a minute or two (the steps run side by side): run it before opening a pull request. |
| `publish-site.sh` | Publishes the website from this Mac, for when GitHub Actions is off (docs/RELEASING.md). |
| `record-fixture.py` | Records one read-only answer of a host as a test fixture, with the names, ids and domains made up. |
| `sbom.py` | Prints the SBOM (SPDX 2.3, JSON) of the unpacked CLI tarball: every file with its SHA-256 (scripts/package-cli.sh calls it). |
| `sparkle.sh` | Fetches Sparkle's prebuilt release into vendor/ (not tracked) and prints the folder. |
| `stamp-host-checked.py` | Adds "Checked against <host> docs on <date>" under the "Last updated" line of the English host guides. |
| `statuspage-sample.sh` | statuspage-sample.sh — writes the sample status page on the website (site/demo/statuspage/) from made-up projects. |
| `swiftstrings.py` | The L("English", "Deutsch") pairs of a Swift source, for scripts/check-strings.py and scripts/export-strings.py. |
| `third-party-notices.py` | Prints the software of others inside the Mac app, with version and license (Markdown). |
| `verify-app.sh` | The hand checks of integrations/VERIFY.md in one command, on a release zip or an app: checksum, signature and seal, Hardened Runtime, no debugging entitlement, architectures, notarization ticket and Gatekeeper. |
| `verify-feed.py` | Reads the live update feed the way Sparkle does: the newest item, its download, the size it promises. |

# SwiftBar and xbar

[Deutsch](README.de.md)

A walk-through with examples: [Deploys in Raycast, Alfred, SwiftBar and your prompt](https://deploycenter.app/guides/deploys-in-raycast-alfred-swiftbar-and-your-prompt/).

A menu-bar plugin for [SwiftBar](https://swiftbar.app) and [xbar](https://xbarapp.com): the number of projects
that failed, build or wait, in the menu bar, for people who use the `deploys` CLI without the Mac app. It reads
`deploys status --json --no-github` (no GitHub calls) and `deploys changed --json` (what waits, without ignored and
snoozed projects). It deploys nothing.

| In the menu bar | Means |
|---|---|
| `✗1 ⚙1 ⏳3` (red) | 1 newest deploy failed, 1 builds, 3 have commits waiting; a count that is 0 is left out |
| `⏳3` | 3 projects wait, nothing failed or builds |
| `✓` | everything is live |
| `Deploys ?` | the CLI or `jq` is missing, or no project could be read; the menu says why |

The menu lists the failed, building and waiting projects (the longest wait first, with its commits and its age).
A click shows the project in Deploy Center (`deploycenter://select?project=…`); its submenu opens the build log in
the app or the site (`deploys open`). Without the Mac app those links do nothing; "Open the site" still works.

## Install

1. Install SwiftBar (`brew install --cask swiftbar`) or xbar, and `jq` (`brew install jq`).
2. Copy `deploys.5m.sh` into the plugin folder you chose, and make it executable:

   ```bash
   cp integrations/swiftbar/deploys.5m.sh ~/SwiftBar/ && chmod +x ~/SwiftBar/deploys.5m.sh
   ```

3. Refresh the plugins. The `5m` in the file name is how often it runs: rename it to `deploys.1m.sh` for every minute,
   or `deploys.15m.sh` for every 15 minutes. Each run reads GitHub once through `deploys changed`.

## Settings

| Variable | What it does |
|---|---|
| `DEPLOYS` | The CLI to run. Default: the one inside Deploy Center.app, then `deploys` on PATH. |
| `DEPLOYS_LANG` | `de` for German texts. Default: from `LANG`. |

SwiftBar reads variables from the plugin's environment settings; in xbar, set them in the plugin's variables or at the
top of the file.

## Safety

The plugin only reads. No menu item starts a build, a deploy or a rollback, and "Open the site" runs
`deploys open <platform>:<name>` without a shell; only project names of letters, digits, `.`, `_` and `-` reach a
menu line. Tests: `integrations/tests/run.sh` (a stand-in `deploys`, no network).

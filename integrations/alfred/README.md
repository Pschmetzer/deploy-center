# Alfred

[Deutsch](README.de.md)

A walk-through with examples: [Deploys in Raycast, Alfred, SwiftBar and your prompt](https://deploycenter.app/guides/deploys-in-raycast-alfred-swiftbar-and-your-prompt/).

A Script Filter for [Alfred](https://www.alfredapp.com) (Powerpack): type a keyword, see which
projects are building, failed or waiting: building and failed from `deploys status --json --no-github`,
waiting from `deploys changed --json`, so ignored and snoozed projects do not count as waiting. It deploys nothing.

| Key | What happens |
|---|---|
| ↵ | The project in Deploy Center (`deploycenter://select?project=…`) |
| ⌘↵ | Its site (`deploys open`) |
| ⌥↵ | A failed build: copies the first error of its build log (`deploys logs`, keys masked by the CLI) as a prompt for Claude Code, Cursor or a chat |
| ⌃↵ | A waiting project: copies its release notes (`deploys notes`: what is merged but not live, as Markdown) |

Building comes first, then failed, then waiting (the longest wait first, with its age), then the rest. Typing filters by name.

## What the next deploy costs

A second Script Filter, `deploys-plan.sh` (keyword `dcp`), reads `deploys plan --json`: the first
item is the sum ("3 builds, about $1.20"), then one item per project with its price. The numbers
are an estimate (minutes times the rate you set with `deploys price set <provider> <usd>`); a project without a price
is counted apart. ↵ shows the project in Deploy Center. It starts nothing. Set it up like the first
filter, with its own keyword.

## What a rollback would do

A third Script Filter, `deploys-rollback.sh` (keyword `dcr`), previews a rollback. Type part of a
name, press Tab to complete it ("web "), and the list shows the production deploy that is live
("Live now"), the deploy production would go back to, and the newest deploys (previews marked),
from `deploys history <project> 20 --json`. Vercel and Render name the exact deploy their
rollback picks (`deploys rollback <project> --dry-run --json`); for other hosts it is the newest
earlier production deploy of another commit that went live, a guess. Previews and failed or
running builds are never "live" or the target. `--dry-run` is sent only when `deploys help` names
it: before 0.17.0 the CLI passed it on to the real rollback. ↵ shows the project in Deploy Center.
It rolls nothing back: a rollback is done in Deploy Center, Raycast or the CLI, which ask first.
Set it up like the first filter, with its own keyword.

## Costs, journal, guard and site checks

Five more Script Filters, each read-only (they start, roll back and run nothing):

| Script | Keyword | What it shows |
|---|---|---|
| `deploys-costs.sh` | `dcc` | This month's Vercel charges (`deploys costs 31`), then each project of the last 7 days with its price and, where the count is known, the price of one build. ↵ shows the project in Deploy Center. Alfred keeps the answer for 5 minutes: the CLI makes one billing call per day. |
| `deploys-timeline.sh` | `dct` | What happened in the last 7 days, newest first (`deploys timeline --json`): deploys, failures, rollbacks, forced starts. Every word of the query must match. ↵ shows the project in Deploy Center. |
| `deploys-journal.sh` | `dcj` | Search the journal of the last 90 days (`deploys journal export`): every word of the query must be in the project, platform, result or text. Newest first, 40 at most. ↵ shows the project, ⌘C copies the line. |
| `deploys-guard.sh` | `dcg` | Is the guard on, when it ran last, what it did, the running allowances, and whether deploys are closed now (`deploys freeze`). It never runs the guard. |
| `deploys-sites.sh` | `dcs` | The fifteen site checks of the production sites (`deploys site-check`): the sum first, then each check, those with problems first, with the sites that need a look. ↵ opens the guide for that check, ⌘C copies its command (`deploys tls-check` …). Alfred keeps the answer for 10 minutes. |

Set each up like the first filter (Script Filter, `/bin/bash`, "with input as argv", the script with `"$1"`),
with its own keyword and an **Open URL** action with `{query}` for ↵ (the costs and journal items).

## Set it up

The quick way: build the finished workflow and double-click it (needs `python3`; on a Mac `xcode-select --install`).

```bash
integrations/alfred/build-workflow.sh     # writes ./DeployCenter.alfredworkflow
```

It has every keyword and modifier described here; the scripts are copied into it, so build it again after an update.
If `deploys` is not found, set `DEPLOYS` in the workflow's variables. Or set it up by hand:

1. Alfred Preferences → Workflows → **+** → Blank Workflow, name it "Deploy Center".
2. Add **Inputs → Script Filter**: keyword `dc`, Language `/bin/bash`, "with input as argv", and as
   script `"/path/to/deploy-center/integrations/alfred/deploys-filter.sh" "$1"`.
3. Connect it to **Actions → Open URL** with `{query}` (for ↵).
4. Add **Actions → Run Script** (`/bin/bash`, input as argv):
   `"/path/to/deploy-center/integrations/alfred/deploys-open.sh" "$1"`, and connect it with the
   ⌘ modifier.
5. For ⌥↵: add **Actions → Run Script** (`/bin/bash`, input as argv) with
   `"/path/to/deploy-center/integrations/alfred/deploys-error.sh" "$1"`, connect it with the ⌥ modifier,
   and connect its output to **Outputs → Copy to Clipboard** with `{query}`. It takes the same excerpt as
   `deploys ai`: from 10 lines before the first error line, 80 lines at most.
6. For ⌃↵: the same with `"/path/to/deploy-center/integrations/alfred/deploys-notes.sh" "$1"`, connected with the ⌃
   modifier and to **Copy to Clipboard**. A notes read that fails copies nothing (not half the notes).

The scripts find `deploys` in the Deploy Center app, then on `PATH` (Homebrew's folders are
added), or in `DEPLOYS` if you set it in the workflow's environment variables. A deploy stays in
Deploy Center, the terminal or Raycast, where it asks first. The search is in `find-cli.sh`, which every script reads
from its own folder: a script copied into the workflow folder needs `find-cli.sh` next to it.

Tested here: the filter's JSON against a stand-in `deploys` (`integrations/tests/run.sh`), and the costs, journal
and guard filters with `integrations/alfred/test.sh`. Not tested: inside Alfred.

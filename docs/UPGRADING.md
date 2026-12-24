# Upgrading

What to look at after an update, newest first. Settings, keys, journal and background jobs stay as they are unless this page
says otherwise: they are in `~/.config/deploys`, the keychain and `~/Library/LaunchAgents`, not in the app. The full list of
changes is the [changelog](../CHANGELOG.md).

## Before and after any update

```bash
deploys config export settings.json   # optional: your settings in one file, without keys
deploys doctor --text                 # after it: tools, logins and settings files, one line each
deploys jobs                          # every background job, and whether it is on
```

The app updates itself (**Check for Updates …**), Homebrew with `brew upgrade --cask --greedy deploy-center`, the CLI alone the way
you installed it (`deploys self-update --check` prints the command). You can skip releases. To go back, install an older release of the CLI with `install.sh --version <x.y.z>`, or
the older app from the [releases page](https://github.com/Pschmetzer/deploy-center/releases).

## To 0.18

- **Autofix runs on this Mac by default**, with your local `claude`, instead of in the cloud. Only if you use Autofix; back to the routine with `deploys autofix engine cloud`.
- **Pull request upkeep** (only if you turned it on) merges several pull requests of one base in a pass, one after the other: `deploys prs set train off` turns that off. A pull request whose conflict was resolved waits for a green Vercel preview build first, which costs build minutes: `deploys prs set cloudTypecheck off`.
- **Opus saving mode is on by default**: while the week's Claude usage runs ahead, idle desktop sessions on Opus are asked to use Sonnet. Off with `deploys opus-saver off`.
- **Claude checks use Haiku by default**; only repairs use Sonnet. Another model per kind of run goes into `models.json` in the config folder.

## To 0.17.1

- **`deploys prs check` tests up to 50 pull requests in one build** instead of 5. An old setting of 5 becomes 50; `--batch <n>` picks another number.

## To 0.14

- **There is no 0.13.0 to download.** Its changes are in the changelog under that number and came out with 0.14.0. Pin `0.14.0` where you meant `0.13.0`.

## To 0.12

- **`--when-green` waits for CI to appear.** A commit younger than 90 seconds without checks no longer counts as green; `DEPLOYS_CI_GRACE` sets the seconds. A repo without any CI may wait that long.

## To 0.10

- **MCP:** a client that cannot ask you before a deploy is refused. Claude Code can ask; for Claude Desktop set `DEPLOYS_MCP_CONFIRM=client`.
- **Team mode:** with an observers list and no GitHub login, everything that changes something is refused. Run `gh auth login`; in GitHub Actions, `GH_TOKEN` must be a token that can read `/user`, not `github.token`. An approving review counts only for the pull request's last commit.
- **An install without `lib/`** refuses to change anything while this Mac uses a shared `deploy-center.json`. Install the CLI with `install.sh` or Homebrew instead of copying the one file.
- **The app asks before a single deploy.** Settings → Deploy & guard → "Ask before a single deploy" turns it off.

[English](README.md) · [Deutsch](README.de.md)

# Starter files

The files a repo needs to work with Deploy Center without a Mac. Copy the whole folder, including
`.github/`, into a repo of your own. The daily schedule and the pull request comment are **off** until you
switch them on, so copying the files and adding secrets deploys nothing. The dependency bot is separate: its
pull requests can start preview builds at your host.

| File | What it does |
|---|---|
| `deploy-center.json` | The shared rules for your projects ([Team mode](../../docs/TEAM.md)). Change the made-up names to yours, or delete the file if you work alone. |
| `.github/workflows/daily-deploy.yml` | Every weekday, deploys what has commits that are not live. Run by hand, it only shows the list, unless you turn "dry run" off: then it deploys, with or without `DAILY_DEPLOY`. |
| `.github/workflows/claude-pr-ship-check.yml` | On each pull request, Claude comments "What this ships" ([how it works](../../docs/CLAUDE-IN-APP.md)). It needs your own Anthropic API key and costs money per run. |
| `.github/dependabot.yml` or `renovate.json` | Groups dependency updates, so they ask for fewer builds. Keep one, delete the other. |

## Switch it on

1. Change the project names in `deploy-center.json`.
2. Add the secrets named at the top of each workflow (**Settings → Secrets and variables → Actions**).
   For the daily deploy, also commit `deploys-config/vercel-repos.json` if you use Vercel.
3. Run **Daily deploy** once by hand with "dry run" on, and read the log.
4. Add the repository variable `DAILY_DEPLOY` with the value `true`. From then on the schedule deploys.
5. For the pull request comment, add the variable `SHIP_CHECK` with the value `true`.

**After a rollback** on your Mac, set `DAILY_DEPLOY` to `false`. The runner does not know about that rollback
and would deploy the same commit again. Set it back to `true` once a newer commit fixes the problem.

The daily deploy fits a private "ops" repo, the pull request comment your app's repo. Delete the
workflow you do not need. What is tested and what is not: [Examples](../README.md).

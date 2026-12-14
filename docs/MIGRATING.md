# Moving from auto-deploy to deploying by hand

A checklist for a team or a person who has "every push deploys" today and wants "one deploy a day, on purpose". It takes an afternoon for a few projects. [SAFE-START.md](SAFE-START.md) is the short tour; this page is the plan around it. Nothing here starts a build by itself: `deploys deploy-changed` only lists without `--yes`, while `deploys deploy <project>` starts its build when you run it (add `--dry-run` to see what would start first), as does a click in the app.

## 1. Find out what builds today

```bash
deploys doctor --text            # tools and logins, with the fix for each problem
deploys list                     # every project, and whether a push still deploys it
deploys triggers                 # builds nobody started from here, workflows that deploy, Blueprints
deploys simulate --days 30       # an estimate: a month of auto-deploy against one deploy a day
```

`deploys triggers` is the one that surprises people. These keep building after auto-deploy is off, because they do not use the Git connection:

- a GitHub Actions workflow that deploys (`vercel deploy`, a deploy hook `curl`, `render deploy`),
- a deploy hook someone pasted into a webhook (a CMS, a cron service),
- a Render Blueprint with auto-sync (add `autoDeployTrigger: off` to each service in `render.yaml`),
- pull request preview builds: on Vercel they stop with the Git connection; check whether your Render services have previews of their own.

Decide for each one: keep it, move it behind a click, or delete it.

## 2. Agree on the rule

Write down what "a deploy" means for the team before anyone turns anything off:

- **When**: one fixed time a day (`deploys schedule daily 17:30 --weekdays`), or by hand when someone needs a fix live. [SAFE-DEPLOY.md](SAFE-DEPLOY.md) covers deploy windows and freezes.
- **What**: only commits whose CI is green (`--when-green`), and which projects are never batched (`hold` rules, [CLI.md](CLI.md#rules)).
- **Who**: in team mode a shared `deploy-center.json` carries the same rules to every Mac, and observers can look but not deploy ([TEAM.md](TEAM.md)).

## 3. Turn it off, one project first

Follow [SAFE-START.md](SAFE-START.md): one project you can afford to have stale for a few minutes, a preview, then production, then push a commit and check that no build starts. Only then `--all`. Everything is written down so it can be undone: for Vercel the repo and branch go to `~/.config/deploys/vercel-repos.json` first ([AUTO-DEPLOY.md](AUTO-DEPLOY.md)).

## 4. Set up the daily deploy

```bash
deploys deploy-changed                       # shows what it would deploy
deploys deploy-changed --when-green --yes    # commits whose CI passed, and commits with no checks once the grace period (DEPLOYS_CI_GRACE, 90 s) has passed; waits for running checks
deploys schedule daily 17:30 --weekdays --when-green
```

`deploys plan` prints the same list with an estimate of the cost. `--when-green` is a CLI option; if you need a hard CI gate, also require status checks in branch protection. In the app: select the changed projects, check the commit messages in the confirmation, press **Deploy**.

## 5. Put the safety nets on

- `deploys deploy my-project && deploys verify my-project --path /health` asks the site after a deploy and rolls back when it answers 5xx or not at all. Use your real health path: with `--path`, a 4xx (a missing `/health`) counts as a failure too ([SAFE-DEPLOY.md](SAFE-DEPLOY.md)).
- `deploys guard schedule on` turns auto-deploy off again within 30 minutes when someone switches it back on ([GUARD.md](GUARD.md)). For a few hours of auto-deploy on purpose: `deploys autodeploy allow vercel my-project 4`.
- `deploys journal verify` checks the journal of what was started and by whom ([JOURNAL.md](JOURNAL.md)).

## 6. After a week

`deploys ledger` shows an estimate of the builds skipped and the money saved since auto-deploy went off ([SAVINGS.md](SAVINGS.md)). If a project needs to deploy faster than once a day, deploy it by hand (`deploys deploy my-project`) or allow auto-deploy for it; you do not have to go all the way back.

## Going back

First `deploys guard schedule off`, or the guard turns auto-deploy off again.

```bash
deploys vercel autodeploy-on my-project   # connects Git again from the remembered repo
deploys render autodeploy-on my-service   # auto-deploy "On Commit"
```

Name each project. `--all` turns on every service that is off, including ones that were manual before, and sets Render services to "On Commit" even if one used "After CI Checks Pass". For Render Blueprints also remove `autoDeployTrigger: off` from `render.yaml` and sync, or the next sync turns it off again.

Keep `~/.config/deploys/vercel-repos.json` until every Vercel project is connected again. What the other hosts do: [providers/README.md](providers/README.md).

## Moving a project to another host

A checklist for moving one project, say from Render to Vercel. Deploy Center reads both hosts, so you can keep the old one live until the new one has proven itself. Nothing here moves anything by itself.

1. **Compare first.** `deploys host-compare` sets the hosts side by side for your projects; `deploys cloud-fit` says which host suits what a project runs.
2. **Write down what the old host does for you:** `deploys env-age <project> --all` (the names of the variables and when they changed, never their values), `deploys crons` (cron jobs and scheduled functions), `deploys domains` (custom domains), `deploys triggers` (deploy hooks and workflows that call the old host), and the build settings in `vercel.json`, `render.yaml` or `netlify.toml`.
3. **Set the project up on the new host** with the same branch and root folder, turn its auto-deploy off (`deploys <host> off <project>`), copy the variables by hand from the old host's dashboard, and start the first build there with `deploys deploy <host>:<project>`.
4. **Check the new address before the domain moves:** `deploys site-check`, `deploys headers-check`, `deploys health-paths` and `deploys redirect-check` on the new URL; `deploys compare` sets the two builds side by side.
5. **Move the domain:** lower the DNS TTL a day before, then point the record at the new host. `deploys dns-check` and `deploys tls-check` show when the new answer and certificate are there.
6. **Move what calls the host:** deploy hooks in workflows and CMS webhooks (`deploys triggers` again), uptime checks, `deploys verify` addresses.
7. **Keep the old one for a week**, turned off for pushes, as the way back. Then delete it on the old host's dashboard; `deploys idle` lists what nobody deploys any more.

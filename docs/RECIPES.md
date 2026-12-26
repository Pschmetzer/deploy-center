# Recipes

Short answers to "how do I …", each a few commands to copy. Nothing here starts a build unless the line says `--yes` or names one project with `deploys deploy`; add `--dry-run` to see first. `deploy` and `rollback` ask [y/N] in a terminal; without one (cron, CI) they change nothing unless you pass `--yes`. Every command is in the [CLI reference](CLI.md).

## One deploy a day, only when CI is green

```bash
deploys plan --when-green                                # what would go out, and what it costs
deploys schedule daily 17:30 --when-green --weekdays     # then once a day, Monday to Friday
```

## No deploys on Friday afternoon or over the holidays

```bash
deploys freeze add fri 15:00 --reason "weekend"
deploys freeze add 2026-12-24 --reason "holiday"
deploys freeze                                           # what is closed, and whether it is closed now
```

## What waits, as a note for the team

```bash
deploys waiting --out waiting.md                         # commits, risk and pull requests per project
deploys notes my-project --format slack                  # release notes for one project
```

## Is it safe to ship this one?

```bash
deploys risk my-project                                  # green, yellow or red, and why
deploys explain my-project                               # why it counts as changed (or not)
deploys rollback my-project --dry-run                    # where a rollback would go, before you need it
```

## Ship one project and check it

```bash
deploys deploy my-project --dry-run                      # what would start
deploys deploy my-project --wait --yes                   # --yes: no question, a script needs it
deploys verify my-project --path /health                 # rolls back on a 5xx unless --no-rollback
```

## Find the address to check after a deploy

```bash
deploys health-paths my-project                          # which of /health, /healthz, /api/health … answers
```

## Something broke: go back

```bash
deploys rollback my-project --dry-run
deploys rollback my-project
deploys rollback-prs my-project                          # the pull requests that leave production with it
```

## Auto-deploy came back on somewhere

```bash
deploys guard --dry-run                                  # where a push would build again
deploys guard schedule on                                # check every 30 minutes and turn it off again
```

## Clean up after Autofix

```bash
deploys autofix-stale                                    # fix PRs whose project is green again, with the close command
```

## How much did it save?

```bash
deploys simulate --days 30                               # before: a month of auto-deploy against one deploy a day
deploys ledger                                           # after: builds and money saved since it was off
```

## Is the journal intact?

```bash
deploys journal verify
deploys journal report --month 2026-11
```

## Certificates and site checks

```bash
deploys certs --days 14
deploys site-check
```

## Three setups, and what `changed` says

`~/.config/deploys/providers.json` says which hosts are read. Do not write it by hand: `deploys providers` does. `deploys changed` only reads. The project names are made up; one commit waits in the repo `example/shop`.

**Only Vercel.** The projects whose Git connection is off are in `vercel-repos.json`; `autodeploy-off` writes it.

```bash
deploys providers disable render
```

```json
{ "enabled": ["vercel"] }
```

```text
PLATFORM  PROJECT   WAITING   PRS    NEWEST COMMIT
vercel    shop-web  1 commit  0 PRs  Add the order page
1 project, 1 commit, 0 pull requests waiting.
```

**Only Render.** It needs no file besides the key (`pbpaste | deploys render set-key`): Render itself keeps repo and branch.

```bash
deploys providers disable vercel
```

```json
{ "enabled": ["render"] }
```

```text
PLATFORM  PROJECT   WAITING   PRS    NEWEST COMMIT
render    shop-api  1 commit  0 PRs  Add the order page
1 project, 1 commit, 0 pull requests waiting.
```

**Both, from a monorepo.** Three projects build from `example/shop`: `shop-web` (`apps/web`) and `shop-docs` (`apps/docs`) on Vercel, `shop-api` (`apps/api`) on Render. The waiting commit changes only `apps/web/page.tsx`.

```json
{ "enabled": ["vercel", "render"] }
```

```text
PLATFORM  PROJECT   WAITING   PRS    NEWEST COMMIT
vercel    shop-web  1 commit  0 PRs  Add the order page
1 project, 1 commit, 0 pull requests waiting.
```

`shop-docs` and `shop-api` are not in the list: the commit changes nothing under their root folders. The folders of all projects of a repo count, on every host that is on. A path under none of them is shared code (a package, the lockfile), and every project of the repo waits for it. `deploys explain shop-api` says why a project does not wait. A command about one project or one host takes the folders of the other hosts from their last read, if that is less than a day old; without one, a project is listed rather than left out.

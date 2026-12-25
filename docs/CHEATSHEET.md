# Cheat sheet

The everyday commands of `deploys` on one sheet. Print this page (or save it as PDF) from your browser. Everything that starts a build or changes something needs you: a command with `--yes`, or an answer to its question. All commands: `deploys --help` and the [CLI reference](CLI.md).

## Look (starts nothing)

```bash
deploys changed  # merged, not live yet
deploys changed --why  # ... and why each one waits
deploys plan  # the same, with the cost of each build
deploys status --watch  # what is building or failed
deploys list  # every project of every platform
deploys why <p>  # why a project is not live
deploys diff <p>  # commits and files not live yet
deploys history <p>  # the last deploys
deploys logs <p> --errors  # the first error of the newest build
deploys timeline  # what happened, day by day
deploys is-live '#12'  # is that pull request live?
```

## Deploy and undo

```bash
deploys deploy <p> --wait  # one project, followed until live
deploys deploy-changed  # shows what would start
deploys deploy-changed --yes  # starts all of them
deploys follow  # watch what was just started
deploys rollback <p> --dry-run  # which deploy it would go back to
deploys rollback <p>  # back to the deploy before
deploys cancel <p>  # stop a running build
deploys verify <p>  # does the site answer?
```

## Auto-deploy and locks

```bash
deploys vercel autodeploy-off --all  # a push builds nothing
deploys vercel autodeploy-on <p>  # a push builds again
deploys render autodeploy-off --all  # the same on Render
deploys autodeploy allow all <p> 2  # on for two hours
deploys lock <p> "why" --for 2h  # no starts until then
deploys unlock <p>  # open it again
deploys freeze add fri 15:00  # closed from Friday 15:00
```

## Cost and failures

```bash
deploys costs 30  # Vercel charges, last 30 days
deploys simulate  # auto-deploy against once a day
deploys autofix --dry-run  # what would go to Claude
deploys schedule daily 09:00  # deploy once a day
```

## Setup and checks

```bash
deploys doctor --text  # tools and logins, with the fix
deploys creds  # do the keys work, how old
deploys certs  # TLS certificates about to expire
deploys providers  # platforms on and off
deploys config --diff  # what this machine changes
deploys journal verify  # is the history intact?
```

`<p>` is a project's name, or `<platform>:<name>` when two share it. Add `--json` to most listing commands for scripts.

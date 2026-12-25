# Cloudflare Workers in Deploy Center

Deploy Center shows your Workers with the state of their newest deployment or Workers Build, starts a build of the production branch by hand and rolls back to the version that served before. It never uploads code. Cloudflare **Pages** is a provider of its own ([cloudflare.md](cloudflare.md)).

## What you need

A Cloudflare API token that can read and edit Workers Scripts (read for the lists, edit for rollback) and Workers CI (read for builds and triggers, edit to start or cancel a build). The account is read from `CLOUDFLARE_ACCOUNT_ID`, else from `deploys cfworkers account <id>`, else it is the only account the token sees.

## Turn it on

```bash
deploys providers enable cfworkers
```

```bash
pbpaste | deploys cfworkers set-key
```

`set-key` tries the token against the API first and saves it in the keychain (`deploy-center-cfworkers`) only if Cloudflare takes it. `CFWORKERS_TOKEN`, else `CLOUDFLARE_API_TOKEN`, in the environment wins over the keychain. The token goes to curl on stdin, never as an argument.

## Site address

A custom domain of the Worker, else its `workers.dev` address where that is switched on. Zone routes are not read.

## Turn push-deploys off

Not available from here. The Workers Builds settings are changed in the dashboard; `deploys cfworkers autodeploy-off` says so and sends nothing.

## Deploy by hand

```bash
deploys cfworkers deploy <worker> --yes
```

This starts a Workers Build with the trigger that names exactly one branch (the production trigger; the preview trigger takes `*`). A Worker without such a trigger, or with several, is not started. `--sha <commit>` builds that commit with the production trigger's commands: Deploy Center does not check that the commit is on the branch. `--preview` and `--no-cache` are refused before anything is sent. `deploys cancel` stops a queued or running build. `deploys rollback` makes a new deployment of the version that served before, with all traffic; it is not forced, so what Cloudflare refuses (for example after a changed secret) stays refused. Rolling back twice brings back the version you left.

## Other commands

`deploys cfworkers list`, `deploys cfworkers latest <worker>`, `deploys cfworkers status <worker> <id>` (a deployment or a build id), `deploys logs <worker>` (the build log), `deploys cfworkers doctor`, `deploys cfworkers url <worker>`.

## Limits and rate limits

Not checked against a live account: this provider was written from Cloudflare's OpenAPI description and tested with fixtures, so a field name may need a small fix on first use. The live commit is known only when a successful build ran while the live deployment was made; a deployment made with wrangler has none. The list makes four reads per Worker, four Workers at a time. The doctor reports `expiresAt` (user tokens with an end date) and `rateLimit`.

## Undo

A rollback is undone by rolling back again, or by deploying in the dashboard. Revoke the token in the dashboard or remove the keychain item `deploy-center-cfworkers`, and run `deploys providers disable cfworkers`.

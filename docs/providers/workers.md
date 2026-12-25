# Cloudflare Workers in Deploy Center

Cloudflare builds a Worker from its repository on every push (Workers Builds). Deploy Center shows your Workers with the state of their newest build, turns those push builds off and starts a build by hand. It never uploads code: a Worker without a connected repository (deployed with `wrangler`) is listed and left alone.

## What you need

A Cloudflare API token with **Workers Builds Configuration: Edit** and **Workers Scripts: Read**. The token and the account are the ones of [Cloudflare Pages](cloudflare.md): one token with both rights serves both.

## Turn it on

```bash
deploys providers enable workers
```

```bash
pbpaste | deploys workers set-key
```

`CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` in the environment win. With several accounts: `deploys cloudflare account <id>`.

## Turn push-deploys off

```bash
deploys workers autodeploy-off <worker>
```

A Worker builds through triggers with branch filters (usually one for the production branch and one for previews). `autodeploy-off` adds `*` to the excluded branches of each, so no push builds, and keeps what was excluded before in `workers-off.json` in the config folder. `deploys workers autodeploy-on <worker>` puts exactly that back (`--dry-run` only says what it would do); a trigger this tool did not change stays as it is. `--all` switches every Worker off.

## Deploy by hand

```bash
deploys workers deploy <worker> --yes
```

This starts a build of the production branch on its trigger; `--sha <commit>` builds that commit. `deploys workers status <worker> <build id>` follows it: `queued`, then `initializing` and `running` count as building, then the outcome (`success`, `fail`, `cancelled`, `skipped`). `deploys cancel` stops a queued or running build. Previews, rollback and a build without the cache are refused before anything is sent.

## Other commands

`deploys workers list`, `deploys workers latest <worker>`, `deploys logs <worker>` (the build log), `deploys history <worker>`, `deploys workers url <worker>`, `deploys workers doctor`.

## Limits and rate limits

The list reads the triggers and the last builds of each Worker, four at a time (`DEPLOYS_PARALLEL`). The doctor reports `rateLimit` as Cloudflare sends it.

Not checked against a live account: this provider was written from Cloudflare's API schema and tested with fixtures. In particular, that a build started by hand is accepted while the trigger excludes every branch has not been seen for real: if Cloudflare refuses it, the command says so and nothing is built; switch the Worker on again to deploy.

## Undo

`deploys workers autodeploy-on <worker>`, or edit the branch filters under Settings > Builds of the Worker. Then `deploys providers disable workers`.

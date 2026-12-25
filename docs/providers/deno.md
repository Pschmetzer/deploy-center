# Deno Deploy in Deploy Center

Deno Deploy builds from its GitHub integration (or `deno deploy` in your CI). Deploy Center lists the apps of your organization with their newest revision, shows build logs and can **cancel a build**. It starts nothing: Deno's v2 API has no call that redeploys or promotes an existing revision.

> Written from Deno's own client (`@deno/sandbox` 0.13.2) and tested with fixtures, **not checked against a live account**. The older Deploy Classic API, which Deploy Center used before, was announced to shut down on 20 July 2026.

## What you need

An organization token (`ddo_…`) from the Deno Deploy console. Another kind of token also needs the organization: set `DENO_DEPLOY_ORG`, or `{"org":"<id>"}` in `~/.config/deploys/deno.json`.

## Turn it on

```bash
deploys providers enable deno
pbpaste | deploys deno set-key
```

`set-key` tries the token against the API first and saves it in the keychain (`deploy-center-deno`) only if Deno Deploy takes it. `DENO_DEPLOY_TOKEN` in the environment wins over the keychain. The token goes to curl on stdin, never as an argument.

## Commands

`deploys deno list`, `deploys deno latest <app>`, `deploys deno status <app> <revision id>`, `deploys deno logs <app> [lines] [revision id]`, `deploys deno cancel <app> <revision id>`, `deploys deno history <app>`, `deploys deno url <app>`, `deploys deno doctor`.

A revision is `queued`, `building`, `succeeded` (counts as ready), `failed` or `skipped` (counts as canceled). The API does not say which branch a revision came from, so "newest" can be a preview build. `deploy`, `rollback`, turning auto-deploy off, `--sha` and previews are refused before anything is sent: use `deno deploy` or the console.

## Limits and rate limits

The doctor reports `expiresAt` and `rateLimit` as `null`. The address of an app is the domain of its production timeline, if it has one.

## Undo

Deploy Center changes nothing on Deno Deploy except a cancel you asked for. Revoke the token in the console or remove the keychain item `deploy-center-deno`, and run `deploys providers disable deno`.

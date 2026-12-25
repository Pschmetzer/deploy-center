# Deno Deploy in Deploy Center

Deno Deploy builds from its GitHub integration (or `deno deploy` in your CI). Deploy Center shows the apps of one organization with their newest revision, the history, the build log, and can cancel a build that is still running. It **cannot start or roll back anything**: the public API takes uploaded files for a new deploy and has no call that builds your repo, redeploys or promotes a revision.

It speaks the API of the new Deno Deploy (`console.deno.com/api/v2`). Deploy Classic and its v1 API, which earlier versions of this provider used, have been shut down. **Not yet tried against a real account**: it was written from Deno's official SDK and is tested with stand-in answers.

## What you need

An organization token from the Deno Deploy console. The token names the organization. To make the console links point at your apps, also set the organization's name: `DENO_DEPLOY_ORG`, or `{"org":"<name>"}` in `~/.config/deploys/deno.json`. An old organization id (a UUID) from the earlier provider can be removed.

## Turn it on

```bash
deploys providers enable deno
```

```bash
pbpaste | deploys deno set-key
```

`set-key` tries the token against the API first and saves it in the keychain (`deploy-center-deno`) only if Deno Deploy takes it. `DENO_DEPLOY_TOKEN` in the environment wins over the keychain. The token goes to curl on stdin, never as an argument.

## Turn push-deploys off

Not available. The Git integration is changed in the console; `deploys deno autodeploy-off` says so and sends nothing.

## Deploys

`deploys deploy` and `deploys rollback` are refused for Deno Deploy and send nothing. Push to the branch, run `deno deploy`, or promote an earlier revision in the console.

## Other commands

`deploys deno list`, `deploys deno latest <app>`, `deploys deno status <app> <revision id>`, `deploys history <app>`, `deploys logs <app>` (the build log), `deploys cancel <app> <revision id>`, `deploys deno doctor`, `deploys deno url <app> [--dashboard]`.

## Limits

The list shows the newest revision, which may be a preview one; the API's revision list does not name a branch or a commit, so there is no "waiting commits" count. The address is the production domain, a custom one first. The doctor reports `expiresAt` and `rateLimit` as `null`.

## Undo

Nothing is changed on Deno Deploy except a build you cancel. Revoke the token in the console or remove the keychain item `deploy-center-deno`, and run `deploys providers disable deno`.

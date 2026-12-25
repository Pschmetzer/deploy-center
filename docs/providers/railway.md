# Railway in Deploy Center

Railway deploys a service when its connected branch gets a push. Deploy Center lists your services with the state of their newest deployment, and can **redeploy** a service, cancel a running deployment, go back to an earlier one and read a build log. It cannot turn the push trigger off (that is a setting of the service in Railway).

## What you need

An **account** or **workspace** token (railway.com/account/tokens). A project token cannot list projects and is not used. Railway has one GraphQL endpoint, `backboard.railway.com/graphql/v2`.

One service in one environment is one item. The environment is `production` if the project has one, otherwise its first. The item's id is `<service id>:<environment id>`; its name is the service name, or `project/service` where two projects use the same name.

## Turn it on

```bash
deploys providers enable railway
```

```bash
pbpaste | deploys railway set-key
```

The token is tried first (`projects` query) and saved in the keychain (`deploy-center-railway`) only if Railway takes it. `RAILWAY_API_TOKEN` in the environment wins. The token goes to curl on stdin; queries carry their ids as GraphQL variables, never in the query text.

## Turn push-deploys off

`deploys railway autodeploy-off <service>|--all` deletes the service's deployment trigger (the branch whose pushes Railway builds). It notes the trigger in `railway-triggers.json` in the config folder first, and `deploys railway autodeploy-on <service>|--all` makes it again from there (`--dry-run` says what it would turn on). Deploys from here name the commit themselves, so they need no trigger. A trigger you removed in Railway's own settings is not noted and not made again. `deploys guard` includes Railway once it is on.

## Deploy by hand

```bash
deploys railway deploy <service> --yes
```

For a service from a repository this builds the newest commit of its branch (`serviceInstanceDeployV2`; `--sha` with the full commit id builds that one). The branch is read with `gh`; without it, or without a repository, it is Railway's redeploy of the newest deployment (the same source, built again). The new deployment is looked up a few times (`DEPLOYS_RAILWAY_POLLS`, default 5, 2 s apart); if it is not listed yet the answer has no id and says so, and `deploys railway latest <service>` shows it later. `--preview` and `--no-cache` are refused.

- `deploys railway cancel <service> <deployment id>` cancels a deployment that is queued or building.
- `deploys railway rollback <service>` goes back to the newest deployment older than the live one that Railway still allows (`canRollback`). `deploys rollback <service> --dry-run` names it first and changes nothing.
- `deploys railway logs <service> 100 [deployment id]` prints the end of the build log.
- `deploys history <service> [n]` lists the newest deployments (at most 100) with time, state, commit and, where Railway names it, the reason; `--json` too. Railway gives no end time, so the build time stays `-`.

## Other commands

`deploys railway list`, `latest`, `status <service> <deployment id>`, `url <service> [--dashboard]`, `doctor`.

## Limits and rate limits

Phases: `INITIALIZING`, `QUEUED`, `WAITING`, `NEEDS_APPROVAL` are queued; `BUILDING`, `DEPLOYING` building; `SUCCESS` ready; `FAILED`, `CRASHED` failed; `REMOVED`, `REMOVING`, `SKIPPED` canceled. A service's `lastSha` is shown only while its newest deployment is live. Every call is one POST that is never repeated, so a timeout is reported, not retried. A GraphQL error (HTTP 200 with `errors`) is reported with its first message. The doctor reports `expiresAt` and `rateLimit` as `null`. Not checked against a live account; the GraphQL field names follow Railway's public schema and are tested with fixtures.

## Undo

Redeploys and rollbacks are ordinary Railway deployments; roll forward by redeploying. Revoke the token at railway.com/account/tokens and delete the keychain item `deploy-center-railway`.

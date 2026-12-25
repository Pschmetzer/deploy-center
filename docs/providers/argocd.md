# Argo CD in Deploy Center

Argo CD syncs your Kubernetes applications from Git. Deploy Center shows each application with its last sync and health, turns auto-sync off, and syncs, rolls back or stops a sync when you say so. It talks to the REST API of your Argo CD server; the `argocd` CLI is not needed.

Flux is not supported: it has no server API and keeps no history of deployments.

## What you need

The address of your Argo CD server (https) and a token of an account that may `get`, `sync` and `update` the applications. For an account with the `apiKey` capability:

```bash
argocd account generate-token --account deploycenter
```

## Turn it on

```bash
deploys providers enable argocd
```

```bash
deploys argocd set-url https://argocd.example.com
```

```bash
pbpaste | deploys argocd set-key
```

`ARGOCD_SERVER` and `ARGOCD_AUTH_TOKEN` in the environment win. An application outside the `argocd` namespace is written `namespace/name`.

## Turn auto-sync off

```bash
deploys argocd autodeploy-off <application>
```

This removes `spec.syncPolicy.automated` and keeps what it was in `argocd-off.json` in the config folder. `deploys argocd autodeploy-on <application>` puts exactly that back (`--dry-run` only says what it would do). `--all` switches every application off.

An application that is itself managed from Git (app of apps, ApplicationSet) gets its sync policy written back by its parent: change it in Git there.

## Deploy by hand

```bash
deploys argocd deploy <application> --yes
```

This starts a sync; `--sha <commit>` syncs that commit (Argo CD refuses another commit than the branch's while auto-sync is on). A sync that succeeded counts as building while the application is still `Progressing`, and as failed when it ends `Degraded`. `deploys cancel` stops a running sync.

## Rollback

`deploys rollback <application>` goes back to the deployment before the live one. Argo CD refuses a rollback while auto-sync is on: turn it off first.

## Limits

No build logs (Argo CD does not build) and no previews. The list is one request for all applications. `deploys argocd doctor` checks the server and the token.

Not checked against a live server: this provider was written from Argo CD's API schema and tested with fixtures. The server gives a sync no id, so a sync is named after its start time.

## Undo

`deploys argocd autodeploy-on <application>`, then `deploys providers disable argocd`.

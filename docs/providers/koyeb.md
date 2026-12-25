# Koyeb in Deploy Center

Koyeb builds from its Git integration (or a container image). Deploy Center shows your services with the state of their newest deployment and can **redeploy a service** with its current definition. It never builds another commit and never uploads code.

## What you need

A Koyeb API token (Organization settings, API) that can read services and deployments and redeploy a service.

## Turn it on

```bash
deploys providers enable koyeb
```

```bash
pbpaste | deploys koyeb set-key
```

`set-key` tries the token against the API first and saves it in the keychain (`deploy-center-koyeb`) only if Koyeb takes it. `KOYEB_TOKEN` in the environment wins over the keychain. The token goes to curl on stdin, never as an argument.

## Site address

A web service with a route gets the address of its app: the first active custom domain, else the `koyeb.app` one, plus the route's path. `verify`, the certificate, DNS and site checks then cover it. A worker has no address.

## Waiting commits

Repo and branch are read from the Git source of the live deployment, so the list can show the commits that are not live yet. A Docker service has none. A project with a known repo also falls under that repo's shared `deploy-center.json` (approvals, freezes), as on Vercel and Render: deploying needs read access to the repo.

## Turn push-deploys off

Not available. The Git integration is changed in the Koyeb console; `deploys koyeb autodeploy-off` says so and sends nothing.

## Deploy by hand

```bash
deploys koyeb deploy <service> --yes
```

The service is read first, then redeployed. The deploy id is the new deployment; `deploys koyeb status <service id> <deployment id>` follows it: `PENDING`, `STARTING` and similar count as building, `HEALTHY` as ready, `ERROR` as failed. `--sha`, `--preview`, `--no-cache` and rollback are refused before anything is sent. `deploys cancel` stops a deployment that is still being made (a finished one is refused with its state); `deploys logs <service>` shows the build log of the newest deployment (or of a given id), `--runtime` the log of the running service.

## Other commands

`deploys koyeb list`, `deploys koyeb latest <service id>`, `deploys koyeb doctor`, `deploys koyeb url <service id>`.

## Limits and rate limits

The doctor reports `expiresAt` and `rateLimit` as `null`. Not checked against a live account: this provider was written from the API reference and tested with fixtures, so a field name may need a small fix on first use. The list reads services 100 at a time (`limit` and `offset`), up to 2000.

## Undo

Nothing was changed on Koyeb except a redeploy. Revoke the token in the console or remove the keychain item `deploy-center-koyeb`, and run `deploys providers disable koyeb`.

# Dokploy in Deploy Center

Dokploy builds on your own server, on every push unless an application's "Auto Deploy" is off. Deploy Center turns that switch off and starts deploys when you say. It shows applications; Compose stacks and databases are not listed.

## What you need

The address of your Dokploy and an API key (Settings, Profile, API/CLI keys). The key acts as your user: it needs to read your projects and to create and cancel deployments.

## Turn it on

```bash
deploys providers enable dokploy
```

```bash
deploys dokploy set-url https://dokploy.example.com
pbpaste | deploys dokploy set-key
```

`set-key` tries the key first and saves it in the keychain (`deploy-center-dokploy`) only if Dokploy takes it. `DOKPLOY_URL` and `DOKPLOY_TOKEN` in the environment win. The key goes to curl on stdin, never as an argument. A plain `http://` instance is refused unless you set `DEPLOYS_ALLOW_HTTP=1`.

## Turn push-deploys off

```bash
deploys dokploy autodeploy-off <application> --yes
deploys dokploy autodeploy-off --all --yes
deploys dokploy autodeploy-on --all --dry-run
```

This sets `autoDeploy: false` on the application and changes nothing else. What this tool switched off is remembered in `dokploy-off.json`, and `autodeploy-on --all` switches exactly those back on.

## Deploy by hand

```bash
deploys dokploy deploy <application> --yes
```

Dokploy builds the head of the branch: `--sha`, `--preview` and `--no-cache` are refused before anything is sent. The start answers without an id, so the new deployment is looked up; while it waits in Dokploy's queue it is shown as `queued`.

Which commit is live is known only for deployments Dokploy started from a webhook (it writes the hash into the description). For others, "changed" compares the time of the last deploy with the newest commit.

## Cancel, rollback and logs

```bash
deploys dokploy cancel <application> --yes
deploys dokploy rollback <application> --yes
deploys dokploy logs <application> [lines] [<deployment id>]
```

`cancel` stops the running build. `rollback` needs "Rollback" turned on for the application in Dokploy; it keeps images from then on. Dokploy does not record a rollback as a new deployment, so the list still shows the newest build as live afterwards.

## Other commands

`deploys dokploy list`, `latest`, `url`, `doctor`, and `deploys history <application>`.

## Limits and rate limits

Dokploy keeps the newest ten deployments of an application. The list reads each application twice, four at a time (`DEPLOYS_PARALLEL`). Not checked against a live instance: written from Dokploy's published API description and server code and tested with fixtures.

## Undo

`deploys dokploy autodeploy-on --all --yes` gives the push deploys back. Delete the API key in Dokploy or remove the keychain item `deploy-center-dokploy`, and run `deploys providers disable dokploy`.

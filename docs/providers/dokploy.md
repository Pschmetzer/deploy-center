# Dokploy in Deploy Center

Dokploy builds on your own server on every push while an application's **Auto Deploy** is on. Deploy Center lists the applications of your instance, turns Auto Deploy off (and on again), starts deploys by hand, shows the build log and stops a running build. Compose services and databases are not listed.

It was written from Dokploy's `openapi.json` and is tested with stand-in answers. **Not yet tried against a real instance.**

## What you need

The address of your instance and an API key (Dokploy > Settings > API Keys).

## Turn it on

```bash
deploys providers enable dokploy
deploys dokploy set-url https://dokploy.example.com
```

```bash
pbpaste | deploys dokploy set-key
```

`set-key` tries the key against your instance first and saves it in the keychain (`deploy-center-dokploy`) only if it works. `DOKPLOY_URL` and `DOKPLOY_TOKEN` in the environment win. The key goes to curl on stdin, never as an argument. The address must be https; plain http is allowed for `localhost` or with `DEPLOYS_ALLOW_HTTP=1`.

## Turn push-deploys off

```bash
deploys dokploy autodeploy-off my-app        # or --all
deploys dokploy autodeploy-on my-app
```

This sets the application's Auto Deploy switch.

## Deploy by hand

`deploys deploy my-app` builds the branch of the application. Dokploy cannot be asked for a given commit, a preview or a build without cache. The API does not return the new deployment's id, so for a moment the deploy shows as queued.

## Cancel, logs, rollback

`deploys cancel` stops the running build of the application. `deploys logs my-app` shows the end of a build log. A rollback is not offered: use the button on the deployment in Dokploy.

## What the list shows

Repo and branch of GitHub, Bitbucket and plain Git sources (not GitLab or Gitea, whose address the API does not name). The live commit is read from the description Dokploy writes for a deployment (`Hash: …`); without it the column stays empty.

## Undo

`deploys dokploy autodeploy-on my-app`, then `deploys providers disable dokploy`. Delete the key in Dokploy and `security delete-generic-password -a "$USER" -s deploy-center-dokploy`.

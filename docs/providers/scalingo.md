# Scalingo in Deploy Center

Deploy Center shows your Scalingo apps with the state of their newest deployment, deploys the branch of the linked repository by hand and can switch its auto-deploy off. It never uploads code.

## What you need

A Scalingo API token (dashboard, Account, Tokens). A Scalingo token has no scopes: it can do what your account can do, so keep it in the keychain. The region is `osc-fr1`; set `SCALINGO_REGION` for another one (for example `osc-secnum-fr1`). One region is listed at a time.

## Turn it on

```bash
deploys providers enable scalingo
```

```bash
pbpaste | deploys scalingo set-key
```

`set-key` exchanges the token once at `auth.scalingo.com` and saves it in the keychain (`deploy-center-scalingo`) only if that works. `SCALINGO_API_TOKEN` in the environment wins over the keychain. The token and the short-lived bearer token it is exchanged for go to curl on stdin, never as arguments.

## Turn push-deploys off

```bash
deploys scalingo autodeploy-off <app>
```

This switches off the automatic deploy of the linked repository (`--all` for every app). `git push` to Scalingo still deploys: that is how you push to Scalingo itself. To switch it back on, use the app's deployment settings in the dashboard.

## Deploy by hand

```bash
deploys scalingo deploy <app> --yes
```

This is a manual deployment of the linked repository's branch. An app without a linked repository is deployed with `git push` and cannot be started from here. `--sha`, `--preview`, `--no-cache`, cancel and rollback are not available and are refused before anything is sent.

## Other commands

`deploys scalingo list`, `deploys scalingo latest <app>`, `deploys logs <app>` (the output of the newest deployment), `deploys scalingo doctor`, `deploys scalingo url <app>`.

## Limits and rate limits

Not checked against a live account: this provider was written from Scalingo's Go client and CLI and tested with fixtures, so a field name may need a small fix on first use. Your own apps and those of your organizations are listed. The live commit is taken from the newest successful deployment among the last 20 when its reference is a full commit hash. The doctor reports `expiresAt` and `rateLimit` as `null`.

## Undo

Switch auto-deploy back on in the dashboard. Revoke the token there or remove the keychain item `deploy-center-scalingo`, and run `deploys providers disable scalingo`.

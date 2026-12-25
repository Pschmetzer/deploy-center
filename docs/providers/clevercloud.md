# Clever Cloud in Deploy Center

Clever Cloud builds what you push to an application's git remote, or to a linked GitHub repository. Deploy Center shows your applications and those of your organisations with the state of their newest deployment, and can **start a deployment** by hand: of the commit Clever Cloud has, or of another commit it already received. It never uploads code.

## What you need

A Clever Cloud API token. The Clever Tools CLI makes one (it asks for your account password; a token lasts at most a year):

```bash
clever tokens create deploy-center
```

The token can do what your account can do. It is used against Clever Cloud's API Bridge, `api-bridge.clever-cloud.com`.

## Turn it on

```bash
deploys providers enable clevercloud
```

```bash
pbpaste | deploys clevercloud set-key
```

`set-key` tries the token against the API first and saves it in the keychain (`deploy-center-clevercloud`) only if Clever Cloud takes it. `CC_API_TOKEN` in the environment wins over the keychain. The token goes to curl on stdin, never as an argument.

## Turn push-deploys off

Not available. A push to the Clever Cloud remote (or to a linked GitHub repository) starts a deployment; `deploys clevercloud autodeploy-off` says so and sends nothing.

## Deploy by hand

```bash
deploys clevercloud deploy <application> --yes
deploys clevercloud deploy <application> --sha <full commit id> --yes
deploys clevercloud deploy <application> --no-cache --yes
```

An application is addressed by its name or its id (`app_…`). `--sha` takes all 40 characters of a commit Clever Cloud already has. `--no-cache` builds without the build cache. The new deployment's id is the deploy id: `deploys clevercloud status <application> <deployment id>` follows it (`WIP` is building, `OK` ready, `FAIL` failed, `CANCELLED` canceled). `--preview` and rollback are refused before anything is sent. To go back, deploy the earlier commit with `--sha`.

## Other commands

```bash
deploys clevercloud cancel <application> <deployment id>
```

Only a deployment that is still running can be cancelled. Build logs are not read from here: use the Console or `clever logs`.

`deploys clevercloud list`, `deploys clevercloud latest <application>`, `deploys history <application>`, `deploys clevercloud doctor`, `deploys clevercloud url <application>`.

## Limits and rate limits

The doctor reports `expiresAt` and `rateLimit` as `null`. The list reads the account summary, one application list per owner (at most 100 organisations) and the last 10 entries of each application's deployment history. Not checked against a live account: this provider was written from Clever Cloud's own clients (`@clevercloud/client`, `clever-tools`) and tested with fixtures, so a field name may need a small fix on first use.

## Undo

Nothing was changed on Clever Cloud except a deployment you started or cancelled. Revoke the token (`clever tokens revoke <id>`), remove the keychain item `deploy-center-clevercloud`, and run `deploys providers disable clevercloud`.

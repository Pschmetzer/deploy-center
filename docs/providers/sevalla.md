# Sevalla in Deploy Center

Sevalla builds an application on every push while its **Automatic deployment** switch is on. Deploy Center lists your applications, turns that switch off so nothing builds by itself, and starts a deploy when you say. Kinsta's application hosting is Sevalla now, so this is also the way for applications you had at Kinsta.

## What you need

A Sevalla API key that may read and change applications and their deployments.

## Turn it on

```bash
deploys providers enable sevalla
pbpaste | deploys sevalla set-key
```

`SEVALLA_API_TOKEN` in the environment works too. The key is kept in the keychain item `deploy-center-sevalla` and never passed as an argument.

## Turn push-deploys off

```bash
deploys sevalla autodeploy-off <application> --yes
deploys sevalla autodeploy-off --all --yes
deploys sevalla autodeploy-on --all --dry-run
```

This sets the application's `auto_deploy` field and nothing else. `autodeploy-on --all` switches on exactly the applications this tool switched off. Applications from a public repository or a Docker image have no such switch.

## Deploy by hand

```bash
deploys sevalla deploy <application> --yes
deploys sevalla deploy <application> --sha <full commit id> --yes
deploys sevalla deploy <application> --no-cache --yes
```

Without `--sha` Sevalla builds the newest commit of the application's default branch.

## Cancel, roll back, logs

```bash
deploys sevalla cancel <application> --yes
deploys sevalla rollback <application> --yes
deploys sevalla logs <application> [lines] [<deployment id>]
deploys sevalla logs <application> [lines] --runtime
```

A rollback is Sevalla's own: the newest successful deployment of a different commit, reusing its build. You cannot choose another one.

## Other commands

`deploys sevalla list`, `latest`, `url`, `doctor`, and `deploys history <application>`.

## Limits and rate limits

Applications only: static sites, databases and preview apps are not listed. A list costs three requests per application, and at most 2000 applications are read. `history` and the rollback target look at the newest 25 deployments. Not checked against a live account: written from Sevalla's published API description and tested with fixtures.

## Undo

`deploys sevalla autodeploy-on --all --yes` switches automatic deployment on again. Delete the API key in Sevalla or the keychain item `deploy-center-sevalla`, and run `deploys providers disable sevalla`.

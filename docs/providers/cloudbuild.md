# Google Cloud Build in Deploy Center

A Cloud Build trigger that runs on push is what deploys to Cloud Run (and anywhere else your build config sends it) every time you push. Deploy Center lists your triggers, disables them so nothing builds by itself, and runs one for a branch or a commit when you say.

## What you need

A Google Cloud project id, the region of your triggers (`global` unless you chose one) and an access token of an account with the Cloud Build Editor role. To read build logs the account also needs to read the log bucket.

## Turn it on

```bash
deploys providers enable cloudbuild
export CLOUDBUILD_PROJECT=my-project
export CLOUDBUILD_ACCESS_TOKEN_CMD='gcloud auth print-access-token'
```

A token lasts about an hour, so a command that prints a fresh one is the comfortable way. `CLOUDBUILD_ACCESS_TOKEN` or `GOOGLE_OAUTH_ACCESS_TOKEN` work too. Project and region can stand in `cloudbuild.json` in the config folder instead: `{"project":"my-project","location":"europe-west1"}`.

## Turn push-deploys off

```bash
deploys cloudbuild autodeploy-off <trigger> --yes
deploys cloudbuild autodeploy-off --all --yes
deploys cloudbuild autodeploy-on --all --dry-run
```

This sets the trigger's `disabled` flag and nothing else. `--all` takes the triggers that run on a push; pull request checks, manual, webhook and schedule triggers are left alone. `autodeploy-on --all` enables exactly the triggers this tool disabled.

## Deploy by hand

```bash
deploys cloudbuild deploy <trigger> --yes
deploys cloudbuild deploy <trigger> --sha <full commit id> --yes
```

This runs the trigger (`triggers.run`), also a disabled one. Without `--sha` the trigger has to name one branch (`^main$`); a pattern such as `release/.*` needs the commit.

## Cancel and logs

```bash
deploys cloudbuild cancel <trigger> --yes
deploys cloudbuild logs <trigger> [lines] [<build id>]
```

Logs are read from the build's log bucket. A build that logs only to Cloud Logging has no file there; the command names its console page. There is no rollback: build the earlier commit, or move Cloud Run traffic to an earlier revision in the console.

## Other commands

`deploys cloudbuild list`, `latest`, `url`, `doctor`, and `deploys history <trigger>` (with the build time, which is what Cloud Build bills).

## Limits and rate limits

A repository is known for GitHub App triggers and for triggers with a GitHub, GitLab or Bitbucket source address; other triggers are listed without one and never count as "changed". Not checked against a live project: written from Google's published API description and tested with fixtures.

## Undo

`deploys cloudbuild autodeploy-on --all --yes` enables the triggers again. Remove the role from the account or the keychain item `deploy-center-cloudbuild`, and run `deploys providers disable cloudbuild`.

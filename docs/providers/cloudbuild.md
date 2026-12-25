# Google Cloud Build and Cloud Run in Deploy Center

A Cloud Build trigger runs on every push until it is disabled, and each run costs build minutes. Deploy Center lists the triggers of one project and region, disables them (and enables them again), runs one by hand (also for a given commit), shows the build log and cancels a running build. For a trigger that deploys a Cloud Run service, the service's address is shown.

It goes through the `gcloud` CLI and its login. No key is read or stored. It is tested with a stand-in for `gcloud` and **has not yet been tried against a real project**. One assumption to check on first use: that Google runs a disabled trigger when asked by hand. If it refuses, `deploys deploy` says so and nothing is started.

## What you need

The `gcloud` CLI, signed in (`gcloud auth login`), with permission to read and edit build triggers and to start builds.

## Turn it on

```bash
deploys providers enable cloudbuild
deploys cloudbuild set-project my-project europe-west1
```

`DEPLOYS_GCP_PROJECT` and `DEPLOYS_GCP_REGION` win over the saved values. Without a project `gcloud`'s own is used, without a region `global`. One project and one region at a time.

## Turn push-builds off

```bash
deploys cloudbuild autodeploy-off my-trigger     # or --all
deploys cloudbuild autodeploy-on my-trigger
```

`gcloud` has no single "disabled" switch for every kind of trigger, so the trigger is read, `disabled` is set, and it is imported again with everything else as it was.

## Run by hand

`deploys deploy my-trigger` runs it on its branch. `--sha <commit>` (the full 40 characters) builds that commit. A trigger whose branch filter is a pattern needs `--sha`.

## Cancel, logs, rollback

`deploys cancel` cancels a running build, `deploys logs my-trigger` shows the end of its log. A rollback is not offered: move the Cloud Run service's traffic to an earlier revision in the console.

## What the list shows

Repo and branch of GitHub triggers, connected (2nd gen) repositories and manual triggers. The live commit is that of the newest successful build. The address comes from the Cloud Run service named by the trigger's `_SERVICE_NAME` and `_DEPLOY_REGION`.

## Undo

`deploys cloudbuild autodeploy-on my-trigger`, then `deploys providers disable cloudbuild`.

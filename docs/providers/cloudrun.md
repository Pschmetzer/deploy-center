# Cloud Run in Deploy Center

Cloud Run runs container images. Deploy Center shows your services with the state of their newest revision, can **redeploy the latest revision** and can **send traffic back** to an earlier one. It never builds code and never uploads anything.

## What you need

An OAuth access token of an account that may read services and revisions and update a service (for example the Cloud Run Developer role, which also needs permission to act as the service's runtime service account), the project id and the regions your services run in.

```bash
export CLOUDRUN_PROJECT=my-project CLOUDRUN_REGIONS=europe-west1
export CLOUDRUN_ACCESS_TOKEN_CMD='gcloud auth print-access-token'
```

Instead of the variables, `cloudrun.json` in the config folder can hold `{"project":"my-project","regions":["europe-west1"]}`. The API lists one region per call, so name every region you use.

## Turn it on

```bash
deploys providers enable cloudrun
```

`CLOUDRUN_ACCESS_TOKEN` or `GOOGLE_OAUTH_ACCESS_TOKEN` work too. `gcloud auth print-access-token | deploys cloudrun set-key` saves a token in the keychain (`deploy-center-cloudrun`), but it lasts about an hour. The token goes to curl on stdin, never as an argument.

## Turn push-deploys off

Not available. A continuous deployment is a Cloud Build trigger or your CI; `deploys cloudrun autodeploy-off` says so and sends nothing.

## Deploy by hand

```bash
deploys cloudrun deploy <service> --yes
```

A redeploy makes a new revision from the service's template, with every image pinned to the digest the latest revision runs. A tag that has moved since brings no new code in. Only the template is sent, with the service's `etag`. It is refused while a rollout is running, when the image digest cannot be read, and when the traffic is pinned to named revisions (the new one would serve nothing). A service id is `<service>.<region>`.

```bash
deploys cloudrun rollback <service>
```

Rollback sends all traffic to the newest ready revision that is older than the live one (the API does not say whether it ever served traffic). The traffic then stays pinned; send it to the latest revision again with `gcloud run services update-traffic <service> --region <region> --to-latest`. `--sha`, `--preview`, `--no-cache`, cancel and logs are refused before anything is sent.

## Other commands

`deploys cloudrun list`, `deploys cloudrun status <service id> <revision or operation id>`, `deploys cloudrun history <service>` (revisions), `deploys cloudrun doctor`, `deploys cloudrun url <service id>`.

## Limits and rate limits

The doctor reports `expiresAt` and `rateLimit` as `null`. Not checked against a live account: this provider was written from the Admin API v2 discovery document and tested with fixtures. The list reads up to 2000 services per region. Build logs are in Cloud Logging, which is not read here.

## Undo

A redeploy and a rollback are changes to the service: use the Revisions tab in the console to move traffic. Remove the keychain item `deploy-center-cloudrun` and run `deploys providers disable cloudrun`.

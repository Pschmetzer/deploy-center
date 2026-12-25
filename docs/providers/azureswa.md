# Azure Static Web Apps in Deploy Center

Deploy Center shows your static web apps with the state of their production environment and their address. It is **read-only**: the Azure Resource Manager API has no call that builds or redeploys a site again, so deploy, cancel and rollback are refused. A site is deployed by its repository workflow.

## What you need

An access token for Azure Resource Manager of an account that can read static web apps (the Reader role is enough), and the subscription id.

```bash
export AZURE_SUBSCRIPTION_ID=<subscription id>
export AZURE_ACCESS_TOKEN_CMD='az account get-access-token --query accessToken -o tsv'
```

Instead of the variable, `azureswa.json` in the config folder can hold `{"subscription":"<subscription id>"}`.

## Turn it on

```bash
deploys providers enable azureswa
```

`AZURE_ACCESS_TOKEN` works too. `az account get-access-token --query accessToken -o tsv | deploys azureswa set-key` saves a token in the keychain (`deploy-center-azureswa`) if it fits there, but it lasts about an hour. The token goes to curl on stdin, never as an argument.

## Turn push-deploys off

Not available. Disable the workflow in the repository; `deploys azureswa autodeploy-off` says so and sends nothing.

## Deploy by hand

Not available: push to the site's branch or run its workflow. `deploy`, `cancel`, `rollback`, `logs`, `--sha` and `--preview` are refused before anything is sent.

## Other commands

`deploys azureswa list`, `deploys azureswa status <site id> <environment>`, `deploys azureswa latest <site id>`, `deploys azureswa doctor`, `deploys azureswa url <site id>`. A site id is `<name>.<resource group>`; `default` is the production environment.

## Limits and rate limits

The doctor reports `expiresAt` and `rateLimit` as `null`. Not checked against a live account: this provider was written from the Azure REST API specification (version 2025-03-01) and tested with fixtures. Resource groups with letters outside ASCII are listed with an error. The list reads at most 20 pages.

## Undo

Nothing is changed on Azure. Remove the keychain item `deploy-center-azureswa` and run `deploys providers disable azureswa`.

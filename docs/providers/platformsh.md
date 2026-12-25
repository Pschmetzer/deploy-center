# Platform.sh in Deploy Center

Platform.sh (now Upsun) builds what you push to a project's git repository. Deploy Center shows your projects with the state of the newest deploy of their production environment (the default branch) and can **redeploy** that environment by hand. A redeploy uses the code the environment already has: it never builds another commit and never uploads code.

## What you need

An API token from the Console (My profile, API tokens). The token can do what your account can do. Deploy Center exchanges it at `auth.upsun.com` for a short-lived access token and talks to `api.upsun.com`; the access token is kept in memory for one command and never written anywhere.

## Turn it on

```bash
deploys providers enable platformsh
```

```bash
pbpaste | deploys platformsh set-key
```

`set-key` logs in with the token first and saves it in the keychain (`deploy-center-platformsh`) only if that works. `PLATFORMSH_CLI_TOKEN` or `UPSUN_CLI_TOKEN` in the environment wins over the keychain. Both tokens go to curl on stdin, never as arguments. `PLATFORMSH_API` and `PLATFORMSH_AUTH` set other addresses (`https://` only).

## Turn push-deploys off

Not available. A push to the project (or its source integration) starts a build; `deploys platformsh autodeploy-off` says so and sends nothing.

## Deploy by hand

```bash
deploys platformsh deploy <project> --yes
```

A project is addressed by its title or its id. The production environment is read first; if it offers no redeploy (not active, or your role does not allow it) nothing is started. The new activity's id is the deploy id: `deploys platformsh status <project> <activity id>` follows it (`pending` is queued, `in_progress` building, `complete` with `success` ready, with `failure` failed, `cancelled` canceled). `--sha`, `--preview`, `--no-cache` and rollback are refused before anything is sent.

## Other commands

```bash
deploys platformsh cancel <project> <activity id>
deploys platformsh logs <project> [lines] [<activity id>]
```

`cancel` works while the activity offers it. `logs` shows the end of an activity's log, of the newest deploy without an id. The log of an activity that is still running may take longer than the 30 seconds it is waited for.

`deploys platformsh list`, `deploys platformsh latest <project>`, `deploys history <project>`, `deploys platformsh doctor`, `deploys platformsh url <project>`.

## Limits and rate limits

Each command logs in once, so following a build logs in on every check. The list reads the project list (at most 20 pages) and three documents per project. The doctor reports `expiresAt` and `rateLimit` as `null`. Not checked against a live account: this provider was written from the source of Platform.sh's and Upsun's own clients and tested with fixtures, so a field name may need a small fix on first use.

## Undo

Nothing was changed on Platform.sh except a redeploy you started or an activity you cancelled. Delete the token in the Console or remove the keychain item `deploy-center-platformsh`, and run `deploys providers disable platformsh`.

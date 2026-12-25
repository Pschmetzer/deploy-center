# Bitbucket as a source

Deploy Center counts what is merged but not live: the commits between the live commit and the branch, the pull requests among them, and the pull requests still open. For a project whose repo is on Bitbucket Cloud (bitbucket.org) it reads Bitbucket for this, the same way it reads GitHub and GitLab.

## Set up

Create an access token for the repository or the workspace with read access to repositories and pull requests, then keep it in the macOS keychain. It is tried first and saved only when Bitbucket takes it:

```bash
pbpaste | deploys bitbucket set-token     # deploys bitbucket forget-token removes it
```

`BITBUCKET_TOKEN` works too and wins over the keychain (for CI or Linux). With an Atlassian API token of your own account instead, also set `BITBUCKET_EMAIL`. Without a token Bitbucket repositories are not read: lists show them with "Bitbucket needs a token".

The token is sent only to `api.bitbucket.org` (and to `bitbucket.org` for the copy `deploys check` clones), on stdin, so it never shows in the process list. The app starts the script itself and does not see the variables of your shell profile: in the app, use the keychain.

## What works

What waits (commits, pull requests, authors, risk), open pull requests, `details`, `ci` (the commit's build statuses) and `risk`. In the JSON, `.repo` is `bitbucket.org/workspace/name`. Vercel's Git link and the repo address other hosts give are both understood.

## What does not

Bitbucket Server and Data Center. `secrets`, `env-check` and `twin-check` read GitHub only; pipe a diff to `deploys secrets --stdin` instead. Build fixes and pull request commands (`autofix`, `prs`) are GitHub only. Not checked against a live account: written from Atlassian's API description and tested with fixtures.

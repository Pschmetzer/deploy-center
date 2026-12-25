# Bitbucket as a source

For a project whose repo is on Bitbucket Cloud (bitbucket.org), Deploy Center reads Bitbucket for
what is merged but not live: the newest commit of the branch, the commits and pull requests since
the live commit, the files they change, the open pull requests and the build statuses. The fields
are the same as for GitHub and GitLab.

**Not yet tried against a real Bitbucket account.** It was built from Atlassian's published API
description and is tested with stand-in answers. If something looks wrong, say so in an issue.

## Which projects

A platform must name the repo: Netlify, AWS Amplify, DigitalOcean and Argo CD do
(`bitbucket.org/<workspace>/<repo>`). A Vercel project connected to Bitbucket is shown without a
repo, as before: how Deploy Center would deploy it again is not known. Bitbucket Data Center
(your own server) is not supported.

## The key

A public repository needs none. For a private one, save an access token with read access to
repositories and pull requests (and pipelines, for build statuses):

```bash
pbpaste | deploys bitbucket set-token     # deploys bitbucket forget-token removes it
```

A repository or workspace access token is saved as it is. A personal API token needs your
Atlassian account's email in front, written `email:token`. `BITBUCKET_TOKEN` (with
`BITBUCKET_EMAIL` for a personal token) also works and wins over the keychain. The key goes to
curl on stdin and only to `api.bitbucket.org`.

## What works, and what does not

| Works | Not for Bitbucket |
| --- | --- |
| waiting commits and pull requests, ahead or behind | `deploys check` and `deploys scan` (GitHub and GitLab) |
| `details`, `diff` links, `risk`, `ci` and `--when-green` | secret scanning of the comparison (pipe a diff into `deploys secrets --stdin`) |
| open pull requests (all, drafts, bots; up to 500) | autofix and pull request automation (GitHub) |

Build status comes from the commit statuses, which Bitbucket Pipelines and most CI services write.

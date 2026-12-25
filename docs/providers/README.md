# Hosts and what they can do

What each host supports, from the `caps` each provider file reports (`deploys providers --json`).
Vercel and Render are on by default; the others are opt-in (`deploys providers enable <host>`).

| Host | Turn auto-deploy off | Deploy a given commit (`--sha`) | Cancel | Rollback | Build logs | Preview deploys |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| [Vercel](vercel.md) | yes | yes | yes | yes | yes | yes |
| [Render](render.md) | yes | yes | yes | yes | yes | no |
| [Netlify](netlify.md) | yes | no | yes | yes | no | yes |
| [Cloudflare Pages](cloudflare.md) | yes | no | no | yes | yes | yes |
| [Cloudflare Workers](workers.md) | yes | yes | yes | no | yes | no |
| [Argo CD](argocd.md) | yes | yes | yes | yes | no | no |
| [AWS Amplify](amplify.md) | yes | yes | yes | yes | yes | yes |
| [DigitalOcean App Platform](digitalocean.md) | yes | no | yes | yes | yes | no |
| [Coolify](coolify.md) | yes | yes | yes | yes | yes | no |
| [Fly.io](fly.md) | no | no | no | no | no | no |
| [Railway](railway.md) | yes | yes | yes | yes | yes | no |
| [Heroku](heroku.md) | no | no | no | yes | yes | no |
| [Firebase Hosting](firebase.md) | no | no | no | yes | no | no |
| [GitHub Pages](ghpages.md) | no | no | yes | yes | yes | no |
| [Koyeb](koyeb.md) | no | no | yes | no | yes | no |
| [Northflank](northflank.md) | no | yes | yes | no | yes | no |
| [Azure Static Web Apps](azureswa.md) | no | no | no | no | no | no |
| [Clever Cloud](clevercloud.md) | no | yes | yes | no | no | no |
| [Cloud Run](cloudrun.md) | no | no | no | yes | no | no |
| [Platform.sh](platformsh.md) | no | no | yes | no | yes | no |
| [Scalingo](scalingo.md) | yes | no | no | no | yes | no |
| [Deno Deploy](deno.md) | no | no | yes | no | yes | no |
| [Deploy hook](hook.md) | no | no | no | no | no | no |

`deploys history <name> [n]` lists the last deploys (time, state, commit, trigger, build time; `--json` too) on every host except Fly.io (its API keeps no release list), Azure Static Web Apps (only the current state of an environment) and deploy hooks (no API behind them).

Fly.io, Heroku and Firebase Hosting have no build service behind their API: "deploy" restarts the machines or dynos (Fly.io, Heroku) or makes an existing version live (Firebase Hosting), and never builds or uploads code. Koyeb and Railway redeploy the newest deployment or the service, and GitHub Pages dispatches the site's workflow. Cloud Run makes a new revision of the latest one. Azure Static Web Apps is read-only: nothing can be started there. Their pages say exactly what each does.

A "no" is what the host's API allows today or what Deploy Center has not checked against a live
account; the page of each host says which. A deploy hook only starts a build: a 2xx answer counts as ready.

Host pages follow roughly the same order: what it saves you, setup (with the token permissions it needs),
turning push-deploys off, deploying, other commands, undo (Amplify calls it Rollback, Coolify lists its commands in one section). To add a host, see [PROVIDERS.md](../PROVIDERS.md).

## Page template

Copy this outline for a new host page (the headings in this order, `deploys <host> …` commands in code):

```markdown
# <Host> in Deploy Center

One or two sentences: what it saves you, and what Deploy Center does not do for this host.

## What you need
The token or login, and the exact permissions or scopes it needs (say "read" and "write" separately).

## Turn it on
`deploys providers enable <host>`, then `pbpaste | deploys <host> set-key`.

## Turn push-deploys off
What `autodeploy-off` changes on the host, and what it leaves alone.

## Deploy by hand
`deploys <host> deploy <project>`; what `--sha`, `--preview`, cancel and rollback do here (or "not available" and why).

## Other commands
Logs, doctor, selftest, anything only this host has.

## Limits and rate limits
What the host's API allows today, and what was not checked against a live account.

## Undo
How to put the old setting back (the command if there is one, else the steps in the host's dashboard), and where Deploy Center keeps the old setting.
```

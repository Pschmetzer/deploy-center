# Receiver: what waits, without a Mac

[Deutsch](README.de.md)

A small receiver for GitHub's push webhook. It notes every commit on the default branch as waiting, and takes it off the list when `deploys` started a deploy with it. No Mac, no GitHub App and no key of a host: it cannot start, stop or change a deploy.

| Address | Who calls it | Needs |
|---|---|---|
| `POST /github` | GitHub, on every push | the webhook's secret (`GITHUB_WEBHOOK_SECRET`) |
| `POST /live` | the hook `post-deploy-live.sh`, after a production start | `LIVE_TOKEN` |
| `GET /waiting` | you: JSON, `?format=text`, or `?format=badge` for a shields.io endpoint | `READ_TOKEN` |

An address whose secret is not set answers with an error, it is never open. Use three different random values, for example from `openssl rand -hex 32`.

## As a Cloudflare Worker

1. Copy this folder and rename `wrangler.toml.example` to `wrangler.toml`.
2. `npx wrangler kv namespace create WAITING` prints an id: put it into `wrangler.toml`.
3. `npx wrangler secret put GITHUB_WEBHOOK_SECRET`, and the same for `LIVE_TOKEN` and `READ_TOKEN`.
4. `npx wrangler deploy` prints the address.

## On your own server

Node 20 or newer, no packages. With the three values in the environment:

```bash
node local.mjs --port 8787 --file waiting.json
```

It listens on `127.0.0.1` only. GitHub needs an HTTPS address: put your reverse proxy or a tunnel in front.

## Connect it

- GitHub: repository (or organization) settings, Webhooks, Add webhook. Payload URL `https://<address>/github`, content type `application/json`, the secret from above, only the push event.
- `deploys`: copy `post-deploy-live.sh` to `~/.config/deploys/hooks.d/post-deploy-live`, `chmod 700` it, set `WAITING_URL` and `WAITING_TOKEN`, and name the repo of each project in `~/.config/deploys/waiting-repos.json`: `{"example-web": "example-org/example-web"}`.

## What it does not know

- It starts empty: commits pushed before the webhook existed are not on the list.
- A deploy started without `deploys` (in the host's dashboard, by a push) stays on the list until someone reports it to `/live`.
- The hook runs when a deploy starts. If the build fails, the commits are off the list all the same; `deploys changed` knows better.
- A forced push (an amend, a rebase) keeps what waited before and marks the list "history rewritten": commits that no longer exist can stay until the new head is live.
- The case of a repo's name does not matter (`Acme/Web` is `acme/web`).
- It keeps the repo's name, and per commit the id, the first line, the author's name and the time, at most 200 commits a repo.
- As a Worker, two pushes to one repo within the same second can overwrite each other: Cloudflare KV has no locks. `local.mjs` handles one after the other.

The tests (`integrations/tests/worker.test.mjs`) run the code in Node with a stand-in for KV. It has not been tried on a Cloudflare account yet.

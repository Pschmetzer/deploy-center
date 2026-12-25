# vercel shim

[Deutsch](README.de.md)

A walk-through with examples: [Stop the Vercel CLI asking you to log in again](https://deploycenter.app/guides/stop-the-vercel-cli-asking-you-to-log-in-again/).

A small `vercel` in front of the real Vercel CLI. It hands the token that Deploy Center keeps in the Mac keychain
(`deploys vercel set-key`) to every `vercel` run, so a plain `vercel` in your shell no longer opens the
"Authorize Device" page when the CLI login has expired after a few hours.

```bash
install -m 755 integrations/vercel-shim/vercel ~/.local/bin/vercel
```

`~/.local/bin` must come before the real CLI in your `PATH` (`command -v vercel` then shows the shim).

## What it does

- It looks for the next `vercel` in `PATH` that is not the shim (also not a second copy of it, or a symlink to it)
  and runs that with your arguments, unchanged.
- The token goes to the CLI in its environment (`VERCEL_TOKEN`), never on its command line, so `ps` does not show it.
- `vercel login`, `vercel logout`, `vercel help` and `vercel --version` pass through without reading the keychain.
- `vercel build` and `vercel dev` run your project's code, so they get no token either. If they ask you to sign in, that is why: sign in with `vercel login`.
- An explicit `VERCEL_TOKEN` wins: the keychain is not read.
- Without a keychain entry, or on Linux (no `security` command), the CLI runs as it is.
- It deploys nothing on its own: it runs exactly the `vercel` command you typed.

| Setting | |
|---|---|
| `VERCEL_REAL_BIN` | The real CLI, when the search in `PATH` finds the wrong one. |
| `VERCEL_KEYCHAIN` | The keychain service (default `deploy-center-vercel`, what `deploys vercel set-key` writes). |
| `DEPLOY_CENTER_VERCEL_SHIMS` | Set by the shim itself: the shims a run went through. A shim that meets itself again stops with exit 127 and a message instead of calling itself forever. |

If it stops with "the real vercel CLI was not found", install the CLI (`npm i -g vercel`) or set `VERCEL_REAL_BIN`.

Tests: `integrations/tests/vercel-shim.sh` (stand-ins for `vercel` and `security`, no network).

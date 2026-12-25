# Deploy Center for Neovim

[Deutsch](README.de.md)

A walk-through with examples: [Deploy status and deploys by hand in Neovim](https://deploycenter.app/guides/deploy-status-and-deploys-in-neovim/).

What waits, what builds and what failed on Vercel, Render and every other host `deploys` knows, inside Neovim: a
project list, "why is it not live?", the build log, "is this commit live yet?" and a statusline segment `✗1 ⚙1 ⏳3`.
It reads with `deploys status --json --no-github` and `deploys changed --json`, like the SwiftBar plugin and the prompt
segment. The one command that starts something, `:DeploysDeploy`, asks first. Neovim 0.9 or newer.

## Install

With lazy.nvim, from a clone of this repo:

```lua
{ dir = "~/src/deploy-center/integrations/neovim", config = function() require("deploy-center").setup() end }
```

Or by hand: `cp -R integrations/neovim ~/.local/share/nvim/site/pack/deploy-center/start/deploy-center`.

It needs the `deploys` CLI. It looks for it in `setup({ cli = "…" })`, then `$DEPLOYS`, then inside `Deploy Center.app`
in `/Applications` or `~/Applications`, then on `PATH` (also `/opt/homebrew/bin` and `/usr/local/bin`).

## Commands

| Command | What it does |
|---|---|
| `:Deploys` | The list: failed first, then building, then waiting (with the number of commits), then live. In it: `<CR>` the actions of the row, `w` why it is not live, `l` the build log, `d` deploy (asks first), `r` read again, `q` close. |
| `:DeploysWhy {project}` | `deploys why`: what holds it back (snooze, lock, window, a failure, a hold rule) and the command that clears it. |
| `:DeploysLog {project}` | `deploys logs`: the newest build log. |
| `:DeploysLive [commit or #PR]` | `deploys is-live`: on which projects it is live, since when. Without an argument: `HEAD` of the current directory's repo. |
| `:DeploysDeploy {project}` | Asks "Deploy … to production now?", then runs `deploys <host> deploy <project> --yes`. Cancel starts nothing. |

`:help deploy-center` has the same in Neovim. Project names complete with Tab once the list was read. A name that exists on two hosts is written `platform:name`.

## Health

`:checkhealth deploy-center` says whether the CLI was found, which version it is, whether `jq` is installed and which logins `deploys doctor` sees. It only reads.

## Statusline

```lua
vim.o.statusline = "%f %m%=%{v:lua.require'deploy-center'.statusline()} %l:%c"
```

With lualine: `sections = { lualine_x = { function() return require("deploy-center").statusline() end } }`.

It never waits: it shows what the last read found and starts one read in the background when that is older than
`refresh` seconds. Nothing is shown while everything is live.

## Settings

```lua
require("deploy-center").setup({
  cli = nil,        -- path to deploys; default: $DEPLOYS, the app, PATH
  lang = nil,       -- "de" or "en"; default: $DEPLOYS_LANG, then Neovim's language
  refresh = 300,    -- seconds before the statusline reads again
  timeout = 60,     -- seconds before a reading command is stopped (a deploy gets 300)
})
```

The CLI runs with `NO_COLOR=1` and without a terminal. Keys stay where the CLI keeps them (keychain or environment);
the plugin never sees them.

## Tests

`integrations/tests/neovim.sh` runs headless Neovim against a stand-in `deploys` (no network, no accounts): the
order of the list, a name on two hosts, why, is-live, that Cancel starts nothing and Deploy starts only the provider's
deploy, German texts, a CLI that fails and a CLI that is missing. Not tested: inside your own Neovim setup.

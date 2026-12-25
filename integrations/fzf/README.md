# Pick a project with fzf

[Deutsch](README.de.md)

A walk-through with a tmux popup: [Pick and deploy a project with fzf](https://deploycenter.app/guides/pick-and-deploy-a-project-with-fzf/).

`deploys-fzf.sh` puts every project in an [fzf](https://github.com/junegunn/fzf) list: failed first, then building,
then waiting with its commit count, then live. The preview shows `deploys why` for the line you are on: what holds it
back and the command that clears it. Enter prints the project as `platform:name`, so the picker fits into other
commands. For people who live in the terminal and do not want to type project names.

```text
  ⏳ shop-web  vercel  4 commit(s) waiting     │ shop-api: the newest build failed. deploys logs shop-api
> ✗ shop-api  render  failed                   │
  enter: print  ctrl-l: log  ctrl-o: open  …   │
```

## Install

It needs `fzf` and `jq` (`brew install fzf jq`) and the `deploys` CLI, which it finds inside Deploy Center.app, then on
PATH.

```bash
mkdir -p ~/.local/bin
cp integrations/fzf/deploys-fzf.sh ~/.local/bin/
chmod +x ~/.local/bin/deploys-fzf.sh
```

## Use

```bash
deploys-fzf.sh                          # pick one; prints vercel:shop-web
deploys logs "$(deploys-fzf.sh)"        # the build log of the one you pick
deploys diff "$(deploys-fzf.sh)"        # what is between live and the branch
```

| Key | What it does |
|---|---|
| Enter | Prints the project and ends. |
| ctrl-l | The newest build log in your pager (`$PAGER`, default `less -R`), keys masked by the CLI. |
| ctrl-o | Opens the project's site (`deploys open`). |
| ctrl-r | Reads the projects again. |
| ctrl-d | Asks "Deploy shop-web (vercel) to production now? [y/N]"; only `y` or `yes` runs `deploys vercel deploy shop-web --yes`. Anything else starts nothing. |
| Esc | Ends without printing anything (exit 130). |

## Settings

| Variable | What it does |
|---|---|
| `DEPLOYS` | The CLI to run. Default: the one inside Deploy Center.app, then `deploys` on PATH. |
| `DEPLOYS_LANG` | `de`: the list, the header and the question in German. |
| `DEPLOYS_FZF_OPTS` | More fzf options, for example `--height 60% --reverse`. |

## Safety

The list and the preview only read (`deploys status --json --no-github`, `deploys changed --json`, `deploys why`).
The one thing that starts something is ctrl-d, and it asks first in the terminal; a freeze, observer mode or a missing
approval still stops it with the CLI's own reason. Tests: `integrations/tests/run.sh` (a stand-in `deploys`, no
network).

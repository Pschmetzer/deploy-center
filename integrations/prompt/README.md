# Shell prompt and tmux

A walk-through with examples: [Deploys in Raycast, Alfred, SwiftBar and your prompt](https://deploycenter.app/guides/deploys-in-raycast-alfred-swiftbar-and-your-prompt/).

A short segment for your shell prompt or the tmux status line: `✗1 ⚙1 ⏳3` (newest deploy failed, building, commits
waiting; a count that is 0 is left out), nothing when everything is live. For people who live in the terminal. It
deploys nothing.

`deploys-prompt.sh` never makes the prompt wait: it prints what the last refresh found, from a small cache file, and
when that is older than 5 minutes it starts one refresh in the background. The refresh reads
`deploys status --json --no-github` and `deploys changed --json` (ignored and snoozed projects do not count), the
same as the SwiftBar plugin and the Alfred filter.

```bash
integrations/prompt/deploys-prompt.sh             # the segment from the cache; refreshes it in the background when old
integrations/prompt/deploys-prompt.sh --refresh   # read the CLI now (a few seconds), then print
integrations/prompt/deploys-prompt.sh --tmux      # with tmux colours: red when something failed
```

Copy the file somewhere on your machine first, for example `~/.local/bin/deploys-prompt.sh`, and make it executable.

## Starship

```toml
[custom.deploys]
command = "~/.local/bin/deploys-prompt.sh"
when = true
format = "[$output]($style) "
style = "yellow"
```

## zsh and bash

```bash
# zsh, in ~/.zshrc: on the right of the prompt
setopt PROMPT_SUBST
RPROMPT='$(~/.local/bin/deploys-prompt.sh)'
```

```bash
# bash, in ~/.bashrc
PS1='$(~/.local/bin/deploys-prompt.sh) '"$PS1"
```

## fish

```fish
# ~/.config/fish/functions/fish_right_prompt.fish
function fish_right_prompt
    ~/.local/bin/deploys-prompt.sh
end
```

## tmux

```text
# ~/.tmux.conf
set -g status-right '#(~/.local/bin/deploys-prompt.sh --tmux) %H:%M'
set -g status-interval 60
```

## Waybar, Polybar and i3blocks (Linux)

The CLI runs on Linux too. For Waybar, `--waybar` prints one JSON line: the counts as `text`, a tooltip in words, and a
`class` (`failed`, `building`, `waiting`, `live`, `unknown`) to colour it. The module hides itself while everything is
live.

```json
"custom/deploys": {
  "exec": "~/.local/bin/deploys-prompt.sh --waybar",
  "return-type": "json",
  "interval": 60
}
```

```css
#custom-deploys.failed { color: #e5534b; }
```

Polybar (`type = custom/script`, `exec = ~/.local/bin/deploys-prompt.sh`, `interval = 60`) and i3blocks
(`command=~/.local/bin/deploys-prompt.sh`, `interval=60`) take the plain segment. `DEPLOYS_LANG=de` gives the Waybar
tooltip in German.

## Settings

| Variable | What it does |
|---|---|
| `DEPLOYS` | The CLI to run. Default: the one inside Deploy Center.app, then `deploys` on PATH. |
| `DEPLOYS_PROMPT_TTL` | Seconds before the cache counts as old and a refresh starts. Default 300. |
| `DEPLOYS_PROMPT_DIR` | Where the cache (`prompt.json`) lives. Default `${XDG_CACHE_HOME:-~/.cache}/deploy-center`. |
| `DEPLOYS_LANG` | `de`: the `--waybar` tooltip in German. |

The cache holds only the three counts and the time; no project names. A refresh that cannot read the projects writes
nothing, so the prompt keeps the last counts and tries again at the next prompt. Two prompts at once start one refresh
(a lock folder next to the cache).

## Safety

It only reads. It never starts a build, a deploy or a rollback. Tests: `integrations/tests/run.sh` (a stand-in
`deploys`, no network).

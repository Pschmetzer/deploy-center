# Shell prompt and tmux

[Deutsch](README.de.md)

A walk-through with examples: [Deploys in Raycast, Alfred, SwiftBar and your prompt](https://deploycenter.app/guides/deploys-in-raycast-alfred-swiftbar-and-your-prompt/). On Linux: [Deploy status on Linux: Waybar, rofi and tmux](https://deploycenter.app/guides/deploy-status-on-a-linux-desktop-waybar-rofi-and-tmux/).

A short segment for your shell prompt or the tmux status line: `✗1 ⚙1 ⏳3` (newest deploy failed, building, commits
waiting; a count that is 0 is left out), nothing when everything is live. For people who live in the terminal. The
same counts go into a status bar: SketchyBar on the Mac, Waybar, Polybar or i3blocks on Linux (see below). It
deploys nothing.

`deploys-prompt.sh` never makes the prompt wait: it prints what the last refresh found, from a small cache file, and
when that is older than 5 minutes it starts one refresh in the background. The refresh reads
`deploys status --json --no-github` and `deploys changed --json` (ignored and snoozed projects do not count), the
same as the SwiftBar plugin and the Alfred filter.

```bash
integrations/prompt/deploys-prompt.sh             # the segment from the cache; refreshes it in the background when old
integrations/prompt/deploys-prompt.sh --refresh   # read the CLI now (a few seconds), then print
integrations/prompt/deploys-prompt.sh --tmux      # with tmux colours: red when something failed
integrations/prompt/deploys-prompt.sh --prometheus  # the counts as Prometheus metrics (see below)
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

## Nushell

```nu
# in config.nu: on the right of the prompt
$env.PROMPT_COMMAND_RIGHT = {|| run-external $"($env.HOME)/.local/bin/deploys-prompt.sh" }
```

## Claude Code status line

Claude Code runs a command for its status line and shows the first line it prints; the session's details come in as
JSON on stdin. Save this as `~/.claude/deploys-statusline.sh` (executable): the model's name, then the segment.

```bash
#!/bin/bash
model="$(jq -r '.model.display_name // empty' 2>/dev/null)"
printf '%s %s\n' "$model" "$(~/.local/bin/deploys-prompt.sh)"
```

and in `~/.claude/settings.json`:

```json
{ "statusLine": { "type": "command", "command": "~/.claude/deploys-statusline.sh" } }
```

The script answers from the cache at once, so the status line never waits for a platform.

### The load of the Mac

`--mac` prints "Mac yellow, load 2.1" (load per core) while this Mac is yellow or red, and nothing while it is green. It reads
the status the perf agent writes every minute (`deploys perf install --yes`) and measures nothing itself; a status older than
5 minutes is not shown. `DEPLOYS_LANG=de` for German. In the status line of Claude Code, next to the counts:

```bash
printf '%s %s %s\n' "$model" "$(~/.local/bin/deploys-prompt.sh)" "$(~/.local/bin/deploys-prompt.sh --mac)"
```

## tmux

```text
# ~/.tmux.conf
set -g status-right '#(~/.local/bin/deploys-prompt.sh --tmux) %H:%M'
set -g status-interval 60
```

## Zellij

With the [zjstatus](https://github.com/dj95/zjstatus) plugin, a command widget puts the counts in Zellij's status bar.
zjstatus runs the command without a shell, so `bash -c` expands the `~`. Grant the plugin the permission to run
commands when Zellij asks.

```kdl
// in the zjstatus plugin block of your layout
format_right               "{command_deploys}"
command_deploys_command    "bash -c '~/.local/bin/deploys-prompt.sh'"
command_deploys_format     "{stdout}"
command_deploys_interval   "60"
command_deploys_rendermode "static"
```

## WezTerm

The same counts on the right of WezTerm's tab bar. WezTerm updates the status every second; the script answers from its
cache, so that costs nothing.

```lua
-- ~/.wezterm.lua (next to your config; it starts with: local wezterm = require 'wezterm')
wezterm.on('update-right-status', function(window, pane)
  local ok, out = wezterm.run_child_process({ wezterm.home_dir .. '/.local/bin/deploys-prompt.sh' })
  window:set_right_status(ok and out:gsub('%s+$', '') or '')
end)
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

## Xfce, KDE and GNOME panels (Linux)

For the Xfce panel, add a **Generic Monitor** item with the command `~/.local/bin/deploys-prompt.sh --genmon` and a
period of 60 seconds. `--genmon` prints the counts in `<txt>` (red when something failed), the same tooltip as Waybar
in `<tool>`, and nothing while everything is live. To open the [rofi menu](../rofi/README.md) on a click, set
`DEPLOYS_GENMON_CLICK` in the command: `env DEPLOYS_GENMON_CLICK="$HOME/.local/bin/deploys-rofi.sh --menu"
~/.local/bin/deploys-prompt.sh --genmon`. KDE's **Command Output** widget and GNOME extensions such as Executor take
the plain segment.

## SketchyBar (macOS)

`sketchybar-deploys.sh` is a [SketchyBar](https://felixkratz.github.io/SketchyBar/) plugin built on the same cache: the
counts as the item's label, red when something failed, yellow while something builds, blue when only commits wait. The
item hides itself while everything is live. Copy it next to `deploys-prompt.sh` (it looks there first, then on PATH).

```bash
# ~/.config/sketchybar/sketchybarrc
sketchybar --add item deploys right \
           --set deploys update_freq=60 script="$HOME/.local/bin/sketchybar-deploys.sh" \
                         click_script="open -a 'Deploy Center'"
```

The colours are yours to set; see Settings below.

## Hammerspoon (macOS)

A menu bar item from [Hammerspoon](https://www.hammerspoon.org/) with the same counts, ✓ while everything is live; a
click opens Deploy Center.

```lua
-- ~/.hammerspoon/init.lua
local deploys = hs.menubar.new()
local function refreshDeploys()
  local out = hs.execute(os.getenv("HOME") .. "/.local/bin/deploys-prompt.sh") or ""
  out = out:gsub("%s+$", "")
  deploys:setTitle(out ~= "" and out or "✓")
end
deploys:setClickCallback(function() hs.application.launchOrFocus("Deploy Center") end)
refreshDeploys()
deploysTimer = hs.timer.doEvery(60, refreshDeploys)   -- global, so it is not collected
```

## Übersicht (macOS)

The same counts on the desktop with [Übersicht](https://tracesof.net/uebersicht/), ✓ while everything is live. Save
the file in Übersicht's widgets folder (menu bar icon → Open Widgets Folder):

```jsx
// ~/Library/Application Support/Übersicht/widgets/deploys.jsx
export const command = "$HOME/.local/bin/deploys-prompt.sh"
export const refreshFrequency = 60000   // ms
export const className = `
  right: 16px; bottom: 12px; padding: 4px 10px; border-radius: 8px;
  font: 13px -apple-system, sans-serif; color: #fff; background: rgba(0, 0, 0, .45);
`
export const render = ({ output }) => <div>{(output || "").trim() || "✓"}</div>
```

## Prometheus (node_exporter)

For the full set per project (waiting commits and their age, failures, auto-deploy) use `deploys metrics --out <file>`,
see [Deploy metrics in Grafana](https://deploycenter.app/guides/prometheus-metrics-for-deploys/). `--prometheus` is the lighter one: it prints the counts as Prometheus metrics for node_exporter's
[textfile collector](https://github.com/prometheus/node_exporter#textfile-collector): one gauge per state, whether the
waiting count could be read, and when the counts were read. No project names. Before the first read it prints nothing.
Point node_exporter at the folder with `--collector.textfile.directory`.

```bash
# crontab -e: every 5 minutes, written atomically so node_exporter never reads half a file
*/5 * * * * ~/.local/bin/deploys-prompt.sh --refresh --prometheus > /var/lib/node_exporter/deploys.prom.tmp && mv /var/lib/node_exporter/deploys.prom.tmp /var/lib/node_exporter/deploys.prom
```

```text
deploycenter_prompt_projects{state="failed"} 1
deploycenter_prompt_projects{state="building"} 0
deploycenter_prompt_projects{state="waiting"} 3
deploycenter_prompt_waiting_known 1
deploycenter_prompt_read_timestamp_seconds 1765700000
```

An alert on `deploycenter_prompt_projects{state="failed"} > 0`, or on `time() - deploycenter_prompt_read_timestamp_seconds > 1800` when the
reads stop, goes wherever your Alertmanager sends.

## Settings

| Variable | What it does |
|---|---|
| `DEPLOYS` | The CLI to run. Default: the one inside Deploy Center.app, then `deploys` on PATH. |
| `DEPLOYS_PROMPT_TTL` | Seconds before the cache counts as old and a refresh starts. Default 300. |
| `DEPLOYS_PROMPT_DIR` | Where the cache (`prompt.json`) lives. Default `${XDG_CACHE_HOME:-~/.cache}/deploy-center`. |
| `DEPLOYS_LANG` | `de`: the `--waybar` and `--genmon` tooltip in German. |
| `DEPLOYS_GENMON_CLICK` | A command for `--genmon` to run when the panel item is clicked, for example `deploys-rofi.sh --menu`. |
| `DEPLOYS_SKETCHYBAR_COLOR_FAILED`, `DEPLOYS_SKETCHYBAR_COLOR_BUILDING`, `DEPLOYS_SKETCHYBAR_COLOR_WAITING` | The SketchyBar label colours as `0xAARRGGBB`. Default red, yellow and blue. |
| `DEPLOYS_PROMPT_SCRIPT` | The `deploys-prompt.sh` the SketchyBar plugin runs. Default: the one next to it, then on PATH. |

The cache holds only the three counts and the time; no project names. A refresh that cannot read the projects writes
nothing, so the prompt keeps the last counts and tries again at the next prompt. Two prompts at once start one refresh
(a lock folder next to the cache). When the cache is older than three times `DEPLOYS_PROMPT_TTL`, the Waybar and Xfce
genmon tooltips say how old the numbers are.

## Safety

It only reads. It never starts a build, a deploy or a rollback. Tests: `integrations/tests/run.sh` (a stand-in
`deploys`, no network).

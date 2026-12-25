# Deploys in rofi, wofi, fuzzel or dmenu

[Deutsch](README.de.md)

A walk-through with Waybar and tmux: [Deploy status on Linux: Waybar, rofi and tmux](https://deploycenter.app/guides/deploy-status-on-a-linux-desktop-waybar-rofi-and-tmux/).

`deploys-rofi.sh` puts every project in a launcher menu on Linux: failed first, then building, then waiting with its
commit count, then live. Pick one, then what to do with it: why it is not live, open the site, the newest build log
in a terminal, or deploy to production. Deploy asks a second time, and that menu starts on "No". For people on i3,
Sway, Hyprland or another tiling setup who start everything from a launcher.

```text
Deploys  ✗ shop-api  render  failed         shop-api  Why is it not live?
         ⏳ shop-web  vercel  4 commit(s) …           Open the site
         ✓ docs-web  vercel  live                     Newest build log (in a terminal)
                                                      Deploy to production …
```

## Install

It needs the `deploys` CLI, `jq`, and `deploys-fzf.sh` from [integrations/fzf](../fzf/README.md), which makes the
list (fzf itself is not needed). Copy both next to each other:

```bash
mkdir -p ~/.local/bin
cp integrations/rofi/deploys-rofi.sh integrations/fzf/deploys-fzf.sh ~/.local/bin/
chmod +x ~/.local/bin/deploys-rofi.sh ~/.local/bin/deploys-fzf.sh
```

## Use

With rofi, as a mode of its own (rofi before 1.7.6 spells `-modes` as `-modi`):

```bash
rofi -show deploys -modes "deploys:$HOME/.local/bin/deploys-rofi.sh"
```

With any dmenu-style menu, which reads lines and prints the picked one:

```bash
deploys-rofi.sh --menu                                  # rofi -dmenu -i
DEPLOYS_MENU="wofi --dmenu" deploys-rofi.sh --menu      # Wayland
DEPLOYS_MENU="fuzzel --dmenu" deploys-rofi.sh --menu
DEPLOYS_MENU="bemenu -i" deploys-rofi.sh --menu
DEPLOYS_MENU="dmenu -i -l 15" deploys-rofi.sh --menu
```

A key in Sway or i3 (`~/.config/sway/config`, `~/.config/i3/config`):

```text
bindsym $mod+Shift+d exec rofi -show deploys -modes "deploys:~/.local/bin/deploys-rofi.sh"
```

| Pick | What it does |
|---|---|
| Why is it not live? | Shows `deploys why` above the list: what holds it back and the command that clears it. |
| Open the site | `deploys open`, then the menu closes. |
| Newest build log (in a terminal) | `deploys logs` in your pager, in a new terminal window. Keys are masked by the CLI. |
| Deploy to production … | A second menu: "No, do not deploy" (first) or "Yes, deploy shop-web (vercel) to production now". Only the yes row runs `deploys vercel deploy shop-web --yes`; a notification (`notify-send`) tells whether it started. |

## Settings

| Variable | What it does |
|---|---|
| `DEPLOYS` | The CLI to run. Default: `deploys` on PATH, then the one inside Deploy Center.app. |
| `DEPLOYS_LANG` | `de`: the menus in German. |
| `DEPLOYS_MENU` | The menu for `--menu`, with its options. Default: `rofi -dmenu -i`. The script adds `-p` and a prompt. |
| `DEPLOYS_TERMINAL` | The terminal for the build log, for example `foot`, `kitty` or `alacritty`; it is started with `-e`. Default: `$TERMINAL`, then `x-terminal-emulator`. |
| `DEPLOYS_FZF_SCRIPT` | Where `deploys-fzf.sh` is, if it is not next to this script, in `../fzf` or on PATH. |

## Safety

The list, the actions menu and "Why is it not live?" only read (`deploys status --json --no-github`,
`deploys changed --json`, `deploys why`). The one thing that starts something is the yes row of the second menu; a
freeze, observer mode or a missing approval still stops it with the CLI's own reason, which the notification shows.
Tests: `integrations/tests/run.sh` (a stand-in `deploys` and a stand-in menu, no network).

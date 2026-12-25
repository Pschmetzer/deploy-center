# Deploys in rofi, wofi, fuzzel oder dmenu

[English](README.md)

Eine Anleitung mit Waybar und tmux: [Deploy-Status unter Linux: Waybar, rofi und tmux](https://deploycenter.app/de/anleitungen/deploy-status-auf-dem-linux-desktop-waybar-rofi-und-tmux/).

`deploys-rofi.sh` zeigt alle Projekte in einem Launcher-Menü unter Linux: Fehlgeschlagenes zuerst, dann Bauendes, dann
Wartendes mit der Zahl der Commits, dann Live. Such dir eins aus, dann, was damit passieren soll: warum es nicht live
ist, die Seite öffnen, das neueste Build-Log in einem Terminal oder in Produktion deployen. Deployen fragt ein zweites
Mal, und dieses Menü steht auf „Nein“. Für alle mit i3, Sway, Hyprland oder einem anderen Tiling-Setup, die alles aus
einem Launcher starten.

```text
Deploys  ✗ shop-api  render  fehlgeschlagen   shop-api  Warum ist es nicht live?
         ⏳ shop-web  vercel  4 Commit(s) …             Seite öffnen
         ✓ docs-web  vercel  live                       Neuestes Build-Log (im Terminal)
                                                        In Produktion deployen …
```

## Installieren

Es braucht die `deploys`-CLI, `jq` und `deploys-fzf.sh` aus [integrations/fzf](../fzf/README.de.md), das die Liste
liefert (fzf selbst ist nicht nötig). Kopiere beide nebeneinander:

```bash
mkdir -p ~/.local/bin
cp integrations/rofi/deploys-rofi.sh integrations/fzf/deploys-fzf.sh ~/.local/bin/
chmod +x ~/.local/bin/deploys-rofi.sh ~/.local/bin/deploys-fzf.sh
```

## Benutzen

Mit rofi, als eigener Modus (rofi vor 1.7.6 schreibt `-modes` als `-modi`):

```bash
rofi -show deploys -modes "deploys:$HOME/.local/bin/deploys-rofi.sh"
```

Mit jedem Menü im dmenu-Stil, das Zeilen liest und die gewählte ausgibt:

```bash
deploys-rofi.sh --menu                                  # rofi -dmenu -i
DEPLOYS_MENU="wofi --dmenu" deploys-rofi.sh --menu      # Wayland
DEPLOYS_MENU="fuzzel --dmenu" deploys-rofi.sh --menu
DEPLOYS_MENU="bemenu -i" deploys-rofi.sh --menu
DEPLOYS_MENU="dmenu -i -l 15" deploys-rofi.sh --menu
```

Eine Taste in Sway oder i3 (`~/.config/sway/config`, `~/.config/i3/config`):

```text
bindsym $mod+Shift+d exec rofi -show deploys -modes "deploys:~/.local/bin/deploys-rofi.sh"
```

Mit `DEPLOYS_LANG=de` sind die Menüs deutsch.

| Auswahl | Was passiert |
|---|---|
| Warum ist es nicht live? | Zeigt `deploys why` über der Liste: was es aufhält und der Befehl, der es löst. |
| Seite öffnen | `deploys open`, dann schließt sich das Menü. |
| Neuestes Build-Log (im Terminal) | `deploys logs` in deinem Pager, in einem neuen Terminalfenster. Schlüssel maskiert die CLI. |
| In Produktion deployen … | Ein zweites Menü: „Nein, nicht deployen“ (oben) oder „Ja, shop-web (vercel) jetzt in Produktion deployen“. Nur die Ja-Zeile führt `deploys vercel deploy shop-web --yes` aus; eine Mitteilung (`notify-send`) sagt, ob er gestartet ist. |

## Einstellungen

| Variable | Was sie tut |
|---|---|
| `DEPLOYS` | Die CLI. Standard: `deploys` im PATH, dann die in Deploy Center.app. |
| `DEPLOYS_LANG` | `de`: die Menüs auf Deutsch. |
| `DEPLOYS_MENU` | Das Menü für `--menu`, mit seinen Optionen. Standard: `rofi -dmenu -i`. Das Skript hängt `-p` und eine Aufforderung an. |
| `DEPLOYS_TERMINAL` | Das Terminal fürs Build-Log, etwa `foot`, `kitty` oder `alacritty`; es startet mit `-e`. Standard: `$TERMINAL`, dann `x-terminal-emulator`. |
| `DEPLOYS_FZF_SCRIPT` | Wo `deploys-fzf.sh` liegt, wenn nicht neben diesem Skript, in `../fzf` oder im PATH. |

## Sicherheit

Die Liste, das Aktionsmenü und „Warum ist es nicht live?“ lesen nur (`deploys status --json --no-github`,
`deploys changed --json`, `deploys why`). Etwas starten kann nur die Ja-Zeile des zweiten Menüs; ein Freeze, der
Beobachtermodus oder eine fehlende Freigabe halten es trotzdem mit dem Grund der CLI auf, den die Mitteilung zeigt.
Tests: `integrations/tests/run.sh` (ein Ersatz-`deploys` und ein Ersatz-Menü, kein Netz).

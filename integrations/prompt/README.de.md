# Shell-Prompt und tmux

[English](README.md)

Eine Anleitung mit Beispielen: [Deploys in Raycast, Alfred, SwiftBar und im Prompt](https://deploycenter.app/de/anleitungen/deploys-in-raycast-alfred-swiftbar-und-im-prompt/). Unter Linux: [Deploy-Status unter Linux: Waybar, rofi und tmux](https://deploycenter.app/de/anleitungen/deploy-status-auf-dem-linux-desktop-waybar-rofi-und-tmux/).

Ein kurzer Baustein für deinen Shell-Prompt oder die tmux-Statuszeile: `✗1 ⚙1 ⏳3` (neuester Deploy fehlgeschlagen,
baut, Commits warten; eine Zahl, die 0 ist, fehlt), nichts, wenn alles live ist. Für alle, die im Terminal leben. Dieselben
Zahlen gehen in eine Statusleiste: SketchyBar auf dem Mac, Waybar, Polybar oder i3blocks unter Linux (siehe unten). Er
deployt nichts.

`deploys-prompt.sh` lässt den Prompt nie warten: Er zeigt, was die letzte Aktualisierung fand, aus einer kleinen
Cache-Datei, und wenn die älter als 5 Minuten ist, startet er eine Aktualisierung im Hintergrund. Die liest
`deploys status --json --no-github` und `deploys changed --json` (ignorierte und schlummernde Projekte zählen nicht),
genau wie das SwiftBar-Plugin und der Alfred-Filter.

```bash
integrations/prompt/deploys-prompt.sh             # der Baustein aus dem Cache; aktualisiert ihn im Hintergrund, wenn er alt ist
integrations/prompt/deploys-prompt.sh --refresh   # die CLI jetzt lesen (ein paar Sekunden), dann zeigen
integrations/prompt/deploys-prompt.sh --tmux      # mit tmux-Farben: rot, wenn etwas fehlschlug
integrations/prompt/deploys-prompt.sh --prometheus  # die Zahlen als Prometheus-Metriken (siehe unten)
```

Kopier die Datei zuerst an einen Ort auf deinem Rechner, zum Beispiel `~/.local/bin/deploys-prompt.sh`, und mach sie
ausführbar.

## Starship

```toml
[custom.deploys]
command = "~/.local/bin/deploys-prompt.sh"
when = true
format = "[$output]($style) "
style = "yellow"
```

## zsh und bash

```bash
# zsh, in ~/.zshrc: rechts vom Prompt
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
# in config.nu: rechts im Prompt
$env.PROMPT_COMMAND_RIGHT = {|| run-external $"($env.HOME)/.local/bin/deploys-prompt.sh" }
```

## Statuszeile von Claude Code

Claude Code führt für seine Statuszeile einen Befehl aus und zeigt die erste Zeile, die er druckt; die Angaben der
Sitzung kommen als JSON über stdin. Speichere das als `~/.claude/deploys-statusline.sh` (ausführbar): erst der Name
des Modells, dann das Segment.

```bash
#!/bin/bash
model="$(jq -r '.model.display_name // empty' 2>/dev/null)"
printf '%s %s\n' "$model" "$(~/.local/bin/deploys-prompt.sh)"
```

und in `~/.claude/settings.json`:

```json
{ "statusLine": { "type": "command", "command": "~/.claude/deploys-statusline.sh" } }
```

Das Skript antwortet sofort aus dem Cache, die Statuszeile wartet also nie auf eine Plattform.

### Die Last des Macs

`--mac` druckt „Mac yellow, load 2.1“ (Last pro Kern), solange dieser Mac gelb oder rot ist, und nichts, wenn er grün ist. Mit
`DEPLOYS_LANG=de` auf Deutsch: „Mac gelb, Last 2,1“. Es liest den Stand, den der Perf-Agent jede Minute schreibt
(`deploys perf install --yes`), und misst selbst nichts; ein Stand, der älter als 5 Minuten ist, wird nicht gezeigt. In der
Statuszeile von Claude Code neben den Zahlen:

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

Mit dem Plugin [zjstatus](https://github.com/dj95/zjstatus) bringt ein Befehls-Widget die Zahlen in die Statusleiste von
Zellij. zjstatus startet den Befehl ohne Shell, darum löst `bash -c` die `~` auf. Erlaube dem Plugin, Befehle
auszuführen, wenn Zellij danach fragt.

```kdl
// im zjstatus-Block deines Layouts
format_right               "{command_deploys}"
command_deploys_command    "bash -c '~/.local/bin/deploys-prompt.sh'"
command_deploys_format     "{stdout}"
command_deploys_interval   "60"
command_deploys_rendermode "static"
```

## WezTerm

Dieselben Zahlen rechts in der Tableiste von WezTerm. WezTerm aktualisiert den Status jede Sekunde; das Skript
antwortet aus seinem Cache, das kostet also nichts.

```lua
-- ~/.wezterm.lua (neben deiner Konfiguration; sie beginnt mit: local wezterm = require 'wezterm')
wezterm.on('update-right-status', function(window, pane)
  local ok, out = wezterm.run_child_process({ wezterm.home_dir .. '/.local/bin/deploys-prompt.sh' })
  window:set_right_status(ok and out:gsub('%s+$', '') or '')
end)
```

## Waybar, Polybar und i3blocks (Linux)

Die CLI läuft auch unter Linux. Für Waybar gibt `--waybar` eine JSON-Zeile aus: die Zahlen als `text`, einen Tooltip in
Worten und eine `class` (`failed`, `building`, `waiting`, `live`, `unknown`) zum Einfärben. Solange alles live ist, blendet
sich das Modul aus.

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

Polybar (`type = custom/script`, `exec = ~/.local/bin/deploys-prompt.sh`, `interval = 60`) und i3blocks
(`command=~/.local/bin/deploys-prompt.sh`, `interval=60`) nehmen den einfachen Baustein. Mit `DEPLOYS_LANG=de` ist der
Tooltip in Waybar deutsch.

## Panels von Xfce, KDE und GNOME (Linux)

Füge dem Xfce-Panel ein Element **Generic Monitor** mit dem Befehl `~/.local/bin/deploys-prompt.sh --genmon` und einem
Intervall von 60 Sekunden hinzu. `--genmon` gibt die Zahlen in `<txt>` aus (rot, wenn etwas fehlschlug), denselben
Tooltip wie Waybar in `<tool>` und nichts, solange alles live ist. Soll ein Klick das [rofi-Menü](../rofi/README.de.md)
öffnen, setze `DEPLOYS_GENMON_CLICK` im Befehl: `env DEPLOYS_GENMON_CLICK="$HOME/.local/bin/deploys-rofi.sh --menu"
~/.local/bin/deploys-prompt.sh --genmon`. Das Widget **Command Output** von KDE und GNOME-Erweiterungen wie Executor
nehmen das einfache Segment.

## SketchyBar (macOS)

`sketchybar-deploys.sh` ist ein Plugin für [SketchyBar](https://felixkratz.github.io/SketchyBar/) auf demselben Cache:
die Zahlen als Beschriftung des Eintrags, rot, wenn etwas fehlschlug, gelb, solange etwas baut, blau, wenn nur Commits
warten. Solange alles live ist, blendet sich der Eintrag aus. Leg die Datei neben `deploys-prompt.sh` (dort sucht
es zuerst, dann im PATH).

```bash
# ~/.config/sketchybar/sketchybarrc
sketchybar --add item deploys right \
           --set deploys update_freq=60 script="$HOME/.local/bin/sketchybar-deploys.sh" \
                         click_script="open -a 'Deploy Center'"
```

Die Farben kannst du selbst setzen, siehe Einstellungen unten.

## Hammerspoon (macOS)

Ein Menüleisten-Eintrag mit [Hammerspoon](https://www.hammerspoon.org/) und denselben Zahlen, ✓, solange alles live
ist; ein Klick öffnet Deploy Center.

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
deploysTimer = hs.timer.doEvery(60, refreshDeploys)   -- global, damit es nicht weggeräumt wird
```

## Übersicht (macOS)

Dieselben Zahlen auf dem Schreibtisch mit [Übersicht](https://tracesof.net/uebersicht/), ✓, solange alles live ist.
Leg die Datei in den Widget-Ordner von Übersicht (Symbol in der Menüleiste → Open Widgets Folder):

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

Für alles je Projekt (wartende Commits und ihr Alter, Fehlschläge, Auto-Deploy) nimm `deploys metrics --out <Datei>`,
siehe [Deploy-Metriken in Grafana](https://deploycenter.app/de/anleitungen/prometheus-metriken-fuer-deploys/). `--prometheus` ist die leichtere Wahl und gibt die Zahlen als Prometheus-Metriken für den
[Textfile-Collector](https://github.com/prometheus/node_exporter#textfile-collector) von node_exporter aus: ein Gauge je
Zustand, ob die wartenden Projekte gelesen werden konnten, und wann gelesen wurde. Keine Projektnamen. Vor dem ersten
Lesen gibt es nichts aus. node_exporter liest den Ordner mit `--collector.textfile.directory`.

```bash
# crontab -e: alle 5 Minuten, atomar geschrieben, damit node_exporter nie eine halbe Datei liest
*/5 * * * * ~/.local/bin/deploys-prompt.sh --refresh --prometheus > /var/lib/node_exporter/deploys.prom.tmp && mv /var/lib/node_exporter/deploys.prom.tmp /var/lib/node_exporter/deploys.prom
```

```text
deploycenter_prompt_projects{state="failed"} 1
deploycenter_prompt_projects{state="building"} 0
deploycenter_prompt_projects{state="waiting"} 3
deploycenter_prompt_waiting_known 1
deploycenter_prompt_read_timestamp_seconds 1765700000
```

Ein Alarm auf `deploycenter_prompt_projects{state="failed"} > 0` oder auf `time() - deploycenter_prompt_read_timestamp_seconds > 1800`, wenn
das Lesen aufhört, geht dorthin, wohin dein Alertmanager schickt.

## Einstellungen

| Variable | Was sie tut |
|---|---|
| `DEPLOYS` | Die CLI, die läuft. Standard: die in Deploy Center.app, dann `deploys` im PATH. |
| `DEPLOYS_PROMPT_TTL` | Sekunden, nach denen der Cache als alt gilt und eine Aktualisierung startet. Standard 300. |
| `DEPLOYS_PROMPT_DIR` | Wo der Cache (`prompt.json`) liegt. Standard `${XDG_CACHE_HOME:-~/.cache}/deploy-center`. |
| `DEPLOYS_LANG` | `de`: der Tooltip von `--waybar` und `--genmon` auf Deutsch. |
| `DEPLOYS_GENMON_CLICK` | Ein Befehl, den `--genmon` bei einem Klick auf das Panel-Element startet, zum Beispiel `deploys-rofi.sh --menu`. |
| `DEPLOYS_SKETCHYBAR_COLOR_FAILED`, `DEPLOYS_SKETCHYBAR_COLOR_BUILDING`, `DEPLOYS_SKETCHYBAR_COLOR_WAITING` | Die Farben der SketchyBar-Beschriftung als `0xAARRGGBB`. Standard: rot, gelb und blau. |
| `DEPLOYS_PROMPT_SCRIPT` | Das `deploys-prompt.sh`, das das SketchyBar-Plugin aufruft. Standard: das daneben, dann das im PATH. |

Der Cache enthält nur die drei Zahlen und die Zeit, keine Projektnamen. Eine Aktualisierung, die die Projekte nicht
lesen kann, schreibt nichts: Der Prompt behält die letzten Zahlen und versucht es beim nächsten Prompt wieder. Zwei
Prompts gleichzeitig starten eine Aktualisierung (ein Sperrordner neben dem Cache). Ist der Cache älter als das Dreifache von `DEPLOYS_PROMPT_TTL`, nennen die
Tooltips von Waybar und Xfce-Genmon das Alter der Zahlen.

## Sicherheit

Er liest nur. Er startet nie einen Build, einen Deploy oder einen Rollback. Tests: `integrations/tests/run.sh` (ein
Ersatz-`deploys`, kein Netz).

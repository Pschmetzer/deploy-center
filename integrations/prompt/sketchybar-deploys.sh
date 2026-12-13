#!/bin/bash
# sketchybar-deploys.sh — a SketchyBar plugin: the counts of failed, building and waiting projects ("✗1 ⚙1 ⏳3") as an
# item's label, coloured by the worst of them, and the item hidden while everything is live. Read-only: it deploys
# nothing. It reads the same cache as the prompt segment (deploys-prompt.sh --waybar), so it never waits for the network.
#
#   ~/.config/sketchybar/sketchybarrc:
#     sketchybar --add item deploys right \
#                --set deploys update_freq=60 script="$HOME/.local/bin/sketchybar-deploys.sh" \
#                                click_script="open -a 'Deploy Center'"
#
# Env: NAME                    the item (SketchyBar sets it; default deploys)
#      DEPLOYS_PROMPT_SCRIPT   deploys-prompt.sh (default: next to this file, then on PATH)
#      SKETCHYBAR              the sketchybar binary (default: sketchybar on PATH)
#      DEPLOYS_SKETCHYBAR_COLOR_FAILED / _BUILDING / _WAITING   colours as 0xAARRGGBB
#      The prompt's settings (DEPLOYS, DEPLOYS_PROMPT_TTL, DEPLOYS_PROMPT_DIR) apply as well.
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

case "${1:-}" in -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac

item="${NAME:-deploys}"
bar="${SKETCHYBAR:-sketchybar}"
prompt="${DEPLOYS_PROMPT_SCRIPT:-}"
if [ -z "$prompt" ]; then
  here="$(cd "$(dirname "$0")" && pwd)"
  if [ -x "$here/deploys-prompt.sh" ]; then prompt="$here/deploys-prompt.sh"; else prompt="$(command -v deploys-prompt.sh 2>/dev/null)"; fi
fi
if [ -z "$prompt" ] || ! command -v jq >/dev/null 2>&1; then
  "$bar" --set "$item" drawing=off
  exit 0
fi

json="$("$prompt" --waybar 2>/dev/null)"
text="$(jq -r '.text // ""' <<<"$json" 2>/dev/null)"
class="$(jq -r '.class // "unknown"' <<<"$json" 2>/dev/null)"

if [ -z "$text" ]; then
  "$bar" --set "$item" drawing=off
  exit 0
fi
case "$class" in
  failed) color="${DEPLOYS_SKETCHYBAR_COLOR_FAILED:-0xffe5534b}" ;;
  building) color="${DEPLOYS_SKETCHYBAR_COLOR_BUILDING:-0xffd29922}" ;;
  *) color="${DEPLOYS_SKETCHYBAR_COLOR_WAITING:-0xff539bf5}" ;;
esac
"$bar" --set "$item" drawing=on label="$text" label.color="$color"

# shellcheck shell=bash
# lib/x-prompt.sh — `deploys prompt`: one short line for a shell prompt (PS1, Starship, tmux status), from what this
# Mac already knows: no network, so it can run before every prompt (IDEEN-11 #502).
#
#   deploys prompt [--hours 24] [--json]
#
# Says which projects' newest deploy in the journal failed (within --hours), and whether the deploy window is closed,
# observer mode is on or speed mode ships by itself. Prints nothing when there is nothing to say. Reads only.
# Sourced by deploys; uses journal_file, window_json, readonly_from, speed_conf, die_usage, json.
# x-command: prompt | one short line for a shell prompt: failed deploys, a closed window, observer or speed mode (no network) | deploys prompt [--hours 24] [--json]

# prompt_from <now> <hours> <window JSON> <observer true|false> <speed true|false>: stdin is the journal. Pure.
prompt_from() {
  jq -cRs --argjson now "$1" --argjson h "$2" --argjson w "$3" --argjson obs "$4" --argjson sp "$5" '
    [ split("\n")[] | fromjson? | select(type == "object" and (.name // "") != "")
      | select((.result // "") | IN("started", "failed", "live", "ready", "deployed", "rolled-back", "rollback"))
      | . + {ts: ((.t // .at // 0) | if type == "number" then . else (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601? // 0) end)} ]
    | group_by([.platform, .name]) | map(max_by(.ts))
    | [ .[] | select(.result == "failed" and .ts >= ($now - $h * 3600)) | .name ] | unique as $failed
    | {failed:$failed, windowClosed:($w.denied == true), observer:$obs, speed:$sp}
    | .line = ([ (if ($failed | length) > 0 then "\($failed | length) failed (\($failed[0:3] | join(", "))\(if ($failed | length) > 3 then " ..." else "" end))" else empty end),
                 (if .windowClosed then "window closed" else empty end),
                 (if .observer then "observer" else empty end),
                 (if .speed then "speed mode" else empty end) ] | join(", "))'
}

x_prompt_main() {
  local hours=24 jf w obs=false sp=false out usage="Usage: deploys prompt [--hours 24] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --hours) case "${2:-}" in ''|*[!0-9]*|0|?????*) die_usage "--hours takes a number of hours, 1 to 9999" ;; esac; hours="$2"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  w="$(window_json 2>/dev/null)" || w='{}'; jq -e 'type == "object"' <<<"${w:-x}" >/dev/null 2>&1 || w='{}'
  [ -z "$(readonly_from 2>/dev/null)" ] || obs=true
  ! declare -F speed_conf >/dev/null || ! speed_conf 2>/dev/null | jq -e '.on == true and .deploy == true' >/dev/null 2>&1 || sp=true
  jf="$(journal_file)"
  if [ -s "$jf" ]; then out="$(tail -n 5000 "$jf" | prompt_from "$(date +%s)" "$hours" "$w" "$obs" "$sp")"
  else out="$(prompt_from "$(date +%s)" "$hours" "$w" "$obs" "$sp" < /dev/null)"; fi
  if [ "${json:-0}" = 1 ]; then echo "$out"; else jq -r 'select(.line != "") | .line' <<<"$out"; fi
}

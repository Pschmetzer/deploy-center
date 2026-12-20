# shellcheck shell=bash
# lib/x-promise.sh — `deploys promise`: what you promised for which project, by when.
#
#   deploys promise [add <project> <YYYY-MM-DD> "text" | kept <id>] [--json]
#
# Typed by hand, kept in $CONFIG_DIR/promises.json on this Mac; soonest first, with the days left.
# Sourced by deploys; uses safe_name, json_keep, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: promise | what you promised per project and by when, with a countdown | deploys promise [add <project> <YYYY-MM-DD> "text"|kept <id>] [--json]

x_promise_main() {
  local usage='Usage: deploys promise [add <project> <YYYY-MM-DD> "text" | kept <id>] [--json]' f all new="" out
  local args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  f="$CONFIG_DIR/promises.json"; json_keep "$f" 'type == "array"'
  all="[]"; [ ! -s "$f" ] || all="$(cat "$f")"
  case "${args[0]:-list}:${#args[@]}" in
    list:0) ;;
    add:4)
      safe_name "${args[1]}"
      [[ "${args[2]}" =~ ^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] || die_usage "$usage"
      new="$(jq --arg p "${args[1]}" --arg d "${args[2]}" --arg t "${args[3]}" '. + [{id: (([.[].id] | max // 0) + 1), project: $p, due: $d, text: $t[0:300]}]' <<<"$all")" ;;
    kept:2)
      [[ "${args[1]}" =~ ^[1-9][0-9]{0,5}$ ]] || die_usage "$usage"
      jq -e --argjson i "${args[1]}" 'any(.[]; .id == $i)' <<<"$all" >/dev/null || die "No promise ${args[1]}"
      new="$(jq --argjson i "${args[1]}" 'map(select(.id != $i))' <<<"$all")" ;;
    *) die_usage "$usage" ;;
  esac
  if [ -n "$new" ]; then printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"; all="$new"; fi
  out="$(jq -c --arg today "$(date +%Y-%m-%d)" '
    def day: . + "T00:00:00Z" | fromdateiso8601;
    {promises: (map(.inDays = (((.due | day) - ($today | day)) / 86400)) | sort_by(.due, .id))}' <<<"$all")" || die "$f could not be read"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if .promises == [] then "Nothing promised." else .promises[]
    | "\(.id)  \(.due) (\(if .inDays < 0 then "\(-.inDays) days over" elif .inDays == 0 then "today" else "in \(.inDays) days" end))  \(.project): \(.text | gsub("[\\x00-\\x1f\\x7f]"; " "))" end' <<<"$out"
}

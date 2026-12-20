# shellcheck shell=bash
# lib/x-memo.sh — `deploys memo`: a sticky note per project ("do not deploy until the client says so").
#
#   deploys memo [<project>] ["text" | --clear] [--json]
#
# Kept in $CONFIG_DIR/memos.json on this Mac, under the name as typed. A reminder for people: it blocks nothing.
# Sourced by deploys; uses safe_name, json_keep, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: memo | a sticky note per project, shown with `deploys memo` | deploys memo [<project>] ["text"|--clear] [--json]

x_memo_main() {
  local usage='Usage: deploys memo [<project>] ["text" | --clear] [--json]' p="" text="" clear=0 f all new
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --clear) clear=1 ;;
      -*) die_usage "$usage" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$text" ]; then text="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  [ "$clear" = 0 ] || { [ -n "$p" ] && [ -z "$text" ]; } || die_usage "$usage"
  f="$CONFIG_DIR/memos.json"; json_keep "$f"
  all="{}"; [ ! -s "$f" ] || all="$(cat "$f")"
  [ -z "$p" ] || safe_name "$p"
  if [ -n "$text" ]; then
    new="$(jq --arg p "$p" --arg t "$text" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.[$p] = {text: $t[0:500], at: $at}' <<<"$all")"
  elif [ "$clear" = 1 ]; then new="$(jq --arg p "$p" 'del(.[$p])' <<<"$all")"
  else new=""
  fi
  if [ -n "$new" ]; then printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"; all="$new"; fi
  if [ "${json:-0}" = 1 ]; then jq -c --arg p "$p" '{memos: [to_entries[] | select($p == "" or .key == $p) | {project: .key} + .value]}' <<<"$all"
  else
    jq -r --arg p "$p" '[to_entries[] | select($p == "" or .key == $p)]
      | if . == [] then "No note." else .[] | "\(.key): \(.value.text | gsub("[\\x00-\\x1f\\x7f]"; " "))  (\(.value.at[0:10]))" end' <<<"$all"
  fi
}

# shellcheck shell=bash
# lib/x-snippets.sh — `deploys snippets`: your own short replies to Claude Code sessions ("Yes, open a pull request."),
# written once and sent with one click from the Mac's Sessions window and from the iPhone.
#
#   deploys snippets [list] [--json]
#   deploys snippets add <text…> | add --stdin    (--stdin: the app sends the text this way, not on the command line)
#   deploys snippets remove <number>
#
# Kept in $CONFIG_DIR/reply-snippets.json as a plain JSON list: at most 10, one line each, at most 200 characters, and
# nothing that looks like a key or password. A snippet is only text: nothing here sends or approves anything.
# Sourced by deploys; uses json_keep, atomic_write, err_mask, CONFIG_DIR, die, die_usage, json.
# x-command: snippets | your own short replies to Claude Code sessions, sent with one click from the Mac and the iPhone | deploys snippets [list|add <text…>|remove <number>] [--json]

x_snippets_main() {
  local usage='Usage: deploys snippets [list] [--json] | add <text…> | remove <number>' sub="list" text="" f all
  while [ "$#" -gt 0 ] && [ "$1" = "--json" ]; do json=1; shift; done
  [ "$#" -eq 0 ] || { sub="$1"; shift; }
  f="$CONFIG_DIR/reply-snippets.json"; json_keep "$f" 'type == "array"'
  all='[]'
  [ ! -s "$f" ] || all="$(jq -c 'if type == "array" then map(select(type == "string")) else error("no list") end' "$f" 2>/dev/null)" || die "$f is not a JSON list of texts"
  case "$sub" in
    list)
      [ "${1:-}" != "--json" ] || { json=1; shift; }
      [ "$#" -eq 0 ] || die_usage "$usage" ;;
    add)
      if [ "${1:-}" = "--stdin" ]; then text="$(cat)"; else text="$*"; fi
      text="${text#"${text%%[![:space:]]*}"}"; text="${text%"${text##*[![:space:]]}"}"
      [ -n "$text" ] || die_usage "$usage"
      case "$text" in *[[:cntrl:]]*) die "A snippet is one line." ;; esac
      [ "$(jq -rn --arg t "$text" '$t | length')" -le 200 ] || die "A snippet has at most 200 characters."
      [ "$(err_mask "$text")" = "$text" ] || die "This looks like a key or password; it is not saved."
      jq -e --arg t "$text" 'index($t) == null' >/dev/null <<<"$all" || die "This snippet is there already."
      [ "$(jq 'length' <<<"$all")" -lt 10 ] || die "There are 10 snippets already: remove one first."
      all="$(jq -c --arg t "$text" '. + [$t]' <<<"$all")" ;;
    remove)
      case "${1:-}" in ''|*[!0-9]*) die_usage "$usage" ;; esac
      [ "$#" -eq 1 ] || die_usage "$usage"
      jq -e --argjson n "$((10#$1))" '$n >= 1 and $n <= length' >/dev/null <<<"$all" || die "No snippet number $1."
      all="$(jq -c --argjson n "$((10#$1))" 'del(.[$n - 1])' <<<"$all")" ;;
    *) die_usage "$usage" ;;
  esac
  if [ "$sub" != list ]; then printf '%s\n' "$all" | atomic_write "$f" || die "$f could not be written"; fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$all"
  else jq -r 'if . == [] then "No snippets. Add one: deploys snippets add \"Yes, open a pull request.\"" else to_entries[] | "\(.key + 1). \(.value)" end' <<<"$all"; fi
}

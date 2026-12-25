# shellcheck shell=bash
# lib/x-todo.sh — `deploys todo`: what waits for a person, as one list to tick off. See docs/LIVE-ERRORS.md ("Your list").
#
#   deploys todo [list] [--all] [--json]                               open points (--all: ticked off in the last 30 days too)
#   deploys todo add "text" [--project <p>] [--url <https…>] [--note "how"]   a point of your own, or of a Claude session
#   deploys todo tick|undo <id>                                        tick it off, or bring it back
#   deploys todo refresh                                               look again for what only you can do
#
# Next to the added points the list finds by itself: live errors Claude could not fix in the code (deploys live-errors), pull
# requests that wait for a review, and expired sign-ins. Those go by themselves once they are settled; ticked off, one stays
# away until it was settled and comes up again. No key belongs in here: texts are masked (af_mask).
# Sourced by deploys; uses SELF, af_mask, atomic_write, json_keep, job_lock_wait, job_unlock, le_state, le_set.
# x-command: todo | what waits for a person, as one list to tick off: your own points, errors only you can settle, reviews, expired sign-ins | deploys todo [list [--all]|add "text" [--project <p>] [--url <u>] [--note "…"]|tick <id>|undo <id>|refresh] [--json]

TODO_FILE="$CONFIG_DIR/todo.json"   # {next, items:[{id, text, project, url, note, at, done}], auto:[{id, …}], hidden:{<auto id>: epoch}, refreshed}
todo_state() { if [ -s "$TODO_FILE" ]; then jq -ce 'select(type == "object")' "$TODO_FILE" 2>/dev/null || die "$TODO_FILE is damaged; move it away to start over"; else echo '{"next":1,"items":[],"auto":[],"hidden":{}}'; fi; }
todo_edit() {
  local new; mkdir -p "$CONFIG_DIR/locks"
  job_lock_wait "$CONFIG_DIR/locks/todo" 20 || die "todo: another run holds the list"
  if new="$(set -e; todo_state | jq -c "$@")" && [ -n "$new" ]; then printf '%s\n' "$new" | atomic_write "$TODO_FILE"; job_unlock "$CONFIG_DIR/locks/todo"
  else job_unlock "$CONFIG_DIR/locks/todo"; return 1; fi
}
# Each source on its own: one that cannot be read keeps what it said last time, an outage settles nothing.
todo_live() {
  le_state | jq -c --argjson max "$LE_FIX_TRIES" '[.issues[] | select(.status == "open" and (.fixStatus == "clean" or (.tries // 0) >= $max))
    | {id:"live-\(.id)", kind:"live", text:.title, project:(.project | sub("^[^:]*:"; "")), url:null, note:(.advice // null)}]'
}
todo_reviews() {
  "$SELF" prs --json 2>/dev/null | jq -ce '[.. | objects | select(.state? == "blocked" and ((.why? // "") | test("review")))] | unique_by(.url)
    | map({id:"pr-\(.repo | gsub("/"; "-"))-\(.pr)", kind:"review", text:.title, project:.repo, url, note:null})'
}
todo_logins() {
  "$SELF" logins list --json 2>/dev/null | jq -ce '[.[] | select(.state == "expired") | {id:"login-\(.id)", kind:"login", text:.label, project:null, url, note:null}]'
}
todo_refresh() {
  local s got kind now; now="$(date +%s)"
  for s in live reviews logins; do
    got="$("todo_$s")" || { echo "todo: could not read $s, its points stay as they were" >&2; continue; }
    kind="${s%s}"   # reviews -> review, logins -> login
    todo_edit --argjson g "$got" --arg k "$kind" --argjson now "$now" '
      ([.auto[] | {key:.id, value:.at}] | from_entries) as $at
      | .auto = ([.auto[] | select(.kind != $k)] + ($g | map(. + {at:($at[.id] // $now)})))
      | ([.auto[].id]) as $ids | .hidden |= with_entries(select(.key as $i | $ids | index($i)))' || return 1
  done
  todo_edit --argjson now "$now" '.refreshed = $now | .items |= map(select(.done == null or .done > $now - 2592000))'
}
# Open first, newest first: [{id, kind, text, project, url, note, at, done}].
TODO_ROWS='.hidden as $h | [(.items[] | . + {id:"\(.id)", kind:"own"}), (.auto[] | . + {done:($h[.id] // null)})] | map(select($all or .done == null)) | sort_by(.done != null, -.at)'

x_todo_main() {
  local all=false a args=() text project="" url="" note=""
  for a in "$@"; do case "$a" in --json) json=1 ;; --all) all=true ;; *) args+=("$a") ;; esac; done
  set -- ${args[@]+"${args[@]}"}
  case "${1:-list}" in
    list)
      if [ "${json:-0}" = 1 ]; then todo_state | jq -c --argjson all "$all" "{refreshed:(.refreshed // null), open:($TODO_ROWS | map(select(.done == null)) | length), items:($TODO_ROWS)}"
      else todo_state | jq -r --argjson all "$all" "$TODO_ROWS"' | if length == 0 then "Nothing waits for you." else .[] | "[\(if .done then "x" else " " end)] \(.id)\t\(if .kind == "review" then "review: " elif .kind == "login" then "sign in: " else "" end)\(.text)\(if .project then " (\(.project))" else "" end)\(if .url then "\n      " + .url else "" end)\(if .note then "\n      " + (.note | gsub("\n"; "\n      ")) else "" end)" end'; fi ;;
    add)
      shift; text="${1:-}"; [ -n "$text" ] && [ "${text#--}" = "$text" ] || die_usage 'Usage: deploys todo add "text" [--project <p>] [--url <https…>] [--note "how"]'
      shift
      while [ "$#" -gt 0 ]; do
        [ -n "${2:-}" ] || die_usage "$1 needs a value"
        case "$1" in
          --project) project="$2" ;;
          --url) case "$2" in https://*) url="$2" ;; *) die_usage "--url takes an https address" ;; esac ;;
          --note) note="$2" ;;
          *) die_usage 'Usage: deploys todo add "text" [--project <p>] [--url <https…>] [--note "how"]' ;;
        esac
        shift 2
      done
      text="$(printf '%s' "$text" | af_mask)" && note="$(printf '%s' "$note" | af_mask)" || die "todo: the text could not be masked"
      # The same open point twice is one point: a session that runs again adds nothing.
      todo_edit --arg t "$text" --arg p "$project" --arg u "$url" --arg n "$note" --argjson now "$(date +%s)" 'def o: if . == "" then null else . end;
        if any(.items[]; .done == null and .text == $t and .project == ($p | o)) then . else .items += [{id:.next, text:($t | .[0:300]), project:($p | o), url:($u | o), note:($n | .[0:1000] | o), at:$now, done:null}] | .next += 1 end' || return 1
      echo "On your list: $text" ;;
    tick|undo)
      [ -n "${2:-}" ] || die_usage "Usage: deploys todo $1 <id>"
      todo_state | jq -e --arg i "$2" 'any((.items[] | "\(.id)"), .auto[].id; . == $i)' >/dev/null || die "No such point: $2 (deploys todo)"
      todo_edit --arg i "$2" --arg c "$1" --argjson now "$(date +%s)" '($c == "tick") as $d
        | .items |= map(if "\(.id)" == $i then .done = (if $d then $now else null end) else . end)
        | if any(.auto[]; .id == $i) then (if $d then .hidden[$i] = $now else del(.hidden[$i]) end) else . end' || return 1
      # A live error ticked off is resolved: it comes back when a later release shows it again.
      case "$2" in live-*) le_set "${2#live-}" "$([ "$1" = tick ] && echo resolved || echo open)" >/dev/null || return 1 ;; esac
      if [ "$1" = tick ]; then echo "Ticked off."; else echo "Back on the list."; fi ;;
    refresh) todo_refresh; echo "Looked again: $(todo_state | jq -r --argjson all false "$TODO_ROWS | length") open." ;;
    *) die_usage 'Usage: deploys todo [list [--all]|add "text" [--project <p>] [--url <u>] [--note "…"]|tick <id>|undo <id>|refresh] [--json]' ;;
  esac
}

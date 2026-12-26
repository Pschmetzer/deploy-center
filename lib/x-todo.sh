# shellcheck shell=bash
# lib/x-todo.sh — `deploys todo`: what waits for a person, as one list to tick off. See docs/LIVE-ERRORS.md ("Your list").
#
#   deploys todo [list] [--all] [--json]                               open points (--all: ticked off in the last 30 days too)
#   deploys todo add "text" [--project <p>] [--url <https…>] [--note "how"] [--done-when …]   a point of your own, or of a Claude session
#   deploys todo tick|undo <id>                                        tick it off, or bring it back
#   deploys todo refresh                                               look again for what only you can do
#
# Next to the added points the list finds by itself: live errors Claude could not fix in the code (deploys live-errors), pull
# --done-when pr:owner/repo#n (merged) or url:https://… (answers 200) ticks a point off at a refresh; the window, `refresh`,
# and every 30 minutes a scheduled run (perf upkeep or live-errors run) do one.
# dns:<name>[=<value>] (the record is there, with that CNAME or A value) and env:<project>:<NAME> (the variable is set in
# production; names only) work the same way.
# requests that wait for a review, and expired sign-ins. Those go by themselves once they are settled; ticked off, one stays
# away until it was settled and comes up again. No key belongs in here: texts are masked (af_mask).
# Sourced by deploys; uses SELF, af_mask, atomic_write, json_keep, job_lock_wait, job_unlock, le_state, le_set.
# x-command: todo | what waits for a person, as one list to tick off: your own points, errors only you can settle, reviews, expired sign-ins | deploys todo [list [--all]|add "text" [--project <p>] [--url <u>] [--note "…"] [--done-when pr:o/r#n|url:https://…|dns:name[=value]|env:project:NAME]|tick <id>|undo <id>|refresh] [--json]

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
# --- points that tick themselves off (--done-when) ---
# pr:owner/repo#n: once it is merged. url:https://…: once it answers 200 itself (no redirect is followed). Only a clear answer
# ticks; a network error changes nothing. Nothing in the local network is asked: the name is resolved first, every address
# must be a public one, and curl goes to exactly that address, without a proxy.

# todo_public_ip <address>: a public unicast address (IPv4, or IPv6 in 2000::/3 without the documentation and 6to4 ranges).
todo_public_ip() {
  local a b c ip; ip="$(printf '%s' "$1" | tr 'A-F' 'a-f')"
  case "$ip" in
    *:*) case "$ip" in 2001:db8:*|2001:0db8:*|2002:*|*%*|*.*) return 1 ;; [23][0-9a-f][0-9a-f][0-9a-f]:*) return 0 ;; esac; return 1 ;;
  esac
  [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.[0-9]{1,3}$ ]] || return 1
  a=$((10#${BASH_REMATCH[1]})); b=$((10#${BASH_REMATCH[2]})); c=$((10#${BASH_REMATCH[3]}))
  case "$a" in 0|10|127) return 1 ;; 100) [ "$b" -lt 64 ] || [ "$b" -gt 127 ] ;; 169) [ "$b" != 254 ] ;; 172) [ "$b" -lt 16 ] || [ "$b" -gt 31 ] ;;
    192) [ "$b" != 168 ] && ! { [ "$b" = 0 ] && { [ "$c" = 0 ] || [ "$c" = 2 ]; }; } ;;
    198) [ "$b" != 18 ] && [ "$b" != 19 ] && ! { [ "$b" = 51 ] && [ "$c" = 100 ]; } ;;
    203) ! { [ "$b" = 0 ] && [ "$c" = 113 ]; } ;; *) [ "$a" -lt 224 ] ;; esac
}

# todo_url_parts <url>: "<host> <port>" of an https address without a login in it whose name is not a local one; else 1.
todo_url_parts() {
  local host port
  [[ "$1" =~ ^https://(\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+)(:([0-9]{1,5}))?([/?#][^[:space:]]*)?$ ]] || return 1
  host="$(printf '%s' "${BASH_REMATCH[1]}" | tr 'A-Z' 'a-z')"; port="${BASH_REMATCH[3]:-443}"
  case "$host" in
    \[*) host="${host#[}"; host="${host%]}"; todo_public_ip "$host" || return 1 ;;
    *) host="${host%.}"
       case "$host" in *.local|*.localhost|*.internal|*.lan|*.home|*.arpa|*.test|*.invalid) return 1 ;; *.*) ;; *) return 1 ;; esac
       # An address written as one is judged now; a name when it is asked.
       [[ ! "$host" =~ ^[0-9.]+$ ]] || todo_public_ip "$host" || return 1 ;;
  esac
  printf '%s %s\n' "$host" "$port"
}

# todo_resolve <name>: its addresses, one a line.
todo_resolve() {
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_TODO_RESOLVE:-}" ]; then "$DEPLOYS_TODO_RESOLVE" "$1"; return; fi
  perl -MSocket=:all -e 'my ($e, @r) = getaddrinfo($ARGV[0], "443", {socktype => SOCK_STREAM}); exit 1 if $e;
    for (@r) { my ($x, $ip) = getnameinfo($_->{addr}, NI_NUMERICHOST, NIx_NOSERV); exit 1 if $x; print "$ip\n" }' "$1" 2>/dev/null
}

# todo_url_up <url>: 0 only when it answers 200.
todo_url_up() {
  local parts host port ips ip first="" code
  parts="$(todo_url_parts "$1")" || return 1
  host="${parts% *}"; port="${parts##* }"
  case "$host" in *:*) ips="$host" ;; *) ips="$(todo_resolve "$host")" || return 1 ;; esac
  [ -n "$ips" ] || return 1
  # One local address among them and the name is not asked at all.
  while IFS= read -r ip; do todo_public_ip "$ip" || return 1; [ -n "$first" ] || first="$ip"; done <<<"$ips"
  case "$first" in *:*) first="[$first]" ;; esac
  local pin=(--resolve "$host:$port:$first"); case "$host" in *:*) pin=() ;; esac
  code="$(curl -q -g -s -o /dev/null -w '%{http_code}' --noproxy '*' --proto '=https' --max-time 10 ${pin[@]+"${pin[@]}"} -- "$1" </dev/null 2>/dev/null)" || return 1
  [ "$code" = 200 ]
}

# todo_dns_set <name>[=<value>]: the name has a CNAME or A record, with that value when one is given (lib/x-dns-check.sh).
todo_dns_set() {
  local name="${1%%=*}" want="" got
  [ "$name" = "$1" ] || want="$(printf '%s' "${1#*=}" | tr 'A-Z' 'a-z')"
  got="$(dnsc_lookup "$name" 2>/dev/null | awk -F '\t' '$1 != "error" { print $2 }' | tr 'A-Z' 'a-z')" || return 1
  [ -n "$got" ] || return 1
  [ -z "$want" ] || grep -qxF -- "${want%.}" <<<"$got"
}

# todo_env_set <project>:<NAME>: the host lists the variable NAME for production. Names only, never a value.
todo_env_set() (
  name="${1##*:}"; safe_name "${1%:*}"; resolve "${1%:*}"
  [ "$PLAT" != hook ] && declare -F "${PLAT}_env_names" >/dev/null || exit 1
  "${PLAT}_env_names" "$PID" | jq -e --arg n "$name" 'any(.[]; .key == $n and (.targets | if type == "array" then index("production") else . == "production" end))' >/dev/null
) >/dev/null 2>&1 </dev/null

# todo_done_check: ticks the open own points whose --done-when is met, and says why on each.
todo_done_check() {
  local id when why repo n s
  s="$(todo_state)" || return 1
  while IFS=$'\t' read -r id when; do
    [ -n "$id" ] || continue
    why=""
    case "$when" in
      pr:*) repo="${when#pr:}"; n="${repo##*#}"; repo="${repo%#*}"
        [ "$(gh api "repos/$repo/pulls/$n" --jq .merged </dev/null 2>/dev/null)" != true ] || why="$repo#$n was merged" ;;
      url:*) ! todo_url_up "${when#url:}" || why="${when#url:} answered 200" ;;
      dns:*) ! todo_dns_set "${when#dns:}" || why="the DNS record ${when#dns:} is there" ;;
      env:*) ! todo_env_set "${when#env:}" || why="${when##*:} is set in production" ;;
    esac
    [ -n "$why" ] || continue
    todo_edit --arg i "$id" --arg w "$when" --arg y "$why" --argjson now "$(date +%s)" \
      '.items |= map(if "\(.id)" == $i and .done == null and .doneWhen == $w then .done = $now | .why = $y else . end)' || return 1
    echo "todo: ticked off $id ($why)" >&2
  done < <(jq -r '.items[] | select(.done == null and .doneWhen != null) | "\(.id)\t\(.doneWhen)"' <<<"$s")
}

# todo_tick: the refresh for a scheduled run (perf upkeep, live-errors run), so the list moves with no window open: only for
# a list in use, at most every 30 minutes.
todo_tick() {
  [ -z "${DEPLOYS_READONLY:-}" ] && [ -s "$TODO_FILE" ] || return 0
  jq -e --argjson now "$(date +%s)" '(.refreshed // 0) <= $now - 1800' "$TODO_FILE" >/dev/null 2>&1 || return 0
  ( todo_refresh ) >/dev/null 2>&1 || true
}

todo_refresh() {
  local s got kind now; now="$(date +%s)"
  todo_done_check || return 1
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
  local all=false a args=() text project="" url="" note="" when=""
  for a in "$@"; do case "$a" in --json) json=1 ;; --all) all=true ;; *) args+=("$a") ;; esac; done
  set -- ${args[@]+"${args[@]}"}
  case "${1:-list}" in
    list)
      if [ "${json:-0}" = 1 ]; then todo_state | jq -c --argjson all "$all" "{refreshed:(.refreshed // null), open:($TODO_ROWS | map(select(.done == null)) | length), items:($TODO_ROWS)}"
      else todo_state | jq -r --argjson all "$all" "$TODO_ROWS"' | if length == 0 then "Nothing waits for you." else .[] | "[\(if .done then "x" else " " end)] \(.id)\t\(if .kind == "review" then "review: " elif .kind == "login" then "sign in: " else "" end)\(.text)\(if .project then " (\(.project))" else "" end)\(if .url then "\n      " + .url else "" end)\(if .note then "\n      " + (.note | gsub("\n"; "\n      ")) else "" end)\(if .why then "\n      ticked off: " + .why elif .doneWhen then "\n      done when: " + (.doneWhen | if startswith("pr:") then .[3:] + " is merged" elif startswith("url:") then .[4:] + " answers 200" elif startswith("dns:") then "the DNS record \(.[4:]) is there" else "\(.[4:] | split(":") | last) is set in production" end) else "" end)" end'; fi ;;
    add)
      shift; text="${1:-}"; [ -n "$text" ] && [ "${text#--}" = "$text" ] || die_usage 'Usage: deploys todo add "text" [--project <p>] [--url <https…>] [--note "how"] [--done-when pr:owner/repo#n|url:https://…|dns:name[=value]|env:project:NAME]'
      shift
      while [ "$#" -gt 0 ]; do
        [ -n "${2:-}" ] || die_usage "$1 needs a value"
        case "$1" in
          --project) project="$2" ;;
          --url) case "$2" in https://*) url="$2" ;; *) die_usage "--url takes an https address" ;; esac ;;
          --note) note="$2" ;;
          --done-when) when="$2"
            case "$when" in
              pr:*) [[ "${when#pr:}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]] || die_usage "--done-when takes pr:owner/repo#12 or url:https://…" ;;
              url:*) todo_url_parts "${when#url:}" >/dev/null || die_usage "--done-when url: takes a public https address (nothing on this machine or in the local network)"
                [ "$(printf '%s' "$when" | af_mask)" = "$when" ] || die_usage "--done-when: the address holds a key; use one without" ;;
              dns:*) [[ "${when#dns:}" =~ ^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+(=[A-Za-z0-9._:-]+)?$ ]] || die_usage "--done-when dns: takes a name, or name=value (dns:www.example.com=target.example.net)" ;;
              env:*) [[ "${when#env:}" =~ ^[^=]+:[A-Za-z_][A-Za-z0-9_]*$ ]] || die_usage "--done-when env: takes <project>:<NAME> (env:shop:SMTP_HOST), a name and never a value" ;;
              *) die_usage "--done-when takes pr:owner/repo#12, url:https://…, dns:name[=value] or env:project:NAME" ;;
            esac ;;
          *) die_usage 'Usage: deploys todo add "text" [--project <p>] [--url <https…>] [--note "how"] [--done-when pr:owner/repo#n|url:https://…|dns:name[=value]|env:project:NAME]' ;;
        esac
        shift 2
      done
      text="$(printf '%s' "$text" | af_mask)" && note="$(printf '%s' "$note" | af_mask)" || die "todo: the text could not be masked"
      # The same open point twice is one point: a session that runs again adds nothing.
      todo_edit --arg t "$text" --arg p "$project" --arg u "$url" --arg n "$note" --arg w "$when" --argjson now "$(date +%s)" 'def o: if . == "" then null else . end;
        if any(.items[]; .done == null and .text == $t and .project == ($p | o))
        then .items |= map(if .done == null and .text == $t and .project == ($p | o) and $w != "" then .doneWhen = $w else . end)
        else .items += [{id:.next, text:($t | .[0:300]), project:($p | o), url:($u | o), note:($n | .[0:1000] | o), at:$now, done:null} + (if $w == "" then {} else {doneWhen:$w} end)] | .next += 1 end' || return 1
      echo "On your list: $text" ;;
    tick|undo)
      [ -n "${2:-}" ] || die_usage "Usage: deploys todo $1 <id>"
      todo_state | jq -e --arg i "$2" 'any((.items[] | "\(.id)"), .auto[].id; . == $i)' >/dev/null || die "No such point: $2 (deploys todo)"
      todo_edit --arg i "$2" --arg c "$1" --argjson now "$(date +%s)" '($c == "tick") as $d
        # Brought back after it ticked itself off: the condition goes, or the next refresh would tick it again.
        | .items |= map(if "\(.id)" == $i then (if ($d | not) and .why != null then del(.doneWhen, .why) else . end) | .done = (if $d then $now else null end) else . end)
        | if any(.auto[]; .id == $i) then (if $d then .hidden[$i] = $now else del(.hidden[$i]) end) else . end' || return 1
      # A live error ticked off is resolved: it comes back when a later release shows it again.
      case "$2" in live-*) le_set "${2#live-}" "$([ "$1" = tick ] && echo resolved || echo open)" >/dev/null || return 1 ;; esac
      if [ "$1" = tick ]; then echo "Ticked off."; else echo "Back on the list."; fi ;;
    refresh) todo_refresh; echo "Looked again: $(todo_state | jq -r --argjson all false "$TODO_ROWS | length") open." ;;
    *) die_usage 'Usage: deploys todo [list [--all]|add "text" [--project <p>] [--url <u>] [--note "…"]|tick <id>|undo <id>|refresh] [--json]' ;;
  esac
}

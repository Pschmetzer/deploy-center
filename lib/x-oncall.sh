# shellcheck shell=bash
# lib/x-oncall.sh — `deploys oncall`: who is on call (free text: a name, a team, a rota slot), from a date on, so the digest
# and anyone who asks see who looks after failures now. `deploys owners` says whose a project is; this says who is on duty.
#
#   deploys oncall [now] [--json]                     who is on call today
#   deploys oncall at <YYYY-MM-DD> [--json]           who is on call that day (a swap counted)
#   deploys oncall list [--json]                      today's entry and the ones to come
#   deploys oncall set <name> [--from YYYY-MM-DD]     on call from that day (today when left out) until the next entry
#   deploys oncall rota <a,b,c> [--from YYYY-MM-DD] [--weeks 8]   one week each, in turn
#   deploys oncall swap <YYYY-MM-DD> <name> | swap <YYYY-MM-DD> --undo   one day with someone else; the rota stays
#   deploys oncall clear
#
# oncall.json: {"oncall": [{"from": "2026-12-07", "name": "team-web"}, ...], "swaps": {"2026-12-24": "sam"}}. A swap wins for
# its one day (IDEEN-21-cli-b #3), everywhere the name is asked (now, list, digest, failing). Dates are local (now_parts). Nothing is
# deployed. Sourced by deploys; uses CONFIG_DIR, now_parts, atomic_write, die, die_usage, json.
# x-command: oncall | who is on call from which day (a rota by week too); the digest names it | deploys oncall [now|list] [--json] | at <YYYY-MM-DD> | set <name> [--from <date>] | rota <a,b,c> [--weeks 8] | swap <date> <name> | clear

oncall_file() { echo "$CONFIG_DIR/oncall.json"; }
oncall_load() { jq -c '[(.oncall // [])[] | select((.from | type) == "string" and (.from | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) and (.name | type) == "string")] | sort_by(.from)' "$(oncall_file)" 2>/dev/null || echo '[]'; }
oncall_today() { local n; n="$(now_parts)"; echo "${n##* }"; }
oncall_date_ok() { jq -en --arg d "$1" '$d | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") and ((((. + "T12:00:00Z") | fromdateiso8601?) // 0 | strftime("%Y-%m-%d")) == $d)' >/dev/null 2>&1; }  # a date that round-trips (no 02-30)
oncall_name_ok() { [ -n "$1" ] && [ "${#1}" -le 60 ] && [[ "$1" =~ ^[^[:cntrl:],]+$ ]]; }

# oncall_swaps: {"YYYY-MM-DD": name} of single days with someone else ({} without).
oncall_swaps() { jq -c '(.swaps // {}) | if type == "object" then with_entries(select((.key | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) and (.value | type) == "string")) else {} end' "$(oncall_file)" 2>/dev/null || echo '{}'; }

# oncall_now_name: today's name (a swap for today first), or nothing (the digest and failing call it).
oncall_now_name() {
  local t; t="$(oncall_today)"
  oncall_load | jq -r --arg t "$t" --argjson s "$(oncall_swaps)" '$s[$t] // ([.[] | select(.from <= $t)] | last | .name) // empty'
}

# A damaged file reads as empty: writing over it would lose the whole rota, so nothing is written.
oncall_check() {
  [ ! -s "$(oncall_file)" ] || jq -e 'type == "object" and ((.oncall // []) | type) == "array" and ((.swaps // {}) | type) == "object"' "$(oncall_file)" >/dev/null 2>&1 ||
    die "$(oncall_file) is damaged: nothing was changed. Fix it first (deploys lint)."
}

oncall_write() {  # stdin: the new list; [swaps JSON] (default: the swaps kept as they are)
  jq -c --argjson s "${1:-$(oncall_swaps)}" '{oncall: (sort_by(.from) | group_by(.from) | map(last))} + (if $s == {} then {} else {swaps: $s} end)' \
    | atomic_write "$(oncall_file)" || die "Could not write $(oncall_file)"
}

x_oncall_main() {
  local sub="${1:-now}" t from="" weeks=8 l
  [ "$#" -eq 0 ] || shift
  t="$(oncall_today)"
  case "$sub" in
    now|at)
      # at <YYYY-MM-DD>: the same answer for another day, past or to come, a swap counted (IDEEN-23-cli-b #3)
      if [ "$sub" = at ]; then oncall_date_ok "${1:-}" || die_usage "Usage: deploys oncall at <YYYY-MM-DD> [--json]"; t="$1"; shift; fi
      [ "$#" = 0 ] || die_usage "Usage: deploys oncall [now] [--json] | at <YYYY-MM-DD> [--json]"
      l="$(oncall_load | jq -c --arg t "$t" --argjson s "$(oncall_swaps)" '([.[] | select(.from <= $t)] | last) as $r
        | if $s[$t] then {name:$s[$t], from:$t, swap:true, instead:($r.name // null)} else $r end')"
      if [ "${json:-0}" = 1 ]; then jq -c --arg t "$t" --arg k "$([ "$sub" = at ] && echo date || echo today)" --argjson u "$(oncall_load | jq -c --arg t "$t" '[.[] | select(.from > $t)][0].from // null')" '{($k):$t, name:(.name // null), since:(.from // null), swap:(.swap // false), instead:(.instead // null),
        until:(if .name == null then null elif .swap then (($t + "T12:00:00Z") | fromdateiso8601 + 86400 | strftime("%Y-%m-%d")) else $u end)}' <<<"$l"
      elif [ "$l" = null ]; then if [ "$sub" = at ]; then echo "Nobody is on call on $t."; else echo "Nobody is on call (deploys oncall set <name>)."; fi
      else jq -r --arg on "$([ "$sub" = at ] && echo "On call on $t" || echo "On call")" --arg d "$([ "$sub" = at ] && echo "that day" || echo today)" 'if .swap then "\($on): \(.name) (\($d) only\(if .instead then ", instead of \(.instead)" else "" end))" else "\($on): \(.name) (since \(.from))" end' <<<"$l"; fi ;;
    list)
      [ "$#" = 0 ] || die_usage "Usage: deploys oncall list [--json]"
      l="$(oncall_load | jq -c --arg t "$t" '([.[] | select(.from <= $t)] | last // empty | . + {now:true}), (.[] | select(.from > $t) | . + {now:false})' | jq -sc .)"
      l="$(jq -c --arg t "$t" --argjson s "$(oncall_swaps)" '. + [$s | to_entries[] | select(.key >= $t) | {from:.key, name:.value, now:(.key == $t), swap:true}] | sort_by(.from, (.swap // false))' <<<"$l")"
      if [ "${json:-0}" = 1 ]; then echo "$l"
      elif [ "$l" = "[]" ]; then echo "Nobody is on call (deploys oncall set <name>)."
      else jq -r '.[] | "  \(.from)  \(.name)\(if .swap then "   (that day only)" else "" end)\(if .now then "   (now)" else "" end)"' <<<"$l"; fi ;;
    set)
      local name="${1:-}"; [ "$#" = 0 ] || shift
      while [ "$#" -gt 0 ]; do
        case "$1" in --from) from="${2:-}"; shift ;; *) die_usage "Usage: deploys oncall set <name> [--from YYYY-MM-DD]" ;; esac
        shift
      done
      oncall_name_ok "$name" || die_usage "Usage: deploys oncall set <name> [--from YYYY-MM-DD] (a name of 60 characters at most, no comma)"
      [ -n "$from" ] || from="$t"
      oncall_date_ok "$from" || die_usage "--from takes a date like 2026-12-14"
      oncall_check
      oncall_load | jq -c --arg f "$from" --arg n "$name" '[.[] | select(.from != $f)] + [{from:$f, name:$n}]' | oncall_write
      echo "On call from $from: $name" ;;
    rota)
      local names="${1:-}" start; [ "$#" = 0 ] || shift
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --from) from="${2:-}"; shift ;;
          --weeks) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--weeks takes a number, 1 to 52" ;; esac; weeks="$2"; shift ;;
          *) die_usage "Usage: deploys oncall rota <a,b,c> [--from YYYY-MM-DD] [--weeks 8]" ;;
        esac
        shift
      done
      [ "$weeks" -le 52 ] || die_usage "--weeks takes a number, 1 to 52"
      [ -n "$names" ] || die_usage "Usage: deploys oncall rota <a,b,c> [--from YYYY-MM-DD] [--weeks 8]"
      local one
      while IFS= read -r one; do oncall_name_ok "$one" || die_usage "\"$one\" is no name for the rota (a,b,c)"; done < <(printf '%s\n' "$names" | tr ',' '\n')
      # the Monday of this week when no --from is given
      [ -n "$from" ] || from="$(jq -nr --arg t "$t" '($t + "T12:00:00Z") | fromdateiso8601 | . - ((strftime("%u") | tonumber) - 1) * 86400 | strftime("%Y-%m-%d")')"
      oncall_date_ok "$from" || die_usage "--from takes a date like 2026-12-14"
      start="$from"
      oncall_check
      oncall_load | jq -c --arg s "$start" --arg names "$names" --argjson w "$weeks" '
        ($names | split(",")) as $n | (($s + "T12:00:00Z") | fromdateiso8601) as $e
        | [.[] | select(.from < $s)] + [range(0; $w) | {from:(($e + . * 7 * 86400) | strftime("%Y-%m-%d")), name:$n[. % ($n | length)]}]' | oncall_write
      echo "Rota of $weeks week(s) from $start: $(printf '%s' "$names" | sed 's/,/, /g'), one week each. See it: deploys oncall list" ;;
    swap)
      local day="${1:-}" who="${2:-}"
      [ "$#" = 2 ] || die_usage "Usage: deploys oncall swap <YYYY-MM-DD> <name> | swap <YYYY-MM-DD> --undo"
      oncall_date_ok "$day" || die_usage "swap takes a date like 2026-12-24"
      oncall_check
      if [ "$who" = --undo ]; then
        oncall_swaps | jq -e --arg d "$day" 'has($d)' >/dev/null || die "No swap on $day (deploys oncall list)"
        oncall_load | oncall_write "$(oncall_swaps | jq -c --arg d "$day" 'del(.[$d])')"
        echo "$day is back to the rota."; return 0
      fi
      oncall_name_ok "$who" || die_usage "Usage: deploys oncall swap <YYYY-MM-DD> <name> (a name of 60 characters at most, no comma)"
      [[ ! "$day" < "$t" ]] || die "$day is over; a swap is for today or a day to come"
      # past swaps are dropped when a new one is written: the file stays short
      oncall_load | oncall_write "$(oncall_swaps | jq -c --arg d "$day" --arg n "$who" --arg t "$t" 'with_entries(select(.key >= $t)) + {($d): $n}')"
      echo "On call on $day: $who (that day only; deploys oncall swap $day --undo)" ;;
    clear)
      [ "$#" = 0 ] || die_usage "Usage: deploys oncall clear (it takes no arguments)"
      [ ! -s "$(oncall_file)" ] || cp "$(oncall_file)" "$(oncall_file).bak" || die "Could not keep a copy of $(oncall_file); nothing was changed."
      rm -f "$(oncall_file)"; echo "Nobody is on call any more. The old rota is in oncall.json.bak." ;;
    *) die_usage "Usage: deploys oncall [now|list] [--json] | set <name> [--from YYYY-MM-DD] | rota <a,b,c> [--from YYYY-MM-DD] [--weeks 8] | swap <YYYY-MM-DD> <name> | clear" ;;
  esac
}

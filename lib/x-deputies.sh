# shellcheck shell=bash
# lib/x-deputies.sh — `deploys deputies`: who stands in for an owner (of owners.json) while they are away, so a failure or an
# approval does not wait for someone on holiday. `deploys owners` says whose a project is; this says who acts for them now.
#
#   deploys deputies [list] [--json]                          every stand-in, with its days and whether it holds today
#   deploys deputies set <owner> <deputy> [--from YYYY-MM-DD] [--until YYYY-MM-DD]   from today (or --from) until --until
#                                                              (or until removed); a new entry for the same owner replaces the old
#   deploys deputies remove <owner>
#   deploys deputies prune                                    removes every entry whose --until has passed
#   deploys deputies who <project> [--json]                   the owner of a project and who acts for them today
#
# deputies.json: {"deputies": {"team-web": {"deputy": "sam", "from": "2026-12-20", "until": "2027-01-03"}}}. Dates are local
# (now_parts) and both ends count. An entry that has ended stays until removed and is shown as ended. Nothing is deployed and
# nothing is approved: GitHub's approvals still need a person with write access. Sourced by deploys; uses CONFIG_DIR, now_parts,
# atomic_write, die, die_usage, json, and owners_load and OWNERS_JQ (lib/x-owners.sh).
# x-command: deputies | who stands in for an owner while they are away (deputies.json); `who` names the one to ask today | deploys deputies [list] [--json] | set <owner> <deputy> [--from <date>] [--until <date>] | remove <owner> | prune | who <project> [--json]

deputies_file() { echo "$CONFIG_DIR/deputies.json"; }
deputies_load() {
  jq -c '(.deputies // {}) | if type == "object" then with_entries(select((.value | type) == "object" and (.value.deputy | type) == "string")) else {} end' \
    "$(deputies_file)" 2>/dev/null || echo '{}'
}
deputies_today() { local n; n="$(now_parts)"; echo "${n##* }"; }
deputies_date_ok() { jq -en --arg d "$1" '$d | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") and ((((. + "T12:00:00Z") | fromdateiso8601?) // 0 | strftime("%Y-%m-%d")) == $d)' >/dev/null 2>&1; }
deputies_name_ok() { [ -n "$1" ] && [ "${#1}" -le 80 ] && [[ "$1" =~ ^[^[:cntrl:]]+$ ]]; }

# The state of an entry on day $t: "now", "planned" (from a later day) or "ended" (until an earlier one).
DEPUTIES_JQ='def dstate($t): if (.from // "") != "" and .from > $t then "planned" elif (.until // "") != "" and .until < $t then "ended" else "now" end;'

deputies_check() {
  [ ! -s "$(deputies_file)" ] || jq -e 'type == "object" and ((.deputies // {}) | type) == "object"' "$(deputies_file)" >/dev/null 2>&1 ||
    die "$(deputies_file) is damaged: nothing was changed. Fix it first (deploys lint)."
}

deputies_list() {
  local d t; d="$(deputies_load)"; t="$(deputies_today)"
  if [ "${json:-0}" = 1 ]; then
    jq -c --arg t "$t" "$DEPUTIES_JQ"'[to_entries[] | {owner:.key, deputy:.value.deputy, from:(.value.from // null), until:(.value.until // null), state:(.value | dstate($t))}]' <<<"$d"
    return 0
  fi
  if [ "$d" = '{}' ]; then echo "No stand-ins. Set one: deploys deputies set <owner> <deputy> [--until YYYY-MM-DD]"; return 0; fi
  jq -r --arg t "$t" "$DEPUTIES_JQ"'to_entries[] | . as $e | [.key, .value.deputy,
      ((if .value.from then "from " + .value.from else "" end) + (if .value.from and .value.until then " " else "" end) + (if .value.until then "until " + .value.until else "" end)),
      (.value | dstate($t) | if . == "now" then "stands in today" elif . == "planned" then "planned" else "ended (deploys deputies prune)" end)] | @tsv' <<<"$d" \
    | while IFS=$'\t' read -r o w span st; do
        printf '  %-24s -> %-20s %s%s\n' "$o" "$w" "${span:+$span, }" "$st"
      done
}

deputies_who() {
  local p="$1" o d t out
  o="$(owners_load)"; d="$(deputies_load)"; t="$(deputies_today)"
  local plat="" name="$p"; case "$p" in *:*) plat="${p%%:*}"; name="${p#*:}" ;; esac
  out="$(jq -cn --argjson o "$o" --argjson d "$d" --arg t "$t" --arg pl "$plat" --arg n "$name" "$OWNERS_JQ$DEPUTIES_JQ"'
    ({platform:$pl, name:$n} | owner($o)) as $w
    | ($d[$w // ""] // null) as $e
    | {project:(if $pl == "" then $n else $pl + ":" + $n end), owner:$w,
       deputy:(if $e and ($e | dstate($t)) == "now" then $e.deputy else null end),
       until:(if $e and ($e | dstate($t)) == "now" then ($e.until // null) else null end)}
    | . + {ask:(.deputy // .owner)}')" || die "Could not read owners.json or deputies.json"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if .owner == null then "\(.project) has no owner (deploys owners set \(.project) <owner>)."
         elif .deputy then "\(.project): \(.owner), away; ask \(.deputy)\(if .until then " (stands in until \(.until))" else "" end)."
         else "\(.project): ask \(.owner)." end' <<<"$out"
}

x_deputies_main() {
  local sub="${1:-list}" f; f="$(deputies_file)"
  [ "$#" -eq 0 ] || shift
  declare -F owners_load >/dev/null || . "$(dirname "${BASH_SOURCE[0]}")/x-owners.sh"
  case "$sub" in
    list) [ "$#" = 0 ] || die_usage "Usage: deploys deputies [list] [--json]"; deputies_list ;;
    who) [ "$#" = 1 ] || die_usage "Usage: deploys deputies who <project> [--json]"; deputies_who "$1" ;;
    set)
      [ "$#" -ge 2 ] || die_usage "Usage: deploys deputies set <owner> <deputy> [--from YYYY-MM-DD] [--until YYYY-MM-DD]"
      local o="$1" w="$2" from="" until=""; shift 2
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --from) [ -n "${2:-}" ] || die_usage "--from takes a date like 2027-01-03"; from="$2"; shift ;;
          --until) [ -n "${2:-}" ] || die_usage "--until takes a date like 2027-01-03"; until="$2"; shift ;;
          *) die_usage "Unknown option $1. Usage: deploys deputies set <owner> <deputy> [--from YYYY-MM-DD] [--until YYYY-MM-DD]" ;;
        esac
        shift
      done
      deputies_name_ok "$o" || die_usage "The owner is a line of text, 80 characters at most"
      deputies_name_ok "$w" || die_usage "The deputy is a line of text, 80 characters at most"
      [ "$o" != "$w" ] || die_usage "An owner cannot stand in for themselves"
      [ -z "$from" ] || deputies_date_ok "$from" || die_usage "--from takes a date like 2026-12-20"
      [ -z "$until" ] || deputies_date_ok "$until" || die_usage "--until takes a date like 2027-01-03"
      [ -z "$from" ] || [ -z "$until" ] || [ ! "$until" \< "$from" ] || die_usage "--until ($until) is before --from ($from)"
      [ -z "$until" ] || [ ! "$until" \< "$(deputies_today)" ] || die_usage "--until ($until) has passed already"
      deputies_check
      jq -n --argjson d "$(deputies_load)" --arg o "$o" --arg w "$w" --arg f "$from" --arg u "$until" \
        '{deputies:($d + {($o): ({deputy:$w} + (if $f != "" then {from:$f} else {} end) + (if $u != "" then {until:$u} else {} end))})}' \
        | atomic_write "$f" || die "Could not write $f"
      echo "$w stands in for $o${from:+ from $from}${until:+ until $until}."
      # A stand-in who is away themselves today: say so, the one to ask is then their own stand-in.
      local chain; chain="$(deputies_load | jq -r --arg w "$w" --arg t "$(deputies_today)" "$DEPUTIES_JQ"'.[$w] // empty | select(dstate($t) == "now") | .deputy')"
      [ -z "$chain" ] || echo "Note: $w is away today too ($chain stands in for $w)." ;;
    prune)
      [ "$#" = 0 ] || die_usage "Usage: deploys deputies prune"
      deputies_check
      local gone; gone="$(deputies_load | jq -r --arg t "$(deputies_today)" "$DEPUTIES_JQ"'[to_entries[] | select(.value | dstate($t) == "ended") | .key] | join(", ")')"
      if [ -z "$gone" ]; then echo "No stand-in has ended."; return 0; fi
      jq -n --argjson d "$(deputies_load)" --arg t "$(deputies_today)" "$DEPUTIES_JQ"'{deputies:($d | with_entries(select(.value | dstate($t) != "ended")))}' \
        | atomic_write "$f" || die "Could not write $f"
      echo "Removed the ended stand-ins of: $gone." ;;
    remove)
      [ "$#" = 1 ] || die_usage "Usage: deploys deputies remove <owner>"
      deputies_check
      deputies_load | jq -e --arg o "$1" 'has($o)' >/dev/null || die "No stand-in set for \"$1\" (deploys deputies)"
      jq -n --argjson d "$(deputies_load)" --arg o "$1" '{deputies:($d | del(.[$o]))}' | atomic_write "$f" || die "Could not write $f"
      echo "No stand-in for $1 any more." ;;
    *) die_usage "Usage: deploys deputies [list] [--json] | set <owner> <deputy> [--from <date>] [--until <date>] | remove <owner> | prune | who <project> [--json]" ;;
  esac
}

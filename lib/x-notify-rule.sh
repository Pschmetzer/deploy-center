# shellcheck shell=bash
# lib/x-notify-rule.sh — `deploys notify-rule`: which notices one project sends: all of them, only failures, or none until a day.
#
#   deploys notify-rule [list] [--json]                        every rule, and whether it holds today
#   deploys notify-rule set <project> failures|none [--until YYYY-MM-DD]   that day still counts; without it until removed
#   deploys notify-rule set <project> all | remove <project>   back to every notice
#
# notify-rules.json: {"rules": {"shop-web": {"level": "failures", "until": "2026-12-31"}}}; a name may end with * for all that
# start so, the exact name wins, then the longest. Read by integrations/notify/watch.sh (chat and e-mail) and `deploys notify
# check` (a red build). "failures" lets through failed, rolled back, forced and an asked-for approval. The Mac app has its own
# switch in a row's menu. Nothing is sent and nothing is deployed. Sourced by deploys; uses CONFIG_DIR, now_parts, atomic_write,
# deputies_date_ok, die, die_usage, json.
# x-command: notify-rule | per project: every notice, only failures, or none until a day (chat, e-mail and notify check) | deploys notify-rule [list] [--json] | set <project> all|failures|none [--until <date>] | remove <project>

nrule_file() { echo "$CONFIG_DIR/notify-rules.json"; }
nrule_load() { jq -c '(.rules // {}) | if type == "object" then with_entries(select((.value | type) == "object" and (.value.level | IN("failures", "none")))) else {} end' "$(nrule_file)" 2>/dev/null || echo '{}'; }
nrule_today() { local n; n="$(now_parts)"; echo "${n##* }"; }

# The rule of a project on day $t among $rules, or null. Shared with notify check (lib/x-notify.sh); watch.sh has the same lines.
NRULE_JQ='def nrule($rules; $t): . as $n | [$rules | to_entries[] | select((.value.until // "9999") >= $t)
    | select(.key == $n or ((.key | endswith("*")) and (.key[:-1] as $p | $n | startswith($p))))] | max_by([(.key == $n), (.key | length)]) | if . then .value.level else null end;'
: "$NRULE_JQ"   # read by lib/x-notify.sh

x_notify_rule_main() {
  local sub="${1:-list}" p level until="" d f usage="Usage: deploys notify-rule [list] [--json] | set <project> all|failures|none [--until YYYY-MM-DD] | remove <project>"
  [ "$#" = 0 ] || shift
  f="$(nrule_file)"
  # A damaged file is left as it is: writing over it would drop the other rules.
  if [ "$sub" != list ] && [ -s "$f" ]; then jq -e '(.rules // {}) | type == "object"' "$f" >/dev/null 2>&1 || die "$f could not be read; it was left as it is (fix or remove it)."; fi
  case "$sub" in
    list)
      [ "$#" = 0 ] || die_usage "$usage"
      d="$(nrule_load)"
      if [ "${json:-0}" = 1 ]; then jq --arg t "$(nrule_today)" 'to_entries | map({project:.key, level:.value.level, until:(.value.until // null), now:((.value.until // "9999") >= $t)})' <<<"$d"
      else jq -r --arg t "$(nrule_today)" 'if length == 0 then "No rules: every project sends every notice." else to_entries[]
          | "\(.key): \(if .value.level == "none" then "no notices" else "only failures" end)\(if .value.until then (if .value.until < $t then " (ended \(.value.until))" else " until \(.value.until)" end) else "" end)" end' <<<"$d"; fi ;;
    set)
      p="${1:-}"; level="${2:-}"; [ "$#" -ge 2 ] || die_usage "$usage"; shift 2
      while [ "$#" -gt 0 ]; do case "$1" in --until) deputies_date_ok "${2:-}" || die_usage "--until takes a date like 2026-12-31"; until="$2"; shift ;; *) die_usage "$usage" ;; esac; shift; done
      [[ "$p" =~ ^[A-Za-z0-9._:/-]{1,100}\*?$ ]] || die_usage "Not a project name: $p"
      case "$level" in all|failures|none) ;; *) die_usage "$usage" ;; esac
      [ -z "$until" ] || [ ! "$until" \< "$(nrule_today)" ] || die_usage "--until ($until) has passed already"
      jq -n --argjson d "$(nrule_load)" --arg p "$p" --arg l "$level" --arg u "$until" '{rules:(if $l == "all" then $d | del(.[$p]) else $d + {($p): ({level:$l} + (if $u != "" then {until:$u} else {} end))} end)}' \
        | atomic_write "$f" || die "Could not write $f"
      case "$level" in all) echo "$p sends every notice." ;; none) echo "$p sends no notices${until:+ until $until}." ;; *) echo "$p sends only failures${until:+ until $until}." ;; esac ;;
    remove)
      [ "$#" = 1 ] || die_usage "$usage"
      d="$(nrule_load)"; jq -e --arg p "$1" 'has($p)' <<<"$d" >/dev/null || die "There is no rule for $1."
      jq -n --argjson d "$d" --arg p "$1" '{rules:($d | del(.[$p]))}' | atomic_write "$f" || die "Could not write $f"
      echo "$1 sends every notice." ;;
    *) die_usage "$usage" ;;
  esac
}

# shellcheck shell=bash
# lib/x-keys.sh — `deploys keys`: the access review of this Mac's keys (SOC 2 CC6.2/CC6.3, ISO 27001 A.5.18): which key
# each platform uses, where it comes from and how old it is, and when the list was last confirmed. Never a key's value;
# no network (whether a key is accepted is `deploys creds`).
#
#   deploys keys [age] [--json]                       per platform that is on: environment, keychain, login or missing,
#                                                     and the age of a keychain key in days
#   deploys keys review [--every 90] [--max-age 90] [--json] [--exit-zero]
#                                                     the list, the last confirmation, and whether a review is due;
#                                                     exit 1 when it is due or a keychain key is older than --max-age
#   deploys keys confirm --yes [--note "..."]         record that the list was looked at and is right (who, when, which
#                                                     keys, how old) in access-review.json and as a note in the journal
#
# The iPhone app keeps the same rule (ios/App/AccessReview.swift): due after --every days without a confirmation.
# Sourced by deploys; uses CONFIG_DIR, enabled_providers, meta_str, key_of_env, keychain_age_days, journal_add,
# journal_by, require_write, atomic_write, die, die_usage, json.
# x-command: keys | the access review of this Mac's keys: where each platform's key comes from, its age, the last confirmation, due or not (never a value, offline) | deploys keys [age] [--json] | review [--every 90] [--max-age 90] [--json] [--exit-zero] | confirm --yes [--note "..."]

keys_review_file() { echo "$CONFIG_DIR/access-review.json"; }
# Seams the tests replace: is a keychain item there, and its age in days (empty when not known).
keys_keychain_has() { command -v security >/dev/null 2>&1 && security find-generic-password -a "${USER:-$(id -un)}" -s "deploy-center-$1${KC_SUFFIX:-}" >/dev/null 2>&1; }
keys_keychain_age() { keychain_age_days "$1" 2>/dev/null; }

keys_inventory() {   # JSON array: [{platform, label, source, ageDays}]
  local p src age rows=""
  for p in $(enabled_providers); do
    src="login"; age=""
    if key_of_env "$p"; then src="environment"
    elif "${p}_meta" 2>/dev/null | grep -q '"keychain":"'; then
      if keys_keychain_has "$p"; then src="keychain"; age="$(keys_keychain_age "$p")"; else src="missing"; fi
    fi
    rows="$rows$(jq -nc --arg p "$p" --arg l "$(meta_str "$p" label 2>/dev/null)" --arg s "$src" --arg a "$age" \
      '{platform:$p, label:(if $l == "" then $p else $l end), source:$s, ageDays:(if $a == "" then null else ($a | tonumber) end)}')"$'\n'
  done
  printf '%s' "$rows" | jq -cs '.'
}

keys_last() { jq -c '(.confirmed // []) | last // null' "$(keys_review_file)" 2>/dev/null || echo null; }

# keys_review_from <now> <every days> <max age> <inventory> <last confirmation or null>
keys_review_from() {
  jq -nc --argjson now "$1" --argjson every "$2" --argjson max "$3" --argjson inv "$4" --argjson last "$5" '
    ($last.at // null) as $at
    | (if $at == null then null else (($now - ($at | fromdateiso8601)) / 86400 | floor) end) as $since
    | ($inv | map(select(.ageDays != null and .ageDays >= $max) | .platform)) as $old
    | ($inv | map(.platform) | sort) as $now_p
    | (($last.keys // []) | map(.platform) | sort) as $then_p
    | {keys:$inv, every:$every, maxAge:$max, lastConfirmed:$at, lastBy:($last.by // null), daysSince:$since,
       due:($at == null or $since >= $every),
       dueIn:(if $at == null then 0 else ([$every - $since, 0] | max) end),
       changed:($at != null and $now_p != $then_p),
       added:($now_p - $then_p), removed:($then_p - $now_p), old:$old}'
}

keys_review_text() {
  jq -r '
    "Access review of this Mac'"'"'s keys:",
    (if (.keys | length) == 0 then "  no platform is on" else
      (.keys[] | "  \(.label)\(" " * ([16 - (.label | length), 1] | max))\(.source)\(if .ageDays != null then ", \(.ageDays) day\(if .ageDays == 1 then "" else "s" end) old" else "" end)\(if .ageDays != null and .ageDays >= $max then "  (older than \($max) days: rotate it)" else "" end)") end),
    (if .lastConfirmed == null then "Never confirmed. Look at the list, then: deploys keys confirm --yes"
     elif .due then "Last confirmed \(.daysSince) days ago\(if .lastBy then " by \(.lastBy)" else "" end): a review is due (every \(.every) days). deploys keys confirm --yes"
     else "Last confirmed \(.daysSince) day\(if .daysSince == 1 then "" else "s" end) ago\(if .lastBy then " by \(.lastBy)" else "" end); the next review in \(.dueIn) day\(if .dueIn == 1 then "" else "s" end)." end),
    (if .changed then "Changed since then:\(if (.added | length) > 0 then " added \(.added | join(", "))" else "" end)\(if (.removed | length) > 0 then " removed \(.removed | join(", "))" else "" end)." else empty end)' --argjson max "$(jq '.maxAge' <<<"$1")" <<<"$1"
}

keys_confirm() {
  local yes="" note="" inv by now rec f
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --note) note="${2:-}"; shift ;;
      *) die_usage "Usage: deploys keys confirm --yes [--note \"...\"]" ;;
    esac
    shift
  done
  [ -n "$yes" ] || die_usage "deploys keys confirm records that you looked at the list (deploys keys review) and it is right: add --yes"
  require_write "keys confirm"
  [ "${#note}" -le 300 ] || die_usage "--note is at most 300 characters"
  inv="$(keys_inventory)"; by="$(journal_by 2>/dev/null)"; [ -n "$by" ] || by="${USER:-$(id -un)}"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; f="$(keys_review_file)"
  rec="$(jq -nc --arg at "$now" --arg by "$by" --arg n "$note" --argjson k "$inv" '{at:$at, by:$by, keys:$k} + (if $n == "" then {} else {note:$n} end)')"
  { jq -c --argjson r "$rec" '{confirmed:(((.confirmed // []) + [$r]) | .[-50:])}' "$f" 2>/dev/null || jq -nc --argjson r "$rec" '{confirmed:[$r]}'; } \
    | ( umask 077; atomic_write "$f" ) || die "Could not write $f"
  journal_add deploys "" note "Access review confirmed: $(jq -r 'map("\(.label) (\(.source))") | join(", ") | if . == "" then "no key" else . end' <<<"$inv")${note:+ — $note}"
  echo "Confirmed by $by: $(jq length <<<"$inv") key(s). deploys keys review shows when the next review is due."
}

x_keys_main() {
  local sub="${1:-age}"; [ "$#" = 0 ] || shift
  case "$sub" in
    age)
      [ "$#" = 0 ] || die_usage "Usage: deploys keys [age] [--json]"
      local inv; inv="$(keys_inventory)"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$inv"
      else jq -r 'if length == 0 then "No platform is on." else .[] | "\(.label)\(" " * ([16 - (.label | length), 1] | max))\(.source)\(if .ageDays != null then ", \(.ageDays) day\(if .ageDays == 1 then "" else "s" end) old" else "" end)" end' <<<"$inv"; fi ;;
    review)
      local every=90 max=90 ez="" r
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --every) every="${2:-}"; shift ;;
          --max-age) max="${2:-}"; shift ;;
          --exit-zero) ez=1 ;;
          *) die_usage "Usage: deploys keys review [--every 90] [--max-age 90] [--json] [--exit-zero]" ;;
        esac
        shift
      done
      case "$every" in ''|*[!0-9]*|0) die_usage "--every takes a number of days, 1 or more" ;; esac
      case "$max" in ''|*[!0-9]*|0) die_usage "--max-age takes a number of days, 1 or more" ;; esac
      r="$(keys_review_from "$(date +%s)" "$every" "$max" "$(keys_inventory)" "$(keys_last)")" || die "the review could not be put together"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"; else keys_review_text "$r"; fi
      [ -n "$ez" ] || { [ "$(jq -r '.due or ((.old | length) > 0)' <<<"$r")" = false ] || return 1; }
      return 0 ;;
    confirm) keys_confirm "$@" ;;
    -*) x_keys_main age "$sub" "$@" ;;
    *) die_usage "Usage: deploys keys [age] [--json] | review [--every 90] [--max-age 90] [--json] [--exit-zero] | confirm --yes [--note \"...\"]" ;;
  esac
}

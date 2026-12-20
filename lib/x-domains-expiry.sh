# shellcheck shell=bash
# lib/x-domains-expiry.sh — `deploys domains-expiry`: when the registration of each custom domain runs out.
#
#   deploys domains-expiry [--warn 30] [--exit-zero] [--json]
#
# The custom domains of every project (the platform's own addresses left out, as in `deploys domains`), reduced to
# the registered name (shop.example.com → example.com), are looked up once each in RDAP, the public registration
# data (https://rdap.org/domain/<name>, which forwards to the registry). Only the domain name is sent. Answers are kept
# for a day in rdap-cache.json (a name without an answer is asked again). Soonest first; exit 1 when one runs out within --warn days (30) or has run out.
# --exit-zero ends with 0 all the same (what the Mac app reads). A name RDAP does not answer for is "unknown", not a failure; only when it answers for none of them the exit is 1. `deploys domains` reads the TLS certificates instead.
# Reads only. Sourced by deploys; uses all_json, CONFIG_DIR, atomic_write, die_usage, json, DEPLOYS_NOW (tests).
# x-command: domains-expiry | when the registration of each custom domain runs out (RDAP), soonest first; exit 1 within --warn | deploys domains-expiry [--warn 30] [--exit-zero] [--json]

# dexp_registered <host>: the registered name: the last two labels, three under a known second level (co.uk ...). Pure.
dexp_registered() {
  local h="${1%.}" two three
  h="$(printf '%s' "$h" | tr '[:upper:]' '[:lower:]')"
  two="$(printf '%s' "$h" | awk -F. 'NF >= 2 { print $(NF-1) "." $NF }')"
  three="$(printf '%s' "$h" | awk -F. 'NF >= 3 { print $(NF-2) "." $(NF-1) "." $NF }')"
  case "$two" in
    co.uk|org.uk|ac.uk|gov.uk|me.uk|com.au|net.au|org.au|co.nz|org.nz|co.jp|ne.jp|or.jp|com.br|net.br|co.za|com.mx|com.tr|co.in|co.kr|com.cn|com.sg|com.hk|co.at|or.at|\
    com.ua|co.il|co.id|co.th|com.ar|com.co|com.pe|com.ph|com.my|com.vn|com.tw|com.eg|com.sa|com.pk|com.ng|co.ke|net.nz|net.in|org.in|or.kr|net.cn|org.cn|org.br|org.mx|org.za|org.il|org.ua)
      echo "${three:-$h}" ;;
    *) echo "${two:-$h}" ;;
  esac
}

# dexp_lookup <name>: the expiry date of the registration (ISO 8601) from RDAP, or nothing.
dexp_lookup() {
  command -v curl >/dev/null 2>&1 || return 0
  curl -fsSL --max-time 15 -H 'Accept: application/rdap+json' "https://rdap.org/domain/$1" 2>/dev/null \
    | jq -r '[(.events // [])[] | select(.eventAction == "expiration") | .eventDate] | .[0] // empty' 2>/dev/null
}

# dexp_from <rows: [{platform, name, host, domain, expires}]> <now> <warn>: {warnDays, domains:[…], problems}. Pure.
dexp_from() {
  jq -c --argjson now "$2" --argjson w "$3" '
    def t: (. // "" | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null);
    [ group_by(.domain)[] | . as $g
      | ($g[0].expires | t) as $e
      | {domain: $g[0].domain, expires: ($g[0].expires // null),
         daysLeft: (if $e == null then null else (($e - $now) / 86400 | floor) end),
         projects: ([$g[] | "\(.platform):\(.name)"] | unique), hosts: ([$g[] | .host] | unique)}
      | . + {state: (if .daysLeft == null then "unknown" elif .daysLeft < 0 then "expired" elif .daysLeft < $w then "warn" else "ok" end)} ]
    | sort_by([(.daysLeft // 999999), .domain])
    | {warnDays: $w, domains: ., problems: ([.[] | select(.state == "warn" or .state == "expired")] | length)}' <<<"$1"
}

dexp_print() {
  local n; n="$(jq '.domains | length' <<<"$1")"
  if [ "$n" = 0 ]; then echo "No custom domain: the projects use only the platforms' own addresses."; return 0; fi
  echo "Domain registrations, soonest first:"
  jq -r '.domains[] | "  \(.domain)  \(if .daysLeft == null then "unknown (RDAP did not say)" elif .daysLeft < 0 then "RAN OUT \(-.daysLeft) day\(if .daysLeft == -1 then "" else "s" end) ago" else "\(.daysLeft) day\(if .daysLeft == 1 then "" else "s" end), until \(.expires[0:10])" end)\(if .state == "warn" then "  RENEW SOON" else "" end)",
    "    \(.projects | join(", "))"' <<<"$1"
  if jq -e '.domains | all(.state == "unknown")' <<<"$1" >/dev/null; then echo "No expiry date could be read (no network?): this is not an all-clear."; fi
  [ "$(jq .problems <<<"$1")" = 0 ] || echo "Renew at your registrar; nothing was changed here."
}

# dexp_site <name>: "name<TAB>expiry" for probe_par.
dexp_site() { printf '%s\t%s\n' "$1" "$(dexp_lookup "$1")"; }

x_domains_expiry_main() {
  local warn=30 all hosts rows="[]" cache cf now pl nm h d e ask="" out usage="Usage: deploys domains-expiry [--warn 30] [--exit-zero] [--json]" zero=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --warn) warn="${2:-}"; [[ "$warn" =~ ^[0-9]+$ ]] && [ "$warn" -ge 1 ] || die_usage "--warn takes a number of days, 1 or more"; shift ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  hosts="$(probe_custom_hosts "$all")"
  cf="$CONFIG_DIR/rdap-cache.json"
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache=""
  [ -n "$cache" ] || cache="{}"
  # An answer of the last day is used again; a name RDAP did not answer for is asked again next time.
  local fresh='.[$d] | select(type == "object" and ((.at // 0) | type) == "number" and ($now - (.at // 0)) < 86400) | .expires // "" | strings'
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    e="$(jq -r --arg d "$d" --argjson now "$now" "$fresh" <<<"$cache" 2>/dev/null)" || e=""
    [ -n "$e" ] || ask="$ask$d"$'\n'
  done <<<"$(while IFS=$'\t' read -r pl nm h; do [ -z "$h" ] || dexp_registered "$h"; done <<<"$hosts" | awk '!seen[$0]++')"
  # A few at a time: rdap.org is shared.
  while IFS=$'\t' read -r d e; do
    [ -z "$e" ] || cache="$(jq -c --arg d "$d" --arg e "$e" --argjson now "$now" '. + {($d): {expires: $e, at: $now}}' <<<"$cache")"
  done <<<"$(probe_par 4 dexp_site <<<"$ask")"
  while IFS=$'\t' read -r pl nm h; do
    [ -n "$h" ] || continue
    d="$(dexp_registered "$h")"
    e="$(jq -r --arg d "$d" --argjson now "$now" "$fresh" <<<"$cache" 2>/dev/null)" || e=""
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg h "$h" --arg d "$d" --arg e "$e" '. + [{platform:$p, name:$n, host:$h, domain:$d, expires:(if $e == "" then null else $e end)}]' <<<"$rows")"
  done <<<"$hosts"
  mkdir -p "$CONFIG_DIR" 2>/dev/null && printf '%s\n' "$cache" | atomic_write "$cf" 2>/dev/null || true
  out="$(dexp_from "$rows" "$now" "$warn")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else dexp_print "$out"; fi
  [ "$zero" = 1 ] || jq -e '.problems == 0 and ((.domains | length) == 0 or any(.domains[]; .state != "unknown"))' <<<"$out" >/dev/null || return 1
}

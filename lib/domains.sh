# shellcheck shell=bash
# lib/domains.sh — `deploys domains [--warn 30] [--json]`: the address of every project and how long its TLS certificate
# lasts, custom domains apart from the platform's own (name.vercel.app, onrender.com ...). Exit 1 when one is inside
# the warning threshold or has expired. A host that cannot be reached is "unknown", not a failure.
# Registration expiry is not read (no whois): only the certificate.
#
# `deploys domains <project> [--json]`: the domains set on one project at its host (Vercel, Render, Netlify), whether
# the host has verified each and whether DNS points right, with the records it asks for. Exit 1 when one is not.
# Sourced by deploys; uses all_json, cert_days_left, table, resolve, safe_name, meta_str, the providers' *_call.

# domains_from <warn days> <now unused>: stdin is TSV lines `platform<TAB>project<TAB>host<TAB>days` (days empty = unknown).
domains_from() {
  jq -cRs --argjson warn "$1" '
    def platformhost: test("(\\.vercel\\.app|\\.onrender\\.com|\\.netlify\\.app|\\.pages\\.dev|\\.workers\\.dev|\\.fly\\.dev|\\.herokuapp\\.com|\\.railway\\.app|\\.up\\.railway\\.app|\\.amplifyapp\\.com|\\.web\\.app|\\.firebaseapp\\.com)$");
    [ split("\n")[] | select(length > 0) | split("\t")
      | {platform:.[0], name:.[1], host:.[2], daysLeft:(if (.[3] // "") == "" then null else (.[3] | tonumber) end)}
      | . + {kind:(if (.host | platformhost) then "platform" else "custom" end)}
      | . + {state:(if .daysLeft == null then "unknown" elif .daysLeft < 0 then "expired" elif .daysLeft < $warn then "warn" else "ok" end)} ]
    | {warnDays:$warn, domains:., problems:([.[] | select(.state == "warn" or .state == "expired")] | length)}'
}

domains_print() {  # stdin: domains JSON
  jq -r '.domains[] | [.platform, .name, .host, .kind, (if .daysLeft == null then "unknown" elif .daysLeft < 0 then "expired \(-.daysLeft) days ago" else "\(.daysLeft) days" end), (if .state == "warn" then "RENEW SOON" elif .state == "expired" then "EXPIRED" else "" end)] | @tsv' \
    | (printf 'PLATFORM\tPROJECT\tHOST\tKIND\tCERT LEFT\tNOTE\n'; cat) | table
}

# One row per domain of a project: {name, redirect, branch, verified (true, false or null: the host does not say),
# dns ("ok", "misconfigured", "no certificate" or null), records:[{type, name, value}]}.
domains_vercel() {  # domains_vercel <project id>
  local list n c rows='[]' row
  vercel_project_ok "$1"
  list="$(vercel_call "/v9/projects/$1/domains?limit=100")" || return 1
  list="$(printf '%s' "$list" | jq -ce '.domains | if type == "array" then . else error("no list") end
    | [.[] | {name, redirect:(.redirect // null), branch:(.gitBranch // null), verified:(.verified == true), dns:null,
        records:[(.verification // [])[] | {type, name:.domain, value}]}]')" || return 1
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    n="$(jq -r .name <<<"$row")"
    # A name goes into the path only when it looks like one; an unreadable answer stays unknown, not "ok".
    if [[ "$n" =~ ^[A-Za-z0-9._-]+$ ]] && c="$(vercel_call "/v6/domains/$n/config" 2>/dev/null)"; then
      row="$(jq -c --argjson c "$(printf '%s' "$c" | jq -c 'if (.misconfigured | type) == "boolean" then .misconfigured else null end' 2>/dev/null || echo null)" \
        '.dns = (if $c == null then null elif $c then "misconfigured" else "ok" end)' <<<"$row")"
    fi
    rows="$(jq -c --argjson r "$row" '. + [$r]' <<<"$rows")"
  done <<<"$(jq -c '.[]' <<<"$list")"
  printf '%s\n' "$rows"
}
domains_render() {  # domains_render <service id>
  render_call GET "/services/$1/custom-domains?limit=100" | jq -ce 'if type == "array" then . else error("no list") end
    | [.[] | .customDomain // . | {name, redirect:((.redirectForName // "") | if . == "" then null else . end), branch:null,
        verified:(.verificationStatus == "verified"), dns:null, records:[]}]'
}
domains_netlify() {  # domains_netlify <site id>
  local site ssl
  site="$(netlify_call GET "/sites/$1")" || return 1
  # No certificate yet is an error answer: then no name is covered.
  ssl="$(netlify_call GET "/sites/$1/ssl" 2>/dev/null | jq -c 'if (.domains | type) == "array" then .domains else [] end' 2>/dev/null)" || ssl='[]'
  printf '%s' "$site" | jq -ce --argjson s "${ssl:-[]}" 'if type == "object" and has("id") then . else error("no site") end
    | [(.custom_domain // empty), (.domain_aliases // [])[]] | map(select(. != "")) | map(. as $n | ($n | sub("^[^.]+"; "*")) as $w
      | {name:$n, redirect:null, branch:null, verified:null, dns:(if ($s | index($n)) or ($s | index($w)) then "ok" else "no certificate" end), records:[]})'
}

domains_project_print() {  # stdin: the JSON of domains_project
  jq -r 'if (.domains | length) == 0 then "No domain of its own is set on \(.name)."
    else (.domains[] | "\(.name)  \(if .verified == false then "NOT VERIFIED" elif .verified then "verified" else "" end)\(if .dns == "ok" then "  DNS ok" elif .dns == "misconfigured" then "  DNS WRONG" elif .dns == "no certificate" then "  NO CERTIFICATE" else "" end)\(if .redirect then "  -> \(.redirect)" else "" end)\(if .branch then "  (branch \(.branch))" else "" end)",
      (.records[] | "    set \(.type) \(.name) = \(.value)")) end' | tr -d '\000-\010\013-\037\177'
}

domains_project() {  # domains_project <name>
  local rows out
  safe_name "$1"; resolve "$1"
  case "$PLAT" in vercel|render|netlify) ;; *) die "$(meta_str "$PLAT" label): deploys reads domains for Vercel, Render and Netlify only" ;; esac
  rows="$("domains_$PLAT" "$PID")" || die "$(meta_str "$PLAT" label): the domains of $PNAME could not be read"
  out="$(jq -c --arg p "$PLAT" --arg n "$PNAME" '{platform:$p, name:$n, domains:., problems:([.[] | select(.verified == false or (.dns != null and .dns != "ok"))] | length)}' <<<"$rows")" || die "The domains of $PNAME could not be read"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else domains_project_print <<<"$out"; fi
  [ "$(jq .problems <<<"$out")" = 0 ] || exit 1
  exit 0
}

domains_main() {
  local warn=30 rc=0 all hosts rows pl nm h d out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --warn) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--warn takes a number of days, 1 or more" ;; esac; warn="$2"; shift ;;
      -*) die "Unknown option $1. Usage: deploys domains [<project>] [--warn 30] [--json]" ;;
      *) [ "$#" = 1 ] || die "Usage: deploys domains <project> [--json]"; domains_project "$1" ;;
    esac
    shift
  done
  command -v openssl >/dev/null 2>&1 || die "openssl is missing: the certificates cannot be read."
  all="$(all_json)" || rc=$?
  hosts="$(echo "$all" | jq -r '.[] | .platform as $pl | .name as $n | [.domain, .url] | map(select(. != null and . != "") | sub("^[a-z]+://"; "") | sub("[/:].*$"; "")) | unique | .[] | "\($pl)\t\($n)\t\(.)"')"
  rows=""
  local t uh i=0; t="$(mktemp -d)"
  uh="$(printf '%s\n' "$hosts" | cut -f3 | grep -v '^$' | sort -u)" || uh=""
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    i=$((i + 1))
    while [ "$(jobs -r | wc -l)" -ge 8 ]; do sleep 0.1; done
    { printf '%s\t%s\n' "$h" "$(cert_days_left "$h")"; } > "$t/$i" </dev/null &
  done <<< "$uh"
  wait
  cat "$t"/* > "$t/all" 2>/dev/null || true
  while IFS=$'\t' read -r pl nm h; do
    [ -n "$h" ] || continue
    d="$(awk -F'\t' -v h="$h" '$1 == h { print $2; exit }' "$t/all")"
    rows="$rows$pl"$'\t'"$nm"$'\t'"$h"$'\t'"$d"$'\n'
  done <<< "$hosts"
  rm -rf "${t:?}"
  # complete: every host's projects were read; false when a provider could not be listed (its hosts are missing).
  out="$(printf '%s' "$rows" | domains_from "$warn" | jq -c --argjson c "$([ "$rc" = 0 ] && echo true || echo false)" '. + {complete: $c}')"
  if [ "${json:-0}" = 1 ]; then echo "$out" | jq .; else echo "$out" | domains_print; fi
  [ "$(echo "$out" | jq .problems)" = 0 ] || exit 1
  exit "$rc"
}

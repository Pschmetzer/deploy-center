# shellcheck shell=bash
# lib/x-dns-check.sh — `deploys dns-check`: does each custom domain's DNS point at the host its project runs on?
#
#   deploys dns-check [--exit-zero] [--json]
#
# The custom domains of every project (the platform's own addresses left out, as in `deploys domains`) are resolved
# with the Mac's own resolver (dig, else host): the CNAME, else the A records. Each answer is checked against the host:
# "ok" when the CNAME ends in one of its domains (vercel-dns.com, netlify.app, onrender.com …) or an A record is one of
# its published addresses, "elsewhere" when it names another host (a move that is half done), "none" when nothing
# answers, "unknown" when it is neither (a proxy such as Cloudflare, or an address this table does not know). Problems
# first; exit 1 on "elsewhere" or "none" (--exit-zero: 0 all the same, what the Mac app reads). Nothing leaves the Mac
# but DNS queries. Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: dns-check | does each custom domain's DNS (CNAME or A) point at the host its project runs on? | deploys dns-check [--exit-zero] [--json]

# What each host answers with: CNAME suffixes and A addresses (from their docs). Only addresses that belong to one host
# alone; a shared CDN address would make "elsewhere" wrong, so it is left out and reads as "unknown".
DNSC_HOSTS='{
  "vercel": {"cname": ["vercel-dns.com", "vercel.app"], "a": ["76.76.21.21"]},
  "netlify": {"cname": ["netlify.app", "netlify.com", "netlifyglobalcdn.com"], "a": ["75.2.60.5", "99.83.231.61"]},
  "render": {"cname": ["onrender.com", "render.com"], "a": ["216.24.57.1"]},
  "cloudflare": {"cname": ["pages.dev", "workers.dev", "cdn.cloudflare.net"], "a": []},
  "fly": {"cname": ["fly.dev", "edgeapp.net"], "a": []},
  "heroku": {"cname": ["herokudns.com", "herokuapp.com"], "a": []},
  "ghpages": {"cname": ["github.io"], "a": ["185.199.108.153", "185.199.109.153", "185.199.110.153", "185.199.111.153"]},
  "railway": {"cname": ["railway.app", "up.railway.app"], "a": []},
  "amplify": {"cname": ["amplifyapp.com"], "a": []},
  "firebase": {"cname": ["web.app", "firebaseapp.com"], "a": ["199.36.158.100"]},
  "deno": {"cname": ["deno.dev", "deno.net"], "a": ["34.120.54.55"]},
  "koyeb": {"cname": ["koyeb.app"], "a": []},
  "digitalocean": {"cname": ["ondigitalocean.app"], "a": []},
  "northflank": {"cname": ["code.run", "northflank.app"], "a": []}
}'

# dnsc_lookup <name>: "cname<TAB>target" or "a<TAB>address" lines from the local resolver; nothing when none answers.
dnsc_lookup() {
  local c a
  if command -v dig >/dev/null 2>&1; then
    c="$(dig +short +time=3 +tries=1 CNAME "$1" 2>/dev/null | sed -n '1s/\.$//p')"
    if [ -n "$c" ]; then printf 'cname\t%s\n' "$c"; return 0; fi
    a="$(dig +short +time=3 +tries=1 A "$1" 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+){3}$')"
  elif command -v host >/dev/null 2>&1; then
    c="$(host -W 3 -t CNAME "$1" 2>/dev/null | sed -n 's/.* is an alias for \(.*\)\.$/\1/p' | head -1)"
    if [ -n "$c" ]; then printf 'cname\t%s\n' "$c"; return 0; fi
    a="$(host -W 3 -t A "$1" 2>/dev/null | sed -n 's/.* has address \([0-9.]*\)$/\1/p')"
  fi
  [ -z "$a" ] || printf '%s\n' "$a" | awk '{ print "a\t" $0 }'
}

# dnsc_from <rows: [{platform, name, host, answers:[{type, value}]}]>: {domains:[…], problems}. Pure.
dnsc_from() {
  jq -c --argjson h "$DNSC_HOSTS" '
    def owner($v; $type): [$h | to_entries[] | select(if $type == "cname" then (.value.cname | any(. as $s | ($v | ascii_downcase) == $s or ($v | ascii_downcase | endswith("." + $s)))) else (.value.a | index($v)) end) | .key];
    [ group_by([.host, .platform])[] | .[0] as $d
      | ([.[].answers[]] | unique) as $ans
      | ([$ans[] | owner(.value; .type)[]] | unique) as $owners
      | {host: $d.host, platform: $d.platform, projects: ([.[] | "\(.platform):\(.name)"] | unique), answers: $ans,
         pointsTo: $owners,
         state: (if ($ans | length) == 0 then "none"
                 elif ($owners | index($d.platform)) then "ok"
                 elif ($owners | length) > 0 then "elsewhere"
                 else "unknown" end)} ]
    | sort_by([({elsewhere: 0, none: 1, unknown: 2, ok: 3}[.state]), .host])
    | {domains: ., problems: ([.[] | select(.state == "elsewhere" or .state == "none")] | length)}' <<<"$1"
}

dnsc_print() {
  if [ "$(jq '.domains | length' <<<"$1")" = 0 ]; then echo "No custom domain: the projects use only the platforms' own addresses."; return 0; fi
  echo "DNS of the custom domains, problems first:"
  jq -r 'def ans: [.answers[] | "\(.type | ascii_upcase) \(.value)"] | join(", ");
    .domains[] | "  \(.host)  " + (if .state == "ok" then "ok (\(ans))"
      elif .state == "elsewhere" then "POINTS AT \(.pointsTo | join("/")), not \(.platform) (\(ans))"
      elif .state == "none" then "NO RECORD: the name does not resolve"
      else "unknown (\(ans)): a proxy, or an address this check does not know" end),
      "    \(.projects | join(", "))"' <<<"$1"
  [ "$(jq .problems <<<"$1")" = 0 ] || echo "Fix the records at your DNS provider (the host's dashboard names the target); nothing was changed here."
}

x_dns_check_main() {
  local zero=0 all hosts rows="[]" pl nm h ans out usage="Usage: deploys dns-check [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v dig >/dev/null 2>&1 || command -v host >/dev/null 2>&1 || die "deploys dns-check needs dig or host (both come with macOS)"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  hosts="$(jq -r '.[] | .platform as $pl | .name as $n | [.domain, .url] | map(select(. != null and . != "") | sub("^[a-z]+://"; "") | sub("[/:].*$"; ""))
      | unique | .[] | select(test("(\\.vercel\\.app|\\.onrender\\.com|\\.netlify\\.app|\\.pages\\.dev|\\.workers\\.dev|\\.fly\\.dev|\\.herokuapp\\.com|\\.railway\\.app|\\.amplifyapp\\.com|\\.web\\.app|\\.firebaseapp\\.com|\\.deno\\.dev|\\.koyeb\\.app|\\.ondigitalocean\\.app|\\.github\\.io|\\.code\\.run|localhost)$") | not)
      | select(test("^[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$")) | "\($pl)\t\($n)\t\(ascii_downcase)"' <<<"$all")"
  while IFS=$'\t' read -r pl nm h; do
    [ -n "$h" ] || continue
    ans="$(dnsc_lookup "$h" | jq -Rnc '[inputs | select(length > 0) | split("\t") | {type: .[0], value: .[1]}]')"
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg h "$h" --argjson a "$ans" '. + [{platform: $p, name: $n, host: $h, answers: $a}]' <<<"$rows")"
  done <<<"$hosts"
  out="$(dnsc_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else dnsc_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

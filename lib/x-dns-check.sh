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
# first; exit 1 on "elsewhere", "none" or a lookup that failed (--exit-zero: 0 all the same, what the Mac app reads). Nothing leaves the Mac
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
  "northflank": {"cname": ["code.run", "northflank.app"], "a": []},
  "cfworkers": {"cname": ["workers.dev"], "a": []},
  "scalingo": {"cname": ["scalingo.io"], "a": []}
}'

# dnsc_lookup <name>: "cname<TAB>target" or "a<TAB>address" lines from the local resolver; nothing when the name has
# no record, "error<TAB>lookup" when the question itself failed (no network, a timeout).
dnsc_lookup() {
  local r a t
  if command -v dig >/dev/null 2>&1; then
    for t in CNAME A; do
      r="$(dig +short +time=3 +tries=1 "$t" "$1" 2>/dev/null)" || { printf 'error\tlookup\n'; return 0; }
      if [ "$t" = CNAME ]; then
        a="$(sed -n '1s/\.$//p' <<<"$r")"
        [ -z "$a" ] || { printf 'cname\t%s\n' "$a"; return 0; }
      else a="$(grep -E '^[0-9]+(\.[0-9]+){3}$' <<<"$r")"; fi
    done
  elif command -v host >/dev/null 2>&1; then
    for t in CNAME A; do
      # host fails for a name that does not exist too: only the message tells them apart.
      r="$(host -W 3 -t "$t" "$1" 2>&1)" || case "$r" in *NXDOMAIN*) r="" ;; *) printf 'error\tlookup\n'; return 0 ;; esac
      if [ "$t" = CNAME ]; then
        a="$(sed -n 's/.* is an alias for \(.*\)\.$/\1/p' <<<"$r" | head -1)"
        [ -z "$a" ] || { printf 'cname\t%s\n' "$a"; return 0; }
      else a="$(sed -n 's/.* has address \([0-9.]*\)$/\1/p' <<<"$r")"; fi
    done
  fi
  [ -z "$a" ] || printf '%s\n' "$a" | awk '{ print "a\t" $0 }'
}

# dnsc_from <rows: [{platform, name, host, answers:[{type, value}]}]>: {domains:[…], problems}. Pure.
dnsc_from() {
  jq -c --argjson h "$DNSC_HOSTS" '
    def owner($v; $type): [$h | to_entries[] | select(if $type == "cname" then (.value.cname | any(. as $s | ($v | ascii_downcase) == $s or ($v | ascii_downcase | endswith("." + $s)))) else (.value.a | index($v)) end) | .key];
    [ group_by([.host, .platform])[] | .[0] as $d
      | ([.[].answers[]] | unique) as $raw
      | ([$raw[] | select(.type != "error")]) as $ans
      | (($raw | length) > 0 and ($ans | length) == 0) as $failed
      | ([$ans[] | owner(.value; .type)[]] | unique) as $owners
      | {host: $d.host, platform: $d.platform, projects: ([.[] | "\(.platform):\(.name)"] | unique), answers: $ans,
         pointsTo: $owners, lookupFailed: $failed,
         state: (if $failed then "unknown"
                 elif ($ans | length) == 0 then "none"
                 elif ($owners | index($d.platform)) then "ok"
                 elif ($owners | length) > 0 then "elsewhere"
                 else "unknown" end)} ]
    | sort_by([({elsewhere: 0, none: 1, unknown: 2, ok: 3}[.state]), .host])
    | {domains: ., problems: ([.[] | select(.state == "elsewhere" or .state == "none")] | length),
       unchecked: ([.[] | select(.lookupFailed)] | length)}' <<<"$1"
}

dnsc_print() {
  if [ "$(jq '.domains | length' <<<"$1")" = 0 ]; then echo "No custom domain: the projects use only the platforms' own addresses."; return 0; fi
  echo "DNS of the custom domains, problems first:"
  jq -r 'def ans: [.answers[] | "\(.type | ascii_upcase) \(.value)"] | join(", ");
    .domains[] | "  \(.host)  " + (if .lookupFailed then "NOT CHECKED: the DNS lookup failed (no network, or a timeout)"
      elif .state == "ok" then "ok (\(ans))"
      elif .state == "elsewhere" then "POINTS AT \(.pointsTo | join("/")), not \(.platform) (\(ans))"
      elif .state == "none" then "NO RECORD: the name does not resolve"
      else "unknown (\(ans)): a proxy, or an address this check does not know" end),
      "    \(.projects | join(", "))"' <<<"$1"
  [ "$(jq .problems <<<"$1")" = 0 ] || echo "Fix the records at your DNS provider (the host's dashboard names the target); nothing was changed here."
}

# dnsc_site <platform<TAB>name<TAB>host>: one row for dnsc_from.
dnsc_site() {
  local pl nm h ans
  IFS=$'\t' read -r pl nm h <<<"$1"
  ans="$(dnsc_lookup "$h" | jq -Rnc '[inputs | select(length > 0) | split("\t") | {type: .[0], value: .[1]}]')"
  jq -nc --arg p "$pl" --arg n "$nm" --arg h "$h" --argjson a "$ans" '{platform: $p, name: $n, host: $h, answers: $a}'
}

x_dns_check_main() {
  local zero=0 all hosts rows out usage="Usage: deploys dns-check [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v dig >/dev/null 2>&1 || command -v host >/dev/null 2>&1 || die "deploys dns-check needs dig or host (both come with macOS)"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  hosts="$(probe_custom_hosts "$all")"
  rows="$(probe_par 6 dnsc_site <<<"$hosts" | jq -sc .)"
  out="$(dnsc_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else dnsc_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq '.problems + .unchecked' <<<"$out")" = 0 ] || return 1
}

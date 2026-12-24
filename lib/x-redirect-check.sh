# shellcheck shell=bash
# lib/x-redirect-check.sh — `deploys redirect-check`: do http:// and the www/apex twin of each custom domain lead to
# one https address?
#
#   deploys redirect-check [<project>...] [--exit-zero] [--json]
#
# For every custom domain of the projects (the platforms' own addresses left out), curl follows four addresses:
# http:// and https:// of the domain and of its twin (www.example.com for example.com, and back). Checked: http://
# ends on https:// ("no https redirect" otherwise), and every address that answers ends on the same address ("split"
# when the twin lands somewhere else, which halves the search ranking and the cookies). A twin that does not resolve
# is fine. Problems first; exit 1 on one (--exit-zero: 0 all the same, what the Mac app reads). Reads only.
# Domains are asked six at a time (probe_par). Sourced by deploys; uses probe_par, all_json, die, die_usage, json.
# x-command: redirect-check | does http:// and the www/apex twin of each custom domain lead to one https address? | deploys redirect-check [<project>...] [--exit-zero] [--json]

# rdc_follow <url>: "<code> <final url>"; "000 -" when nothing answers.
rdc_follow() {
  local o
  o="$(curl -sSL --max-time 15 --max-redirs 10 -A 'deploys-redirect-check' -o /dev/null -w '%{http_code} %{url_effective}' "$1" 2>/dev/null)" || o=""
  case "$o" in [1-5][0-9][0-9]\ *) echo "$o" ;; *) echo "000 -" ;; esac
}

# rdc_twin <host>: www.<host> for an apex, <host> without www. for a www name.
rdc_twin() { case "$1" in www.*) echo "${1#www.}" ;; *) echo "www.$1" ;; esac; }

# rdc_site <platform\tname\thost>: one row for rdc_from; run by probe_par, so up to six domains at a time, and the four
# addresses of a domain at once (a dead domain costs 15 s, not 60).
rdc_site() {
  local pl nm h tw res
  IFS=$'\t' read -r pl nm h <<<"$1"
  [ -n "$h" ] || return 0
  tw="$(rdc_twin "$h")"
  res="$(printf '%s\n' "https://$h" "http://$h" "https://$tw" "http://$tw" | probe_par 4 rdc_follow | jq -Rnc '[inputs | split(" ") | {code: .[0], final: .[1]}] | {https: .[0], http: .[1], twinHttps: .[2], twinHttp: .[3]}')"
  jq -nc --arg p "$pl" --arg n "$nm" --arg h "$h" --arg t "$tw" --argjson x "$res" '{platform: $p, name: $n, host: $h, twin: $t, results: $x}'
}

# rdc_from <rows: [{platform, name, host, twin, results:{http, https, twinHttp, twinHttps: {code, final}}}]>: report. Pure.
rdc_from() {
  jq -c '
    def norm: if . == null or . == "-" then null else sub("/+$"; "") | sub("^(?<s>https?://)(?<h>[^/]+)"; "\(.s)\(.h | ascii_downcase)") end;
    def up: .code != "000" and (.code | tonumber) < 500;
    [ .[] | . as $r | .results as $x
      | ([$x.https, $x.http, $x.twinHttps, $x.twinHttp] | map(select(up) | .final | norm | select(. != null and startswith("https://"))) | unique) as $finals
      | ([ (if ($x.http | up) and (($x.http.final // "") | startswith("https://") | not) then "no https redirect" else empty end),
           (if ($x.twinHttp | up) and (($x.twinHttp.final // "") | startswith("https://") | not) then "no https redirect on \($r.twin)" else empty end),
           (if ($finals | length) > 1 then "split: \($finals | join(" and "))" else empty end),
           (if ($x.https | up | not) and ($x.http | up | not) then "no answer" else empty end) ]) as $p
      | {platform, name, host, twin, canonical: ($finals[0] // null), twinAnswers: (($x.twinHttps | up) or ($x.twinHttp | up)),
         problems: $p, state: (if ($p | length) == 0 then "ok" elif ($p | index("no answer")) then "down" else "problem" end)} ]
    | sort_by([({problem: 0, down: 1, ok: 2}[.state]), .host])
    | {domains: ., problems: ([.[] | select(.state == "problem")] | length)}' <<<"$1"
}

rdc_print() {
  if [ "$(jq '.domains | length' <<<"$1")" = 0 ]; then echo "No custom domain: the projects use only the platforms' own addresses."; return 0; fi
  echo "Redirects of the custom domains, problems first:"
  jq -r '.domains[] | "  \(.host)  " + (if .state == "ok" then "ok → \(.canonical)\(if .twinAnswers then " (\(.twin) too)" else "" end)" elif .state == "down" then "no answer" else (.problems | join("; ")) end),
      "    \(.platform):\(.name)"' <<<"$1"
  [ "$(jq .problems <<<"$1")" = 0 ] || echo "Set the redirect in the host's domain settings (one primary domain, the other redirects); nothing was changed here."
}

x_redirect_check_main() {
  local zero=0 names=() all hosts rows out usage="Usage: deploys redirect-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys redirect-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  hosts="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | .platform as $pl | .name as $nm | [.domain] | map(select(. != null and . != "") | sub("^[a-z]+://"; "") | sub("[/:].*$"; "") | ascii_downcase)
      | .[] | select(test("(\\.vercel\\.app|\\.onrender\\.com|\\.netlify\\.app|\\.pages\\.dev|\\.workers\\.dev|\\.fly\\.dev|\\.herokuapp\\.com|\\.railway\\.app|\\.amplifyapp\\.com|\\.web\\.app|\\.firebaseapp\\.com|\\.deno\\.dev|\\.koyeb\\.app|\\.ondigitalocean\\.app|\\.github\\.io|\\.code\\.run)$") | not)
      | select(test("^[a-z0-9.-]+\\.[a-z]{2,}$")) | "\($pl)\t\($nm)\t\(.)"' <<<"$all" | awk -F'\t' '!seen[$3]++')"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$hosts" ]; then die "No custom domain for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 rdc_site <<<"$hosts" | jq -sc .)"
  out="$(rdc_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else rdc_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

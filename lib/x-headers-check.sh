# shellcheck shell=bash
# lib/x-headers-check.sh — `deploys headers-check`: the security headers of each production site, with a grade.
#
#   deploys headers-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page's
# response headers are read with curl (HEAD, else GET). Checked: Strict-Transport-Security (with a max-age of at least
# 180 days), Content-Security-Policy, X-Content-Type-Options: nosniff, frame protection (X-Frame-Options or a CSP
# frame-ancestors), Referrer-Policy and Permissions-Policy. Each present one counts; the grade is A (all six) to F
# (none or one). Also noted: a Server or X-Powered-By header that names a version. Worst first; exit 1 when a site has
# neither HSTS nor frame protection (--exit-zero: 0 all the same, what the Mac app reads). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: headers-check | the security headers of each production site (HSTS, CSP, nosniff, framing …) with a grade | deploys headers-check [<project>...] [--exit-zero] [--json]

# hdrc_eval <headers text>: {checks:{hsts, csp, nosniff, frames, referrer, permissions}, score, grade, leaks:[…]}. Pure.
hdrc_eval() {
  printf '%s\n' "$1" | tr -d '\r' | jq -Rsc '
    # The headers of the last response (after redirects), names in lower case.
    (split("\n") | reduce .[] as $l ([]; if ($l | test("^HTTP/")) then [] elif ($l | test("^[A-Za-z0-9-]+:")) then . + [$l] else . end)) as $lines
    | (reduce $lines[] as $l ({}; ($l | capture("^(?<k>[A-Za-z0-9-]+):[ \t]*(?<v>.*)$")) as $m | .[$m.k | ascii_downcase] = $m.v)) as $h
    | ($h["strict-transport-security"] // "") as $hsts
    | ((($hsts | ascii_downcase | capture("max-age=\"?(?<n>[0-9]+)")? | .n) // "0") | tonumber) as $age
    | ($h["content-security-policy"] // "") as $csp
    | {hsts: ($hsts != "" and $age >= 15552000),
       csp: ($csp != ""),
       nosniff: (($h["x-content-type-options"] // "" | ascii_downcase) == "nosniff"),
       frames: ((($h["x-frame-options"] // "") != "") or ($csp | ascii_downcase | test("frame-ancestors"))),
       referrer: (($h["referrer-policy"] // "") != ""),
       permissions: (($h["permissions-policy"] // "") != "")} as $c
    | ([$c[] | select(.)] | length) as $s
    | {checks: $c, score: $s, hstsMaxAge: (if $hsts == "" then null else $age end),
       grade: (if $s == 6 then "A" elif $s == 5 then "B" elif $s == 4 then "C" elif $s == 3 then "D" elif $s == 2 then "E" else "F" end),
       leaks: ([("server", "x-powered-by", "x-aspnet-version") as $k | $h[$k] // empty | select(test("[0-9]")) ])}'
}

# hdrc_fetch <url>: the response headers (all hops) of the home page; nothing when it does not answer.
hdrc_fetch() {
  local h
  h="$(curl -sSIL --max-time 15 -A 'deploys-headers-check' "$1" 2>/dev/null)" || h=""
  # Some sites refuse HEAD: then GET, headers only. Only the status of the last response counts,
  # not " 405" in some header value (a Content-Length of 4051).
  case "$(printf '%s' "$h" | awk '/^HTTP\//{c=$2} END{print c}')" in
    405|403|501|"") h="$(curl -sSL --max-time 15 -A 'deploys-headers-check' -D - -o /dev/null "$1" 2>/dev/null)" || h="" ;;
  esac
  printf '%s' "$h"
}

# hdrc_from <rows: [{platform, name, url, eval|null}]>: the report. Pure.
hdrc_from() {
  jq -c '
    [ .[] | if .eval == null then {platform, name, url, state: "down", grade: null, score: null, missing: [], leaks: []}
      else {platform, name, url, grade: .eval.grade, score: .eval.score, hstsMaxAge: .eval.hstsMaxAge, leaks: .eval.leaks,
            missing: [.eval.checks | to_entries[] | select(.value | not) | .key],
            state: (if (.eval.checks.hsts | not) and (.eval.checks.frames | not) then "weak" else "ok" end)} end ]
    | sort_by([({weak: 0, ok: 1, down: 2}[.state]), (.score // 99), .name])
    | {sites: ., weak: ([.[] | select(.state == "weak")] | length)}' <<<"$1"
}

hdrc_print() {
  if [ "$(jq '.sites | length' <<<"$1")" = 0 ]; then echo "No production address to check."; return 0; fi
  echo "Security headers of the production sites, worst first:"
  jq -r 'def hname: {hsts: "HSTS", csp: "Content-Security-Policy", nosniff: "nosniff", frames: "frame protection", referrer: "Referrer-Policy", permissions: "Permissions-Policy"}[.] // .;
    .sites[] | "  \(.grade // "–")  \(.platform):\(.name)  \(.url)" + (if .state == "down" then "  (no answer)"
      elif (.missing | length) == 0 then "  all six headers" else "  missing: \(.missing | map(hname) | join(", "))" end)
      + (if (.leaks | length) > 0 then "  (names a version: \(.leaks | join(", ")))" else "" end)' <<<"$1"
  [ "$(jq .weak <<<"$1")" = 0 ] || echo "Add the headers in the host's config (vercel.json headers, netlify.toml, _headers …); nothing was changed here."
}

x_headers_check_main() {
  local zero=0 names=() all list rows="[]" pl nm u h e out usage="Usage: deploys headers-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys headers-check needs curl"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; ""))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    h="$(hdrc_fetch "$u")"
    if [ -n "$h" ]; then e="$(hdrc_eval "$h")"; else e="null"; fi
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson e "$e" '. + [{platform: $p, name: $n, url: $u, eval: $e}]' <<<"$rows")"
  done <<<"$list"
  out="$(hdrc_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else hdrc_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .weak <<<"$out")" = 0 ] || return 1
}

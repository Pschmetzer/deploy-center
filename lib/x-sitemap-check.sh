# shellcheck shell=bash
# lib/x-sitemap-check.sh — `deploys sitemap-check`: is each production sitemap readable, and do its addresses answer?
#
#   deploys sitemap-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the sitemap is
# found through the Sitemap: line of robots.txt, else at /sitemap.xml (a sitemap index: its first sitemap). Its <loc>
# addresses are counted and the first ten asked (no redirects followed). Problems: a sitemap that is named in robots.txt
# but does not load or is not XML, an address on another host, an address that answers neither 200 nor a redirect
# (404, 500...). Notes: no sitemap at all, addresses that redirect (a sitemap should list the final ones), no lastmod,
# the newest lastmod more than 180 days old. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same).
# Reads only. Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: sitemap-check | each production sitemap: found, readable, its addresses on the site and answering 200 | deploys sitemap-check [<project>...] [--exit-zero] [--json]

# sm_parse: a sitemap on stdin to {index, locs: [..], lastmods: [..]}. Pure but for grep.
sm_parse() {
  head -c 5000000 | tr '\n\r\t' '   ' | sed -e 's/<!\[CDATA\[//g' -e 's/]]>//g' | { grep -oiE '<sitemapindex|<loc>[^<]*</loc>|<lastmod>[^<]*</lastmod>' || true; } | jq -Rnc '
    [inputs] as $t
    | {index: any($t[]; test("^<sitemapindex"; "i")),
       locs: [$t[] | select(test("^<loc>"; "i")) | sub("^<loc>\\s*"; ""; "i") | sub("\\s*</loc>$"; ""; "i") | gsub("&amp;"; "&")],
       lastmods: [$t[] | select(test("^<lastmod>"; "i")) | sub("^<lastmod>\\s*"; ""; "i") | sub("\\s*</lastmod>$"; ""; "i")]}'
}

# sm_unzip <file>: a gzipped sitemap (.xml.gz sent without Content-Encoding) unpacked in place.
sm_unzip() {
  [ "$(head -c 2 "$1" | od -An -tx1 | tr -d ' \n')" = 1f8b ] || return 0
  local x; x="$(mktemp)"; trap_fn exit_rm "$x"
  gzip -dc < "$1" 2>/dev/null | head -c 5000000 > "$x"
  cat "$x" > "$1"; rm -f "$x"
}

# sm_own <origin> <max>: the first <max> addresses of a parsed sitemap (stdin, sm_parse) that are on the host of <origin>.
sm_own() {
  jq -r --arg o "$1" --argjson n "$2" '
    def host: ascii_downcase | capture("^https?://(www\\.)?(?<h>[^/:?#]+)")? | .h;
    ($o | host) as $h | [.locs[] | select(host == $h)] | .[0:$n][]'
}

# sm_load <origin> <temp file>: finds and reads the sitemap of a site (the Sitemap: line of its robots.txt, else
# /sitemap.xml; a sitemap index: its first sitemap). Sets the caller's reached, named, sm, status, xml (true: it is
# readable XML) and parsed (sm_parse). Shared with deploys health-paths.
sm_load() {
  local code first b="$2"
  : > "$b"
  code="$(curl -sSL --max-time 15 -A 'deploys-sitemap-check' -o "$b" -w '%{http_code}' "$1/robots.txt" 2>/dev/null)" || code=000
  reached=true; [ "$code" = 000 ] && reached=false
  named=false; sm=""
  if [ "$code" = 200 ]; then
    sm="$(head -c 200000 "$b" | tr -d '\r' | awk '!f && tolower($0) ~ /^[ \t]*sitemap:/ { sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; f = 1 }')"
    [ -n "$sm" ] && named=true
  fi
  # A path is on this site; anything but http(s) (file:, an option) is not fetched.
  case "$sm" in /*) sm="$1$sm" ;; http://*|https://*) ;; *) sm="" ;; esac
  [ -n "$sm" ] || sm="$1/sitemap.xml"
  status=0; xml=false; parsed='{"index":false,"locs":[],"lastmods":[]}'
  [ "$reached" = true ] || return 0
  : > "$b"
  status="$(curl -sSL --compressed --max-time 20 -A 'deploys-sitemap-check' -o "$b" -w '%{http_code}' "$sm" 2>/dev/null)" || status=000
  sm_unzip "$b"
  parsed="$(sm_parse < "$b")"; [ -n "$parsed" ] || parsed='{"index":false,"locs":[],"lastmods":[]}'
  # A sitemap index: its first sitemap stands for the rest.
  if [ "$status" = 200 ] && jq -e '.index and (.locs | length) > 0' <<<"$parsed" >/dev/null; then
    first="$(jq -r '.locs[0]' <<<"$parsed")"
    if [[ "$first" =~ ^https?:// ]]; then
      : > "$b"
      status="$(curl -sSL --compressed --max-time 20 -A 'deploys-sitemap-check' -o "$b" -w '%{http_code}' "$first" 2>/dev/null)" || status=000
      sm_unzip "$b"
      parsed="$(sm_parse < "$b")"; [ -n "$parsed" ] || parsed='{"index":false,"locs":[],"lastmods":[]}'
    fi
  fi
  case "$status" in ''|*[!0-9]*) status=0 ;; esac
  if [ "$status" = 200 ] && head -c 3000 "$b" | grep -qiE '<\?xml|<urlset|<sitemapindex'; then xml=true; fi
  return 0
}

# sm_from <rows: [{platform, name, url, reached, named, sitemap, status, xml, count, lastmod, probes: [{url, status}]}]> <now>: the report. Pure.
sm_from() {
  jq -c --argjson now "$2" '
    def host: ascii_downcase | capture("^https?://(www\\.)?(?<h>[^/:?#]+)")? | .h;
    def t: (. // "" | .[0:10] | try (. + "T00:00:00Z" | fromdateiso8601) catch null);
    [ .[] | . as $r | {project: "\(.platform):\(.name)", url, reached, named, sitemap, status, xml, count, lastmod, probes: (.probes // []), foreign: (.foreign // [])}
      | (if .lastmod then (((($now - (.lastmod | t // $now)) / 86400) | floor)) else null end) as $age
      | . + {lastmodDays: $age}
      | . + {state: (if .reached | not then "unreached" elif .xml then "ok" elif .named then "broken" else "none" end)}
      | . + {problems: [if .state == "broken" then "the sitemap named in robots.txt does not load as XML (\(if .status == 0 then "no answer" else .status end)): \(.sitemap)" else empty end,
                        if (.foreign | length) > 0 then "addresses on another host, e.g. \(.foreign[0])" else empty end,
                        ([.probes[] | select(.status != 200 and (.status < 300 or .status >= 400))] | if length > 0 then "\(if ($r.probes | length) == 1 then "the first address answers" else "\(length) of the first \($r.probes | length) addresses answer" end) \(map(if .status == 0 then "nothing" else .status | tostring end) | unique | join(", ")): \(.[0].url)" else empty end)],
             notes: [if .state == "none" then "no sitemap (not in robots.txt, none at /sitemap.xml)" else empty end,
                     ([.probes[] | select(.status >= 300 and .status < 400)] | if length > 0 then "\(length) \(if length == 1 then "address redirects" else "addresses redirect" end); list the final ones" else empty end),
                     if .state == "ok" and .count > 0 and .lastmod == null then "no lastmod" else empty end,
                     if $age != null and $age > 180 then "newest lastmod is \($age) days old" else empty end]} ]
    | sort_by([-(.problems | length), (if .state == "unreached" then 1 else 0 end), .project])
    | {sites: ., problems: ([.[].problems | length] | add // 0), without: ([.[] | select(.state == "none")] | length)}' <<<"$1"
}

sm_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Sitemaps of the production sites, most problems first:",
    (.sites[] | if .state == "unreached" then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  " + (if .state == "ok" then "\(.count) address\(if .count == 1 then "" else "es" end) in \(.sitemap)" elif .state == "broken" then "broken: \(.sitemap)" else "none" end),
      (.problems[] | "    PROBLEM  \(.)"), (.notes[] | "    note     \(.)") end),
    (if .problems > 0 then "Regenerate the sitemap from the deployed pages (most frameworks have a plugin) and name it in robots.txt. Nothing was changed here." else empty end) end' <<<"$1"
}

x_sitemap_check_main() {
  local zero=0 names=() all list rows="[]" pl nm u origin b reached named sm status xml parsed count lastmod foreign probes pu ps out now usage="Usage: deploys sitemap-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys sitemap-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  b="$(mktemp)"; trap_fn exit_rm "$b"
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    origin="$(printf '%s' "$u" | grep -oE '^https?://[^/]+')"
    sm_load "$origin" "$b"
    count=0; lastmod=null; foreign="[]"; probes="[]"
    if [ "$xml" = true ]; then
      count="$(jq '.locs | length' <<<"$parsed")"
      lastmod="$(jq -c '.lastmods | max // null' <<<"$parsed")"
      foreign="$(jq -c --arg o "$origin" '
          def host: ascii_downcase | capture("^https?://(www\\.)?(?<h>[^/:?#]+)")? | .h;
          ($o | host) as $h | [.locs[] | select(host != $h)] | .[0:3]' <<<"$parsed")"
      while IFS= read -r pu; do
        [ -n "$pu" ] || continue
        ps="$(curl -sS --max-time 10 -A 'deploys-sitemap-check' -o /dev/null -w '%{http_code}' "$pu" 2>/dev/null)" || ps=000
        case "$ps" in ''|*[!0-9]*) ps=0 ;; esac
        probes="$(jq -c --arg u "$pu" --argjson s "$((10#$ps))" '. + [{url: $u, status: $s}]' <<<"$probes")"
      done < <(sm_own "$origin" 10 <<<"$parsed")
    fi
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --argjson nd "$named" --arg sm "$sm" --argjson s "$((10#$status))" --argjson x "$xml" \
        --argjson c "$count" --argjson l "$lastmod" --argjson f "$foreign" --argjson pr "$probes" \
      '. + [{platform: $p, name: $n, url: $u, reached: $r, named: $nd, sitemap: $sm, status: $s, xml: $x, count: $c, lastmod: $l, foreign: $f, probes: $pr}]' <<<"$rows")"
  done <<<"$list"
  rm -f "$b"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  out="$(sm_from "$rows" "$now")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else sm_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

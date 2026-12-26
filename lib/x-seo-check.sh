# shellcheck shell=bash
# lib/x-seo-check.sh — `deploys seo-check`: is a production site hidden from search engines by accident?
#
#   deploys seo-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page and
# /robots.txt are fetched with curl. Flagged: an X-Robots-Tag header or a <meta name="robots"> with noindex, and a
# robots.txt that disallows everything for every crawler ("User-agent: *" with "Disallow: /") — the staging setting
# that reached production. Also noted: no sitemap named in robots.txt. Preview addresses are not checked; they should be
# hidden. Problems first; exit 1 on a hidden site (--exit-zero: 0 all the same, what the Mac app reads). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: seo-check | production sites hidden from search engines by accident: noindex, or robots.txt disallowing all | deploys seo-check [<project>...] [--exit-zero] [--json]

# seo_robots <robots.txt>: {disallowAll, sitemap} — "Disallow: /" in a group for every crawler, a Sitemap line. Pure.
seo_robots() {
  printf '%s\n' "$1" | tr -d '\r' | awk '
    BEGIN { star = 0; ingroup = 0; all = 0; sm = 0; agents = 0 }
    { line = $0; sub(/#.*/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line); low = tolower(line) }
    low ~ /^sitemap:/ { sm = 1; next }
    low ~ /^user-agent:/ {
      if (!ingroup) { star = 0; ingroup = 1 }
      a = line; sub(/^[^:]*:[ \t]*/, "", a); if (a == "*") star = 1; next }
    low ~ /^(dis)?allow:/ {
      ingroup = 0; v = line; sub(/^[^:]*:[ \t]*/, "", v)
      if (star && low ~ /^disallow:/ && v == "/") all = 1
      if (star && low ~ /^allow:/ && v == "/") all = 0
      next }
    END { printf "{\"disallowAll\":%s,\"sitemap\":%s}\n", (all ? "true" : "false"), (sm ? "true" : "false") }'
}

# seo_fetch <url>: {status, robotsHeader, robotsMeta, robots:{status, disallowAll, sitemap}} for one site.
seo_fetch() {
  local u="$1" hdr body code meta rh rb rcode robots='{"disallowAll":false,"sitemap":false}' t
  t="$(mktemp -d)"
  code="$(curl -sSL --max-time 15 -A 'deploys-seo-check' -D "$t/h" -o "$t/b" -w '%{http_code}' "$u" 2>/dev/null)" || code="000"
  : >> "$t/h"; : >> "$t/b"
  hdr="$(tr -d '\r' < "$t/h")"; body="$(head -c 200000 "$t/b")"
  # The final response only (a noindex on a redirect hop does not hide the page), the name in any case.
  rh="$(printf '%s\n' "$hdr" | awk 'tolower($0) ~ /^http\// { v = "" } tolower($0) ~ /^x-robots-tag:/ { sub(/^[^:]*:[ \t]*/, ""); v = v (v == "" ? "" : " ") $0 } END { print v }')"
  meta="$(printf '%s' "$body" | tr '\n' ' ' | { grep -oiE '<meta[^>]+name=["'"'"']?(robots|googlebot)["'"'"']?[^>]*>' | grep -oiE 'content=["'"'"'][^"'"'"']*' || true; } | sed -E 's/^[Cc][Oo][Nn][Tt][Ee][Nn][Tt]=["'"'"']//' | tr '\n' ' ' | sed 's/ *$//')"
  rcode="$(curl -sSL --max-time 15 -A 'deploys-seo-check' -o "$t/r" -w '%{http_code}' "${u%/}/robots.txt" 2>/dev/null)" || rcode="000"
  if [ "$rcode" = 200 ]; then rb="$(head -c 100000 "$t/r")"; robots="$(seo_robots "$rb")"; fi
  rm -rf "$t"
  jq -nc --arg c "$code" --arg rh "$rh" --arg m "$meta" --arg rc "$rcode" --argjson r "$robots" \
    '{status: ($c | tonumber), robotsHeader: (if $rh == "" then null else $rh end), robotsMeta: (if $m == "" then null else $m end), robots: ({status: ($rc | tonumber)} + $r)}'
}

# seo_from <rows: [{platform, name, url, site}]>: the report. Pure.
seo_from() {
  jq -c '
    [ .[] | . as $r | .site as $s
      | ([ (if (($s.robotsHeader // "") | ascii_downcase | test("(^|,)\\s*((?!max-|unavailable_after)[a-z0-9_-]+:\\s*)?(noindex|none)\\s*(,|$)")) then "noindex header" else empty end),
           (if (($s.robotsMeta // "") | ascii_downcase | test("(^|,)\\s*((?!max-|unavailable_after)[a-z0-9_-]+:\\s*)?(noindex|none)\\s*(,|$)")) then "noindex meta tag" else empty end),
           (if $s.robots.disallowAll then "robots.txt disallows all" else empty end) ]) as $hidden
      | {platform, name, url, status: $s.status, hidden: $hidden,
         notes: ([ (if $s.status == 0 then "no answer" elif $s.status >= 400 then "HTTP \($s.status)" else empty end),
                   (if $s.status > 0 and $s.status < 400 and $s.robots.status != 200 then "no robots.txt" elif $s.robots.status == 200 and ($s.robots.sitemap | not) then "no sitemap in robots.txt" else empty end) ]),
         state: (if ($hidden | length) > 0 then "hidden" elif $s.status == 0 or $s.status >= 400 then "down" else "ok" end)} ]
    | sort_by([({hidden: 0, down: 1, ok: 2}[.state]), .name])
    | {sites: ., hidden: ([.[] | select(.state == "hidden")] | length)}' <<<"$1"
}

seo_print() {
  if [ "$(jq '.sites | length' <<<"$1")" = 0 ]; then echo "No production address to check."; return 0; fi
  echo "Search engines and the production sites, problems first:"
  jq -r '.sites[] | "  \(.platform):\(.name)  \(.url)  " + (if .state == "hidden" then "HIDDEN: \(.hidden | join(", "))" elif .state == "down" then "not checked (\(.notes[0]))" else "indexable" end)
      + (if .state != "down" and (.notes | length) > 0 then "  (\(.notes | join(", ")))" else "" end)' <<<"$1"
  [ "$(jq .hidden <<<"$1")" = 0 ] || echo "Remove the noindex or the \"Disallow: /\" from the production build (a staging setting?); nothing was changed here."
}

# seo_site <platform\x1fname\x1furl>: one row for seo_from.
seo_site() {
  local pl nm u s
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  s="$(seo_fetch "$u")"
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson s "$s" '{platform: $p, name: $n, url: $u, site: $s}'
}

x_seo_check_main() {
  local zero=0 names=() all list rows out usage="Usage: deploys seo-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys seo-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; ""))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 seo_site <<<"$list" | jq -sc .)"
  out="$(seo_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else seo_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .hidden <<<"$out")" = 0 ] || return 1
}

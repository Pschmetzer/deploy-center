# shellcheck shell=bash
# lib/x-cache-check.sh — `deploys cache-check`: how long browsers and CDNs keep the production pages and assets.
#
#   deploys cache-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page and
# up to six of its same-site scripts and style sheets are fetched with curl and their Cache-Control read. A problem is
# a cache that keeps the old version after a deploy: HTML kept longer than five minutes without revalidation, or an
# asset without a content hash in its name kept for a day or more. Notes: HTML without Cache-Control, and a hashed
# asset kept less than a day (it could be immutable). Most problems first; exit 1 on a problem (--exit-zero: 0 all the
# same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: cache-check | Cache-Control of the production pages and assets: does a deploy reach browsers at once? | deploys cache-check [<project>...] [--exit-zero] [--json]

# cc_assets <origin> <html>: up to six same-site script and style sheet addresses, absolute. Pure but for grep.
cc_assets() {
  local origin="$1" h
  printf '%s' "$2" | tr '\n' ' ' | { grep -oiE '<script[^>]*src=["'"'"'][^"'"'"']+|<link[^>]*rel=["'"'"']?stylesheet[^>]*>' \
    | grep -oiE '(src|href)=["'"'"'][^"'"'"']+' || true; } | sed -E 's/^[A-Za-z]+=["'"'"']//' | while IFS= read -r a; do
      case "$a" in
        # Protocol-relative: same site only.
        //*) h="${a#//}"; h="${h%%/*}"; if [ "$h" = "${origin#*://}" ] && [ "$a" != "//$h" ]; then printf '%s/%s\n' "$origin" "${a#//"$h"/}"; fi ;;
        /*) printf '%s%s\n' "$origin" "$a" ;;
        "$origin"/*) printf '%s\n' "$a" ;;
        *:*|'#'*) ;;
        # Relative to the home page (Angular writes src="main.4f2a9c1b.js").
        *) printf '%s/%s\n' "$origin" "${a#./}" ;;
      esac
    done | awk '!seen[$0]++' | head -n 6
}

# cc_header <dump>: the Cache-Control of the last response in a curl -D dump ("" for none). Pure but for awk.
cc_header() {
  printf '%s\n' "$1" | tr -d '\r' | awk 'tolower($0) ~ /^http\// { cc = "" } tolower($0) ~ /^cache-control:/ { sub(/^[^:]*:[ \t]*/, ""); cc = $0 } END { print cc }'
}

# cc_from <rows: [{platform, name, url, reached, html: <cache-control>, assets: [{url, cc}]}]>: the report. Pure.
cc_from() {
  jq -c '
    def age: ascii_downcase as $c
      | if ($c | test("no-store|no-cache")) then 0
        else ([($c | capture("s-maxage=(?<n>[0-9]+)")? | .n), ($c | capture("(^|[^-])max-age=(?<n>[0-9]+)")? | .n)] | map(tonumber) | max) end;
    def revalidates: ascii_downcase | test("no-store|no-cache|must-revalidate|max-age=0([^0-9]|$)");
    def hashed: test("[.-](?=[A-Za-z0-9_-]*[0-9])[A-Za-z0-9_-]{8,}\\.(js|mjs|css)(\\?|$)");
    [ .[] | {project: "\(.platform):\(.name)", url, reached,
        html: (.html as $h | {cacheControl: $h, maxAge: (if $h == "" then null else ($h | age) end)}
          | . + {problems: [if .maxAge != null and .maxAge > 300 and ($h | revalidates | not) then "HTML kept \(.maxAge)s: visitors see the old version after a deploy" else empty end],
                 notes: [if $h == "" then "no Cache-Control on the HTML (the CDN and browsers guess)" else empty end]}),
        assets: [.assets[] | {url, cacheControl: .cc, maxAge: (if .cc == "" then null else (.cc | age) end), hashed: (.url | hashed)}
          | . + {problems: [if (.hashed | not) and (.maxAge // 0) >= 86400 and (.cacheControl | revalidates | not) then "no hash in the name but kept \(.maxAge)s: a deploy may not reach browsers" else empty end],
                 notes: [if .hashed and (.maxAge // 0) < 86400 then "hashed but kept only \(.maxAge // 0)s (could be immutable, a year)" else empty end]}]}
      | . + {problems: ((.html.problems | length) + ([.assets[].problems | length] | add // 0))} ]
    | sort_by([-.problems, .project])
    | {sites: ., problems: ([.[].problems] | add // 0)}' <<<"$1"
}

cc_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Caching of the production sites, most problems first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  HTML: \(if .html.cacheControl == "" then "no Cache-Control" else .html.cacheControl end)",
      (.html.problems[] | "    PROBLEM  \(.)"), (.html.notes[] | "    note     \(.)"),
      (.assets[] | select((.problems + .notes | length) > 0) | "    \(.url | sub("^https?://[^/]+"; ""))  \(if .cacheControl == "" then "no Cache-Control" else .cacheControl end)",
        (.problems[] | "      PROBLEM  \(.)"), (.notes[] | "      note     \(.)")) end),
    (if .problems > 0 then "Let HTML revalidate (Cache-Control: no-cache, or a short max-age) and give long cache times only to files with a hash in the name. Nothing was changed here." else empty end) end' <<<"$1"
}

x_cache_check_main() {
  local zero=0 names=() all list rows="[]" pl nm u origin t b code reached html assets a out usage="Usage: deploys cache-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys cache-check needs curl"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  t="$(mktemp)"; b="$(mktemp)"
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    origin="$(printf '%s' "$u" | grep -oE '^https?://[^/]+')"
    : > "$t"; : > "$b"
    code="$(curl -sSL --max-time 20 -A 'deploys-cache-check' -D "$t" -o "$b" -w '%{http_code}' "$u/" 2>/dev/null)" || code=000
    reached=false; case "$code" in 2*|3*) reached=true ;; esac
    html="$(cc_header "$(cat "$t")")"
    assets="[]"
    if [ "$reached" = true ]; then
      while IFS= read -r a; do
        [ -n "$a" ] || continue
        : > "$t"
        curl -sSL --max-time 15 -A 'deploys-cache-check' -D "$t" -o /dev/null "$a" >/dev/null 2>&1 || continue
        assets="$(jq -c --arg u "$a" --arg c "$(cc_header "$(cat "$t")")" '. + [{url: $u, cc: $c}]' <<<"$assets")"
      done <<<"$(cc_assets "$origin" "$(head -c 800000 "$b")")"
    fi
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --arg h "$html" --argjson a "$assets" '. + [{platform: $p, name: $n, url: $u, reached: $r, html: $h, assets: $a}]' <<<"$rows")"
  done <<<"$list"
  rm -f "$t" "$b"
  out="$(cc_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else cc_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

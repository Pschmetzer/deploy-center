# shellcheck shell=bash
# lib/x-link-check.sh — `deploys link-check`: broken links on the production sites.
#
#   deploys link-check [<project>...] [--max 60] [--external] [--markdown] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the links of the
# home page (<a href>) and the addresses in /sitemap.xml are gathered: same site only, or other sites too with
# --external. Up to --max (60) per site are asked with curl (HEAD, GET where HEAD is refused), six sites and six links of
# each at a time.
# Broken: 404, any 4xx or 5xx, or no answer; 401, 403 and 429 count as "not checked" (a login wall or a rate limit).
# mailto:, tel:, # anchors and javascript: are left out. Most broken first; exit 1 on a broken link (--exit-zero: 0 all
# the same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: link-check | broken links on the production sites: the home page's links and the sitemap, same site or all | deploys link-check [<project>...] [--max 60] [--external] [--markdown] [--exit-zero] [--json]

# lc_links <html> <page address> <external 0|1>: absolute http(s) links of the page, one per line, without fragments.
lc_links() {
  local base="$2" ext="$3" origin
  origin="$(printf '%s' "$base" | sed -E 's#^(https?://[^/]+).*#\1#')"
  printf '%s' "$1" | tr '\n' ' ' | { grep -oiE '<a[[:space:]][^>]*href=["'"'"']?[^"'"'"' >]+' || true; } | sed -E 's/.*[Hh][Rr][Ee][Ff]=["'"'"']?//' | while IFS= read -r h; do
    h="${h%%#*}"
    h="$(printf '%s' "$h" | sed 's/&amp;/\&/g')"
    case "$h" in
      ''|mailto:*|tel:*|javascript:*|data:*|sms:*) continue ;;
      *) h="$(probe_abs "$base" "$h")" ;;
    esac
    case "$h" in "$origin"|"$origin"/*) printf '%s\n' "$h" ;; *) [ "$ext" = 1 ] && printf '%s\n' "$h" ;; esac
  done
}

# lc_sitemap <xml> <origin>: the <loc> addresses on the same site, one per line.
lc_sitemap() {
  printf '%s' "$1" | tr '\n' ' ' | { grep -oE '<loc>[^<]+</loc>' || true; } | sed -E 's#</?loc>##g; s/^[[:space:]]+|[[:space:]]+$//g' | while IFS= read -r u; do
    case "$u" in "$2"|"$2"/*) printf '%s\n' "$u" ;; esac
  done
}

# lc_status <url>: the final HTTP status (000 when nothing answers).
lc_status() {
  local c
  c="$(curl -sS -o /dev/null -I -L --max-time 15 --max-redirs 8 -A 'deploys-link-check' -w '%{http_code}' "$1" 2>/dev/null)" || c=000
  case "$c" in 405|501|000) c="$(curl -sS -o /dev/null -L --max-time 15 --max-redirs 8 -A 'deploys-link-check' -w '%{http_code}' "$1" 2>/dev/null)" || c=000 ;; esac
  case "$c" in [0-9][0-9][0-9]) echo "$c" ;; *) echo 000 ;; esac
}

# lc_from <rows: [{platform, name, url, checked:[{url, status, from}], found, reached}]>: the report. Pure.
lc_from() {
  jq -c '
    def broken: .status == "000" or ((.status | tonumber) >= 400 and (.status | IN("401", "403", "429") | not));
    [ .[] | {project: "\(.platform):\(.name)", url, reached, found, checked: (.checked | length),
             broken: [.checked[] | select(broken)], skipped: [.checked[] | select(.status | IN("401", "403", "429"))]} ]
    | sort_by([-(.broken | length), .project])
    | {sites: ., broken: ([.[].broken | length] | add // 0)}' <<<"$1"
}

lc_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Links on the production sites, most broken first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  \(.checked) of \(.found) links checked, \(.broken | length) broken\(if (.skipped | length) > 0 then ", \(.skipped | length) behind a login or a limit" else "" end)",
      (.broken[] | "    \(if .status == "000" then "no answer" else .status end)  \(.url)  (\(.from))") end),
    (if .broken > 0 then "Fix or remove the links, or add redirects; nothing was changed here." else empty end) end' <<<"$1"
}

lc_markdown() {
  jq -r '"## Broken links", "",
    if .broken == 0 then "No broken link on the production sites." else
    "| Site | Link | Status | Found on |", "| --- | --- | --- | --- |",
    (.sites[] | .project as $p | .broken[] | "| \($p) | \(.url) | \(if .status == "000" then "no answer" else .status end) | \(.from) |") end' <<<"$1"
}

# lc_row <link\tfrom>: one checked link.
lc_row() {
  local l from
  IFS=$'\t' read -r l from <<<"$1"
  jq -nc --arg u "$l" --arg s "$(lc_status "$l")" --arg f "$from" '{url: $u, status: $s, from: $f}'
}

# lc_site <platform\x1fname\x1furl>: one row for lc_from; uses max and ext of the caller. Six links of it at a time.
lc_site() {
  local r eff pl nm u t origin code checked found reached links
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  t="$(mktemp -d)"
  r="$(curl -sSL --max-time 20 -A 'deploys-link-check' -o "$t/page" -w '%{http_code} %{url_effective}' "$u/" 2>/dev/null)" || r=000
  read -r code eff <<<"$r"
  eff="${eff:-$u/}"; origin="$(printf '%s' "$eff" | sed -E 's#^(https?://[^/]+).*#\1#')"   # where the home page really is
  curl -sSL --max-time 20 -A 'deploys-link-check' -o "$t/map" "$origin/sitemap.xml" 2>/dev/null || : > "$t/map"
  : >> "$t/page"; : >> "$t/map"
  reached=false; case "$code" in 2*|3*) reached=true ;; esac
  links="$( { lc_links "$(head -c 500000 "$t/page")" "$eff" "$ext" | awk '{ print $0 "\thome page" }'; lc_sitemap "$(head -c 2000000 "$t/map")" "$origin" | awk '{ print $0 "\tsitemap" }'; } | awk -F'\t' '!seen[$1]++')"
  rm -rf "$t"
  found="$(printf '%s' "$links" | grep -c . || true)"
  checked="[]"
  if [ "$reached" = true ]; then checked="$(printf '%s\n' "$links" | head -n "$max" | probe_par 6 lc_row | jq -sc .)"; fi
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson c "$checked" --argjson f "${found:-0}" --argjson r "$reached" \
    '{platform: $p, name: $n, url: $u, checked: $c, found: $f, reached: $r}'
}

x_link_check_main() {
  local max=60 ext=0 md=0 zero=0 names=() all list rows out usage="Usage: deploys link-check [<project>...] [--max 60] [--external] [--markdown] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --max) max="${2:-}"; [[ "$max" =~ ^[0-9]+$ ]] && [ "$max" -ge 1 ] && [ "$max" -le 1000 ] || die_usage "--max takes 1 to 1000"; shift ;;
      --external) ext=1 ;;
      --markdown) md=1 ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys link-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; ""))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 lc_site <<<"$list" | jq -sc .)"
  out="$(lc_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; elif [ "$md" = 1 ]; then lc_markdown "$out"; else lc_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .broken <<<"$out")" = 0 ] || return 1
}

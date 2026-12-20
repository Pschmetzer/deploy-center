# shellcheck shell=bash
# lib/x-meta-check.sh — `deploys meta-check`: the head tags of the production home pages.
#
#   deploys meta-check [<project>...] [--path /x]... [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page is
# fetched with curl and its <head> read: <title>, the viewport, <html lang>, the description, the canonical link and
# the Open Graph tags that link previews in chats and social sites use. A problem: no title, no viewport (phones show
# the desktop layout), a canonical link to another host (often the platform's own address or staging, which search
# engines then index instead), or an og:image that does not load. Notes: no description, no lang, no og:title or
# og:image. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# --path (repeatable) checks those pages instead of the home page. A page that does not answer ends with 1 too.
# x-command: meta-check | title, viewport, canonical link and link-preview tags of the production home pages | deploys meta-check [<project>...] [--path /x]... [--exit-zero] [--json]

# meta_parse: an HTML page on stdin to {title, lang, description, viewport, canonical, ogTitle, ogImage}. Pure but for
# grep.
meta_parse() {
  head -c 800000 | tr '\n\r' '  ' | { grep -oiE '<html[^>]*>|<title[^>]*>[^<]*|<meta[^>]*>|<link[^>]*>' || true; } | jq -Rnc '
    def attrs: [scan("([A-Za-z:_-]+)\\s*=\\s*(\"[^\"]*\"|'"'"'[^'"'"']*'"'"'|[^\\s>\"'"'"']+)")
      | {key: (.[0] | ascii_downcase), value: (.[1] | sub("^[\"'"'"']"; "") | sub("[\"'"'"']$"; ""))}] | from_entries;
    def meta($k): map(select(test("^<meta"; "i")) | attrs | select(((.name // .property // "") | ascii_downcase) == $k) | .content // "")
      | first // null;
    [inputs] as $t
    | {title: ($t | map(select(test("^<title"; "i")) | sub("^<title[^>]*>"; ""; "i") | gsub("^\\s+|\\s+$"; "")) | first // null),
       lang: ($t | map(select(test("^<html"; "i")) | attrs | .lang // empty) | first // null),
       description: ($t | meta("description")),
       viewport: ($t | meta("viewport")),
       canonical: ($t | map(select(test("^<link"; "i")) | attrs | select((.rel // "" | ascii_downcase) == "canonical") | .href // empty) | first // null),
       ogTitle: ($t | meta("og:title")),
       ogImage: ($t | meta("og:image"))}
    | with_entries(if (.value | type) == "string" and (.value | length) == 0 then .value = null else . end)'
}

# meta_from <rows: [{platform, name, url, reached, meta, imageStatus}]>: the report with problems and notes. Pure.
meta_from() {
  jq -c '
    def host: ascii_downcase | capture("^https?://(www\\.)?(?<h>[^/:?#]+)")? | .h;
    [ .[] | . as $r | {project: "\(.platform):\(.name)", url, reached, status: (.status // 0), meta: (.meta // {}), imageStatus}
      | . + {problems: (if .reached | not then [] else [
            if .meta.title == null then "no <title>" else empty end,
            if .meta.viewport == null then "no viewport meta tag: phones show the desktop layout" else empty end,
            (.meta.canonical // "") as $c | if ($c | test("^https?://")) and (($c | host) != ($r.url | host)) then "canonical link to another host: \($c)" else empty end,
            if .meta.ogImage != null and ((.imageStatus // "") | test("^[23]") | not) then "og:image does not load (\(.imageStatus // "no answer")): \(.meta.ogImage)" else empty end] end),
          notes: (if .reached | not then [] else [
            if .meta.description == null then "no description" else empty end,
            if .meta.lang == null then "no lang on <html>" else empty end,
            if .meta.ogTitle == null then "no og:title" else empty end,
            if .meta.ogImage == null then "no og:image: link previews show no picture" else empty end] end)} ]
    | sort_by([-(.problems | length), -(.notes | length), .project])
    | {sites: ., problems: ([.[].problems | length] | add // 0), notes: ([.[].notes | length] | add // 0), unreached: ([.[] | select(.reached | not)] | length)}' <<<"$1"
}

meta_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Head tags of the production home pages, most problems first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  \(if .status > 0 then "answers \(.status)" else "no answer" end): not checked" else
      "  \(.project)  \(.meta.title // "(no title)" | .[0:70])",
      (.problems[] | "    PROBLEM  \(.)"), (.notes[] | "    note     \(.)") end),
    (if .problems > 0 then "Fix them in the page template (the <head> of the layout). Nothing was changed here." else empty end) end' <<<"$1"
}

# meta_site <platform\x1fname\x1furl>: one row for meta_from. A relative og:image is resolved against the address
# after redirects.
meta_site() (
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  t="$(mktemp)"; trap_fn exit_rm "$t"
  r="$(curl -sSL --compressed --max-time 20 -A 'deploys-meta-check' -o "$t" -w '%{http_code} %{url_effective}' "$u" 2>/dev/null)" || r=000
  read -r code eff <<<"$r"
  eff="${eff:-$u}"; eff="${eff%%[?#]*}"
  origin="$(printf '%s' "$eff" | grep -oE '^https?://[^/]+')"
  reached=false; case "$code" in 2*|3*) reached=true ;; esac
  meta="null"; st=""
  if [ "$reached" = true ]; then
    meta="$(meta_parse < "$t")"; [ -n "$meta" ] || meta="null"
    img="$(jq -r '.ogImage // empty' <<<"$meta" 2>/dev/null)"; img="$(printf '%s' "$img" | sed 's/&amp;/\&/g')"
    case "$img" in
      //*) img="https:$img" ;;
      /*) img="$origin$img" ;;
      http://*|https://*) ;;
      ?*) img="${eff%/*}/$img" ;;
    esac
    if [ -n "$img" ]; then
      st="$(curl -sSL --max-time 15 -A 'deploys-meta-check' -r 0-0 -o /dev/null -w '%{http_code}' "$img" 2>/dev/null)" || st=""
      [ "$st" != 000 ] || st=""
    fi
  fi
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "${u%/}" --argjson r "$reached" --argjson c "$((10#${code:-0}))" --argjson m "$meta" --arg s "$st" '{platform: $p, name: $n, url: $u, reached: $r, status: $c, meta: $m, imageStatus: (if $s == "" then null else $s end)}'
)

x_meta_check_main() {
  local zero=0 names=() paths=() all list rows out usage="Usage: deploys meta-check [<project>...] [--path /x]... [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      --path) probe_path "${2:-}" || die_usage "--path takes a path that starts with / (letters, digits and . _ ~ / - only)"; paths+=("$2"); shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys meta-check needs curl"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(probe_sites "$all" 1 ${names[@]+"${names[@]}"})"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_pages "$list" ${paths[@]+"${paths[@]}"} | probe_par 6 meta_site | jq -sc .)"
  out="$(meta_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else meta_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq '.problems + .unreached' <<<"$out")" = 0 ] || return 1
}

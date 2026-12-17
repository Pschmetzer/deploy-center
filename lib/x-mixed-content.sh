# shellcheck shell=bash
# lib/x-mixed-content.sh — `deploys mixed-content`: http:// resources on the https production sites.
#
#   deploys mixed-content [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page is
# fetched with curl and searched for resources loaded over plain http://: scripts, style sheets, images, frames, media
# and fonts (src=, srcset=, <link href>, url() in inline styles). Browsers block scripts, styles and frames loaded that
# way ("blocked") and warn about images and media ("warned"). Plain links (<a href>) are not resources and are left
# out. Most first; exit 1 on a blocked one (--exit-zero: 0 all the same, what the Mac app reads). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: mixed-content | http:// scripts, styles, images and frames on the https production sites | deploys mixed-content [<project>...] [--exit-zero] [--json]

# mc_find <html>: "kind<TAB>url" for every http:// resource the page loads (kind: script, style, frame, image, media,
# font, other). Pure but for awk.
mc_find() {
  printf '%s' "$1" | tr '\n' ' ' | { grep -oiE '<(script|link|img|iframe|frame|source|video|audio|embed|object|track|input)[^>]*>|url\([[:space:]]*["'"'"']?http://[^)"'"'"' ]+' || true; } | while IFS= read -r tag; do
    local low kind u
    low="$(printf '%s' "$tag" | tr '[:upper:]' '[:lower:]')"
    case "$low" in
      url\(*) kind=style ;;
      \<script*) kind=script ;;
      \<link*stylesheet*) kind=style ;;
      \<link*icon*|\<link*preload*|\<link*manifest*) kind=other ;;
      \<link*) continue ;;
      \<iframe*|\<frame*|\<embed*|\<object*) kind=frame ;;
      \<img*|\<input*) kind=image ;;
      \<source*|\<video*|\<audio*|\<track*) kind=media ;;
      *) kind=other ;;
    esac
    # Only what loads: src, srcset, href, data, poster (not alt or placeholder text). XML namespaces (inside inline
    # SVG data) are names, not downloads.
    case "$low" in url\(*) ;; *) tag="$(printf '%s' "$tag" | { grep -oiE '(^|[[:space:]])(src|srcset|href|data|poster)[[:space:]]*=[[:space:]]*("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]>]+)' || true; })" ;; esac
    printf '%s' "$tag" | { grep -oE 'http://[^"'"'"' >),]+' | grep -v '^http://www\.w3\.org/' || true; } | while IFS= read -r u; do printf '%s\t%s\n' "$kind" "$u"; done
  done | awk -F'\t' '!seen[$2]++'
}

# mc_from <rows: [{platform, name, url, reached, found:[{kind, url}]}]>: the report. Pure.
mc_from() {
  jq -c '
    def blocking: .kind == "script" or .kind == "style" or .kind == "frame";
    [ .[] | {project: "\(.platform):\(.name)", url, reached,
             blocked: [.found[] | select(blocking)], warned: [.found[] | select(blocking | not)]} ]
    | sort_by([-(.blocked | length), -(.warned | length), .project])
    | {sites: ., blocked: ([.[].blocked | length] | add // 0), warned: ([.[].warned | length] | add // 0)}' <<<"$1"
}

mc_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "http:// resources on the production sites, most first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer"
      elif (.blocked | length) + (.warned | length) == 0 then "  \(.project)  none"
      else "  \(.project)  \(.blocked | length) blocked, \(.warned | length) warned",
        (.blocked[] | "    BLOCKED  \(.kind)  \(.url)"), (.warned[0:10][] | "    warned   \(.kind)  \(.url)") end),
    (if .blocked + .warned > 0 then "Load them over https:// (or a relative path); browsers block http:// scripts, styles and frames on https pages. Nothing was changed here." else empty end) end' <<<"$1"
}

x_mixed_content_main() {
  local zero=0 names=() all list rows="[]" pl nm u t code reached found out usage="Usage: deploys mixed-content [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys mixed-content needs curl"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  t="$(mktemp)"
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    : > "$t"
    code="$(curl -sSL --max-time 20 -A 'deploys-mixed-content' -o "$t" -w '%{http_code}' "$u/" 2>/dev/null)" || code=000
    reached=false; case "$code" in 2*|3*) reached=true ;; esac
    found="$(mc_find "$(head -c 800000 "$t")" | jq -Rnc '[inputs | select(length > 0) | split("\t") | {kind: .[0], url: .[1]}]')"
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --argjson f "$found" '. + [{platform: $p, name: $n, url: $u, reached: $r, found: $f}]' <<<"$rows")"
  done <<<"$list"
  rm -f "$t"
  out="$(mc_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else mc_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .blocked <<<"$out")" = 0 ] || return 1
}

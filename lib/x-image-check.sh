# shellcheck shell=bash
# lib/x-image-check.sh — `deploys image-check`: the images on the production home pages: alt text, size, format.
#
#   deploys image-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page is
# fetched and its <img> tags read (the first 20 with a src; data: URIs are not fetched). Each image is fetched once
# for its status, bytes and type. Problems: an <img> without an alt attribute (screen readers read out the file name;
# alt="" is fine for a decorative one), an image that does not load, an image over 500 KB. Notes: no width and height
# (the page jumps while it loads), a JPEG or PNG over 100 KB (WebP or AVIF is usually far smaller). Most problems first;
# exit 1 on a problem (--exit-zero: 0 all the same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: image-check | images on the production home pages: alt text, broken, oversized, no width/height, old formats | deploys image-check [<project>...] [--exit-zero] [--json]

# img_parse <page address>: an HTML page on stdin to [{src, url, alt: "missing"|"empty"|"text", sized}], the first 20 <img>
# with a src. Pure but for grep.
img_parse() {
  local page="${1%%[?#]*}" o
  o="$(printf '%s' "$page" | sed -E 's#^(https?://[^/]+).*#\1#')"
  [ "$page" != "$o" ] || page="$o/"
  head -c 800000 | tr '\n\r\t' '   ' | { grep -oiE '<img[[:space:]][^>]*>' || true; } | jq -Rnc --arg o "$o" --arg p "$page" --arg d "${page%/*}/" '
    def attrs: [scan("([A-Za-z:_-]+)\\s*=\\s*(\"[^\"]*\"|'"'"'[^'"'"']*'"'"'|[^\\s>\"'"'"']+)")
      | {key: (.[0] | ascii_downcase), value: (.[1] | sub("^[\"'"'"']"; "") | sub("[\"'"'"']$"; ""))}] | from_entries;
    def resolve: if test("^https?://") then . elif startswith("data:") then null elif startswith("//") then "https:" + .
                 elif startswith("/") then $o + . elif startswith("?") then $p + . else $d + . end;
    [inputs | . as $tag | attrs as $a
      | select(($a.src // "") != "")
      | {src: ($a.src | .[0:300]), url: ($a.src | gsub("&amp;"; "&") | resolve),
         alt: (if $a.alt != null then (if ($a.alt | gsub("\\s"; "")) == "" then "empty" else "text" end)
               elif ($tag | test("\\salt(\\s|/|>)"; "i")) then "empty" else "missing" end),
         sized: (($a.width // "") != "" and ($a.height // "") != "")}] | .[0:20]'
}

# img_from <rows: [{platform, name, url, reached, images: [{src, url, alt, sized, status, bytes, type}]}]>: the report. Pure.
img_from() {
  jq -c '
    def kb: (. / 1024 | floor);
    [ .[] | {project: "\(.platform):\(.name)", url, reached,
        images: [(.images // [])[] | . as $i
          | . + {problems: [if .alt == "missing" then "no alt attribute" else empty end,
                            if .url != null and (.status < 200 or .status >= 400) then "does not load (\(if .status == 0 then "no answer" else .status end))" else empty end,
                            if .bytes > 512000 then "\(.bytes | kb) KB" else empty end],
                 notes: [if .sized | not then "no width and height" else empty end,
                         if .bytes > 102400 and .bytes <= 512000 and ((.type // "") | test("jpe?g|png"; "i")) then "\(.bytes | kb) KB \(.type | sub("^image/"; "") | sub(";.*"; "")); WebP or AVIF is usually far smaller" else empty end]}]}
      | . + {problems: ([.images[].problems | length] | add // 0), notes: ([.images[].notes | length] | add // 0)} ]
    | sort_by([-.problems, -.notes, .project])
    | {sites: ., problems: ([.[].problems] | add // 0), images: ([.[].images | length] | add // 0)}' <<<"$1"
}

img_print() {
  jq -r 'def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
    if (.sites | length) == 0 then "No production address to check." else
    "Images on the production home pages, most problems first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  \(.images | length | n("image"))" + (if .problems > 0 then ", \(.problems | n("problem"))" else "" end) + (if .notes > 0 then ", \(.notes | n("note"))" else "" end),
      (.images[] | select((.problems + .notes | length) > 0) | "    \(.src | if length > 70 then .[0:67] + "..." else . end)",
        (.problems[] | "      PROBLEM  \(.)"), (.notes[] | "      note     \(.)")) end),
    (if .problems > 0 then "Give each <img> an alt text (alt=\"\" when it only decorates) and shrink or convert the big ones. Nothing was changed here." else empty end) end' <<<"$1"
}

# img_site <platform\x1fname\x1furl>: one row for img_from.
img_site() {
  local r eff pl nm u b code reached imgs images iu w
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  b="$(mktemp)"
  r="$(curl -sSL --compressed --max-time 20 -A 'deploys-image-check' -o "$b" -w '%{http_code} %{url_effective}' "$u/" 2>/dev/null)" || r=000
  read -r code eff <<<"$r"
  reached=false; case "$code" in 2*) reached=true ;; esac
  images="[]"
  if [ "$reached" = true ]; then
    imgs="$(img_parse "${eff:-$u/}" < "$b")"; [ -n "$imgs" ] || imgs="[]"
    while IFS= read -r iu; do
      [ -n "$iu" ] || continue
      w="$(curl -sSL --max-time 15 -A 'deploys-image-check' -o /dev/null -w '%{http_code} %{size_download} %{content_type}' "$iu" 2>/dev/null)" || w="000 0 "
      images="$(jq -c --arg u "$iu" --arg w "$w" '. + [{url: $u, w: $w}]' <<<"$images")"
    done < <(jq -r '[.[].url | select(. != null)] | unique[]' <<<"$imgs")
    images="$(jq -c --argjson got "$images" '
        ($got | map({key: .url, value: (.w | split(" ") | {status: (.[0] | tonumber? // 0), bytes: (.[1] | tonumber? // 0), type: (.[2:] | join(" "))})}) | from_entries) as $g
        | map(. + (if .url == null then {status: 200, bytes: 0, type: "inline"} else ($g[.url] // {status: 0, bytes: 0, type: ""}) end))' <<<"$imgs")"
  fi
  rm -f "$b"
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --argjson i "$images" '{platform: $p, name: $n, url: $u, reached: $r, images: $i}'
}

x_image_check_main() {
  local zero=0 names=() all list rows out usage="Usage: deploys image-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys image-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 img_site <<<"$list" | jq -sc .)"
  out="$(img_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else img_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

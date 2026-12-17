# shellcheck shell=bash
# lib/x-access-check.sh — `deploys access-check`: accessibility basics of the production home pages.
#
#   deploys access-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page's
# HTML is read as served (what a script adds later is not seen). Problems: links and buttons with no text a screen
# reader could say (no words, no aria-label or title, no image with alt text inside), form fields with no label (a
# <label for>, a wrapping <label>, aria-label, aria-labelledby or title; a placeholder is not one), and a viewport that
# blocks zooming (user-scalable=no, maximum-scale=1). Notes: no <h1> or more than one, heading levels that skip
# (h2 → h4), iframes without a title. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Images
# without alt are `deploys image-check`. Reads only. Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: access-check | accessibility basics of the production home pages: unnamed links, buttons and fields, zoom blocked, headings | deploys access-check [<project>...] [--exit-zero] [--json]

# a11y_scan: an HTML page on stdin to {links, buttons, fields, unnamedLinks: [..], unnamedButtons: n, unlabelled: [..],
# zoomBlocked, h1, skips: [..], untitledFrames}. Pure but for tr and head.
a11y_scan() {
  head -c 800000 | tr '\n\r\t' '   ' | jq -Rsc '
    def attrs: [scan("([A-Za-z:_-]+)\\s*=\\s*(\"[^\"]*\"|'"'"'[^'"'"']*'"'"'|[^\\s>\"'"'"']+)")
      | {key: (.[0] | ascii_downcase), value: (.[1] | sub("^[\"'"'"']"; "") | sub("[\"'"'"']$"; ""))}] | from_entries;
    def named($a): (($a["aria-label"] // "") | test("\\S")) or (($a["aria-labelledby"] // "") | test("\\S")) or (($a.title // "") | test("\\S"));
    # the text a screen reader would say for an element body: words outside tags, alt of images, <title> in an svg
    def spoken: (gsub("<script[^>]*>.*?</script>"; ""; "i") | gsub("<[^>]*>"; " ") | gsub("&(nbsp|#160);"; " ") | test("[[:alnum:]]"))
      or ([scan("<img\\b[^>]*>"; "i") | attrs | .alt // "" | test("\\S")] | any)
      or test("<title[^>]*>\\s*[^<\\s]"; "i")
      or ([scan("<[a-z][^>]*\\saria-label\\s*=\\s*\"[^\"]*\\S[^\"]*\""; "i")] | length > 0);
    def bodies($tag): [splits("</" + $tag + "\\s*>"; "i")] | .[0:-1] | map(capture("<" + $tag + "(?<a>\\s[^>]*)?>(?<b>(?:(?!<" + $tag + "[\\s>]).)*)$"; "i")?) ;
    . as $h
    | ($h | ascii_downcase) as $low
    | [($h | bodies("a"))[] | select((.a // "") | test("\\shref\\s*="; "i"))] as $links
    | ($h | bodies("button")) as $buttons
    | [$low | scan("<label\\b[^>]*\\sfor\\s*=\\s*[\"'"'"']?([^\"'"'"'\\s>]+)") | .[0]] as $fors
    | [$low | match("<(input|select|textarea)\\b[^>]*>"; "g") | . as $m
        | ($m.string | attrs) as $a
        | select($m.captures[0].string != "input" or (($a.type // "text") | test("^(hidden|submit|button|reset|image)$") | not))
        | ($low[0:$m.offset]) as $pre
        | {tag: $m.captures[0].string, name: ($a.name // $a.id // $a.type // ""),
           ok: (named($a) or (($a.id // "") as $id | $id != "" and ($fors | index($id)) != null)
                or (($pre | [match("<label\\b"; "g").offset] | max // -1) > ($pre | [match("</label"; "g").offset] | max // -1)))}] as $fields
    | ([$low | scan("<meta\\b[^>]*>") | attrs | select((.name // "") == "viewport") | .content // ""] | first // "") as $vp
    | [$low | scan("<h([1-6])\\b") | .[0] | tonumber] as $hs
    | {links: ($links | length), buttons: ($buttons | length), fields: ($fields | length),
       unnamedLinks: [$links[] | select((((.a // "") | attrs) as $a | named($a)) | not) | select(.b | spoken | not) | ((.a // "") | attrs | .href // "")],
       unnamedButtons: ([$buttons[] | select((((.a // "") | attrs) as $a | named($a)) | not) | select(.b | spoken | not)] | length),
       unlabelled: [$fields[] | select(.ok | not) | "\(.tag)\(if .name != "" then " " + .name else "" end)"],
       zoomBlocked: ($vp | test("user-scalable\\s*=\\s*(no|0)|maximum-scale\\s*=\\s*1(\\.0*)?(\\s|,|;|$)")),
       h1: ([$hs[] | select(. == 1)] | length),
       skips: [range(1; $hs | length) as $i | select($hs[$i] > $hs[$i - 1] + 1) | "h\($hs[$i - 1]) → h\($hs[$i])"] | unique,
       untitledFrames: ([$low | scan("<iframe\\b[^>]*>") | attrs | select((.title // "") | test("\\S") | not)] | length)}'
}

# a11y_from <rows: [{platform, name, url, reached, scan}]>: the report. Pure.
a11y_from() {
  jq -c '
    def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
    [ .[] | {project: "\(.platform):\(.name)", url, reached, scan: (.scan // null)}
      | . + {problems: (if (.reached | not) or .scan == null then [] else .scan as $s | [
            ($s.unnamedLinks | if length > 0 then "\(length | n("link")) without text\(if .[0] != "" then " (e.g. \(.[0] | .[0:80]))" else "" end)" else empty end),
            ($s.unnamedButtons | if . > 0 then "\(n("button")) without text" else empty end),
            ($s.unlabelled | if length > 0 then "\(length | n("form field")) without a label (\(.[0:3] | join(", ")))" else empty end),
            (if $s.zoomBlocked then "the viewport blocks zooming" else empty end)] end),
             notes: (if (.reached | not) or .scan == null then [] else .scan as $s | [
            (if $s.h1 == 0 then "no <h1>" elif $s.h1 > 1 then "\($s.h1) <h1> headings" else empty end),
            ($s.skips | if length > 0 then "heading levels skip: \(join(", "))" else empty end),
            ($s.untitledFrames | if . > 0 then "\(n("iframe")) without a title" else empty end)] end)} ]
    | sort_by([-(.problems | length), (if .reached then 0 else 1 end), .project])
    | {sites: ., problems: ([.[].problems | length] | add // 0)}' <<<"$1"
}

a11y_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Accessibility basics of the production home pages, most problems first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  \(.scan.links) link\(if .scan.links == 1 then "" else "s" end), \(.scan.buttons) button\(if .scan.buttons == 1 then "" else "s" end), \(.scan.fields) form field\(if .scan.fields == 1 then "" else "s" end)",
      (.problems[] | "    PROBLEM  \(.)"), (.notes[] | "    note     \(.)") end),
    (if .problems > 0 then "Give icon links and buttons an aria-label, every form field a <label>, and let people zoom. Only the HTML as served was read. Nothing was changed here." else empty end) end' <<<"$1"
}

x_access_check_main() {
  local zero=0 names=() all list rows="[]" pl nm u b code reached scan out usage="Usage: deploys access-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys access-check needs curl"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  b="$(mktemp)"
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    : > "$b"
    code="$(curl -sSL --compressed --max-time 20 -A 'deploys-access-check' -o "$b" -w '%{http_code}' "$u/" 2>/dev/null)" || code=000
    reached=false; scan=null
    case "$code" in 2*) reached=true; scan="$(a11y_scan < "$b" 2>/dev/null)"; [ -n "$scan" ] || scan=null ;; esac
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --argjson s "$scan" '. + [{platform: $p, name: $n, url: $u, reached: $r, scan: $s}]' <<<"$rows")"
  done <<<"$list"
  rm -f "$b"
  out="$(a11y_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else a11y_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

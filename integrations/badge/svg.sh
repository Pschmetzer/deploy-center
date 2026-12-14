#!/bin/bash
# Sourced by badge.sh and stats.sh: write_badge <dir> <stem> <label> <message> <colour> draws <stem>.svg and the shields.io endpoint
# <stem>.json (schemaVersion 1). The look is the one of badge.sh: white text on colours that reach 4.5:1 (WCAG AA).

# XML-safe text.
badge_esc() { printf '%s' "$1" | tr -d '\000-\010\013\014\016-\037\177' | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
# The width of a text in Verdana 11, in characters, not bytes, whatever the locale: narrow letters (i, l, 1, .) take
# about 3.5 px, capitals and m, w about 7.5 to 10, CJK and other wide characters 11, the rest 6.5; plus padding.
# (Like shields.io's Verdana table, coarser: "iiii" and "WWWW" no longer run over the edge.)
# Any number of texts, one jq: their widths on one line, apart by spaces (a badge needs two, a page of badges many).
badge_width() {
  jq -rn --args '[$ARGS.positional[] | [explode[] | . as $u | ([$u] | implode) as $c |
      if $u >= 4352 and ($u <= 4447 or ($u >= 11904 and $u <= 42191) or ($u >= 44032 and $u <= 55203) or ($u >= 63744 and $u <= 64255)
                         or ($u >= 65280 and $u <= 65376) or $u >= 131072) then 110
      elif $u == 39 or ("iljI!.,:;|`" | contains($c)) then 35
      elif (" frt()[]{}/1" | contains($c)) then 45
      elif ("mwMW@%" | contains($c)) then 100
      elif ("ABCDEFGHJKLNOPQRSTUVXYZ#&" | contains($c)) then 75
      else 65 end] | (add // 0) / 10 + 12 | ceil] | map(tostring) | join(" ")' "$@"
}

write_badge() {  # write_badge <dir> <stem> <label> <message> <colour like #2e7d32> [what a screen reader says]
  local dir="$1" stem="$2" left="$3" text="$4" colour="$5" name="${6:-$3: $4}" lw rw w id iserr=false
  read -r lw rw <<<"$(badge_width "$left" "$text")"; w=$((lw + rw))
  id="$(printf '%s' "$stem" | tr -c 'A-Za-z0-9_-' '_')"
  # Each file through a temp file and mv: a web server never serves half a badge.
  cat > "$dir/$stem.svg.tmp.$$" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" width="$w" height="20" role="img" aria-label="$(badge_esc "$name")">
  <title>$(badge_esc "$name")</title>
  <linearGradient id="s-$id" x2="0" y2="100%"><stop offset="0" stop-color="#bbb" stop-opacity=".1"/><stop offset="1" stop-opacity=".1"/></linearGradient>
  <clipPath id="r-$id"><rect width="$w" height="20" rx="3" fill="#fff"/></clipPath>
  <g clip-path="url(#r-$id)">
    <rect width="$lw" height="20" fill="#555"/>
    <rect x="$lw" width="$rw" height="20" fill="$colour"/>
    <rect width="$w" height="20" fill="url(#s-$id)"/>
  </g>
  <g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11">
    <text x="$((lw / 2))" y="14">$(badge_esc "$left")</text>
    <text x="$((lw + rw / 2))" y="14">$(badge_esc "$text")</text>
  </g>
</svg>
SVG
  mv -f "$dir/$stem.svg.tmp.$$" "$dir/$stem.svg"
  [ "$colour" != "#c0392b" ] || iserr=true
  jq -n --arg l "$left" --arg m "$text" --arg c "${colour#\#}" --argjson e "$iserr" \
    '{schemaVersion: 1, label: $l, message: $m, color: $c, labelColor: "555555", cacheSeconds: 300} + (if $e then {isError: true} else {} end)' > "$dir/$stem.json.tmp.$$" && mv -f "$dir/$stem.json.tmp.$$" "$dir/$stem.json"
}

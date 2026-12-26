# shellcheck shell=bash
# lib/x-legal-check.sh — `deploys legal-check`: are the legal pages of the production sites there, and what tracks?
#
#   deploys legal-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects) the home page is
# fetched and searched for the hosts of well-known trackers (analytics, ad pixels, session recording), and the usual
# addresses of an imprint (/impressum, /imprint, /legal) and a privacy policy (/datenschutz, /privacy, /privacy-policy,
# /datenschutzerklaerung) are asked. A missing imprint or privacy page is a problem (exit 1); a tracker is a note: whether
# it loads before consent cannot be read from outside, so look at it with a fresh browser. Reads only (GETs).
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: legal-check | do the production sites have an imprint and a privacy page, and which trackers does the home page load (exit 1: a page is missing) | deploys legal-check [<project>...] [--exit-zero] [--json]

LG_IMPRINT="impressum imprint legal"
LG_PRIVACY="datenschutz privacy privacy-policy datenschutzerklaerung"
# Hosts of trackers: a name for people, a pattern for the page.
LG_TRACKERS='google-analytics.com|Google Analytics
googletagmanager.com|Google Tag Manager
doubleclick.net|Google Ads
connect.facebook.net|Meta Pixel
hotjar.com|Hotjar
clarity.ms|Microsoft Clarity
static.ads-twitter.com|X Ads
analytics.tiktok.com|TikTok Pixel
snap.licdn.com|LinkedIn Insight
plausible.io|Plausible
cdn.mxpnl.com|Mixpanel
cdn.segment.com|Segment'

# lg_trackers: a page on stdin to the names of the trackers it mentions, one per line, once each. Pure.
lg_trackers() {
  local page n h; page="$(cat)"
  while IFS='|' read -r h n; do
    [ -n "$h" ] || continue
    case "$page" in *"$h"*) echo "$n" ;; esac
  done <<<"$LG_TRACKERS"
}

# lg_from <rows: [{platform, name, url, reached, imprint, privacy, trackers}]>: the report. imprint and privacy are the
# address that answered, or "". Pure.
lg_from() {
  jq -c '[ .[] | {project: "\(.platform):\(.name)", url, reached, imprint, privacy, trackers,
        problems: (if .reached | not then [] else
          [if .imprint == "" then "no imprint page found (tried /impressum, /imprint, /legal)" else empty end,
           if .privacy == "" then "no privacy page found (tried /datenschutz, /privacy, /privacy-policy, /datenschutzerklaerung)" else empty end] end),
        notes: (if (.trackers | length) > 0 then ["loads \(.trackers | join(", ")): check that it waits for consent"] else [] end)} ]
    | sort_by([-(.problems | length), .project])
    | {sites: ., missing: ([.[].problems | length] | add // 0)}' <<<"$1"
}

lg_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Legal pages and trackers of the production sites:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer"
      else "  \(.project)  imprint \(if .imprint == "" then "MISSING" else .imprint end), privacy \(if .privacy == "" then "MISSING" else .privacy end)",
        (.problems[] | "    PROBLEM  \(.)"), (.notes[] | "    note     \(.)") end),
    (if .missing > 0 then "Add the missing pages (the law of your country decides which ones you need). Nothing was changed here." else empty end) end' <<<"$1"
}

lg_find() {  # lg_find <base url> <home html> <link words> <paths>: the page linked on the home page or the first path that is a page of its own, else nothing
  local p paths=() u
  for p in $4; do paths+=("/$p"); done
  u="$(launch_page "$1" "$2" "$3" "${paths[@]}")" || return 0
  echo "${u#"$1"}"
}

# lg_site <platform\x1fname\x1furl>: one row for lg_from.
lg_site() {
  local pl nm u t code reached home tr im pr
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  t="$(mktemp)"
  code="$(curl -sSL --max-time 20 --max-filesize 2000000 -A 'deploys-legal-check' -o "$t" -w '%{http_code}' "$u/" 2>/dev/null)" || code=000
  reached=false; case "$code" in 2*) reached=true ;; esac
  tr="[]"; im=""; pr=""
  if [ "$reached" = true ]; then
    tr="$(lg_trackers < "$t" | jq -Rnc '[inputs]')"
    home="$(tr -d '\000' < "$t")"
    im="$(lg_find "$u" "$home" 'impressum|imprint|legal-notice' "$LG_IMPRINT")"; pr="$(lg_find "$u" "$home" 'datenschutz|privacy' "$LG_PRIVACY")"
  fi
  rm -f "$t"
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --argjson tr "$tr" --arg im "$im" --arg pr "$pr" \
    '{platform: $p, name: $n, url: $u, reached: $r, imprint: $im, privacy: $pr, trackers: $tr}'
}

x_legal_check_main() {
  local zero=0 names=() all list rows out usage="Usage: deploys legal-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys legal-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 lg_site <<<"$list" | jq -sc .)"
  out="$(lg_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else lg_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .missing <<<"$out")" = 0 ] || return 1
}

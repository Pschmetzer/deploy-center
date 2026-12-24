# shellcheck shell=bash
# lib/x-notfound-check.sh — `deploys notfound-check`: does a page that does not exist answer 404?
#
#   deploys notfound-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), curl asks for a
# made-up path that cannot exist and follows redirects. A problem: the answer is 200 (a "soft 404": search engines index
# the error page, link checkers and monitors see nothing wrong — common for single-page apps that answer every path with
# index.html) or a server error. Notes: a redirect instead of a 404 (where it leads), and a bare 404 page with no link
# back. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: notfound-check | does a missing page answer 404, or 200 (soft 404) or a server error? | deploys notfound-check [<project>...] [--exit-zero] [--json]

# nf_from <rows: [{platform, name, url, path, status, final, redirects, links}]>: the report. Pure.
nf_from() {
  jq -c '
    [ .[] | {project: "\(.platform):\(.name)", url, path, status, final, redirects, links}
      | (.final | sub("[?#].*$"; "") | sub("/+$"; "")) as $f
      | . + {state: (if .status == 0 then "unreached" elif .status == 404 or .status == 410 then "ok"
                     elif .status >= 200 and .status < 300 then "soft" elif .status >= 500 then "error" else "other" end)}
      | . + {problems: [if .state == "soft" then (if .redirects > 0 then "a missing page is redirected to \($f) and answers \(.status): a soft 404" else "a missing page answers \(.status): a soft 404" end)
                        elif .state == "error" then "a missing page answers \(.status), a server error" else empty end],
             notes: [if .redirects > 0 and .state != "soft" then "a missing page is redirected (to \($f)) before it answers \(.status)" else empty end,
                     if .state == "ok" and (.links | not) then "the 404 page has no link back to the site" else empty end,
                     if .state == "other" then "a missing page answers \(.status)" else empty end]} ]
    | sort_by([-(.problems | length), (if .state == "unreached" then 1 else 0 end), .project])
    | {sites: ., problems: ([.[].problems | length] | add // 0)}' <<<"$1"
}

nf_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Missing pages on the production sites, most problems first:",
    (.sites[] | if .state == "unreached" then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  \(.path)  \(.status)\(if .state == "ok" then " ok" elif .state == "soft" then " SOFT 404" else "" end)",
      (.problems[] | "    PROBLEM  \(.)"), (.notes[] | "    note     \(.)") end),
    (if .problems > 0 then "Answer unknown paths with status 404 (for a single-page app: a 404 rewrite for paths the app does not know). Nothing was changed here." else empty end) end' <<<"$1"
}

# nf_site <platform\x1fname\x1furl>: one row for nf_from; run by probe_par, so up to six sites at a time (NF_PATH from the caller).
nf_site() {
  local pl nm u b code status final redirects links
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  [ -n "$u" ] || return 0
  b="$(mktemp 2>/dev/null)" || { x_partial; jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --arg pa "$NF_PATH" '{platform: $p, name: $n, url: $u, path: $pa, status: 0, final: "", redirects: 0, links: false}'; return 0; }
  code="$(curl -sSL --max-redirs 5 --max-time 20 -A 'deploys-notfound-check' -o "$b" -w '%{http_code} %{num_redirects} %{url_effective}' "$u$NF_PATH" 2>/dev/null)" || code="000 0 $u$NF_PATH"
  status="${code%% *}"; code="${code#* }"; redirects="${code%% *}"; final="${code#* }"
  case "$status" in ''|*[!0-9]*) status=0 ;; esac
  case "$redirects" in ''|*[!0-9]*) redirects=0 ;; esac
  links=false; grep -qiE '<a[[:space:]][^>]*href' < <(head -c 400000 "$b") && links=true  # no pipe: grep -q ends head
  rm -f "$b"
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --arg pa "$NF_PATH" --argjson s "$((10#$status))" --arg f "$final" --argjson r "$redirects" --argjson l "$links" \
    '{platform: $p, name: $n, url: $u, path: $pa, status: $s, final: $f, redirects: $r, links: $l}'
}

x_notfound_check_main() {
  local zero=0 names=() all list rows out usage="Usage: deploys notfound-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys notfound-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  # A path no site has: fixed words and a number that changes each run, so no cache answers it.
  NF_PATH="/deploys-notfound-check-$(date +%s)$$"
  rows="$(probe_par 6 nf_site <<<"$list" | jq -sc .)"
  out="$(nf_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else nf_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

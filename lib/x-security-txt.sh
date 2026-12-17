# shellcheck shell=bash
# lib/x-security-txt.sh — `deploys security-txt`: can a security researcher reach you, and is the file still valid?
#
#   deploys security-txt [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), curl fetches
# /.well-known/security.txt (RFC 9116), following redirects. An answer that is not 200 or is an HTML page (a soft 404)
# counts as no file. Problems: a file without a Contact field, without an Expires field, or past its Expires date.
# Notes: no file at all, Expires within 30 days, Expires more than a year ahead (the RFC asks for less). Most problems
# first; exit 1 on a problem (--exit-zero: 0 all the same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: security-txt | /.well-known/security.txt on the production sites: Contact, Expires, not expired | deploys security-txt [<project>...] [--exit-zero] [--json]

# stx_parse <text>: {contacts: [..], expires, policy} from a security.txt; fields case-insensitive, comments skipped. Pure but for awk.
stx_parse() {
  printf '%s\n' "$1" | tr -d '\r' | awk '
    /^[ \t]*#/ { next }
    { i = index($0, ":"); if (i == 0) next
      k = tolower(substr($0, 1, i - 1)); v = substr($0, i + 1); gsub(/^[ \t]+|[ \t]+$/, "", v)
      if (k == "contact") c[n++] = v; else if (k == "expires" && e == "") e = v; else if (k == "policy" && p == "") p = v }
    END { for (j = 0; j < n; j++) print "c\t" c[j]; if (e != "") print "e\t" e; if (p != "") print "p\t" p }' |
    jq -Rnc '[inputs | split("\t")] | {contacts: [.[] | select(.[0] == "c") | .[1]], expires: ([.[] | select(.[0] == "e") | .[1]][0]), policy: ([.[] | select(.[0] == "p") | .[1]][0])}'
}

# stx_from <rows: [{platform, name, url, status, found, file: {contacts, expires, policy}|null}]> <now (epoch)>: the report. Pure.
stx_from() {
  jq -c --argjson now "$2" '
    def epoch: try (.[0:19] + "Z" | fromdateiso8601) catch null;
    [ .[] | {project: "\(.platform):\(.name)", url, status, found,
             contacts: (.file.contacts // []), expires: (.file.expires // null), policy: (.file.policy // null)}
      | (if .expires then (.expires | epoch) else null end) as $e
      | . + {daysLeft: (if $e then (($e - $now) / 86400 | floor) else null end)}
      | . + {problems: (if .found | not then [] else
                         [(if (.contacts | length) == 0 then "no Contact field: nobody knows where to write" else empty end),
                          (if .expires == null then "no Expires field (required by RFC 9116)" elif .daysLeft == null then "an Expires date that cannot be read: \(.expires)" elif .daysLeft < 0 then "expired \(-.daysLeft) day\(if .daysLeft == -1 then "" else "s" end) ago" else empty end)] end),
             notes: (if .status == 0 then [] elif .found | not then ["no security.txt: a researcher who finds a hole has no address to report it"] else
                       [(if .daysLeft != null and .daysLeft >= 0 and .daysLeft <= 30 then "expires in \(.daysLeft) day\(if .daysLeft == 1 then "" else "s" end)" else empty end),
                        (if .daysLeft != null and .daysLeft > 366 then "Expires is more than a year ahead; RFC 9116 asks for less" else empty end)] end)} ]
    | sort_by([-(.problems | length), (if .status == 0 then 1 else 0 end), .project])
    | {sites: ., problems: ([.[].problems | length] | add // 0), missing: ([.[] | select(.status != 0 and (.found | not))] | length)}' <<<"$1"
}

stx_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "security.txt on the production sites, most problems first:",
    (.sites[] | if .status == 0 then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  " + (if .found then "\(.contacts | length) contact\(if (.contacts | length) == 1 then "" else "s" end)" + (if .expires then ", expires \(.expires[0:10])" else "" end) else "none" end),
      (.problems[] | "    PROBLEM  \(.)"), (.notes[] | "    note     \(.)") end),
    (if .problems > 0 or .missing > 0 then "Write one at https://securitytxt.org and serve it as /.well-known/security.txt. Nothing was changed here." else empty end) end' <<<"$1"
}

x_security_txt_main() {
  local zero=0 names=() all list rows="[]" pl nm u b code status ctype found file now out usage="Usage: deploys security-txt [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys security-txt needs curl"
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
    code="$(curl -sSL --max-redirs 5 --max-time 15 -A 'deploys-security-txt' -o "$b" -w '%{http_code} %{content_type}' "$u/.well-known/security.txt" 2>/dev/null)" || code="000 "
    status="${code%% *}"; ctype="${code#* }"
    case "$status" in ''|*[!0-9]*) status=0 ;; esac
    found=false; file=null
    if [ "$status" = 200 ] && ! printf '%s' "$ctype" | grep -qi 'html' && ! head -c 2000 "$b" | tr -d ' \t\r\n' | grep -q '^<'; then
      found=true; file="$(stx_parse "$(head -c 32000 "$b")")"
    fi
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson s "$((10#$status))" --argjson f "$found" --argjson x "$file" \
      '. + [{platform: $p, name: $n, url: $u, status: $s, found: $f, file: $x}]' <<<"$rows")"
  done <<<"$list"
  rm -f "$b"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  out="$(stx_from "$rows" "$now")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else stx_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}

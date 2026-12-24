# shellcheck shell=bash
# lib/x-cookie-check.sh — `deploys cookie-check`: the flags of the cookies the production sites set.
#
#   deploys cookie-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page is
# fetched with curl (following redirects) and every Set-Cookie header is read: Secure, HttpOnly and SameSite. A cookie
# without Secure on an https site is weak, and so is a session-like one (a name with session, sid, auth, token, jwt
# or login) that scripts can read (no HttpOnly). Missing SameSite and HttpOnly on other cookies are notes only, since
# consent and analytics cookies are often read by scripts on purpose. Only cookie names are kept, never a value. Most
# weak first; exit 1 on a weak cookie (--exit-zero: 0 all the same). Reads only.
# Sites are fetched six at a time (probe_par). Sourced by deploys; uses probe_par, trap_fn, all_json, die, die_usage, json.
# x-command: cookie-check | Secure, HttpOnly and SameSite of the cookies the production sites set | deploys cookie-check [<project>...] [--exit-zero] [--json]

# ck_parse: Set-Cookie headers (a curl -D dump on stdin) to [{name, secure, httpOnly, sameSite}], values left out.
# The last header of a name wins. Pure.
ck_parse() {
  jq -Rnc '[inputs | sub("\r$"; "") | select(test("^set-cookie:"; "i")) | sub("^[^:]*:\\s*"; "")
      | split(";") | map(gsub("^\\s+|\\s+$"; "")) | . as $p
      | ($p[0] | split("=")[0]) as $n | select($n != "")
      | ($p[1:] | map(ascii_downcase)) as $a
      | {name: $n, secure: ($a | index("secure") != null), httpOnly: ($a | index("httponly") != null),
         sameSite: ([$a[] | select(startswith("samesite=")) | ltrimstr("samesite=")] | last // "")}]
    | reverse | unique_by(.name)'
}

# ck_from <rows: [{platform, name, url, reached, cookies}]>: the report with problems and notes per cookie. Pure.
ck_from() {
  jq -c '
    # CSRF cookies (XSRF-TOKEN, csrftoken) are read by scripts on purpose: not session cookies.
    def sessiony: .name | test("sess|^sid$|_sid$|auth|token|jwt|login"; "i") and (test("csrf|xsrf"; "i") | not);
    [ .[] | {project: "\(.platform):\(.name)", url, reached,
        cookies: [.cookies[]
          | . + {problems: ([if .secure | not then "not Secure" else empty end,
                             if (.httpOnly | not) and sessiony then "session cookie readable by scripts (no HttpOnly)" else empty end,
                             if .sameSite == "none" and (.secure | not) then "SameSite=None without Secure is refused by browsers" else empty end]),
                 notes: ([if .sameSite == "" then "no SameSite (browsers use Lax)" else empty end,
                          if (.httpOnly | not) and (sessiony | not) then "readable by scripts" else empty end])}
          | . + {state: (if (.problems | length) > 0 then "weak" else "ok" end)}]
        | sort_by([(if .state == "weak" then 0 else 1 end), .name])} ]
    | map(. + {weak: ([.cookies[] | select(.state == "weak")] | length)})
    | sort_by([-.weak, -(.cookies | length), .project])
    | {sites: ., cookies: ([.[].cookies | length] | add // 0), weak: ([.[].weak] | add // 0)}' <<<"$1"
}

ck_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Cookies the production sites set, most weak first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer"
      elif (.cookies | length) == 0 then "  \(.project)  sets no cookie on the home page"
      else "  \(.project)  \(.cookies | length) cookie\(if (.cookies | length) == 1 then "" else "s" end), \(.weak) weak",
        (.cookies[] | "    \(if .state == "weak" then "WEAK" else "ok  " end)  \(.name)  " +
          ([if .secure then "Secure" else empty end, if .httpOnly then "HttpOnly" else empty end,
            if .sameSite != "" then "SameSite=\(.sameSite)" else empty end] | join(" ") | if . == "" then "no flags" else . end) +
          (if (.problems + .notes | length) > 0 then "  (\(.problems + .notes | join("; ")))" else "" end)) end),
    (if .weak > 0 then "Set Secure on every cookie of an https site and HttpOnly on session cookies (in the framework or the host'"'"'s settings). Nothing was changed here." else empty end) end' <<<"$1"
}

# ck_site <platform\x1fname\x1furl>: one row for ck_from; run by probe_par, so up to six sites at a time.
ck_site() (
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  [ -n "$u" ] || exit 0
  t="$(mktemp)"; trap_fn exit_rm "$t"
  code="$(curl -sSL --max-time 20 -A 'deploys-cookie-check' -D "$t" -o /dev/null -w '%{http_code}' "$u/" 2>/dev/null)" || code=000
  reached=false; case "$code" in 2*|3*) reached=true ;; esac
  cookies="$(ck_parse < "$t")"; [ -n "$cookies" ] || cookies="[]"
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --argjson c "$cookies" '{platform: $p, name: $n, url: $u, reached: $r, cookies: $c}'
)

x_cookie_check_main() {
  local zero=0 names=() all list rows out usage="Usage: deploys cookie-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys cookie-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 ck_site <<<"$list" | jq -sc .)"
  out="$(ck_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else ck_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .weak <<<"$out")" = 0 ] || return 1
}

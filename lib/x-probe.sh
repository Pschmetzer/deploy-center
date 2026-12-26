# shellcheck shell=bash
# lib/x-probe.sh — what the production checks share (no command of its own): the production addresses, the custom
# domains, and running a probe per line a few at a time. Sourced by deploys; uses trap_fn, mktemp.

# Something a check should have looked at was not read: the extra command then ends 1 (--exit-zero: 0 all the same),
# so a clean result is never an all-clear over it (the dispatcher in deploys reads the mark).
x_partial() { [ -z "${X_PARTIAL:-}" ] || : > "$X_PARTIAL"; }
# x_all_json: all_json for the extra checks; a platform that cannot be read is named on stderr (all_json) and marked.
# In a check started by site-check or repo-check the list was read once by the parent (x_share_all_json): that is used.
x_all_json() {
  if [ -n "${X_ALL_JSON:-}" ] && [ -f "$X_ALL_JSON" ]; then
    cat "$X_ALL_JSON"; [ ! -e "$X_ALL_JSON.partial" ] || { x_partial; return 1; }; return 0
  fi
  all_json || { x_partial; return 1; }
}
# x_share_all_json <dir>: read the projects once for the checks started next, which get the file through the environment
# (else each of them asks every platform, all at the same time). A platform that cannot be read is said here, once.
x_share_all_json() {
  local rc=0
  ( all_json ) > "$1/all" 2> "$1/all.stderr" || rc=1
  if [ "$rc" = 1 ]; then
    : > "$1/all.partial"; x_partial
    grep '^Error: could not read' "$1/all.stderr" >&2 || true
  fi
  export X_ALL_JSON="$1/all"
}

# The platforms' own addresses: nobody's custom domain.
PROBE_OWN_HOSTS='(\.vercel\.app|\.onrender\.com|\.netlify\.app|\.pages\.dev|\.workers\.dev|\.fly\.dev|\.herokuapp\.com|\.railway\.app|\.amplifyapp\.com|\.web\.app|\.firebaseapp\.com|\.deno\.dev|\.koyeb\.app|\.ondigitalocean\.app|\.github\.io|\.code\.run|\.northflank\.app|\.scalingo\.io|localhost)$'

# probe_sites <projects JSON> <https: 1 upgrades http://> [<name>...]: "platform\x1fname\x1furl" of each production
# address (the custom domain, else the URL) of every project, or of the named ones.
probe_sites() {
  local all="$1" https="$2"; shift 2
  jq -r --argjson s "$https" --argjson n "$(printf '%s\n' "$@" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | if $s == 1 then sub("^http://"; "https://") else . end)] | join("\u001f")' <<<"$all"
}

# probe_domain <argument>: for the checks that take a domain. A project name (or platform:name) becomes the host of its
# production address; anything else comes back as it is. A domain (it has a dot), a URL and host:port are never looked up.
probe_domain() {
  local a="$1" all hosts rc=0
  case "$a" in ''|*.*|*://*|localhost*) printf '%s\n' "$a"; return 0 ;; esac
  [[ ! "$a" =~ :[0-9]+$ ]] || { printf '%s\n' "$a"; return 0; }
  all="$(all_json 2>/dev/null)" || rc=1
  jq -e 'type == "array"' <<<"${all:-x}" >/dev/null 2>&1 || { all='[]'; rc=1; }
  hosts="$(probe_sites "$all" 1 "$a" | cut -d$'\x1f' -f3 | sed -E 's#^https://##; s#/.*$##' | sort -u)"
  case "$hosts" in
    *$'\n'*) die "Several projects are called $a: name it as platform:name, or give the domain." ;;
    ?*) printf '%s\n' "$hosts"; return 0 ;;
  esac
  ! jq -e --arg a "$a" 'any(.[]; .name == $a or "\(.platform):\(.name)" == $a)' <<<"$all" >/dev/null || die "$a has no production address: give the domain."
  [ "$rc" = 0 ] || die "Could not read the projects (deploys list), so \"$a\" was not looked up. Give the domain, or check: deploys doctor"
  printf '%s\n' "$a"
}

# probe_path <path>: true for a --path the checks may ask.
probe_path() { [[ "$1" =~ ^/[A-Za-z0-9._~/-]{0,200}$ ]]; }

# probe_pages <probe_sites lines> [<path>...]: those lines with each path on the address; none: the home page.
probe_pages() {
  local list="$1" pl nm u p; shift
  [ "$#" -gt 0 ] || set -- /
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    for p in "$@"; do printf '%s\x1f%s\x1f%s\n' "$pl" "$nm" "$u$p"; done
  done <<<"$list"
}

# probe_abs <page address> <reference>: the reference as a full address, as a browser reads it on that page: a relative
# one belongs to the page's folder, not to the page ("about" on /en/start.html is /en/about). Give the address after
# redirects. curl itself removes "./" and "../".
probe_abs() {
  local base="${1%%[?#]*}" o
  o="$(printf '%s' "$base" | sed -E 's#^(https?://[^/]+).*#\1#')"
  [ "$base" != "$o" ] || base="$o/"
  case "$2" in
    http://*|https://*) printf '%s\n' "$2" ;;
    //*) printf '%s\n' "${o%%//*}$2" ;;
    /*) printf '%s\n' "$o$2" ;;
    \?*) printf '%s\n' "$base$2" ;;
    *) printf '%s\n' "${base%/*}/$2" ;;
  esac
}

# probe_custom_hosts <projects JSON>: "platform<TAB>name<TAB>host" (lower case) of each custom domain.
probe_custom_hosts() {
  jq -r --arg own "$PROBE_OWN_HOSTS" '.[] | .platform as $pl | .name as $n | [.domain, .url]
      | map(select(. != null and . != "") | sub("^[a-z]+://"; "") | sub("[/:].*$"; "") | ascii_downcase)
      | unique | .[] | select((test($own) | not) and test("^[a-z0-9.-]+\\.[a-z]{2,}$")) | "\($pl)\t\($n)\t\(.)"' <<<"$1"
}

# probe_par <at once> <function>: the function with each line of stdin as its word, that many at a time; what they
# print comes out in the order of the lines. A subshell: its folder goes with it, on Ctrl-C too.
probe_par() (
  d="$(mktemp -d)" || exit 1; trap_fn exit_rmrf "$d"
  i=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    i=$((i + 1))
    "$2" "$line" </dev/null >"$d/$i" &
    [ $((i % $1)) -ne 0 ] || wait
  done
  wait
  j=1; while [ "$j" -le "$i" ]; do cat "$d/$j"; j=$((j + 1)); done
)

# shellcheck shell=bash
# lib/x-probe.sh — what the production checks share (no command of its own): the production addresses, the custom
# domains, and running a probe per line a few at a time. Sourced by deploys; uses trap_fn, mktemp.

# Something a check should have looked at was not read: the extra command then ends 1 (--exit-zero: 0 all the same),
# so a clean result is never an all-clear over it (the dispatcher in deploys reads the mark).
x_partial() { [ -z "${X_PARTIAL:-}" ] || : > "$X_PARTIAL"; }
# x_all_json: all_json for the extra checks; a platform that cannot be read is named on stderr (all_json) and marked.
x_all_json() {
  if [ -s "${DEPLOYS_ALL_SHARED:-}" ]; then cat "$DEPLOYS_ALL_SHARED"; return 0; fi
  all_json || { x_partial; return 1; }
}
# x_share_all <folder>: a command that runs many checks reads the list once for all of them. A read that failed is
# not handed on: each check then asks itself and says what it could not read.
x_share_all() {
  if all_json > "$1/all" 2>/dev/null; then export DEPLOYS_ALL_SHARED="$1/all"; fi
}

# The platforms' own addresses: nobody's custom domain.
PROBE_OWN_HOSTS='(\.vercel\.app|\.onrender\.com|\.netlify\.app|\.pages\.dev|\.workers\.dev|\.fly\.dev|\.herokuapp\.com|\.railway\.app|\.amplifyapp\.com|\.web\.app|\.firebaseapp\.com|\.deno\.dev|\.koyeb\.app|\.ondigitalocean\.app|\.github\.io|\.code\.run|\.northflank\.app|localhost)$'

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

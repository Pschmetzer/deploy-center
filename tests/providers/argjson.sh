#!/bin/bash
# Lists read page by page must not pass a whole page to jq as `--argjson X "$var"`: one argument
# is capped near 128 KiB on Linux (CI, Docker, the GitHub Action), a long list is not. Two checks:
# a lint over providers/ (the names these lists used), and the page joins fed 300 KB of fake pages.
# No network. Run: bash tests/providers/argjson.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

# --- lint: the accumulators of the paged readers (a, b, ms, ds, all, list, run, runs) ---
hits="$(grep -nE -- '--argjson (a|ms|ds|all|run|runs) "\$' providers/*.sh | grep -v 'cloudflare.sh\|coolify.sh\|amplify.sh' | grep -v '^\S*:[0-9]*:\s*#' || true)"
expect "no --argjson of a page accumulator in providers/" "$hits" ""

# --- functional: pages of ~3 KB items, 100 of them per page (about 300 KB) ---
big="$(jq -nc '[range(0;100) | {id:("s\(.)"), name:("n\(.)"), pad:("x" * 3000)}]')"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" USER=tester

# shellcheck source=../../providers/koyeb.sh
. ./providers/koyeb.sh
koyeb_call() { case "$1$2" in *offset*) printf '{"services":[]}' ;; *) printf '{"services":%s}' "$big" ;; esac; }
n="$(koyeb_services 2>&1 | jq '.services | length' 2>&1)"
expect "koyeb_services joins big pages" "$n" "100"

# shellcheck source=../../providers/deno.sh
. ./providers/deno.sh
big2="$(printf '%s' "$big" | jq -c 'map(.slug = "p" + .name)')"
# Two pages, the second named by the Link header the provider asked for.
deno_call() { case "$2" in *cursor=c2*) printf '%s' "$big2" ;; *) printf 'link: </api/v2/apps?cursor=c2>; rel="next"\r\n' > "$HTTP_HEADERS"; printf '%s' "$big" ;; esac; }
n="$(deno_apps 2>&1 | jq 'length' 2>&1)"
expect "deno_apps joins big pages" "$n" "200"

# shellcheck source=../../providers/northflank.sh
. ./providers/northflank.sh
northflank_call() { printf '{"data":{"projects":%s},"pagination":{"hasNextPage":false}}' "$big"; }
n="$(northflank_pages /projects projects 2>&1 | jq 'length' 2>&1)"
expect "northflank_pages joins big pages" "$n" "100"

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all ok"

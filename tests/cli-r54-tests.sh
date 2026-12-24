#!/bin/bash
# CLI hardening, part 11 (Dauermodus): wrong switches and broken files fail with the right exit code. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
rc() { "$@" >/dev/null 2>&1; echo $?; }

# sim: an unknown switch or subcommand is a usage error (2) before Xcode is looked for
expect "sim --bogus-flag exits 2" "$(rc ./deploys sim --bogus-flag)" 2
expect "sim status --bogus exits 2" "$(rc ./deploys sim status --bogus)" 2
expect "sim bogus exits 2" "$(rc ./deploys sim bogus)" 2

# disk map: the atime of a file over 2 GB comes from GNU stat first (GNU `stat -f` printed file-system lines and broke the rows)
mkdir -p "$tmp/mh"; truncate -s 3G "$tmp/mh/big.bin" 2>/dev/null && touch -a -d @1700000000 "$tmp/mh/big.bin"
big="$(HOME="$tmp/mh" DEPLOYS_DISK_MAP_ROOTS="$tmp/mh" DEPLOYS_LIB=1 bash -c '. ./deploys; . lib/diskmap.sh; disk_map_measure' 2>/dev/null | jq -c '[.bigFiles[] | {atime, p: (.path | split("/") | last)}]')"
expect "disk map: a file over 2 GB is one row with its atime" "$big" '[{"atime":1700000000,"p":"big.bin"}]'

# lint: a project-budgets.json without "projects" is fine (no raw jq error)
echo '{}' > "$DEPLOYS_CONFIG/project-budgets.json"
lo="$(./deploys lint 2>&1)"
expect "lint: project-budgets.json {} prints no jq error" "$(grep -c 'jq: error' <<<"$lo")" 0
expect "lint: project-budgets.json {} is ok" "$(grep -c 'ok .*project-budgets.json' <<<"$lo")" 1
rm -f "$DEPLOYS_CONFIG/project-budgets.json"

# digest --format sentences: the week in three plain sentences
dj="$tmp/dj.jsonl"; : > "$dj"; nowe="$(date +%s)"
for i in 1 2 3; do printf '{"at":"%s","platform":"vercel","name":"web","result":"live"}\n' "$(date -u -d "@$((nowe-i*86400))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$((nowe-i*86400))" +%Y-%m-%dT%H:%M:%SZ)" >> "$dj"; done
printf '{"at":"%s","platform":"vercel","name":"web","result":"failed","detail":"build"}\n' "$(date -u -d "@$((nowe-3600))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$((nowe-3600))" +%Y-%m-%dT%H:%M:%SZ)" >> "$dj"
ds="$(DEPLOYS_JOURNAL="$dj" ./deploys digest --no-savings --format sentences 2>&1)"
expect "digest sentences: three lines" "$(grep -c . <<<"$ds")" 3
expect "digest sentences: counts deploys and the failure" "$(grep -c '3 deploys and 1 failure' <<<"$ds")" 1
expect "digest sentences: no cost is said so" "$(grep -c 'No costs are recorded' <<<"$ds")" 1
expect "digest --format bogus exits 2" "$(rc ./deploys digest --format bogus)" 2

echo; [ "$fails" = 0 ] && echo "cli r54 tests: all ok" || { echo "cli r54 tests: $fails failed"; exit 1; }

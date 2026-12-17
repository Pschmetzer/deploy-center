#!/bin/bash
# CLI hardening (IDEEN-NEU-2026-12-17 section CLI A-D): one answer file per ETag, locks with an owner, confirm on stderr, and
# the smaller fixes that follow. Fakes only: no account, no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"

# gh_etag: a 304 after the cache file went away asks again instead of answering with an empty body.
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
case "$*" in
  *If-None-Match*) printf 'HTTP/2.0 304 Not Modified\r\nEtag: "abc"\r\n\r\n' ;;
  *-i*) printf 'HTTP/2.0 200 OK\r\nEtag: "abc"\r\n\r\n{"sha":"1"}' ;;
  *) printf '{"sha":"fresh"}' ;;
esac
SH
chmod +x "$tmp/bin/gh"
et="$tmp/etag"; mkdir -p "$et"
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 DEPLOYS_ETAG_DIR="$et" bash -c '. ./deploys; gh_etag repos/a/b/commits/main'; }
expect "gh_etag: first answer" "$(run)" '{"sha":"1"}'
expect "gh_etag: 304 gives the kept body" "$(run)" '{"sha":"1"}'
f="$(ls "$et"/*.cache)"; printf '"abc"\n' > "$f"
expect "gh_etag: 304 with an empty kept body asks again" "$(run)" '{"sha":"fresh"}'

# remember_names: parallel providers keep each other's entries; a name of only spaces and punctuation is no candidate.
rn() { ( DEPLOYS_LIB=1; . ./deploys; printf '%s' "$2" | remember_names "$1" ); }
for i in 1 2 3 4 5 6; do rn "p$i" '[{"name":"proj-'"$i"'","id":"1"},{"name":" : ","id":"2"}]' & done; wait
expect "remember_names: six parallel providers all kept" "$(jq -r '[.[].platform] | unique | length' "$DEPLOYS_CONFIG/names.json")" 6
expect "remember_names: a name without a letter or digit is dropped" "$(grep -c '^ : $' "$DEPLOYS_CONFIG/names" || true)" 0

echo; [ "$fails" = 0 ] && echo "cli r44 tests: all ok" || { echo "cli r44 tests: $fails failed"; exit 1; }

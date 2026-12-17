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
rn() { ( export DEPLOYS_LIB=1; . ./deploys; printf '%s' "$2" | remember_names "$1" ); }
for i in 1 2 3 4 5 6; do rn "p$i" '[{"name":"proj-'"$i"'","id":"1"},{"name":" : ","id":"2"}]' & done; wait
expect "remember_names: six parallel providers all kept" "$(jq -r '[.[].platform] | unique | length' "$DEPLOYS_CONFIG/names.json")" 6
expect "remember_names: a name without a letter or digit is dropped" "$(grep -c '^ : $' "$DEPLOYS_CONFIG/names" || true)" 0

# file_lock names its holder; a living holder keeps a lock past the limit, and file_unlock leaves a lock that is now another run's.
fl() { ( export DEPLOYS_LIB=1; . ./deploys; "$@" ); }
lf="$tmp/some.json"
( export DEPLOYS_LIB=1; . ./deploys; file_lock "$lf" && echo "$$" > "$tmp/mypid" )
expect "file_lock: the holder's pid is in the lock" "$(cat "$lf.lock")" "$(cat "$tmp/mypid")"
sleep 60 & other=$!
rm -f "$lf.lock"; echo "$other" > "$lf.lock"; touch -t 202001010000 "$lf.lock"
fl lock_clear_stale "$lf.lock" 10
expect "lock_clear_stale: a living holder's lock far past six times the limit goes" "$([ -e "$lf.lock" ] && echo kept || echo gone)" gone
echo "$other" > "$lf.lock"; touch -d '30 seconds ago' "$lf.lock" 2>/dev/null || touch -t "$(date -d '30 seconds ago' +%Y%m%d%H%M.%S 2>/dev/null || date -v-30S +%Y%m%d%H%M.%S)" "$lf.lock"
fl lock_clear_stale "$lf.lock" 10; expect "lock_clear_stale: a living holder keeps a lock of 30 s" "$([ -e "$lf.lock" ] && echo kept || echo gone)" kept
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
fl lock_clear_stale "$lf.lock" 10; expect "lock_clear_stale: the lock of a dead holder goes" "$([ -e "$lf.lock" ] && echo kept || echo gone)" gone
echo 999999 > "$lf.lock"; fl file_unlock "$lf"
expect "file_unlock: another run's lock stays" "$([ -e "$lf.lock" ] && echo kept || echo gone)" kept
: > "$lf.lock"; fl file_unlock "$lf"
expect "file_unlock: a lock without a pid goes" "$([ -e "$lf.lock" ] && echo kept || echo gone)" gone

# perf queue: names with a blank are no word-split, and a ticket of a reused pid does not hold the line.
pq() { ( export DEPLOYS_LIB=1; . ./deploys; export PERF_DIR="$tmp/perf"; "$@" ); }
mkdir -p "$tmp/perf/queue"; : > "$tmp/perf/queue/my file"; : > "$tmp/perf/queue/0000000001.$$"
expect "perf_queue_head: a stray file with a blank is removed, the live ticket is the head" "$(pq perf_queue_head)" "0000000001.$$"
echo "Thu Jan  1 00:00:00 1970" > "$tmp/perf/queue/0000000001.$$"
expect "perf_queue_head: a ticket with another start time is a reused pid" "$(pq perf_queue_head)" ""
expect "perf_age: an unreadable age counts as old" "$(pq perf_age "$tmp/none")" 999999

echo; [ "$fails" = 0 ] && echo "cli r44 tests: all ok" || { echo "cli r44 tests: $fails failed"; exit 1; }

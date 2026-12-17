#!/bin/bash
# CLI hardening, part 4 (IDEEN-NEU-2026-12-17 CLI): the history (journal) when it cannot be written, and its lock. Fakes only.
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
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
ja() { ( export DEPLOYS_LIB=1; . ./deploys; journal_add vercel demo ok "test" ) 2>&1; echo "rc=$?"; }

# A journal that is a folder cannot be appended to.
mkdir -p "$tmp/jdir"
out="$(DEPLOYS_JOURNAL="$tmp/jdir" ja)"
has "journal_add: a write that fails is a warning" "$out" "could not write the history"
has "journal_add: and the command goes on by default" "$out" "rc=0"
out="$(DEPLOYS_JOURNAL="$tmp/jdir" DEPLOYS_JOURNAL_STRICT=1 ja)"
has "journal_add: DEPLOYS_JOURNAL_STRICT stops the command" "$out" "DEPLOYS_JOURNAL_STRICT is set"
has "journal_add: with exit 1" "$out" "rc=1"
expect "journal_add: the lock is given back when it stops" "$(find "$tmp" -maxdepth 1 -name 'jdir.lock*' | wc -l | tr -d ' ')" 0

# A normal entry is written, with the chain.
export DEPLOYS_JOURNAL="$tmp/journal.jsonl"
ja >/dev/null; ja >/dev/null
expect "journal_add: two entries" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" 2
expect "journal_add: the second links to the first" "$(sed -n 2p "$DEPLOYS_JOURNAL" | jq -r '.prevHash | length')" 64

# deploys lock --for: a timed lock refuses while it lasts, and not after; the list shows the age and the end.
export DEPLOYS_LOCKS="$tmp/locks.json"
dl() { bash deploys "$@" 2>&1; }
has "lock --for: said with the minutes" "$(dl lock api "migration running" --for 2h)" "120 minutes"
expect "lock --for: the reason has no --for in it" "$(jq -r '.api.reason' "$DEPLOYS_LOCKS")" "migration running"
expect "lock --for: the end is two hours away" "$(jq -r '(.api.until - now) | if . > 7100 and . < 7300 then "ok" else "off" end' "$DEPLOYS_LOCKS")" ok
has "lock list: the end is shown" "$(dl lock list)" "until 20"
lk() { ( export DEPLOYS_LIB=1; . ./deploys; lock_denied api ); }
has "lock_denied: a timed lock closes the project" "$(lk)" "api is locked"
jq '.api.until = 1000' "$DEPLOYS_LOCKS" > "$DEPLOYS_LOCKS.n" && mv "$DEPLOYS_LOCKS.n" "$DEPLOYS_LOCKS"
expect "lock_denied: an ended lock closes nothing" "$(lk)" ""
has "lock list: an ended lock says so" "$(dl lock list)" "ended"
has "lock --for without a time is a usage error" "$(dl lock api why --for)" "Usage: deploys lock"
dl lock api2 "plain lock" >/dev/null; has "lock without --for stays until unlocked" "$( ( export DEPLOYS_LIB=1; . ./deploys; lock_denied api2 ) )" "api2 is locked"

echo; [ "$fails" = 0 ] && echo "cli r47 tests: all ok" || { echo "cli r47 tests: $fails failed"; exit 1; }

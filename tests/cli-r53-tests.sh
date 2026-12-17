#!/bin/bash
# CLI hardening, part 10 (IDEEN-NEU-2026-12-17 CLI): the error code of --json for a rate limit and for no answer. Fakes only.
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
dj() { bash -c 'DEPLOYS_LIB=1 . ./deploys; json=1; args=(x); "$@"' _ "$@" 2>/dev/null | jq -r .error.code; }
expect "die_json: HTTP 429 is limit" "$(dj die "Render GET /x -> HTTP 429 (rate limit: try again in a minute): slow down")" limit
expect "die_json: a rate limit text is limit" "$(dj die "GitHub API rate limit exceeded")" limit
expect "die_json: no answer is network" "$(dj die "Render GET /x -> HTTP 000 (no answer: DNS, the host name was not found): x")" network
expect "die_json: a plain error stays error" "$(dj die "something else")" error
expect "die_json: auth still wins for HTTP 403" "$(dj die "Render GET /x -> HTTP 403 (the key is wrong or expired)")" auth

echo; [ "$fails" = 0 ] && echo "cli r53 tests: all ok" || { echo "cli r53 tests: $fails failed"; exit 1; }

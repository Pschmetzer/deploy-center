#!/bin/bash
# deploys new-deps: made-up package files and registry answers; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

old='{"dependencies":{"kept":"1.0.0"}}'
new='{"dependencies":{"kept":"2.0.0","fresh":"^2.1.0","local":"workspace:*"},"devDependencies":{"@demo/tool":"~1.0.0","bad name":"1"}}'
expect "only added registry packages" "$(lib new_deps_names "$old" "$new" | cut -f1 | sort | tr '\n' ' ')" '@demo/tool fresh '
doc='{"dist-tags":{"latest":"3.0.0"},"time":{"2.1.0":"2020-01-01T00:00:00.000Z","2.2.0":"2020-03-01T00:00:00.000Z","3.0.0":"2020-04-01T00:00:00.000Z"},"versions":{"2.2.0":{"license":"GPL-3.0"}}}'
r="$(lib new_deps_judge fresh '^2.1.0' "$doc" "$(jq -n '"2020-03-03T00:00:00Z"|fromdateiso8601')")"
expect "newest of the wanted major, its age and licence" "$(jq -c '[.version, .ageDays, .warnings]' <<<"$r")" '["2.2.0",2,["released 2 day(s) ago","licence GPL-3.0"]]'
r="$(lib new_deps_judge ok '1.0.0' '{"license":"MIT","time":{"1.0.0":"2020-01-01T00:00:00.000Z"}}' 1700000000)"
expect "an old MIT package is fine" "$(jq -c .warnings <<<"$r")" '[]'
expect "a lockfile alone is flagged" "$(printf 'web/yarn.lock\nsrc/a.js\n' | lib new_deps_lock_only)" '["web/yarn.lock"]'
expect "a changed package.json explains the lockfile" "$(printf 'pnpm-lock.yaml\nweb/package.json\n' | lib new_deps_lock_only)" '[]'
# the whole command: GitHub and the project lookup are stand-ins
run() { ( DEPLOYS_LIB=1 . ./deploys; twin_side() { printf 'web\tme/web\taaa\tmain\n'; }; gh() { printf 'package-lock.json\nsrc/a.js\n'; }; x_new_deps_main web "$@" ); }
out="$(run)"; rc=$?
expect "lockfile only: said, exit 1" "$rc:$(grep -c 'WARNING: package-lock.json changed' <<<"$out")" "1:1"
expect "lockfile only: in the JSON" "$(run --json | jq -c .lockOnly)" '["package-lock.json"]'
exit "$fails"

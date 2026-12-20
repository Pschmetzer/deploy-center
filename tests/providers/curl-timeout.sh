#!/bin/bash
# scripts/check-provider-curl.py: every curl of a provider has a time limit. Fixtures only. Run: bash tests/providers/curl-timeout.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
chk() { python3 -I scripts/check-provider-curl.py "$@" 2>&1; }
expect "the providers pass" "$(chk >/dev/null; echo $?)" "0"
printf 'x() { curl -sS "$u"; }\n' > "$t/a.sh"
expect "a curl without a limit fails" "$(chk "$t/a.sh" >/dev/null; echo $?)" "1"
expect "the message names the line" "$(chk "$t/a.sh" | head -1 | sed 's/.*a.sh/a.sh/')" "a.sh:1: curl without --max-time"
printf 'x() { curl -sS --max-time 20 "$u"; }\n' > "$t/b.sh"
expect "--max-time passes" "$(chk "$t/b.sh" >/dev/null; echo $?)" "0"
printf 'x() { curl -sS \\\n   --max-time 20 "$u"; }\n' > "$t/c.sh"
expect "a continued line passes" "$(chk "$t/c.sh" >/dev/null; echo $?)" "0"
printf 'a=(-sS --max-time 9)\nx() { curl "${a[@]}" "$u"; }\n' > "$t/d.sh"
expect "an args array with a limit passes" "$(chk "$t/d.sh" >/dev/null; echo $?)" "0"
printf 'a=(-sS)\nx() { curl "${a[@]}" "$u"; }\n' > "$t/e.sh"
expect "an args array without a limit fails" "$(chk "$t/e.sh" >/dev/null; echo $?)" "1"
printf 'x() { curl -sS "$u"; }  # curl-timeout-ok: a local socket\n' > "$t/f.sh"
expect "the opt-out passes" "$(chk "$t/f.sh" >/dev/null; echo $?)" "0"
printf '# curl "$u" in a comment\n' > "$t/g.sh"
expect "a comment passes" "$(chk "$t/g.sh" >/dev/null; echo $?)" "0"
exit "$fails"

#!/bin/bash
# deploys effort: made-up data in a temporary folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=/dev/null
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
mkdir -p "$HOME/.claude/projects/p"
line() { printf '{"timestamp":"2026-01-02T%s.000Z","cwd":"%s"}\n' "$1" "$2"; }
{ line 10:00:00 /x/shop; line 10:20:00 /x/shop/.claude/worktrees/a; line 14:00:00 /x/shop; echo 'broken'; line 10:00:00 /x/docs; } > "$HOME/.claude/projects/p/s.jsonl"
export DEPLOYS_NOW=1767398400
lib x_effort_main focus docs >/dev/null
r="$(lib x_effort_main --json)"
expect "blocks and minutes" "$(jq -c '[.projects[] | [.project, .blocks, .minutes]]' <<<"$r")" '[["shop",2,30],["docs",1,10]]'
expect "share of the focus" "$(jq -c '.focus | [.minutes, .percent]' <<<"$r")" '[10,25]'
lib x_effort_main focus --clear >/dev/null
expect "no focus" "$(lib x_effort_main --json | jq .focus)" null
rc=0; lib x_effort_main --days 0 >/dev/null 2>&1 || rc=$?
expect "days of 1 or more" "$rc" 2
exit "$fails"

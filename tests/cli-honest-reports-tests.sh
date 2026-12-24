#!/bin/bash
# `ci-minutes` with no readable repo says so (exit 1), `journal report` refuses month 13, `shipped` shows local time.
# No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=Asia/Bangkok
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"

out="$(./deploys ci-minutes --repo acme/shop 2>&1)"; rc=$?
expect "ci-minutes: nothing readable fails" "$rc" 1
expect "ci-minutes: says unknown, not no runs" "$(grep -c 'minutes unknown' <<<"$out"):$(grep -c 'No GitHub Actions runs' <<<"$out")" "1:0"
expect "ci-minutes --json fails the same way" "$(./deploys ci-minutes --repo acme/shop --json >/dev/null 2>&1; echo $?)" 1

expect "journal report: month 13 is no month" "$(./deploys journal report --month 2026-13 >/dev/null 2>&1; echo $?)" 2
expect "journal report: month 12 is" "$(./deploys journal report --month 2026-12 >/dev/null 2>&1; echo $?)" 0

jq -nc --arg at "$(jq -rn 'now - 86400 | strftime("%Y-%m-%dT20:00:00Z")')" '{at:$at, platform:"Vercel", name:"web", result:"live", sha:"abc1234", prs:[{n:1, title:"t"}]}' > "$DEPLOYS_JOURNAL"
want="$(jq -r '.at | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M")' "$DEPLOYS_JOURNAL")"
expect "shipped: the time is local" "$(./deploys shipped 2>/dev/null | grep -c "$want")" 1

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }

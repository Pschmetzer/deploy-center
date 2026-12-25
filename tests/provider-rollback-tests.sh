#!/bin/bash
# `deploys <host> rollback|cancel <project>` reads its words like `deploys rollback`: --dry-run only
# looks, and another dash word never reaches the host as a deploy id. No network: `vercel` is a stand-in.
# Run: tests/provider-rollback-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_JOURNAL="$tmp/j.jsonl" DEPLOYS_VERCEL_TEAM=tm1 NO_COLOR=1 CALLS="$tmp/calls"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG"
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
[ "${1:-}" = api ] || exit 0
echo "$*" >> "$CALLS"
case "$*" in
  *"--method POST"*|*"--method PATCH"*) echo '{}' ;;
  *"/v9/projects/web"*) echo '{"name":"web","id":"p1","targets":{"production":{"id":"dpl_new"}}}' ;;
  *"/v6/deployments"*) echo '{"deployments":[{"uid":"dpl_new","state":"READY","createdAt":1800000000000,"meta":{"githubCommitSha":"bbbbbbbbbb"}},{"uid":"dpl_old","state":"READY","createdAt":1700000000000,"meta":{"githubCommitSha":"aaaaaaaaaa"}}]}' ;;
  *) echo '{}' ;;
esac
VC
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/gh"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
starts() { grep -c -- '--method \(POST\|PATCH\)' "$CALLS" 2>/dev/null || true; }
reset() { : > "$CALLS"; : > "$DEPLOYS_JOURNAL"; rm -rf "${DEPLOYS_CONFIG:?}"/*; }

reset; out="$(bash ./deploys vercel rollback web --dry-run 2>&1)"; rc=$?
expect "rollback --dry-run: looks and starts nothing" "$rc:$(starts)" "0:0"
expect "rollback --dry-run: names the deploy it would go back to" "$(grep -c 'dpl_old' <<<"$out")" "1"
expect "rollback --dry-run: no history entry" "$(grep -c . "$DEPLOYS_JOURNAL")" "0"
expect "rollback --dry-run: nothing noted as rolled back" "$(grep -l 'bbbbbbbbbb' "$DEPLOYS_CONFIG"/* 2>/dev/null | wc -l | tr -d ' ')" "0"
reset; bash ./deploys vercel rollback web --to dpl_old >/dev/null 2>&1
expect "rollback --to <id>: that deploy" "$(grep -c '/rollback/dpl_old' "$CALLS")" "1"
reset; mkdir -p "$DEPLOYS_CONFIG/hooks.d"; printf '#!/bin/sh\necho "$DEPLOYS_PROJECT $DEPLOYS_STATE $DEPLOYS_DEPLOY_ID" >> "%s/fired"\n' "$tmp" > "$DEPLOYS_CONFIG/hooks.d/on-rollback-note"; chmod 700 "$DEPLOYS_CONFIG/hooks.d" "$DEPLOYS_CONFIG/hooks.d/on-rollback-note"
bash ./deploys vercel rollback web --dry-run >/dev/null 2>&1; bash ./deploys vercel rollback web --to dpl_old >/dev/null 2>&1
expect "hooks.d on-rollback: once, after the rollback, not for --dry-run" "$(cat "$tmp/fired" 2>/dev/null)" "web rolled_back dpl_old"
reset; out="$(bash ./deploys vercel rollback web --force-it 2>&1)"; rc=$?
expect "rollback: an unknown option starts nothing" "$(starts):$(grep -c 'Unknown option --force-it' <<<"$out")" "0:1"
reset; out="$(bash ./deploys vercel cancel web --dry-run 2>&1)"
expect "cancel: an unknown option starts nothing" "$(starts):$(grep -c 'Unknown option' <<<"$out")" "0:1"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }

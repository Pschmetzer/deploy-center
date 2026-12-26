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
reset; bash ./deploys vercel rollback web --to dpl_old --yes >/dev/null 2>&1
expect "rollback --to <id>: that deploy" "$(grep -c '/rollback/dpl_old' "$CALLS")" "1"
reset; out="$(bash ./deploys vercel rollback web --force-it 2>&1)"; rc=$?
expect "rollback: an unknown option starts nothing" "$(starts):$(grep -c 'Unknown option --force-it' <<<"$out")" "0:1"
reset; out="$(bash ./deploys vercel cancel web --dry-run 2>&1)"
expect "cancel: an unknown option starts nothing" "$(starts):$(grep -c 'Unknown option' <<<"$out")" "0:1"

# --wait: production moves only after a while; watch and verify follow. `curl` is the site, `sleep` does not sleep.
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
[ "${1:-}" = api ] || exit 0
echo "$*" >> "$CALLS"
case "$*" in
  *"--method POST"*) echo '{}' ;;
  *"/v9/projects/web"*|*"/v9/projects/p1"*)
    n=$(($(cat "$CALLS.asked" 2>/dev/null || echo 0) + 1)); echo "$n" > "$CALLS.asked"
    id=dpl_new; [ "$n" -le "${MOVES_AFTER:-3}" ] || id=dpl_old
    echo "{\"name\":\"web\",\"id\":\"p1\",\"targets\":{\"production\":{\"id\":\"$id\",\"alias\":[\"web.example.com\"]}},\"alias\":[{\"domain\":\"web.example.com\",\"target\":\"PRODUCTION\"}]}" ;;
  *"/v13/deployments/dpl_new"*) echo '{"id":"dpl_new","readyState":"ERROR"}' ;;
  *"/v13/deployments/dpl_old"*) echo '{"id":"dpl_old","readyState":"READY"}' ;;
  *"/v6/deployments"*) echo '{"deployments":[{"uid":"dpl_new","state":"READY","createdAt":1800000000000,"meta":{"githubCommitSha":"bbbbbbbbbb"}},{"uid":"dpl_old","state":"READY","createdAt":1700000000000,"meta":{"githubCommitSha":"aaaaaaaaaa"}}]}' ;;
  *) echo '{}' ;;
esac
VC
printf '#!/bin/sh\necho "$*" >> "$CALLS.site"\nfor a; do case "$a" in *http_code*) printf "%%s" "${SITE_CODE:-200}";; esac; done\n' > "$tmp/bin/curl"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
again() { reset; rm -f "$CALLS".*; }
again; out="$(MOVES_AFTER=9 bash ./deploys rollback web --wait --yes 2>&1)"; rc=$?
expect "rollback --wait: live and healthy ends with 0" "$rc" "0"
expect "rollback --wait: waits until production serves the old deploy" "$(grep -c 'waiting for production to serve dpl_old' <<<"$out" | grep -c '^0$')" "0"
expect "rollback --wait: follows it and checks the site" "$(grep -c '^Live: ' <<<"$out"):$([ -s "$CALLS.site" ] && echo asked)" "1:asked"
expect "rollback --wait: one rollback, no second one" "$(starts)" "1"
again; out="$(SITE_CODE=500 bash ./deploys rollback web --wait --yes 2>&1)"; rc=$?
expect "rollback --wait: a failing site ends with 1 and rolls nothing back again" "$rc:$(starts)" "1:1"
again; out="$(MOVES_AFTER=1000000 bash ./deploys rollback web --wait --timeout 1s --yes 2>&1 </dev/null)"; rc=$?
expect "rollback --wait --timeout: production did not move" "$rc:$(grep -c 'not back yet (--timeout)' <<<"$out")" "4:1"
again; out="$(bash ./deploys rollback web --wait --dry-run 2>&1)"; rc=$?
expect "rollback --wait --dry-run: refused" "$rc:$(starts)" "2:0"
again; out="$(bash ./deploys rollback web --wait --timeout soon --yes 2>&1)"; rc=$?
expect "rollback --timeout: a wrong time starts nothing" "$rc:$(starts)" "2:0"
again; out="$(bash ./deploys vercel rollback web --wait --yes 2>&1)"; rc=$?
expect "<host> rollback --wait: refused, names the command" "$rc:$(starts):$(grep -c 'deploys rollback web' <<<"$out")" "2:0:1"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }

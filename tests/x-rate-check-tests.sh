#!/bin/bash
# deploys rate-check: made-up GitHub answers; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 RATE="$tmp/rate.json"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
cat > "$tmp/bin/gh" <<'EOS'
#!/bin/bash
cat "$RATE" 2>/dev/null || exit 1
EOS
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

echo '{"resources":{"core":{"limit":5000,"remaining":4000,"reset":1700003600},"search":{"limit":30,"remaining":2,"reset":1700000060},"none":{"limit":0,"remaining":0,"reset":0}}}' > "$RATE"
r="$(lib rate_from "$(cat "$RATE")" 10 1700000000)"
expect "percent, reset, low budget; the empty one is left out" "$(jq -c '[.budgets[] | [.name, .percent, .resetsInMin, .low]], .low' <<<"$r" | tr '\n' ' ')" '[["core",80,60,false],["search",6,1,true]] ["search"] '
rc=0; r="$(lib x_rate_check_main --json)" || rc=$?
expect "a low budget exits 1 and names jobs" "$(jq -c '[(.pauseCandidates | length > 0), .low]' <<<"$r") $rc" '[true,["search"]] 1'
echo '{"resources":{"core":{"limit":5000,"remaining":4000,"reset":1700003600}}}' > "$RATE"
rc=0; r="$(lib x_rate_check_main --json)" || rc=$?
expect "enough left: exit 0, nothing to pause" "$(jq -c '.pauseCandidates' <<<"$r") $rc" '[] 0'
rm "$RATE"; rc=0; lib x_rate_check_main >/dev/null 2>&1 || rc=$?
expect "GitHub not answering is exit 2" "$rc" 2
exit "$fails"

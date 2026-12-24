#!/bin/bash
# A pull request merge that failed (platform github, owner/repo#N, result "failed") is no failed deploy: the figures
# leave it out; `failing` and `timeline` still show it. No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
line() { jq -nc --arg at "$(jq -rn --argjson a "$1" '(now - $a) | floor | todate')" --arg p "$2" --arg n "$3" --arg r "$4" '{at:$at, platform:$p, name:$n, result:$r, seconds:60, detail:""}'; }
{ line 7200 Vercel web live; line 3600 github 'acme/zzz#7' failed; } > "$DEPLOYS_JOURNAL"

for c in health weeks streak recovery outages when report wrapped trend heatmap by-platform after-hours slo dora fail-cost phone-feed prompt project-hygiene; do
  out="$(./deploys $c --json 2>/dev/null)"; rc=$?
  if [ "$rc" != 0 ] || [ -z "$out" ]; then fail "$c" "exit $rc, no output"
  elif grep -q 'acme/zzz' <<<"$out" || grep -qE '"(failures|failed|failedToday)": *[1-9]' <<<"$out"; then fail "$c" "counts the failed merge"
  else ok "$c leaves the failed merge out"; fi
done
for c in since handover; do
  n="$(./deploys $c --json 2>/dev/null | jq '[.. | objects | (.failures?, .failed?) | numbers] | add // 0')"
  [ "$n" = 0 ] && ok "$c does not count it" || fail "$c" "counts $n"
done
for c in failing timeline; do
  grep -q 'acme/zzz#7' <<<"$(./deploys $c --json 2>/dev/null)" && ok "$c still shows it" || fail "$c" "the failed merge is gone"
done

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }

#!/usr/bin/env bash
# `deploys autofix stats` from a made-up autofix.json: merged and deployed fixes and their times.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/autofix.json" <<'JSON'
{"fires":[
 {"platform":"vercel","project":"shop","status":"fired","at":1000,"prState":"merged","mergedSeenAt":1600,"redeployedSha":"abc1234","redeployedAt":2200},
 {"platform":"vercel","project":"shop","status":"fired","at":5000}
]}
JSON

out="$(DEPLOYS_TESTING=1 DEPLOYS_CONFIG="$tmp" bash ./deploys autofix stats --json)"
got="$(jq -c '.total | [.handovers, .merged, .medianMinutes, .deployed, .medianDeployMinutes]' <<<"$out")"
if [ "$got" != '[2,1,10,1,20]' ]; then echo "FAIL autofix stats: $got"; exit 1; fi
text="$(DEPLOYS_TESTING=1 DEPLOYS_CONFIG="$tmp" bash ./deploys autofix stats)"
case "$text" in
  *"deployed after 1 of them, median 20 min"*) ;;
  *) echo "FAIL autofix stats text: $text"; exit 1 ;;
esac
echo "ok   autofix stats: merged and deployed fixes"

# The daily cap says once a day that it holds a build back.
. lib/autofixrun.sh
af_save() { cat >/dev/null; }
af_notify() { echo "$1" >>"$tmp/told"; }
# shellcheck disable=SC2034  # read by af_cap_tell, sourced above
AUTOFIX_PER_DAY=5 now=1000000 st='{"fires":[]}'
af_cap_tell; af_cap_tell
# shellcheck disable=SC2034
now=1100000; af_cap_tell
got="$(wc -l <"$tmp/told" | tr -d ' ')"
if [ "$got" != 2 ]; then echo "FAIL autofix cap note: told $got times"; exit 1; fi
echo "ok   autofix cap: told once a day"

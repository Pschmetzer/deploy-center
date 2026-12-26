#!/bin/bash
# deploys sibling-hold: made-up states; no network.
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

expect "ERROR holds" "$(lib sibling_verdict ERROR)" hold
expect "failed holds, any case" "$(lib sibling_verdict Failed)" hold
expect "READY goes" "$(lib sibling_verdict READY)" go
expect "a running build holds" "$(lib sibling_verdict building)" hold
expect "queued holds" "$(lib sibling_verdict queued)" hold
expect "a canceled build is not a go" "$(lib sibling_verdict canceled)" unknown
expect "a state nobody knows is not a go" "$(lib sibling_verdict CRASHED)" unknown
# whole command: the phase of the host decides, whatever its raw state is called
for st in pre_deploy_failed:failed deploy:failure:failed CRASHED:failed READY:ready; do
  out="$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-sibling-hold.sh
    safe_name() { :; }; resolve() { export PNAME="$1" PID=p1 PLAT=fake; }
    printf '#!/bin/bash\necho \047[{"id":"p1","name":"api","latestState":"%s","phase":"%s"}]\047\n' "${st%:*}" "${st##*:}" > "$tmp/self"
    chmod +x "$tmp/self"; export SELF="$tmp/self"; x_sibling_hold_main api web --json) )"
  want=hold; [ "${st##*:}" != ready ] || want=go
  expect "${st%:*}: $want" "$(jq -r .verdict <<<"$out")" "$want"
done
expect "no state is unknown" "$(lib sibling_verdict '')" unknown
out="$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-sibling-hold.sh
  safe_name() { :; }; resolve() { export PNAME="$1" PID=p1 PLAT=fake; }
  printf '#!/bin/bash\necho \047[{"id":"p1","name":"api","latestState":"CANCELED","phase":"canceled"}]\047\n' > "$tmp/self"
  chmod +x "$tmp/self"; export SELF="$tmp/self"; x_sibling_hold_main api web || echo "rc=$?") )"
expect "canceled says why and exits 2" "$out" "Unknown: the newest build of api was canceled or skipped, so the backend may still be the old one.
rc=2"
exit "$fails"

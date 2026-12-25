#!/bin/bash
# The cap on builds running at once (lib/risk.sh, deploy-changed --max-concurrent); made-up builds, nothing is started.
. "$(dirname "$0")/lib.sh"
set +e
die_usage() { echo "Error: $*" >&2; exit 2; }
. ./lib/risk.sh
CONFIG_DIR="$DEPLOYS_CONFIG"
cap_init ""; expect "off by default" "$CAP_N" "0"
echo 3 > "$CONFIG_DIR/max-concurrent"; cap_init ""; expect "from the file" "$CAP_N" "3"
DEPLOYS_MAX_CONCURRENT=2 cap_init ""; expect "the environment wins over the file" "$CAP_N" "2"
DEPLOYS_MAX_CONCURRENT=2 cap_init 1; expect "the option wins over both" "$CAP_N" "1"
(DEPLOYS_MAX_CONCURRENT=two cap_init "") 2>/dev/null; expect "a wrong value is refused" "$?" "2"
rm "$CONFIG_DIR/max-concurrent"
cap_init 2
: > "$tmp/asked"
# A fake platform: build d1 is ready on the third time it is asked, d2 never.
fake_status() {
  echo "$2" >> "$tmp/asked"
  if [ "$2" = d1 ] && [ "$(grep -c '^d1$' "$tmp/asked")" -ge 3 ]; then printf '%s\tready\tready\n' "$2"; else printf '%s\tbuilding\tbuilding\n' "$2"; fi
}
sleep() { :; }
cap_add fake p1 '{"id":"d1"}'; cap_wait two; expect "a free place: no waiting" "$?:$(grep -c . "$tmp/asked")" "0:0"
cap_add fake p2 '{"id":"d2"}'; expect "two places taken" "$(cap_count)" "2"
cap_wait three 2>"$tmp/e"; expect "waits until one is over" "$?:$(cap_count)" "0:1"
has "and says so" "$(cat "$tmp/e")" "three waits: 2 build(s) running"
cap_add fake p3 '{"id":"d3"}'
DEPLOYS_MAX_CONCURRENT_WAIT=30 cap_wait four 2>/dev/null; expect "no place in time" "$?" "1"
before="$(grep -c . "$tmp/asked")"; cap_wait five 2>/dev/null; expect "after that, one look and no more waiting" "$?:$(($(grep -c . "$tmp/asked") - before))" "1:2"
CAP_RUNNING=""; CAP_GAVE_UP=""; cap_init 1; bad_status() { return 1; }
cap_add bad p '{"id":"x"}'; DEPLOYS_MAX_CONCURRENT_WAIT=10 cap_wait six 2>/dev/null; expect "a platform that cannot be asked keeps its place" "$?" "1"
cli deploy-changed --max-concurrent 0 >/dev/null 2>&1; expect "deploy-changed: 0 is refused" "$?" "2"
[ "$fails" = 0 ] || exit 1

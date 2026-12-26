#!/bin/bash
# deploys logins schedule on [hours]: leading zeros are decimal, nothing below one hour.
. "$(dirname "$0")/lib.sh"
set +e
fake_launchctl
for h in 08 09; do
  out="$(cli logins schedule "$h" 2>&1)"; rc=$?
  expect "schedule $h: taken as a decimal number" "$rc:$(grep -c "every ${h#0} hours" <<<"$out")" "0:1"
done
for h in 0 00 x 100000; do cli logins schedule "$h" >/dev/null 2>&1; expect "schedule $h: refused" "$?" "2"; done
exit "$fails"

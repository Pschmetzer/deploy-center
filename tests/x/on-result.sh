#!/bin/bash
# deploy --on-success/--on-failure (lib/risk.sh), around a fake deploys; nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
printf '%s\n' '#!/bin/bash' 'echo "args: $*"' 'exit ${FAKE_RC:-0}' > "$tmp/self"; chmod +x "$tmp/self"
die_usage() { echo "Error: $*" >&2; exit 2; }
. ./lib/risk.sh
SELF="$tmp/self"
run() { ( on_result_run "$@" ) 2>"$tmp/e"; }
expect "the options are taken out" "$(run deploy web --wait --on-success 'echo yes' --on-failure 'echo no' --json)" "args: deploy web --wait --json"
expect "success runs, on stderr" "$(cat "$tmp/e")" "yes"
FAKE_RC=1 run deploy web --on-success 'echo yes' --on-failure 'echo "no $DEPLOYS_PROJECT $DEPLOYS_EXIT"' >/dev/null; expect "failure keeps the status" "$?" "1"
expect "failure runs with name and status" "$(cat "$tmp/e")" "no web 1"
FAKE_RC=2 run deploy web --on-failure 'echo no' >/dev/null; expect "a wrong call runs nothing" "$(cat "$tmp/e")" ""
run deploy web --dry-run --on-success 'echo yes' >/dev/null; expect "--dry-run runs nothing" "$(cat "$tmp/e")" ""
run deploy web --on-success 'exit 7' >/dev/null; expect "a failing command does not change the status" "$?" "0"
has "and is named" "$(cat "$tmp/e")" "--on-success command exited 7"
expect "--force keeps its reason" "$(run deploy web --force 'hot fix' --on-success true)" "args: deploy web --force hot fix"
run rollback web --on-success 'echo yes' >/dev/null; expect "only with deploy" "$?" "2"
run deploy web --on-success >/dev/null; expect "the command is missing" "$?" "2"
# The real script: a wrong project never deploys; the failure command runs, and the output stays clean.
out="$(cli deploy nothing-here --on-failure 'echo FAILED-HOOK' 2>"$tmp/e")"; rc=$?
expect "real: status 1" "$rc" "1"; has "real: the command ran" "$(cat "$tmp/e")" "FAILED-HOOK"; expect "real: nothing on stdout" "$out" ""
[ "$fails" = 0 ] || exit 1

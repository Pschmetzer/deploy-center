#!/bin/bash
# Arguments that are text, not project names: logs --grep, watch --then; --only with a project/service name.
. "$(dirname "$0")/lib.sh"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; check_args logs web --grep "src/a.ts?" && check_args watch web --then "./notify.sh" && echo fine' 2>&1)"
expect "--grep and --then take any text" "$out" "fine"
DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; check_args logs "we/b"' >/dev/null 2>&1; expect "a bad project name is still refused" "$?" "1"
out="$(cli deploy-changed --only railway:shop/api 2>&1)"
case "$out" in *"Invalid name"*) fail "--only takes project/service" "$out" ;; *) ok "--only takes project/service" ;; esac
[ "$fails" = 0 ]

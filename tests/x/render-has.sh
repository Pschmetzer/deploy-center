#!/bin/bash
# render_has: a list that cannot be read again is "could not look" (2), never "no such service" (1). Stand-ins only.
. "$(dirname "$0")/lib.sh"
set +e
# $1: what a fresh read does (ok, or fail); the kept list only knows "web".
run() {
  DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    render_names() { if [ "${1:-}" = --fresh ] && [ "$MODE" = fail ]; then return 1; fi; echo "[{\"id\":\"srv-1\",\"name\":\"web\"}]"; }
    render_has "$1" >/dev/null 2>&1; echo $?' _ "$2" 2>&1
}
expect "render has: a kept name" "$(MODE=fail run x web)" 0
expect "render has: an unknown name" "$(MODE=ok run x nope)" 1
expect "render has: the fresh read fails" "$(MODE=fail run x nope)" 2
[ "$fails" -eq 0 ] && echo "All render has tests passed." || { echo "$fails failed"; exit 1; }

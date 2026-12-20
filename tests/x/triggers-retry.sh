#!/bin/bash
# triggers: a run where nearly every read failed is one "retry" row; a single failed read shows
# only when the same one failed on the run before. Stand-ins only.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

u='{"kind":"unchecked","where":"me/a","detail":"not checkable: x"}'
down="[$u,${u/me\/a/me\/b},${u/me\/a/me\/c},{\"kind\":\"workflow\",\"where\":\"me/d\",\"detail\":\"f\"}]"
expect "outage: one retry row, the real hit stays" "$(strict 'trig_shown "$1" 4 "[]" | jq -c "map(.kind)"' "$down")" '["workflow","retry"]'
expect "outage: not when most repos were read" "$(strict 'trig_outage "$1" 32 && echo yes || echo no' "$down")" "no"
one="[$u]"
expect "one failed read: hidden the first time" "$(strict 'trig_shown "$1" 30 "[]" | jq -c "map(.kind)"' "$one")" '[]'
expect "one failed read: shown when it failed the run before too" \
  "$(strict 'trig_shown "$1" 30 "[\"me/a not checkable: x\"]" | jq -c "map(.kind)"' "$one")" '["unchecked"]'
[ "$fails" -eq 0 ] && echo "All triggers retry tests passed." || { echo "$fails failed"; exit 1; }

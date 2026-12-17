#!/bin/bash
# deploys attack-mode (lib/x-attack-mode.sh), with a stand-in vercel_call.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1000000
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  vercel_call() { echo "$*" | sed "s| --input .*||" >> "$HOME/calls"; case "$*" in *--input*) cat "${@: -1}" >> "$HOME/calls"; echo >> "$HOME/calls" ;; *) echo "{\"id\":\"prj_1\"}" ;; esac; }
  x_attack_mode_main "$@"' _ "$@" 2>&1; }
posts() { grep -c "attack-mode --method POST" "$HOME/calls"; }
: > "$HOME/calls"; run shop on >/dev/null; expect "no terminal, no --yes: refused" "$?:$(posts)" "1:0"
: > "$HOME/calls"; run shop on --hours 2 --yes >/dev/null
expect "on, with an end in ms" "$(grep attackModeEnabled "$HOME/calls")" '{"projectId":"prj_1","attackModeEnabled":true,"attackModeActiveUntil":1007200000}'
: > "$HOME/calls"; run shop off --yes >/dev/null
expect "off" "$(grep attackModeEnabled "$HOME/calls")" '{"projectId":"prj_1","attackModeEnabled":false}'
: > "$HOME/calls"; DEPLOYS_READONLY=1 run shop on --yes >/dev/null; expect "observer: refused" "$(posts)" "0"
run shop >/dev/null; expect "on or off is needed" "$?" "2"
exit "$fails"

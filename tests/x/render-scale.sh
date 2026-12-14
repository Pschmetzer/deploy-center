#!/bin/bash
# deploys render-scale (lib/x-render-scale.sh), with a stand-in render_call.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  render_id_of() { echo srv-1; }
  render_call() { echo "$*" >> "$HOME/calls"; }
  x_render_scale_main "$@"' _ "$@" 2>&1; }
: > "$HOME/calls"; run api 2 >/dev/null; expect "no terminal, no --yes: refused" "$?:$(wc -l < "$HOME/calls" | tr -d ' ')" "1:0"
run api 2 --yes >/dev/null; expect "one POST" "$(cat "$HOME/calls")" 'POST /services/srv-1/scale {"numInstances":2}'
run api 0 --yes >/dev/null; expect "not zero" "$?" "2"
: > "$HOME/calls"; DEPLOYS_READONLY=1 run api 3 --yes >/dev/null; expect "observer: refused" "$(wc -l < "$HOME/calls" | tr -d ' ')" "0"
exit "$fails"

#!/bin/bash
# deploys render-job (lib/x-render-job.sh), with a stand-in render_call.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  render_id_of() { echo srv-1; }
  render_call() { echo "$*" >> "$HOME/calls"; echo "{\"id\":\"job-1\",\"status\":\"pending\"}"; }
  x_render_job_main "$@"' _ "$@" 2>&1; }
: > "$HOME/calls"; run api "npm run migrate" >/dev/null; expect "no terminal, no --yes: refused" "$?:$(wc -l < "$HOME/calls" | tr -d ' ')" "1:0"
expect "--yes starts it" "$(run api "npm run migrate" --yes)" "Job job-1: pending"
expect "one POST with the command" "$(cat "$HOME/calls")" 'POST /services/srv-1/jobs {"startCommand":"npm run migrate"}'
: > "$HOME/calls"; DEPLOYS_READONLY=1 run api x --yes >/dev/null; expect "observer: refused" "$(wc -l < "$HOME/calls" | tr -d ' ')" "0"
run api >/dev/null; expect "a command is needed" "$?" "2"
run api a b >/dev/null; expect "quoted, one argument" "$?" "2"
exit "$fails"

#!/bin/bash
# deploys maintenance (lib/x-maintenance.sh), with a stand-in render_call.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  render_id_of() { echo srv-1; }
  render_call() { echo "$*" >> "$HOME/calls"; [ "$1" != GET ] || echo "{\"serviceDetails\":{\"maintenanceMode\":{\"enabled\":false,\"uri\":\"\"}}}"; }
  x_maintenance_main "$@"' _ "$@" 2>&1; }
expect "shows the mode" "$(run web)" "web: maintenance mode is off."
: > "$HOME/calls"; run web on >/dev/null; expect "no terminal, no --yes: refused" "$?:$(grep -c PATCH "$HOME/calls")" "1:0"
run web on --url https://x.example.test/down --yes >/dev/null
expect "on with a page" "$(grep PATCH "$HOME/calls")" 'PATCH /services/srv-1 {"serviceDetails":{"maintenanceMode":{"enabled":true,"uri":"https://x.example.test/down"}}}'
: > "$HOME/calls"; run web off --yes >/dev/null
expect "off" "$(grep PATCH "$HOME/calls")" 'PATCH /services/srv-1 {"serviceDetails":{"maintenanceMode":{"enabled":false,"uri":""}}}'
# A page set in the dashboard is sent back, not wiped; --render-page drops it; unreadable: nothing is switched.
run2() { PAGE="$PAGE" bash -c 'DEPLOYS_LIB=1 . "$PWD/deploys"; render_id_of() { echo srv-1; }; require_write() { :; }; confirm_live() { :; }
  render_call() { echo "$*" >> "$HOME/calls"; [ "$1" != GET ] || echo "$PAGE"; }
  x_maintenance_main "$@"' _ "$@" 2>&1; }
: > "$HOME/calls"; PAGE='{"serviceDetails":{"maintenanceMode":{"enabled":true,"uri":"https://own.example.test"}}}' run2 web off --yes >/dev/null
expect "off keeps the page" "$(grep PATCH "$HOME/calls")" 'PATCH /services/srv-1 {"serviceDetails":{"maintenanceMode":{"enabled":false,"uri":"https://own.example.test"}}}'
: > "$HOME/calls"; PAGE='{"serviceDetails":{"maintenanceMode":{"enabled":true,"uri":"https://own.example.test"}}}' run2 web on --render-page --yes >/dev/null
expect "--render-page sends an empty uri" "$(grep PATCH "$HOME/calls")" 'PATCH /services/srv-1 {"serviceDetails":{"maintenanceMode":{"enabled":true,"uri":""}}}'
: > "$HOME/calls"; PAGE='oops' run2 web off --yes >/dev/null
expect "unreadable: nothing is switched" "$(grep -c PATCH "$HOME/calls")" 0
: > "$HOME/calls"; DEPLOYS_READONLY=1 run web on --yes >/dev/null; expect "observer: refused" "$(grep -c PATCH "$HOME/calls")" "0"
run >/dev/null; expect "a service is needed" "$?" "2"
exit "$fails"

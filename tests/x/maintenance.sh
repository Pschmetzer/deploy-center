#!/bin/bash
# deploys maintenance (lib/x-maintenance.sh), with a stand-in render_call.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  render_id_of() { echo srv-1; }
  render_call() { echo "$*" >> "$HOME/calls"; [ "$1" != GET ] || echo "{\"serviceDetails\":{\"maintenanceMode\":{\"enabled\":false,\"uri\":\"${PAGE:-}\"}}}"; [ -z "${GONE:-}" ] || return 1; }
  x_maintenance_main "$@"' _ "$@" 2>&1; }
expect "shows the mode" "$(run web)" "web: maintenance mode is off."
: > "$HOME/calls"; run web on >/dev/null; expect "no terminal, no --yes: refused" "$?:$(grep -c PATCH "$HOME/calls")" "1:0"
run web on --url https://x.example.test/down --yes >/dev/null
expect "on with a page" "$(grep PATCH "$HOME/calls")" 'PATCH /services/srv-1 {"serviceDetails":{"maintenanceMode":{"enabled":true,"uri":"https://x.example.test/down"}}}'
: > "$HOME/calls"; run web off --yes >/dev/null
expect "off" "$(grep PATCH "$HOME/calls")" 'PATCH /services/srv-1 {"serviceDetails":{"maintenanceMode":{"enabled":false,"uri":""}}}'
: > "$HOME/calls"; DEPLOYS_READONLY=1 run web on --yes >/dev/null; expect "observer: refused" "$(grep -c PATCH "$HOME/calls")" "0"
: > "$HOME/calls"; PAGE=https://x.example.test/own run web on --yes >/dev/null
expect "without --url the page stays" "$(grep PATCH "$HOME/calls")" 'PATCH /services/srv-1 {"serviceDetails":{"maintenanceMode":{"enabled":true,"uri":"https://x.example.test/own"}}}'
: > "$HOME/calls"; GONE=1 run web on --yes >/dev/null; expect "the page could not be read: nothing is switched" "$(grep -c PATCH "$HOME/calls")" "0"
run >/dev/null; expect "a service is needed" "$?" "2"
exit "$fails"

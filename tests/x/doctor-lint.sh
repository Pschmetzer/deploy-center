#!/bin/bash
# deploys doctor --text names broken settings files (lib/x-lint.sh lint_doctor_lines); --strict fails on them.
. "$(dirname "$0")/lib.sh"
C="${DEPLOYS_CONFIG:?}"; find "${C:?}" -maxdepth 1 -name '*.json' -type f -delete
expect "no settings files: no line" "$(cli doctor --text 2>/dev/null | grep -c 'settings files\|FIX  settings')" "0"
echo '{"percent":99}' > "$C/slo.json"
has "fine files: one ok line" "$(cli doctor --text 2>/dev/null)" "ok   settings files (1 checked, deploys lint)"
echo '{"deny":[{"days":["fri"],"from":"9:00"}]}' > "$C/window.json"
out="$(cli doctor --text 2>/dev/null)"
has "a broken window.json" "$out" 'FIX  settings: window.json: rule 1: "from" must be HH:MM   -> deploys lint'
expect "no ok line then" "$(printf '%s\n' "$out" | grep -c 'ok   settings files')" "0"
cli doctor --text --strict >/dev/null 2>&1; expect "--strict: exit 1" "$?" "1"
echo '{nope' > "$C/budget.json"
has "not JSON" "$(cli doctor --text 2>/dev/null)" "FIX  settings: budget.json: not valid JSON"
expect "the JSON is unchanged" "$(cli doctor 2>/dev/null | jq -r 'has("settings")')" "false"
exit "$fails"

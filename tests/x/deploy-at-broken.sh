#!/bin/bash
# deploys deploy-at with a damaged deploy-at.json: nothing is read as "no plans", nothing is overwritten, the job stays on, and
# the user is told once. Fakes only.
. "$(dirname "$0")/lib.sh"
set +e
f="$DEPLOYS_CONFIG/deploy-at.json"
notes="$tmp/notes"; : > "$notes"
export DEPLOYS_NOTIFY_CMD="cat >> '$notes'"
printf '[{"at": 1, "name": "shop"' > "$f"   # cut off
before="$(cat "$f")"

out="$(cli deploy-at list 2>&1)"; rc=$?
expect "list: a damaged file is an error" "$rc" 1
has "list: says damaged" "$out" "damaged JSON"
case "$out" in *"No deploy is planned"*) fail "list: no empty answer" "$out" ;; *) ok "list: no empty answer" ;; esac

cli deploy-at cancel shop >/dev/null 2>&1; expect "cancel: refused" "$?" 1
expect "the file is untouched after list and cancel" "$(cat "$f")" "$before"

out="$(cli deploy-at tick 2>&1)"; rc=$?
expect "tick: a damaged file ends it with an error" "$rc" 1
has "tick: says damaged" "$out" "damaged JSON"
has "tick: the job stays on" "$out" "the job stays on"
expect "tick: told once" "$(grep -c 'cannot be read' "$notes")" 1
cli deploy-at tick >/dev/null 2>&1
expect "tick again: not told again" "$(grep -c 'cannot be read' "$notes")" 1
expect "the file is untouched after ticks" "$(cat "$f")" "$before"

# not an array: also damaged
printf '{"at":1}' > "$f"; cli deploy-at list >/dev/null 2>&1; expect "an object is no list" "$?" 1

# a healthy file works again, and the marker goes
printf '[]' > "$f"; out="$(cli deploy-at list 2>&1)"; expect "healthy empty list" "$out" "No deploy is planned."
cli deploy-at tick >/dev/null 2>&1; expect "tick on a healthy file" "$?" 0
[ ! -e "$f.broken" ] && ok "marker removed" || fail "marker removed" "$f.broken is still there"
exit "$fails"

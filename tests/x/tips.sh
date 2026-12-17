#!/bin/bash
# deploys tips (lib/x-tips.sh): one hint per call on what this Mac has not used yet.
. "$(dirname "$0")/lib.sh"
first="$(cli tips)"
has "a hint" "$first" "Tip: "
has "with its command" "$first" "deploys freeze add fri 15:00"
has "the count" "$first" "hints for what this Mac does not use yet"
second="$(cli tips)"
[ "$first" != "$second" ] && ok "the next call shows the next hint" || fail "the next call shows the next hint" "same"
expect "the shown ones are kept by name" "$(head -n 2 "$DEPLOYS_CONFIG/tips-shown" | paste -sd ' ' -)" "window rules"
all="$(cli tips --json)"
has "--json: window is open" "$(jq -r '.[].name' <<<"$all")" "window"
# a feature in use is no hint any more
echo '{"deny":[{"days":["fri"],"from":"15:00"}]}' > "$DEPLOYS_CONFIG/window.json"
case "$(cli tips --all)" in *"freeze add"*) fail "window.json in use: no hint" "still there" ;; *) ok "window.json in use: no hint" ;; esac
echo '[]' > "$DEPLOYS_CONFIG/ignored.json"
has "an empty list counts as not used" "$(cli tips --json | jq -r '.[].name')" "ignore"
printf '{"at":"2026-12-01T10:00:00Z","platform":"Vercel","name":"shop","result":"rollback","detail":"Rolled back"}\n' > "$DEPLOYS_JOURNAL"
case "$(cli tips --json | jq -r '.[].name')" in *rollback*) fail "a rollback in the journal: no hint" "still there" ;; *) ok "a rollback in the journal: no hint" ;; esac
# every hint names a command that exists
n="$(cli tips --json | jq length)"; rm -f "$DEPLOYS_CONFIG/tips-shown"
for _ in $(seq 1 "$n"); do cli tips >/dev/null; done
expect "a whole turn shows each open hint once" "$(sort -u "$DEPLOYS_CONFIG/tips-shown" | wc -l | tr -d ' ')" "$n"
cli tips >/dev/null
expect "then the turn starts again" "$(wc -l < "$DEPLOYS_CONFIG/tips-shown" | tr -d ' ')" "1"
bad=""; help="$(bash ./deploys help 2>/dev/null)"; more="$(cli more 2>/dev/null)"
while IFS= read -r c; do
  w="$(printf '%s' "$c" | awk '{print $2}')"
  grep -qE "^  deploys $w( |$)" <<<"$help" || grep -qE "^  $w " <<<"$more" || bad="$bad $w"
done < <(cli tips --json | jq -r '.[].command')
expect "every hint names a known command" "$bad" ""
cli tips --bad >/dev/null 2>&1; expect "unknown option: exit 2" "$?" "2"
has "listed in more" "$(cli more)" "tips"
exit "$fails"

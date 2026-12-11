#!/bin/bash
# deploys settings diff (lib/x-settings.sh): field by field, what an import of a file would change.
. "$(dirname "$0")/lib.sh"
echo '{"monthlyUsd":25,"strict":false}' > "$DEPLOYS_CONFIG/budget.json"
echo '{"groups":{"web":["a","b"]}}' > "$DEPLOYS_CONFIG/groups.json"
echo '["old"]' > "$DEPLOYS_CONFIG/ignored.json"
doc="$tmp/s.json"; cli settings export --out "$doc" >/dev/null 2>&1
has "the same: no difference" "$(cli settings diff "$doc")" "No difference"
echo '{"monthlyUsd":50,"strict":false}' > "$DEPLOYS_CONFIG/budget.json"
echo '{"groups":{"web":["a"],"api":["c"]}}' > "$DEPLOYS_CONFIG/groups.json"
rm "$DEPLOYS_CONFIG/ignored.json"
echo '{"deny":[]}' > "$DEPLOYS_CONFIG/window.json"
j="$(cli settings diff "$doc" --json)"
expect "a changed value" "$(jq -c '.[] | select(.file == "budget.json") | [.path, .here, .there, .kind]' <<<"$j")" '[".monthlyUsd",50,25,"changed"]'
expect "an entry only here goes" "$(jq -c '[.[] | select(.file == "groups.json" and .kind == "removed") | .path]' <<<"$j")" '[".groups.api[0]"]'
expect "an entry only in the file comes" "$(jq -c '[.[] | select(.file == "groups.json" and .kind == "added") | .path]' <<<"$j")" '[".groups.web[1]"]'
expect "a file missing here comes whole" "$(jq -c '[.[] | select(.file == "ignored.json") | [.path, .kind]]' <<<"$j")" '[["[0]","added"]]'
expect "a file the export lacks is left alone by an import, so not named" "$(jq -c '[.[] | select(.file == "window.json")] | length' <<<"$j")" "0"
t="$(cli settings diff "$doc")"
has "text: changed" "$t" "~ .monthlyUsd: 50 -> 25"
has "text: removed" "$t" '- .groups.api[0]: "c"'
has "text: added" "$t" '+ [0]: "old"'
# the diff matches what the import then does
cli settings import "$doc" --yes >/dev/null
has "after the import: no difference" "$(cli settings diff "$doc")" "No difference"
echo '{}' > "$tmp/no.json"; cli settings diff "$tmp/no.json" >/dev/null 2>&1; expect "a foreign file: exit 1" "$?" "1"
cli settings diff >/dev/null 2>&1; expect "no file: exit 2" "$?" "2"
exit "$fails"

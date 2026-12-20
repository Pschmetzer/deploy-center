#!/bin/bash
# deploys i18n-check (lib/x-i18n-check.sh): language files in a folder of the test. No network.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/m" "$tmp/ok" "$tmp/one"
echo '{"title":"Hi","nav":{"home":"Home","about":"About","x":"X"},"empty":"text"}' > "$tmp/m/en.json"
echo '{"title":"Hallo","nav":{"home":"Start"},"empty":""}' > "$tmp/m/de.json"
echo '{"title":"Salut","nav":{"home":"Accueil","about":"A propos","x":"X"},"empty":"texte"}' > "$tmp/m/fr.json"
echo '{"a":"1"}' > "$tmp/ok/en.json"; echo '{"a":"eins"}' > "$tmp/ok/de.json"
echo '{"a":"1"}' > "$tmp/one/en.json"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; json="$1"; shift; x_i18n_check_main "$@"' _ "$@"; }
j="$(run 1 "$tmp/m")"; rc=$?
expect "base is the language with most keys" "$(jq -r '.folders[0].base' <<<"$j")" "en"
expect "missing in de, empty counts, dotted" "$(jq -c '.folders[0].languages[] | select(.lang == "de") | .missing' <<<"$j")" '["empty","nav.about","nav.x"]'
expect "fr is complete" "$(jq -c '.folders[0].languages[] | select(.lang == "fr") | .missing' <<<"$j")" '[]'
expect "total" "$(jq .missing <<<"$j")" "3"
expect "exit 1 when keys are missing" "$rc" "1"
expect "--exit-zero" "$(run 1 "$tmp/m" --exit-zero >/dev/null; echo $?)" "0"
expect "--base de: en lacks nothing, fr has extra" "$(run 1 "$tmp/m" --base de | jq -c '[.folders[0].base, (.folders[0].languages[] | select(.lang == "en") | .missing)]')" '["de",[]]'
run 0 "$tmp/ok" >/dev/null; expect "complete folder: exit 0" "$?" "0"
has "text: lists the keys" "$(run 0 "$tmp/m")" "    nav.about"
has "text: complete" "$(run 0 "$tmp/m")" "fr  complete (5 keys)"
run 1 "$tmp/one" >/dev/null 2>&1; expect "one language file only" "$?" "1"
run 1 "$tmp/nosuch" >/dev/null 2>&1; expect "no such folder" "$?" "1"
run 1 >/dev/null 2>&1; expect "no folder given" "$?" "2"
exit "$fails"

#!/bin/bash
# deploys plain (lib/x-plain.sh): the state in short sentences, from a made-up `deploys now`.
. "$(dirname "$0")/lib.sh"
set +e
printf '#!/bin/bash\ncat "$NOW"\n' > "$tmp/self"; chmod +x "$tmp/self"; export NOW="$tmp/now.json"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; x_plain_main "$@"' _ "$tmp/self" "$@"; }
st() { jq -n --argjson w "$1" --argjson f "$2" --argjson ok "$3" --argjson k "$4" '{complete:$ok, waiting:{projects:($w | length), commits:9, names:$w}, failing:{projects:($f | length), known:$k, names:$f}}' > "$NOW"; }
unset LC_ALL LC_MESSAGES; export LANG=en_US.UTF-8
st '["web","api","blog","docs"]' '[]' true true
expect "waiting, English" "$(run)" "4 pages have new changes that are not online yet: web, api, blog and more.
Next: look at the list, then put it online. (deploys deploy-changed)"
has "waiting, German" "$(run --lang de)" "4 Seiten haben neue Änderungen, die noch nicht online sind: web, api, blog und weitere."
has "the shell's language" "$(LANG=de_DE.UTF-8 run)" "Als Nächstes:"
st '["web"]' '["api"]' true true
has "a failure comes first" "$(run)" "Next: look at what went wrong. (deploys why api)"
has "singular" "$(run --lang de)" "1 Seite hat neue Änderungen"
st '[]' '["acme/shop#12"]' true true; has "a pull request that did not merge: the list, why takes projects only" "$(run)" "(deploys failing)"
st '[]' '[]' true true; expect "all fine" "$(run)" "Everything new is online."
st '[]' '[]' false true; o="$(run)"; expect "not everything read: exit 1" "$?" 1
expect "and it does not say all is online" "$(grep -c 'Everything new' <<<"$o"):$(grep -c 'Not everything could be checked' <<<"$o")" 0:1
run --lang fr >/dev/null 2>&1; expect "--lang fr: exit 2" "$?" 2
[ "$fails" = 0 ]

#!/bin/bash
# deploys vacation: observer mode, silence and a stand-in; the end never turns the safeguard off.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
away_from_midnight 30
T="$(date +%F)"
has "not away" "$(cli vacation)" "Not away."
cli vacation start >/dev/null 2>&1; expect "a day is needed" "$?" 2
cli vacation start --until 2020-01-01 >/dev/null 2>&1; expect "a past day is refused" "$?" 2
cli vacation start --until "$T" --owner team-web >/dev/null 2>&1; expect "an owner needs a deputy" "$?:$([ -e "$DEPLOYS_CONFIG/readonly" ] && echo on)" "2:"
has "start" "$(cli vacation start --until "$T" --owner team-web --deputy sam)" "Away until $T: observer mode is on"
expect "the last day still counts, observer mode is on" "$(cli vacation --json | jq -c '[.on, .until == $t, .observer]' --arg t "$T")" '[true,true,true]'
expect "the stand-in is noted" "$(jq -r '.deputies["team-web"].deputy' "$DEPLOYS_CONFIG/deputies.json")" sam
mkdir "$tmp/fx"; echo '[{"name":"work","loggedIn":false}]' > "$tmp/fx/accounts.json"; echo '{}' > "$tmp/fx/waiting.json"
printf '#!/bin/bash\ncat >> "%s"\n' "$tmp/said" > "$tmp/say"; chmod +x "$tmp/say"
chk() { DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD="$tmp/say" DEPLOYS_NOTIFY_FIXTURE="$tmp/fx" cli notify check; }
has "no reminders while away" "$(chk)" "Away until $T"; expect "nothing was sent" "$(cat "$tmp/said" 2>/dev/null)" ""
out="$(cli vacation end)"; has "end says how to leave observer mode" "$out" "deploys readonly off"
expect "and does not turn it off itself" "$(cli readonly --json | jq .readonly)" true
rm "$DEPLOYS_CONFIG/readonly"; chk >/dev/null; has "after it the notice comes" "$(cat "$tmp/said")" "Claude account work is signed out"
[ "$fails" = 0 ]

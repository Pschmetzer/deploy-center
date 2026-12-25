#!/bin/bash
# hooks.d: on-rollback, on-freeze, sha256sums (lib/risk.sh); http_call: retries, time per try, one wait for all callers of a
# host (lib/http.sh); cost_day: days that are over are kept; journal_add: entries written at the same moment. No network.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
h="$CONFIG_DIR/hooks.d"; mkdir -p "$h"; chmod 700 "$h"
for k in pre-deploy on-rollback on-freeze; do printf '#!/bin/bash\necho "$DEPLOYS_HOOK $DEPLOYS_PLATFORM/$DEPLOYS_PROJECT $DEPLOYS_STATE" >> "%s"\n' "$tmp/ran" > "$h/$k-log"; done
chmod 700 "$h"/*
ran() { cat "$tmp/ran" 2>/dev/null; rm -f "$tmp/ran"; }

freeze_write add '["sat"]' 00:00 24:00 "weekend" >/dev/null 2>&1; expect "on-freeze: after a new closed time" "$(ran)" "on-freeze / add"
freeze_write add '["sat"]' 00:00 24:00 "weekend" >/dev/null 2>&1; expect "on-freeze: not when nothing changed" "$(ran)" ""
fake_rollback() { [ "$1" != bad ] || return 1; echo '{}'; }
export -f fake_rollback
# provider_cmd stands behind the line where a sourced deploys returns: taken from the file.
CONTRACT_VERBS=" rollback "
eval "$(sed -n '/^provider_cmd() {/,/^}/p' deploys)"
roll() { ( is_provider() { return 0; }; is_enabled() { return 0; }; meta_str() { echo "$2"; }; resolve_service() { SVC_ID="$3"; }; journal_cli() { :; }; cli_say() { :; }; rolledback_remember() { :; }; provider_rb_words() { :; }
  provider_cmd fake rollback "$1" --yes ) >/dev/null 2>&1; }

roll web; expect "on-rollback: after a rollback" "$(ran)" "on-rollback fake/web rolledback"
roll bad; expect "on-rollback: not after one that failed" "$(ran)" ""

( cd "$h" && sha256sum pre-* on-* > sha256sums 2>/dev/null || shasum -a 256 pre-* on-* > sha256sums )
hook_run pre-deploy vercel web abc 2>/dev/null; expect "sha256sums: a listed hook runs" "$?:$(ran)" "0:pre-deploy vercel/web "
echo '# changed' >> "$h/pre-deploy-log"
hook_run pre-deploy vercel web abc 2>/dev/null; expect "sha256sums: a changed pre-deploy hook stops the start" "$?:$(ran)" "1:"
echo '# changed' >> "$h/on-freeze-log"
hook_run on-freeze "" "" "" add 2>/dev/null; expect "sha256sums: another changed hook is only left out" "$?:$(ran)" "0:"
chmod 666 "$h/sha256sums"; hook_run on-rollback vercel web "" rolledback 2>/dev/null; expect "sha256sums: a list anyone can write proves nothing" "$(ran)" ""
rm -f "$h/sha256sums"; chmod 720 "$h/on-rollback-log"
has "a hook its group can write to is not run" "$(hook_run on-rollback vercel web 2>&1)" "is writable by its group"
expect "and did not run" "$(ran)" ""

# --- http_call -------------------------------------------------------------------------------------------------------
sleep() { echo "sleep $1" >> "$tmp/http"; }
curl() { local a prev="" hf=""; for a in "$@"; do [ "$prev" != -D ] || hf="$a"; [ "$prev" != --max-time ] || mt="$a"; prev="$a"; done; cat >/dev/null
  echo "curl $mt" >> "$tmp/http"; printf 'HTTP/1.1 %s\r\nRetry-After: 20\r\n\r\n' "$HC" > "$hf"; printf 'x\n%s' "$HC"; }
call() { : > "$tmp/http"; ( HTTP_AUTH="Authorization: Bearer x"; http_call X GET "https://api.x.example/v1/a" ) >/dev/null 2>&1; }
tries() { grep -c '^curl' "$tmp/http"; }
HC=503; call; expect "three tries by default" "$(tries)" "3"
DEPLOYS_RETRIES=0 call; expect "DEPLOYS_RETRIES=0: one try" "$(tries)" "1"
DEPLOYS_RETRIES=x DEPLOYS_HTTP_TIMEOUT=0 call; expect "values that are none: the defaults" "$(tries):$(sed -n 1p "$tmp/http")" "3:curl 60"
DEPLOYS_HTTP_TIMEOUT=25 call; expect "DEPLOYS_HTTP_TIMEOUT: per try" "$(sed -n 1p "$tmp/http")" "curl 25"
HC=429; call; HC=200; call
w="$(sed -n 1p "$tmp/http")"; case "$w" in "sleep 1"[5-9]|"sleep 20") ok "the next call waits out the rate limit of the last one" ;; *) fail "the next call waits out the rate limit of the last one" "$w" ;; esac
expect "only the time is kept" "$(tr -d '0-9\n' < "$CONFIG_DIR/backoff/api.x.example")" ""
echo 99999999999 > "$CONFIG_DIR/backoff/api.x.example"; call; expect "a time far away is no wait" "$(sed -n 1p "$tmp/http" | cut -c1-4)" "curl"
unset -f sleep curl

# --- cost_day --------------------------------------------------------------------------------------------------------
vercel_cli() { echo x >> "$tmp/bill"; echo '{"BilledCost":2,"ServiceName":"Build Minutes","Tags":{"ProjectName":"web"}}'; }
days() { rm -rf "$tmp/c"; mkdir "$tmp/c"; : > "$tmp/bill"; cost_day "$(days_ago "$1")" "$(days_ago $(($1 - 1)))" "$2" "$tmp/c"; echo "$(wc -l < "$tmp/bill" | tr -d ' '):$(jq .total "$tmp/c"/*.json)"; }
days 9 team_1 >/dev/null; expect "cost_day: a day long over is read once" "$(days 9 team_1)" "0:2"
expect "cost_day: another team is asked for" "$(days 9 team_2)" "1:2"
days 1 team_1 >/dev/null; expect "cost_day: yesterday is read again" "$(days 1 team_1)" "1:2"

# --- the journal's chain ---------------------------------------------------------------------------------------------
for i in 1 2 3 4 5 6; do journal_add vercel "p$i" started "at the same moment" 2>/dev/null & done; wait
jf="$(journal_file)"
expect "journal: all entries of the same moment are there" "$(jq -r .name "$jf" | sort | tr '\n' ' ')" "p1 p2 p3 p4 p5 p6 "
cli journal verify >/dev/null 2>&1; expect "journal: and the chain holds" "$?" "0"
exit "$fails"

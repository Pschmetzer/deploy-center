#!/bin/bash
# deploys verify --notify pagerduty (lib/verify.sh): what is sent, when, and that the key is never an argument. Fake curl.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_LIB=1
# shellcheck source=../../deploys
. ./deploys
set +e
export ARGS="$tmp/args" SENT="$tmp/sent"; mkdir -p "$tmp/bin"
resolve() { export PLAT=vercel PID=id-x PNAME=x; }
safe_arg() { :; }; team_on() { return 1; }; journal_add() { :; }; site_url_of() { echo "https://user:pw@site.example.test/?token=abc"; }
meta_flag() { return 1; }; meta_str() { echo Fake; }
SELF="$tmp/self"; printf '#!/bin/bash\nexit "${WATCH_RC:-0}"\n' > "$SELF"; chmod +x "$SELF"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
echo "curl $*" >> "$ARGS"
o=""; p=""; d=""; for a in "$@"; do [ "$p" = -o ] && o="$a"; [ "$p" = --data-binary ] && d="${a#@}"; p="$a"; done
case " $* " in
  *" -X POST "*) cat >/dev/null; cat "$d" >> "$SENT"; echo >> "$SENT"; printf '202 1 '; exit "${PD_RC:-0}" ;;
  *" --help "*) exit 0 ;;
esac
[ -z "$o" ] || [ "$o" = /dev/null ] || printf 'hello' > "$o"
printf '%s' "${CODE:-200}"
C
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/security"
chmod +x "$tmp/bin/curl" "$tmp/bin/security"
PATH="$tmp/bin:$PATH"
export DEPLOYS_PAGERDUTY_KEY=abcdefghij0123456789abcdefghij01
vm() { : > "$ARGS"; : > "$SENT"; ( verify_main verify x --tries 1 "$@" ) >"$tmp/out" 2>"$tmp/err"; echo "$?"; }

expect "healthy without --notify sends nothing" "$(vm --no-rollback) $(wc -c < "$SENT" | tr -d ' ')" "0 0"
expect "healthy resolves" "$(vm --no-rollback --notify pagerduty)" "0"
expect "the resolve event" "$(jq -c '[.event_action, .dedup_key, .payload]' "$SENT")" '["resolve","deploy-center/x",null]'
expect "failed: exit unchanged" "$(CODE=503 vm --no-rollback --notify pagerduty)" "2"
expect "the trigger event" "$(jq -c '[.event_action, .dedup_key, .payload.severity, .routing_key]' "$SENT")" \
  "[\"trigger\",\"deploy-center/x\",\"error\",\"$DEPLOYS_PAGERDUTY_KEY\"]"
expect "no password or query of the address" "$(jq -r .payload.summary "$SENT")" "x fails its check (503 from https://site.example.test/)"
case "$(cat "$ARGS")" in *"$DEPLOYS_PAGERDUTY_KEY"*) fail "key not an argument" "it is" ;; *) ok "key not an argument" ;; esac
expect "where no rollback is possible: told once" "$(CODE=503 vm --notify pagerduty) $(grep -c trigger "$SENT")" "2 1"
expect "a send that fails keeps the exit code" "$(PD_RC=22 CODE=503 vm --no-rollback --notify pagerduty)" "2"
has "and says so" "$(cat "$tmp/err")" "PagerDuty was not told"
json=1; CODE=503 vm --no-rollback --notify pagerduty >/dev/null; expect "--json stays JSON" "$(jq -c .healthy "$tmp/out")" "false"; json=0
expect "nothing checked sends nothing" "$(WATCH_RC=1 vm --notify pagerduty) $(wc -c < "$SENT" | tr -d ' ')" "3 0"
expect "no key: exit 3 before anything" "$(DEPLOYS_PAGERDUTY_KEY='' vm --notify pagerduty)" "3"
has "names the variable" "$(cat "$tmp/err")" "DEPLOYS_PAGERDUTY_KEY"
expect "a key on the command line is refused" "$(vm --notify pagerduty:SECRETSECRETSECRETSECRET)" "3"
case "$(cat "$tmp/err")" in *SECRETSECRET*) fail "the key is not echoed" "it is" ;; *) ok "the key is not echoed" ;; esac
exit "$fails"

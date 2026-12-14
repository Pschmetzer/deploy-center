#!/bin/bash
# deploys verify (lib/verify.sh): what it keeps of an answer, the certificate check's address, and the reason when
# nothing was checked. Fake curl and openssl; no network.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_LIB=1
# shellcheck source=../../deploys
. ./deploys
set +e
export ARGS="$tmp/args"; mkdir -p "$tmp/bin"
resolve() { export PLAT=vercel PID=id-x PNAME=x; }
safe_arg() { :; }; team_on() { return 1; }; journal_add() { :; }; site_url_of() { echo "$SITE_URL"; }
export SITE_URL="https://site.example.test"
SELF="$tmp/self"; printf '#!/bin/bash\nexit "${WATCH_RC:-0}"\n' > "$SELF"; chmod +x "$SELF"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
echo "curl $*" >> "$ARGS"
o=""; p=""; for a in "$@"; do [ "$p" = -o ] && o="$a"; p="$a"; done
[ -z "$o" ] || [ "$o" = /dev/null ] || { if [ -n "${BODY:-}" ]; then cp "$BODY" "$o"; else printf 'hello world' > "$o"; fi; }
printf '%s' "${CODE:-200}"; exit "${CURL_RC:-0}"
C
cat > "$tmp/bin/openssl" <<'O'
#!/bin/bash
[ "$1" != s_client ] || echo "openssl $*" >> "$ARGS"
cat >/dev/null 2>&1
O
chmod +x "$tmp/bin/curl" "$tmp/bin/openssl"
PATH="$tmp/bin:$PATH"
vm() { : > "$ARGS"; ( verify_main verify x --tries 1 --no-rollback "$@" ) >"$tmp/out" 2>"$tmp/err"; echo "$?"; }

expect "healthy" "$(vm)" "0"
has "the body is not kept without --match" "$(cat "$ARGS")" "-o /dev/null"
expect "--match" "$(vm --match hello)" "0"
has "--match keeps at most 10 MB" "$(cat "$ARGS")" "--max-filesize 10485760"
expect "too big for --match, text not in what was read" "$(CURL_RC=63 vm --match nothere)" "2"
has "and says so" "$(cat "$tmp/err")" "over 10 MB"
expect "a 404 without --path is healthy" "$(CODE=404 vm)" "0"
has "with a note" "$(cat "$tmp/err")" "answers 404"
expect "a 404 with --path fails" "$(CODE=404 vm --path /health)" "2"
case "$(cat "$tmp/err")" in *"address may be wrong"*) fail "no note with --path" "noted" ;; *) ok "no note with --path" ;; esac
vm --tries 2 --every 0 >/dev/null; has "--every 0 with several tries is noted" "$(cat "$tmp/err")" "no pause"

while read -r url want; do
  SITE_URL="$url" vm --cert-days 7 >/dev/null
  expect "cert: $url" "$(sed -n 's/^openssl s_client //p' "$ARGS")" "$want"
done <<'URLS'
https://site.example.test -connect site.example.test:443 -servername site.example.test
https://site.example.test:8443/x -connect site.example.test:8443 -servername site.example.test
https://[::1]:8443/x -connect [::1]:8443
https://[2001:db8::1] -connect [2001:db8::1]:443
https://127.0.0.1:8443 -connect 127.0.0.1:8443
URLS

for pair in 4:watch-timeout 3:unreachable 1:not-live; do
  expect "watch exit ${pair%:*}: verify still exits 3" "$(WATCH_RC=${pair%:*} json=1 vm)" "3"
  expect "--json names ${pair#*:}" "$(jq -c '[.checked, .reason, .healthy, .rolledBack]' "$tmp/out")" "[false,\"${pair#*:}\",null,false]"
done
expect "no address" "$(SITE_URL="" json=1 vm) $(jq -r .reason "$tmp/out")" "3 no-address"
WATCH_RC=1 vm >/dev/null; expect "without --json nothing on stdout" "$(cat "$tmp/out")" ""
# A big answer with the text near the top: found (head | grep -q ended head with SIGPIPE, read as "not found").
{ echo "OK-MARKER"; head -c 900000 /dev/zero | tr '\0' 'y' | fold -w 100; } > "$tmp/big"
expect "--match in a big answer" "$(BODY="$tmp/big" vm --match OK-MARKER)" "0"
expect "--not-contains in a big answer" "$(BODY="$tmp/big" vm --not-contains OK-MARKER)" "2"
exit "$fails"

#!/bin/bash
# A platform that cannot be read is never an all-clear: the extra checks name it and end 1 (lib/x-probe.sh).
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst" "$tmp/bin"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { echo "Error: HTTP 500" >&2; return 1; }
fake_has() { return 1; }
P
# dig too: dns-check needs it to be there (no Linux container has to have it), and no test asks a real resolver.
for t in gh curl security dig; do printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/$t"; chmod +x "$tmp/bin/$t"; done
export PATH="$tmp/bin:$PATH"
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { bash "$inst/deploys" "$@" 2>"$tmp/err"; }
for cmd in bot-prs vulns seo-check access-check site-check repo-check stale-branches; do
  out="$(c "$cmd" --json)"; rc=$?
  expect "$cmd: exit 1" "$rc" "1"
  has "$cmd: the platform is named" "$(cat "$tmp/err")" "could not read fake"
  expect "$cmd: still JSON" "$(jq -r type <<<"$out")" "object"
done
c vulns --json --exit-zero >/dev/null; expect "--exit-zero: exit 0" "$?" "0"
has "--exit-zero: still named" "$(cat "$tmp/err")" "could not read fake"
expect "--exit-zero: the JSON says it" "$(c vulns --json --exit-zero | jq .incomplete)" "true"
expect "--exit-zero: nested checks too" "$(c site-check --json --exit-zero | jq .incomplete)" "true"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
expect "all read: no mark" "$(c vulns --json --exit-zero | jq 'has("incomplete")')" "false"
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
for cmd in repo-access org-hygiene; do
  c "$cmd" >/dev/null; expect "$cmd: exit 1" "$?" "1"
  has "$cmd: says why, not silent" "$(cat "$tmp/err")" "could not read fake"
done
out="$(c share --json)"; expect "share: not complete" "$(jq .complete <<<"$out")" "false"
has "share text: no all live" "$(c share)" "Waiting: could not be read"
out="$(c hygiene --online --json)"; expect "hygiene: branches not looked at" "$(jq '.sections[] | select(.id == "branches") | .looked' <<<"$out")" "false"
c brief some-app --json >/dev/null; expect "brief: repo not found, not all read" "$?" "1"
has "brief: the platform is named" "$(cat "$tmp/err")" "could not read fake"
exit "$fails"

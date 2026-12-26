#!/bin/bash
# Round 69 (docs/IDEEN-69.md): the main script (certs, autofix state, the auto-deploy lock, triggers) and lib leftovers.
# Stand-ins only; nothing is deployed, pushed or switched.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# cert_days_left: a certificate that expired an hour ago is -1 day, not 0 ("expires soon").
# at_utc <epoch> <format>: GNU date -d or BSD date -r (the same portable form as the other tests/x files).
at_utc() { date -u -d "@$1" "$2" 2>/dev/null || date -u -r "$1" "$2"; }
mkdir -p "$tmp/bin"
# The stand-in reads its input, as openssl does: one that ends at once can break the pipe that feeds it.
printf '#!/bin/sh\ncat >/dev/null\n[ "$1" = x509 ] && echo "notAfter=$END"\nexit 0\n' > "$tmp/bin/openssl"; chmod +x "$tmp/bin/openssl"
end="$(LC_ALL=C at_utc "$(( $(date +%s) - 3600 ))" '+%b %e %T %Y GMT')"
expect "cert: expired an hour ago" "$(END="$end" PATH="$tmp/bin:$PATH" strict 'cert_days_left example.invalid')" "-1"
end="$(LC_ALL=C at_utc "$(( $(date +%s) + 86400 * 3 + 3600 ))" '+%b %e %T %Y GMT')"
expect "cert: three days left" "$(END="$end" PATH="$tmp/bin:$PATH" strict 'cert_days_left example.invalid')" "3"

# autofix: a damaged state file is named, not a raw jq error (and sync no longer reports success).
printf '{"fires":[{"deployId":"d1","at":1' > "$DEPLOYS_CONFIG/autofix.json"
o="$(strict 'AUTOFIX_STATE="$1"; af_state' "$DEPLOYS_CONFIG/autofix.json" 2>&1)"; rc=$?
expect "autofix: a damaged state is an error" "$rc" "1"
has "autofix: and names the file" "$o" "autofix.json is damaged"
expect "autofix: no state is no fires" "$(strict 'AUTOFIX_STATE="$1"; af_state' "$tmp/none.json")" '{"fires":[]}'
rm -f "$DEPLOYS_CONFIG/autofix.json"

# autodeploy allow / revoke: a damaged allow file does not leave the lock behind.
printf '{"render:*": 12' > "$DEPLOYS_CONFIG/autodeploy-allow.json"
strict 'ad_scope() { printf "render:web\trender\tweb\n"; }; revoke_main render web' >/dev/null 2>&1
expect "revoke: a damaged allow file ends it" "$?" "1"
expect "revoke: and the lock is free" "$([ -e "$DEPLOYS_CONFIG/locks/autodeploy/owner" ] && echo held || echo free)" "free"
rm -f "$DEPLOYS_CONFIG/autodeploy-allow.json"

# triggers: a Vercel read that fails is "unchecked", not an empty report.
o="$(strict 'is_enabled() { [ "$1" = vercel ]; }; provider_on() { return 1; }; vercel_call() { return 1; }; { if is_enabled vercel; then vercel_call x \
  | trig_vercel_rows "" || echo "{\"kind\":\"unchecked\",\"where\":\"vercel\"}"; fi; echo "{\"kind\":\"next\"}"; } | jq -sc "map(.kind)"' 2>/dev/null)"
expect "triggers: the rest still runs" "$o" '["unchecked","next"]'
has "triggers: and the CLI's own read says so" "$(strict '. lib/autofix.sh; vercel_call() { return 1; }; trig_vercel 0 ""' 2>/dev/null)" '"kind":"unchecked","where":"vercel"'

# scan: a repo with many untracked files after its test file still has new tests (grep -q ended git's pipe: 141).
git init -q "$tmp/scanrepo"; mkdir -p "$tmp/scanrepo/__tests__" "$tmp/scanrepo/out"; : > "$tmp/scanrepo/__tests__/a.test.js"
i=0; while [ $i -lt 4000 ]; do : > "$tmp/scanrepo/out/generated-output-file-number-$i.txt"; i=$((i+1)); done
o="$(cd "$tmp/scanrepo" && bash -c 'set -o pipefail; git ls-files -z --others --exclude-standard | grep -zcE "(^|/)(tests?|__tests__|spec)/" >/dev/null && echo found || echo none')"
expect "scan: the new test is found" "$o" "found"
printf '## Fixed\n' > "$tmp/report.md"
expect "scan: the CLI's own list reads it all before it filters" "$(strict '. lib/scan.sh; sc_new_files "$1" "$2"' "$tmp/scanrepo" "$tmp/report.md" 2>&1)" "__tests__/a.test.js"

# autofix local: a project name with a space makes a branch git takes.
fb="claude/autofix-$(printf '%s' "my web app" | tr -c 'A-Za-z0-9._-' '-')-abc1234"
expect "autofix: the branch name" "$fb" "claude/autofix-my-web-app-abc1234"
git check-ref-format "refs/heads/$fb"; expect "autofix: git takes it" "$?" "0"
has "autofix: the script makes it so" "$(grep -c "tr -c 'A-Za-z0-9._-' '-'" lib/autofixlocal.sh)" "1"

[ "$fails" -eq 0 ] && echo "All round 69 tests passed." || { echo "$fails failed"; exit 1; }

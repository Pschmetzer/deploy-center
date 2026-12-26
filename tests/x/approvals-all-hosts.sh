#!/bin/bash
# The shared rules (approvals, observer by role) hold on every host, not only on Vercel and Render: deploy, deploy-changed
# and `deploys <host> deploy`. A made-up host in a copy of the program: nothing is started for real.
# Run: bash tests/x/approvals-all-hosts.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$tmp/bin"; export PATH="$tmp/bin:$PATH" OK=""
head="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
# gh: a pull request behind the newest commit; $OK = 1 gives it an approval by somebody else.
cat > "$tmp/bin/gh" <<GH
#!/bin/bash
for a in "\$@"; do case "\$a" in user|repos/*) path="\$a" ;; esac; done
q=""; prev=""; for a in "\$@"; do case "\$prev" in --jq|-q) q="\$a" ;; esac; prev="\$a"; done
out() { if [ -n "\$q" ]; then jq -r "\$q"; else cat; fi; }
case "\${path:-\$*}" in
  auth*) exit 0 ;;
  user) echo '{"login":"dev-one"}' | out ;;
  */contents/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  */check-runs*) echo '{"check_runs":[]}' | out ;;
  */status*) echo '{"state":"success","statuses":[]}' | out ;;
  */pulls/7/reviews*) if [ -n "\$OK" ]; then echo '[{"user":{"login":"dev-two"},"state":"APPROVED","author_association":"MEMBER","commit_id":"$head","submitted_at":"2026-01-01T00:00:00Z"}]'; else echo '[]'; fi | out ;;
  */commits/*/pulls*) echo '[{"number":7,"user":{"login":"dev-one"},"head":{"sha":"$head"},"merged_at":"2026-01-01T00:00:00Z","labels":[]}]' | out ;;
  */pulls/7*) echo '{"number":7,"user":{"login":"dev-one"},"head":{"sha":"$head"},"labels":[]}' | out ;;
  */commits/*) echo '{"sha":"$head","author":{"login":"dev-one"},"commit":{"committer":{"date":"2026-01-01T00:00:00Z"},"message":"change (#7)"}}' | out ;;
  */collaborators/*) echo '{"permission":"write"}' | out ;;
  repos/acme/shop) echo '{"default_branch":"main","full_name":"acme/shop","permissions":{"push":true}}' | out ;;
  *) echo '[]' | out ;;
esac
GH
chmod +x "$tmp/bin/gh"
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"sha":'"${CAN_SHA:-true}"',"preview":true}}'; }
zfake_ready() { return 0; }
zfake_json() { [ -z "${DOWN:-}" ] || return 1; echo '[{"id":"p1","name":"shop","repo":"acme/shop","ref":"main","lastSha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","auto":false,"deployable":true}]'; }
zfake_has() { [ "$1" = shop ] && echo p1; }
zfake_deploy_json() { echo "deploy $*" >> "$CALLS"; echo '{"id":"dpl_1","state":"building"}'; }
zfake_status() { printf 'dpl_1\tready\tREADY\n'; }
zfake_latest() { printf 'dpl_1\tready\tREADY\n'; }
FAKE
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
export CALLS="$tmp/calls"
run() { : > "$CALLS"; bash "$app/deploys" "$@" --yes > "$tmp/out" 2>&1; rc=$?; got="$rc:$(paste -sd';' - < "$CALLS")"; }
need() { printf '{"projects":{"shop":{"approvals":%s}}}' "$1" > "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"; }

run deploy shop; expect "no rule: the deploy starts as before" "$got" "0:deploy p1"
need 1
for c in "deploy shop" "zfake deploy shop" "zfake deploy-json shop"; do

  read -ra w <<<"$c"; run "${w[@]}"; expect "$c: refused without the approval" "$got" "1:"
done
has "the refusal names what is missing" "$(cat "$tmp/out")" "Approvals for shop"
run deploy-changed; expect "deploy-changed: left out, nothing starts" "$got" "0:"
has "deploy-changed: and says so" "$(cat "$tmp/out")" "held by the approval rule"
run zfake deploy shop --preview; expect "a preview needs none" "$got" "0:deploy shop --preview"
export DOWN=1; run zfake deploy shop; unset DOWN
expect "a project that cannot be read is not started" "$got" "1:"
export OK=1; rm -rf "$DEPLOYS_CONFIG/team-cache"
run deploy shop; expect "with it: exactly the approved commit" "$got" "0:deploy p1 --sha $head"
run zfake deploy shop; expect "with it, by the host's own command" "$got" "0:deploy shop --sha $head"
export CAN_SHA=false; run zfake deploy shop
expect "a host that cannot build a given commit gets none" "$got" "0:deploy shop"

# Netlify (the real provider file, its calls replaced): `deploys deploy` of one project and of a group.
export CAN_SHA=true OK=""
cat >> "$app/providers/netlify.sh" <<'FAKE'
netlify_ready() { return 0; }
netlify_json() { echo '[{"id":"n1","name":"blog","repo":"acme/shop","ref":"main","auto":false,"deployable":true},{"id":"n2","name":"docs","repo":"acme/shop","ref":"main","auto":false,"deployable":true}]'; }
netlify_has() { case "$1" in blog) echo n1 ;; docs) echo n2 ;; *) return 1 ;; esac; }
netlify_deploy_json() { echo "deploy $*" >> "$CALLS"; echo '{"id":"dpl_1","state":"building"}'; }
netlify_status() { printf 'dpl_1\tready\tREADY\n'; }
netlify_latest() { printf 'dpl_1\tready\tREADY\n'; }
FAKE
printf '{"enabled":["netlify"]}' > "$DEPLOYS_CONFIG/providers.json"
printf '{"groups":{"pair":["blog","docs"]},"projects":{"blog":{"approvals":1},"docs":{"approvals":1}}}' > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache"
run deploy blog; expect "netlify: one project is refused without the approval" "$got" "1:"
has "netlify: and says why" "$(cat "$tmp/out")" "needs 1 approval"
run deploy group:pair; expect "netlify: a group is refused without the approval" "$got" "1:"
run deploy blog --preview; expect "netlify: a preview needs none" "$got" "0:deploy n1 --preview"
run deploy blog --force "urgent"; expect "netlify: --force still starts" "$got" "0:deploy n1"
export OK=1; rm -rf "$DEPLOYS_CONFIG/team-cache"
run deploy blog; expect "netlify: one project starts with the approval" "$got" "0:deploy n1"
run deploy group:pair; expect "netlify: a group starts with the approval" "$got" "0:deploy n1;deploy n2"

echo
[ "$fails" = 0 ] && echo "All tests of the shared rules on every host passed." || { echo "$fails failed."; exit 1; }

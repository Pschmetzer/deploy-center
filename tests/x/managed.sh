#!/bin/bash
# The organization's managed file (lib/managed.sh) only tightens: minimum approvals, observers, observer mode and team
# repos, also on a new computer without any team file. A made-up host and gh: nothing is started for real.
# Run: bash tests/x/managed.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$tmp/bin"; export PATH="$tmp/bin:$PATH" OK="" DEPLOYS_MANAGED_TEST_FILE="$tmp/managed.json"
head="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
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
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"sha":true,"preview":true}}'; }
zfake_ready() { return 0; }
zfake_json() { echo '[{"id":"p1","name":"shop","repo":"acme/shop","ref":"main","lastSha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","auto":false,"deployable":true}]'; }
zfake_has() { [ "$1" = shop ] && echo p1; }
zfake_deploy_json() { echo "deploy $*" >> "$CALLS"; echo '{"id":"dpl_1","state":"building"}'; }
zfake_status() { printf 'dpl_1\tready\tREADY\n'; }
zfake_latest() { printf 'dpl_1\tready\tREADY\n'; }
FAKE
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
export CALLS="$tmp/calls"
dc() { bash "$app/deploys" "$@" 2>&1; }
run() { : > "$CALLS"; bash "$app/deploys" "$@" --yes > "$tmp/out" 2>&1; rc=$?; got="$rc:$(paste -sd';' - < "$CALLS")"; }
org() { printf '%s' "$1" > "$tmp/managed.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"; }

run deploy shop; expect "without a managed file the deploy starts as before" "$got" "0:deploy p1"
expect "and config names no organization" "$(dc config --json | jq -c .managed)" null

# A new computer: no team file, only the organization's minimum.
org '{"minApprovals":1}'
run deploy shop; expect "minApprovals: refused without an approval" "$got" "1:"
run zfake deploy shop; expect "minApprovals: also by the command of the host" "$got" "1:"
has "minApprovals: the refusal names the organization" "$(cat "$tmp/out")" "your organization"
export OK=1; org '{"minApprovals":1}'; run deploy shop; unset OK; export OK=""
expect "minApprovals: with one the approved commit starts" "$got" "0:deploy p1 --sha $head"
has "config says who set it" "$(dc config)" "Set by your organization"
has "config lists the minimum" "$(dc config)" "at least 1"
expect "config --json carries it" "$(dc config --json | jq -r .managed.minApprovals)" 1

# This Mac's files cannot lower it.
printf '{"projects":{"shop":{"approvals":0}}}' > "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"
run deploy shop; expect "a local 0 does not lower the minimum" "$got" "1:"
expect "the project shows the organization's number" "$(dc config --json | jq -c '.projects.shop.approvals')" '{"value":1,"from":"your organization"}'
rm "$DEPLOYS_CONFIG/overrides.json"

org '{"readonly":true}'
run deploy shop; expect "readonly: refused" "$got" "1:"
has "readonly: says it comes from the organization" "$(cat "$tmp/out")" "Observer mode (set by your organization"
has "readonly: and whom to ask" "$(cat "$tmp/out")" "ask your IT"
has "readonly off cannot turn it off" "$(dc readonly off)" "still an observer"
expect "readonly: the app sees the source" "$(dc config --json | jq -r .readonly.source)" managed

org '{"observers":["Dev-One"]}'
run deploy shop; expect "observers: a listed login is refused" "$got" "1:"
has "observers: named" "$(cat "$tmp/out")" "observers in your organization"

org '{"teamRepos":["acme/rules"]}'
has "teamRepos: listed" "$(dc team list)" "acme/rules"
has "teamRepos: cannot be removed here" "$(dc team remove acme/rules)" "set by your organization"
run deploy shop; expect "teamRepos alone hold nothing back" "$got" "0:deploy p1"

# A file that cannot be read makes the computer an observer: its rules would be lost without a word.
for bad in '{broken' '{"minApproval":2}' '{"minApprovals":"2"}' '[]' ''; do
  org "$bad"; run deploy shop; expect "not a managed file [$bad]: nothing starts" "$got" "1:"
done
has "and says which file" "$(cat "$tmp/out")" "managed.json is not a valid managed file"

# The test file counts only in tests.
org '{"readonly":true}'
expect "without DEPLOYS_TESTING the test file is not read" "$(DEPLOYS_TESTING=0 bash "$app/deploys" readonly 2>&1)" off

# Only root's file counts at the real place.
trusted() { ( . lib/managed.sh; if managed_trusted "$1"; then echo yes; else echo no; fi ); }
org '{}'
expect "a file of this user is not trusted" "$(if [ "$(id -u)" = 0 ]; then echo no; else trusted "$tmp/managed.json"; fi)" no
expect "a root file nobody else can write is" "$(trusted /etc/hosts)" yes

# The example in the docs is a managed file this version takes.
for doc in docs/TEAM.md docs/TEAM.de.md; do
  org "$(awk '/^```json$/ {j=1; b=""; next} /^```$/ {if (j && b ~ /minApprovals/) printf "%s", b; j=0} j {b = b $0 "\n"}' "$doc")"
  expect "$doc: the example is valid" "$(dc config --json | jq -c '[.managed.error, .managed.minApprovals]')" '[null,1]'
done

echo
[ "$fails" = 0 ] && echo "All tests of the managed file passed." || { echo "$fails failed."; exit 1; }

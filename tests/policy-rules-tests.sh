#!/bin/bash
# Tests for the stricter rules of deploy-center.json (lib/teampolicy.sh): critical alerts, a green main, open incidents,
# a build still running, staging first and its bake time, deploys a day, minutes between, a pause after a failure,
# sensitive paths, reverts, quiet days, the format version, the journal's policy/class/ticket fields and the checks of
# `team validate`. No network: `gh` is a stand-in that answers from files this suite writes. Nothing is deployed.
# Run: tests/policy-rules-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in: $(printf '%s' "$2" | head -c 600)" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" FIX="$tmp/fix"
export DEPLOYS_JOURNAL="$tmp/config/journal.jsonl" GH_USER=dev-one
export DEPLOYS_TESTING=1 DEPLOYS_NOW="tue 10:00 2026-11-10"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG" "$FIX/api" "$FIX/files/acme/shop"
# gh: the repo file from $FIX/files, every other path from $FIX/api/<path with / ? & = as _>.json; a missing one is a 404.
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
[ "${1:-}" = api ] || exit 1; shift
path=""; jqx=""
while [ $# -gt 0 ]; do case "$1" in --jq) jqx="$2"; shift;; -H|--cache) shift;; -*) ;; *) path="$1";; esac; shift; done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
case "$path" in
  user) echo "{\"login\":\"$GH_USER\"}" | answer; exit 0 ;;
  repos/acme/shop) echo '{"full_name":"acme/shop"}' | answer; exit 0 ;;
  repos/*/contents/*) r="${path#repos/}"; r="${r%%/contents/*}"; [ -d "$FIX/files/$r" ] || r=acme/shop
    f="$FIX/files/$r/${path#*/contents/}"
    [ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -n --rawfile c "$f" '{sha:"f1x", content:($c | @base64)}' | answer; exit 0 ;;
  repos/*/collaborators/*/permission) echo '{"role_name":"write"}' | answer; exit 0 ;;
esac
f="$FIX/api/$(printf '%s' "$path" | tr '/?&=' '____').json"
[ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
answer < "$f"
GH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
api() { printf '%s\n' "$2" > "$FIX/api/$(printf '%s' "$1" | tr '/?&=' '____').json"; }
nofix() { rm -f "$FIX/api/$(printf '%s' "$1" | tr '/?&=' '____').json"; }
H=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa
rules() {  # rules <JSON of the project "web">: the repo file, and a fresh merge
  jq -n --argjson w "$1" '{version:1, projects:{web:({platform:"vercel"} + $w)}}' > "$FIX/files/acme/shop/deploy-center.json"
  rm -rf "$DEPLOYS_CONFIG/team-cache"
}
echo acme/shop > "$DEPLOYS_CONFIG/team-repos"
echo '{"web":{"org":"acme","repo":"shop","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
api repos/acme/shop/commits/main "{\"sha\":\"$H\"}"
api "repos/acme/shop/commits/$H" '{"sha":"x","commit":{"message":"feat: a change"},"files":[{"filename":"src/app.js"}]}'

(
  export DEPLOYS_LIB=1
  # shellcheck source=../deploys
  . ./deploys; set +e
  gate() { rm -f "$DEPLOYS_CONFIG/team-cache/eff."*; team_gate vercel web acme/shop main "${1:-}" 2>&1; }

  # The glob of sensitivePaths, CODEOWNERS style.
  m() { team_paths_match "$1" "$2" | jq -r 'join(",")'; }
  expect "glob: ** crosses folders" "$(m '["migrations/**"]' '["migrations/a/b.sql","src/migrations.js"]')" "migrations/a/b.sql"
  expect "glob: a name matches at any depth" "$(m '["*.lock"]' '["yarn.lock","apps/web/Gemfile.lock","lock.md"]')" "apps/web/Gemfile.lock,yarn.lock"
  expect "glob: /x is anchored at the root" "$(m '["/infra/"]' '["infra/main.tf","apps/infra/x"]')" "infra/main.tf"
  expect "glob: a dot is a dot" "$(m '[".github/workflows/*.yml"]' '[".github/workflows/ci.yml","xgithub/workflows/ci.yml"]')" ".github/workflows/ci.yml"
  team_is_revert 'Revert "feat: x"' && ok "revert: git's title" || fail "revert: git's title" "not seen"
  team_is_revert $'fix: y\n\nThis reverts commit 0123abcd.' && ok "revert: git's body" || fail "revert: git's body" "not seen"
  team_is_revert 'Revert the colours to blue' && fail "revert: a plain word is no revert" "seen" || ok "revert: a plain word is no revert"
  # The fixture the iPhone app's tests read too (ios/Tests/team-policy-tests.swift): same globs, same reverts.
  sh_fx=tests/fixtures/shared/team-policy-paths.json
  for i in $(jq -r '.globs | keys[]' "$sh_fx"); do
    expect "shared glob $i" "$(team_paths_match "$(jq -c ".globs[$i].globs" "$sh_fx")" "$(jq -c ".globs[$i].paths" "$sh_fx")" | jq -c .)" "$(jq -c ".globs[$i].match | sort" "$sh_fx")"
  done
  for i in $(jq -r '.reverts | keys[]' "$sh_fx"); do
    if team_is_revert "$(jq -r ".reverts[$i].message" "$sh_fx")"; then got=true; else got=false; fi
    expect "shared revert $i" "$got" "$(jq -r ".reverts[$i].revert" "$sh_fx")"
  done

  # version: a newer file is refused, also with --force (it may hold rules this script cannot check).
  jq -n '{version:99, projects:{web:{platform:"vercel"}}}' > "$FIX/files/acme/shop/deploy-center.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"
  out="$(DEPLOYS_FORCE_REASON=x gate)"; rc=$?
  expect "version 99: refused, even forced, and says to update" "$rc:$(echo "$out" | grep -c 'Update deploys')" "1:1"

  rules '{"blockOnCriticalAlerts":true}'
  api "repos/acme/shop/dependabot/alerts?state=open&severity=critical&per_page=100" '[{"number":1},{"number":2}]'
  out="$(gate)"; rc=$?
  expect "blockOnCriticalAlerts: two open: refused" "$rc:$(echo "$out" | grep -c '2 critical Dependabot alert')" "1:1"
  expect "blockOnCriticalAlerts: the refusal is in the journal" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '"\(.result) \(.detail)"' | cut -c1-29)" "skipped blockOnCriticalAlerts"
  out="$(DEPLOYS_FORCE_REASON="hotfix" gate)"; rc=$?
  expect "blockOnCriticalAlerts: --force goes past it, into the team journal" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '"\(.kind) \(.rule) \(.reason)"')" "0:forced blockOnCriticalAlerts hotfix"
  api "repos/acme/shop/dependabot/alerts?state=open&severity=critical&per_page=100" '[]'
  out="$(gate)"; rc=$?
  expect "blockOnCriticalAlerts: none open: allowed" "$rc" "0"
  nofix "repos/acme/shop/dependabot/alerts?state=open&severity=critical&per_page=100"
  out="$(gate)"; rc=$?
  expect "blockOnCriticalAlerts: unreadable is not met (fail closed)" "$rc:$(echo "$out" | grep -c 'could not be read')" "1:1"

  rules '{"requireGreenMain":true}'
  api "repos/acme/shop/commits/main/status" '{"state":"success","statuses":[{"state":"success"}]}'
  api "repos/acme/shop/commits/main/check-runs?per_page=100" '{"check_runs":[{"status":"completed","conclusion":"success"},{"status":"completed","conclusion":"failure"}]}'
  out="$(gate)"; rc=$?
  expect "requireGreenMain: a failed check: refused" "$rc:$(echo "$out" | grep -c 'checks of acme/shop main failed')" "1:1"
  api "repos/acme/shop/commits/main/check-runs?per_page=100" '{"check_runs":[{"status":"in_progress"}]}'
  out="$(gate)"; rc=$?
  expect "requireGreenMain: still running: refused" "$rc:$(echo "$out" | grep -c 'still running')" "1:1"
  api "repos/acme/shop/commits/main/check-runs?per_page=100" '{"check_runs":[{"status":"completed","conclusion":"skipped"}]}'
  out="$(gate)"; rc=$?
  expect "requireGreenMain: green: allowed" "$rc" "0"
  api "repos/acme/shop/commits/main/check-runs?per_page=100" '{"total_count":2,"check_runs":[{"status":"completed","conclusion":"success"}]}
{"total_count":2,"check_runs":[{"status":"completed","conclusion":"failure"}]}'
  out="$(gate)"; rc=$?
  expect "requireGreenMain: a failed check on the second page: refused" "$rc:$(echo "$out" | grep -c 'checks of acme/shop main failed')" "1:1"
  api "repos/acme/shop/commits/main/check-runs?per_page=100" '{"total_count":101,"check_runs":[{"status":"completed","conclusion":"success"}]}'
  out="$(gate)"; rc=$?
  expect "requireGreenMain: not every check run came: refused as unreadable" "$rc:$(echo "$out" | grep -c 'could not be read')" "1:1"

  rules '{"requireNoOpenIncident":true}'
  api "repos/acme/shop/issues?state=open&labels=incident&per_page=20" '[{"number":7,"title":"Checkout down","labels":[{"name":"incident"},{"name":"SEV1"}]},{"number":8,"title":"a PR","pull_request":{},"labels":[]}]'
  out="$(gate)"; rc=$?
  expect "requireNoOpenIncident: an open incident: refused, named" "$rc:$(echo "$out" | grep -c '#7 Checkout down')" "1:1"
  api "repos/acme/shop/issues?state=open&labels=incident&per_page=20" '[{"number":8,"title":"a PR","pull_request":{},"labels":[]}]'
  out="$(gate)"; rc=$?
  expect "requireNoOpenIncident: a pull request is no incident" "$rc" "0"

  rules '{"lockWhileBuilding":true}'
  api "repos/acme/shop/deployments?environment=Production&per_page=5" '[{"id":41,"created_at":"2026-11-10T09:55:00Z","creator":{"login":"dev-two"}}]'
  api "repos/acme/shop/deployments/41/statuses?per_page=1" '[{"state":"in_progress","created_at":"2026-11-10T09:56:00Z"}]'
  out="$(gate)"; rc=$?
  expect "lockWhileBuilding: a Production deploy still building: refused, says who" "$rc:$(echo "$out" | grep -c 'still building (started by dev-two)')" "1:1"
  api "repos/acme/shop/deployments/41/statuses?per_page=1" '[{"state":"success","created_at":"2026-11-10T09:58:00Z"}]'
  out="$(gate)"; rc=$?
  expect "lockWhileBuilding: finished: allowed" "$rc" "0"

  rules '{"requireStaging":true,"bakeMinutes":30}'
  api "repos/acme/shop/deployments?sha=$H&environment=Staging&per_page=5" '[]'
  out="$(gate)"; rc=$?
  expect "requireStaging: not on Staging: refused" "$rc:$(echo "$out" | grep -c 'no successful Staging deploy yet')" "1:1"
  api "repos/acme/shop/deployments?sha=$H&environment=Staging&per_page=5" '[{"id":51,"created_at":"2026-11-10T09:40:00Z"}]'
  api "repos/acme/shop/deployments/51/statuses?per_page=1" '[{"state":"success","created_at":"2026-11-10T09:45:00Z"}]'
  out="$(gate)"; rc=$?
  expect "bakeMinutes: on Staging 15 min of 30: refused, says when" "$rc:$(echo "$out" | grep -c 'since 15 min; it bakes 30 min first (ready at 10:15 UTC)')" "1:1"
  rules '{"requireStaging":true,"bakeMinutes":10}'
  out="$(gate)"; rc=$?
  expect "requireStaging: baked: allowed, and the commit it looked at is pinned" "$rc:$out" "0:$H"

  rules '{"maxDeploysPerDay":2,"minMinutesBetweenDeploys":20,"noDeployAfterFailureMinutes":15}'
  : > "$DEPLOYS_JOURNAL"
  out="$(gate)"; rc=$?
  expect "journal rules: an empty journal: allowed" "$rc" "0"
  printf '%s\n' '{"at":"2026-11-10T08:00:00Z","name":"web","result":"other","detail":"Started from the terminal (d1)","deployId":"d1"}' \
    '{"at":"2026-11-10T08:05:00Z","name":"web","result":"live","detail":"live","deployId":"d1"}' \
    '{"at":"2026-11-09T08:05:00Z","name":"web","result":"live","detail":"yesterday"}' > "$DEPLOYS_JOURNAL"
  out="$(gate)"; rc=$?
  expect "maxDeploysPerDay: one deploy today (start and live are one): allowed" "$rc" "0"
  echo '{"at":"2026-11-10T09:50:00Z","name":"web","result":"live","detail":"x","deployId":"d2"}' >> "$DEPLOYS_JOURNAL"
  out="$(gate)"; rc=$?
  expect "maxDeploysPerDay: two today: refused" "$rc:$(echo "$out" | grep -c '2 deploys today already')" "1:1"
  rules '{"minMinutesBetweenDeploys":20}'
  out="$(gate)"; rc=$?
  expect "minMinutesBetweenDeploys: 10 min after the last: refused" "$rc:$(echo "$out" | grep -c 'started 10 min ago')" "1:1"
  rules '{"noDeployAfterFailureMinutes":15}'
  echo '{"at":"2026-11-10T09:55:00Z","name":"web","result":"failed","detail":"build failed"}' >> "$DEPLOYS_JOURNAL"
  out="$(gate)"; rc=$?
  expect "noDeployAfterFailureMinutes: 5 min after a failure: refused" "$rc:$(echo "$out" | grep -c 'a deploy failed 5 min ago')" "1:1"

  # sensitivePaths: one approval more. With approvals 0 a change there needs 1, and the approvals are read.
  rules '{"approvals":0,"sensitivePaths":["migrations/**"]}'
  api "repos/acme/shop/commits/$H/pulls" '[{"number":3,"html_url":"https://example.invalid/pr/3"}]'
  api "repos/acme/shop/pulls/3/files?per_page=100&page=1" '[{"filename":"migrations/001.sql"},{"filename":"src/a.js"}]'
  api "repos/acme/shop/pulls/3/reviews?per_page=100" '[]'
  api "repos/acme/shop/issues?state=open&per_page=100" '[]'
  out="$(gate)"; rc=$?
  expect "sensitivePaths: a migration needs an approval it does not have" "$rc:$(echo "$out" | grep -c 'changes sensitive paths (migrations/001.sql)'):$(echo "$out" | grep -c 'needs 1 approval')" "1:1:1"
  api "repos/acme/shop/pulls/3/files?per_page=100&page=1" '[{"filename":"src/a.js"}]'
  out="$(gate)"; rc=$?
  expect "sensitivePaths: no such path: allowed, pinned" "$rc:$out" "0:$H"

  # revertsNeedApproval: false lets a revert through without the approval the file asks for.
  rules '{"approvals":1,"revertsNeedApproval":false}'
  # H takes back X, the commit before it: its files are those of W, the one before X. The host serves X.
  X=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb W=cccc333cccc333cccc333cccc333cccc333cccc
  commit() { api "repos/acme/shop/commits/$1" "{\"commit\":{\"message\":\"$4\",\"tree\":{\"sha\":\"$2\"}},\"parents\":[{\"sha\":\"$3\"}]}"; }
  revert() { commit "$H" "$1" "$X" 'Revert \"feat: a change\"\n\nThis reverts commit bbbb222.'; }
  commit "$X" t1 "$W" "feat: a change"; commit "$W" t0 dddd444 "chore: before"
  LIVE="$X"; vercel_call() { echo "{\"targets\":{\"production\":{\"id\":\"d1\",\"meta\":{\"githubCommitSha\":\"$LIVE\"}}}}"; }
  revert t2; out="$(gate)"; rc=$?
  expect "revertsNeedApproval false: a message alone is no revert" "$rc:$(echo "$out" | grep -c 'is named a revert, but'):$(echo "$out" | grep -c 'needs 1 approval')" "1:1:1"
  revert t0; LIVE=eeee555; out="$(gate)"; rc=$?
  expect "revertsNeedApproval false: another commit since what is live: the approval counts" "$rc:$(echo "$out" | grep -c 'needs 1 approval')" "1:1"
  LIVE="$W"; out="$(gate)"; rc=$?
  expect "revertsNeedApproval false: a revert to what is live needs none" "$rc" "0"
  LIVE="$X"; out="$(gate)"; rc=$?
  expect "revertsNeedApproval false: a revert needs none, journaled" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r .kind)" "0:revert"
  rules '{"approvals":1,"revertsNeedApproval":"incident"}'
  api "repos/acme/shop/issues?state=open&labels=incident&per_page=20" '[]'
  out="$(gate)"; rc=$?
  expect "revertsNeedApproval incident: no incident open: the approval counts" "$rc:$(echo "$out" | grep -c 'needs 1 approval')" "1:1"
  api "repos/acme/shop/issues?state=open&labels=incident&per_page=20" '[{"number":7,"title":"down","labels":[{"name":"incident"},{"name":"sev-1"}]}]'
  out="$(gate)"; rc=$?
  expect "revertsNeedApproval incident: a SEV1 is open: the revert goes" "$rc" "0"

  # A broken deploy-center.json: the last good copy keeps counting; without one the deploy stays shut.
  api "repos/acme/shop/issues?state=open&per_page=100" '[]'
  rules '{"approvals":1}'; out="$(gate)"
  echo '{"version":1,' > "$FIX/files/acme/shop/deploy-center.json"
  touch -t 202001010000 "$DEPLOYS_CONFIG/team-cache/acme_shop.json"
  out="$(gate)"; rc=$?
  expect "broken file: the rules of the last good copy still count" "$rc:$(echo "$out" | grep -c 'needs 1 approval')" "1:1"
  expect "broken file: the error is named beside the copy" "$(team_doctor 2>&1 | grep -c 'not a JSON object (the last good copy still counts)')" "1"
  rm -rf "$DEPLOYS_CONFIG/team-cache"
  out="$(gate)"; rc=$?
  expect "broken file, no good copy: refused, with repo and error" "$rc:$(echo "$out" | grep -c 'no good copy (acme/shop: deploy-center.json is not a JSON object)')" "1:1"
  out="$(DEPLOYS_FORCE_REASON="outage" gate)"; rc=$?
  expect "broken file, no good copy: --force goes past it, journaled" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '"\(.kind) \(.rule)"')" "0:forced unreadable"

  out="$(export forced=1 force_reason="outage"; gate)"; rc=$?
  expect "broken file, no good copy: --force of vercel deploy and promote goes past it too" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r .reason)" "0:outage"

  # "roles": a viewer is refused like an observer, by require_write and by the gate; --force does not help.
  teams() { api "user/teams?per_page=100" "$1"; rm -f "$DEPLOYS_CONFIG/team-cache/teams-"* "$DEPLOYS_CONFIG/team-cache/eff."*; }
  write() { rm -f "$DEPLOYS_CONFIG/team-cache/eff."*; (require_write "deploy web") 2>&1; }
  jq -n '{version:1, roles:{"@acme/all":"viewer", "@acme/release":"deployer"}, projects:{web:{platform:"vercel"}}}' > "$FIX/files/acme/shop/deploy-center.json"
  rm -rf "$DEPLOYS_CONFIG/team-cache"; team_effective >/dev/null
  teams '[{"slug":"all","organization":{"login":"acme"}}]'
  out="$(DEPLOYS_FORCE_REASON=x gate)"; rc=$?
  expect "roles: the gate refuses a viewer, also with --force" "$rc:$(echo "$out" | grep -c 'Observer mode (viewer by "roles" in acme/shop')" "1:1"
  : > "$DEPLOYS_JOURNAL"; out="$(write)"; rc=$?
  expect "roles: require_write refuses a viewer, journaled" "$rc:$(echo "$out" | grep -c 'ask a team admin for a role'):$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r .result)" "1:1:skipped"
  teams '[{"slug":"release","organization":{"login":"acme"}}]'
  out="$(write)$(gate)"; rc=$?
  expect "roles: a deployer by team goes on" "$rc:$out" "0:"
  teams '{"message":"needs read:org"}'
  out="$(write)"; rc=$?
  expect "roles: teams that cannot be read: viewer, and how to fix it" "$rc:$(echo "$out" | grep -c 'read:org')" "1:1"
  # A second team file gives more: then only the projects of the viewer file are closed.
  teams '[{"slug":"all","organization":{"login":"acme"}}]'
  mkdir -p "$FIX/files/acme/tools"; jq -n '{version:1, roles:{"dev-one":"deployer"}}' > "$FIX/files/acme/tools/deploy-center.json"
  printf 'acme/shop\nacme/tools\n' > "$DEPLOYS_CONFIG/team-repos"; rm -rf "$DEPLOYS_CONFIG/team-cache/acme_tools.json" "$DEPLOYS_CONFIG/team-cache/eff."*
  team_effective >/dev/null; out="$(write)"; rc=$?
  expect "roles: a deployer in another file is no observer everywhere" "$rc" "0"
  out="$(gate)"; rc=$?
  expect "roles: but a viewer for the projects of this file" "$rc:$(echo "$out" | grep -c 'Deploying web is refused')" "1:1"
  back() { rm -f "$DEPLOYS_CONFIG/team-cache/eff."*; (args=("$@"); : "${args[*]}"; require_write "$1 $2") 2>&1; }
  out="$(back rollback vercel:web)"; rc=$?
  expect "roles: and may not roll them back" "$rc:$(echo "$out" | grep -c 'viewer by "roles" in the deploy-center.json of web')" "1:1"
  out="$(back vercel rollback web)"; rc=$?
  expect "roles: nor with vercel rollback" "$rc" "1"
  out="$(back rollback api)"; rc=$?
  expect "roles: another project's rollback is not held" "$rc" "0"
  echo acme/shop > "$DEPLOYS_CONFIG/team-repos"; rm -rf "$FIX/files/acme/tools" "$DEPLOYS_CONFIG/team-cache"

  # A window exception of the team file opens the deploy gate, as on the iPhone; it never lifts a freeze.
  excepted() {  # excepted <rule> <until> [<more keys>]
    jq -n --arg r "$1" --arg u "$2" --argjson m "${3:-null}" '{version:1, window:{days:["mon"]}, exceptions:[{project:"web", rule:$r, until:$u, reason:"launch week"}],
      projects:{web:{platform:"vercel"}}} + ($m // {})' > "$FIX/files/acme/shop/deploy-center.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"; }
  excepted window 2026-11-12; out="$(gate)"; rc=$?
  expect "exception: the deploy goes outside the window" "$rc" "0"
  excepted window 2026-11-09; out="$(gate)"; rc=$?
  expect "exception: an ended one does not count" "$rc:$(echo "$out" | grep -c 'outside the shared deploy window')" "1:1"
  excepted hours 2026-11-12; out="$(gate)"; rc=$?
  expect "exception: for the hours of the phone it opens no window" "$rc" "1"
  excepted window 2026-11-12 '{"freeze":{"from":"2026-11-10","to":"2026-11-10"}}'; out="$(gate)"; rc=$?
  expect "exception: a freeze still holds" "$rc:$(echo "$out" | grep -c 'shared deploy freeze')" "1:1"
  # The policies only the iPhone app applies: explain says so on this Mac.
  excepted window 2026-11-12 '{"rollbackPolicy":{"approvals":1}}'
  explain() { DEPLOYS_LIB='' bash ./deploys policy explain web --action "$1" --offline --json ${2:-} 2>/dev/null | jq -r '.macSkips // "-"'; }
  expect "explain: says the Mac does not apply rollbackPolicy" "$(explain rollback) $(explain rollback --phone) $(explain deploy)" "rollbackPolicy - -"

  # overrides.json can only tighten these rules, never loosen them.
  merged() { rm -f "$DEPLOYS_CONFIG/team-cache/eff."*; team_effective | jq -c '.projects.web | [.sensitivePaths, .revertsNeedApproval, .maxDeploysPerDay, .bakeMinutes, .minMinutesBetweenDeploys, .noDeployAfterFailureMinutes, .requireStaging] | map(.value)'; }
  rules '{"sensitivePaths":["migrations/**"],"revertsNeedApproval":true,"maxDeploysPerDay":3,"bakeMinutes":30,"minMinutesBetweenDeploys":10,"noDeployAfterFailureMinutes":15,"requireStaging":"Staging"}'
  echo '{"projects":{"web":{"sensitivePaths":[],"revertsNeedApproval":false,"maxDeploysPerDay":1000,"bakeMinutes":1,"minMinutesBetweenDeploys":1,"noDeployAfterFailureMinutes":1,"requireStaging":"Preview"}}}' > "$DEPLOYS_CONFIG/overrides.json"
  expect "overrides: looser values do not count" "$(merged)" '[["migrations/**"],true,3,30,10,15,"Staging"]'
  echo '{"projects":{"web":{"sensitivePaths":["infra/**"],"maxDeploysPerDay":2,"bakeMinutes":60,"minMinutesBetweenDeploys":20,"noDeployAfterFailureMinutes":30}}}' > "$DEPLOYS_CONFIG/overrides.json"
  expect "overrides: stricter values count, paths add up" "$(merged)" '[["migrations/**","infra/**"],true,2,60,20,30,"Staging"]'
  rules '{"revertsNeedApproval":false}'
  echo '{"revertsNeedApproval":"incident"}' > "$DEPLOYS_CONFIG/overrides.json"
  expect "overrides: incident is stricter than false" "$(merged | jq -r '.[1]')" "incident"
  rm -f "$DEPLOYS_CONFIG/overrides.json"

  # requireLabel: every pull request between the live commit and the head carries the label (the client's yes).
  L=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb
  team_live_deploy() { echo "{\"sha\":\"$L\"}"; }
  rules '{"requireLabel":"client-approved"}'
  api "repos/acme/shop/compare/$L...$H" "{\"total_commits\":2,\"commits\":[{\"sha\":\"c1\"},{\"sha\":\"$H\"}],\"files\":[{\"filename\":\"src/app.js\"}]}"
  api repos/acme/shop/commits/c1/pulls '[{"number":12,"title":"New search","labels":[{"name":"Client-Approved"}]}]'
  api "repos/acme/shop/commits/$H/pulls" '[{"number":13,"title":"New footer","labels":[]}]'
  out="$(gate)"; rc=$?
  expect "requireLabel: one pull request without it: refused, only that one named" "$rc:$(echo "$out" | grep -c 'is missing on #13 New footer (requireLabel')" "1:1"
  api "repos/acme/shop/commits/$H/pulls" '[]'
  out="$(gate)"; rc=$?
  expect "requireLabel: a commit without a pull request has no yes" "$rc:$(echo "$out" | grep -c 'commit aaaa111 (no pull request)')" "1:1"
  api "repos/acme/shop/commits/$H/pulls" '[{"number":13,"title":"New footer","labels":[{"name":"client-approved"}]}]'
  out="$(gate)"; rc=$?
  expect "requireLabel: both labelled: allowed, the commit is pinned" "$rc:$out" "0:$H"
  nofix repos/acme/shop/commits/c1/pulls; out="$(gate)"; rc=$?
  expect "requireLabel: unreadable pull requests refuse" "$rc:$(echo "$out" | grep -c 'could not be read completely')" "1:1"

  team_live_deploy() { return 1; }; out="$(gate)"; rc=$?
  expect "requireLabel: the live commit cannot be read: refused, although this commit has the label" "$rc:$(echo "$out" | grep -c 'live now could not be read')" "1:1"
  team_live_deploy() { return 2; }; out="$(gate)"; rc=$?
  expect "requireLabel: a first deploy: this commit alone counts" "$rc:$out" "0:$H"
  # shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
  live() { ( . lib/teamwindow.sh; VERCEL_META='def vsha: .sha; '; vercel_call() { [ -z "$1" ] || printf '%s' "$ANS"; [ -n "$ANS" ]; }; ANS="$1" team_live_deploy vercel shop >/dev/null; echo "$?" ); }
  expect "live deploy: no answer, none yet, one" "$(live '') $(live '{"id":"p1","targets":{}}') $(live '{"id":"p1","targets":{"production":{"id":"d1","meta":{"sha":"abc"},"createdAt":1000}}}')" "1 2 0"
  team_live_deploy() { echo "{\"sha\":\"$L\"}"; }

  # requirePreviewWhenRed: only a red diff asks for a finished preview of the same commit.
  rules '{"requirePreviewWhenRed":true}'
  out="$(gate)"; rc=$?; expect "requirePreviewWhenRed: a green diff goes" "$rc" 0
  api "repos/acme/shop/compare/$L...$H" "{\"total_commits\":1,\"commits\":[{\"sha\":\"$H\"}],\"files\":[{\"filename\":\"prisma/migrations/1_x/migration.sql\"}]}"
  api "repos/acme/shop/deployments?sha=$H&environment=Preview&per_page=5" '[]'
  out="$(gate)"; rc=$?
  expect "requirePreviewWhenRed: migrations without a preview: refused" "$rc:$(echo "$out" | grep -c 'is red and aaaa111 has no finished preview yet')" "1:1"
  api "repos/acme/shop/deployments?sha=$H&environment=Preview&per_page=5" '[{"id":61,"created_at":"2026-11-10T09:40:00Z"}]'
  api "repos/acme/shop/deployments/61/statuses?per_page=1" '[{"state":"success","created_at":"2026-11-10T09:45:00Z"}]'
  out="$(gate)"; rc=$?; expect "requirePreviewWhenRed: with one: allowed" "$rc" 0

  load_savings
  # budget: the shared amount informs; a budget of this Mac takes its place and is the only one that stops a run.
  rules '{}'; jq '. + {budget:{monthlyUsd:40}}' "$FIX/files/acme/shop/deploy-center.json" > "$tmp/b" && cp "$tmp/b" "$FIX/files/acme/shop/deploy-center.json"
  lim() { rm -f "$DEPLOYS_CONFIG/team-cache/eff."*; budget_limit | jq -c '[.monthlyUsd, .strict, .from]'; }
  expect "budget: the shared one" "$(lim)" '[40,false,"acme/shop:deploy-center.json"]'
  bc() { ( plan_facts() { echo '{}'; }; plan_from() { echo '{"total":{"usd":5}}'; }; budget_spent() { echo '{"spentUsd":39}'; }; budget_check '[]' 2>&1; echo "rc=$?" ); }
  out="$(bc)"; case "$out" in *"Warning: over the team's budget"*"rc=0") expect "budget: over the shared one warns only" 1 1 ;; *) expect "budget: over the shared one warns only" "$out" "a warning, rc=0" ;; esac
  pp() { jq -nc --arg f "$1" '{projects:[], total:{builds:0, usd:0, unpriced:0}, window:{denied:false}, method:"", budget:{monthlyUsd:10, spentUsd:9, over:true, from:$f}}' | plan_print | grep '^Budget'; }
  expect "budget: the plan asks for --force only over this Mac's own" "$(pp budget.json | grep -c -- --force):$(pp acme/shop:deploy-center.json | grep -c -- --force):$(pp acme/shop:deploy-center.json | grep -c 'stops nothing')" "1:0:1"
  echo '{"monthlyUsd":90}' > "$DEPLOYS_CONFIG/budget.json"; expect "budget: this Mac's own takes its place" "$(lim)" '[90,false,"budget.json"]'; expect "budget: under it nothing is said" "$(bc)" "rc=0"
  echo '{"monthlyUsd":10}' > "$DEPLOYS_CONFIG/budget.json"; case "$(bc)" in *"Over budget"*) expect "budget: over its own it stops" 1 1 ;; *) expect "budget: over its own it stops" "$(bc)" "Over budget" ;; esac
  rm -f "$DEPLOYS_CONFIG/budget.json"; rules '{}'; expect "budget: none" "$(rm -f "$DEPLOYS_CONFIG/team-cache/eff."*; budget_limit)" null

  # quietDays: a freeze of that day, from the merge.
  rules '{"quietDays":["2026-11-10"]}'
  out="$(gate)"; rc=$?
  expect "quietDays: today is quiet: refused as a freeze" "$rc:$(echo "$out" | grep -c 'freeze "quiet day"')" "1:1"
  rules '{"quietDays":["2026-11-11"]}'
  out="$(gate)"; rc=$?
  expect "quietDays: another day: allowed" "$rc" "0"

  # The journal fields: policy (a hash of the rules), class and ticket.
  rules '{"approvals":0,"maxDeploysPerDay":9}'
  : > "$DEPLOYS_JOURNAL"; rm -f "$DEPLOYS_CONFIG/team-cache/eff."*; team_effective >/dev/null
  DEPLOYS_CHANGE_CLASS=standard DEPLOYS_TICKET="CHG-12" journal_add vercel web other "Started from the terminal (d9)"
  expect "journal: policy, class and ticket" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '"\(.policy | length) \(.class) \(.ticket)"')" "16 standard CHG-12"
  DEPLOYS_CHANGE_CLASS=whatever DEPLOYS_TICKET='CHG 1;rm' journal_add vercel web other "x"
  expect "journal: an unknown class and a ticket with spaces are left out" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -c '[has("class"), has("ticket")]')" "[false,false]"
  DEPLOYS_BY='-bad name' journal_add vercel web other "x"
  expect "journal: by is never missing (unknown)" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r .by)" "unknown"
  [ "$fails" = 0 ] || exit 1
) || fails=$((fails + 1))

# The commands: changes, hygiene, freeze ics, team ack. All read only but ack (one team journal line).
D=(bash ./deploys)
rules '{"approvals":1,"maxDeploysPerDay":3,"requireStaging":true,"escalation":["team-web","platform"]}'
"${D[@]}" config --json >/dev/null 2>&1
printf '%s\n' '{"at":"2026-11-10T08:00:00Z","platform":"Vercel","name":"web","result":"live","detail":"ok","by":"dev-one","deployId":"d1"}' > "$DEPLOYS_JOURNAL"
c="$("${D[@]}" changes web --days 3650 --json)"
expect "changes: the project's entries, the hash of its rules, the escalation chain" "$(jq -r '"\([.entries[].action] | index("deploy") != null) \(.entries[-1].action) \(.policy | length) \(.escalation | join(","))"' <<<"$c")" "true deploy 16 team-web,platform"
h="$("${D[@]}" hygiene --json)"
expect "hygiene: offline it looks at projects and keys, not branches or previews" "$(jq -c '[.sections[] | .looked]' <<<"$h")" "[true,true,false,false]"
"${D[@]}" hygiene --min-score 101 >/dev/null 2>&1; expect "hygiene: --min-score over 100 is a usage error" "$?" "2"
rules '{"quietDays":["2026-12-24"],"freeze":{"from":"2026-12-28 18:00","to":"2027-01-02","reason":"Year end, calm","tz":"Europe/Berlin"}}'
"${D[@]}" config --json >/dev/null 2>&1
echo '{"deny":[{"days":["fri"],"from":"15:00","reason":"weekend"}]}' > "$DEPLOYS_CONFIG/window.json"
ics="$("${D[@]}" freeze ics | tr -d '\r')"
expect "freeze ics: a calendar, CRLF lines" "$("${D[@]}" freeze ics | head -n 1 | od -c | grep -c '\\r')" "1"
expect "freeze ics: a weekly rule from window.json" "$(echo "$ics" | grep -c 'RRULE:FREQ=WEEKLY;BYDAY=FR')" "1"
expect "freeze ics: the quiet day, whole day" "$(echo "$ics" | grep -A3 'DTSTART;VALUE=DATE:20261224' | grep -c 'DTEND;VALUE=DATE:20261225')" "1"
expect "freeze ics: the timed team freeze in its zone, commas escaped" "$(echo "$ics" | grep -c 'DTSTART;TZID=Europe/Berlin:20261228T180000'):$(echo "$ics" | grep -c 'Year end\\, calm')" "1:1"
echo '{"deny":[{"dates":["2026-12-24"],"from":"22:00","to":"06:00"}]}' > "$DEPLOYS_CONFIG/window.json"
ics="$("${D[@]}" freeze ics | tr -d '\r')"
expect "freeze ics: a rule over midnight ends on the next day" "$(echo "$ics" | grep -c 'DTSTART:20261224T220000'):$(echo "$ics" | grep -c 'DTEND:20261225T060000')" "1:1"
echo '{"at":1700000000,"kind":"forced","project":"web","sha":"abc","by":"dev-one","reason":"hotfix"}' >> "$DEPLOYS_CONFIG/team-journal.jsonl"
out="$("${D[@]}" team ack last "rotated the key" 2>&1)"; rc=$?
expect "team ack: a note to the last forced deploy" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '"\(.kind) \(.ref) \(.note)"')" "0:ack 1700000000 rotated the key"
"${D[@]}" team ack 123 "x" >/dev/null 2>&1; expect "team ack: an unknown <at> is an error" "$?" "1"

# team validate knows the new keys and their values.
jq -n '{version:1, budget:{monthlyUsd:50}, requireLabel:"client-approved", requirePreviewWhenRed:true, blockOnCriticalAlerts:true, quietDays:["2026-12-24"], escalation:["team-web","platform"], sbomUrl:"https://example.invalid/sbom.json",
  projects:{web:{requireStaging:"Staging", bakeMinutes:30, maxDeploysPerDay:4, minMinutesBetweenDeploys:10, noDeployAfterFailureMinutes:15,
  requireGreenMain:true, requireNoOpenIncident:true, lockWhileBuilding:true, sensitivePaths:["migrations/**"], revertsNeedApproval:"incident"}}}' > "$tmp/good.json"
out="$(bash ./deploys team validate "$tmp/good.json" 2>&1)"; rc=$?
expect "validate: every new key in a good file" "$rc:$out" "0:$tmp/good.json: ok"
echo '{"budget":{"monthlyUsd":0,"daily":1},"requireLabel":"a,b","requirePreviewWhenRed":"yes"}' > "$tmp/bad2.json"
expect "validate: a wrong budget, label and preview rule" "$(bash ./deploys team validate "$tmp/bad2.json" 2>&1 | grep -cE 'budget.monthlyUsd|budget.daily|requireLabel|requirePreviewWhenRed')" 4
jq -n '{quietDays:["24.12."], sbomUrl:"http://x", projects:{web:{bakeMinutes:0, revertsNeedApproval:"yes", requireGreenMain:"on", lockWhileBuilding:"a;b"}}}' > "$tmp/bad.json"
out="$(bash ./deploys team validate "$tmp/bad.json" 2>&1)"; rc=$?
expect "validate: six wrong values, six lines" "$rc:$(echo "$out" | grep -cE 'quietDays|sbomUrl|bakeMinutes|revertsNeedApproval|requireGreenMain|lockWhileBuilding')" "1:6"
echo '{"version":1,"exceptions":[{"project":"web","rule":"freeze","until":"soon"}]}' > "$tmp/exc.json"
expect "validate: a bad exception is told once, not twice" "$(bash ./deploys team validate "$tmp/exc.json" 2>&1 | grep -c 'exceptions.reason: needed')" "1"
python3 -I scripts/check-schema.py "$tmp/good.json" >/dev/null && ok "schema: the good file fits docs/deploy-center.schema.json" || fail "schema: the good file" "does not fit"
python3 -I scripts/check-schema.py "$tmp/bad.json" >/dev/null 2>&1 && fail "schema: the bad file" "fits" || ok "schema: the bad file does not fit"

# deploys compliance check --profile: the same points as the iPhone app's profile fulfilment.
expect "profiles: the CLI's points are docs/policy-profiles.json" \
  "$( (. lib/x-compliance.sh; jq -S . <<<"$COMPLIANCE_PROFILES") )" "$(jq -S . docs/policy-profiles.json)"
jq -n '{approvals:1, approvalsValidHours:48, window:"mon-fri 09:00-17:00", bulkPolicy:{max:5}, projects:{web:{}, api:{approvals:0}}}' > "$tmp/prof.json"
out="$(bash ./deploys compliance check --profile agency --file "$tmp/prof.json" 2>&1)"; rc=$?
expect "profiles: a missing point exits 1" "$rc" 1
has "profiles: the project's own value counts" "$out" "api: meets 3 of 4 points; missing: approvals at least 1"
has "profiles: the default reaches a project" "$out" "web: meets 4 of 4 points"
expect "profiles: --exit-zero" "$(bash ./deploys compliance --profile regulated --file "$tmp/prof.json" --exit-zero --json 2>/dev/null | jq -c '[.total, (.projects | length)]')" "[9,2]"

[ "$fails" = 0 ] && echo && echo "All passed." || { echo; echo "$fails failed."; exit 1; }

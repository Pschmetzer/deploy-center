#!/bin/bash
# Tests for the two-person rule on GitLab repos (lib/gitlab-approvals.sh). No network: `glab` is a stand-in that
# answers from files in $tmp/api. Run: tests/gitlab-approvals-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails + 1)); }
expect() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1" "got [$2], wanted [$3]"; fi; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" API="$tmp/api" GH_USER=dev-one DEPLOYS_TESTING=1 DEPLOYS_NOW="tue 10:00 2026-11-10"
export DEPLOYS_JOURNAL="$tmp/config/journal.jsonl"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG" "$API"
cat > "$tmp/bin/glab" <<'GL'
#!/bin/bash
[ "$1" = api ] || exit 0
path="${*: -1}"
key="${path%%\?*}"; key="$(printf '%s' "$key" | tr '/%' '__')"
case "$path" in *members/all*) q="${path#*query=}"; key="${key}_${q%%&*}" ;; esac
[ -z "${GL_DOWN:-}" ] || case "$path" in *"$GL_DOWN"*) echo "HTTP 500" >&2; exit 1 ;; esac
if [ -f "$API/$key.json" ]; then cat "$API/$key.json"; else echo "HTTP 404" >&2; exit 1; fi
GL
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
[ "${1:-}" = api ] && [ "${2:-}" = user ] && { echo "$GH_USER"; exit 0; }
exit 1
GH
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" DEPLOYS_GITLAB_TIMEOUT=10

S=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa
P=projects_g_2Fapp
put() { printf '%s' "$2" > "$API/$1.json"; }
put user '{"username":"me-gl"}'
put "${P}_repository_commits_main" "{\"id\":\"$S\"}"
mr() { printf '{"iid":%s,"web_url":"https://gitlab.com/g/app/-/merge_requests/%s","state":"%s","sha":"%s","merge_commit_sha":null,"squash_commit_sha":null,"author":{"username":"%s"},"labels":%s}' "$1" "$1" "$2" "$3" "$4" "$5"; }
put "${P}_repository_commits_${S}_merge_requests" "[$(mr 5 merged $S writer '["deploy-approved-by:dev-label","deploy-approved-by:dev-faked"]'),$(mr 9 opened bbbb writer '[]')]"
put "${P}_merge_requests_5_versions" '[{"created_at":"2026-11-02T10:00:00.000+01:00"},{"created_at":"2026-11-01T10:00:00Z"}]'
note() { printf '{"system":%s,"body":"%s","created_at":"%s","author":{"username":"%s"}}' "$1" "$2" "$3" "$4"; }
approved() { note true "approved this merge request" "$2" "$1"; }
put "${P}_merge_requests_5_approvals" '{"approved_by":[{"user":{"username":"dev-ok"}},{"user":{"username":"dev-early"}},{"user":{"username":"dev-reporter"}},{"user":{"username":"writer"}},{"user":{"username":"me-gl"}},{"user":{"username":"dev-silent"}},{"user":{"username":"project_1_bot"}}]}'
put "${P}_merge_requests_5_notes" "[$(approved dev-ok 2026-11-03T10:00:00Z),$(note false 'looks right' 2026-11-03T10:01:00Z dev-ok),$(approved dev-early 2026-11-01T12:00:00Z),$(approved dev-reporter 2026-11-03T10:00:00Z),$(approved writer 2026-11-03T10:00:00Z),$(approved me-gl 2026-11-03T10:00:00Z),$(approved project_1_bot 2026-11-03T10:00:00Z)]"
ev() { printf '{"id":%s,"action":"%s","created_at":"2026-11-03T11:00:00Z","label":{"name":"deploy-approved-by:%s"},"user":{"username":"%s"}}' "$1" "$2" "$3" "$4"; }
put "${P}_merge_requests_5_resource_label_events" "[$(ev 1 add dev-label dev-label),$(ev 2 add dev-faked writer)]"
put "${P}_merge_requests_5_reviewers" '[{"user":{"username":"dev-no"},"state":"requested_changes"},{"user":{"username":"dev-ok"},"state":"approved"}]'
put "${P}_issues" '[]'
for u in dev-ok dev-early dev-label dev-faked dev-silent dev-no writer; do put "${P}_members_all_$u" "[{\"username\":\"$u\",\"access_level\":30,\"state\":\"active\"}]"; done
put "${P}_members_all_dev-reporter" '[{"username":"dev-reporter","access_level":20}]'

export DEPLOYS_LIB=1
# shellcheck source=../deploys
. ./deploys; set +e
ask() { team_approvals gitlab.com/g/app "$S" dev-one false "${1:-false}" false "${2:-false}"; }
a="$(ask)"
expect "approval and own label count; early, reporter, author, self, bot, undated and faked do not" "$(jq -c '[.have[].user] | sort' <<< "$a")" '["dev-label","dev-ok"]'
expect "only the merge request whose head is the commit" "$(jq -c '[.prs[].number]' <<< "$a")" '[5]'
expect "no changes requested unless asked" "$(jq -c '.blocked' <<< "$a")" '[]'
expect "blockOnChangesRequested names the reviewer" "$(ask false true | jq -c '[.blocked[].user]')" '["dev-no"]'
expect "approvalComment wants a written note" "$(ask true | jq -c '[[.have[].user], [.unexplained[].user]]')" '[["dev-ok"],["dev-label"]]'
expect "GitLab not readable is an error, not an empty list" "$(GL_DOWN=approvals ask | jq -r 'has("error")')" "true"
expect "members not readable: that person does not count" "$(GL_DOWN=members ask | jq -c '.have')" '[]'

overrides() { echo "{\"projects\":{\"web\":{$1}}}" > "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"; }
gate() { (team_gate vercel web gitlab.com/g/app main) 2>&1; }
overrides '"approvals":2'
out="$(gate)"; rc=$?
expect "gate: two approvals let it through, pinned to the commit" "$rc:$(echo "$out" | tail -n 1)" "0:$S"
overrides '"approvals":3'
out="$(gate)"; rc=$?
expect "gate: one short is refused and names the merge request" "$rc:$(echo "$out" | grep -c 'approval of merge request !5')" "1:1"
overrides '"approvals":1,"requireCodeOwner":true'
out="$(gate)"; rc=$?
expect "gate: requireCodeOwner cannot be checked, so refused" "$rc:$(echo "$out" | grep -c 'cannot be checked on GitLab')" "1:1"
overrides '"approvals":1'
out="$(GL_DOWN=versions gate)"; rc=$?
expect "gate: GitLab down is refused" "$rc:$(echo "$out" | grep -c 'GitLab could not be read')" "1:1"
overrides '"approvals":1,"repo":"gitlab.com/g/app"'
j="$(team_ask web 1 --no-journal 2>&1)"
expect "team ask reads GitLab too" "$(jq -c '[.ready, .sha == "'$S'"]' <<< "$j")" '[true,true]'

# What waits is kept five minutes (gitlab_cached), a failed answer is not.
put cached_thing '{"n":1}'
c() { gitlab_cached 5 gitlab.com "cached/thing" 2>/dev/null; }
first="$(c)"; put cached_thing '{"n":2}'
expect "a second ask within the time is answered from the cache" "$first $(c)" '{"n":1} {"n":1}'
find "$DEPLOYS_CONFIG/cache/gitlab-api" -type f -exec touch -t 202001010000 {} +
expect "after it, GitLab is asked again" "$(c)" '{"n":2}'
rm "$API/cached_thing.json"; rm -rf "$DEPLOYS_CONFIG/cache/gitlab-api"
expect "a failed answer is not kept" "$(c)$(ls "$DEPLOYS_CONFIG/cache/gitlab-api" 2>/dev/null | wc -l | tr -d ' ')" "0"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }

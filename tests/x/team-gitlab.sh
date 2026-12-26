#!/bin/bash
# The two-person rule on a GitLab repo (lib/team-gitlab.sh): approvals of merge requests, labels, requests for changes,
# with a made-up gitlab_api. No network.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW="tue 10:00 2026-11-10"
export GL="$tmp/gl"; mkdir -p "$GL"
printf '{"projects":{"shop":{"repo":"gitlab.com/acme/shop","approvals":1}}}' > "$DEPLOYS_CONFIG/overrides.json"
sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
put() { printf '%s' "$2" > "$GL/$1"; }
put user '{"username":"me"}'
put head "{\"id\":\"$sha\"}"
put mrs '[{"iid":5,"web_url":"u5","author":{"username":"author"},"labels":[]}]'
put approvals '{"approved_by":[{"user":{"username":"ann","id":1}},{"user":{"username":"me","id":2}},{"user":{"username":"author","id":3}},{"user":{"username":"guest","id":4}},{"user":{"username":"project_1_bot","id":5}}]}'
put notes '[{"system":true,"author":{"username":"ann"},"body":"approved this merge request","created_at":"2026-11-10T09:00:00.000Z"}]'
put versions '[{"created_at":"2026-11-10T08:00:00.000Z"}]'
put reviewers '[]'
put issues '[]'
put events '[]'
cat > "$tmp/fake.sh" <<'F'
gitlab_api() {
  local f
  case "$2" in
    user) f=user ;;
    */repository/commits/main) f=head ;;
    */merge_requests\?*) f=mrs ;;
    */approvals) f=approvals ;;
    */notes*) f=notes ;;
    */versions*) f=versions ;;
    */reviewers) f=reviewers ;;
    */resource_label_events*) f=events ;;
    */issues\?*) f=issues ;;
    */members/all/4) echo '{"access_level":10}'; return 0 ;;
    */members/all/*) echo '{"access_level":40}'; return 0 ;;
    *) echo "gitlab: HTTP 404: unknown path $2" >&2; return 1 ;;
  esac
  [ -f "$GL/$f" ] || { echo "gitlab: HTTP 500: down" >&2; return 1; }
  cat "$GL/$f"
}
F
ap() { ( DEPLOYS_LIB=1 . ./deploys; . "$tmp/fake.sh"; team_approvals gitlab.com/acme/shop "$sha" me "${1:-false}" "${2:-false}" ) 2>&1; }
j="$(ap)"
expect "counts: not you, not the author, not a bot, not a guest" "$(jq -c '[.have[].user]' <<< "$j")" '["ann"]'
expect "with the time of the approval note and the merge request" "$(jq -c '[.have[0].at, .have[0].via, .prs[0].number]' <<< "$j")" '["2026-11-10T09:00:00Z","approval of MR !5",5]'
expect "dismissStale: after the last push it counts" "$(ap true | jq '.have | length')" 1
put versions '[{"created_at":"2026-11-10T09:30:00.000Z"},{"created_at":"2026-11-10T08:00:00.000Z"}]'
expect "dismissStale: pushed after the approval it does not" "$(ap true | jq '.have | length')" 0
expect "approvalComment: no written comment, not counted" "$(ap false true | jq -c '[(.have | length), [.unexplained[].user]]')" '[0,["ann"]]'
put reviewers '[{"user":{"username":"bob","id":7},"state":"requested_changes"}]'
expect "a request for changes blocks" "$(ap | jq -c '[.blocked[].user]')" '["bob"]'
put reviewers '[]'
# the label, added by the person it names, on an issue that names the commit
put approvals '{"approved_by":[]}'
put issues "[{\"iid\":9,\"web_url\":\"i9\",\"title\":\"ship ${sha:0:12}\",\"labels\":[\"deploy-approved-by:cara\"]}]"
put events '[{"action":"add","label":{"name":"deploy-approved-by:cara"},"user":{"username":"cara","id":8},"created_at":"2026-11-10T09:00:00Z"}]'
expect "a label added by its person counts" "$(ap | jq -c '[.have[] | .user, .via]')" '["cara","label on issue #9"]'
put events '[{"action":"add","label":{"name":"deploy-approved-by:cara"},"user":{"username":"eve","id":8},"created_at":"2026-11-10T09:00:00Z"}]'
expect "a label added by someone else does not" "$(ap | jq '.have | length')" 0
rm "$GL/reviewers"
expect "what cannot be read is an error, not no approvals" "$(ap | jq -r '.error | startswith("reviewers of !5")')" true
put reviewers '[]'
# the gate: refused without, through with one
put events '[]'; put issues '[]'
gate() { ( DEPLOYS_LIB=1 . ./deploys; . "$tmp/fake.sh"; team_gate vercel shop gitlab.com/acme/shop main ) 2>&1; }
o="$(gate)"; rc=$?
expect "gate: refused without an approval" "$rc" 1
has "gate: says why" "$o" "Approvals for shop"
put approvals '{"approved_by":[{"user":{"username":"ann","id":1}}]}'
o="$(gate)"; rc=$?
expect "gate: approved, the commit is pinned" "$rc:$(printf '%s\n' "$o" | tail -1)" "0:$sha"
has "gate: says who" "$o" "approved by ann"
[ "$fails" = 0 ] && echo "team-gitlab: all ok"; exit "$fails"

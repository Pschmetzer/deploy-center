# shellcheck shell=bash
# lib/gitlab-approvals.sh - the two-person rule for GitLab repos: the same answer team_approvals gives for GitHub
# ({have, prs, blocked, unexplained?} or {error, …}), counted from merge request approvals and deploy-approved-by labels.
# Sourced by lib/team-approvals.sh; uses gitlab_api, gitlab_enc, gitlab_project, gitlab_user of lib/githost.sh.
#
# What counts:
# - Only merge requests whose head, merge or squash commit is the commit itself. GitLab lists every MR that merely
#   contains a commit, and an approval of a later, unrelated MR approves nothing.
# - An approval (or label) given after the MR's last push (its newest version), by someone who may push (Developer or
#   higher) and is neither you, the MR's author nor a bot. One whose time GitLab does not tell does not count.
# - A label deploy-approved-by:<user> added by that user, on such an MR or on an open issue naming the commit.

# gitlab_list <host> <path with ?query>: every item of a list, up to 5 pages of 100. Fails as gitlab_api does, and
# when a page is no list, or when there is more than was read (an answer cut short is not an answer).
gitlab_list() {
  local page chunk all="" n=0
  for page in 1 2 3 4 5; do
    chunk="$(gitlab_api "$1" "$2&per_page=100&page=$page")" || return 1
    n="$(printf '%s' "$chunk" | jq 'if type == "array" then length else error("not a list") end' 2>/dev/null)" || { echo "gitlab: no list from $2" >&2; return 1; }
    all="$all$(printf '%s' "$chunk" | jq -c '.[]')"$'\n'
    [ "$n" -ge 100 ] || break
  done
  [ "$n" -lt 100 ] || { echo "gitlab: more than 500 entries at $2" >&2; return 1; }
  printf '%s' "$all" | jq -s -c .
}

# gitlab_can_write <host> <project id> <username>: Developer (30) or higher, inherited memberships included.
# 1: may not; 2: GitLab did not say.
gitlab_can_write() {
  local m; m="$(gitlab_list "$1" "projects/$2/members/all?query=$(gitlab_enc "$3")" 2>/dev/null)" || return 2
  jq -e --arg u "$3" 'any(.[]; (.username | ascii_downcase) == ($u | ascii_downcase) and .access_level >= 30 and ((.state // "active") == "active"))' <<< "$m" >/dev/null || return 1
}

# gitlab_approvals <slug> <sha> <github login of the deployer> <approvalComment> <blockOnChangesRequested>
gitlab_approvals() {
  local repo="$1" sha="$2" gh="${3:-}" why="${4:-false}" blk="${5:-false}" host id me e raw mrs
  local have='[]' blocked='[]' prs
  read -r host id < <(gitlab_project "$repo")
  e="$(mktemp)"
  me="$(gitlab_user)"
  [ -n "$me" ] || { echo "GitLab cannot tell who you are (glab auth login, or deploys gitlab set-token)" > "$e"; team_unread "$e"; return 0; }
  if ! raw="$(gitlab_list "$host" "projects/$id/repository/commits/$sha/merge_requests?state=all" 2>"$e")"; then team_unread "$e" "merge requests"; return 0; fi
  mrs="$(jq -c --arg s "$sha" '[.[] | select((.state == "opened" or .state == "merged") and ([.sha, .merge_commit_sha, .squash_commit_sha] | index($s)) != null)
    | {number:.iid, url:.web_url, author:(.author.username // ""), labels:(.labels // [])}]' <<< "$raw")"
  prs="$(jq -c '[.[] | {number, url}]' <<< "$mrs")"
  local n author url pushed appr notes events reviewers
  for n in $(jq -r '.[].number' <<< "$mrs"); do
    author="$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .author' <<< "$mrs")"
    url="$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .url' <<< "$mrs")"
    if ! raw="$(gitlab_list "$host" "projects/$id/merge_requests/$n/versions?" 2>"$e")"; then team_unread "$e" "versions of !$n"; return 0; fi
    pushed="$(jq -r "$GITLAB_JQ"'[.[].created_at | gldate] | max // empty' <<< "$raw")"
    [ -n "$pushed" ] || { echo "GitLab does not say when it was last pushed to" > "$e"; team_unread "$e" "!$n"; return 0; }
    if ! appr="$(gitlab_api "$host" "projects/$id/merge_requests/$n/approvals" 2>"$e")"; then team_unread "$e" "approvals of !$n"; return 0; fi
    if ! notes="$(gitlab_list "$host" "projects/$id/merge_requests/$n/notes?sort=desc" 2>"$e")"; then team_unread "$e" "notes of !$n"; return 0; fi
    if ! events="$(gitlab_list "$host" "projects/$id/merge_requests/$n/resource_label_events?" 2>"$e")"; then team_unread "$e" "labels of !$n"; return 0; fi
    have="$(jq -c --argjson have "$have" --argjson a "$appr" --argjson notes "$notes" --argjson ev "$events" --argjson n "$n" \
      --arg url "$url" --arg author "$author" --argjson pushed "$pushed" --argjson mrs "$mrs" "$GITLAB_JQ$GITLAB_LABEL_JQ"'
      def said($u): any($notes[]; (.system | not) and ((.author.username // "") | ascii_downcase) == ($u | ascii_downcase) and ((.body // "") | gsub("\\s"; "")) != "");
      def one($u; $via; $at): select($at != null and ($at | gldate) >= $pushed and (($u | ascii_downcase) != ($author | ascii_downcase)))
        | {user:$u, via:$via, url:$url, at:($at | gldate | todateiso8601)} + (if said($u) then {} else {nr:true} end);
      $have
      + [($a.approved_by // [])[].user.username as $u
         | ([$notes[] | select(.system and .body == "approved this merge request" and .author.username == $u) | .created_at] | max) as $at
         | one($u; "approval on MR !\($n)"; $at)]
      + [($mrs[] | select(.number == $n) | .labels[] | select(startswith("deploy-approved-by:"))) as $l
         | $l[19:] as $u | label_at($ev; $l; $u) as $at | one($u; "label on MR !\($n)"; $at)]' <<< 'null' 2>"$e")" \
      || { team_unread "$e" "!$n"; return 0; }
    if [ "$blk" = true ]; then
      if ! reviewers="$(gitlab_list "$host" "projects/$id/merge_requests/$n/reviewers?" 2>"$e")"; then team_unread "$e" "reviewers of !$n"; return 0; fi
      blocked="$(jq -c --argjson b "$blocked" --argjson n "$n" --arg url "$url" \
        '$b + [.[] | select(.state == "requested_changes") | {user:.user.username, via:"changes requested on MR !\($n)", url:$url, at:null}]' <<< "$reviewers")"
    fi
  done
  # Labels on open issues that name the commit (by at least 12 characters).
  local issues item num lbl who at
  if ! issues="$(gitlab_list "$host" "projects/$id/issues?state=opened&search=${sha:0:12}&in=title,description" 2>"$e")"; then team_unread "$e" "issues"; return 0; fi
  while IFS=$'\t' read -r num item lbl; do
    [ -n "$lbl" ] || continue
    who="${lbl#deploy-approved-by:}"
    if ! events="$(gitlab_list "$host" "projects/$id/issues/$num/resource_label_events?" 2>"$e")"; then team_unread "$e" "labels of #$num"; return 0; fi
    at="$(jq -r --arg l "$lbl" --arg u "$who" "$GITLAB_LABEL_JQ"'label_at(.; $l; $u) // empty' <<< "$events")"
    [ -n "$at" ] || continue
    local nr=false
    if [ "$why" = true ]; then
      if ! notes="$(gitlab_list "$host" "projects/$id/issues/$num/notes?sort=desc" 2>"$e")"; then team_unread "$e" "notes of #$num"; return 0; fi
      jq -e --arg u "$who" 'any(.[]; (.system | not) and ((.author.username // "") | ascii_downcase) == ($u | ascii_downcase) and ((.body // "") | gsub("\\s"; "")) != "")' <<< "$notes" >/dev/null || nr=true
    fi
    have="$(jq -c --arg u "$who" --arg via "label on #$num" --arg url "$item" --arg at "$at" --argjson nr "$nr" "$GITLAB_JQ"'
      . + [{user:$u, via:$via, url:$url, at:($at | gldate | todateiso8601)} + (if $nr then {nr:true} else {} end)]' <<< "$have")"
  done < <(jq -r --arg s "${sha:0:12}" '.[] | select(((.title // "") + " " + (.description // "")) | contains($s)) | . as $i
    | (.labels // [])[] | select(startswith("deploy-approved-by:")) | "\($i.iid)\t\($i.web_url)\t\(.)"' <<< "$issues")
  # Neither you (under either login) nor a bot; then only people who may push.
  have="$(jq -c --arg me "$me" --arg gh "$gh" "$GITLAB_JQ"'[.[] | (.user | ascii_downcase) as $u
    | select($u != ($me | ascii_downcase) and $u != ($gh | ascii_downcase) and ({username:.user} | glbot | not))]' <<< "$have")"
  local kept='[]' kblocked='[]' u rc
  for u in $(jq -r '.[].user' <<< "$have" | sort -u); do
    rc=0; gitlab_can_write "$host" "$id" "$u" || rc=$?
    [ "$rc" = 0 ] || continue
    kept="$(jq -c --arg u "$u" --argjson have "$have" '. + [$have[] | select(.user == $u)]' <<< "$kept")"
  done
  for u in $(jq -r '.[].user' <<< "$blocked" | sort -u); do
    rc=0; gitlab_can_write "$host" "$id" "$u" || rc=$?
    [ "$rc" != 2 ] || { echo "the permission of $u could not be read" > "$e"; team_unread "$e"; return 0; }
    [ "$rc" = 0 ] || continue
    kblocked="$(jq -c --arg u "$u" --argjson b "$blocked" '. + [$b[] | select(.user == $u)]' <<< "$kblocked")"
  done
  rm -f "$e"
  jq -n -c --argjson have "$kept" --argjson prs "$prs" --argjson blocked "$kblocked" --argjson why "$why" '
    (if $why then [$have[] | select(.nr | not)] else [$have[] | del(.nr)] end | unique_by(.user | ascii_downcase)) as $ok
    | {have:$ok, prs:$prs, blocked:($blocked | unique_by(.user | ascii_downcase))}
    + (if $why then {unexplained:([$have[] | select(.nr) | del(.nr) | select((.user | ascii_downcase) as $u | [$ok[].user | ascii_downcase] | index($u) | not)]
         | unique_by(.user | ascii_downcase))} else {} end)'
}

# jq: when <user> added <label> themself, and it is still on: the newest event of that label is their "add".
GITLAB_LABEL_JQ='def label_at($ev; $l; $u): [$ev[] | select((.label.name // "") == $l)] | sort_by(.id) | last
  | if . != null and .action == "add" and ((.user.username // "") | ascii_downcase) == ($u | ascii_downcase) then .created_at else null end;'

# The branch head on GitLab, or nothing.
gitlab_head_sha() {
  local host id; read -r host id < <(gitlab_project "$1")
  gitlab_api "$host" "projects/$id/repository/commits/$(gitlab_enc "$2")" 2>/dev/null | jq -r '.id // empty' 2>/dev/null
}

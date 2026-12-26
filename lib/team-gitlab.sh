# shellcheck shell=bash
# lib/team-gitlab.sh - the two-person rule (lib/team.sh) for a GitLab repo (a slug such as gitlab.com/group/name): who you
# are, the head of the branch, and who approved a commit, from the merge requests of it. The same answer as team_approvals
# gives for GitHub (lib/team-approvals.sh, which sources this file):
#   approval   an approval of a merge request of the commit (MR approvals), or the label deploy-approved-by:<username> added
#              by that user on such a merge request or on an open issue that names the commit
#   counts     not your own, not the merge request's author, not a bot, and only members with Developer or higher
#   dismissStale     only approvals given after the newest version (push) of the merge request
#   approvalComment  only with a written (not system) comment by that person there
#   blocked    a reviewer who asked for changes
# GitLab's approvals carry no time: it is the time of the "approved this merge request" note. Reads only; every answer that
# cannot be read is an {error}, never "no approvals". Uses gitlab_api, gitlab_project, gitlab_enc (lib/githost.sh).

team_is_gitlab() { declare -F githost_of >/dev/null && [ "$(githost_of "$1")" = gitlab ]; }

team_hostname() { if team_is_gitlab "$1"; then echo GitLab; else echo GitHub; fi; }
# team_gitlab_of <platform> <project>: the GitLab slug Vercel names for it (the providers pass GitHub repos only).
team_gitlab_of() {
  [ "$1" = vercel ] || return 0
  jq -r --arg p "$2" '.[$p] // {} | select(.type == "gitlab") | .repo // empty' "$REPOS" 2>/dev/null || true
}
team_codeowner_ok() {
  ! team_is_gitlab "$2" || die "\"requireCodeOwner\" for $1 is not checked for GitLab repos yet. Take it out of the file for this project; until then $1 is not deployed."
}

# team_gl_me <slug>: your username on that host, or nothing.
team_gl_me() {
  local host id
  read -r host id < <(gitlab_project "$1")
  gitlab_api "$host" user 2>/dev/null | jq -r '.username // empty' 2>/dev/null
}

# team_gl_head <slug> <branch>: the commit at its head, or nothing.
team_gl_head() {
  local host id
  read -r host id < <(gitlab_project "$1")
  gitlab_api "$host" "projects/$id/repository/commits/$(gitlab_enc "$2")" 2>/dev/null | jq -r '.id // empty' 2>/dev/null
}

# team_gl_get <what> <path>: one read into TEAM_GL_OUT (a JSON value); 1 with TEAM_GL_WHY set. Uses $host and $e of the caller.
team_gl_get() {
  if ! TEAM_GL_OUT="$(gitlab_api "$host" "$2" 2>"$e")" || ! jq -e . >/dev/null 2>&1 <<< "$TEAM_GL_OUT"; then
    TEAM_GL_WHY="$1: $(grep -v '^[[:space:]]*$' "$e" 2>/dev/null | tail -n 1 | cut -c1-200)"; return 1
  fi
}

# team_gl_level <user id>: 0 when that member may push (Developer or higher), 1 when not (not a member too), 2 unknown.
team_gl_level() {
  local out
  if out="$(gitlab_api "$host" "projects/$id/members/all/$1" 2>"$e")"; then
    jq -e '(.access_level // 0) >= 30' >/dev/null 2>&1 <<< "$out"
  elif grep -q 'HTTP 404' "$e"; then return 1
  else return 2; fi
}

# team_gl_labels <resource path> <via> <url> <since or ""> <me> <skip user>: the deploy-approved-by labels of one merge
# request or issue, as approvals, added by the person they name. Appends to $have; 1 when the events cannot be read.
team_gl_labels() {
  local got
  team_gl_get "label events of $2" "$1/resource_label_events?per_page=100" || return 1
  got="$(jq -c --arg via "label on $2" --arg url "$3" --arg since "$4" --arg me "$5" --arg skip "$6" '
    def t: sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z");
    [.[] | select((.label.name // "") | startswith("deploy-approved-by:"))] | group_by(.label.name)
    | map(max_by(.created_at) | select(.action == "add")
        | (.label.name | ltrimstr("deploy-approved-by:") | ascii_downcase) as $who
        | select((.user.username // "" | ascii_downcase) == $who and $who != ($me | ascii_downcase) and $who != ($skip | ascii_downcase))
        | select($since == "" or ((.created_at // "" | t) >= ($since | t)))
        | {user: .user.username, id: .user.id, via: $via, url: $url, at: (.created_at | t)})' <<< "$TEAM_GL_OUT")" \
    || { TEAM_GL_WHY="label events of $2: no readable answer"; return 1; }
  have="$(jq -c --argjson g "$got" '. + $g' <<< "$have")"
}

# team_gl_mr <number> <author> <url> <stale> <why>: the approvals, requests for changes and labels of one merge request.
team_gl_mr() {
  local n="$1" author="$2" url="$3" since="" notes approved got
  if [ "$4" = true ]; then
    team_gl_get "versions of !$n" "projects/$id/merge_requests/$n/versions?per_page=100" || return 1
    since="$(jq -r 'map(.created_at) | max // empty' <<< "$TEAM_GL_OUT")"
    [ -n "$since" ] || { TEAM_GL_WHY="versions of !$n: none named"; return 1; }
  fi
  team_gl_get "approvals of !$n" "projects/$id/merge_requests/$n/approvals" || return 1
  approved="$(jq -c '[.approved_by[]?.user | {username, id, bot: (.bot // false)}]' <<< "$TEAM_GL_OUT")"
  team_gl_get "comments of !$n" "projects/$id/merge_requests/$n/notes?sort=desc&order_by=created_at&per_page=100" || return 1
  notes="$TEAM_GL_OUT"
  got="$(jq -c --argjson notes "$notes" --arg me "$me" --arg author "$author" --arg since "$since" --arg url "$url" --arg n "$n" '
    def t: sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z");
    def low: ascii_downcase;
    map(select((.bot | not) and ((.username | low) != ($me | low)) and ((.username | low) != ($author | low)))
      | .username as $u
      | ([$notes[] | select(.system == true and (.author.username | low) == ($u | low) and (.body == "approved this merge request"))
          | .created_at | t] | max) as $at
      | select($since == "" or ($at != null and $at >= ($since | t)))
      | {user: $u, id, via: "approval of MR !\($n)", url: $url, at: $at}
        + (if any($notes[]; .system != true and (.author.username | low) == ($u | low) and ((.body // "") | gsub("\\s"; "")) != "") then {} else {nr: true} end))' <<< "$approved")" \
    || { TEAM_GL_WHY="approvals of !$n: no readable answer"; return 1; }
  [ "$5" = true ] || got="$(jq -c 'map(del(.nr))' <<< "$got")"
  have="$(jq -c --argjson g "$got" '. + $g' <<< "$have")"
  team_gl_get "reviewers of !$n" "projects/$id/merge_requests/$n/reviewers" || return 1
  blocked="$(jq -c --argjson r "$TEAM_GL_OUT" --arg me "$me" --arg url "$url" --arg n "$n" '
    . + [$r[] | select(.state == "requested_changes" and ((.user.username | ascii_downcase) != ($me | ascii_downcase)))
         | {user: .user.username, id: .user.id, via: "changes requested on MR !\($n)", url: $url, at: null}]' <<< "$blocked")" || return 1
}

# team_gl_approvals <slug> <sha> <me> <dismissStale> <approvalComment>: see team_approvals.
team_gl_approvals() {
  local sha="$2" me="$3" stale="${4:-false}" why="${5:-false}" host id e have='[]' blocked='[]' mrs issues n author url before rc u uid
  read -r host id < <(gitlab_project "$1")
  e="$(mktemp)"
  team_gl_fail() { jq -nc --arg w "${TEAM_GL_WHY:-no readable answer}" '{error: $w, have: [], prs: []}'; rm -f "$e"; }
  team_gl_get "merge requests of the commit" "projects/$id/repository/commits/$sha/merge_requests?per_page=100" || { team_gl_fail; return 0; }
  mrs="$(jq -c '[.[] | {number: .iid, url: .web_url, author: (.author.username // ""), labels: (.labels // [])}]' <<< "$TEAM_GL_OUT" 2>/dev/null)" || { team_gl_fail; return 0; }
  while IFS=$'\t' read -r n author url; do
    [ -n "$n" ] || continue
    before="$(jq length <<< "$have")"
    team_gl_mr "$n" "$author" "$url" "$stale" "$why" || { team_gl_fail; return 0; }
    jq -e --argjson n "$n" 'any(.[]; .number == $n and any(.labels[]; startswith("deploy-approved-by:")))' >/dev/null <<< "$mrs" || continue
    local since=""
    if [ "$stale" = true ]; then
      team_gl_get "versions of !$n" "projects/$id/merge_requests/$n/versions?per_page=100" || { team_gl_fail; return 0; }
      since="$(jq -r 'map(.created_at) | max // empty' <<< "$TEAM_GL_OUT")"
    fi
    before="$(jq length <<< "$have")"
    team_gl_labels "projects/$id/merge_requests/$n" "MR !$n" "$url" "$since" "$me" "$author" || { team_gl_fail; return 0; }
    # approvalComment: a label counts with a written comment by the same person there.
    if [ "$why" = true ] && [ "$(jq length <<< "$have")" -gt "$before" ]; then
      team_gl_get "comments of !$n" "projects/$id/merge_requests/$n/notes?sort=desc&order_by=created_at&per_page=100" || { team_gl_fail; return 0; }
      have="$(jq -c --argjson k "$before" --argjson notes "$TEAM_GL_OUT" '.[:$k] + [.[$k:][] | .user as $u
        | . + (if any($notes[]; .system != true and (.author.username | ascii_downcase) == ($u | ascii_downcase) and ((.body // "") | gsub("\\s"; "")) != "") then {} else {nr: true} end)]' <<< "$have")"
    fi
  done < <(jq -r '.[] | [.number, .author, .url] | @tsv' <<< "$mrs")
  # Open issues that name the commit (12 characters at least), with the label.
  team_gl_get "issues that name the commit" "projects/$id/issues?state=opened&search=${sha:0:12}&per_page=100" || { team_gl_fail; return 0; }
  issues="$(jq -c --arg s "${sha:0:12}" '[.[] | select(((.title // "") + " " + (.description // "")) | contains($s))
    | select(any(.labels[]?; startswith("deploy-approved-by:"))) | {number: .iid, url: .web_url}]' <<< "$TEAM_GL_OUT")"
  while IFS=$'\t' read -r n url; do
    [ -n "$n" ] || continue
    before="$(jq length <<< "$have")"
    team_gl_labels "projects/$id/issues/$n" "issue #$n" "$url" "" "$me" "" || { team_gl_fail; return 0; }
    if [ "$why" = true ] && [ "$(jq length <<< "$have")" -gt "$before" ]; then
      team_gl_get "comments of issue #$n" "projects/$id/issues/$n/notes?sort=desc&order_by=created_at&per_page=100" || { team_gl_fail; return 0; }
      have="$(jq -c --argjson k "$before" --argjson notes "$TEAM_GL_OUT" '.[:$k] + [.[$k:][] | .user as $u
        | . + (if any($notes[]; .system != true and (.author.username | ascii_downcase) == ($u | ascii_downcase) and ((.body // "") | gsub("\\s"; "")) != "") then {} else {nr: true} end)]' <<< "$have")"
    fi
  done < <(jq -r '.[] | [.number, .url] | @tsv' <<< "$issues")
  # Only members who may push count, and only they can block. A bot account never approves.
  for u in approval blocked; do
    local list="$have" kept='[]'
    [ "$u" = approval ] || list="$blocked"
    for uid in $(jq -r '.[].id | select(. != null)' <<< "$list" | sort -u); do
      rc=0; team_gl_level "$uid" || rc=$?
      [ "$rc" != 2 ] || { TEAM_GL_WHY="the role of a member could not be read"; team_gl_fail; return 0; }
      [ "$rc" != 0 ] || kept="$(jq -c --argjson i "$uid" --argjson l "$list" '. + [$l[] | select(.id == $i)]' <<< "$kept")"
    done
    if [ "$u" = approval ]; then have="$kept"; else blocked="$kept"; fi
  done
  rm -f "$e"
  jq -nc --argjson have "$have" --argjson prs "$mrs" --argjson blocked "$blocked" --argjson why "$why" '
    def bot: .user | test("\\[bot\\]|^(project|group)_[0-9]+_bot|dependabot|renovate"; "i");
    [$have[] | select(bot | not) | del(.id)] as $all
    | (if $why then [$all[] | select(.nr | not)] else [$all[] | del(.nr)] end | unique_by(.user | ascii_downcase)) as $ok
    | {have: $ok, prs: [$prs[] | {number, url}], blocked: ([$blocked[] | del(.id)] | unique_by(.user | ascii_downcase))}
    + (if $why then {unexplained: ([$all[] | select(.nr) | del(.nr) | select((.user | ascii_downcase) as $u | [$ok[].user | ascii_downcase] | index($u) | not)]
         | unique_by(.user | ascii_downcase))} else {} end)'
}

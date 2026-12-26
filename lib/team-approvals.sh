# shellcheck shell=bash
# lib/team-approvals.sh - who approved a commit: reviews and deploy-approved-by labels on GitHub, counted for the
# two-person rule of lib/team.sh (team_gate, team_ask), which sources it. Kept apart so team.sh stays under its line ceiling
# (scripts/check-size.sh). ios/App/TeamRules.swift counts the same way (tests/ios-rule-tests.sh holds both to one set of cases).

# GitLab repos: merge request approvals instead of reviews (lib/team-gitlab.sh).
# shellcheck source=lib/team-gitlab.sh
. "${BASH_SOURCE[0]%/*}/team-gitlab.sh"

# Whether <login> may push to <repo> (admin, maintain or write). An approval from a triage or
# read-only account is no approval. 1: may not push (404 too); 2: GitHub did not say.
team_can_write() {
  local role e rc=2; e="$(mktemp)"
  if role="$(gh api "repos/$1/collaborators/$2/permission" --jq '.role_name // .permission // ""' 2>"$e")"; then
    case "${role%%$'\n'*}" in admin|maintain|write) rc=0 ;; *) rc=1 ;; esac
  elif grep -q 'HTTP 404' "$e"; then rc=1; fi
  rm -f "$e"
  return "$rc"
}

# team_unread <file with gh's message> [<what>]: the answer when GitHub could not be asked; removes the file.
team_unread() {
  jq -nc --arg w "$(grep -v '^[[:space:]]*$' "$1" | tail -n 1 | cut -c1-200)" --arg what "${2:-}" \
    '{error:((if $what == "" then "" else $what + ": " end) + (if $w == "" then "no readable answer" else $w end)), have:[], prs:[]}'
  rm -f "$1"
}

# team_read <error file> <address>: every page of it. HTTP 404 or 410 means there is nothing there; any other failure is 1,
# gh's message in <error file>: that is not "nothing there".
team_read() {
  local out
  if out="$(gh api --paginate "$2" 2>"$1")"; then printf '%s\n' "$out"; else grep -qE 'HTTP (404|410)' "$1"; fi
}

# team_label_fresh <repo> <prs json> <number> <labeled at>: for dismissStale. An issue's label stays (the issue names the
# commit); a pull request's counts only when it was added after the head commit, and both times are known.
# 1: does not count; 2: GitHub did not say when the head commit was made (gh's message on stderr).
team_label_fresh() {
  local head hd
  head="$(jq -r --argjson n "$3" '[.[] | select(.number == $n)][0] | if . == null then "issue" else (.head // "") end' <<< "$2")"
  [ "$head" != issue ] || return 0
  [ -n "$head" ] && [ -n "$4" ] || return 1
  hd="$(gh api "repos/$1/commits/$head" --jq '.commit.committer.date // .commit.author.date // ""')" || return 2
  hd="${hd%%$'\n'*}"
  [ -n "$hd" ] || return 1
  jq -en --arg a "$4" --arg h "$hd" '($a | fromdateiso8601) >= ($h | fromdateiso8601)' >/dev/null 2>&1
}

# team_labeled_issues <repo>: the open issues and pull requests with a deploy-approved-by label, as GitHub's pages. Asked
# label by label (the repo's own list of labels names them), so a repo with thousands of open issues does not send them all,
# with their texts, for each check. Labels GitHub does not list now: every open issue, as before; the caller filters both alike.
# 1 when a page could not be read (gh's message on stderr): that is not "no labels".
team_labeled_issues() {
  local names l
  if ! names="$(gh api --paginate "repos/$1/labels?per_page=100" 2>/dev/null | jq -s -r '
      if length > 0 and all(.[]; type == "array") then add | .[].name | select(startswith("deploy-approved-by:")) else error("no list") end' 2>/dev/null)"; then
    team_issue_pages "$1" ""; return
  fi
  while IFS= read -r l; do
    # A comma separates labels in the address; no login has one.
    case "$l" in ""|*,*) continue ;; esac
    team_issue_pages "$1" "&labels=$(jq -rn --arg l "$l" '$l | @uri')" || return 1
  done <<< "$names"
}
# team_issue_pages <repo> <more of the address>: the open issues. HTTP 410: the repo has issues switched off, so none.
team_issue_pages() {
  local e out; e="$(mktemp)"
  if out="$(gh api --paginate "repos/$1/issues?state=open&per_page=100$2" 2>"$e")"; then printf '%s\n' "$out"
  elif ! grep -q 'HTTP 410' "$e"; then cat "$e" >&2; rm -f "$e"; return 1; fi
  rm -f "$e"
}

team_approvals() {
  local repo="$1" sha="$2" me="$3" stale="${4:-false}" why="${5:-false}" mo="${6:-false}" prs issues have='[]' n raw e short
  ! team_is_gitlab "$repo" || { team_gl_approvals "$repo" "$sha" "$me" "$stale" "$why"; return; }
  # GitHub not readable is not "no approvals": the answer says so ({error}), and team_gate stops.
  e="$(mktemp)"
  if ! raw="$(gh api "repos/$repo/commits/$sha/pulls" 2>"$e")" || ! prs="$(jq -c '[.[] | {number, url:.html_url, head:(.head.sha // null), labels:[.labels[]?.name]}]' <<< "$raw" 2>/dev/null)"; then
    team_unread "$e"; return 0
  fi
  [ -n "$prs" ] || prs='[]'
  # Reviews: the newest state of each person who is not the deployer. An approval counts for what
  # it saw: a review of an older head (pushed to after the approval) does not approve the PR's
  # final content. (Checked when GitHub names both commits.)
  # Changes requested: the newest review of a person asks for changes (for blockOnChangesRequested; a dismissed one
  # reads DISMISSED and no longer counts). It blocks whatever commit it was given on.
  # dismissStale (4th argument true): a review counts only when GitHub names the commit it saw and that is the head, and a
  # label on a pull request only when it was added after the head commit (its time, as GitHub has it, is known).
  # A bot ("…[bot]") never approves, by review or label: a person does. membersOnly (6th argument true): a review counts only
  # when GitHub names its author OWNER or MEMBER of the organization, a label only when its person is a member (orgs/<owner>/members).
  # approvalComment (5th argument true): an approval counts only with a written reason, the text of the review or, for a
  # label, a comment by the same person on that issue or pull request. One without moves to .unexplained.
  local head rv blocked='[]'
  for n in $(jq -r '.[].number' <<< "$prs"); do
    head="$(jq -r --argjson n "$n" '[.[] | select(.number == $n)][0].head // ""' <<< "$prs")"
    # Reviews that cannot be read would also hide a request for changes: no answer, not an empty list.
    if ! raw="$(gh api --paginate "repos/$repo/pulls/$n/reviews" 2>"$e")" || ! rv="$(jq -s -c --arg me "$me" \
      '[.[][]? | select(.user.login and ((.user.login | ascii_downcase) != ($me | ascii_downcase)) and (.state != "COMMENTED"))]
       | group_by(.user.login) | map(max_by(.submitted_at // ""))' <<< "$raw" 2>/dev/null)"; then
      team_unread "$e" "reviews of #$n"; return 0
    fi
    have="$(jq -c --argjson have "$have" --argjson n "$n" --arg head "$head" \
      --argjson stale "$stale" --argjson mo "$mo" 'map(select(.state == "APPROVED" and ((.user.login | ascii_downcase | endswith("[bot]")) | not)))
       | map(select(($mo | not) or .author_association == "OWNER" or .author_association == "MEMBER"))
       | map(select(if $stale then ($head != "" and .commit_id == $head) else ($head == "" or .commit_id == null or .commit_id == $head) end))
       | $have + map({user:.user.login, via:"review on PR #\($n)", url:(.html_url // null), at:(.submitted_at // null)}
         + (if ((.body // "") | gsub("\\s"; "")) == "" then {nr:true} else {} end))' <<< "$rv" 2>/dev/null || echo "$have")"
    blocked="$(jq -c --argjson b "$blocked" --argjson n "$n" \
      '$b + [.[] | select(.state == "CHANGES_REQUESTED") | {user:.user.login, via:"changes requested on PR #\($n)", url:(.html_url // null), at:(.submitted_at // null)}]' <<< "$rv" 2>/dev/null || echo "$blocked")"
  done
  # Labels: on those PRs, and on open issues that name the commit.
  # An issue names the commit by at least 12 characters (7 collide too easily).
  short="${sha:0:12}"
  if ! raw="$(team_labeled_issues "$repo" 2>"$e")" || ! issues="$(jq -s -c --arg s "$short" \
      '[add // [] | .[] | select(((.title // "") + " " + (.body // "")) | contains($s)) | {number, url:.html_url, labels:[.labels[]?.name]}]' <<< "$raw" 2>/dev/null)"; then
    team_unread "$e" "approval labels"; return 0
  fi
  [ -n "$issues" ] || issues='[]'
  local item num lbl who by at rc
  while IFS=$'\t' read -r num item lbl; do
    [ -n "$lbl" ] || continue
    who="${lbl#deploy-approved-by:}"
    [ "$(printf '%s' "$who" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$me" | tr '[:upper:]' '[:lower:]')" ] || continue
    case "$(printf '%s' "$who" | tr '[:upper:]' '[:lower:]')" in *"[bot]") continue ;; esac
    if [ "$mo" = true ] && ! gh api "orgs/${repo%%/*}/members/$who" >/dev/null 2>"$e"; then
      ! grep -q 'HTTP 404' "$e" || continue   # not a member
      team_unread "$e" "membership of $who"; return 0
    fi
    raw="$(team_read "$e" "repos/$repo/issues/$num/events")" || { team_unread "$e" "labels of #$num"; return 0; }
    by="$(printf '%s\n' "$raw" \
      | jq -s -r --arg l "$lbl" '[.[][]? | select(.event == "labeled" and .label.name == $l)] | last | "\(.actor.login // "")\t\(.created_at // "")"' 2>/dev/null)"
    at="${by#*$'\t'}"; by="${by%%$'\t'*}"
    [ "$(printf '%s' "$by" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$who" | tr '[:upper:]' '[:lower:]')" ] || continue
    if [ "$stale" = true ]; then
      rc=0; team_label_fresh "$repo" "$prs" "$num" "$at" 2>"$e" || rc=$?
      [ "$rc" != 2 ] || { team_unread "$e" "head commit of #$num"; return 0; }
      [ "$rc" = 0 ] || continue
    fi
    local nr=false
    if [ "$why" = true ]; then
      raw="$(team_read "$e" "repos/$repo/issues/$num/comments")" || { team_unread "$e" "comments of #$num"; return 0; }
      [ "$(printf '%s\n' "$raw" | jq -s -r --arg u "$who" \
        '[.[][]? | select(((.user.login // "") | ascii_downcase) == ($u | ascii_downcase) and ((.body // "") | gsub("\\s"; "")) != "")] | length > 0' 2>/dev/null)" = true ] || nr=true
    fi
    have="$(jq -c --arg u "$who" --arg via "label on #$num" --arg url "$item" --arg at "$at" --argjson nr "$nr" \
      '. + [{user:$u, via:$via, url:$url, at:(if $at == "" then null else $at end)} + (if $nr then {nr:true} else {} end)]' <<< "$have")"
  done < <(jq -s -r 'add | unique_by(.number) | .[] | . as $i | .labels[] | select(startswith("deploy-approved-by:")) | "\($i.number)\t\($i.url)\t\(.)"' <(echo "$prs") <(echo "$issues"))
  # Only people who may push count, reviews and labels alike, and only they can block.
  local kept='[]' kblocked='[]' u
  for u in $(jq -r '.[].user' <<< "$have" | sort -u); do
    rc=0; team_can_write "$repo" "$u" 2>/dev/null || rc=$?
    [ "$rc" != 2 ] || { echo "the permission of $u could not be read" > "$e"; team_unread "$e"; return 0; }
    [ "$rc" = 0 ] || continue
    kept="$(jq -c --arg u "$u" --argjson have "$have" '. + [$have[] | select(.user == $u)]' <<< "$kept")"
  done
  for u in $(jq -r '.[].user' <<< "$blocked" | sort -u); do
    rc=0; team_can_write "$repo" "$u" 2>/dev/null || rc=$?
    [ "$rc" != 2 ] || { echo "the permission of $u could not be read" > "$e"; team_unread "$e"; return 0; }
    [ "$rc" = 0 ] || continue
    kblocked="$(jq -c --arg u "$u" --argjson b "$blocked" '. + [$b[] | select(.user == $u)]' <<< "$kblocked")"
  done
  rm -f "$e"
  # Without approvalComment a missing reason changes nothing; with it, a person counts once any approval of theirs has one.
  jq -n -c --argjson have "$kept" --argjson prs "$prs" --argjson blocked "$kblocked" --argjson why "$why" '
    (if $why then [$have[] | select(.nr | not)] else [$have[] | del(.nr)] end | unique_by(.user | ascii_downcase)) as $ok
    | {have:$ok, prs:[$prs[] | {number, url}], blocked:($blocked | unique_by(.user | ascii_downcase))}
    + (if $why then {unexplained:([$have[] | select(.nr) | del(.nr) | select((.user | ascii_downcase) as $u | [$ok[].user | ascii_downcase] | index($u) | not)]
         | unique_by(.user | ascii_downcase))} else {} end)'
}

# team_expire <effective> <project> <approvals>: with approvalsValidHours, the approvals older than that move
# from .have to .expired (with ageHours), and those whose time is not known (ageHours null).
team_expire() {
  local valid; valid="$(jq -r --arg p "$2" '.projects[$p].approvalsValidHours.value // empty' <<< "$1")"
  [ -n "$valid" ] || { printf '%s\n' "$3"; return 0; }
  case "$valid" in *[!0-9]*|0) die "\"approvalsValidHours\" for $2 is \"$valid\" ($(jq -r --arg p "$2" '.projects[$p].approvalsValidHours.from' <<< "$1")): it must be a whole number of hours (1 or more). Fix the file; until then $2 is not deployed." ;; esac
  jq -c --argjson now "$(team_now)" --argjson h "$valid" '
    def age: (.at | strings | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null | numbers | $now - .) // null;
    .validHours = $h | .expired = [.have[] | age as $a | select($a == null or $a > $h * 3600) | . + {ageHours:($a | if . then . / 3600 | floor else null end)}]
    | .have = [.have[] | age as $a | select($a != null and $a <= $h * 3600)]' <<< "$3"
}

# team_groups <effective> <project> <approvals> (IDEEN-74 item 189): with "approvalsFromGroups": N, the approvals that
# count must come from N different groups of "approverGroups" ({"dev": [logins], "ops": [logins]}, read from the team's
# file only). Adds groupsNeed, groupsHave and groupsMissing (group names) to <approvals>; without it nothing changes.
# A file that asks for more groups than it names can never be met: refused (exit 1), the deploy stays shut.
# <repo> (4th): for a GitLab repo a GitHub team names nobody, as a GitLab username is not a GitHub login.
team_groups() {
  local g n from
  g="$(jq -r --arg p "$2" '.projects[$p].approvalsFromGroups.value // 0' <<< "$1")"
  from="$(jq -r --arg p "$2" '.projects[$p].approvalsFromGroups.from // "default"' <<< "$1")"
  case "$g" in ''|0) printf '%s\n' "$3"; return 0 ;; *[!0-9]*) die "\"approvalsFromGroups\" for $2 is \"$g\" ($from): it must be a whole number (0, 1, 2 …). Fix the file; until then $2 is not deployed." ;; esac
  n="$(jq -r --arg p "$2" '.projects[$p].approverGroups.value // {} | if type == "object" then length else 0 end' <<< "$1")"
  [ "$n" -ge "$g" ] || die "\"approvalsFromGroups\" for $2 is $g ($from), but \"approverGroups\" in the team's file names $n group(s): it can never be met. Fix the file; until then $2 is not deployed."
  local twice; twice="$(jq -r --arg p "$2" '[.projects[$p].approverGroups.value | to_entries[] | .key as $g | .value[]? | strings | {l:ascii_downcase, g:$g}]
    | group_by(.l) | map(select(length > 1) | "\(.[0].l) (\(map(.g) | sort | join(", ")))") | join("; ")' <<< "$1")"
  [ -z "$twice" ] || die "\"approverGroups\" names one person in more than one group: $twice. Someone in two groups would cover both alone. Fix the file; until then $2 is not deployed."
  local gs t m members='{}'
  gs="$(jq -c --arg p "$2" '.projects[$p].approverGroups.value' <<< "$1")"
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    if team_is_gitlab "${4:-}"; then m='[]'
    elif ! m="$(team_members "$t")"; then
      # As with approvals GitHub does not give: nothing goes live, and with --force the team counts as empty.
      [ -n "${DEPLOYS_FORCE_REASON:-}" ] || die "The members of $t (\"approverGroups\") could not be read from GitHub (gh auth refresh -s read:org). Until then $2 is not deployed."
      m='[]'
    fi
    members="$(jq -c --arg t "$t" --argjson m "$m" '.[$t] = $m' <<< "$members")"
  done < <(jq -r '[.[] | arrays | .[] | strings | select(startswith("@")) | ascii_downcase] | unique[]' <<< "$gs")
  # One person covers one group, also when teams put them in several: those in the fewest groups are placed first.
  jq -c --argjson g "$g" --argjson gs "$gs" --argjson m "$members" '
    ([.have[] | .user | ascii_downcase] | unique) as $who
    | ($gs | to_entries | map({key, value:[.value[] | strings | ascii_downcase | if startswith("@") then ($m[.] // [])[] else . end]})) as $all
    | (reduce ($who | map(. as $u | {u:$u, g:[$all[] | select(.value | index($u)) | .key] | sort}) | sort_by([(.g | length), .u]))[] as $a
        ([]; . as $have | ($a.g - $have) as $free | if ($free | length) > 0 then . + [$free[0]] else . end)) as $cov
    | .groupsNeed = $g | .groupsHave = [$all[] | .key | select(IN($cov[]))]
    | .groupsMissing = ([$all[] | .key] - .groupsHave)' <<< "$3"
}

# team_gate_start <platform> <name> <id> [<sha>]: the two-person rule (and every other rule of team_gate) for a
# production start on the hosts whose provider does not call team_gate itself. Vercel, Render, Argo CD and Workers
# call it in their own start, so their <sha> comes back as given. Prints the commit to start, or nothing when the provider cannot
# be given one: such a host builds the newest commit, so the head of the branch is what is checked.
team_gate_start() {
  local plat="$1" name="$2" id="$3" sha="${4:-}" row repo ref got
  case "$plat" in vercel|render|argocd|workers) printf '%s' "$sha"; return 0 ;; esac
  team_on && is_provider "$plat" || { printf '%s' "$sha"; return 0; }   # no host of providers/: nothing to ask
  row="$(set -o pipefail; DEPLOYS_ONLY="$name" DEPLOYS_ONLY_ID="$id" "$SELF" "$plat" json </dev/null 2>/dev/null \
    | jq -ce --arg p "$name" --arg id "$id" '[.[] | select(.id == $id or .name == $p)][0] // {}')" \
    || die "$name could not be read from its host, so its approvals are unknown. Nothing was started."
  name="$(jq -r --arg n "$name" '.name // $n' <<< "$row")"
  repo="$(jq -r '.repo // ""' <<< "$row")"; ref="$(jq -r '.ref // "main"' <<< "$row")"
  got="$(team_gate "$plat" "$name" "$repo" "$ref" "$sha")" || return 1
  if meta_flag "$plat" sha; then printf '%s' "$got"; fi
}

# team_gate_words <platform> <name> <id> <the words of `<p> deploy`…>: team_gate_start for that command. Prints the commit
# to add as --sha, nothing when there is none to add (a host that asks itself, or a --sha already among the words).
team_gate_words() {
  local p="$1" name="$2" id="$3" sha="" prev="" a got; shift 3
  case "$p" in vercel|render) return 0 ;; esac
  for a in "$@"; do [ "$prev" != --sha ] || sha="$a"; prev="$a"; done
  got="$(team_gate_start "$p" "$name" "$id" "$sha")" || return 1
  [ -n "$sha" ] || printf '%s' "$got"
}

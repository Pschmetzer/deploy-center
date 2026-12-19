# shellcheck shell=bash
# lib/teamask.sh — `deploys team ask`: what a production deploy still needs, to send to the people who can approve it.
# Sourced by lib/team.sh (moved out of it: the file had grown past its size limit). Starts nothing.

# team_ask <project> [json]: what a production deploy of <project> still needs, to send to the people who
# can approve it (integrations/notify/notify.sh --ask posts it, with the pull request as the button).
# The branch head is the commit asked about; the ask is written to the team journal. Starts nothing.
team_ask() {
  local p="$1" js="${2:-}" eff plat repo ref need sha me a
  [ -n "$p" ] || die "Usage: deploys team ask <project> [--json]"
  eff="$(team_effective)" || die "Could not work out the team config (see above)"
  jq -e --arg p "$p" '.projects | has($p)' <<< "$eff" >/dev/null || die "$p is not in the team config (deploys config lists the projects)"
  plat="$(jq -r --arg p "$p" '.projects[$p].platform.value // ""' <<< "$eff")"
  repo="$(jq -r --arg p "$p" '.projects[$p].repo.value // ""' <<< "$eff")"
  ref="$(jq -r --arg p "$p" '.projects[$p].branch.value // "main"' <<< "$eff")"
  need="$(jq -r --arg p "$p" '.projects[$p].approvals.value // 0' <<< "$eff")"
  case "$need" in ''|*[!0-9]*) die "\"approvals\" for $p is \"$need\": it must be a whole number (0, 1, 2 …)" ;; esac
  # phone: whether the iPhone app may deploy it to production ("iphone" in deploy-center.json); the app checks it itself.
  local phone; phone="$(jq -c --arg p "$p" '.projects[$p].iphone // null | {allowDeploy:(.value.allowDeploy != false), hours:(.value.hours // null), allowRollback:(.value.allowRollback != false),
    biometricsOnly:(.value.biometricsOnly == true), maxBulk:(.value.maxBulk // null), breakGlassPerDay:(.value.breakGlassPerDay // null)}
    + (if . then {from} else {} end)' <<< "$eff")"
  if [ "$((10#$need))" -lt 1 ]; then
    if [ -n "$js" ]; then jq -nc --arg p "$p" --argjson ph "$phone" '{project:$p, need:0, ready:true, phone:$ph}'
    else echo "$p needs no approval."; team_phone_line "$phone"; fi
    return 0
  fi
  type -P gh >/dev/null 2>&1 || die "Asking for approvals needs the gh CLI"
  [ -n "$repo" ] || die "$p needs $need approval(s), but no GitHub repo is known for it"
  me="$(jq -r '.me // ""' <<< "$eff")"; [ -n "$me" ] || die "gh cannot tell who you are. Run: gh auth login"
  sha="$(gh api "repos/$repo/commits/$ref" --jq .sha 2>/dev/null | head -n 1)"
  [ -n "$sha" ] || die "The head of $repo $ref could not be read"
  a="$(team_approvals "$repo" "$sha" "$me" "$(jq -r --arg p "$p" '.projects[$p].dismissStale.value == true' <<< "$eff")" \
    "$(jq -r --arg p "$p" '.projects[$p].approvalComment.value == true' <<< "$eff")")"
  [ -z "$(jq -r '.error // empty' <<< "$a")" ] || die "GitHub could not be read to check the approvals of $p ($(jq -r .error <<< "$a"))"
  a="$(team_expire "$eff" "$p" "$a")" || exit 1
  # blockOnChangesRequested: who asked for changes is named, and the commit is not ready until that is resolved.
  local blk=false
  [ "$(jq -r --arg p "$p" '.projects[$p].blockOnChangesRequested.value // false' <<< "$eff")" = true ] && blk=true
  a="$(jq -c --arg p "$p" --arg pl "$plat" --arg r "$repo" --arg b "$ref" --arg sha "$sha" --arg me "$me" --argjson need "$((10#$need))" --argjson blk "$blk" '
    (if $blk then (.blocked // []) else [] end) as $cr
    | {project:$p, platform:$pl, repo:$r, branch:$b, sha:$sha, by:$me, need:$need, have, prs:[.prs[] | {number, url}],
     approveUrl:(.prs[0].url // null), ready:(((.have | length) >= $need) and ($cr | length) == 0)} + (if .validHours then {validHours, expired} else {} end)
     + (if .unexplained then {approvalComment:true, unexplained} else {} end)
     + (if $blk then {blockOnChangesRequested:true, changesRequested:$cr} else {} end)' <<< "$a")"
  local journal_a; journal_a="$a"; a="$(jq -c --argjson ph "$phone" '. + {phone:$ph}' <<< "$a")"
  team_journal "$(jq -c '{kind:"asked", project, platform, sha, by, need, approvals:.have} + (if (.changesRequested // []) != [] then {changesRequested} else {} end)' <<< "$journal_a")"
  if [ -n "$js" ]; then printf '%s\n' "$a"; return 0; fi
  jq -r '"\(.project) at \(.sha[0:7]) (\(.repo) \(.branch)): \(.have | length) of \(.need) approval(s)" + (if .ready then ", ready to deploy." else "." end),
    (if (.have | length) > 0 then "  Approved by: " + ([.have[] | "\(.user) (\(.via))"] | join(", ")) else empty end),
    (if ((.expired // []) | length) > 0 then "  Expired: " + ([.expired[] | .user] | join(", ")) + " (approvals count for \(.validHours) h)" else empty end),
    (if ((.unexplained // []) | length) > 0 then "  Without a reason (approvalComment): " + ([.unexplained[] | "\(.user) (\(.via))"] | join(", ")) + ". An approval counts with a written reason: the text of the review, or a comment by them next to the label." else empty end),
    (if ((.changesRequested // []) | length) > 0 then "  Changes requested by: " + ([.changesRequested[] | "\(.user) (\(.via))"] | join(", ")) + ". It does not go live until that is resolved." else empty end),
    (if .ready or (.have | length) >= .need then empty else
      (.prs[] | "  Approve: an approving review on PR #\(.number) \(.url)"),
      "  Or the label deploy-approved-by:<login> on \(if (.prs | length) > 0 then "that PR, or " else "" end)an open issue in \(.repo) that names \(.sha[0:12]), added by that person.",
      "  Your own reviews and labels do not count. To post this to the team chat: integrations/notify/notify.sh --ask \(.project)" end)' <<< "$a"
  team_phone_line "$phone"
}

# The lines on the iPhone app when deploy-center.json limits it (nothing when it may do anything at any time).
team_phone_line() {
  jq -r '. as $o | (if .allowDeploy == false then "  From the iPhone app: no production deploys (\(.from))." elif .hours then "  From the iPhone app: production deploys only in its hours (\(.from))." else empty end),
    (if .allowRollback == false then "  From the iPhone app: no rollbacks (\(.from))." else empty end), ([if .biometricsOnly == true then "Face ID or Touch ID only" else empty end, if .maxBulk then "at most \(.maxBulk) at once" else empty end,
      if .breakGlassPerDay != null then "break glass \(.breakGlassPerDay) a day" else empty end] | if length > 0 then "  On the iPhone app: \(join(", ")) (\($o.from))." else empty end)' <<< "$1"
}

# team_expire <effective> <project> <approvals>: with approvalsValidHours, the approvals older than that move
# from .have to .expired (with ageHours); an approval without a time counts, as before.
team_expire() {
  local valid; valid="$(jq -r --arg p "$2" '.projects[$p].approvalsValidHours.value // empty' <<< "$1")"
  [ -n "$valid" ] || { printf '%s\n' "$3"; return 0; }
  case "$valid" in *[!0-9]*|0) die "\"approvalsValidHours\" for $2 is \"$valid\" ($(jq -r --arg p "$2" '.projects[$p].approvalsValidHours.from' <<< "$1")): it must be a whole number of hours (1 or more). Fix the file; until then $2 is not deployed." ;; esac
  jq -c --argjson now "$(team_now)" --argjson h "$valid" '
    def age: if (.at | type) == "string" then $now - (.at | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0) else 0 end;
    .validHours = $h | .expired = [.have[] | select(age > $h * 3600) | . + {ageHours:(age / 3600 | floor)}]
    | .have = [.have[] | select(age <= $h * 3600)]' <<< "$3"
}

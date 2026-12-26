# shellcheck shell=bash
# lib/x-deploy-at.sh — `deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> --yes`: one production deploy, once, later.
#
# The consent is the --yes given now, and it covers exactly what was seen now: this project, the commit at the head of its
# branch at this moment, and a start between the time and the grace after it (30m by default, --grace up to 6h). When the
# time comes, a job (launchd every 5 minutes; without launchd a cron line to add) runs `deploys deploy-at tick`, which:
#   - takes the plan off the list first, so it can never start twice,
#   - skips it when the time plus the grace is over (a Mac that wakes at 09:00 does not deploy what was meant for 18:00),
#   - skips it when the branch has a different head by then (nobody agreed to that commit),
#   - else runs `deploys deploy <project>`, which still keeps a closed deploy window, a freeze and the budget.
# Every skip goes to the journal. Without --yes nothing is planned: the plan is shown. Plans are at most 7 days ahead.
#
#   deploys deploy-at <project> <time> [--grace 30m] [--any-commit] [--yes]
#   deploys deploy-at <project> --after-pr owner/repo#1,owner/repo#2 [--any-commit] [--yes]   once all of them are merged
#   deploys deploy-at [list] [--json] | cancel <project> | tick
#
# Sourced by deploys; uses CONFIG_DIR, SELF, resolve, PLAT, PID, PNAME, duration_s, require_write, job_on, job_off,
# journal_add, file_lock, file_unlock, atomic_write, die, die_usage, json.
# x-command: deploy-at | one production deploy at a later time, agreed to now with --yes for the commit seen now | deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> [--grace 30m] [--any-commit] [--yes] | --after-pr owner/repo#n,... | list | cancel <project>

DEPLOY_AT_LABEL="app.deploycenter.deploy-at"
deployat_file() { echo "$CONFIG_DIR/deploy-at.json"; }
deployat_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
deployat_fmt() { date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "$1"; }
# Only plans with a time, a name and a host; a plan from an older file or a hand edit without a grace gets the default (30m).
deployat_load() {
  local f; f="$(deployat_file)"
  jq -c 'if type == "array" then [.[] | select(type == "object" and (.at | type) == "number" and (.name | type) == "string" and (.platform | type) == "string")
    | .grace = (if (.grace | type) == "number" then .grace else 1800 end) | if (.sha | type) == "string" then . else del(.sha) end] else [] end' "$f" 2>/dev/null || echo '[]'
}

# deployat_epoch <"YYYY-MM-DD HH:MM">: epoch seconds, local time (BSD date -j, GNU date -d; the seconds are given: BSD takes them from the clock otherwise).
# A time that does not read back the same (2026-02-30, which BSD date rolls into March) is no time.
deployat_epoch() {
  local e; e="$(date -j -f '%Y-%m-%d %H:%M:%S' "$1:00" '+%s' 2>/dev/null || date -d "$1:00" '+%s' 2>/dev/null)" || return 1
  [ "$(date -r "$e" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$e" '+%Y-%m-%d %H:%M' 2>/dev/null)" = "$1" ] || return 1
  echo "$e"
}

# deployat_parse <time> <now>: epoch of 18:00 (today, or tomorrow when 18:00 is over) or of 2026-12-24 18:00.
deployat_parse() {
  local t="$1" now="$2" day e
  t="${t/T/ }"
  if [[ "$t" =~ ^\+[0-9]{1,5}[mh]$ ]]; then echo $((now + $(duration_s "${t#+}"))); return 0; fi   # +2h, +30m: from now
  if [[ "$t" =~ ^([0-2][0-9]):([0-5][0-9])$ ]]; then
    [ "$((10#${BASH_REMATCH[1]}))" -le 23 ] || return 1
    day="$(date -r "$now" '+%Y-%m-%d' 2>/dev/null || date -d "@$now" '+%Y-%m-%d')" || return 1
    e="$(deployat_epoch "$day $t")" || return 1
    # Tomorrow from today's noon: on the 25-hour day, now + 86400 just after midnight is still today.
    if [ "$e" -le "$now" ]; then
      local noon; noon="$(deployat_epoch "$day 12:00")" || return 1
      e="$(deployat_epoch "$(date -r "$((noon + 86400))" '+%Y-%m-%d' 2>/dev/null || date -d "@$((noon + 86400))" '+%Y-%m-%d') $t")" || return 1
    fi
  elif [[ "$t" =~ ^[0-9]{4}-[01][0-9]-[0-3][0-9]\ [0-2][0-9]:[0-5][0-9]$ ]]; then
    e="$(deployat_epoch "$t")" || return 1
  else return 1; fi
  [ -n "$e" ] && echo "$e"
}

# deployat_row <project>: {platform, name, headSha} of one project from its provider.
deployat_row() {
  local p j
  resolve "$1"; p="$PNAME"
  j="$(DEPLOYS_ONLY="$p" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json 2>/dev/null | jq -c --arg p "$p" --arg id "$PID" --arg pl "$PLAT" \
    '[.[] | select(.id == $id or .name == $p)][0] // empty | {platform:$pl, name, headSha:(.headSha // null)}')"
  [ -n "$j" ] || die "$p not found"
  printf '%s' "$j"
}

# deployat_edit <jq filter> [args...]: changes the list under a lock.
deployat_edit() {
  local f l="" rc=0 filter="$1"; shift; f="$(deployat_file)"
  config_lock "$f"; l=1
  { deployat_load | jq -c "$@" "$filter" | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}

# --- after pull requests (--after-pr): the deploy starts once all of them are merged ---
# The consent covers what is shown now: the head of the branch at this moment plus the named pull requests. A commit that
# is neither stops the deploy (as a moved branch does for a time), unless --any-commit. A plan expires after 7 days.

# deployat_project <project>: the row with what the pull requests are checked against.
deployat_project() {
  local p j
  resolve "$1"; p="$PNAME"
  j="$(DEPLOYS_ONLY="$p" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json 2>/dev/null | jq -c --arg p "$p" --arg id "$PID" --arg pl "$PLAT" \
    '[.[] | select(.id == $id or .name == $p)][0] // empty | {platform:$pl, name, headSha:(.headSha // null), lastSha:(.lastSha // null), repo:(.repo // ""), ref:(.ref // "")}')"
  [ -n "$j" ] || die "$p not found"
  printf '%s' "$j"
}

# deployat_pr <owner/repo#n>: {ref, repo, n, state: open|merged|closed, sha (the merge commit), base, title}; 1 when GitHub could not be read.
deployat_pr() {
  local repo="${1%#*}" n="${1##*#}" j
  j="$(gh api "repos/$repo/pulls/$n" </dev/null 2>/dev/null)" || return 1
  jq -ce --arg r "$1" --arg repo "$repo" --argjson n "$n" 'select(.state != null) | {ref: $r, repo: $repo, n: $n,
    state: (if .merged_at then "merged" else .state end), sha: .merge_commit_sha, base: (.base.ref // ""), title: (.title // "")}' <<<"$j"
}

# deployat_foreign <repo> <from> <to> <pr refs JSON>: {ahead, commits: [{sha, msg}]} of the commits from..to that belong to
# none of the pull requests; 1 when GitHub could not be read, 2 when "to" is not simply ahead or too many commits to check.
deployat_foreign() {
  local repo="$1" cmp list sha nums out='[]' n=0 msg
  cmp="$(gh api "repos/$repo/compare/$2...$3" </dev/null 2>/dev/null)" || return 1
  jq -e '.status == "identical" or (.status == "ahead" and .total_commits == (.commits | length))' >/dev/null 2>&1 <<<"$cmp" || return 2
  # The merge commit of a named pull request is its own; any other commit is asked about.
  list="$(jq -r --argjson own "$5" '.commits[] | select(.sha as $s | $own | index($s) | not) | "\(.sha)\t\(.commit.message | split("\n")[0])"' <<<"$cmp")"
  while IFS=$'\t' read -r sha msg; do
    [ -n "$sha" ] || continue
    n=$((n + 1)); nums=""
    if [ "$n" -le 100 ]; then
      nums="$(gh api "repos/$repo/commits/$sha/pulls" --jq ".[] | \"$repo#\\(.number)\"" </dev/null 2>/dev/null)" || return 1
    fi
    jq -ne --arg nums "$nums" --argjson refs "$4" '($refs | map(ascii_downcase)) as $r
      | any($nums | ascii_downcase | split("\n")[]; . as $x | $r | index($x) != null)' >/dev/null && continue
    out="$(jq -c --arg s "$sha" --arg m "$msg" '. + [{sha: $s, msg: $m}]' <<<"$out")"
  done <<<"$list"
  jq -cn --argjson c "$out" '{commits: $c}'
}

# deployat_own_shas <pr objects JSON> <repo>: the merge commits of the merged ones in that repo.
deployat_own_shas() { jq -c --arg r "$2" '[.[] | select(.state == "merged" and (.repo | ascii_downcase) == ($r | ascii_downcase) and .sha != null) | .sha]' <<<"$1"; }

# deployat_commit_lines <{commits}>: "  abc1234  message" for each.
deployat_commit_lines() { jq -r '.commits[] | "  \(.sha[0:7])  \(.msg[0:90])"' <<<"$1"; }

deployat_plan_after() {  # <project> <refs, comma separated> <any commit 0|1> <yes 0|1>
  local p="$1" refs="$2" anyc="$3" yes="$4" row now ref prs='[]' one list repo head last others rc=0
  refs="$(jq -cRn --arg r "$refs" '$r | split(",") | map(gsub("\\s"; "")) | map(select(. != "")) | unique')"
  jq -e 'length >= 1 and length <= 20 and all(.[]; test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$"))' >/dev/null <<<"$refs" \
    || die_usage "--after-pr takes owner/repo#1,owner/repo#2 (20 at most)"
  [ "$yes" = 0 ] || require_write "deploy-at $p"
  now="$(deployat_now)"
  row="$(deployat_project "$p")" || exit $?
  repo="$(jq -r .repo <<<"$row")"; head="$(jq -r '.headSha // ""' <<<"$row")"; last="$(jq -r '.lastSha // ""' <<<"$row")"
  [ -n "$repo" ] && [ -n "$head" ] || die "The repository or the branch head of $p is not known, so there is nothing to agree to."
  while IFS= read -r ref <&3; do
    one="$(deployat_pr "$ref")" || die "$ref could not be read from GitHub. Nothing was planned."
    [ "$(jq -r .state <<<"$one")" != closed ] || die "$ref was closed without a merge. Nothing was planned."
    # A pull request of the project's repo into another branch never reaches what this project deploys.
    jq -e --argjson row "$row" '(.repo | ascii_downcase) != ($row.repo | ascii_downcase) or $row.ref == "" or .base == $row.ref' >/dev/null <<<"$one" \
      || die "$ref merges into $(jq -r .base <<<"$one"), not into $(jq -r .ref <<<"$row"), the branch of $p. Nothing was planned."
    prs="$(jq -c --argjson o "$one" '. + [$o]' <<<"$prs")"
  done 3< <(jq -r '.[]' <<<"$refs")
  echo "Deploy of $(jq -r '"\(.platform):\(.name)"' <<<"$row") once these are merged:"
  jq -r '.[] | "  \(.ref)  \(.state)  \(.title[0:80])"' <<<"$prs"
  # What else goes live with them: the commits waiting now that are none of theirs.
  others=""
  if [ -n "$last" ]; then others="$(deployat_foreign "$repo" "$last" "$head" "$refs" "$(deployat_own_shas "$prs" "$repo")")" || rc=$?; else rc=1; fi
  if [ "$rc" != 0 ]; then
    echo "The other waiting commits could not be listed."
    [ "$anyc" = 1 ] || die "Without that list there is nothing to agree to. Nothing was planned (--any-commit deploys whatever waits then)."
  elif [ "$(jq '.commits | length' <<<"$others")" = 0 ]; then echo "No other commit is waiting."
  else echo "These other waiting commits go live with them:"; deployat_commit_lines "$others"; fi
  if [ "$anyc" = 1 ]; then echo "--any-commit: commits pushed later go live too."; else echo "A commit pushed later that is none of these pull requests stops the deploy."; fi
  if [ "$yes" = 0 ]; then
    echo "Nothing was planned. To agree: deploys deploy-at $p --after-pr $(jq -r 'join(",")' <<<"$refs")$([ "$anyc" = 0 ] || echo " --any-commit") --yes"
    return 0
  fi
  [ "$anyc" = 0 ] || head=""
  deployat_edit '[.[] | select(.platform != $r.platform or .name != $r.name)] + [{platform: $r.platform, name: $r.name, sha: (if $s == "" then null else $s end),
      after: $refs, at: ($now + 604800), grace: 0, agreedAt: $now}] | sort_by(.at)' \
    --argjson r "$row" --argjson refs "$refs" --arg s "$head" --argjson now "$now" || die "Could not write $(deployat_file)"
  echo "Planned (until $(deployat_fmt $((now + 604800)))). Cancel: deploys deploy-at cancel $p"
  deployat_job
}

# deployat_claim <plan>: takes exactly this plan off the list; 1 when it is gone (cancelled, replaced, taken by another tick).
deployat_claim() {
  local f all rc=1; f="$(deployat_file)"
  file_lock "$f" || return 1
  all="$(deployat_load)"
  if jq -e --argjson e "$1" 'any(.[]; . == $e)' >/dev/null <<<"$all"; then
    jq -c --argjson e "$1" 'map(select(. != $e))' <<<"$all" | atomic_write "$f" && rc=0
  fi
  file_unlock "$f"
  return "$rc"
}

# deployat_drop <plan> <what happened>: off the list, journaled and told. No deploy.
deployat_drop() {
  local pl n; pl="$(jq -r .platform <<<"$1")"; n="$(jq -r .name <<<"$1")"
  deployat_claim "$1" || return 0
  echo "Skipped $pl:$n: $2."
  journal_add "$pl" "$n" skipped "deploy-at: not started, $2" 2>/dev/null || true
  deployat_tell "$pl:$n was not deployed: $2."
}

# deployat_after <plan>: one look at a plan that waits for pull requests. What is not known yet waits for the next tick.
deployat_after() {
  local e="$1" pl n ref one prs='[]' open=0 row repo head sha new rc=0 s st pin
  pl="$(jq -r .platform <<<"$e")"; n="$(jq -r .name <<<"$e")"; sha="$(jq -r '.sha // ""' <<<"$e")"
  while IFS= read -r ref <&4; do
    one="$(deployat_pr "$ref")" || { echo "Could not read $ref; $pl:$n waits."; return 0; }
    case "$(jq -r .state <<<"$one")" in
      closed) deployat_drop "$e" "$ref was closed without a merge"; return 0 ;;
      open) open=1 ;;
    esac
    prs="$(jq -c --argjson o "$one" '. + [$o]' <<<"$prs")"
  done 4< <(jq -r '.after[]' <<<"$e")
  [ "$open" = 0 ] || return 0
  row="$(deployat_project "$pl:$n" 2>/dev/null)" || row=""
  repo="$(jq -r '.repo // ""' <<<"${row:-null}")"; head="$(jq -r '.headSha // ""' <<<"${row:-null}")"
  [ -n "$repo" ] && [ -n "$head" ] || { echo "Could not read $pl:$n; tried again at the next tick."; return 0; }
  # The host may lag behind GitHub: every merge must be in the head that would go out.
  for s in $(deployat_own_shas "$prs" "$repo" | jq -r '.[]'); do
    st="$(gh api "repos/$repo/compare/$s...$head" --jq .status </dev/null 2>/dev/null)" || st=""
    case "$st" in ahead|identical) ;; *) echo "The head of $pl:$n does not hold the merge ${s:0:7} yet; tried again at the next tick."; return 0 ;; esac
  done
  if [ "$(jq -r '.lastSha // ""' <<<"$row")" = "$head" ]; then deployat_drop "$e" "its branch head is live already"; return 0; fi
  if [ -n "$sha" ]; then
    new="$(deployat_foreign "$repo" "$sha" "$head" "$(jq -c .after <<<"$e")" "$(deployat_own_shas "$prs" "$repo")")" || rc=$?
    [ "$rc" != 1 ] || { echo "Could not compare $pl:$n; tried again at the next tick."; return 0; }
    [ "$rc" != 2 ] || { deployat_drop "$e" "the branch was rewritten or moved too far since it was agreed"; return 0; }
    [ "$(jq '.commits | length' <<<"$new")" = 0 ] \
      || { deployat_drop "$e" "$(jq -r '"\(.commits | length) commit(s) that are none of the named pull requests came in (first: \(.commits[0].sha[0:7]) \(.commits[0].msg[0:60]))"' <<<"$new")"; return 0; }
  fi
  deployat_claim "$e" || return 0
  echo "Deploying $pl:$n (merged: $(jq -r '.after | join(", ")' <<<"$e"))"
  pin=""; if meta_flag "$pl" sha 2>/dev/null; then pin=1; fi
  "$SELF" deploy "$pl:$n" ${pin:+--sha "$head"} --yes </dev/null || { journal_add "$pl" "$n" failed "deploy-at: the start was refused or failed" 2>/dev/null || true
    deployat_tell "$pl:$n did not start after its pull requests were merged: refused or failed (deploys history)."; return 1; }
}

# The job that looks every 5 minutes; without launchd job_on prints the cron line that does the same.
deployat_job() {
  if command -v launchctl >/dev/null 2>&1; then job_on "$DEPLOY_AT_LABEL" 300 DeployCenter-deploy-at deploy-at tick >/dev/null 2>&1 || echo "The job could not be installed: run deploys deploy-at tick yourself."
  else job_on "$DEPLOY_AT_LABEL" 300 DeployCenter-deploy-at deploy-at tick; fi
}

deployat_list() {
  local l; l="$(deployat_load)"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$l"; return 0; fi
  if [ "$(jq length <<<"$l")" = 0 ]; then echo "No deploy is planned."; return 0; fi
  jq -r '.[] | select(.after) | "\(.platform):\(.name)\t\(.after | join(","))\t\(.sha // "-")\t\(.at)"' <<<"$l" | while IFS=$'\t' read -r n a s at; do
    printf '  after merge of %s  %-28s %s (until %s)\n' "$a" "$n" "$(if [ "$s" = - ]; then echo "any commit"; else echo "agreed at ${s:0:7}"; fi)" "$(deployat_fmt "$at")"
  done
  l="$(jq -c 'map(select(.after | not))' <<<"$l")"
  # "-" for no commit: read with a tab IFS, two tabs in a row would be one and shift the grace into the commit.
  jq -r '.[] | "\(.at)\t\(.platform):\(.name)\t\(.sha // "-")\t\(.grace)"' <<<"$l" | while IFS=$'\t' read -r at n s g; do
    printf '  %s  %-28s %s (starts until %s min after)\n' "$(deployat_fmt "$at")" "$n" "$(if [ "$s" = - ]; then echo "any commit"; else echo "at ${s:0:7}"; fi)" "$((g / 60))"
  done
}

deployat_plan() {
  local p="" when="" grace=1800 anyc=0 yes=0 now at row sha after="" graced=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --any-commit) anyc=1 ;;
      --grace) grace="$(duration_s "${2:-}")" || die_usage "--grace takes a time like 30m or 2h"; graced=1; shift ;;
      --after-pr) [ -n "${2:-}" ] || die_usage "--after-pr takes owner/repo#1,owner/repo#2"; after="$after${after:+,}$2"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> [--grace 30m] [--any-commit] [--yes]" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$when" ]; then when="$1"; else die_usage "Usage: deploys deploy-at <project> <time> [--yes] (a date and a time go in quotes: \"2026-12-24 18:00\")"; fi ;;
    esac
    shift
  done
  if [ -n "$after" ]; then
    [ -n "$p" ] && [ -z "$when" ] && [ "$graced" = 0 ] || die_usage "Usage: deploys deploy-at <project> --after-pr owner/repo#1,owner/repo#2 [--any-commit] [--yes] (no time and no --grace with it)"
    deployat_plan_after "$p" "$after" "$anyc" "$yes"; return
  fi
  [ -n "$p" ] && [ -n "$when" ] || die_usage "Usage: deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> [--grace 30m] [--any-commit] [--yes]"
  [ "$grace" -ge 300 ] && [ "$grace" -le 21600 ] || die_usage "--grace is 5m at least and 6h at most"
  # An observer is refused before anything is looked up or asked of a host (the preview without --yes stays open to look at).
  [ "$yes" = 0 ] || require_write "deploy-at $p"
  now="$(deployat_now)"
  at="$(deployat_parse "$when" "$now")" || die_usage "\"$when\" is no time. Use 18:00, +2h or \"2026-12-24 18:00\" (local time)."
  [ "$at" -gt "$now" ] || die "$(deployat_fmt "$at") is over; plan a time to come"
  [ "$at" -le $((now + 7 * 86400)) ] || die "Plan at most 7 days ahead (the consent should be fresh). For every day: deploys schedule daily"
  row="$(deployat_row "$p")" || exit $?
  sha="$(jq -r '.headSha // empty' <<<"$row")"
  [ "$anyc" = 0 ] || sha=""
  [ "$anyc" = 1 ] || [ -n "$sha" ] || die "The branch head of $p is not known, so there is no commit to agree to. With --any-commit whatever is the head then goes out."
  if [ "$yes" = 0 ]; then
    echo "Would deploy $(jq -r '"\(.platform):\(.name)"' <<<"$row") at $(deployat_fmt "$at") (until $((grace / 60)) min later), $(if [ -n "$sha" ]; then echo "only if the branch is still at ${sha:0:7}"; else echo "whatever commit is the head then"; fi)."
    echo "Nothing was planned. To agree: deploys deploy-at $p \"$(deployat_fmt "$at")\"$([ "$anyc" = 0 ] || echo " --any-commit") --yes"
    return 0
  fi
  deployat_edit '[.[] | select(.platform != $r.platform or .name != $r.name)] + [$r + {at:$at, sha:(if $s == "" then null else $s end), grace:$g, agreedAt:$now}] | sort_by(.at)' \
    --argjson r "$row" --argjson at "$at" --arg s "$sha" --argjson g "$grace" --argjson now "$now" || die "Could not write $(deployat_file)"
  echo "Planned: $(jq -r '"\(.platform):\(.name)"' <<<"$row") deploys at $(deployat_fmt "$at")$([ -n "$sha" ] && echo " if the branch is still at ${sha:0:7}"). Cancel: deploys deploy-at cancel $p"
  deployat_job
}

# deployat_take_due <now>: prints the due plans and takes them off the list in one step under the lock, so two ticks
# at once (launchd and a hand-run tick) never both get the same plan.
deployat_take_due() {
  local f all rc=0; f="$(deployat_file)"
  # No lock, no plans: a tick that read them without it could start a plan another tick has taken. The next tick retries.
  file_lock "$f" || { echo "The deploy-at list is busy; tried again at the next tick." >&2; return 1; }
  all="$(deployat_load)"
  # A plan that waits for pull requests is due only when it expired; else deployat_after looks at it and claims it.
  if jq -e --argjson now "$1" 'any(.[]; .at <= $now)' <<<"$all" >/dev/null; then
    jq -c --argjson now "$1" '[.[] | select(.at > $now)]' <<<"$all" | atomic_write "$f" || rc=1
  fi
  file_unlock "$f"
  [ "$rc" = 0 ] || return 1
  jq -c --argjson now "$1" '[.[] | select(.at <= $now)]' <<<"$all"
}

deployat_tell() { ! declare -F af_notify >/dev/null || af_notify "$1" || true; }

# deployat_check: a damaged list is not an empty one. Reading it as [] let a tick switch the job off and a new plan overwrite it.
# Dies with a sentence; the tick tells the user once per state of the file (a marker beside it) and leaves the job on.
deployat_check() {
  local f; f="$(deployat_file)"
  [ -s "$f" ] || return 0
  jq -e 'type == "array"' "$f" >/dev/null 2>&1 && { rm -f "$f.broken" 2>/dev/null; return 0; }
  return 1
}

deployat_tick() {
  local now due e n pl sha grace at row head pin why rc=0 f stamp
  f="$(deployat_file)"
  if ! deployat_check; then
    stamp="$(cksum <"$f" 2>/dev/null | cut -d' ' -f1)"
    if [ "$(cat "$f.broken" 2>/dev/null)" != "$stamp" ]; then
      printf '%s\n' "$stamp" >"$f.broken" 2>/dev/null || true
      deployat_tell "Planned deploys cannot be read: $f is damaged. Nothing was started and nothing was changed; fix the file or move it away."
    fi
    die "$f could not be read (damaged JSON): fix it or move it away; nothing was changed, the job stays on."
  fi
  now="$(deployat_now)"
  # Off the list before anything starts: a plan runs once, also when this run is cut off.
  due="$(deployat_take_due "$now")" || die "Could not write $(deployat_file)"
  # The plans on fd 3: a deploy below that reads stdin must not swallow the due plans after it (they are off the list).
  while IFS= read -r -u 3 e; do
    [ -n "$e" ] || continue
    n="$(jq -r .name <<<"$e")"; pl="$(jq -r .platform <<<"$e")"; sha="$(jq -r '.sha // empty' <<<"$e")"
    grace="$(jq -r .grace <<<"$e")"; at="$(jq -r .at <<<"$e")"
    if jq -e '.after' >/dev/null <<<"$e"; then
      why="$(jq -r '.after | join(", ")' <<<"$e") did not all merge within 7 days"
      echo "Skipped $pl:$n: $why."
      journal_add "$pl" "$n" skipped "deploy-at: not started, $why" 2>/dev/null || true
      deployat_tell "$pl:$n was not deployed: $why."
      continue
    fi
    if [ "$now" -gt $((at + grace)) ]; then
      why="was missed"; [ -z "$(jq -r '.unread // empty' <<<"$e")" ] || why="passed and the host could not be read"
      echo "Skipped $pl:$n: planned for $(deployat_fmt "$at"), and the $((grace / 60)) minutes after it are over."
      journal_add "$pl" "$n" skipped "deploy-at: not started, the time ($(deployat_fmt "$at")) $why" 2>/dev/null || true
      deployat_tell "$pl:$n was not deployed: the planned time ($(deployat_fmt "$at")) $why."
      continue
    fi
    if [ -n "$sha" ]; then
      row="$(deployat_row "$pl:$n" 2>/dev/null)" || row=""
      head="$(jq -r '.headSha // empty' <<<"${row:-null}" 2>/dev/null)"
      if [ -z "$head" ]; then
        # No answer is not "the branch moved" (a Mac that just woke up, no network): back on the list until the grace ends.
        echo "Could not read $pl:$n; tried again at the next tick."
        deployat_edit 'if any(.[]; .name == $e.name and .platform == $e.platform) then . else . + [$e + {unread: true}] end' \
          --argjson e "$e" || { echo "Could not write $(deployat_file)" >&2; rc=1; }
        continue
      fi
      if [ "$head" != "$sha" ]; then
        echo "Skipped $pl:$n: the branch is at $head now, not at ${sha:0:7} as agreed."
        journal_add "$pl" "$n" skipped "deploy-at: not started, the branch moved from ${sha:0:7} to ${head:0:7}" 2>/dev/null || true
        deployat_tell "$pl:$n was not deployed: the branch moved since it was planned."
        continue
      fi
    fi
    echo "Deploying $pl:$n (planned for $(deployat_fmt "$at"))"
    # The agreed commit, not whatever is pushed between the check above and the start (where the host can pin one).
    pin=""; if [ -n "$sha" ] && meta_flag "$pl" sha 2>/dev/null; then pin=1; fi
    "$SELF" deploy "$pl:$n" ${pin:+--sha "$sha"} --yes || { rc=1; journal_add "$pl" "$n" failed "deploy-at: the start was refused or failed" 2>/dev/null || true
      deployat_tell "$pl:$n did not start at its planned time: refused or failed (deploys history)."; }
  done 3< <(jq -c '.[]' <<<"$due")
  while IFS= read -r -u 3 e; do
    [ -n "$e" ] || continue
    deployat_after "$e" || rc=1
  done 3< <(deployat_load | jq -c '.[] | select(.after)')
  if [ "$(deployat_load | jq length)" = 0 ]; then job_off "$DEPLOY_AT_LABEL" >/dev/null 2>&1 || true; fi
  return "$rc"
}

x_deploy_at_main() {
  case "${1:-}" in
    tick) ;;
    *) json_keep "$(deployat_file)" 'type == "array"' ;;
  esac
  case "${1:-}" in
    ""|list|--list) deployat_list ;;
    tick) deployat_tick ;;
    cancel)
      [ -n "${2:-}" ] || die_usage "Usage: deploys deploy-at cancel <project>"
      require_write "deploy-at cancel $2"
      local c="$2" before after
      before="$(deployat_load | jq length)"
      case "$c" in *:*) ;; *)
        [ "$(deployat_load | jq --arg c "$c" '[.[] | select(.name == $c) | .platform] | unique | length')" -le 1 ] ||
          die "\"$c\" is planned on more than one platform: name it as platform:name ($(deployat_load | jq -r --arg c "$c" '[.[] | select(.name == $c) | "\(.platform):\(.name)"] | unique | join(", ")'))" ;;
      esac
      deployat_edit '[.[] | select(.name != $c and "\(.platform):\(.name)" != $c)]' --arg c "$c" || die "Could not write $(deployat_file)"
      after="$(deployat_load | jq length)"
      [ "$before" != "$after" ] || die "No deploy of \"$c\" is planned (deploys deploy-at list)"
      [ "$after" != 0 ] || job_off "$DEPLOY_AT_LABEL" >/dev/null 2>&1 || true
      echo "Cancelled: $c is no longer planned." ;;
    *) deployat_plan "$@" ;;
  esac
}

# shellcheck shell=bash
# lib/prs.sh — `deploys prs`: your open pull requests, in every repo, kept free of merge conflicts and merged.
#
#   deploys prs [--json]                                  the open pull requests you wrote, with what blocks each one
#   deploys prs run --yes [--dry-run]                     one pass: resolve conflicts, bring branches up to date, merge
#   deploys prs schedule on|off                           that pass every 5 minutes (launchd); the first one only reports
#   deploys prs set model <name>     the Claude model for conflicts (haiku is cheapest; default sonnet)
#   deploys prs set last <regex>     titles or branches matching it (any case) are tried only when nothing else is left
#   deploys prs set autoResolve|autoMerge|mergeWithoutChecks|ignoreChecks on|off   (ignoreChecks: merge mergeable PRs even when checks are red or never run, e.g. Actions billing-locked)
#   deploys prs set perRun|perDay|mergesPerRun <n>        caps (0 = no cap)
#   deploys prs set train on|off                          merge train (default on): several pull requests of one base merged
#                                                         in a pass, the base merged into each branch just before (no rebase,
#                                                         no force push); with ignoreChecks also right after a resolve
#   deploys prs set readyDrafts on|off                    drafts are marked ready (each once), then checked and merged like the rest
#   deploys prs set cloudResolve on|off                   conflicts this Mac cannot resolve go to a Claude routine (lib/prscloud.sh)
#   deploys prs set cloudTypecheck on|off                 resolved conflicts: a Vercel preview build first (lib/prstypecheck.sh)
#   deploys prs cloud routine <trig_id> | set-token | prompt | status [--json]   that routine (off by default)
#   deploys prs claude [--json] [--cached]                the Claude account (e-mail, plan) and its usage limits, asked now
#                                                         (--cached: the account now, the limits of the last check)
#   deploys prs allow|deny|unlist <owner/name>            limit it to some repos, or leave some out
#   deploys prs check <owner/name> "<command>"|off        check on this Mac instead of CI, then merge (lib/prscheck.sh)
#
# One GraphQL search (is:pr is:open author:@me, every page) covers every repo, so nothing has to be configured to see
# them; past GitHub's 1000 search results the search is split by creation time.
# The settings live in prs.json in the config folder (never in a repo): {"autoResolve":false,"autoMerge":false,
# "mergeWithoutChecks":false,"perRun":2,"perDay":8,"mergesPerRun":10,"allow":[],"deny":[]}. Both automatic parts are
# off until you turn them on. What a pass did is in prs-state.json and in the journal. The pass itself (resolving with
# Claude, pushing, merging) is lib/prsfix.sh. docs/PRS.md has the whole story.
#
# A row's state, in this order:
#   draft     a draft: left alone; so is every rescue/ branch, draft or not (merged by hand only)
#   conflict  GitHub says CONFLICTING: the base is merged into the branch (with Claude when git cannot do it alone)
#   unknown   GitHub has not computed it yet (normal on a first read): neither conflict nor clean, never told
#   changes   a reviewer asked for changes: not merged
#   red       the checks failed: never merged
#   pending   the checks still run
#   behind    the base moved and the repo wants branches up to date: GitHub updates the branch (no clone, no Claude)
#   queued    a repo with a local check (no CI): checked on this Mac, then merged (lib/prscheck.sh)
#   ready     MERGEABLE, CLEAN and green: merged
#   blocked   anything else GitHub blocks (a review is required, a rule): left alone, with the reason

PRS_FILE="${CONFIG_DIR:-$HOME/.config/deploys}/prs.json"
# A worker of `deploys speed` (lib/x-speed.sh) keeps its own state file, so parallel workers never write the same one.
PRS_STATE="${DEPLOYS_PRS_STATE_FILE:-${CONFIG_DIR:-$HOME/.config/deploys}/prs-state.json}"
PRS_LABEL="app.deploycenter.prs"
PRS_EVERY="${DEPLOYS_PRS_EVERY:-300}"

prs_conf() {  # the settings with their defaults; a number that is not one falls back
  { cat "$PRS_FILE" 2>/dev/null || echo '{}'; } | jq -c '(if type == "object" then . else {} end) as $f
    | def n($k; $d): ($f[$k] | if type == "number" and . >= 0 then floor else $d end);
      def b($k): ($f[$k] == true);
      {autoResolve: b("autoResolve"), autoMerge: b("autoMerge"), mergeWithoutChecks: b("mergeWithoutChecks"), ignoreChecks: b("ignoreChecks"), readyDrafts: b("readyDrafts"),
       train: ($f.train != false), cloudTypecheck: ($f.cloudTypecheck != false),
       cloudResolve: b("cloudResolve"), last: ($f.last | if type == "string" then . else "" end),
       model: ($f.model | if type == "string" and test("^[A-Za-z0-9._-]+$") then . else "" end),
       perRun: n("perRun"; 2), perDay: n("perDay"; 8), mergesPerRun: n("mergesPerRun"; 10),
       allow: ([$f.allow[]? | strings] | unique), deny: ([$f.deny[]? | strings] | unique),
       localCheck: ($f.localCheck | if type == "object" then with_entries(select(.value | type == "object" and (.run | type == "string"))) else {} end)}' 2>/dev/null \
    || { [ ! -s "$PRS_FILE" ] || echo "Warning: $PRS_FILE cannot be read; merge and conflict help stay off until it is fixed (deploys prs ...)." >&2
         echo '{"autoResolve":false,"autoMerge":false,"mergeWithoutChecks":false,"perRun":2,"perDay":8,"mergesPerRun":10,"train":true,"cloudTypecheck":true,"allow":[],"deny":[],"localCheck":{}}'; }
}
# Keys this version does not know (from a newer one) stay: the new settings are laid over the file as it is.
prs_save() {
  local new; new="$(cat)"; json_keep "$PRS_FILE"
  { jq -n --argjson n "$new" --slurpfile o "$PRS_FILE" '(($o[0] | objects) // {}) + $n' 2>/dev/null || printf '%s' "$new"; } | jq . | atomic_write "$PRS_FILE"
}
prs_state() { { [ -s "$PRS_STATE" ] && jq -c 'if type == "object" then . else {} end' "$PRS_STATE" 2>/dev/null; } || echo '{}'; }
prs_state_save() { jq . | atomic_write "$PRS_STATE"; }
# DEPLOYS_NOW stands in only with DEPLOYS_TESTING=1, as everywhere else.
prs_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
# The events a pass remembers: the last 300, and never less than all of today's (this Mac's day), so "merged today" is
# complete, nor than those of the last 24 hours, which the cap per day (prs_day_count) counts.
# shellcheck disable=SC2034  # a jq definition, used here and by lib/x-speed.sh
PRS_KEEP='def keep($now): ($now | strflocaltime("%F")) as $d | .[-([300, ([.[] | select((.at // 0 | strflocaltime("%F")) == $d or (.at // 0) >= $now - 86400)] | length)] | max):];'
prs_scheduled() { [ -f "$(job_plist "$PRS_LABEL")" ] && launchctl print "gui/$(id -u)/$PRS_LABEL" >/dev/null 2>&1; }

prs_query() {
  cat <<'GRAPHQL'
query($q:String!,$after:String,$first:Int=100){viewer{login} search(type:ISSUE,query:$q,first:$first,after:$after){issueCount pageInfo{hasNextPage endCursor} nodes{... on PullRequest{
 number title url isDraft labels(first:20){nodes{name}} files(first:100){totalCount nodes{path additions deletions changeType}} mergeable mergeStateStatus reviewDecision baseRefName baseRef{associatedPullRequests(first:1,states:[OPEN,MERGED],orderBy:{field:CREATED_AT,direction:DESC}){nodes{number state mergedAt}}} headRefName headRefOid isCrossRepository createdAt updatedAt
 repository{nameWithOwner defaultBranchRef{name} mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed}
 commits(last:1){nodes{commit{statusCheckRollup{state}}}}}}}}
GRAPHQL
}

# One search, every page: prints {viewer, search: {issueCount, nodes}}, plus pageError when a later page failed (the pages
# read so far are kept), or {"error": "…"} when the first failed. Oldest first (sort:created-asc), so a pull request
# updated while the pages are read does not jump to a page already read, and a new one lands on the last page.
prs_iso() { jq -rn --argjson t "$1" '$t | todate'; }   # epoch seconds -> 2026-01-01T00:00:00Z
prs_fetch_query() {  # <search query>
  local page all="" after="" i=0 err="" few="" max="${PRS_PAGES:-10}"
  while [ "$i" -lt "$max" ]; do
    if page="$(gh api graphql -f query="$(prs_query)" -f q="$1" ${after:+-f after="$after"} ${few:+-F first=25} 2>&1)" \
       && jq -e '.data.search' >/dev/null 2>&1 <<<"$page"; then
      if [ -z "$all" ]; then all="$(jq -c '.data' <<<"$page")"
      else all="$(printf '%s\n%s\n' "$all" "$page" | jq -sc '.[0].search.nodes += .[1].data.search.nodes | .[0]')"; fi
      jq -e '.data.search.pageInfo.hasNextPage == true' >/dev/null 2>&1 <<<"$page" || break
      after="$(jq -r '.data.search.pageInfo.endCursor' <<<"$page")"; i=$((i + 1))
    # Up to 100 files of 100 pull requests can be too much for one answer: from here on 25 at a time, as many in all.
    elif [ -z "$few" ] && grep -qiE 'HTTP 50[0-9]|timed? ?out|something went wrong' <<<"${page:0:2000}"; then few=1; max=$((i + (max - i) * 4))
    else err="${page:0:300}"; [ -n "$err" ] || err="no answer from gh"; break; fi
  done
  if [ -z "$all" ]; then jq -cn --arg e "${err:-no answer from gh}" '{error: $e}'
  elif [ -n "$err" ]; then jq -c --arg e "$err" '.pageError = $e' <<<"$all"
  else printf '%s\n' "$all"; fi
}

# The raw answer of GitHub, or {"error": "…"}. Pages of 100 (PRS_PAGES, 10), so far more than 100 open pull requests are
# seen. GitHub's search stops at 1000 results: when there are more (or more than PRS_PAGES pages), the search is split by
# creation time (created:a..b) and halved until each part fits, so every open pull request is reached. Each pull request
# once (by url), recently updated first.
prs_fetch() {
  local q="is:pr is:open author:@me archived:false sort:created-asc" all one parts r from to mid n=0 cap
  all="$(prs_fetch_query "$q")"
  jq -e '.error' >/dev/null 2>&1 <<<"$all" && { printf '%s\n' "$all"; return 0; }
  cap=$(( ${PRS_PAGES:-10} * 100 )); [ "$cap" -le 1000 ] || cap=1000
  if jq -e '(.search.issueCount // 0) > (.search.nodes | length)' >/dev/null 2>&1 <<<"$all" && ! jq -e '.pageError' >/dev/null <<<"$all"; then
    # Parts as from..to in epoch seconds, oldest first; at most PRS_PARTS (64) searches, so a wrong count cannot loop.
    parts="1199145600..$(( $(prs_now) + 86400 ))"
    while [ -n "$parts" ] && [ "$n" -lt "${PRS_PARTS:-64}" ]; do
      r="${parts%% *}"; [ "$parts" = "$r" ] && parts="" || parts="${parts#* }"; n=$((n + 1))
      from="${r%..*}"; to="${r#*..}"
      one="$(PRS_PAGES=1 prs_fetch_query "$q created:$(prs_iso "$from")..$(prs_iso "$to")")"
      if jq -e '.error' >/dev/null 2>&1 <<<"$one"; then all="$(jq -c --arg e "$(jq -r .error <<<"$one")" '.pageError = $e' <<<"$all")"; continue; fi
      if jq -e --argjson c "$cap" '(.search.issueCount // 0) > $c' >/dev/null <<<"$one" && [ $((to - from)) -gt 1 ]; then
        mid=$(( (from + to) / 2 )); parts="$from..$mid $((mid + 1))..$to${parts:+ $parts}"; continue
      fi
      if jq -e '.search.pageInfo.hasNextPage == true' >/dev/null 2>&1 <<<"$one"; then
        one="$(prs_fetch_query "$q created:$(prs_iso "$from")..$(prs_iso "$to")")"
        if jq -e '.error' >/dev/null 2>&1 <<<"$one"; then all="$(jq -c --arg e "$(jq -r .error <<<"$one")" '.pageError = $e' <<<"$all")"; continue; fi
      fi
      all="$(printf '%s\n%s\n' "$all" "$one" | jq -sc '.[0].search.nodes += .[1].search.nodes | .[0]')"
      if jq -e '.pageError' >/dev/null 2>&1 <<<"$one"; then all="$(jq -c --arg e "$(jq -r .pageError <<<"$one")" '.pageError = $e' <<<"$all")"; fi
    done
    [ -z "$parts" ] || all="$(jq -c '.pageError = "more than PRS_PARTS searches were needed; the newest may be missing"' <<<"$all")"
  fi
  jq -c '.search.nodes |= (reduce .[] as $n ({seen: {}, out: []};
      ($n.url // "\($n.repository.nameWithOwner // "")#\($n.number // "")") as $k
      | if .seen[$k] then . else .seen[$k] = true | .out += [$n] end) | .out | group_by(.updatedAt // "") | reverse | add // [])' <<<"$all"
}

# jq: the rows. In: {data, conf}. A repo outside allow (when allow is set) or in deny is left out.
prs_rows_jq() {
  cat <<'JQ'
def ship_on: [.labels.nodes[]?.name // empty | (capture("^ship: ?(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})$"; "i")?) | .d] | max // "";
.conf as $c
| [.data.search.nodes[]? | select(.number != null)
   | .repository.nameWithOwner as $repo
   | ($repo | ascii_downcase) as $low
   | select((($c.allow | length) == 0 or any($c.allow[]; ascii_downcase == $low)) and (any($c.deny[]; ascii_downcase == $low) | not))
   | (.commits.nodes[0].commit.statusCheckRollup.state // null) as $ci
   # A stacked pull request: its base is neither the default branch nor a long-lived one.
   | .repository.defaultBranchRef.name as $main
   | ($main != null and .baseRefName != $main
      and (.baseRefName | test("^(main|master|trunk|develop|development|dev|next|staging|production)$|^releases?/") | not)) as $stack
   # The newest pull request from that base: merged while this one was open, the base leads nowhere any more.
   | (.baseRef.associatedPullRequests.nodes[0]) as $parent
   # A rescue (deploys repos rescue) holds work nobody has looked at: merged by hand only.
   | (if (.headRefName // "" | startswith("rescue/")) then ["draft", "a rescue: merge it yourself after a look"]
      elif .isDraft then ["draft", "a draft"]
      elif $stack and $parent.state == "MERGED" and $parent.mergedAt >= .createdAt
      then ["blocked", "its base \(.baseRefName) is merged already (#\($parent.number)): change the base to \($main)"]
      elif .mergeable == "CONFLICTING" then ["conflict", "merge conflict with \(.baseRefName)"]
      elif .mergeable != "MERGEABLE" then ["unknown", "GitHub is still computing whether it merges"]
      elif .reviewDecision == "CHANGES_REQUESTED" then ["changes", "changes requested"]
      elif .reviewDecision == "REVIEW_REQUIRED" and .mergeStateStatus == "BLOCKED" then ["blocked", "a review is required"]
      # the setting by name in any letter case, as allow and deny: "acme/webapp" is GitHub's "Acme/WebApp"
      elif ([($c.localCheck // {}) | to_entries[] | select(.key | ascii_downcase == $low)] | length) > 0 then ["queued", "waits for the local check on this Mac"]
      # with ignoreChecks a branch behind its base is brought up to date whatever the checks say (red or never run)
      elif $c.ignoreChecks and .mergeStateStatus == "BEHIND" then ["behind", "\(.baseRefName) moved on; the branch needs it"]
      elif $c.ignoreChecks and (.mergeStateStatus == "CLEAN" or .mergeStateStatus == "UNSTABLE" or .mergeStateStatus == "HAS_HOOKS" or .mergeStateStatus == "BLOCKED") then ["ready", "ready to merge (checks ignored)"]
      elif $ci == "FAILURE" or $ci == "ERROR" then ["red", "checks failed"]
      elif $ci == "PENDING" or $ci == "EXPECTED" then ["pending", "checks are running"]
      elif .mergeStateStatus == "BEHIND" then ["behind", "\(.baseRefName) moved on; the branch needs it"]
      elif .mergeStateStatus == "CLEAN" and ($ci == "SUCCESS" or ($ci == null and $c.mergeWithoutChecks)) then ["ready", "ready to merge"]
      elif .mergeStateStatus == "CLEAN" and $ci == null then ["blocked", "no checks ran (mergeWithoutChecks is off)"]
      else ["blocked", "GitHub says \(.mergeStateStatus | ascii_downcase)"] end) as $s
   # The risk rules of a deploy (lib/risk.sh), applied to what this pull request alone changes.
   | (if .files == null then null
      else {files: [.files.nodes[]? | {filename: .path, additions, deletions}]} | risk | if . == null then . else {level, reasons: [.reasons[].text]} end end) as $risk0
   | (if $risk0 != null and (.files.totalCount // 0) > (.files.nodes | length)
      then $risk0 + {partial: true, level: (if $risk0.level == "green" then "yellow" else $risk0.level end),
                     reasons: ($risk0.reasons + ["only the first \(.files.nodes | length) of \(.files.totalCount) files were looked at"])}
      else $risk0 end) as $risk
   | {risk: $risk, repo: $repo, pr: .number, title, url, draft: .isDraft, shipOn: (ship_on | if . == "" then null else . end), mergeable, mergeState: .mergeStateStatus,
      review: .reviewDecision, ci: $ci, base: .baseRefName, head: .headRefName, headOid: .headRefOid, stack: $stack, defaultBranch: $main,
      cross: .isCrossRepository, createdAt, updatedAt, state: $s[0], why: $s[1],
      key: "\($repo)#\(.number):\(.headRefOid)",
      methods: ([(if .repository.mergeCommitAllowed then "merge" else empty end),
                 (if .repository.squashMergeAllowed then "squash" else empty end),
                 (if .repository.rebaseMergeAllowed then "rebase" else empty end)])}]
JQ
}

prs_report() {  # the whole answer as JSON
  local conf now data rows='[]' errors='[]' user="" state sched=false
  conf="$(prs_conf)"; now="$(prs_now)"; state="$(prs_state)"
  data="$(prs_fetch)"
  if jq -e '.error' >/dev/null <<<"$data"; then errors="$(jq -c '[{error: .error}]' <<<"$data")"
  else
    user="$(jq -r '.viewer.login // ""' <<<"$data")"
    errors="$(jq -c '[if .pageError then {error: "only part of the list was read: \(.pageError)"} else empty end]' <<<"$data")"
    rows="$(jq -c --argjson c "$conf" "${RISK_DEF:-def risk: null;} {data: ., conf: \$c} | $(prs_rows_jq)" <<<"$data")"
    # What the last pass found at this commit, where it shows: the refused merge or the red check, not "waits".
    rows="$(jq -c --slurpfile ev <(jq -c '.events[]? | select(.kind == "merge" or .kind == "check") | {key, kind, result, detail}' <<<"$state") '
      (reduce $ev[] as $e ({}; .[$e.key] = $e)) as $last
      | map($last[.key] as $e
          | if (.state == "queued" or .state == "ready") and $e != null and $e.result == "failed"
            then .why = (if $e.kind == "merge" then "merge refused: \($e.detail | ltrimstr("gh pr merge: "))" else "failed the local check: \($e.detail)" end)
            else . end)' <<<"$rows")"
    # Why the last pass left a pull request out, at this commit: with the row, not only in lastRun.skips and the log.
    rows="$(jq -c --slurpfile sk <(jq -c '.lastRun.skips[]?' <<<"$state") '
      (reduce $sk[] as $s ({}; .[$s.key] = $s.why)) as $why
      | map(if $why[.key] then .skip = $why[.key] else . end)' <<<"$rows")"
  fi
  prs_scheduled && sched=true
  # "resolving": a pass holds the lock and names the pull request it works on.
  local running='null' l
  for l in "$CONFIG_DIR/locks/prs" "$CONFIG_DIR"/locks/prs.*; do
    if declare -F job_locked >/dev/null && job_locked "$l"; then running="$(jq -c '.running // null' <<<"$state")"; break; fi
  done
  local pending=false; [ ! -e "$CONFIG_DIR/prs-first-run" ] || pending=true
  # The Claude account: signed in now (read live, so a switch shows at once) and whether the last pass found it at its limit.
  local claude; claude="$(prs_claude_info)"
  # The rows on stdin: thousands of them are too long for an argument (128 KB per argument on Linux, 1 MB in all on macOS).
  jq --argjson errors "$errors" --argjson conf "$conf" --argjson now "$now" \
     --slurpfile stf <(printf '%s' "$state") --argjson pending "$pending" --arg user "$user" --argjson sched "$sched" --argjson running "$running" --argjson claude "$claude" '
    . as $rows | $stf[0] as $st | def cnt($s): [$rows[] | select(.state == $s)] | length;
    ([$st.events[]? | select((.at // 0) >= $now - 86400)]) as $day
    | ($now | strflocaltime("%F")) as $date | ([$st.events[]? | select((.at // 0 | strflocaltime("%F")) == $date)]) as $today
    | {at: ($now | todate), user: $user, settings: $conf, schedule: $sched, running: $running,
       firstRunPending: ($pending or $st.firstRunPending == true), errors: $errors,
       claude: $claude,
       summary: {open: ($rows | length), conflicts: cnt("conflict"), unknown: cnt("unknown"), behind: cnt("behind"),
                 ready: cnt("ready"), queued: cnt("queued"), red: cnt("red"), pending: cnt("pending"), draft: cnt("draft"),
                 changes: cnt("changes"), blocked: cnt("blocked"), resolving: (if $running == null then 0 else 1 end),
                 mergedToday: ([$today[] | select(.kind == "merge" and .result == "merged")] | length),
                 resolvedToday: ([$today[] | select((.kind == "resolve" or .kind == "update") and .result == "pushed")] | length),
                 failedToday: ([$today[] | select(.result == "failed")] | length)},
       conflicts: [$rows[] | select(.state == "conflict")],
       ready: [$rows[] | select(.state == "ready")],
       deadChecks: [($st.deadChecks // {})[]],
       prs: $rows, lastRun: ($st.lastRun // null), events: ($day | sort_by(-.at) | .[0:30])}' <<<"$rows"
}

prs_print() {  # stdin: the JSON of prs_report
  jq -r '
    "Your open pull requests\(if .user != "" then " (" + .user + ")" else "" end): \(.summary.open)",
    "  Claude: \(if .claude.signedIn then .claude.email + (if .claude.down then " – not available: " + .claude.why + " (another account: claude auth login)" else "" end) else "not signed in (claude auth login)" end)",
    "  \(.summary.conflicts) with conflicts, \(.summary.ready) ready, \(.summary.behind) behind, \(.summary.pending) checks running, \(.summary.red) red, \(.summary.unknown) not computed yet",
    "  today: \(.summary.mergedToday) merged, \(.summary.resolvedToday) brought up to date, \(.summary.failedToday) failed",
    "  automatic: resolve \(if .settings.autoResolve then "on" else "off" end), merge \(if .settings.autoMerge then "on" else "off" end), schedule \(if .schedule then "on" else "off" end)\(if .firstRunPending then " (the next pass only reports)" else "" end)",
    (.errors[] | "  not read: \(.error | split("\n")[0])"),
    (.deadChecks[]? | "  required check never runs, every merge into \(.base) is refused: \(.repo) \(.base): \(.checks | join(", ")) (deploys prs drop-check \(.repo) \(.base) <check> --yes)"),
    (.prs[] | "  \(.state | ("        " + .)[-8:])  \(.repo)#\(.pr)  \(.title // "" | .[0:56])  – \(.why)\(if (.risk.level // "green") != "green" then "  [\(.risk.level): \(.risk.reasons[0])]" else "" end)"),
    ([.prs[] | select(.skip)] | if length == 0 then empty else "  skipped in the last pass:",
      (.[] | "    \(.repo)#\(.pr)  \(.state) – not \(if .state == "ready" or .state == "queued" then "merged" else "handled" end): \(.skip)") end)'
}

prs_set() {  # prs_set <key> <value>: under a lock, so the app switch and the terminal do not overwrite each other
  local pl="$CONFIG_DIR/locks/prs-settings" rc=0
  mkdir -p "$CONFIG_DIR/locks"
  job_lock_wait "$pl" 30 || die "prs.json is locked by a running process; nothing was changed."
  prs_set_locked "$@" || rc=$?
  job_unlock "$pl"; return $rc
}
prs_set_locked() {
  local v
  case "$1" in
    autoResolve|autoMerge|mergeWithoutChecks|ignoreChecks|readyDrafts|cloudResolve|cloudTypecheck|train)
      case "${2:-}" in on|true|1) v=true ;; off|false|0) v=false ;; *) die_usage "deploys prs set $1 on|off" ;; esac
      prs_conf | jq --arg k "$1" --argjson v "$v" '.[$k] = $v' | prs_save || return 1 ;;
    model)  # the Claude model that resolves conflicts (haiku, sonnet, opus or a full id); "" = the default (sonnet)
      [ -z "${2:-}" ] || [[ "$2" =~ ^[A-Za-z0-9._-]+$ ]] || die_usage "deploys prs set model <haiku|sonnet|opus|model id>"
      prs_conf | jq --arg v "${2:-}" '.model = $v' | prs_save || return 1 ;;
    last)   # a pattern (regex, any case) for titles or branches tried only when nothing else is left; "" = none
      [ -z "${2:-}" ] || jq -n --arg v "$2" '"" | test($v)' >/dev/null 2>&1 || die_usage "deploys prs set last <regex>: not a valid pattern"
      prs_conf | jq --arg v "${2:-}" '.last = $v' | prs_save || return 1 ;;
    perRun|perDay|mergesPerRun)
      [[ "${2:-}" =~ ^[0-9]{1,4}$ ]] || die_usage "deploys prs set $1 <number, 0-9999 (0 = no cap)>"
      prs_conf | jq --arg k "$1" --argjson v "$((10#$2))" '.[$k] = $v' | prs_save || return 1 ;;
    *) die_usage "deploys prs set autoResolve|autoMerge|mergeWithoutChecks|ignoreChecks|readyDrafts|cloudResolve|cloudTypecheck|train on|off | perRun|perDay|mergesPerRun <n> | last <regex> | model <name>" ;;
  esac
  prs_conf | jq -r '"Resolve: \(if .autoResolve then "on" else "off" end)\(if .cloudResolve then " (what fails here goes to the Claude routine)" else "" end), merge: \(if .autoMerge then "on" else "off" end), without checks: \(if .mergeWithoutChecks then "yes" else "no" end), merge train: \(if .train then "on" else "off" end), preview check of resolved conflicts: \(if .cloudTypecheck then "on" else "off" end), caps: \(.perRun) per pass, \(.perDay) per day, \(.mergesPerRun) merges per pass"'
}

prs_main() {
  local yes="" dry=""
  case "${1:-}" in
    set) prs_set "${2:-}" "${3:-}"; return ;;
    claude)  # the Claude account and its limits, asked now; accounts|add|use|remove: saved accounts (lib/claudeprofiles.sh)
      case "${2:-}" in accounts|add|use|remove|login|auto|plan) shift; prs_profiles_main "$@"; return ;; esac
      local cj="${json:-0}" cached="" a
      for a in "${@:2}"; do case "$a" in --json) cj=1 ;; --cached) cached=1 ;; *) die_usage "deploys prs claude [--json] [--cached]" ;; esac; done
      [ -n "$cached" ] || prs_claude_probe
      prs_claude_info | if [ "$cj" = 1 ]; then cat; else jq -r '
        if .signedIn then "Claude: \(.email) (\(.plan))\(if .down then " – not available: " + .why else "" end)" else "Claude: not signed in (claude auth login)" end,
        (.limit.unifiedWindows // {} | to_entries[] | "  \(.key): \((.value.utilization // 0) * 100 | floor) % used, resets \(.value.resetsAt // 0 | todate)")'; fi
      return ;;
    cloud) shift; declare -F prs_cloud_main >/dev/null || die "lib/prscloud.sh is not next to deploys."; prs_cloud_main "$@"; return ;;
    drop-check)  # the user's click: a required check that never runs taken out of the branch's protection
      [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [ -n "${3:-}" ] && [ -n "${4:-}" ] && [ "${5:-}" = --yes ] \
        || die_usage "deploys prs drop-check <owner/name> <branch> <check> --yes"
      require_write "prs drop-check"; prs_drop_check "$2" "$3" "$4"; return ;;
    check) shift; declare -F prscheck_set >/dev/null || die "lib/prscheck.sh is not next to deploys."; prscheck_set "$@"; return ;;
    allow|deny|unlist)
      [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "deploys prs $1 <owner/name>"
      case "$1" in
        allow) prs_conf | jq --arg r "$2" '.allow = (.allow + [$r] | unique) | .deny -= [$r]' | prs_save ;;
        deny) prs_conf | jq --arg r "$2" '.deny = (.deny + [$r] | unique) | .allow -= [$r]' | prs_save ;;
        unlist) prs_conf | jq --arg r "$2" '.allow -= [$r] | .deny -= [$r]' | prs_save ;;
      esac
      prs_conf | jq -r '"Only: \(if (.allow | length) == 0 then "every repo" else (.allow | join(", ")) end); left out: \(if (.deny | length) == 0 then "none" else (.deny | join(", ")) end)"'
      return ;;
    schedule)
      case "${2:-}" in
        on) job_on "$PRS_LABEL" "$PRS_EVERY" DeployCenter-prs prs run --yes
            : > "$CONFIG_DIR/prs-first-run"   # its own file: a running pass writes its state over prs-state.json
            echo "deploys prs runs every $((PRS_EVERY / 60)) minutes (log: ~/Library/Logs/DeployCenter-prs.log). The first pass only reports what it would do." ;;
        off) job_off "$PRS_LABEL"; echo "deploys prs no longer runs by itself." ;;
        ""|status) on_json prs_scheduled || if prs_scheduled; then echo on; else echo off; fi ;;
        *) die_usage "deploys prs schedule on|off" ;;
      esac
      return ;;
    run)
      shift
      while [ "$#" -gt 0 ]; do
        case "$1" in --yes) yes=1 ;; --dry-run) dry=1 ;; *) die_usage "deploys prs run --yes [--dry-run]" ;; esac
        shift
      done
      [ -n "$yes" ] || [ -n "$dry" ] || die_usage "deploys prs run --yes pushes and merges; --dry-run only reports what it would do"
      command -v gh >/dev/null 2>&1 || die "deploys prs needs the GitHub CLI (gh), logged in: gh auth login"
      declare -F prs_run >/dev/null || die "lib/prsfix.sh is not next to deploys."
      prs_run "$dry"; return ;;
    "") ;;
    *) die_usage "Usage: deploys prs [--json] | run --yes [--dry-run] | schedule on|off | set <key> <value> | cloud routine|set-token|prompt|status | allow|deny|unlist <owner/name> | drop-check <owner/name> <branch> <check> --yes" ;;
  esac
  command -v gh >/dev/null 2>&1 || die "deploys prs needs the GitHub CLI (gh), logged in: gh auth login"
  if [ "${json:-0}" = 1 ]; then prs_report; else prs_report | prs_print; fi
}

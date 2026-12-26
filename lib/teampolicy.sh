# shellcheck shell=bash
# lib/teampolicy.sh — the stricter rules of deploy-center.json (docs/TEAM.md, "More rules"), sourced by lib/team.sh.
# Each rule is off until the file names it, and each only ever holds a production deploy back: nothing here starts one.
# --force "why" goes past every rule but `version` (a file newer than this script is refused: it may hold rules this
# script does not know). What a rule cannot read (GitHub down, no access) counts as "not met": fail closed.
#
#   blockOnCriticalAlerts        true: an open critical Dependabot alert in the repo holds it back
#   requireGreenMain             true: the checks of the branch head must have passed (not failed, not still running)
#   requireNoOpenIncident        true: an open issue labelled "incident" in the repo holds it back
#   lockWhileBuilding            true or an environment name: a GitHub deployment of that environment (Production) that
#                                is still queued or building holds the next one back
#   requireStaging               true or an environment name (Staging): the same commit must have a successful GitHub
#                                deployment there first; bakeMinutes: and that long ago
#   requireLabel                 a label ("client-approved") every pull request that would go live must carry: the client's
#                                or the product owner's yes. A commit without a pull request has none.
#   requirePreviewWhenRed        true: when the risk of what waits is red (migrations), the same commit must have a preview
#                                that finished first (a GitHub deployment Preview, or one in this Mac's journal)
#   maxDeploysPerDay, minMinutesBetweenDeploys, noDeployAfterFailureMinutes: counted in this Mac's journal
#   sensitivePaths               globs (CODEOWNERS style): a change to one needs one approval more
#   revertsNeedApproval          false: a revert commit needs no approval; "incident": only while an incident is open
#   hotfixApprovals              the approvals a hotfix needs instead (a pull request of the commit labelled hotfix or
#                                emergency); it only lowers, and approvalsByDay still holds
#   requireCodeOwner             true: only approvals of an owner (CODEOWNERS) of a changed path count
#   production                   true on a Render service: it is production (the iPhone app asks for approvals only there)
#   quietDays                    dates that are frozen whole (a short form of freeze; merged in lib/team.sh)
#   escalation, sbomUrl          text for people (deploys policy explain, team ask); no rule
# Uses team_now, team_journal, journal_add, journal_file, die from lib/team.sh and deploys.

# The keys, as a jq list: lib/team.sh adds them to the known keys and carries them through the merge.
TEAM_POLICY_KEYS='["blockOnCriticalAlerts","requireGreenMain","requireNoOpenIncident","lockWhileBuilding","requireStaging","bakeMinutes","maxDeploysPerDay","minMinutesBetweenDeploys","noDeployAfterFailureMinutes","sensitivePaths","revertsNeedApproval","quietDays","escalation","sbomUrl","hotfixApprovals","requireCodeOwner","production","requireLabel","requirePreviewWhenRed"]'
# The highest `version` of deploy-center.json this script knows.
TEAM_POLICY_VERSION=1

# The checks of these keys for TEAM_VALIDATE (at the top and in each project); $at is the prefix.
TEAM_POLICY_VALIDATE='
def bool_or_env($k; $at): select(has($k)) | .[$k] | select((type == "boolean" or (type == "string" and test("^[A-Za-z0-9 ._-]{1,64}$"))) | not) | "\($at)\($k): true, false or an environment name";
def pol($at):
  (("blockOnCriticalAlerts","requireGreenMain","requireNoOpenIncident") as $k | select(has($k)) | select(.[$k] | type != "boolean") | "\($at)\($k): true or false"),
  bool_or_env("lockWhileBuilding"; $at), bool_or_env("requireStaging"; $at),
  (select(has("bakeMinutes")) | .bakeMinutes | int(1; 10080; "\($at)bakeMinutes")),
  (select(has("maxDeploysPerDay")) | .maxDeploysPerDay | int(1; 1000; "\($at)maxDeploysPerDay")),
  (select(has("minMinutesBetweenDeploys")) | .minMinutesBetweenDeploys | int(1; 10080; "\($at)minMinutesBetweenDeploys")),
  (select(has("noDeployAfterFailureMinutes")) | .noDeployAfterFailureMinutes | int(1; 1440; "\($at)noDeployAfterFailureMinutes")),
  (select(has("sensitivePaths")) | .sensitivePaths | list("\($at)sensitivePaths"; str("\($at)sensitivePaths"))),
  (select(has("revertsNeedApproval")) | select(.revertsNeedApproval | IN(true, false, "incident") | not) | "\($at)revertsNeedApproval: true, false or \"incident\""),
  (select(has("hotfixApprovals")) | .hotfixApprovals | int(0; 10; "\($at)hotfixApprovals")),
  (select(has("requireLabel")) | select((.requireLabel | type == "string" and test("^[^,\\x00-\\x1f]{1,50}$")) | not) | "\($at)requireLabel: the name of a label"),
  (("requireCodeOwner","production","requirePreviewWhenRed") as $k | select(has($k)) | select(.[$k] | type != "boolean") | "\($at)\($k): true or false"),
  (select(has("quietDays")) | .quietDays | list("\($at)quietDays"; select((type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) | not) | "\($at)quietDays: \(tojson) is not YYYY-MM-DD")),
  (select(has("escalation")) | .escalation | list("\($at)escalation"; str("\($at)escalation"))),
  (select(has("sbomUrl")) | select((.sbomUrl | type == "string" and startswith("https://")) | not) | "\($at)sbomUrl: an https:// address");'

: "$TEAM_POLICY_KEYS$TEAM_POLICY_VALIDATE"   # both are read by lib/team.sh (TEAM_VALIDATE, TEAM_MERGE)

# team_glob_jq: def glob_re — a CODEOWNERS-like glob as a regex. "/x" is anchored at the repo root, "x" matches at any
# depth, "dir/" is everything below dir, "**" crosses folders, "*" and "?" do not.
TEAM_GLOB_JQ='def glob_re: . as $g
  | ($g | startswith("/")) as $root | ($g | ltrimstr("/")) as $s
  | ($s | endswith("/")) as $dir
  | ($s | rtrimstr("/") | gsub("(?<c>[.+^$|()\\[\\]{}\\\\])"; "\\\(.c)") | gsub("\\*\\*"; "\u0001") | gsub("\\*"; "[^/]*")
     | gsub("\\?"; "[^/]") | gsub("\u0001/"; "(.*/)?") | gsub("\u0001"; ".*")) as $body
  | (if $root or ($s | rtrimstr("/") | test("/")) then "^" else "^(.*/)?" end) + $body + (if $dir then "/.*$" else "(/.*)?$" end);'

# team_paths_match <globs JSON> <paths JSON>: the paths any glob matches, as a JSON list.
team_paths_match() {
  jq -nc --argjson g "$1" --argjson p "$2" "$TEAM_GLOB_JQ"'[$p[] | select(. as $f | any($g[]; . as $x | $f | test($x | glob_re)))] | unique'
}

# team_is_revert <commit message>: true when the message is git's revert ("Revert \"…\"" or "This reverts commit <sha>").
team_is_revert() {
  printf '%s' "$1" | grep -Eq '^Revert "|This reverts commit [0-9a-f]{7,40}'
}

# team_revert_clean <platform> <project> <repo> <sha>: the commit only takes back the one before it (its files are those
# of the commit before that one), and the host serves one of those two, so nothing goes live that was not live before. A
# message alone proves nothing: anyone can write it. What cannot be read counts as no.
team_revert_clean() {
  local c x w live
  c="$(gh api "repos/$3/commits/$4" 2>/dev/null)" || return 1
  x="$(jq -r '.parents[0].sha // empty' <<< "$c")"; [ -n "$x" ] || return 1
  w="$(gh api "repos/$3/commits/$x" --jq '.parents[0].sha // empty' 2>/dev/null)"; [ -n "$w" ] || return 1
  [ "$(gh api "repos/$3/commits/$w" --jq '.commit.tree.sha // empty' 2>/dev/null)" = "$(jq -r '.commit.tree.sha // "unknown"' <<< "$c")" ] || return 1
  live="$(team_live_deploy "$1" "$2" | jq -r '.sha // empty')"
  [ "$live" = "$x" ] || [ "$live" = "$w" ]
}

# team_journal_counts <name> <now epoch> <journal file>: {today, lastStart, lastFailure} of one project in the journal:
# starts (from the terminal or live in the app; one per deploy id) on the day of now (UTC), and the newest start and failure.
team_journal_counts() {
  local f="$3"
  [ -s "$f" ] || { echo '{"today":0,"lastStart":null,"lastFailure":null}'; return 0; }
  jq -nc --arg n "$1" --argjson now "$2" '
    def t: (.at // "") | tostring | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null;
    [inputs | select(type == "object" and .name == $n) | {t:t, result, start:((.result == "live") or (.result == "forced")
       or (.result == "other" and ((.detail // "") | tostring | startswith("Started")))), id:(.deployId // null)} | select(.t != null)] as $all
    | ($now | gmtime | strftime("%Y-%m-%d")) as $day
    | [$all[] | select(.start)] as $s
    | {today:([$s[] | select((.t | gmtime | strftime("%Y-%m-%d")) == $day) | (.id // (.t | tostring))] | unique | length),
       lastStart:([$s[].t] | max), lastFailure:([$all[] | select(.result == "failed") | .t] | max)}' "$f" 2>/dev/null \
    || echo '{"today":0,"lastStart":null,"lastFailure":null}'
}

# team_deploy_state <repo> <environment> [<sha>]: the newest GitHub deployment of that environment (of that commit, with
# a sha) and its newest status, as {state, at, creator} ({state:"none"} without one). Vercel and Render write these for a
# connected repo. Exit 1 when GitHub cannot be read.
team_deploy_state() {
  local repo="$1" env="$2" sha="${3:-}" q d id st
  q="environment=$(jq -rn --arg e "$env" '$e | @uri')&per_page=5"; [ -z "$sha" ] || q="sha=$sha&$q"
  d="$(gh api "repos/$repo/deployments?$q" 2>/dev/null)" || return 1
  id="$(jq -r 'if type == "array" and length > 0 then .[0].id else empty end' <<< "$d")" || return 1
  [ -n "$id" ] || { echo '{"state":"none"}'; return 0; }
  st="$(gh api "repos/$repo/deployments/$id/statuses?per_page=1" 2>/dev/null)" || return 1
  jq -c --argjson d "$(jq -c '.[0]' <<< "$d")" 'if type == "array" and length > 0 then .[0] else {} end
    | {state:(.state // "pending"), at:(.created_at // $d.created_at), creator:($d.creator.login // null)}' <<< "$st"
}

# team_incidents <repo>: the open issues labelled incident, as [{number, title, sev}] (sev 1–4 from a sev1/SEV-1/P1 label,
# null without one). Exit 1 when GitHub cannot be read.
team_incidents() {
  gh api "repos/$1/issues?state=open&labels=incident&per_page=20" 2>/dev/null | jq -c '
    [.[]? | select(.pull_request | not) | {number, title:((.title // "") | .[0:80]),
      sev:([.labels[]?.name // empty | ascii_downcase | (try capture("^(sev[ -]?|p)(?<n>[0-4])$").n catch empty) | tonumber] | min)}]'
}

# team_main_state <repo> <branch>: green, red, pending or none (no checks at all), from the check runs and the combined
# status of the branch head. Exit 1 when GitHub cannot be read, or not every check run came (GitHub's total_count):
# a red one behind the first 100 must not pass for green.
team_main_state() {
  local cr st
  cr="$(gh api --paginate "repos/$1/commits/$2/check-runs?per_page=100" 2>/dev/null)" || return 1
  # Only the two fields read, so hundreds of runs still fit in one argument (128 KB on Linux).
  cr="$(jq -sce 'if length == 0 then empty else {total:([.[].total_count // 0] | max), check_runs:[.[].check_runs[]? | {status, conclusion}]} end' <<< "$cr")" || return 1
  [ "$(jq '.total > (.check_runs | length)' <<< "$cr")" = false ] || return 1
  st="$(gh api "repos/$1/commits/$2/status" 2>/dev/null)" || return 1
  jq -rn --argjson cr "$cr" --argjson st "$st" '
    [($cr.check_runs // [])[] | if .status != "completed" then "pending"
      elif (.conclusion // "") | IN("failure","timed_out","cancelled","action_required","startup_failure") then "red" else "green" end]
    + [if (($st.statuses // []) | length) == 0 then empty elif $st.state == "success" then "green"
       elif $st.state == "pending" then "pending" else "red" end]
    | if length == 0 then "none" elif index("red") then "red" elif index("pending") then "pending" else "green" end'
}

# team_policy_refuse <platform> <project> <rule> <why>: one rule holds the deploy back. Forced (DEPLOYS_FORCE_REASON), it
# is written to the team journal and the deploy goes on; otherwise the refusal is journaled as skipped and this stops.
team_policy_refuse() {
  local plat="$1" p="$2" rule="$3" why="$4"
  if [ -n "${DEPLOYS_FORCE_REASON:-}" ]; then
    team_journal "$(jq -nc --arg p "$p" --arg pl "$plat" --arg r "$rule" --arg w "$why" --arg me "${TEAM_POLICY_ME:-}" --arg why "$DEPLOYS_FORCE_REASON" \
      '{kind:"forced", project:$p, platform:$pl, rule:$r, by:$me, held:$w, reason:$why}')"
    echo "$p: $why ($rule); deploying anyway (--force: $DEPLOYS_FORCE_REASON)." >&2
    return 0
  fi
  if declare -F journal_add >/dev/null; then
    journal_add "$plat" "$p" skipped "$rule: $why" 2>/dev/null || true
    : > "$CONFIG_DIR/team-refused.$$" 2>/dev/null || true
  fi
  die "$p is not deployed: $why ($rule in deploy-center.json). To deploy anyway: --force \"why\""
}

# team_unlabelled <repo> <comparison JSON, or ""> <sha> <label>: what goes live without the label, in words ("#12 New
# search", "commit abc1234 (no pull request)"), nothing when all have it. Exit 1 when it cannot be told completely.
team_unlabelled() {
  local shas s prs all=""
  if [ -n "$2" ]; then
    [ "$(jq '(.total_commits // 0) > 50 or ((.commits // []) | length) < (.total_commits // 0)' <<< "$2")" = false ] || return 1
    shas="$(jq -r '.commits[]?.sha' <<< "$2")"
  else shas="$3"; fi
  for s in $shas; do
    prs="$(gh api "repos/$1/commits/$s/pulls" 2>/dev/null)" || return 1
    all="$all$(jq -c --arg s "$s" 'if length == 0 then {n:null, s:$s} else .[] | {n:.number, t:(.title // "" | .[0:60]), l:[.labels[]?.name | ascii_downcase]} end' <<< "$prs")"$'\n'
  done
  printf '%s' "$all" | jq -rs --arg l "$4" 'unique | [.[] | select(.n == null or (.l | index($l | ascii_downcase) | not))
    | if .n then "#\(.n) \(.t)" else "commit \(.s[0:7]) (no pull request)" end] | .[0:5] + (if length > 5 then ["\(length - 5) more"] else [] end) | join(", ")'
}

# team_previewed <project> <repo> <sha>: this commit has a finished preview, at GitHub or in this Mac's journal.
team_previewed() {
  local st f
  if st="$(team_deploy_state "$2" Preview "$3")" && [ "$(jq -r .state <<< "$st")" = success ]; then return 0; fi
  f="$(journal_all_file 2>/dev/null)"; [ -s "$f" ] || return 1
  jq -Rne --arg n "$1" --arg s "$3" '[inputs | fromjson? | select(type == "object" and .name == $n and .result == "preview"
    and ((.detail // "") | tostring | startswith("Started") | not) and ((.sha // "") | tostring | . as $x | ($x | length) >= 7 and ($s | startswith($x))))] | length > 0' "$f" >/dev/null 2>&1
}

# team_waiting_rules <platform> <project> <repo> <sha> <rules JSON>: requireLabel and requirePreviewWhenRed, the two that
# read everything between the live commit and <sha>. A first deploy has no live commit: the one commit stands for it. When
# the live commit cannot be told (the host does not answer, or is not Vercel or Render), requireLabel refuses.
team_waiting_rules() {
  local plat="$1" p="$2" repo="$3" sha="$4" live cmp="" label miss level rc=0
  live="$(team_live_deploy "$plat" "$p")" || rc=$?
  [ "$rc" = 0 ] || live=""
  live="$(jq -r '.sha // empty' <<< "$live")"
  if [ -n "$live" ] && [ "$live" != "$sha" ]; then
    cmp="$(gh api "repos/$repo/compare/$live...$sha" 2>/dev/null)" || cmp=unreadable
  fi
  label="$(jq -r '.requireLabel // empty' <<< "$5")"
  if [ -n "$label" ] && [ "$live" != "$sha" ]; then
    if [ -z "$live" ] && [ "$rc" != 2 ]; then
      team_policy_refuse "$plat" "$p" requireLabel "the commit that is live now could not be read from $plat, so not every pull request that would go live is known"
    elif [ "$cmp" = unreadable ] || ! miss="$(team_unlabelled "$repo" "$cmp" "$sha" "$label")"; then
      team_policy_refuse "$plat" "$p" requireLabel "the pull requests that would go live could not be read completely (at most 50 commits)"
    elif [ -n "$miss" ]; then team_policy_refuse "$plat" "$p" requireLabel "the label \"$label\" is missing on $miss"; fi
  fi
  if [ "$(jq -r '.requirePreviewWhenRed // false' <<< "$5")" = true ] && [ "$live" != "$sha" ]; then
    if [ -z "$cmp" ] || [ "$cmp" = unreadable ]; then level=unknown
    else level="$(jq -r "$RISK_DEF"' risk | if .level != "red" and .partial then "unknown" else .level end' <<< "$cmp" 2>/dev/null)" || level=unknown; fi
    case "$level" in
      green|yellow) ;;
      *) team_previewed "$p" "$repo" "$sha" || team_policy_refuse "$plat" "$p" requirePreviewWhenRed "the risk of what waits is $level and ${sha:0:7} has no finished preview yet (deploys deploy $p --preview)" ;;
    esac
  fi
}

# team_policy_gate <platform> <project> <repo> <branch> <sha or ""> <effective JSON>
# Checks the rules above. Sets TEAM_POLICY_SHA (the commit the rules looked at, to pin; empty when none had to) and
# TEAM_POLICY_NEED (the approvals to ask for instead of the file's number, or empty: unchanged). Prints nothing on stdout.
team_policy_gate() {
  local plat="$1" p="$2" repo="$3" ref="${4:-main}" sha="$5" eff="$6" r v now
  TEAM_POLICY_SHA="" TEAM_POLICY_NEED="" TEAM_POLICY_WHY=""
  TEAM_POLICY_ME="$(jq -r '.me // ""' <<< "$eff")"
  r="$(jq -c --arg p "$p" '(.projects[$p] // {}) | with_entries(.value |= .value) | {version:$v} + .' --argjson v "$(jq -c '.version.value // 1' <<< "$eff")" <<< "$eff")"
  v="$(jq -r '.version' <<< "$r")"
  case "$v" in ''|*[!0-9]*) v=999 ;; esac
  [ "$v" -le "$TEAM_POLICY_VERSION" ] || die "deploy-center.json says version $v, and this deploys knows version $TEAM_POLICY_VERSION: it may hold rules this script cannot check. Update deploys (deploys self-update); until then $p is not deployed."
  # Rules that need GitHub: without gh or a repo they cannot be met.
  local gh_rules; gh_rules="$(jq -r '[ (select(.blockOnCriticalAlerts == true) | "blockOnCriticalAlerts"), (select(.requireGreenMain == true) | "requireGreenMain"),
      (select(.requireNoOpenIncident == true) | "requireNoOpenIncident"), (select((.lockWhileBuilding // false) != false) | "lockWhileBuilding"),
      (select((.requireStaging // false) != false) | "requireStaging"), (select((.sensitivePaths // []) != []) | "sensitivePaths"),
      (select(.revertsNeedApproval == false or .revertsNeedApproval == "incident") | "revertsNeedApproval"),
      (select((.requireLabel // "") != "") | "requireLabel"), (select(.requirePreviewWhenRed == true) | "requirePreviewWhenRed"),
      (select(.hotfixApprovals != null) | "hotfixApprovals")] | join(" ")' <<< "$r")"
  now="$(team_now)"
  # The journal rules first: they need no network.
  local c lim
  if [ "$(jq -r '[.maxDeploysPerDay, .minMinutesBetweenDeploys, .noDeployAfterFailureMinutes] | map(select(. != null)) | length' <<< "$r")" -gt 0 ]; then
    c="$(team_journal_counts "$p" "$now" "$(journal_all_file 2>/dev/null)")"
    lim="$(jq -r '.maxDeploysPerDay // empty' <<< "$r")"
    if [ -n "$lim" ] && [ "$(jq -r .today <<< "$c")" -ge "$lim" ]; then
      team_policy_refuse "$plat" "$p" maxDeploysPerDay "$(jq -r .today <<< "$c") deploys today already (at most $lim a day, UTC)"
    fi
    lim="$(jq -r '.minMinutesBetweenDeploys // empty' <<< "$r")"
    if [ -n "$lim" ] && [ "$(jq -r .lastStart <<< "$c")" != null ]; then
      local ago; ago=$(( (now - $(jq -r '.lastStart | floor' <<< "$c")) / 60 ))
      [ "$ago" -ge "$lim" ] || team_policy_refuse "$plat" "$p" minMinutesBetweenDeploys "the last deploy started $ago min ago (at least $lim min apart)"
    fi
    lim="$(jq -r '.noDeployAfterFailureMinutes // empty' <<< "$r")"
    if [ -n "$lim" ] && [ "$(jq -r .lastFailure <<< "$c")" != null ]; then
      local fago; fago=$(( (now - $(jq -r '.lastFailure | floor' <<< "$c")) / 60 ))
      [ "$fago" -ge "$lim" ] || team_policy_refuse "$plat" "$p" noDeployAfterFailureMinutes "a deploy failed $fago min ago (a pause of $lim min after a failure; a rollback is not held back)"
    fi
  fi
  [ -n "$gh_rules" ] || return 0
  local rule
  if ! type -P gh >/dev/null 2>&1 || [ -z "$repo" ]; then
    for rule in $gh_rules; do
      case "$rule" in revertsNeedApproval|sensitivePaths|hotfixApprovals) continue ;; esac   # these only change the approvals
      team_policy_refuse "$plat" "$p" "$rule" "$([ -z "$repo" ] && echo "no GitHub repo is known for it" || echo "checking it needs the gh CLI")"
    done
    return 0
  fi
  local inc="" n
  if [[ " $gh_rules " == *" requireNoOpenIncident "* ]] || [ "$(jq -r '.revertsNeedApproval' <<< "$r")" = incident ]; then
    inc="$(team_incidents "$repo")" || inc=""
  fi
  if [[ " $gh_rules " == *" requireNoOpenIncident "* ]]; then
    if [ -z "$inc" ]; then team_policy_refuse "$plat" "$p" requireNoOpenIncident "the open incidents of $repo could not be read"
    elif [ "$(jq 'length' <<< "$inc")" -gt 0 ]; then
      team_policy_refuse "$plat" "$p" requireNoOpenIncident "an incident is open: $(jq -r '[.[] | "#\(.number) \(.title)"] | join("; ")' <<< "$inc")"
    fi
  fi
  if [[ " $gh_rules " == *" blockOnCriticalAlerts "* ]]; then
    n="$(gh api "repos/$repo/dependabot/alerts?state=open&severity=critical&per_page=100" --jq 'length' 2>/dev/null | head -n 1)"
    case "$n" in
      ''|*[!0-9]*) team_policy_refuse "$plat" "$p" blockOnCriticalAlerts "the Dependabot alerts of $repo could not be read (are they on, and may you read them?)" ;;
      0) ;;
      *) team_policy_refuse "$plat" "$p" blockOnCriticalAlerts "$n critical Dependabot alert(s) open in $repo (deploys vulns)" ;;
    esac
  fi
  if [[ " $gh_rules " == *" requireGreenMain "* ]]; then
    local ms; ms="$(team_main_state "$repo" "$ref")" || ms=unreadable
    case "$ms" in
      green|none) ;;
      red) team_policy_refuse "$plat" "$p" requireGreenMain "the checks of $repo $ref failed" ;;
      pending) team_policy_refuse "$plat" "$p" requireGreenMain "the checks of $repo $ref are still running" ;;
      *) team_policy_refuse "$plat" "$p" requireGreenMain "the checks of $repo $ref could not be read" ;;
    esac
  fi
  if [[ " $gh_rules " == *" lockWhileBuilding "* ]]; then
    local env st; env="$(jq -r 'if .lockWhileBuilding == true then "Production" else .lockWhileBuilding end' <<< "$r")"
    if ! st="$(team_deploy_state "$repo" "$env")"; then team_policy_refuse "$plat" "$p" lockWhileBuilding "the deployments of $repo could not be read"
    elif jq -e '.state | IN("queued","in_progress","pending")' <<< "$st" >/dev/null; then
      team_policy_refuse "$plat" "$p" lockWhileBuilding "a $env deploy is still building$(jq -r '.creator // empty | " (started by " + . + ")"' <<< "$st")"
    fi
  fi
  # The rules that look at one commit: the head of the branch unless one was given.
  if [[ " $gh_rules " == *" requireStaging "* || " $gh_rules " == *" sensitivePaths "* || " $gh_rules " == *" revertsNeedApproval "* || " $gh_rules " == *" hotfixApprovals "* || " $gh_rules " == *" requireLabel "* || " $gh_rules " == *" requirePreviewWhenRed "* ]]; then
    if [ -z "$sha" ]; then
      sha="$(gh api "repos/$repo/commits/$(ref_enc "$ref")" --jq .sha 2>/dev/null | head -n 1)"
      [ -n "$sha" ] || team_policy_refuse "$plat" "$p" "$(echo "$gh_rules" | tr ' ' '\n' | grep -E 'requireStaging|sensitivePaths|revertsNeedApproval|requireLabel|requirePreviewWhenRed' | head -n 1)" "the head of $repo $ref could not be read"
    fi
    TEAM_POLICY_SHA="$sha"; : "$TEAM_POLICY_SHA"   # read by team_gate
  fi
  if [[ " $gh_rules " == *" requireStaging "* ]] && [ -n "$sha" ]; then
    local senv sst bake at; senv="$(jq -r 'if .requireStaging == true then "Staging" else .requireStaging end' <<< "$r")"
    bake="$(jq -r '.bakeMinutes // 0' <<< "$r")"
    if ! sst="$(team_deploy_state "$repo" "$senv" "$sha")"; then team_policy_refuse "$plat" "$p" requireStaging "the $senv deployments of $repo could not be read"
    elif [ "$(jq -r .state <<< "$sst")" != success ]; then
      team_policy_refuse "$plat" "$p" requireStaging "${sha:0:7} has no successful $senv deploy yet ($(jq -r '.state' <<< "$sst"))"
    elif [ "$bake" -gt 0 ]; then
      at="$(jq -r '.at // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0' <<< "$sst")"
      [ $(( (now - at) / 60 )) -ge "$bake" ] || team_policy_refuse "$plat" "$p" bakeMinutes "${sha:0:7} is on $senv since $(( (now - at) / 60 )) min; it bakes $bake min first (ready at $(jq -rn --argjson t "$((at + bake * 60))" '$t | gmtime | strftime("%H:%M UTC")'))"
    fi
  fi
  if [[ " $gh_rules " == *" requireLabel "* || " $gh_rules " == *" requirePreviewWhenRed "* ]] && [ -n "$sha" ]; then team_waiting_rules "$plat" "$p" "$repo" "$sha" "$r"; fi
  local need; need="$(jq -r '.approvals // 0' <<< "$r")"
  case "$need" in ''|*[!0-9]*) return 0 ;; esac   # team_gate says what is wrong with it
  if [[ " $gh_rules " == *" revertsNeedApproval "* ]] && [ -n "$sha" ] && [ "$need" -gt 0 ]; then
    local msg rv; msg="$(gh api "repos/$repo/commits/$sha" --jq '.commit.message' 2>/dev/null)"
    rv="$(jq -r '.revertsNeedApproval' <<< "$r")"
    if team_is_revert "$msg" && { [ "$rv" = false ] || jq -e '[.[] | select((.sev // 9) <= 1)] | length > 0' <<< "${inc:-[]}" >/dev/null 2>&1; } \
      && { team_revert_clean "$plat" "$p" "$repo" "$sha" || { echo "$p: ${sha:0:7} is named a revert, but it is not just the commit before it taken back from what is live: the approvals count." >&2; false; }; }; then
      echo "$p: ${sha:0:7} is a revert; it needs no approval (revertsNeedApproval: $rv)." >&2
      team_journal "$(jq -nc --arg p "$p" --arg pl "$plat" --arg sha "$sha" --arg me "$TEAM_POLICY_ME" --argjson need "$need" '{kind:"revert", project:$p, platform:$pl, sha:$sha, by:$me, need:$need}')"
      TEAM_POLICY_NEED=0; TEAM_POLICY_WHY=revertsNeedApproval; return 0
    fi
  fi
  # hotfixApprovals (IDEEN-74 235): a pull request of the commit labelled hotfix or emergency needs that many instead.
  # Only ever fewer: a higher number is approvals' job. Journaled as kind "hotfix", so the shortcut is on record.
  local hf; hf="$(jq -r '.hotfixApprovals // empty' <<< "$r")"
  if [ -n "$hf" ] && [ -n "$sha" ] && [ "$hf" -lt "$need" ] && gh api "repos/$repo/commits/$sha/pulls" --jq '[.[].labels[]?.name | ascii_downcase] | index("hotfix") or index("emergency")' 2>/dev/null | grep -qx true; then
    echo "$p: ${sha:0:7} is a hotfix (label on its pull request); it needs $hf approval(s) (hotfixApprovals)." >&2
    team_journal "$(jq -nc --arg p "$p" --arg pl "$plat" --arg sha "$sha" --arg me "$TEAM_POLICY_ME" --argjson need "$hf" '{kind:"hotfix", project:$p, platform:$pl, sha:$sha, by:$me, need:$need}')"
    # No return: sensitivePaths still adds its one approval to the hotfix number.
    need="$hf"; TEAM_POLICY_NEED="$hf"; TEAM_POLICY_WHY=hotfixApprovals
  fi
  if [[ " $gh_rules " == *" sensitivePaths "* ]] && [ -n "$sha" ]; then
    local files hit
    # The files of the pull requests the commit belongs to, else of the commit itself.
    if ! files="$(team_changed_files "$repo" "$sha")"; then
      team_policy_refuse "$plat" "$p" sensitivePaths "the changed files of ${sha:0:7} could not be read completely"
      return 0
    fi
    hit="$(team_paths_match "$(jq -c '.sensitivePaths' <<< "$r")" "$files")"
    if [ "$hit" != '[]' ]; then
      TEAM_POLICY_NEED=$((need + 1))
      # shellcheck disable=SC2034  # TEAM_POLICY_WHY is read by lib/team.sh, which sources this file
      TEAM_POLICY_WHY=sensitivePaths
      echo "$p: ${sha:0:7} changes sensitive paths ($(jq -r '.[0:3] | join(", ")' <<< "$hit")$([ "$(jq length <<< "$hit")" -le 3 ] || echo " …")): one approval more ($TEAM_POLICY_NEED)." >&2
    fi
  fi
  return 0
}

# team_journal_extra <name>: what the journal line of a project gets from the team rules, as JSON: policy (the first 16
# hex characters of the SHA-256 of the project's effective rules, from this run's merge; never a network read), class
# (DEPLOYS_CHANGE_CLASS: emergency, normal or standard) and ticket (DEPLOYS_TICKET: letters, digits, # . _ / -).
team_journal_extra() {
  local out='{}' h e
  case "${DEPLOYS_CHANGE_CLASS:-}" in emergency|normal|standard) out="$(jq -c --arg c "$DEPLOYS_CHANGE_CLASS" '. + {class:$c}' <<< "$out")" ;; esac
  case "${DEPLOYS_TICKET:-}" in ''|*[!A-Za-z0-9#._/-]*) ;; *) [ "${#DEPLOYS_TICKET}" -gt 64 ] || out="$(jq -c --arg t "$DEPLOYS_TICKET" '. + {ticket:$t}' <<< "$out")" ;; esac
  e="$(team_eff_file 2>/dev/null)"
  if [ -n "${1:-}" ] && [ -s "$e" ]; then
    h="$(tail -n +2 "$e" | jq -cS --arg n "$1" '.projects[$n] // empty | select([.[] | .from] | any(. != "default" and . != "platform"))
      | with_entries(.value |= .value)' 2>/dev/null | sha256_stdin 2>/dev/null | cut -c1-16)"
    [ -z "$h" ] || out="$(jq -c --arg h "$h" '. + {policy:$h}' <<< "$out")"
  fi
  printf '%s' "$out"
}

# ---------- deploys team ack ----------

# team_ack <at|last> "<what was done>": a follow-up note to a forced deploy (break-glass) in the team journal. <at> is the
# `at` of that line (deploys team journal --json); last is the newest forced one. Writes only the local team journal.
team_ack() {
  local id="${1:-}" note="${2:-}" line
  [ -n "$id" ] && [ -n "$note" ] || die_usage "Usage: deploys team ack <at|last> \"what was done after it\"  (at: from deploys team journal --json)"
  [ -s "$TEAM_JOURNAL" ] || die "No team journal yet ($TEAM_JOURNAL): nothing was forced."
  if [ "$id" = last ]; then line="$(jq -cR 'fromjson? | objects | select(.kind == "forced")' "$TEAM_JOURNAL" 2>/dev/null | tail -n 1)"
  else
    case "$id" in *[!0-9]*) die_usage "<at> is the number in \"at\" of a forced line (deploys team journal --json), or last" ;; esac
    line="$(jq -cR --argjson a "$id" 'fromjson? | objects | select(.kind == "forced" and .at == $a)' "$TEAM_JOURNAL" 2>/dev/null | tail -n 1)"
  fi
  [ -n "$line" ] || die "No forced deploy $id in the team journal."
  if declare -F af_mask >/dev/null; then note="$(printf '%s' "$note" | af_mask 2>/dev/null)" || note="[note not stored: it could not be masked]"; fi
  note="$(printf '%s' "$note" | tr -d '\000-\037' | jq -Rrs '.[0:300]')"
  team_journal "$(jq -c --arg me "$(journal_by)" --arg n "$note" '{kind:"ack", ref:.at, project, sha, by:$me, note:$n}' <<<"$line")"
  jq -r --arg n "$note" '"Noted for the forced deploy of \(.project) at \(.at | todate): \($n)"' <<<"$line"
}

# policy_hash <rules JSON>: the first 16 hex characters of the SHA-256 of a project's rules, as team_journal_extra writes
# them into each journal line (`policy`); deploys changes shows the hash of the rules now.
policy_hash() { jq -cS . <<<"$1" | sha256_stdin 2>/dev/null | cut -c1-16; }

# requireCodeOwner (IDEEN-74 185, 186): team_codeowner_only <repo> <sha> <approvals JSON of team_approvals> keeps the approvals
# whose person owns a changed path by CODEOWNERS (the last matching line wins, as on GitHub; by name, or as an active
# member of an @org/team); the others move to .notOwner. No CODEOWNERS file, or files that cannot be read: none counts.
TEAM_CODEOWNERS_JQ='def co_re: . as $p | glob_re
    | if ($p | endswith("/") | not) and ($p | endswith("**") | not) and ($p | split("/") | last | test("[*?]")) then sub("\\(/\\.\\*\\)\\?\\$$"; "$") else . end;
  [split("\n")[] | sub("#.*$"; "") | gsub("^\\s+|\\s+$"; "") | select(length > 0) | split("\\s+"; null) | map(select(length > 0))
  | {pat:.[0], owners:.[1:]}] as $rules
  | [$files[] as $f | ([$rules[] | select(. as $r | $f | test($r.pat | co_re))] | last // {owners:[]}).owners[]] | unique'
# team_changed_files <repo> <sha>: the files of the pull requests the commit belongs to (every page, at most 3,000 a pull
# request, as GitHub lists them), else of the commit itself, as a JSON list; [] when nothing could be read.
team_changed_files() {
  local repo="$1" sha="$2" files="" nums n pg out all=""
  nums="$(gh api "repos/$repo/commits/$sha/pulls" --jq '[.[].number] | .[0:5] | .[]' 2>/dev/null)" || nums=""
  for n in $nums; do
    pg=1
    while [ "$pg" -le 30 ]; do
      # A page that cannot be read makes the whole list incomplete: fail instead of returning the pages before it.
      out="$(gh api "repos/$repo/pulls/$n/files?per_page=100&page=$pg" --jq '.[].filename' 2>/dev/null)" || { printf '[]'; return 1; }
      [ -n "$out" ] || break
      all="$all$out"$'\n'
      [ "$(printf '%s\n' "$out" | wc -l)" -ge 100 ] || break
      pg=$((pg + 1))
    done
  done
  [ -z "$all" ] || files="$(printf '%s' "$all" | grep -v '^$' | jq -R . | jq -sc 'unique')"
  if [ -z "$files" ] || [ "$files" = '[]' ]; then
    files="$(gh api "repos/$repo/commits/$sha" --jq '[.files[]?.filename]' 2>/dev/null)" || { printf '[]'; return 1; }
  fi
  printf '%s' "${files:-[]}"
}
team_codeowner_only() {
  local repo="$1" sha="$2" a="$3" code="" f files owners='[]' u t ok keep='[]'
  # The first of these files that exists is the one GitHub uses, even when it is empty (then nobody owns anything).
  # Read from the default branch, not from the commit: a change must not be able to make its own author an owner.
  local raw lookup_failed=false
  for f in .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS; do
    if raw="$(gh api "repos/$repo/contents/$f" --jq '.content // ""' 2>&1)"; then
      code="$(printf '%s' "$raw" | tr -d '\n' | base64 -d 2>/dev/null)" || code=""
      break
    fi
    # Only a confirmed missing file (404) moves on to the next location; any other failure: nobody counts.
    case "$raw" in *"404"*|*"Not Found"*) ;; *) lookup_failed=true; break ;; esac
  done
  [ "$lookup_failed" = false ] || code=""
  files="$(team_changed_files "$repo" "$sha")" || files='[]'
  if [ -n "$code" ] && [ -n "$files" ] && [ "$files" != '[]' ]; then
    owners="$(printf '%s' "$code" | jq -Rsc --argjson files "$files" "$TEAM_GLOB_JQ$TEAM_CODEOWNERS_JQ" 2>/dev/null)" || owners='[]'
  fi
  for u in $(jq -r '.have[].user' <<< "$a"); do
    ok=false
    for t in $(jq -r '.[]' <<< "$owners"); do
      case "$t" in
        @*/*) t="${t#@}"; [ "$(gh api "orgs/${t%%/*}/teams/${t#*/}/memberships/$u" --jq '.state // ""' 2>/dev/null)" != active ] || ok=true ;;
        @*) [ "$(printf '%s' "${t#@}" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$u" | tr '[:upper:]' '[:lower:]')" ] || ok=true ;;
      esac
      [ "$ok" = false ] || break
    done
    [ "$ok" = false ] || keep="$(jq -c --arg u "$u" '. + [$u]' <<< "$keep")"
  done
  jq -c --argjson k "$keep" '.notOwner = [.have[] | select(.user as $u | $k | index($u) | not)] | .have = [.have[] | select(.user as $u | $k | index($u))]' <<< "$a"
}

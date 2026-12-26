# shellcheck shell=bash
# lib/x-policy.sh — `deploys policy`: the same policy decision the iPhone app makes (ios/App/Policy.swift), with the same
# reason codes, in the same order (device → mdm → role → projects → freeze → window → approval → ticket; docs/POLICY.md).
#
#   deploys policy explain <project> [--action deploy|preview|rollback|cancel|bulk] [--phone] [--ticket <text>] [--offline] [--json]
#                                              whether that would go ahead now, and every reason why not (starts nothing)
#   deploys policy decide <facts.json>         the decision table: a facts object, or {"cases": [...]} (tests/fixtures/shared)
#   deploys policy codes [--json]              the reason codes, with what to do
#   deploys policy export [--json]             the team rules each project gets here, as JSON (for tests and comparisons)
#   deploys policy diff <old.json> <new.json>  what a change of deploy-center.json changes for which project
#   deploys policy exceptions [--file <f>] [--days 7] [--json]   the exceptions, and which end soon
#   deploys policy rules <deploy-center.json>  the rules that file gives each project, offline (compared with the iPhone app's)
#   deploys policy template small|regulated|agency               a deploy-center.json to start from (printed only)
#
# Nothing here deploys, writes the team file or asks GitHub for more than `deploys team ask` does. Sourced by deploys; uses
# team_effective, team_sources, team_window_denied, team_ask, team_now, die, die_usage, json.
# x-command: policy | the policy decision of the iPhone app on the Mac: explain why a deploy would be refused, the decision table, reason codes, export, diff of team files, exceptions, templates | deploys policy explain <project> [--action a] [--phone] [--ticket t] [--offline] [--json] | decide <facts.json> | codes | export | diff <old> <new> | exceptions [--days 7] | rules <file> | template small|regulated|agency

POLICY_ORDER="device mdm role projects freeze window approval ticket"

# code|stage|source|text|what to do — the same table as Policy.codes (scripts/check-policy-codes.py holds them together).
POLICY_CODES='device.passcode|device|device|This iPhone has no passcode.|Set a passcode in Settings › Face ID & Passcode.
device.audit|device|device|The audit log cannot be written on this iPhone.|Free some storage, then try again; cancelling a build still works.
mdm.deploy.off|mdm|mdm|Your organization does not allow deploys from this iPhone.|Deploy from a Mac, or ask your IT.
mdm.rollback.off|mdm|mdm|Your organization does not allow rollbacks from this iPhone.|Roll back from a Mac, or ask your IT.
mdm.project.blocked|mdm|mdm|Your organization blocks this project on an iPhone.|Use a Mac for this project.
mdm.bulk.max|mdm|mdm|More projects at once than your organization allows.|Pick fewer projects.
role.viewer|role|mdm|This iPhone is set to look only.|Ask your IT for the deployer role.
mac.observer|role|app|Your Mac is in observer mode.|Turn it off where it was set (deploys readonly off, DEPLOYS_READONLY or the team observer list), then pull to refresh.
role.observer|role|team|You are an observer in deploy-center.json.|Ask a team admin to take you off the observers.
login.unknown|role|team|The team lists observers, and this iPhone does not know your GitHub login.|Add a GitHub token.
role.team|role|team|deploy-center.json does not let your GitHub login do this from the iPhone (roles, phoneUsers).|Add a GitHub token, or ask a team admin for a role.
team.file|projects|team|deploy-center.json has errors.|Fix the file (deploys team validate).
team.stale|projects|team|The team rules from the Mac are older than an hour.|Pull to refresh, so the phone reads them itself.
phone.off|projects|team|deploy-center.json does not allow production deploys from the iPhone.|Deploy from a Mac.
commit.unsigned|projects|team|GitHub does not show this commit as verified (requireSignedCommits).|Sign the commit and push it again.
rollback.plan|projects|team|No successful production deploy in the history to roll back to (requireRollbackPlan).|Deploy from a Mac with --force and a reason.
rollback.off|projects|team|deploy-center.json does not allow rollbacks from the iPhone (rollbackPolicy, iphone.allowRollback).|Roll back from a Mac.
bulk.max|projects|team|More projects at once than the team allows (bulkPolicy).|Pick fewer projects.
freeze.active|freeze|team|Deploys are frozen.|Wait until the freeze ends, or ask a team admin.
window.closed|window|team|Outside the shared deploy window.|Wait for the window, or ask for an exception.
hours.outside|window|team|Outside the hours for deploys from the iPhone.|Wait for the hours, or deploy from a Mac.
approval.unreadable|approval|team|The approvals could not be checked.|Check the connection and the GitHub token, then try again.
approval.blocked|approval|team|Changes were requested.|Resolve the review first.
approval.missing|approval|team|Not enough approvals.|Ask a teammate to approve.
approval.groups|approval|team|The approvals do not come from enough groups.|Ask someone from another group of approverGroups to approve.
ticket.missing|ticket|team|No ticket named in the change.|Name the ticket (like OPS-123) in the commit or pull request.
check.failed||app|A check could not be made, so nothing goes ahead.|Try again; if it stays, send the diagnostics to your admin.'

policy_codes_json() {
  printf '%s\n' "$POLICY_CODES" | jq -Rnc '[inputs | split("|") | {code:.[0], stage:.[1], source:.[2], text:.[3], todo:.[4]}]'
}

# The decision table, as Policy.combine: facts in, the reason codes in order out. Unknown keys are refused.
POLICY_DECIDE_JQ='
def known: ["kind","count","passcode","auditUnwritable","mdmViewer","mdmDeployOff","mdmRollbackOff","mdmBlocked","mdmBulkMax","observer","macObserver","loginUnknown","teamRoleDenied","commitUnverified",
  "fileProblems","teamStale","phoneOff","rollbackAllowed","noRollbackTarget","bulkMax","freeze","windowOpen","hoursOpen","previewWindow","need","previewNeed",
  "rollbackNeed","bulkNeed","have","groupsNeed","groupsHave","approvalsUnreadable","approvalsBlocked","ticketRequired","ticketPresent","excepted","failed"];
def decide:
  if (type != "object") or ((keys - known) | length > 0) or ((.kind // "") | IN("deploy","preview","rollback","cancel","bulk") | not)
  then error("facts: unknown key or kind") else . end
  | . as $f | $f.kind as $k | (($k == "deploy") or ($k == "bulk")) as $ships | ($f.excepted // []) as $ex
  | [ $order[] as $s
      | if (($f.failed // []) | index($s)) then "check.failed"
        elif $s == "device" then (if $f.passcode == false then "device.passcode" else empty end),
          (if $f.auditUnwritable == true and $k != "cancel" then "device.audit" else empty end)
        elif $s == "mdm" then
          (if $f.mdmDeployOff and ($k | IN("deploy","bulk","preview")) then "mdm.deploy.off" else empty end),
          (if $f.mdmRollbackOff and $k == "rollback" then "mdm.rollback.off" else empty end),
          (if $f.mdmBlocked and $k != "cancel" then "mdm.project.blocked" else empty end),
          (if $k == "bulk" and $f.mdmBulkMax != null and ($f.count // 1) > $f.mdmBulkMax then "mdm.bulk.max" else empty end)
        elif $s == "role" then
          (if $f.mdmViewer then "role.viewer" else empty end),
          (if $f.macObserver then "mac.observer" else empty end),
          (if $f.observer then "role.observer" elif $f.loginUnknown then "login.unknown" else empty end),
          (if $f.teamRoleDenied then "role.team" else empty end)
        elif $s == "projects" then
          (if ($ships or $k == "rollback") and $f.fileProblems then "team.file" else empty end),
          (if ($ships or $k == "rollback") and $f.teamStale then "team.stale" else empty end),
          (if $ships and $f.phoneOff then "phone.off" else empty end),
          (if $ships and $f.commitUnverified then "commit.unsigned" else empty end),
          (if $ships and $f.noRollbackTarget then "rollback.plan" else empty end),
          (if $k == "rollback" and $f.rollbackAllowed == false then "rollback.off" else empty end),
          (if $k == "bulk" and $f.bulkMax != null and ($f.count // 1) > $f.bulkMax then "bulk.max" else empty end)
        elif $s == "freeze" then (if $ships and $f.freeze then "freeze.active" else empty end)
        elif $s == "window" then
          (if ($ships or ($k == "preview" and $f.previewWindow)) and $f.windowOpen == false and ($ex | index("window") | not) then "window.closed" else empty end),
          (if $ships and $f.hoursOpen == false and ($ex | index("hours") | not) then "hours.outside" else empty end)
        elif $s == "approval" then
          ({deploy:([($f.need // 0), ($f.groupsNeed // 0)] | max), bulk:([($f.need // 0), ($f.bulkNeed // 0), ($f.groupsNeed // 0)] | max),
            preview:($f.previewNeed // 0), rollback:($f.rollbackNeed // 0), cancel:0}[$k]) as $need
          | if $need <= 0 then empty elif $f.approvalsUnreadable then "approval.unreadable" elif $f.approvalsBlocked then "approval.blocked"
            elif ($f.have // 0) < $need then "approval.missing"
            elif $ships and ($f.groupsHave // 0) < ($f.groupsNeed // 0) then "approval.groups" else empty end
        elif $s == "ticket" then (if $ships and $f.ticketRequired and ($f.ticketPresent | not) and ($ex | index("ticket") | not) then "ticket.missing" else empty end)
        else empty end ]
  | reduce .[] as $c ([]; if index($c) then . else . + [$c] end)
  | {allowed:(length == 0), codes:.};'

policy_decide_facts() { jq -c --argjson order "$(printf '%s\n' $POLICY_ORDER | jq -Rnc '[inputs]')" "$POLICY_DECIDE_JQ decide"; }

policy_decide() {
  local f="${1:-}"; [ -n "$f" ] || die_usage "Usage: deploys policy decide <facts.json>"
  [ -f "$f" ] || die "No file $f"
  local order; order="$(printf '%s\n' $POLICY_ORDER | jq -Rnc '[inputs]')"
  jq -c --argjson order "$order" "$POLICY_DECIDE_JQ"'
    if type == "object" and has("cases") then [.cases[] | (.facts | decide) as $d | {case, codes:$d.codes, want, ok:($d.codes == .want)}]
    else decide end' "$f" || die "$f: the facts could not be read (deploys policy codes lists what they decide)"
}

# A ticket like OPS-123 or #42 (UTF-8, ISO-8601 and the like are no tickets), as Policy.hasTicket.
policy_has_ticket() {
  jq -nr --arg t "$1" '($t | gsub("\\(#[0-9]+\\)[ \\t\\r]*(?=\n|$)|Merge pull request #[0-9]+"; "")) as $t
    | ($t | test("#[0-9]+\\b")) or ([$t | scan("\\b([A-Z][A-Z0-9]{1,9})-[0-9]+\\b")[]] - ["UTF","ISO","SHA","RFC","TLS","SSL","HTTP","IPV","MD","ES","WCAG"] | length > 0)'
}

# The policy parts of one team file for one project: the project's entry replaces the top one (Policy.extras).
POLICY_EXTRAS_JQ='def ext($n; $now):
  . as $c | (($c.projects // {})[$n] // {}) as $p
  # The value of the project wins, false included: the alternative operator of jq would skip a false.
  | def pick($k): if ($p | has($k)) then $p[$k] else $c[$k] end;
  def flag($o; $k; $d): if ($o | type) == "object" and ($o | has($k)) then $o[$k] else $d end;
  def end_of: tostring | if test("T") then (sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null) else (. as $d | ($d + "T23:59:59Z") | try fromdateiso8601 catch null | if . and (todate[0:10] == $d) then . + 1 else null end) end;
  {previewApprovals:(pick("previewPolicy").approvals // 0), previewWindow:flag(pick("previewPolicy"); "window"; false),
   rollbackAllow:flag(pick("rollbackPolicy"); "allow"; true), rollbackApprovals:(pick("rollbackPolicy").approvals // 0),
   bulkMax:(pick("bulkPolicy").max // null), bulkApprovals:(pick("bulkPolicy").approvals // 0),
   requireTicket:(pick("requireTicket") == true),
   exceptions:[($c.exceptions // [])[] | select(type == "object" and ((.reason // "") | tostring | gsub("\\s"; "") != "") and (.rule | IN("window","hours","ticket")))
               | select(.project == $n or .project == "*") | . + {end:(.until | end_of)}],
   excepted:[($c.exceptions // [])[] | select(type == "object" and ((.reason // "") | tostring | gsub("\\s"; "") != "") and (.rule | IN("window","hours","ticket")))
             | select((.project == $n or .project == "*") and ((.until | end_of) // 0) > $now) | .rule] | unique};'

policy_config_for() {   # policy_config_for <project> <eff>: the team file that speaks for it (the one in its repo, else the first)
  local repo; repo="$(jq -r --arg p "$1" '.projects[$p].repo.value // ""' <<< "$2")"
  team_sources 2>/dev/null | jq -c --arg r "$repo" '[.[] | select(.config)] | ((map(select(.repo == $r))[0]) // .[0]) | .config // {}'
}

# Whether a window (deploy-center.json "window" or "iphone.hours") is open now, in each window's own zone: true, false or "".
policy_window_open() {
  local w="$1" nows='{}' z now
  [ -n "$w" ] && [ "$w" != null ] || { echo true; return 0; }
  while IFS= read -r z; do
    if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ] || [ -z "$z" ]; then now="$(now_parts)"
    elif [ -f "/usr/share/zoneinfo/$z" ]; then now="$(TZ="$z" LC_ALL=C date '+%a %H:%M %Y-%m-%d' | tr '[:upper:]' '[:lower:]')"
    else echo ""; return 0; fi
    nows="$(jq -c --arg z "$z" --arg d "${now%% *}" --arg t "$(echo "$now" | cut -d' ' -f2)" --arg dt "${now##* }" '. + {($z): {day:$d, time:$t, date:$dt}}' <<<"$nows")"
  done < <(echo "$w" | jq -r '(if type == "array" then . else [.] end)[] | (.tz // "")' | sort -u)
  echo "$w" | jq -r --argjson nows "$nows" "$TEAM_WINDOW_RULE"' | (.denied | not)' 2>/dev/null || echo ""
}

policy_explain() {
  local p="" kind=deploy phone="" ticket="" offline="" count=1
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --action) [ "$#" -gt 1 ] || die_usage "$1 takes a value"; kind="$2"; shift ;;
      --phone) phone=1 ;;
      --ticket) [ "$#" -gt 1 ] || die_usage "$1 takes a value"; ticket="$2"; shift ;;
      --count) [ "$#" -gt 1 ] || die_usage "$1 takes a value"; count="$2"; shift ;;
      --offline) offline=1 ;;
      -*) die_usage "Usage: deploys policy explain <project> [--action deploy|preview|rollback|cancel|bulk] [--phone] [--ticket <text>] [--offline] [--json]" ;;
      *) p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys policy explain <project> [--action deploy|preview|rollback|cancel|bulk] [--phone] [--ticket <text>] [--offline] [--json]"
  case "$kind" in deploy|preview|rollback|cancel|bulk) ;; *) die_usage "--action is deploy, preview, rollback, cancel or bulk" ;; esac
  case "$count" in ''|*[!0-9]*) die_usage "--count takes a whole number" ;; esac
  local eff cfg failed='[]' shut now facts a
  now="$(team_now)"
  if ! eff="$(team_effective 2>/dev/null)"; then eff='{}'; failed='["projects"]'; fi
  cfg="$(policy_config_for "$p" "$eff")"; [ -n "$cfg" ] || cfg='{}'
  facts="$(jq -c --arg p "$p" --arg k "$kind" --argjson n "$count" --argjson failed "$failed" --argjson now "$now" --argjson cfg "$cfg" "$POLICY_EXTRAS_JQ"'
    ($cfg | ext($p; $now)) as $x
    | {kind:$k, count:$n, failed:$failed,
       observer:(((.readonly.source // "") == "team" and ((.readonly.from // "") | test("^(observers in|viewer)"))) or ((.viewerIn // []) | index($p) != null)),
       loginUnknown:((.readonly.source // "") == "team" and ((.readonly.from // "") | contains("cannot tell who you are"))),
       need:(.projects[$p].approvals.value // 0 | if type == "number" then . else 0 end),
       groupsNeed:(.projects[$p].approvalsFromGroups.value // 0 | if type == "number" then . else 0 end),
       fileProblems:((.projects[$p].approvals.value // 0 | type) != "number"),
       previewNeed:$x.previewApprovals, previewWindow:$x.previewWindow, rollbackAllowed:$x.rollbackAllow, rollbackNeed:$x.rollbackApprovals,
       bulkNeed:$x.bulkApprovals, ticketRequired:$x.requireTicket, excepted:$x.excepted}
      + (if $x.bulkMax != null then {bulkMax:$x.bulkMax} else {} end)' <<< "$eff")"
  # The team file's errors (as deploys team validate finds them).
  if [ "$cfg" != '{}' ] && [ -n "$(jq -r "$TEAM_VALIDATE" <<< "$cfg" 2>/dev/null)" ]; then facts="$(jq -c '.fileProblems = true' <<< "$facts")"; fi
  shut="$(TEAM_EFF_CACHE="$eff" team_window_denied "$p")"
  case "$shut" in
    "") ;;
    "the shared deploy freeze"*) facts="$(jq -c '.freeze = true' <<< "$facts")" ;;
    "outside the shared deploy window"*) facts="$(jq -c '.windowOpen = false' <<< "$facts")" ;;
    *) facts="$(jq -c '.failed += ["window"]' <<< "$facts")" ;;
  esac
  if [ -n "$phone" ]; then
    local h o; h="$(jq -c --arg p "$p" '.projects[$p].iphone.value.hours // null' <<< "$eff")"
    o="$(policy_window_open "$h")"
    facts="$(jq -c --arg p "$p" --arg o "$o" --argjson eff "$eff" '.phoneOff = ($eff.projects[$p].iphone.value.allowDeploy == false)
      | if $o == "" then .failed += ["window"] else .hoursOpen = ($o == "true") end' <<< "$facts")"
  fi
  # This Mac's own observer mode (deploys readonly on, DEPLOYS_READONLY) refuses a real deploy, whoever the team says you are.
  # An iPhone linked to this Mac refuses it too (mac.observer).
  local ro=""
  if [ -z "$phone" ]; then
    ro="$(readonly_from 2>/dev/null || true)"
    [ -z "$ro" ] || facts="$(jq -c '.observer = true' <<< "$facts")"
  elif [ -n "$(readonly_from 2>/dev/null || true)" ]; then
    facts="$(jq -c '.macObserver = true' <<< "$facts")"
  fi
  ticket="${ticket:-${DEPLOYS_TICKET:-}}"   # deploys reads --ticket itself (lib/x-change.sh) and hands it over
  [ -z "$ticket" ] || facts="$(jq -c --argjson t "$(policy_has_ticket "$ticket")" '.ticketPresent = $t' <<< "$facts")"
  # Approvals: asked of GitHub as `deploys team ask` does, unless --offline (then they count as not checked).
  if [ "$(jq -r --arg k "$kind" '{deploy:([.need, .groupsNeed] | max), bulk:([.need, .bulkNeed, .groupsNeed] | max), preview:.previewNeed, rollback:.rollbackNeed, cancel:0}[$k]' <<< "$facts")" -gt 0 ]; then
    if [ -z "$offline" ] && a="$(team_ask "$p" 1 2>/dev/null)" && [ -n "$a" ]; then
      facts="$(jq -c --argjson a "$a" '.have = ($a.have // [] | length) | .approvalsBlocked = (($a.changesRequested // []) | length > 0)
        | .groupsHave = ($a.groups.have // [] | length)' <<< "$facts")"
    else facts="$(jq -c '.approvalsUnreadable = true' <<< "$facts")"; fi
  fi
  local d; d="$(policy_decide_facts <<< "$facts")" || die "The decision could not be made for $p"
  # previewPolicy, rollbackPolicy and bulkPolicy are the iPhone app's rules so far: said when the answer here leans on one.
  local out; out="$(jq -c --arg p "$p" --argjson f "$facts" --argjson codes "$(policy_codes_json)" --arg phone "$phone" --arg ro "$ro" \
    '{project:$p, action:$f.kind, allowed, reasons:[.codes[] as $c | $codes[] | select(.code == $c)
        | if $c == "role.observer" and $ro != "" then .text = "This Mac is in observer mode (\($ro))." | .todo = "Turn it off: deploys readonly off." else . end], facts:$f}
     + (if $phone == "" and ({preview:($f.previewNeed > 0 or $f.previewWindow), rollback:($f.rollbackNeed > 0 or ($f.rollbackAllowed | not)),
          bulk:($f.bulkNeed > 0 or $f.bulkMax != null)}[$f.kind] == true) then {macSkips:"\($f.kind)Policy"} else {} end)' <<< "$d")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '"\(.project), \(.action): " + (if .allowed then "would go ahead." else "refused." end),
    (.reasons[] | "  \(.code)  \(.text) \(.todo)"),
    (if .macSkips then "  (on this Mac the real command does not apply \(.macSkips) yet; the iPhone app does)" else empty end),
    (if (.facts.approvalsUnreadable // false) then "  (approvals were not checked; without --offline they are asked of GitHub)" else empty end)' <<< "$out"
}

# The team rules each project gets here, values only (for tests, and to compare with the iPhone app).
policy_export() {
  local eff; eff="$(team_effective)" || die "Could not work out the team config (see above)"
  jq -c '{observers:(.observers.value // []),
          projects:(.projects | map_values(with_entries(select(.key | IN("approvals","approvalsValidHours","window","freeze","iphone","blockOnChangesRequested","ignored","repo","branch"))) | map_values(.value)
                    | (.freeze |= (if . then map(del(.source)) else . end))))}' <<< "$eff"
}

# The rules one team file gives each project, offline (the same merge for a file alone: defaults, then the project's entry).
POLICY_FILE_JQ='def rules($n): . as $c | (($c.projects // {})[$n] // {}) as $p
  # The value of the project wins, false and 0 included: the alternative operator of jq would skip a false.
  | def pk($k): if ($p | has($k)) then $p[$k] else $c[$k] end;
  {approvals:(pk("approvals") // 0), approvalsValidHours:pk("approvalsValidHours"),
     window:pk("window"), freeze:([($c.freeze // []) | if type == "array" then .[] else . end] + [($p.freeze // []) | if type == "array" then .[] else . end]),
     iphone:(($c.iphone // {}) + ($p.iphone // {})), blockOnChangesRequested:(pk("blockOnChangesRequested") == true),
     ignored:(($p.ignored // false) or ((($c.ignored // []) | index($n)) != null)),
     previewPolicy:pk("previewPolicy"), rollbackPolicy:pk("rollbackPolicy"),
     bulkPolicy:pk("bulkPolicy"), requireTicket:(pk("requireTicket") == true),
     exceptions:[($c.exceptions // [])[] | select(.project == $n or .project == "*") | {rule, until}]}
  | with_entries(select(.value != null and .value != [] and .value != {}));
def names: [(.projects // {} | keys[]), (.ignored // [])[]] | unique;'

policy_diff() {
  local a="${1:-}" b="${2:-}"
  [ -n "$a" ] && [ -n "$b" ] || die_usage "Usage: deploys policy diff <old deploy-center.json> <new deploy-center.json>"
  [ -f "$a" ] || die "No file $a"; [ -f "$b" ] || die "No file $b"
  local out; out="$(jq -n -c --slurpfile o "$a" --slurpfile n "$b" "$POLICY_FILE_JQ"'
    ($o[0]) as $old | ($n[0]) as $new
    | ((["*"] + ($old | names) + ($new | names)) | unique) as $all
    | [$all[] as $p | ($old | rules($p)) as $x | ($new | rules($p)) as $y
       | ((($x | keys) + ($y | keys)) | unique) as $ks
       | [$ks[] | select($x[.] != $y[.]) | {key:., old:$x[.], new:$y[.]}] | select(length > 0) | {project:(if $p == "*" then "(every other project)" else $p end), changes:.}]' 2>/dev/null)" \
    || die "$a or $b is not a JSON object"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if length == 0 then "No project gets other rules." else
    (.[] | "\(.project):", (.changes[] | "  \(.key): \(.old | tojson) → \(.new | tojson)")) end' <<< "$out"
}

# The rules one team file gives each project, offline and normalized, in the form ios/Tests checks TeamRules.rules and
# Policy.extras against (1275): the same file must give the same rules on the phone and here.
policy_rules() {
  local f="${1:-}"; [ -n "$f" ] || die_usage "Usage: deploys policy rules <deploy-center.json>"
  [ -f "$f" ] || die "No file $f"
  # Only exceptions that count, as the iPhone app reads them (Policy.extras): a reason, a rule that can be lifted, a real day.
  jq -S "$POLICY_FILE_JQ"'
    def real_day: tostring | if test("T") then (sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null) != null)
      else (. as $d | ($d + "T23:59:59Z") | try (fromdateiso8601 | todate[0:10] == $d) catch false) end;
    def ok_exception: type == "object" and ((.project // "") | type == "string" and . != "") and ((.rule // "") | IN("window","hours","ticket"))
      and ((.reason // "") | type == "string" and gsub("\\s"; "") != "") and ((.until // "") | type == "string" and real_day);
    . as $c | [names[] as $n | ($c | rules($n)) as $r | {key:$n, value:{
      approvals:$r.approvals, approvalsValidHours:($r.approvalsValidHours // null), freeze:($r.freeze // [] | length),
      window:($r.window // [] | if type == "array" then length else 1 end), blockOnChangesRequested:$r.blockOnChangesRequested,
      ignored:$r.ignored, phoneDeploy:(($r.iphone // {}).allowDeploy != false),
      phoneHours:(($r.iphone // {}).hours // [] | if type == "array" then length else 1 end),
      previewApprovals:($r.previewPolicy.approvals // 0), previewWindow:($r.previewPolicy.window == true),
      rollbackAllow:($r.rollbackPolicy.allow != false), rollbackApprovals:($r.rollbackPolicy.approvals // 0),
      bulkMax:($r.bulkPolicy.max // null), bulkApprovals:($r.bulkPolicy.approvals // 0), requireTicket:$r.requireTicket,
      exceptions:($c.exceptions // [] | if type == "array" then . else [] end
        | map(select(ok_exception and (.project == $n or .project == "*")) | .rule) | sort)}}] | from_entries' "$f" || die "$f is not a JSON object"
}

policy_exceptions() {
  local file="" days=7 now cfgs
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --file) [ "$#" -gt 1 ] || die_usage "$1 takes a value"; file="$2"; shift ;;
      --days) [ "$#" -gt 1 ] || die_usage "$1 takes a value"; days="$2"; shift ;;
      *) die_usage "Usage: deploys policy exceptions [--file <deploy-center.json>] [--days 7] [--json]" ;;
    esac
    shift
  done
  case "$days" in ''|*[!0-9]*) die_usage "--days takes a whole number" ;; esac
  now="$(team_now)"
  if [ -n "$file" ]; then [ -f "$file" ] || die "No file $file"; cfgs="$(jq -c '[{repo:"(file)", config:.}]' "$file")" || die "$file is not JSON"
  else cfgs="$(team_sources 2>/dev/null | jq -c '[.[] | select(.config)]')"; fi
  local out; out="$(jq -c --argjson now "$now" --argjson soon "$((10#$days * 86400))" '
    def end_of: tostring | if test("T") then (sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null) else (. as $d | ($d + "T23:59:59Z") | try fromdateiso8601 catch null | if . and (todate[0:10] == $d) then . + 1 else null end) end;
    [.[] | .repo as $r | (.config.exceptions // [])[] | select(type == "object")
     | (.until | end_of) as $e
     | {repo:$r, project, rule, until, reason:(.reason // ""),
        state:(if ((.reason // "") | tostring | gsub("\\s"; "")) == "" then "invalid: no reason"
               elif (.rule | IN("window","hours","ticket")) | not then "invalid: \(.rule) cannot be excepted"
               elif $e == null then "invalid: until"
               elif $e <= $now then "ended" elif $e - $now <= $soon then "ends soon" else "active" end)}]' <<< "$cfgs")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if length == 0 then "No exceptions in the team files." else (.[] | "\(.project)  \(.rule)  until \(.until)  [\(.state)]  \(.reason)  (\(.repo))") end' <<< "$out"
}

# A deploy-center.json to start from (1174, 1175). Printed only: you commit it yourself, after deploys team validate.
policy_template() {
  local s='"$schema":"https://raw.githubusercontent.com/Pschmetzer/deploy-center/main/docs/deploy-center.schema.json","version":1'
  case "${1:-}" in
    small) jq -n "{$s, approvals:0, window:{days:[\"mon\",\"tue\",\"wed\",\"thu\",\"fri\"], from:\"08:00\", to:\"18:00\"}, rollbackPolicy:{allow:true}}" ;;
    regulated|strict) local y; y="$(date +%Y)"; [ "$(date +%m%d)" -gt 0102 ] || y=$((y - 1))  # the freeze running or coming next
      jq -n "{$s, approvals:1, approvalsValidHours:24, blockOnChangesRequested:true, dismissStale:true, requireTicket:true,
        window:{days:[\"mon\",\"tue\",\"wed\",\"thu\"], from:\"09:00\", to:\"16:00\", tz:\"Europe/Berlin\"},
        freeze:[{from:\"$y-12-22\", to:\"$((y + 1))-01-02\", reason:\"Year-end freeze\"}],
        iphone:{allowDeploy:true, hours:{days:[\"mon\",\"tue\",\"wed\",\"thu\",\"fri\"], from:\"09:00\", to:\"17:00\", tz:\"Europe/Berlin\"}},
        previewPolicy:{approvals:0}, rollbackPolicy:{allow:true, approvals:0}, bulkPolicy:{max:5, approvals:2},
        observers:[\"auditor-login\"], exceptions:[]}" ;;
    agency) jq -n "{$s, approvals:1, approvalsValidHours:72, window:{days:[\"mon\",\"tue\",\"wed\",\"thu\",\"fri\"], from:\"09:00\", to:\"17:00\"},
        projects:{\"client-a-web\":{approvals:2}, \"client-b-shop\":{iphone:{allowDeploy:false}}}, bulkPolicy:{max:10},
        groups:{\"client-a\":[\"client-a-web\"]}}" ;;
    *) die_usage "Usage: deploys policy template small|regulated|agency  (prints a deploy-center.json; writes nothing)" ;;
  esac
}

# The extra checks of `deploys team doctor` for one repo with a team file (1167, 1179, 1180): branch protection of the
# default branch, CODEOWNERS for the team file, and what the file asks for. Prints one JSON object.
policy_doctor_repo() {
  local repo="$1" path="$2" cfg="$3" branch prot code owners="" f
  branch="$(gh api "repos/$repo" --jq '.default_branch // empty' 2>/dev/null)"; [ -n "$branch" ] || branch=main
  local err unknown=false
  prot=false
  if err="$(gh api "repos/$repo/branches/$branch/protection" 2>&1 >/dev/null)"; then prot=true
  # A ruleset protects too, and is readable without admin rights; the classic API then answers 404 or 403.
  elif gh api "repos/$repo/rules/branches/$branch" --jq 'any(.[]; .type == "pull_request" or .type == "update")' 2>/dev/null | grep -qx true; then prot=true
  else case "$err" in *"not protected"*) ;; *) unknown=true ;; esac; fi
  for f in .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS; do
    code="$(gh api "repos/$repo/contents/$f" --jq '.content // empty' 2>/dev/null | tr -d '\n' | base64 -d 2>/dev/null)" || code=""
    [ -z "$code" ] || { owners="$(policy_codeowners "$code" "$path")"; break; }
  done
  local year; year="$(date +%Y)"; [ "$(date +%m%d)" -gt 0101 ] || year=$((year - 1))   # the year end running or coming next
  jq -nc --arg r "$repo" --arg p "$path" --arg b "$branch" --argjson prot "$prot" --argjson unk "$unknown" --arg o "$owners" --argjson c "$cfg" --argjson y "$year" '
    {repo:$r, path:$p, defaultBranch:$b, readFrom:$b, protected:$prot, codeowners:(if $o == "" then null else ($o | split(" ")) end),
     approvals:([$c.approvals // 0] + [($c.projects // {})[] | .approvals // 0] | max), observers:(($c.observers // []) | length)}
    | .problems = [(if .protected then empty elif $unk then "the protection of \($b) could not be read (that needs admin rights on the repo)" else "the default branch \($b) is not protected: anyone who can push can change the rules" end),
                   (if .codeowners == null then "no CODEOWNERS entry covers \($p): add one for the team admins (docs/TEAM.md)" else empty end),
                   (if .approvals == 0 then "no project needs an approval (approvals: 0)"
                    # Some need one: name those that go to production without (a day with more approvals counts as one).
                    else (($c.projects // {}) | to_entries[] | .key as $k | .value
                          | select((.approvals // $c.approvals // 0) == 0 and (.approvalsByDay // $c.approvalsByDay) == null
                                   and .ignored != true and (($c.ignored // []) | index($k)) == null)
                          | "projects.\($k): a production deploy needs no approval (approvals: 0)") end),
                   # Only for a team that freezes at all: last year'\''s dates do not cover this year end.
                   ([$c, ($c.projects // {})[]]
                    | [.[] | (.freeze // empty | if type == "array" then .[] else . end), (.quietDays // [] | .[] | {from:., to:.})
                       | select(type == "object" and (.from | type) == "string" and (.to | type) == "string")]
                    | if length > 0 and all(.[]; .to[0:10] < "\($y)-12-24" or .from[0:10] > "\($y + 1)-01-01")
                      then "no freeze over the coming year end (\($y)-12-24 to \($y + 1)-01-01)" else empty end)]'
}

# The owners CODEOWNERS gives <path> (the last matching line wins), or nothing. Patterns: a leading / anchors at the root,
# * and ** match as in .gitignore for a file at the root; a pattern ending in / names a folder.
policy_codeowners() {
  local text="$1" path="$2" line pat rest dir owners=""
  while IFS= read -r line; do
    line="${line%%#*}"; read -r pat rest <<< "$line" || true
    [ -n "$pat" ] || continue
    case "$pat" in
      */) dir="${pat%/}"   # everything under the folder; a leading / (or a / inside) anchors it at the root
        case "$dir" in
          /*|*/*) case "$path" in ${dir#/}/*) owners="$rest" ;; esac ;;
          *) case "/$path" in */$dir/*) owners="$rest" ;; esac ;;
        esac
        continue ;;
    esac
    pat="${pat#/}"; pat="${pat#\*\*/}"
    # shellcheck disable=SC2254  # a CODEOWNERS pattern: matched as a glob on purpose
    case "$path" in $pat) owners="$rest" ;; esac
  done <<< "$text"
  printf '%s' "$owners"
}

x_policy_main() {
  local sub="${1:-}"; [ "$#" = 0 ] || shift
  case "$sub" in
    explain) policy_explain "$@" ;;
    decide) policy_decide "$@" ;;
    codes) if [ "${json:-0}" = 1 ]; then policy_codes_json; else printf '%s\n' "$POLICY_CODES" | awk -F'|' '{printf "%-20s %-9s %s %s\n", $1, $2, $4, $5}'; fi ;;
    export) policy_export ;;
    diff) policy_diff "$@" ;;
    exceptions) policy_exceptions "$@" ;;
    rules) policy_rules "$@" ;;
    template) policy_template "$@" ;;
    *) die_usage "Usage: deploys policy explain <project> [--action a] [--phone] [--ticket t] [--offline] | decide <facts.json> | codes | export | diff <old> <new> | exceptions [--days 7] | rules <file> | template small|regulated|agency" ;;
  esac
}

# The checks of `deploys team validate` for the policy keys, put into TEAM_VALIDATE (lib/team.sh): the helpers and the
# checks of each level before def common's own checks, the exceptions before the version check.
POLICY_VALIDATE_DEFS='
def bool($at): if type == "boolean" then empty else "\($at): true or false" end;
def policy($at; $ok): if type != "object" then "\($at): must be an object" else unknown($ok; "\($at).") ,
    (select(has("approvals")) | .approvals | int(0; 10; "\($at).approvals")), (select(has("max")) | .max | int(1; 500; "\($at).max")),
    (select(has("allow")) | .allow | bool("\($at).allow")), (select(has("window")) | .window | bool("\($at).window")) end;
'
POLICY_VALIDATE_COMMON='
    (select(has("previewPolicy")) | .previewPolicy | policy("\($at)previewPolicy"; ["approvals","window"])),
    (select(has("rollbackPolicy")) | .rollbackPolicy | policy("\($at)rollbackPolicy"; ["allow","approvals"])),
    (select(has("bulkPolicy")) | .bulkPolicy | policy("\($at)bulkPolicy"; ["max","approvals"])),
    (select(has("requireTicket")) | .requireTicket | bool("\($at)requireTicket")),
'
POLICY_VALIDATE_TOP='
  (select(has("exceptions")) | .exceptions | list("exceptions"; if type != "object" then "exceptions: each must be {project, rule, until, reason}" else
     unknown(["project","rule","until","reason"]; "exceptions."), (.project | str("exceptions.project")),
     (select((.rule | IN("window","hours","ticket")) | not) | "exceptions.rule: window, hours or ticket (a freeze and approvals cannot be excepted)"),
     (select((.until | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}(T.*)?$")) | not) | "exceptions.until: needed, as YYYY-MM-DD"),
     (select(((.reason // "") | type != "string") or ((.reason // "") | gsub("\\s"; "") == "")) | "exceptions.reason: needed (an exception without a reason does not count)") end)),
'
if [ -n "${TEAM_VALIDATE:-}" ]; then
  _m='def common($at):'; _n='  (select(has("version") and .version != 1)'
  case "$TEAM_VALIDATE" in *"$_m"*"$_n"*|*"$_n"*"$_m"*) ;; *) TEAM_VALIDATE='"the policy keys cannot be checked: lib/x-policy.sh no longer matches lib/team.sh"' ;; esac
  # Cut and join: bash 3.2 keeps the quotes of a quoted ${v/a/b} replacement as text.
  # The rest by length, not with ${v#*"$_m"}: that takes 100 ms on a text of this size (lib/x-identity.sh).
  _p="${TEAM_VALIDATE%%"$_m"*}"; TEAM_VALIDATE="$_p$POLICY_VALIDATE_DEFS$_m$POLICY_VALIDATE_COMMON${TEAM_VALIDATE:$((${#_p} + ${#_m}))}"
  _p="${TEAM_VALIDATE%%"$_n"*}"; TEAM_VALIDATE="$_p$POLICY_VALIDATE_TOP$_n${TEAM_VALIDATE:$((${#_p} + ${#_n}))}"
  unset _m _n _p
fi

# team doctor, per repo with a file (lib/team.sh): where the file is read from, its protection and CODEOWNERS.
policy_doctor_lines() {
  local extra
  extra="$(policy_doctor_repo "$(jq -r .repo <<< "$1")" "$(jq -r .path <<< "$1")" "$(jq -c .config <<< "$1")")"
  jq -r '"\(.repo): read from the default branch \(.defaultBranch)\(if .protected then " (protected)" else "" end)\(if .codeowners then ", CODEOWNERS: " + (.codeowners | join(" ")) else "" end), \(.observers) observer(s)", (.repo as $r | .problems[] | "\($r): note: \(.)")' <<< "$extra"
}
# team doctor --json: {login, repos:[{repo, path, errors, ok, defaultBranch, protected, codeowners …}], ok}.
team_doctor_json() {
  local src r rows='[]' o
  src="$(DEPLOYS_TEAM_REFRESH=1 team_sources)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    if [ "$(jq -r 'has("config") and (has("error") | not)' <<< "$r")" = true ]; then
      o="$(jq -c .config <<< "$r" | jq -r "$TEAM_VALIDATE" 2>/dev/null | jq -R -s -c 'split("\n") | map(select(. != ""))')" || o='["the file could not be checked"]'
      if declare -F policy_doctor_repo >/dev/null; then
        o="$(policy_doctor_repo "$(jq -r .repo <<< "$r")" "$(jq -r .path <<< "$r")" "$(jq -c .config <<< "$r")" | jq -c --argjson e "$o" '. + {errors:$e, ok:($e == [])}')"
      else o="$(jq -c --argjson e "$o" '{repo, path, errors:$e, ok:($e == [])}' <<< "$r")"; fi
    else o="$(jq -c '{repo, path:null, errors:(if .error and ((.error | startswith("not a GitHub owner/name")) | not) then [.error] else [] end), note:(.note // .error // "no deploy-center.json"), ok:true} | .ok = (.errors == [])' <<< "$r")"; fi
    rows="$(jq -c --argjson o "$o" '. + [$o]' <<< "$rows")"
  done < <(jq -c '.[]' <<< "$src")
  jq -nc --arg me "$1" --argjson r "$rows" '{login:(if $me == "" then null else $me end), repos:$r, ok:($me != "" and all($r[]; .ok))}'
  [ "$(jq -r --arg me "$1" --argjson r "$rows" -n '$me != "" and all($r[]; .ok)')" = true ]
}

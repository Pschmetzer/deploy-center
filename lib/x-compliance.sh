# shellcheck shell=bash
# lib/x-compliance.sh — `deploys compliance`: how the deploy controls stand, and a folder of evidence for an auditor
# (IDEEN-74-ios-enterprise K820–K837). Read-only towards the hosts: nothing is deployed, nothing is asked of GitHub (the
# team config is read from its cache, as `deploys team` left it).
#
#   deploys compliance [check] [--days 90] [--json] [--exit-zero]
#   deploys compliance evidence --dir <new folder> [--days 90] [--sample 10] [--seed <n>] [--tar]
#
# check: one line per control, each with its status (ok, warn, fail, info) and the controls it helps with (SOC 2,
# ISO 27001:2022). The controls: production projects need approvals (deploy-center.json "approvals"), approvals expire
# (approvalsValidHours), a freeze or a deploy window is set, the journal's hash chain holds, the newest journal copy is at
# most 14 days old, every journal line of the period names who ran it (by), deploys with --force in the period (each has
# its reason), and production deploys of projects that need approvals with no approval and no --force in the team
# journal near them. Exit 1 when a control fails (--exit-zero: 0 all the same), so CI can hold on it.
# These are helps for an audit, not a certification.
#
# evidence: writes into a folder that does not exist yet (or is empty): the journal of the period as CSV, the result of
# `journal verify`, the team journal of the period (reasons masked), the effective team config (which rules applied, from
# which file and commit), this check as JSON, a reproducible sample of production deploys with their approvals, and
# README.txt with the SHA-256 of every file. Files are 0600, the folder 0700. With lib/x-change.sh also: the team journal's
# chain, --force deploys and their follow-up notes, deploys by ticket, freeze breaches, the key access review and the audit
# log with imported iPhone logs. --tar: also <folder>.tar.gz, one file to hand over.
# Sourced by deploys; uses SELF, CONFIG_DIR, TEAM_JOURNAL, journal_file, team_effective, af_mask, mtime, die, die_usage, json.
# x-command: compliance | how the deploy controls stand (approvals, freeze, journal chain, backups, who, --force) and an evidence folder for an audit | deploys compliance [check] [--days 90] [--json] [--exit-zero] | evidence --dir <new folder> [--days 90] [--sample 10] [--seed <n>] [--tar]

# compliance_controls_from <now> <days> <effective team config> <team journal JSON array> <verify JSON> <backup age days or ""> :
# stdin is the journal. Prints {days, since, controls:[{id, title, status, detail, controls:[..], items?:[..]}], counts}.
compliance_controls_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson eff "$3" --argjson tj "$4" --argjson ver "$5" --arg bk "$6" "$AUDIT_NEAR_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    ($now - $days * 86400) as $since
    | [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t >= $since and .t <= $now) ] as $j
    | [ $tj[] | select(type == "object" and (.at | type) == "number" and .at >= $since and .at <= $now) ] as $tjp
    | (($eff.projects // {}) | to_entries | map(select((.value.ignored.value // false) != true))) as $prods
    | ($prods | map(select(((.value.approvals.value // 0) | tonumber? // 0) >= 1))) as $guarded
    | ($guarded | map(.key)) as $gnames
    | [
        ( if ($prods | length) == 0 then
            {id:"change.approvals", title:"Production deploys need an approval", status:"info",
             detail:"No project in the team config yet (deploys team add <owner/repo>, then a deploy-center.json with \"approvals\": 1)."}
          else ($prods | length) as $n | ($guarded | length) as $g |
            {id:"change.approvals", title:"Production deploys need an approval",
             status:(if $g == $n then "ok" elif $g == 0 then "fail" else "warn" end),
             detail:"\($g) of \($n) project(s) need at least one approval before a production deploy.",
             items:($prods | map(select(((.value.approvals.value // 0) | tonumber? // 0) < 1) | .key) | .[0:20])} end ),
        ( if ($guarded | length) == 0 then
            {id:"change.approvals-expire", title:"Approvals expire", status:"info", detail:"No project needs approvals, so none can expire."}
          else ($guarded | map(select(.value.approvalsValidHours.value | type == "number"))) as $e |
            {id:"change.approvals-expire", title:"Approvals expire",
             status:(if ($e | length) == ($guarded | length) then "ok" else "warn" end),
             detail:"\($e | length) of \($guarded | length) project(s) that need approvals let them count for a limited time (approvalsValidHours).",
             items:($guarded | map(select((.value.approvalsValidHours.value | type) != "number") | .key) | .[0:20])} end ),
        ( ($prods | map(select(((.value.freeze.value // []) | length) > 0 or .value.window.value != null))) as $f |
          {id:"change.freeze", title:"A freeze or a deploy window is set", status:(if ($f | length) > 0 then "ok" else "info" end),
           detail:(if ($f | length) > 0 then "\($f | length) project(s) have a freeze or a deploy window." else "No freeze and no deploy window (deploys freeze, deploy-center.json \"freeze\" or \"window\")." end)} ),
        ( if $ver == null then {id:"journal.chain", title:"The journal hash chain holds", status:"info", detail:"No journal yet."}
          elif (($ver.broken // []) | length) > 0 then
            {id:"journal.chain", title:"The journal hash chain holds", status:"fail",
             detail:"The link before line(s) \($ver.broken | map(tostring) | join(", ")) does not match: a line was changed or removed (deploys journal verify)."}
          elif ($ver.truncated // false) then
            {id:"journal.chain", title:"The journal hash chain holds", status:"fail", detail:"The end of the journal looks cut off (deploys journal verify)."}
          else {id:"journal.chain", title:"The journal hash chain holds", status:"ok",
                detail:"\($ver.lines // 0) line(s), \($ver.linked // 0) linked to the line before."} end ),
        ( if $ver == null then {id:"journal.backup", title:"A recent copy of the journal", status:"info", detail:"No journal yet."}
          elif $bk == "" then {id:"journal.backup", title:"A recent copy of the journal", status:"warn", detail:"No copy of the journal yet (deploys journal backup)."}
          elif ($bk | tonumber) <= 14 then {id:"journal.backup", title:"A recent copy of the journal", status:"ok", detail:"The newest copy is \($bk) day(s) old."}
          else {id:"journal.backup", title:"A recent copy of the journal", status:"warn", detail:"The newest copy is \($bk) days old (deploys journal backup)."} end ),
        ( ($j | map(select((.by // "") | tostring | length > 0)) | length) as $w |
          {id:"journal.who", title:"Every journal line names who ran it", status:(if ($j | length) == 0 then "info" elif $w == ($j | length) then "ok" else "warn" end),
           detail:(if ($j | length) == 0 then "No journal line in the period." else "\($w) of \($j | length) line(s) in the period name who ran them (by). Lines the app writes have none; DEPLOYS_BY names a CI job." end)} ),
        ( ($tjp | map(select(.kind == "forced"))) as $f |
          {id:"change.forced", title:"Deploys past a missing approval (--force)", status:(if ($f | length) == 0 then "ok" else "warn" end),
           detail:"\($f | length) deploy(s) with --force in the period\(if ($f | length) > 0 then "; each has its reason in the team journal" else "" end).",
           items:($f | map("\(.at | todate) \(.project // "?") by \(.by // "?"): \(.reason // "")") | .[0:20])} ),
        ( [ $j[] | select((.result == "live" or .result == "forced") and ((.name // "") as $n | $gnames | index($n)))
            | . as $d | select(any($tjp[]; (.kind == "approved" or .kind == "forced") and .project == $d.name and near(.at; .sha; $d.t; $d.sha)) | not) ] as $u |
          {id:"change.unapproved", title:"Production deploys with a recorded approval", status:(if ($gnames | length) == 0 then "info" elif ($u | length) == 0 then "ok" else "fail" end),
           detail:(if ($gnames | length) == 0 then "No project needs approvals." elif ($u | length) == 0 then "Every production deploy in the journals, of projects that need approvals, has an approval or a --force. Deploys only the host knows: deploys audit gaps."
                   else "\($u | length) production deploy(s) of projects that need approvals have no approval and no --force near them in the team journal (started on another Mac, in the host dashboard, or from the iPhone app). Only the journals are checked here: deploys audit gaps also asks the hosts." end),
           items:($u | map("\(.at) \(.platform // "?") \(.name) \(.by // "")") | .[0:20])} )
      ]
    | map(. + {controls:({
        "change.approvals":["SOC 2 CC8.1","ISO 27001 A.8.32"], "change.approvals-expire":["SOC 2 CC8.1"],
        "change.freeze":["SOC 2 CC8.1","ISO 27001 A.8.32"], "journal.chain":["SOC 2 CC7.2","ISO 27001 A.8.15"],
        "journal.backup":["SOC 2 A1.2","ISO 27001 A.8.13"], "journal.who":["SOC 2 CC6.1","ISO 27001 A.8.15"],
        "change.forced":["SOC 2 CC8.1"], "change.unapproved":["SOC 2 CC8.1","ISO 27001 A.8.32"]}[.id] // [])})
    | {days:$days, since:($since | todate), controls:., counts:(group_by(.status) | map({key:.[0].status, value:length}) | from_entries)}'
}

# compliance_sample_from <seed> <size> <team journal JSON array> <names that need approvals JSON>: stdin is the journal of the
# period as JSON lines. Prints CSV: at,platform,project,by,approved,approvers. The same seed picks the same deploys.
compliance_sample_from() {
  jq -sr --argjson seed "$1" --argjson k "$2" --argjson tj "$3" --argjson g "$4" "$AUDIT_NEAR_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def csv: tostring | if test("^[=+@-]") then "\u0027" + . else . end | "\"" + gsub("\""; "\"\"") + "\"";
    [ .[] | select(type == "object" and (.platform | IN("cli", "claude", "disk") | not) and (.result == "live" or .result == "forced")) | . + {t: ts} | select(.t != null) ] as $d
    # A linear congruential generator, so the sample is the same on every Mac for the same seed.
    | (reduce range(0; $d | length) as $i ({s:$seed, r:[]}; .s = ((.s * 1103515245 + 12345) % 2147483648) | .r += [{i:$i, k:.s}])
       | .r | sort_by(.k) | .[0:$k] | map(.i) | sort) as $pick
    | ["at","platform","project","by","needs_approval","approved","approvers"] | map(csv) | join(","),
      ($pick[] as $i | $d[$i] as $x
       | ([ $tj[] | select((.kind == "approved" or .kind == "forced") and .project == $x.name and near(.at; .sha; $x.t; $x.sha)) ][0]) as $a
       | [$x.at, ($x.platform // ""), $x.name, ($x.by // ""), (if ($g | index($x.name)) then "yes" else "no" end),
          (if $a == null then "no" elif $a.kind == "forced" then "forced" else "yes" end),
          ($a.approvals // [] | map(.user // "") | join(" "))] | map(csv) | join(","))'
}

compliance_backup_age() {   # days since the newest copy in config/backups, or nothing
  local newest m
  declare -F journal_backup_files >/dev/null || return 0
  newest="$(journal_backup_files "$CONFIG_DIR/backups" 2>/dev/null | head -n 1)" || true
  [ -n "$newest" ] || return 0
  m="$(mtime "$CONFIG_DIR/backups/$newest" 2>/dev/null)" || return 0
  echo $(( ($(date +%s) - m) / 86400 ))
}

compliance_team_journal() {   # this Mac's and the imported team journals as one JSON array
  audit_all team | jq -cRs '[split("\n")[] | fromjson?]' 2>/dev/null || echo '[]'
}

compliance_eff() {   # the effective team config from the cache only: no network
  local e; e="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null)" || e=""
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$e" && echo "$e" || echo '{}'
}

compliance_verify() {   # `journal verify --json`, or null without a journal
  local jf v; jf="$(journal_file)"
  [ -s "$jf" ] || { echo null; return 0; }
  v="$(json=1 "$SELF" journal verify --json 2>/dev/null)" || true
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$v" && echo "$v" || echo '{"lines":0,"linked":0,"broken":["?"],"truncated":false}'
}

compliance_report() {   # compliance_report <days>: the check as JSON; imported logs (deploys audit import) count too
  audit_all journal | compliance_controls_from "$(date +%s)" "$1" "$(compliance_eff)" "$(compliance_team_journal)" "$(compliance_verify)" "$(compliance_backup_age)"
}

compliance_check() {
  local days=90 exitzero=0 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --exit-zero) exitzero=1 ;;
      *) die_usage "Usage: deploys compliance [check] [--days 90] [--json] [--exit-zero]" ;;
    esac
    shift
  done
  out="$(compliance_report "$days")" || die "Could not read the journal or the team config"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    echo "Deploy controls, the last $days day(s) (a help for an audit, not a certification):"
    jq -r '.controls[] | "  \(.status | ascii_upcase | .[0:4] | . + (" " * (5 - length)))\(.title): \(.detail)\(if (.controls | length) > 0 then " [" + (.controls | join(", ")) + "]" else "" end)",
                         (.items // [] | .[] | "         - \(.)")' <<<"$out"
    echo "Evidence for an auditor: deploys compliance evidence --dir <new folder>"
  fi
  [ "$exitzero" = 1 ] && return 0
  jq -e '.counts.fail // 0 | . == 0' >/dev/null <<<"$out" || return 1
  return 0
}

compliance_write() {   # compliance_write <file>: stdin into a 0600 file
  ( umask 077; cat > "$1" ) || die "Could not write $1"
  chmod 600 "$1" 2>/dev/null || true
}

compliance_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

# compliance_github <dir> <since YYYY-MM-DD>: the two files that need GitHub, left out without gh or with
# DEPLOYS_NO_GITHUB: the branch protection of each repo as it is now, and the commits that changed a team file since
# then. Prints the names written.
compliance_github() {
  local d="$1" since="$2" out r p c rows="[]"
  [ -z "${DEPLOYS_NO_GITHUB:-}" ] && command -v gh >/dev/null 2>&1 || return 0
  # Exit 1 only says that a branch is unprotected or unreadable: the report is evidence either way.
  if out="$("$SELF" branch-protection --exit-zero --json 2>/dev/null)" && jq -e '.repos' >/dev/null 2>&1 <<<"$out"; then
    jq . <<<"$out" | compliance_write "$d/branch-protection.json" && echo branch-protection.json
  fi
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    for p in deploy-center.json .deploy-center.json; do
      c="$(gh api "repos/$r/commits?path=$p&since=${since}T00:00:00Z&per_page=100" \
        --jq '[.[] | {sha: .sha, at: .commit.committer.date, by: (.author.login // .commit.author.name), title: (.commit.message | split("\n")[0])}]' 2>/dev/null)" || c=null
      # An unreadable repo is named with commits null: not the same as no change.
      rows="$(jq -c --arg r "$r" --arg p "$p" --argjson c "${c:-null}" 'if $c == [] then . else . + [{repo: $r, path: $p, commits: $c}] end' <<<"$rows")"
    done
  done < <(team_repo_list)
  jq . <<<"$rows" | { if declare -F af_mask >/dev/null; then af_mask; else cat; fi; } | compliance_write "$d/team-file-changes.json" && echo team-file-changes.json
}

compliance_evidence() {
  local dir="" days=90 size=10 seed="" since eff tj g f out extra="" tar=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --dir) [ -n "${2:-}" ] || die_usage "--dir takes a folder"; dir="$2"; shift ;;
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --sample) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--sample takes a number, 1 or more" ;; esac; size="$2"; shift ;;
      --seed) case "${2:-}" in ''|*[!0-9]*) die_usage "--seed takes a number" ;; esac; seed="$2"; shift ;;
      --tar) tar=1 ;;
      *) die_usage "Usage: deploys compliance evidence --dir <new folder> [--days 90] [--sample 10] [--seed <n>] [--tar]" ;;
    esac
    shift
  done
  [ -n "$dir" ] || die_usage "Usage: deploys compliance evidence --dir <new folder> [--days 90] [--sample 10] [--seed <n>] [--tar]"
  if [ -e "$dir" ]; then
    [ -d "$dir" ] || die "$dir is a file, not a folder"
    [ -z "$(ls -A "$dir" 2>/dev/null)" ] || die "$dir is not empty: evidence goes into a new folder, so nothing of yours is overwritten"
  fi
  ( umask 077; mkdir -p "$dir" ) || die "Could not make $dir"
  chmod 700 "$dir" 2>/dev/null || true
  [ -n "$seed" ] || seed="$(date +%Y%m%d)"
  since="$(jq -rn --argjson t "$(( $(date +%s) - days * 86400 ))" '$t | strftime("%Y-%m-%d")')"
  eff="$(compliance_eff)"; tj="$(compliance_team_journal)"
  "$SELF" journal export --since "$since" 2>/dev/null | compliance_write "$dir/journal.csv"
  compliance_verify | jq . | compliance_write "$dir/journal-verify.json"
  # The team journal of the period; a hand-typed --force reason may hold a secret, so it is masked again.
  jq -c --argjson since "$(( $(date +%s) - days * 86400 ))" '.[] | select((.at | type) == "number" and .at >= $since)' <<<"$tj" \
    | { if declare -F af_mask >/dev/null; then af_mask; else cat; fi; } | compliance_write "$dir/team-journal.jsonl"
  jq '{me, readonly, observers:.observers.value, sources, projects:(.projects // {} | map_values(with_entries(select(.key as $k | ["approvals","approvalsValidHours","freeze","window","ignored","repo","branch"] | index($k)))))}' <<<"$eff" \
    | compliance_write "$dir/team-config.json"
  out="$(compliance_report "$days")" || die "Could not read the journal or the team config"
  jq . <<<"$out" | compliance_write "$dir/controls.json"
  g="$(jq -c '[(.projects // {}) | to_entries[] | select(((.value.approvals.value // 0) | tonumber? // 0) >= 1 and (.value.ignored.value // false) != true) | .key]' <<<"$eff")"
  jq -cRs --argjson since "$(( $(date +%s) - days * 86400 ))" '
      def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
      split("\n")[] | fromjson? | select(type == "object") | select((ts // 0) >= $since)' < <(audit_all journal) \
    | compliance_sample_from "$seed" "$size" "$tj" "$g" | compliance_write "$dir/sample.csv"
  ! declare -F change_evidence >/dev/null || extra="$(change_evidence "$dir" "$days")"
  extra="$extra $(compliance_github "$dir" "$since")"
  {
    echo "Deploy Center evidence, written $(date -u +%Y-%m-%dT%H:%M:%SZ) for the $days day(s) since $since."
    echo "A help for an audit, not a certification. Nothing here holds a key; reasons and details are masked."
    echo
    echo "journal.csv          the deploy journal of the period (deploys journal export)"
    echo "journal-verify.json  its hash chain checked (deploys journal verify)"
    echo "team-journal.jsonl   approvals, --force deploys with their reasons, refusals (team journal)"
    echo "team-config.json     the rules that applied: approvals, approvalsValidHours, freeze, window, and the files they came from"
    echo "controls.json        deploys compliance check --json"
    echo "sample.csv           $size production deploy(s) picked with seed $seed, with their approval (deploys compliance evidence --seed $seed picks the same)"
    for f in $extra; do printf '%-20s %s\n' "$f" "deploys change, freeze-breaches, keys review, audit (see docs/COMPLIANCE.md)"; done
    echo
    echo "SHA-256:"
    for f in journal.csv journal-verify.json team-journal.jsonl team-config.json controls.json sample.csv $extra; do
      printf '%s  %s\n' "$(compliance_sha "$dir/$f")" "$f"
    done
  } | compliance_write "$dir/README.txt"
  echo "Wrote the evidence for the last $days day(s) to $dir ($(jq -r '[.counts | to_entries[] | "\(.value) \(.key)"] | join(", ")' <<<"$out"))."
  echo "README.txt lists the files and their SHA-256."
  if [ -n "$tar" ]; then
    ( umask 077; tar -czf "${dir%/}.tar.gz" -C "$(dirname "$dir")" "$(basename "$dir")" ) || die "Could not write ${dir%/}.tar.gz"
    echo "And as one file: ${dir%/}.tar.gz"
  fi
}

# The points of each profile: docs/policy-profiles.json, which the iPhone app reads the same way (PolicyCheck). Kept here
# too because the installed CLI carries no docs/; tests/policy-rules-tests.sh compares both.
COMPLIANCE_PROFILES='{"small":[{"id":"window"},{"id":"rollbackAllowed"}],
"agency":[{"id":"approvals","atLeast":1},{"id":"approvalsValidHours","atMost":72},{"id":"window"},{"id":"bulkMax","atMost":10}],
"regulated":[{"id":"approvals","atLeast":1},{"id":"approvalsValidHours","atMost":24},{"id":"blockOnChangesRequested"},{"id":"dismissStale"},{"id":"requireTicket"},{"id":"window"},{"id":"freeze"},{"id":"iphoneHours"},{"id":"bulkApprovals","atLeast":2}]}'

# compliance_profile <name> [--file f] [--json] [--exit-zero]: which points of a profile each project of a team file
# misses. Reads one file, offline. Profiles are recommendations, not a certification.
compliance_profile() {
  local name="${1:-}" file="deploy-center.json" js="${json:-0}" zero="" out
  [ "$#" = 0 ] || shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --file) file="${2:-}"; shift ;;
      --json) js=1 ;;
      --exit-zero) zero=1 ;;
      *) die_usage "Usage: deploys compliance check --profile small|agency|regulated [--file deploy-center.json] [--json] [--exit-zero]" ;;
    esac
    shift
  done
  case "$name" in small|agency|regulated) ;; *) die_usage "--profile is small, agency or regulated" ;; esac
  [ -f "$file" ] || die "No file $file (--file <deploy-center.json>)"
  . "$LIB_DIR/x-policy.sh"
  out="$(jq -c --arg name "$name" --argjson profiles "$COMPLIANCE_PROFILES" "$POLICY_FILE_JQ"'
    def within($v; $pt): ($v | type) == "number" and $v >= ($pt.atLeast // $v) and $v <= ($pt.atMost // $v);
    def filled: if type == "array" then length > 0 else . != null end;
    . as $c | (names | if . == [] then [""] else . end) as $all
    | {profile:$name, total:($profiles[$name] | length), projects:[$all[] as $n
      | ($c | rules($n)) as $r | select($r.ignored != true)
      | ($c.projects[$n] // {}) as $p
      | (if ($p | has("dismissStale")) then $p.dismissStale else $c.dismissStale end) as $stale
      | {project:(if $n == "" then "(defaults)" else $n end), missing:[$profiles[$name][] as $pt | select(($pt.id as $id
          | if $id == "approvals" then within($r.approvals; $pt)
            elif $id == "approvalsValidHours" then within($r.approvalsValidHours; $pt)
            elif $id == "blockOnChangesRequested" then $r.blockOnChangesRequested
            elif $id == "dismissStale" then $stale == true
            elif $id == "requireTicket" then $r.requireTicket
            elif $id == "window" then ($r.window | filled)
            elif $id == "freeze" then ($r.freeze | filled)
            elif $id == "iphoneHours" then ($r.iphone.allowDeploy == false) or ($r.iphone.hours | filled)
            elif $id == "bulkMax" then within($r.bulkPolicy.max; $pt)
            elif $id == "bulkApprovals" then within($r.bulkPolicy.approvals; $pt)
            elif $id == "rollbackAllowed" then $r.rollbackPolicy.allow != false and $r.iphone.allowRollback != false
            else false end) | not) | $pt]}]}' "$file")" || die "$file is not a JSON object"
  if [ "$js" = 1 ]; then printf '%s\n' "$out"; else
    jq -r '.total as $t | .projects[] | "\(.project): meets \($t - (.missing | length)) of \($t) points"
      + (if .missing == [] then "" else "; missing: " + ([.missing[] | .id + (if .atLeast then " at least \(.atLeast)" elif .atMost then " at most \(.atMost)" else "" end)] | join(", ")) end)' <<<"$out"
    echo "Profiles are recommendations, not a certification (docs/POLICY.md)."
  fi
  [ -n "$zero" ] || jq -e '[.projects[].missing[]] == []' <<<"$out" >/dev/null || return 1
}

x_compliance_main() {
  local sub="${1:-check}"
  [ "$sub" != check ] || [ "${2:-}" != --profile ] || { shift 2; compliance_profile "$@"; return; }
  case "$sub" in
    check) [ "$#" = 0 ] || shift; compliance_check "$@" ;;
    evidence) shift; compliance_evidence "$@" ;;
    --profile) shift; compliance_profile "$@" ;;
    -*) compliance_check "$@" ;;
    *) die_usage "Usage: deploys compliance [check] [--days 90] [--json] [--exit-zero] | check --profile small|agency|regulated [--file f] | evidence --dir <new folder> [--days 90] [--sample 10] [--seed <n>] [--tar]" ;;
  esac
}

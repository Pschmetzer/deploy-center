# shellcheck shell=bash
# lib/x-failing.sh — `deploys failing [--json]`: only the projects that fail right now, from the journal (only pull requests
# in it are checked on GitHub, and the answer is kept a few minutes): a project fails when its newest start or failure is a failure. With the time since and the reason.
#
# Exit 1 when one fails, so a cron job, a shell prompt or a CI step can ask it
# (milliseconds, unless GitHub has to be asked about a failing pull request). `deploys status` asks the
# platforms (slow, needs keys); `deploys handover` is a report. A failure acknowledged with `deploys ack` is marked;
# --unacked leaves it out (and out of the exit code). Each project names its owner (`deploys owners`) and the answer who
# is on call today (`deploys oncall`), where those are set (IDEEN-21-cli-b #2). Read-only. Sourced by deploys; uses journal_file,
# INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: failing | the projects that fail right now (newest start or failure is a failure), from the journal; exit 1 when one does | deploys failing [--unacked] [--all] [--json]

# failing_from <now> [unacked]: stdin is the journal.
# {failing, acknowledged, projects:[{project, platform, name, failedAt, sinceHours, detail, ack:{at, text}|null}]}
# An ack (`deploys ack`, result "ack") of the same name at or after the failure marks it; "unacked" leaves those out.
failing_from() {
  jq -cRs --argjson now "$1" --arg only "${2:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now) ] as $all
    | ($all | map(select(.result == "ack"))) as $acks
    | $all | map(select(started or .result == "failed" or (.platform == "github" and (.result | IN("merged", "resolved", "updated", "closed")))))
    | group_by(key)
    | map(sort_by(.t) | last | select(.result == "failed") | (.name // "" | clean) as $n | (.platform // "" | clean) as $pf | .t as $ft
        | {project: key, platform: (.platform // "" | clean), name: $n, failedAt: .at, t: .t,
           sinceHours: ((($now - .t) / 360 | floor) / 10), detail: ((.detail // "") | clean),
           ack: ([$acks[] | select((.name // "" | clean) == $n and .t >= $ft and ((.platform // "cli" | clean | ascii_downcase) as $ap | $ap == "cli" or $ap == ($pf | ascii_downcase)))] | sort_by(.t) | last
                 | if . == null then null else {at: .at, text: ((.detail // "") | clean)} end)})
    | map(select($only != "unacked" or .ack == null))
    | sort_by(-.t) | map(del(.t)) as $rows
    | {failing: ($rows | length), acknowledged: ($rows | map(select(.ack != null)) | length), projects: $rows}'
}

failing_print() {
  jq -r '
    def dur: if . < 48 then "\(.) h" else "\((. / 24 * 10 | floor) / 10) days" end;
    if .failing == 0 then "Nothing fails (the newest start or failure of every project in the journal worked)."
    else "\(.failing) project(s) fail now:", (.projects[] | "  \(.project)  for \(.sinceHours | dur)\(if .needsHuman == true then "  NEEDS YOU: \(.fix)" else "" end)\(if .detail != "" then "  (\(.detail))" else "" end)\(if .owner then "  owner: \(.owner)\(if .deputy then " (away: ask \(.deputy))" else "" end)" else "" end)\(if .claim then "  claimed: \(.claim.note) (until \(.claim.until | strflocaltime("%H:%M")))" else "" end)\(if .ack != null then "  acknowledged: \(.ack.text)" else "" end)"),
      (if .onCall then "On call today: \(.onCall)" else empty end) end,
    (if ((.gone // []) | length) > 0 then "Left out, no longer at their host: \(.gone | join(", ")) (--all shows them)" else empty end)'
}

# failing_people <failing JSON>: each project with its owner (owners.json) and an open claim (claims.json: {note, until},
# by name or platform:name; IDEEN-23-cli-b #10), and the whole with onCall (oncall.json), each null
# where not set or where lib/x-owners.sh or lib/x-oncall.sh is missing.
failing_people() {
  local o='{}' oc="" c='{}'
  if declare -F claim_live >/dev/null; then c="$(claim_live 2>/dev/null)" || c='{}'; [ -n "$c" ] || c='{}'; fi
  if declare -F owners_load >/dev/null && [ -n "${OWNERS_JQ:-}" ]; then o="$(owners_load)"; [ -n "$o" ] || o='{}'; fi
  ! declare -F oncall_now_name >/dev/null || oc="$(oncall_now_name 2>/dev/null)" || oc=""
  # The stand-in of an owner who is away today (deploys deputies): who to ask instead.
  local d='{}' t=""
  if declare -F deputies_load >/dev/null && [ -n "${DEPUTIES_JQ:-}" ]; then d="$(deputies_load)"; t="$(deputies_today)"; fi
  jq -c --argjson o "$o" --arg oc "$oc" --argjson c "$c" --argjson ids "$(claim_ids 2>/dev/null || echo '{}')" --argjson d "$d" --arg t "$t" "${OWNERS_JQ:-def owner(\$o): null;}${DEPUTIES_JQ:-def dstate(\$t): \"none\";}"'
    .projects |= map(. + {owner: ({platform, name} | owner($o)),
      claim: (((.platform // "") | ascii_downcase) as $l | ($c[.name] // $c["\($ids[$l] // $l):\(.name // "")"]) | if . then {note: (.note // ""), until} else null end)}
      | . + {deputy: (if .owner and ($d[.owner] | type) == "object" and ($d[.owner] | dstate($t)) == "now" then $d[.owner].deputy else null end)})
    | . + {onCall: (if $oc == "" then null else $oc end)}' <<<"$1" 2>/dev/null || printf '%s\n' "$1"
}

# failing_human <failing JSON>: each project gets needsHuman (and, when true, needsHumanKind, fix and reason) from autofix.json:
# its newest hand-over says a person is needed (a database step such as Prisma P3009, or the same kind of failure a third
# time) and the project has not turned green since. The app shows those as "needs you"; autofix and deploy-changed start
# nothing for that commit (lib/shafail.sh).
failing_human() {
  local st='{"fires":[]}' f="${AUTOFIX_STATE:-$CONFIG_DIR/autofix.json}" dbfix=""
  [ ! -s "$f" ] || st="$(jq -c 'if type == "object" then . else {fires:[]} end' "$f" 2>/dev/null)" || st='{"fires":[]}'
  ! declare -F error_kind_fix >/dev/null || dbfix="$(error_kind_fix database-state)"
  jq -c --argjson st "$st" --arg dbfix "$dbfix" '
    def pl: (. // "") | ascii_downcase | gsub("[^a-z0-9]"; "");
    .projects |= map(. as $r
      | ([$st.fires[]? | select(.project == $r.name and (((.platform // "") | pl) as $fp | ($r.platform | pl) as $rp
            | $fp == $rp or ($fp != "" and ($rp | startswith($fp)))))] | sort_by(.at // 0) | last) as $f
      | if $f != null and $f.green != true and ($f.needsHuman == true or ((($f.reason // "") | startswith("needs a person"))))
        then . + {needsHuman: true, needsHumanKind: ($f.errorKind // "database-state"),
                  fix: ($f.fix // (if ($f.errorKind // "database-state") == "database-state" and $dbfix != "" then $dbfix else "Look at it yourself: deploys error-kind \($r.name)" end)),
                  needsHumanReason: ($f.reason // null), needsHumanSha: ($f.sha // null)}
        else . + {needsHuman: false} end)' <<<"$1" 2>/dev/null || printf '%s\n' "$1"
}

# A pull request merged or closed elsewhere leaves nothing in the journal: GitHub is asked, only for the pull requests
# listed (at most 20); no answer keeps the row. Everything else stays offline.
# The answers are kept in failing-prs.json, so a shell prompt or cron job does not wait for gh every time: "merged" for
# good, everything else (no answer too) for DEPLOYS_FAILING_PR_TTL seconds (300).
failing_open_prs() {  # failing_open_prs <failing JSON>
  local out="$1" n st f="$CONFIG_DIR/failing-prs.json" c='{}' new="" now ttl="${DEPLOYS_FAILING_PR_TTL:-300}"
  command -v gh >/dev/null 2>&1 || { printf '%s\n' "$out"; return 0; }
  case "$ttl" in ''|*[!0-9]*) ttl=300 ;; esac
  now="$(date +%s)"
  [ ! -s "$f" ] || c="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || c='{}'
  [ -n "$c" ] || c='{}'
  while IFS= read -r n; do
    [[ "$n" =~ ^([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)#([0-9]+)$ ]] || continue
    st="$(jq -r --arg n "$n" --argjson now "$now" --argjson ttl "$ttl" '.[$n] | objects | select(.state == "MERGED" or ((.at // 0) > $now - $ttl and (.at // 0) <= $now)) | .state // empty' <<<"$c" 2>/dev/null)" || st=""
    if [ -z "$st" ]; then
      st="$(perl -e 'alarm 10; exec @ARGV' gh pr view "${BASH_REMATCH[2]}" --repo "${BASH_REMATCH[1]}" --json state -q .state </dev/null 2>/dev/null)" || st=""
      case "$st" in MERGED|CLOSED|OPEN) ;; *) st="UNKNOWN" ;; esac
      new="$new$n $st"$'\n'
    fi
    case "$st" in MERGED|CLOSED) out="$(jq -c --arg n "$n" '.projects |= map(select(.name != $n or .platform != "github"))
      | .failing = (.projects | length) | .acknowledged = (.projects | map(select(.ack != null)) | length)' <<<"$out")" ;; esac
  done < <(jq -r '[.projects[] | select(.platform == "github") | .name][0:20][]' <<<"$out")
  if [ -n "$new" ]; then
    mkdir -p "$CONFIG_DIR" 2>/dev/null
    # Entries older than a month go: their pull requests left the list long ago.
    c="$(printf '%s' "$new" | jq -cRs --argjson c "$c" --argjson now "$now" 'reduce (split("\n")[] | select(length > 0) | split(" ")) as $l
      ($c | with_entries(select((.value.at? // 0) > $now - 2592000)); .[$l[0]] = {state: $l[1], at: $now})' 2>/dev/null)" && printf '%s\n' "$c" | atomic_write "$f" 2>/dev/null
  fi
  printf '%s\n' "$out"
}

# failing_unignored <failing JSON>: without the projects left out on purpose (deploys ignore).
failing_unignored() {
  declare -F ignored_list >/dev/null || { printf '%s\n' "$1"; return 0; }
  jq -c --argjson i "$(ignored_list)" '.projects |= map(select(((.name as $n | $i | index($n)) or ((((.platform // "") | ascii_downcase) + ":" + (.name // "")) as $q | $i | index($q))) | not))
    | .failing = (.projects | length) | .acknowledged = (.projects | map(select(.ack != null)) | length)' <<<"$1"
}

# failing_gone <failing JSON>: without the projects their host no longer has. names.json holds the newest list read of each
# platform (lib/names.sh); one that was never read says nothing. They are counted in .gone and named in the text.
failing_gone() {
  local n="$CONFIG_DIR/names.json"
  [ -s "$n" ] || { printf '%s\n' "$1"; return 0; }
  jq -c --rawfile n "$n" '($n | try fromjson catch [] | if type == "array" then map(objects) else [] end) as $n
    | def isgone: ((.platform // "") | ascii_downcase) as $p | .name as $x | ($n | map(select((.platform // "" | ascii_downcase) == $p)))
        | length > 0 and all(.[]; .name != $x and .id != $x);
      (.projects | map(select(isgone) | .project)) as $g
    | if ($g | length) == 0 then . else .projects |= map(select(isgone | not)) | .gone = $g
        | .failing = (.projects | length) | .acknowledged = (.projects | map(select(.ack != null)) | length) end' <<<"$1" 2>/dev/null || printf '%s\n' "$1"
}

x_failing_main() {
  local jf now out only="" all=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --unacked) only=unacked ;;
      --all) all=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys failing [--unacked] [--all] [--json]" ;;
    esac
    shift
  done
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(failing_from "$now" "$only" < "$jf")" || die "Could not read the journal"
  # Left out on purpose (deploys ignore): not shown and no exit 1, unless --all asks.
  [ "$all" = 1 ] || out="$(failing_unignored "$out")" || die "Could not read the journal"
  [ "$all" = 1 ] || out="$(failing_gone "$out")"
  out="$(failing_open_prs "$out")"
  out="$(failing_people "$out")"
  out="$(failing_human "$out")"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else failing_print <<<"$out"; fi
  [ "$(jq -r .failing <<<"$out")" = 0 ]
}

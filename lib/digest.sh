# shellcheck shell=bash
# lib/digest.sh — `deploys digest`: the last days (a week by default) from the journal, as a few lines or JSON.
#
#   deploys digest [--days 7] [--json | --format markdown | --format sentences] [--no-savings]
#                  sentences: the week in three plain sentences (deploys and failures with their days, busiest day, cost)
#   deploys digest --by-owner [--days 7] [--json]     the same journal per owner of owners.json (lib/x-owners.sh)
#                  [--min-group 5]                    fewer owners than that: only the totals (no view per person;
#                                                     DEPLOYS_MIN_GROUP sets it for every run)
#
# Counts: "deploys" are the lines with the result live, and the starts the terminal journaled as "other"
# ("Started from the terminal ...", "Started by deploy-changed ..."); failures are "failed"; rollbacks,
# forced starts, skipped and cancelled are counted as they are. The savings are the estimate of
# `deploys ledger` (builds that did not run since auto-deploy went off, not only this week): they need
# the network, so --no-savings leaves them out. "By" counts who started them (the journal's "by"); "Team" counts the
# team journal: deploys approved (and by whom), forced past their approvals, and asks (deploys team ask). Reads only; starts nothing. Sourced by deploys; uses
# journal_file, SELF, die and json from there.

# digest_from <now epoch> <days>: stdin is the journal (JSON lines); prints the digest as one JSON object.
digest_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def prmerge: .platform == "github" and ((.name // "") | tostring | contains("#"));
    def started: .followUp != true and ((.result == "live" and (.platform | IN("cli", "claude", "disk") | not)) or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
    ($now - $days * 86400) as $since
    | [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t >= $since and .t <= $now and ((.result == "failed" and prmerge) | not)) ] as $l
    | ($l | map(select(started))) as $d
    | ($l | map(select(.result == "failed"))) as $f
    | def n($r): $l | map(select(.result == $r)) | length;
      {days:$days, since:($since | round | todate), until:($now | round | todate), entries:($l | length),
       deploys:($d | length), failures:($f | length), rollbacks:n("rollback"), forced:n("forced"),
       previews:n("preview"), skipped:n("skipped"), cancelled:n("cancelled"),
       failureRate:(if ($d | length) + ($f | length) == 0 then null else (($f | length) * 1000 / (($d | length) + ($f | length)) | round / 10) end),
       projects:($l | map(select(started or .result == "failed")) | group_by(.name // "")
         | map({name:(.[0].name // "" | clean), platform:(.[0].platform // "" | clean), deploys:(map(select(started)) | length),
                failures:(map(select(.result == "failed")) | length)})
         | sort_by(-.deploys, -.failures, .name) | .[0:10]),
       lastFailures:($f | sort_by(-.t) | .[0:5] | map({at:.at, t:.t, name:(.name // "" | clean), detail:((.detail // "") | clean)})),
       busiestDay:($d | map(.t | strflocaltime("%Y-%m-%d")) | group_by(.) | map({day:.[0], deploys:length}) | sort_by(-.deploys, .day) | .[0] // null),
       # Who started them (the journal says "by" since who-deployed-what); lines without it are left out.
       people:($l | map(select((started or .result == "failed") and ((.by // "") | tostring | length) > 0)) | group_by(.by | tostring)
         | map({by:(.[0].by | clean | .[0:64]), deploys:(map(select(started)) | length), failures:(map(select(.result == "failed")) | length)})
         | sort_by(-.deploys, -.failures, .by) | .[0:5]),
       # The branches deploys were built from (the journal has "ref" since IDEEN-44-5-12 #7); lines without it are left out.
       branches:($l | map(select((started or .result == "failed") and ((.ref // "") | tostring | length) > 0)) | group_by(.ref | tostring)
         | map({ref:(.[0].ref | clean | .[0:80]), deploys:(map(select(started)) | length), failures:(map(select(.result == "failed")) | length)})
         | sort_by(-.deploys, -.failures, .ref) | .[0:5])}'
}

# digest_team <now epoch> <days>: stdin is the team journal (lib/team.sh); the approvals of those days as
# {approved, forced, asked, approvers:[{user, count}]}, or null when it has no line for them.
digest_team() {
  jq -cRs --argjson now "$1" --argjson days "$2" '
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:64];
    ($now - $days * 86400) as $since
    | [split("\n")[] | fromjson? | select(type == "object" and (.at | type) == "number" and .at >= $since and .at <= $now)] as $l
    | if ($l | length) == 0 then null else
        def n($k): $l | map(select(.kind == $k)) | length;
        {approved:n("approved"), forced:n("forced"), asked:n("asked"),
         approvers:([$l[] | select(.kind == "approved") | .approvals[]? | .user // empty | clean] | group_by(.)
           | map({user:.[0], count:length}) | sort_by(-.count, .user) | .[0:5])} end'
}

# digest_savings <ledger json>: {usd, skipped, estimate} from `deploys ledger --json`, or null.
digest_savings() {
  jq -c 'if .kind == "ledger" and (.total | type) == "object"
         then {estimate:true, since:.since, skippedBuilds:.total.skipped, usd:(if .total.usdComplete then .total.usd else null end), usdComplete:.total.usdComplete}
         else null end' 2>/dev/null <<<"${1:-null}" || echo null
}

# digest_print: stdin is digest JSON (with "savings" when asked for); a few lines for a person.
digest_print() {
  jq -r '
    def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    "Digest of the last \(plural(.days; "day")) (\(.since | fromdateiso8601 | strflocaltime("%Y-%m-%d")) to \(.until | fromdateiso8601 | strflocaltime("%Y-%m-%d")))",
    (if .onCall then "  On call: \(.onCall)" else empty end),
    (if .agentBuildsToday then "  Agent branches today: \(.agentBuildsToday) build(s) (pre-push count)" else empty end),
    (if .entries == 0 then "  Nothing in the journal for this time."
     else
       "  \(plural(.deploys; "deploy")), \(.failures) failed\(if .failureRate != null then " (\(.failureRate)%)" else "" end), \(.rollbacks) rolled back, \(.forced) forced",
       (if .busiestDay then "  Busiest day: \(.busiestDay.day) (\(.busiestDay.deploys))" else empty end),
       (if ((.people // []) | length) > 0 then "  By: " + ([.people[] | "\(.by) (\(.deploys)\(if .failures > 0 then ", \(.failures) failed" else "" end))"] | join(", ")) else empty end),
       (if ((.branches // []) | length) > 1 then "  Branches: " + ([.branches[] | "\(.ref) (\(.deploys)\(if .failures > 0 then ", \(.failures) failed" else "" end))"] | join(", ")) else empty end),
       (if .team then "  Team: \(.team.approved) approved\(if (.team.approvers | length) > 0 then " (by " + ([.team.approvers[] | "\(.user) \(.count)"] | join(", ")) + ")" else "" end), \(.team.forced) forced past their approvals, \(plural(.team.asked; "ask"))" else empty end),
       (if (.projects | length) > 0 then "  Projects:", (.projects[] | "    \(.name) (\(.platform)): \(plural(.deploys; "deploy")), \(.failures) failed") else empty end),
       (if (.lastFailures | length) > 0 then "  Latest failures:", (.lastFailures[] | "    \(if (.t | type) == "number" then (.t | strflocaltime("%Y-%m-%d %H:%M")) else (.at[0:16] | sub("T"; " ")) end) \(.name): \(.detail)") else empty end)
     end),
    (if .claude then "  Claude Code: \(.claude.tokens | if . >= 1000000 then "\((. / 100000 | floor) / 10)M" elif . >= 1000 then "\(. / 1000 | floor)k" else tostring end) tokens\(if .claude.usd != null then ", about $\(.claude.usd) (estimate)" else "" end)  ->  deploys claude-usage --days \(.days)" else empty end),
    (if .savings == null then (if .savingsAsked then "  Savings: not available (no ledger yet: deploys ledger)" else empty end)
     else "  Savings (estimate, since auto-deploy went off\(if .savings.since then " on " + .savings.since else "" end)): \(.savings.skippedBuilds) builds skipped\(if .savings.usd != null then ", about $\(.savings.usd)" else ", price unknown (deploys price set)" end)" end)'
}

# digest_sentences: stdin is digest JSON; the week in three plain sentences for a customer or the team (no tables, no
# names of people). Figures only from the journal; the cost is the estimate of Claude Code and the savings estimate.
digest_sentences() {
  jq -r '
    def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    def per: if .days == 7 then "This week" elif .days == 1 then "Today" else "In the last \(.days) days" end;
    if .entries == 0 then "\(per): nothing was deployed.", "Nothing in the journal for this time.", "No costs to report."
    else
      ([.lastFailures[]? | select((.t | type) == "number") | .t | strflocaltime("%A")] | unique) as $fd
      | "\(per) there were \(plural(.deploys; "deploy")) and \(if .failures == 0 then "no failures" else plural(.failures; "failure") + (if (.lastFailures | length) == .failures and ($fd | length) > 0 then (if ($fd | length) == 1 then ", on " + $fd[0] else ", on " + ($fd[0:-1] | join(", ")) + " and " + $fd[-1] end) else "" end) end)\(if .rollbacks > 0 then ", \(.rollbacks) rolled back" else "" end).",
      (if .busiestDay then "The busiest day was \(.busiestDay.day | strptime("%Y-%m-%d") | mktime | strftime("%A")) with \(plural(.busiestDay.deploys; "deploy"))\(if ((.projects // []) | length) > 0 then "; the busiest project was \(.projects[0].name)" else "" end)." else "No single day stood out." end),
      ([ (if .claude and .claude.usd != null then "Claude Code cost about $\(.claude.usd) (estimate)" else empty end),
         (if .savings and .savings.usd != null then "skipped builds saved about $\(.savings.usd) (estimate)" else empty end) ]
       | if length == 0 then "No costs are recorded for this time." else "\(join(" and ") | .[0:1] | ascii_upcase)\(join(" and ") | .[1:])." end)
    end'
}

# digest_markdown: stdin is digest JSON; the same facts as Markdown (a heading, a list, tables) for a wiki or a chat.
# Texts from the journal are written into table cells with | and line breaks made harmless.
digest_markdown() {
  jq -r '
    def cell: tostring | gsub("[|]"; "\\|") | gsub("[\r\n]"; " ");
    "## Deploys of the last \(.days) day\(if .days == 1 then "" else "s" end) (\(.since | fromdateiso8601 | strflocaltime("%Y-%m-%d")) to \(.until | fromdateiso8601 | strflocaltime("%Y-%m-%d")))",
    "",
    (if .onCall then "On call: **\(.onCall | cell)**", "" else empty end),
    (if .agentBuildsToday then "Agent branches today: **\(.agentBuildsToday)** build(s) (pre-push count)", "" else empty end),
    (if .entries == 0 then "Nothing in the journal for this time."
     else
       "- Deploys: **\(.deploys)**, failed: **\(.failures)**\(if .failureRate != null then " (\(.failureRate)%)" else "" end)",
       "- Rolled back: \(.rollbacks), forced: \(.forced)",
       (if .busiestDay then "- Busiest day: \(.busiestDay.day) (\(.busiestDay.deploys))" else empty end),
       (if ((.people // []) | length) > 0 then "- By: " + ([.people[] | "\(.by | cell) (\(.deploys))"] | join(", ")) else empty end),
       (if ((.branches // []) | length) > 1 then "- Branches: " + ([.branches[] | "`\(.ref | cell | gsub("`"; ""))` (\(.deploys))"] | join(", ")) else empty end),
       (if .team then "- Approved: \(.team.approved)\(if (.team.approvers | length) > 0 then " (by " + ([.team.approvers[] | "\(.user | cell) \(.count)"] | join(", ")) + ")" else "" end), forced past their approvals: \(.team.forced), asks: \(.team.asked)" else empty end),
       (if (.projects | length) > 0 then "", "| Project | Platform | Deploys | Failed |", "|---|---|---:|---:|",
          (.projects[] | "| \(.name | cell) | \(.platform | cell) | \(.deploys) | \(.failures) |") else empty end),
       (if (.lastFailures | length) > 0 then "", "Latest failures:", "", (.lastFailures[] | "- \(if (.t | type) == "number" then (.t | strflocaltime("%Y-%m-%d %H:%M")) else (.at[0:16] | sub("T"; " ")) end) \(.name | cell): \(.detail | cell)") else empty end)
     end),
    (if .savings != null then "", "Savings (estimate): \(.savings.skippedBuilds) builds skipped\(if .savings.usd != null then ", about $\(.savings.usd)" else "" end)." else empty end)'
}

# digest_highlights <now> <days>: stdin is the journal; per project the first three pull request titles that went
# live in that time (the projects with the most first, five at most).
digest_highlights() {
  jq -cRs --argjson now "$1" --argjson days "$2" '
    [ split("\n")[] | fromjson? | objects | select((.prs | type) == "array" and .result != "failed" and .result != "cancelled" and .result != "skipped")
      | select((.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0) | . >= $now - $days * 86400 and . <= $now) ]
    | group_by(.name) | map({name: (.[0].name // "" | tostring), t: ([.[].prs[] | {n, title: ((.title // "") | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80])}] | unique_by(.n))})
    | map(select(.t | length > 0)) | sort_by(-(.t | length)) | .[0:5]
    | map({name, titles: [.t | sort_by(-.n) | .[0:3][].title], more: ((.t | length) - 3 | if . < 0 then 0 else . end)})'
}

digest_main() {
  local since="" until="" days=7 savings=1 jf now out sv="null" fmt="" byowner=0 kmin="${DEPLOYS_MIN_GROUP:-}"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --since|--until) [ -n "${2:-}" ] || die_usage "$1 takes a date like 2026-12-01"; if [ "$1" = --since ]; then since="$2"; else until="$2"; fi; shift ;;
      --no-savings) savings=0 ;;
      --by-owner) byowner=1 ;;
      --min-group) case "${2:-}" in ''|*[!0-9]*) die_usage "--min-group takes a number of owners, like 5" ;; esac; kmin="$2"; shift ;;
      --format) fmt="${2:-}"; shift; case "$fmt" in markdown|text|json|sentences) ;; *) die_usage "--format is markdown, text, sentences or json" ;; esac ;;
      *) die "Unknown option $1. Usage: deploys digest [--days 7 | --since <date|30d> [--until <date>]] [--json | --format markdown|sentences] [--no-savings] [--by-owner [--min-group 5]]" ;;
    esac
    shift
  done
  now="$(date +%s)"; [ -z "$since$until" ] || day_range_v "$since" "$until"
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  if [ "$byowner" = 1 ]; then
    [ -z "$since$until" ] || die_usage "--by-owner counts the last --days; it does not take --since or --until"
    declare -F owners_digest >/dev/null || die "--by-owner needs lib/x-owners.sh next to deploys."
    [ -z "$fmt" ] || [ "$fmt" = json ] || die_usage "--by-owner is text or --json"
    [ "$fmt" != json ] || json=1
    OWNERS_MIN_GROUP="$kmin" owners_digest "$days"; return $?
  fi
  jf="$(journal_all_file)"
  if [ -s "$jf" ]; then out="$(digest_from "$now" "$days" < "$jf")"; else out="$(digest_from "$now" "$days" < /dev/null)"; fi
  # The approvals of the team (lib/team.sh writes team-journal.jsonl): approved, forced, asked, and by whom.
  if [ -n "${TEAM_JOURNAL:-}" ] && [ -s "$TEAM_JOURNAL" ]; then
    out="$(jq -c --argjson t "$(digest_team "$now" "$days" < "$TEAM_JOURNAL" 2>/dev/null || echo null)" '. + {team:$t}' <<<"$out")"
  fi
  # Savings, today's agent builds and the tokens are about now, not about days in the past.
  [ -z "$until" ] || savings=0
  if [ "$savings" = 1 ]; then
    # The ledger asks GitHub and the platforms; when it cannot, the digest still comes, without it.
    sv="$(digest_savings "$("$SELF" ledger --json 2>/dev/null || echo null)")"
  fi
  out="$(jq -c --argjson s "${sv:-null}" --argjson a "$([ "$savings" = 1 ] && echo true || echo false)" '. + {savings:$s, savingsAsked:$a}' <<<"$out")"
  # Who is on call now (lib/x-oncall.sh), when someone is.
  if declare -F oncall_now_name >/dev/null; then [ -n "$until" ] || out="$(jq -c --arg o "$(oncall_now_name 2>/dev/null)" '. + {onCall:(if $o == "" then null else $o end)}' <<<"$out")"; fi
  # The builds that pushes of agent branches started today (the pre-push hook's budget, agent-builds.json): only when counted today.
  if [ -z "$until" ] && [ -s "$CONFIG_DIR/agent-builds.json" ]; then
    out="$(jq -c --slurpfile a "$CONFIG_DIR/agent-builds.json" --arg t "$(date +%Y-%m-%d)" \
      '. + (($a[0] // {}) | if type == "object" and .day == $t and (.builds | type) == "number" then {agentBuildsToday:.builds} else {} end)' <<<"$out" 2>/dev/null || printf '%s' "$out")"
  fi
  # The Claude Code tokens of those days (lib/x-claude-usage.sh), when there are transcripts.
  if [ -z "$until" ] && declare -F cu_records >/dev/null && [ -d "$(cu_projects)" ]; then
    local cl; cl="$(cu_records "$days" | cu_report "$days" 0 "" "" 2>/dev/null | jq -c 'if .answers > 0 then {days, tokens: .total.tokens, usd: .total.usd} else null end' 2>/dev/null)" || cl=null
    out="$(jq -c --argjson c "${cl:-null}" '. + {claude: $c}' <<<"$out")"
  fi
  local hl='[]'
  [ ! -s "$jf" ] || hl="$(digest_highlights "$now" "$days" < "$jf" 2>/dev/null)" || hl='[]'
  [ -n "$hl" ] || hl='[]'
  out="$(jq -c --argjson h "$hl" '. + {highlights:$h}' <<<"$out")"
  [ "$fmt" != json ] || json=1
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  elif [ "$fmt" = sentences ]; then
    digest_sentences <<<"$out"
  elif [ "$fmt" = markdown ]; then
    digest_markdown <<<"$out"
    jq -r 'if (.highlights | length) > 0 then "", "What changed:", "", (.highlights[] | "- \(.name): \(.titles | join("; "))\(if .more > 0 then " (+\(.more))" else "" end)") else empty end' <<<"$out"
  else
    digest_print <<<"$out"
    jq -r 'if (.highlights | length) > 0 then "  What changed:", (.highlights[] | "    \(.name): \(.titles | join("; "))\(if .more > 0 then " (+\(.more))" else "" end)") else empty end' <<<"$out"
  fi
}

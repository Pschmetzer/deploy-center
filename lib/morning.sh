# shellcheck shell=bash
# lib/morning.sh — `deploys morning`: what happened overnight, as a few lines, a text file and one notification.
#
#   deploys morning [--hours 24] [--json] [--no-notify] [--no-file] [--offline] [--speak]
#   deploys morning schedule on [HH:MM] | off | status [--json]     (launchd, 08:00 by default; off until turned on)
#
# From what this Mac already has: the journal (deployed, failed), prs-state.json of `deploys prs` (merged),
# autofix.json (handed to the routine), the newest bug scan of `deploys codex` (codex/<date>.json, lib/x-codex.sh) and
# `deploys changed` (still waiting; --offline leaves it out), `deploys costs` (far above usual; also left out offline) and
# yesterday's `deploys claude-report` (lib/x-claude-report.sh). Reads
# only; starts nothing. The text goes to $CONFIG_DIR/morning/<date>.txt (the newest 30 are kept) and one line to
# af_notify (the Mac notification, and DEPLOYS_NOTIFY_CMD when you set one). Sourced by deploys; uses
# journal_file, af_notify, af_state, job_on, job_off, job_plist, atomic_write, SELF, die and json from there.
MORNING_LABEL="app.deploycenter.morning"
MORNING_KEEP=30

# morning_from <now> <hours> <prs state JSON> <autofix state JSON> <waiting JSON or null>; stdin: the journal.
morning_from() {
  jq -cRs --argjson now "$1" --argjson h "$2" --slurpfile prs <(printf '%s' "$3") --argjson af "$4" --argjson w "$5" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def prmerge: .platform == "github" and ((.name // "") | tostring | contains("#"));
    def started: .followUp != true and ((.result == "live" and (.platform | IN("cli", "claude", "disk") | not)) or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
    ($now - $h * 3600) as $since
    | [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t >= $since and .t <= $now) ] as $l
    | {hours:$h, since:($since | todate), until:($now | todate),
       deployed:($l | map(select(started)) | map({name:(.name // "" | clean), platform:(.platform // "" | clean)}) | unique),
       # Open failures only: a later start or live of the same project has repaired it.
       failed:($l | map(select(started or (.result == "failed" and (prmerge | not)))) | group_by([.platform, .name]) | map(sort_by(.t) | last | select(.result == "failed"))
         | map({name:(.name // "" | clean), platform:(.platform // "" | clean), detail:((.detail // "") | clean)}) | unique_by(.name + .platform)),
       merged:([($prs[0].events // [])[] | select(.kind == "merge" and .result == "merged" and (.at // 0) >= $since)
         | {repo:(.repo // "" | clean), pr:(.pr // null), title:((.title // "") | clean)}] | unique_by(.repo + "#" + (.pr | tostring))),
       autofix:([($af.fires // [])[] | select((.at // 0) >= $since and (.status // "") == "fired") | (.project // "" | clean)] as $f
         | {handedOver:($f | length), projects:($f | unique)}),
       waiting:(if $w == null then null
         else [$w[] | {name:(.name // "" | clean), platform:(.platform // "" | clean), commits:(.pendingCommits // null)}] end)}'
}

# morning_people: stdin is morning JSON; adds who is on call today (`deploys oncall`, a swap counted) as onCall and the
# open claims (`deploys claim`) as claims [{name, note, until}] (IDEEN-23-cli-b #1). Without those extras: null and [].
morning_people() {
  local o="" c="{}"
  if declare -F oncall_now_name >/dev/null; then o="$(oncall_now_name 2>/dev/null)" || o=""; fi
  if declare -F claim_live >/dev/null; then c="$(claim_live 2>/dev/null)" || c=""; fi
  [ -n "$c" ] || c='{}'
  jq -c --arg o "$o" --argjson c "$c" '. + {onCall:(if $o == "" then null else $o end),
    claims:($c | to_entries | map({name:.key, note:(.value.note // "" | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160]), until:.value.until}) | sort_by(.until))}'
}

# morning_sessions: stdin is morning JSON; adds the Claude Code sessions that need someone (`deploys control`, IDEEN-22
# #10) as sessions {stuck: [folders], waiting, asking}; null when session control never reported or nothing needs you.
morning_sessions() {
  local r="" c="null"
  if declare -F control_rows >/dev/null && [ -d "${CONTROL_DIR:-/nonexistent}/sessions" ]; then r="$(control_rows 2>/dev/null)" || r=""; fi
  if [ -n "$r" ] && declare -F control_counts >/dev/null; then
    c="$(jq -c --argjson n "$(control_counts "$r")" '{stuck: [.[] | select(.stuck and .state == "working") | .cwd | split("/") | map(select(. != "")) | last // "?"],
      waiting: $n.waiting, asking: $n.asking} | if (.stuck | length) + .waiting + .asking > 0 then . else null end' <<<"$r" 2>/dev/null)" || c="null"
  fi
  jq -c --argjson c "${c:-null}" '. + {sessions: $c}'
}

# morning_autofix_stale <offline>: stdin is morning JSON; adds autofixStale {count, prs}: open autofix pull requests
# whose project is green again (lib/x-autofix-stale.sh, IDEEN-44-big #8); null offline, without gh or when none.
morning_autofix_stale() {
  local a="null"
  if [ "${1:-0}" = 0 ] && declare -F x_autofix_stale_main >/dev/null && command -v gh >/dev/null 2>&1; then
    a="$("$SELF" autofix-stale --json 2>/dev/null </dev/null)" || a="null"
    jq -e 'type == "object"' <<<"${a:-x}" >/dev/null 2>&1 || a="null"
  fi
  jq -c --argjson a "$a" '. + {autofixStale: (if $a != null and ($a.count // 0) > 0
    then {count:$a.count, prs:[$a.stale[0:5][] | {name, repo, number, url}]} else null end)}'
}

# morning_cloudfit: stdin is morning JSON; adds cloudFit {count, fit, mb, titles}: the local Claude Code sessions that
# need nothing of this Mac and could run in the cloud (lib/x-cloud-fit.sh); null when none fits or it is not there.
morning_cloudfit() {
  local c="null"
  if declare -F cloudfit_summary >/dev/null; then c="$(cloudfit_summary 2>/dev/null)" || c="null"; fi
  jq -c --argjson c "${c:-null}" '. + {cloudFit: (if $c != null and ($c.fit // 0) > 0 then $c else null end)}'
}

# morning_codex: stdin is morning JSON; adds codex: what `deploys codex` found and nobody fixed yet, over all scans
# (codex_open_summary in lib/x-codexfixall.sh), as {at, findings, high, medium, low, repos: [{repo, findings}], errors};
# null when there is no scan or the library is not there. Not the newest scan alone: that may have read one repo.
morning_codex() {
  local c="null"
  if declare -F codex_open_summary >/dev/null; then
    c="$(codex_open_summary 2>/dev/null | jq -c 'def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
      if . == null then null else {at, findings, high, medium, low, errors,
        repos: [.repos[] | select((.findings | length) > 0) | {repo: (.repo // "" | clean), findings: (.findings | length)}]} end')" || c="null"
  fi
  jq -c --argjson c "${c:-null}" '. + {codex: $c}'
}

# morning_claude <offline>: stdin is morning JSON; adds claude: yesterday's `deploys claude-report` (lib/x-claude-report.sh)
# as {which, day, sessions, tokens, usd, prs, builds, waitedMin, wasters, line}; null when there was no session.
morning_claude() {
  local c="null"
  if declare -F cr_build >/dev/null && [ -d "$(cu_projects)" ]; then
    c="$(cr_build yesterday "${1:-0}" 2>/dev/null)" || c="null"
    if jq -e 'type == "object" and .sessions > 0' <<<"${c:-x}" >/dev/null 2>&1; then
      c="$(jq -c --arg l "$(cr_line <<<"$c")" '{which, day, sessions, tokens, usd, prs: {linked: .prs.linked, merged: .prs.merged},
        builds: .builds.failed, waitedMin, wasters: [.wasters[] | {session, project, usd, flags}], line: $l}' <<<"$c")" || c="null"
    else c="null"; fi
  fi
  jq -c --argjson c "${c:-null}" '. + {claude: $c}'
}

# morning_costs <offline>: stdin is morning JSON; adds costSpikes: what Vercel billed on the last day far above usual, per
# service and project (the spikes of `deploys costs`); [] offline, without Vercel or when the charges cannot be read.
morning_costs() {
  local c="[]"
  if [ "${1:-0}" = 0 ] && declare -F is_enabled >/dev/null && is_enabled vercel; then
    c="$("$SELF" costs 15 --json 2>/dev/null </dev/null | jq -c '(.days[-1].day) as $d | [.spikes[]? | select(.day == $d)]' 2>/dev/null)" || c="[]"
  fi
  jq -c --argjson c "${c:-[]}" '. + {costSpikes: $c}'
}

# morning_render <offline>: stdin is morning JSON; adds render [lines]: free Postgres databases that expire within 7 days
# and maintenance Render has planned (lib/x-render-*.sh); [] offline or without Render. Two lists a call, none per
# service. A list that cannot be read is a line of its own, never silence.
morning_render() {
  local l='[]' db m r=0
  if [ "${1:-0}" = 0 ] && declare -F provider_on >/dev/null && provider_on render; then
    db="$("$SELF" render-expiry --json 2>/dev/null </dev/null)" || r=$?
    [ "$r" -le 1 ] || db=""
    r=0; m="$("$SELF" render-maintenance --json 2>/dev/null </dev/null)" || r=$?
    [ "$r" -le 1 ] || m=""
    l="$(jq -nc --arg db "$db" --arg m "$m" '
      def list: try (fromjson | if type == "array" then . else null end) catch null;
      ($db | list) as $d | ($m | list) as $m
      | (if $d == null then ["Render databases: could not be read"]
         else [$d[] | select(.state != "expires" or .hoursLeft < 168) | "Render database \(.name): " +
           if .state == "unknown" then "free, expiry unknown" elif .state == "expired" then "EXPIRED \(.expiresAt[0:10])"
           else "free, expires \(.expiresAt[0:10])" end + "  ->  deploys render-expiry"] end)
        + (if $m == null then ["Render maintenance: could not be read"]
           elif ($m | length) > 0 then ["Render maintenance: \($m | length) planned or running  ->  deploys render-maintenance"] else [] end)')" || l='["Render warnings: could not be read"]'
  fi
  jq -c --argjson l "$l" '. + {render: $l}'
}

# morning_todo: stdin is morning JSON; adds todo (at most 3): what no automatic part settles by itself, each with the
# command that does it. Also onlyHere: checkouts with commits or changes on no remote, idle for 3 days or more
# (the last `deploys repos stranded`; nothing is scanned here).
morning_todo() {
  local st='{}' auto=false fix=logs
  # With autofix able to run (this Mac, or a cloud routine), a failed build is one command from its fix.
  if declare -F af_engine >/dev/null && [ "$(af_engine)" = local ]; then fix=autofix
  elif declare -F af_routine >/dev/null && [ -n "$(af_routine 2>/dev/null)" ]; then fix=autofix; fi
  [ ! -s "$CONFIG_DIR/stranded-last.json" ] || st="$(jq -c 'objects' "$CONFIG_DIR/stranded-last.json" 2>/dev/null)" || st='{}'
  [ -n "$st" ] || st='{}'
  ! declare -F speed_conf >/dev/null || ! speed_conf 2>/dev/null | jq -e '.on == true and .deploy == true' >/dev/null 2>&1 || auto=true
  jq -c --argjson st "$st" --argjson auto "$auto" --arg fix "$fix" '
    ([($st.items // [])[] | select(((.hasRemote == false) or ((.unpushed // 0) > 0)) and ((.idleHours // 0) >= 72)) | .name]) as $here
    | (.autofix.projects) as $fixing
    | . + {onlyHere: $here, todo: ([
        (.failed[] | select(.name as $n | $fixing | index($n) | not) | {text: "\(.name) failed to build", command: ((.platform // "" | ascii_downcase) as $pl
          | if $fix == "autofix" and ($pl == "vercel" or $pl == "render") then "deploys autofix --only \($pl) \(.name)" else "deploys logs \(.name)" end)}),
        (if .codex and .codex.high > 0 then {text: "Codex found \(.codex.high) high-severity bug\(if .codex.high > 1 then "s" else "" end)", command: "deploys codex open"} else empty end),
        (if .sessions and .sessions.asking > 0 then {text: "\(.sessions.asking) Claude session(s) wait for a permission answer", command: "deploys control list"} else empty end),
        (if ($here | length) > 0 then {text: "work only on this Mac for 3 days or more: \($here[0:3] | join(", "))", command: "deploys repos stranded"} else empty end),
        (if ($auto | not) and ((.waiting // []) | length) > 0 then {text: "\(.waiting | length) project(s) wait to go live", command: "deploys deploy-changed"} else empty end)
      ] | .[0:3])}'
}

# morning_text: stdin is morning JSON; the lines of the report.
morning_text() {
  jq -r "${CLAIM_UNTIL_JQ:-def claim_until: strflocaltime(\"%H:%M\");}"'
    def names: map(.name) | join(", ");
    "Deploy Center, the last \(.hours) hours (until \(.until[0:16] | sub("T"; " ")) UTC)",
    (if ((.todo // []) | length) > 0 then "  \(.todo | length) thing\(if (.todo | length) > 1 then "s" else "" end) for you:", (.todo[] | "    \(.text)  ->  \(.command)") else empty end),
    "  Deployed: \(.deployed | length)\(if (.deployed | length) > 0 then " (\(.deployed | names))" else "" end)",
    "  Failed: \(.failed | length)", (.failed[] | "    \(.name) (\(.platform)): \(.detail)"),
    "  Merged PRs: \(.merged | length)", (.merged[] | "    \(.repo)#\(.pr) \(.title)"),
    "  Handed to autofix: \(.autofix.handedOver)\(if .autofix.handedOver > 0 then " (\(.autofix.projects | join(", ")))" else "" end)",
    (if .waiting == null then "  Still waiting: not read (offline, or the platforms could not be asked)"
     else "  Still waiting: \(.waiting | length)", (.waiting[] | "    \(.name) (\(.platform))\(if .commits then ", \(.commits) commit\(if .commits == 1 then "" else "s" end)" else "" end)") end),
    (if ((.costSpikes // []) | length) > 0 then "  Cost far above usual on \(.costSpikes[0].day):",
       (.costSpikes[] | "    \(.service)\(if .project then " (\(.project))" else "" end): $\(.cost * 100 | round / 100), usually $\(.usual * 100 | round / 100)") else empty end),
    ((.render // [])[] | "  \(.)"),
    (if .codex then "  Codex bugs: \(.codex.findings)"
       + (if .codex.high > 0 then " (\(.codex.high) high)" else "" end)
       + (if (.codex.repos | length) > 0 then " in " + (.codex.repos | map("\(.repo) \(.findings)") | join(", ")) else "" end)
       + (if .codex.errors > 0 then ", \(.codex.errors) repo(s) not scanned" else "" end)
       + ", scan of \((.codex.at // "?")[0:16] | sub("T"; " ")) UTC"
       + (if .codex.findings > 0 then "  ->  deploys codex open" else "" end) else empty end),
    (if .cloudFit then "  Could run in the cloud: \(.cloudFit.fit) of \(.cloudFit.count) local Claude sessions need nothing of this Mac (\(.cloudFit.titles | join(", "))\(if .cloudFit.fit > 3 then " ..." else "" end))  ->  deploys cloud-fit" else empty end),
    (if .autofixStale then "  Autofix PRs green again: \(.autofixStale.count) (\(.autofixStale.prs | map("\(.name) #\(.number)") | join(", "))\(if .autofixStale.count > 5 then " ..." else "" end)), to close by hand  ->  deploys autofix-stale" else empty end),
    (if .onCall then "  On call today: \(.onCall)" else empty end),
    (if (.claims // []) | length > 0 then "  Claimed: \(.claims | length)", (.claims[] | "    \(.name): \(.note) (until \(.until | claim_until))") else empty end),
    (if .sessions then "  Claude Code: " + ([(if (.sessions.stuck | length) > 0 then "\(.sessions.stuck | length) stuck (\(.sessions.stuck | join(", ")))" else empty end),
       (if .sessions.asking > 0 then "\(.sessions.asking) wait\(if .sessions.asking == 1 then "s" else "" end) for a permission answer" else empty end),
       (if .sessions.waiting > 0 then "\(.sessions.waiting) wait\(if .sessions.waiting == 1 then "s" else "" end) for you" else empty end)] | join(", ")) else empty end),
    (if .claude then "  Claude Code yesterday: \(.claude.line)  ->  deploys claude-report --yesterday" else empty end)'
}

# morning_line: stdin is morning JSON; the one line of the notification.
morning_line() {
  jq -r '"\(.deployed | length) deployed, \(.failed | length) failed, \(.merged | length) PR\(if (.merged | length) == 1 then "" else "s" end) merged"
    + (if .waiting == null then "" else ", \(.waiting | length) waiting" end)
    + (if .autofix.handedOver > 0 then ", \(.autofix.handedOver) to autofix" else "" end)
    + (if ((.costSpikes // []) | length) > 0 then ", \(.costSpikes | length) cost far above usual" else "" end)
    + (if .codex and .codex.findings > 0 then ", \(.codex.findings) Codex finding\(if .codex.findings > 1 then "s" else "" end)" else "" end)'
}

morning_dir() { echo "$CONFIG_DIR/morning"; }

morning_schedule() {
  case "${1:-status}" in
    on)
      local at="${2:-08:00}"
      case "$at" in [0-2][0-9]:[0-5][0-9]) [ "$((10#${at%%:*}))" -le 23 ] || die_usage "The time is HH:MM, 00:00 to 23:59." ;; *) die_usage "The time is HH:MM, 00:00 to 23:59." ;; esac
      require_write "morning schedule"
      job_on "$MORNING_LABEL" "@$at" DeployCenter-morning morning
      ! command -v launchctl >/dev/null 2>&1 || echo "The morning report runs every day at $at (file: $(morning_dir)/<date>.txt, log: ~/Library/Logs/DeployCenter-morning.log)." ;;
    off) job_off "$MORNING_LABEL"; echo "The morning report no longer runs by itself." ;;
    status)
      local on=false at=null
      [ -f "$(job_plist "$MORNING_LABEL")" ] && command -v launchctl >/dev/null 2>&1 && launchctl print "gui/$(id -u)/$MORNING_LABEL" >/dev/null 2>&1 && on=true
      [ -f "$(job_plist "$MORNING_LABEL")" ] && at="$(sed -n 's|.*<key>Hour</key><integer>\([0-9]*\)</integer><key>Minute</key><integer>\([0-9]*\)</integer>.*|\1 \2|p' "$(job_plist "$MORNING_LABEL")" | head -n 1 | awk '{printf "\"%02d:%02d\"", $1, $2}')"
      [ -n "$at" ] || at=null
      if [ "${json:-0}" = 1 ]; then jq -n --argjson on "$on" --argjson at "$at" '{scheduled:$on, at:$at}'
      elif [ "$on" = true ]; then echo "on, every day at $(echo "$at" | tr -d '"')"; else echo off; fi ;;
    *) die "Usage: deploys morning schedule on [HH:MM] | off | status [--json]" ;;
  esac
}

morning_main() {
  local hours=24 notify=1 file=1 offline=0 speak=0 now w="null" out txt f d
  [ "${1:-}" != schedule ] || { shift; morning_schedule "$@"; return; }
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --hours) case "${2:-}" in ''|*[!0-9]*|0|????*) die_usage "--hours takes a number of hours, 1 to 999" ;; esac; hours="$2"; shift ;;
      --no-notify) notify=0 ;;
      --no-file) file=0 ;;
      --offline) offline=1 ;;
      --speak) speak=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys morning [--hours 24] [--json] [--no-notify] [--no-file] [--offline] [--speak] | schedule on [HH:MM]|off|status" ;;
    esac
    shift
  done
  log_rotate DeployCenter-morning
  now="$(date +%s)"
  if [ "$offline" = 0 ]; then
    # What still waits: the same list as `deploys changed`. When it cannot be read, the report still comes, without it.
    w="$("$SELF" changed --json 2>/dev/null </dev/null)" || w=""
    jq -e 'type == "array"' <<<"${w:-x}" >/dev/null 2>&1 || w="null"
  fi
  d="$(prs_state 2>/dev/null)" || d='{}'; jq -e 'type == "object"' <<<"$d" >/dev/null 2>&1 || d='{}'
  f="$(af_state 2>/dev/null)" || f='{"fires":[]}'; jq -e 'type == "object"' <<<"$f" >/dev/null 2>&1 || f='{"fires":[]}'
  local jf; jf="$(journal_all_file)"
  if [ -s "$jf" ]; then out="$(morning_from "$now" "$hours" "$d" "$f" "$w" < "$jf")"; else out="$(morning_from "$now" "$hours" "$d" "$f" "$w" < /dev/null)"; fi
  out="$(morning_people <<<"$out")"
  out="$(morning_sessions <<<"$out")"
  out="$(morning_codex <<<"$out")"
  out="$(morning_cloudfit <<<"$out")"
  out="$(morning_autofix_stale "$offline" <<<"$out")"
  out="$(morning_claude "$offline" <<<"$out")"
  out="$(morning_costs "$offline" <<<"$out")"
  out="$(morning_render "$offline" <<<"$out")"
  out="$(morning_todo <<<"$out")"
  txt="$(morning_text <<<"$out")"
  if [ "$file" = 1 ]; then
    mkdir -p "$(morning_dir)"
    printf '%s\n' "$txt" | atomic_write "$(morning_dir)/$(date +%Y-%m-%d).txt"
    # The newest MORNING_KEEP reports stay.
    # Line by line: a config path with a space must not split into two (relative) paths.
    local old
    printf '%s\n' "$(morning_dir)"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].txt | sort -r | tail -n +"$((MORNING_KEEP + 1))" \
      | while IFS= read -r old; do [ ! -f "$old" ] || rm -f "$old"; done
  fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else printf '%s\n' "$txt"; fi
  if [ "$notify" = 1 ]; then ( af_notify "Morning: $(morning_line <<<"$out")" >/dev/null ); fi
  # --speak (IDEEN-NEU #174): the one line read aloud by the system voice (say on a Mac, spd-say or espeak elsewhere).
  if [ "$speak" = 1 ]; then
    local sp=""
    for sp in say spd-say espeak; do command -v "$sp" >/dev/null 2>&1 && break; sp=""; done
    if [ -n "$sp" ]; then "$sp" "Deploy Center, good morning. $(morning_line <<<"$out")" >/dev/null 2>&1 || true
    else echo "No voice found for --speak (say, spd-say or espeak)." >&2; fi
  fi
  return 0
}

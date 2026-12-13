# shellcheck shell=bash
<<<<<<< HEAD
# lib/x-why.sh — why a project waits (`deploys changed --why`), `deploys now`, the waiting list for tab completion,
# `--only-green-risk`, `deploy --ref` and `watch --notify/--then`. Sourced by deploys.
# x-command: now | one look: what waits, what fails, speed mode and the disk in five lines | deploys now [--json]

# why_rows: stdin is the list of `deploys changed`; each project gets why {code, text, fix}: the first thing that
# stands between it and production. Reads only.
why_rows() {
  local list obs=false win='{}' sp=false
  list="$(cat)"
  [ ! -e "$CONFIG_DIR/readonly" ] || obs=true
  win="$(window_json 2>/dev/null)" || win='{}'
  [ -n "$win" ] || win='{}'
  ! declare -F speed_conf >/dev/null || ! speed_conf 2>/dev/null | jq -e '.on == true and .deploy == true' >/dev/null 2>&1 || sp=true
  ! declare -F rules_on >/dev/null || ! rules_on || list="$(with_rules "$list")"
  jq -c --argjson obs "$obs" --argjson w "$win" --argjson sp "$sp" "
    map(. + {why: (
      if \$obs then {code:\"observer\", text:\"this Mac only watches (observer mode)\", fix:\"deploys readonly off\"}
      elif \$w.denied == true then {code:\"window\", text:(\"deploys are closed: \" + (\$w.reason // \"deploy window\")), fix:\"deploys window next\"}
      elif .rule.then == \"hold\" then {code:\"rule\", text:(\"held by the rule \" + ((.rule.name // \"\") | tostring)), fix:\"deploys rules\"}
      elif ((.phase // \"\") | IN(\"building\", \"queued\")) then {code:\"building\", text:\"a build runs right now\", fix:\"deploys watch \(.name)\"}
      elif (($AUTOFIX_FAILED or $AUTOFIX_REPORT_ONLY) and ((.latestSha // null) == null or .latestSha == .headSha)) then
        {code:\"failed\", text:\"its last build failed at this commit, automatic runs skip it\", fix:\"deploys logs \(.name)\"}
      elif \$sp then {code:\"speed\", text:\"speed mode ships it after the next round that merges something\", fix:\"deploys speed deploy-now --yes\"}
      else {code:\"click\", text:\"waits for you\", fix:\"deploys deploy \(.name)\"} end)})" <<<"$list"
}

why_print() {  # stdin: the rows of why_rows
  jq -r '.[] | [.name, "\(.pendingCommits // "?")", .why.text, .why.fix] | @tsv' | (printf 'PROJECT\tCOMMITS\tWHY\tNEXT\n'; cat) | table
}

# waiting_remember: stdin is the changed list; "name<TAB>commits" per line for `deploys deploy <TAB>`. Only plain
# names (the completion scripts read the file, see remember_names).
waiting_remember() {
  local t="$CONFIG_DIR/waiting.$$"
  jq -r '.[] | select(.name | test("^[A-Za-z0-9._@+=-]+$")) | "\(.name)\t\(.pendingCommits // "?")"' > "$t" 2>/dev/null \
    && mv -f "$t" "$CONFIG_DIR/waiting" 2>/dev/null || rm -f "$t"
  return 0
}

# only_green: for deploy-changed and plan with --only-green-risk: keeps what compares as green; the rest goes to
# $failskip as left out. A pure selection: a single `deploys deploy` is not affected.
only_green() {  # works on the caller's $list and $failskip
  local out
  out="$(jq -c '[.[] | select(.risk.level != "green")]' <<<"$list" | jq -c "map(.risk.level // \"unknown\") as \$l | ($PREVIEW_ROWS)"' | [to_entries[] | .key as $k
      | .value + {action:"would-skip", reason:"risk is \($l[$k]), --only-green-risk takes green only"}]')"
  failskip="$(jq -c --argjson a "$out" '. + $a' <<<"$failskip")"
  list="$(jq -c '[.[] | select(.risk.level == "green")]' <<<"$list")"
}

# ref_sha <platform> <name> <id> <branch>: the newest commit of that branch in the project's repo.
ref_sha() {
  local repo sha
  repo="$(DEPLOYS_ONLY="$2" DEPLOYS_ONLY_ID="$3" "$SELF" "$1" json 2>/dev/null | jq -r --arg p "$2" --arg id "$3" '[.[] | select(.id == $id or .name == $p)][0].repo // empty')"
  [ -n "$repo" ] || die "$2 has no known repo, so --ref cannot find the commit. Give it with --sha."
  [ "$(githost_of "$repo")" = github ] || die "--ref reads branches from GitHub only. For $repo give the commit with --sha."
  sha="$(gh api "repos/$repo/commits/$4" --jq .sha 2>/dev/null)" || sha=""
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "No branch or commit \"$4\" in $repo (or GitHub could not be asked). Nothing was started."
  echo "$sha"
}

# watch_then <watch arguments…>: `watch` with --notify (a macOS notification at the end) and --then <command> (run
# after the deploy is live, with DEPLOYS_PROJECT set).
watch_then() {
  local args=() notify="" then_="" rc=0 p="${1:-}" msg
  while [ $# -gt 0 ]; do
    case "$1" in
      --notify) notify=1 ;;
      --then) [ -n "${2:-}" ] || die "--then takes a command"; then_="$2"; shift ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  if [ "${json:-0}" = 1 ]; then "$SELF" --json watch ${args[@]+"${args[@]}"} || rc=$?
  else "$SELF" watch ${args[@]+"${args[@]}"} || rc=$?; fi
  if [ -n "$notify" ]; then
    case "$rc" in 0) msg="$p is live." ;; 1) msg="$p: the deploy failed." ;; 4) msg="$p: still not finished, watch gave up." ;; *) msg="$p: the deploy could not be followed." ;; esac
    af_notify "$msg" >/dev/null 2>&1 || true
  fi
  if [ -n "$then_" ] && [ "$rc" = 0 ]; then DEPLOYS_PROJECT="$p" bash -c "$then_" || rc=$?; fi
  return "$rc"
}

# `deploys now [--json]`: waiting, failing, speed, disk and what to do next.
x_now_main() {
  local list rc=0 fail speed='{}' free days=""
  [ $# = 0 ] || die "Usage: deploys now [--json]"
  list="$(changed_json 2>/dev/null)" || rc=$?
  nonblank "$list" || list="[]"
  fail="$("$SELF" failing --json 2>/dev/null)" || true
  nonblank "$fail" || fail='{"failing":0,"projects":[]}'
  ! declare -F speed_conf >/dev/null || speed="$(speed_conf 2>/dev/null | jq -c '{on:(.on == true), deploy:(.deploy == true)}' 2>/dev/null)" || speed='{}'
  [ -n "$speed" ] || speed='{}'
  free="$(disk_free_kb 2>/dev/null)" || free=0
  ! declare -F disk_history_json >/dev/null || days="$(disk_history_json 2>/dev/null | jq -r '.daysUntilFull // empty' 2>/dev/null)" || days=""
  local out
  out="$(jq -nc --argjson l "$list" --argjson f "$fail" --argjson s "$speed" --argjson free "${free:-0}" --arg days "$days" --argjson ok "$([ "$rc" = 0 ] && echo true || echo false)" '
    {complete:$ok,
     waiting:{projects:($l | length), commits:($l | map(.pendingCommits // 0) | add // 0), names:($l | sort_by(.oldestPendingAt // 9999999999999) | map(.name))},
     failing:{projects:($f.failing // 0), names:[($f.projects // [])[] | .name]},
     speed:$s, disk:{freeKB:$free, daysUntilFull:($days | tonumber? // null)}}')"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r 'def names: if length == 0 then "" else " (" + (.[0:3] | join(", ")) + (if length > 3 then ", …" else "" end) + ")" end;
    "Waiting: \(.waiting.projects) projects, \(.waiting.commits) commits\(.waiting.names | names)\(if .complete then "" else " – not everything could be read" end)",
    "Failing: \(.failing.projects)\(.failing.names | names)",
    "Speed:   \(if .speed.on == true then "on" + (if .speed.deploy == true then ", ships after merges" else ", merges only" end) else "off" end)",
    "Disk:    \(.disk.freeKB / 1048576 | floor) GB free\(if .disk.daysUntilFull != null then ", full in about \(.disk.daysUntilFull) days" else "" end)",
    "Next:    \(if .failing.projects > 0 then "deploys logs \(.failing.names[0])" elif .waiting.projects > 0 then "deploys changed --why" else "nothing to do" end)"' <<<"$out"
=======
# lib/x-why.sh — `deploys why <project>`: one answer to "why is this not live?".
#
#   deploys why <project> [--offline] [--json]
#
# Asks everything this Mac already knows, one check each, and says for each that holds the project back how to clear it:
# observer mode, `ignore`, `snooze`, `lock` and `limit`, the deploy window (window.json and the shared window), the newest
# deploy failing (the journal), a deploy planned with `deploy-at`, a claim on it. Without --offline it also asks the
# platform and GitHub (as `explain` does) whether there is anything new to deploy at all. Reads only: nothing starts,
# nothing is written. Exit 0 whatever the answer. Sourced by deploys; uses the helpers of locks.sh, insights.sh, freeze,
# x-snooze.sh, x-failing.sh, x-deploy-at.sh and x-claim.sh where they are there (each check is skipped without its file),
# SELF, json, die_usage.
# x-command: why | why a project is not live: ignore, snooze, lock, window, failure, rules, nothing new; with the command that clears each | deploys why <project> [--offline] [--json]

why_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# why_row <check> <holds: true|false> <says> [<clear>]: one check as a JSON line.
why_row() { jq -nc --arg c "$1" --argjson h "$2" --arg s "$3" --arg f "${4:-}" '{check:$c, holds:$h, says:$s, clear:(if $f == "" then null else $f end)}'; }

# why_checks <project>: the offline checks, one JSON line each.
why_checks() {
  local p="$1" bare="${1#*:}" now t w jf f r
  now="$(why_now)"
  t="$(readonly_from 2>/dev/null)" || t=""
  if [ -n "$t" ]; then why_row observer true "this Mac only watches (observer mode: $t)" "deploys readonly off"
  else why_row observer false "this Mac may deploy"; fi
  if declare -F ignored_list >/dev/null; then
    if jq -e --arg p "$p" --arg b "$bare" 'index($p) != null or index($b) != null' <<<"$(ignored_list)" >/dev/null 2>&1; then
      why_row ignore true "left out of changed and deploy-changed for good (deploys ignore)" "deploys ignore $bare --undo"
    else why_row ignore false "not ignored"; fi
  fi
  if declare -F snooze_live >/dev/null; then
    t="$(snooze_live | jq -r --arg p "$p" --arg b "$bare" '.[$p] // .[$b] // empty')"
    if [ -n "$t" ]; then why_row snooze true "snoozed until $(snooze_when "$t")" "deploys snooze $bare --undo"
    else why_row snooze false "not snoozed"; fi
  fi
  if declare -F lock_denied >/dev/null; then
    t="$(lock_denied "$p")"
    if [ -n "$t" ]; then
      case "$t" in *"deploys unlock"*) f="deploys unlock $bare" ;; *) f="deploys limit (or --force \"why\" once)" ;; esac
      why_row lock true "$t" "$f"
    else why_row lock false "not locked, under its limit"; fi
  fi
  w="$(window_json 2>/dev/null)" || w='{"denied":false}'
  if [ "$(jq -r '.denied // false' <<<"$w")" = true ]; then
    why_row window true "the deploy window is closed: $(jq -r '.reason // "no reason"' <<<"$w")" "deploys window next (or --force \"why\" once)"
  else why_row window false "the deploy window is open$(jq -r 'if .configured == false then " (none is set)" else "" end' <<<"$w")"; fi
  if declare -F team_window_denied >/dev/null; then
    t="$(team_window_denied "$bare" 2>/dev/null)" || t=""
    [ -z "$t" ] || why_row team-window true "the shared window of deploy-center.json: $t" "deploys config (or --force \"why\" once)"
  fi
  if declare -F failing_from >/dev/null; then
    jf="$(journal_file)"; [ -s "$jf" ] || jf=/dev/null
    r="$(failing_from "$now" < "$jf" 2>/dev/null | jq -c --arg p "$p" --arg b "$bare" '[.projects[] | select(.name == $b or .project == $p or ((.platform | ascii_downcase) + ":" + .name) == $p)][0] // empty')" || r=""
    if [ -n "$r" ]; then
      why_row failed true "$(jq -r '"the newest deploy failed \(.sinceHours) h ago\(if .detail != "" then " (\(.detail))" else "" end)\(if .ack then "; acknowledged: \(.ack.text)" else "" end)"' <<<"$r")" "deploys logs $bare"
    else why_row failed false "its newest deploy did not fail"; fi
  fi
  if declare -F deployat_load >/dev/null; then
    t="$(deployat_load | jq -r --arg b "$bare" '[.[] | select(.name == $b)][0].at // empty')"
    [ -z "$t" ] || why_row deploy-at false "a deploy is planned for $(deployat_fmt "$t") (deploys deploy-at list)"
  fi
  if declare -F claim_live >/dev/null; then
    t="$(claim_live | jq -r --arg p "$p" --arg b "$bare" '(.[$p] // .[$b]) | select(. != null) | .note // ""')"
    [ -z "$t" ] || why_row claim false "someone is on it: $t"
  fi
}

# why_online <project>: is there anything new to deploy (the answer of `explain`), and the rules' word, as JSON lines.
why_online() {
  local p="$1" e r
  e="$("$SELF" explain "$p" 2>&1 | tail -n 1)" || e=""
  case "$e" in
    yes:*) why_row changed false "there is something new to deploy (${e#yes: })" ;;
    no:*) why_row changed true "nothing to deploy: ${e#no: }" ;;
    unknown:*) why_row changed true "not known whether there is anything new: ${e#unknown: }" "deploys doctor" ;;
    *) why_row changed true "the platform could not be asked: ${e:-no answer}" "deploys doctor" ;;
  esac
  if [ -s "$CONFIG_DIR/rules.json" ]; then
    r="$("$SELF" rules check --json 2>/dev/null | jq -c --arg b "${p#*:}" '[.[]? | select((.name == $b or .project == $b) and .matched == true and .action == "hold")][0] // empty' 2>/dev/null)" || r=""
    [ -z "$r" ] || why_row rule true "a hold rule matches: $(jq -r '.rule // "rule \(.index)"' <<<"$r")" "deploys rules check"
  fi
}

x_why_main() {
  local p="" offline=0 rows held
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --offline) offline=1 ;;
      -*) die_usage "Unknown option $1. Usage: deploys why <project> [--offline] [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys why <project> [--offline] [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys why <project> [--offline] [--json]"
  case "$p" in *[!A-Za-z0-9._:/@-]*) die "A project name has letters, digits and . _ : / @ - only" ;; esac
  rows="$(why_checks "$p"; [ "$offline" = 1 ] || why_online "$p")"
  rows="$(printf '%s\n' "$rows" | jq -sc '.')"
  held="$(jq '[.[] | select(.holds)] | length' <<<"$rows")"
  if [ "${json:-0}" = 1 ]; then
    jq -c --arg p "$p" --argjson off "$offline" '{project:$p, offline:($off == 1), held:([.[] | select(.holds)] | length), checks:.}' <<<"$rows"
    return 0
  fi
  echo "Why $p is not live:"
  jq -r '.[] | (if .holds then "  ✗ " else "  ✓ " end) + .says + (if .holds and .clear then "  → \(.clear)" else "" end)' <<<"$rows"
  if [ "$held" = 0 ]; then
    if [ "$offline" = 1 ]; then echo "Nothing on this Mac holds it back. Is there anything new? deploys why $p (without --offline)"
    else echo "Nothing holds it back: deploy it with deploys deploy $p (or tick it in the app)."; fi
  else echo "$held thing(s) hold it back."; fi
>>>>>>> origin/main
}

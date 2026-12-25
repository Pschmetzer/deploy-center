# shellcheck shell=bash
# lib/autoship.sh — `deploys autoship`: deploy by itself, but only when every waiting commit is approved.
#
#   deploys autoship on | off | status [--json]       the launchd job (off until turned on)
#   deploys autoship run [--dry-run] [--yes] [--json] one check now; it deploys only with --yes
#
# $CONFIG_DIR/autoship.json (the app's Settings > Deploy & guard writes it):
#   {"projects":["vercel/site"], "patterns":["^docs:", "Approved-by: release-bot"],
#    "intervalMinutes":15, "quietMinutes":10, "maxPerDay":3, "notify":true,
#    "authors":["octo-dev"], "requireVerified":true}
# patterns are regular expressions tested on the FULL commit message (^ is the start of the message). A project
# is deployed only when every waiting commit matches one, the preview says ok, the newest commit is quietMinutes
# old and the day's limit is not reached. No patterns: nothing is deployed. A pattern is only text: whoever can
# push can write it. "authors" (GitHub logins) and "requireVerified" are optional and strict when present: every
# waiting commit must be by a listed login, or carry a signature GitHub verified. With both, the committer must be
# listed too (or be GitHub's own web-flow), since the author of a commit is just an email anyone can set.
# The deploy is `deploys deploy
# <platform>:<name> --sha <the commit that was checked>`; nothing at the host is switched on.
# autoship-state.json keeps the count of the day, the commit last started per project and the last runs.
# Sourced by deploys; uses job_on, job_off, job_plist, job_missing, af_notify, atomic_write, require_write,
# githost_of, need_cap, is_provider, safe_name, log_rotate, SELF, die, die_usage and json from there.
# shellcheck source=lib/x-joblock.sh
declare -F job_lock >/dev/null || . "${BASH_SOURCE[0]%/*}/x-joblock.sh"
AUTOSHIP_LABEL="app.deploycenter.autoship"
AUTOSHIP_RUNS=50

autoship_file() { echo "$CONFIG_DIR/autoship.json"; }
autoship_state_file() { echo "$CONFIG_DIR/autoship-state.json"; }

# The config with its defaults. A file that is not an object is an error, never "the defaults": a half-written
# file must not deploy. Empty or non-text patterns are dropped (an empty one would match every commit).
# authors and requireVerified fail closed: a present key with a wrong value never means "not checked".
autoship_config() {
  local f c; f="$(autoship_file)"
  c='{}'; [ ! -f "$f" ] || c="$(cat "$f")"
  jq -ce '
    def num($d; $lo; $hi): if type == "number" then ([([., $lo] | max), $hi] | min | floor) else $d end;
    if type != "object" then error("not an object") else . end
    | {projects: [(.projects // [])[] | select(type == "string" and test("^[a-z0-9-]+/.+"))] | unique,
       patterns: [(.patterns // [])[] | select(type == "string" and test("\\S"))],
       intervalMinutes: (.intervalMinutes | num(15; 5; 1440)),
       quietMinutes: (.quietMinutes | num(10; 0; 1440)),
       maxPerDay: (.maxPerDay | num(3; 0; 50)),
       authors: (if has("authors") | not then null
                 else [.authors | arrays | .[] | strings | select(test("^[A-Za-z0-9][A-Za-z0-9-]*(\\[bot\\])?$")) | ascii_downcase] | unique end),
       requireVerified: (has("requireVerified") and .requireVerified != false),
       notify: (.notify != false)}' 2>/dev/null <<<"$c"
}

autoship_state() {  # autoship_state <today>: the state; counts of another day are dropped
  local f s; f="$(autoship_state_file)"
  s='{}'; [ ! -f "$f" ] || s="$(cat "$f")"
  # An unreadable state means the day's count is unknown: an error, never "nothing deployed yet".
  jq -ce --arg d "$1" 'if type != "object" then error("not an object") else . end
    | {day:$d, counts:(if .day == $d then (.counts // {}) else {} end), tried:(.tried // {}), runs:(.runs // [])}' 2>/dev/null <<<"$s"
}

# The pure decision: autoship_decide <facts JSON> <config JSON> <deploys today> <commit last started> <now>.
# facts: {changed, building, problem, headSha, compare:{status, total,
#         commits:[{sha, message, at, author, committer, verified}]}, preview}.
# One object {deploy, code, detail, reason}; deploy is true for the code "deploy" only.
autoship_decide() {
  jq -nc --argjson f "$1" --argjson cfg "$2" --argjson today "$3" --arg tried "$4" --argjson now "$5" '
    def out($code; $detail; $reason): {deploy:($code == "deploy"), code:$code, detail:$detail, reason:$reason};
    def when: try (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) catch $now;
    ($cfg.patterns // []) as $pats
    | ($f.compare.commits // []) as $c
    | ($f.preview) as $v
    | [$pats[] | . as $p | select(try ("" | test($p) | false) catch true)] as $bad
    | if $f.building == true then out("building"; ""; "a build is running")
      elif $f.changed == false then out("nothing-waits"; ""; "nothing waits")
      elif ($pats | length) == 0 then out("no-patterns"; ""; "no patterns are set, so nothing is deployed")
      elif ($bad | length) > 0 then out("bad-pattern"; $bad[0]; "the pattern \($bad[0]) is not a valid regular expression")
      elif $f.problem != null then out("not-checkable"; $f.problem; $f.problem)
      elif $f.compare == null or $v == null then out("not-checkable"; "unreadable"; "the waiting commits could not be read")
      elif $v.verdict != "ok" or (($v.blockers // []) | length) > 0 or $v.freeze.denied == true then
        ((($v.blockers // []) | join("; ")) as $b | (if $b == "" then ($v.verdict // "unknown") else $b end) as $why
         | out("blocked"; $why; "the preview says no: \($why)"))
      elif $f.compare.status != "ahead" then out("not-checkable"; "not ahead"; "the branch is not simply ahead of what is live")
      elif ($c | length) == 0 or $f.compare.total != ($c | length) or $v.commits.count != ($c | length)
           or ($c[-1].sha != $f.headSha) then
        out("incomplete"; "\($f.compare.total)"; "\($f.compare.total) commits wait and not all of them could be checked")
      else
        [$c[] | select((.message // "") as $m | any($pats[]; . as $p | $m | test($p)) | not)] as $other
        | ($c | map((.at // "") | when) | max) as $newest
        | ($cfg.authors) as $who
        | [$c[] | select($who != null and (((.author // "") | ascii_downcase) as $a
             | ((.committer // "") | ascii_downcase) as $m
             | ($who | index($a) | not)
               or ($cfg.requireVerified == true and $m != "web-flow" and ($who | index($m) | not))))] as $foreign
        | [$c[] | select($cfg.requireVerified == true and .verified != true)] as $unsigned
        | if ($other | length) > 0 then
            out("unmatched"; ($other[0].sha[0:7]); "\($other | length) of \($c | length) commits match no pattern (first: \($other[0].sha[0:7]))")
          elif ($foreign | length) > 0 then
            out("unknown-author"; ($foreign[0].sha[0:7]); "\($foreign | length) of \($c | length) commits are not by a listed author (first: \($foreign[0].sha[0:7]))")
          elif ($unsigned | length) > 0 then
            out("unverified"; ($unsigned[0].sha[0:7]); "\($unsigned | length) of \($c | length) commits have no verified signature (first: \($unsigned[0].sha[0:7]))")
          elif $now - $newest < $cfg.quietMinutes * 60 then
            (((($newest + $cfg.quietMinutes * 60 - $now) / 60) | ceil) as $m
             | out("quiet"; "\($m)"; "the newest commit is too fresh, \($m) min of quiet time left"))
          elif $tried == $f.headSha then out("already-tried"; ($f.headSha[0:7]); "\($f.headSha[0:7]) was already started once; deploy it by hand to try again")
          elif $today >= $cfg.maxPerDay then out("limit"; "\($cfg.maxPerDay)"; "the limit of \($cfg.maxPerDay) deploys a day is reached")
          else out("deploy"; "\($c | length)"; "\($c | length) approved commit\(if ($c | length) == 1 then "" else "s" end)")
          end
      end'
}

# autoship_facts <platform> <name>: what the decision needs, read now. Fails when the project cannot be read.
autoship_facts() {
  local plat="$1" name="$2" row repo last head cmp="null" prev="null" problem=""
  row="$(DEPLOYS_ONLY="$name" "$SELF" "$plat" json </dev/null 2>/dev/null)" || return 1
  row="$(jq -ce --arg n "$name" '[.[] | select(.name == $n)] | if length == 1 then .[0] else error("no one project") end' 2>/dev/null <<<"$row")" || return 1
  jq -e '(.fetchError // null) == null and (.headError // null) == null and (.headSha != null or .headAt != null or .building == true)' >/dev/null <<<"$row" || return 1
  if ! jq -e '.changed == true' >/dev/null <<<"$row"; then
    jq -c '{changed:false, building:(.building == true), problem:null, headSha:.headSha, compare:null, preview:null}' <<<"$row"; return 0
  fi
  repo="$(jq -r '.repo // ""' <<<"$row")"; last="$(jq -r '.lastSha // ""' <<<"$row")"; head="$(jq -r '.headSha // ""' <<<"$row")"
  if [ -z "$repo" ] || [ "$(githost_of "$repo")" != github ]; then problem="only repos on GitHub can be checked"
  elif ! ( need_cap "$plat" sha "pin a commit" ) >/dev/null 2>&1; then problem="this host cannot deploy one exact commit"
  elif [[ ! "$last" =~ ^[0-9a-fA-F]{7,40}$ ]] || [[ ! "$head" =~ ^[0-9a-fA-F]{7,40}$ ]]; then problem="the live commit is not known"
  else
    # Uncached, and up to the very commit that would be deployed. GitHub lists 250 commits at most.
    cmp="$(gh api "repos/$repo/compare/$last...$head" </dev/null 2>/dev/null \
      | jq -c '{status, total:.total_commits, commits:[.commits[] | {sha, message:.commit.message, at:.commit.committer.date,
          author:(.author.login? // null), committer:(.committer.login? // null), verified:(.commit.verification.verified? == true)}]}' 2>/dev/null)" || cmp=null
    prev="$("$SELF" preview "$plat:$name" --json </dev/null 2>/dev/null | jq -c . 2>/dev/null)" || prev=null
  fi
  # A locked project (deploys lock) is not in the preview, and `deploy` would refuse it: that must not count
  # as a start, or the commit would never be tried again after unlocking.
  local locked=""; ! declare -F lock_denied >/dev/null || locked="$(lock_denied "$name")"
  [ -z "$locked" ] || prev="$(jq -c --arg w "$locked" 'if . == null then . else .verdict = "blocked" | .blockers += [$w] end' <<<"$prev")"
  jq -nc --arg head "$head" --arg problem "$problem" --argjson cmp "${cmp:-null}" --argjson prev "${prev:-null}" \
    '{changed:true, building:false, problem:(if $problem == "" then null else $problem end), headSha:$head, compare:$cmp, preview:$prev}'
}

# autoship_log <key> <code> <detail> <reason>: the newest entry first; the same answer again for a project only
# moves its time, so the list shows what happened and not 96 times "nothing waits".
autoship_log() {
  local s; s="$(autoship_state "$(date +%Y-%m-%d)")" || return 1
  jq -c --arg k "$1" --arg c "$2" --arg d "$3" --arg r "$4" --argjson now "$(date +%s)" --argjson max "$AUTOSHIP_RUNS" '
    ([.runs[] | select(.project == $k)] | .[0]) as $prev
    | (if $prev != null and $prev.code == $c and $c != "deploy" and $c != "failed"
       then .runs |= (. as $a | ($a | index([$prev])) as $i | del($a[$i])) else . end)
    | .runs = ([{at:$now, project:$k, code:$c, detail:$d, reason:$r}] + .runs)[0:$max]' <<<"$s" | atomic_write "$(autoship_state_file)"
}

autoship_say() { [ "${json:-0}" = 1 ] || echo "$(date '+%F %T') $1 $2 - $3"; }

# autoship_one <config> <platform/name> <dry 0|1>: check one project and, if all is well, start it.
autoship_one() {
  local cfg="$1" key="$2" dry="$3" plat name facts st today tried d code detail reason last out
  plat="${key%%/*}"; name="${key#*/}"
  st="$(autoship_state "$(date +%Y-%m-%d)")" || { autoship_say "$key" ERROR "autoship-state.json is not readable; nothing is deployed"; return 1; }
  last="$(jq -r --arg k "$key" '[.runs[] | select(.project == $k)][0].code // ""' <<<"$st")"
  if ! is_provider "$plat" || ! ( safe_name "$name" "$plat" ) >/dev/null 2>&1 || ! facts="$(autoship_facts "$plat" "$name")" || [ -z "$facts" ]; then
    d='{"deploy":false,"code":"error","detail":"","reason":"the project could not be read"}'
  else
    today="$(jq -r --arg k "$key" '.counts[$k] // 0' <<<"$st")"; tried="$(jq -r --arg k "$key" '.tried[$k] // ""' <<<"$st")"
    # A head that failed to build before, started by anyone, or that a rollback took off (lib/shafail.sh), counts as tried too.
    local head; head="$(jq -r '.headSha // ""' <<<"$facts")"
    ! declare -F shafail_hit >/dev/null || { ! shafail_hit "$plat" "$name" "$head" >/dev/null && ! SHAFAIL_FILE="$(rolledback_file)" shafail_hit "$plat" "$name" "$head" >/dev/null; } || tried="$head"
    d="$(autoship_decide "$facts" "$cfg" "$today" "$tried" "$(date +%s)")" || d='{"deploy":false,"code":"error","detail":"","reason":"the check failed"}'
  fi
  # A rolled-back head stops at "already-tried" above; say that it was rolled back, not that it was started.
  if [ "$(jq -r .code <<<"$d")" = already-tried ] && SHAFAIL_FILE="$(rolledback_file)" shafail_hit "$plat" "$name" "$(jq -r '.headSha // ""' <<<"$facts")" >/dev/null 2>&1; then
    d="$(jq -c '.code = "rolled-back" | .reason = "\(.detail) was rolled back; a new commit, or deploying it by hand, starts it"' <<<"$d")"
  fi
  code="$(jq -r .code <<<"$d")"; detail="$(jq -r .detail <<<"$d")"; reason="$(jq -r .reason <<<"$d")"
  [ "${json:-0}" != 1 ] || jq -c --arg k "$key" --argjson dry "$([ "$dry" = 1 ] && echo true || echo false)" '{project:$k, dryRun:$dry} + .' <<<"$d"
  if [ "$code" != deploy ]; then
    autoship_say "$key" "$([ "$code" = error ] && echo ERROR || echo wait)" "$reason"
    [ "$dry" = 1 ] && { [ "$code" != error ]; return; }
    # "already started" keeps the entry of that start on top; a repeated error is notified once.
    autoship_log "$key" "$code" "$detail" "$reason" || return 1
    if [ "$code" = error ]; then
      [ "$last" = error ] || af_notify "Autoship: $name could not be checked" >/dev/null
      return 1
    fi
    return 0
  fi
  if [ "$dry" = 1 ]; then autoship_say "$key" "would DEPLOY" "$reason"; return 0; fi
  autoship_say "$key" DEPLOY "$reason"
  local head; head="$(jq -r .headSha <<<"$facts")"
  # Counted and remembered BEFORE the start: a call that breaks off must not start the same build again and again.
  st="$(autoship_state "$(date +%Y-%m-%d)")" || return 1
  jq -c --arg k "$key" --arg h "$head" '.counts[$k] = ((.counts[$k] // 0) + 1) | .tried[$k] = $h' <<<"$st" \
    | atomic_write "$(autoship_state_file)" || { autoship_say "$key" ERROR "the count could not be written; nothing was started"; return 1; }
  if out="$("$SELF" deploy "$plat:$name" --sha "$head" --yes </dev/null 2>&1)"; then
    [ "${json:-0}" = 1 ] || printf '%s\n' "$out"
    autoship_log "$key" deploy "$detail" "$reason (${head:0:7})"
    af_notify "Autoship: $name is being deployed ($reason)" >/dev/null
  else
    printf '%s\n' "$out" >&2
    autoship_log "$key" failed "${head:0:7}" "the start of ${head:0:7} failed"
    af_notify "Autoship: $name did not start" >/dev/null
    return 1
  fi
}

autoship_run() {  # autoship_run [--dry-run] [--yes]
  local dry=0 yes=0 cfg key rc=0 lock
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --dry-run|-n) dry=1 ;;
      --yes) yes=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys autoship run [--dry-run] [--yes]" ;;
    esac
    shift
  done
  # Without --yes nothing starts, like every command that deploys.
  if [ "$yes" = 0 ] && [ "$dry" = 0 ]; then dry=1; echo "Only a check: add --yes to deploy." >&2; fi
  log_rotate DeployCenter-autoship
  cfg="$(autoship_config)" || die "$(autoship_file) is not valid JSON; nothing was deployed"
  [ "$(jq '.projects | length' <<<"$cfg")" != 0 ] || { [ "${json:-0}" = 1 ] || echo "No projects are chosen, so there is nothing to check."; return 0; }
  # af_notify (and your DEPLOYS_NOTIFY_CMD) is quiet when notifications are off here.
  if [ "$(jq -r .notify <<<"$cfg")" = false ]; then export DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD=""; fi
  mkdir -p "$CONFIG_DIR"
  lock="$CONFIG_DIR/autoship.lock"
  if [ "$dry" = 0 ] && ! job_lock "$lock"; then echo "Another autoship run is going on; nothing was done."; return 0; fi
  # One project must not stop the others.
  while IFS= read -r key; do
    ( autoship_one "$cfg" "$key" "$dry" ) </dev/null || rc=1
  done < <(jq -r '.projects[]' <<<"$cfg")
  [ "$dry" = 1 ] || job_unlock "$lock"
  return "$rc"
}

autoship_scheduled() {
  [ -f "$(job_plist "$AUTOSHIP_LABEL")" ] && command -v launchctl >/dev/null 2>&1 && launchctl print "gui/$(id -u)/$AUTOSHIP_LABEL" >/dev/null 2>&1
}

autoship_status() {
  local on=false cfg st out
  autoship_scheduled && on=true
  cfg="$(autoship_config)" || die "$(autoship_file) is not valid JSON"
  st="$(autoship_state "$(date +%Y-%m-%d)")" || die "$(autoship_state_file) is not valid JSON"
  local jobm; jobm="$(cat "$CONFIG_DIR/autoship-job" 2>/dev/null)" || jobm=""
  case "$jobm" in ''|*[!0-9]*) jobm=null ;; esac
  out="$(jq -nc --argjson jobm "$jobm" --argjson on "$on" --argjson cfg "$cfg" --argjson st "$st" --arg miss "$(job_missing "$AUTOSHIP_LABEL")" \
    '{scheduled:$on, jobMinutes:(if $on then $jobm else null end), config:$cfg, today:$st.counts, runs:$st.runs, pathMissing:($miss | split(" ") | map(select(. != "")))}')"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; return 0; fi
  jq -r '"autoship: \(if .scheduled then "on, every \(.jobMinutes // .config.intervalMinutes) min" else "off" end)",
    (if .jobMinutes != null and .jobMinutes != .config.intervalMinutes then "  the settings say every \(.config.intervalMinutes) min: deploys autoship on applies it" else empty end),
    "  projects: \(if (.config.projects | length) == 0 then "none" else .config.projects | join(", ") end)",
    "  patterns: \(if (.config.patterns | length) == 0 then "none (nothing is deployed)" else .config.patterns | join("  |  ") end)",
    (if .config.authors == null and (.config.requireVerified | not) then "  approval: commit message only (anyone with push rights can write it; see authors and requireVerified)"
     else "  authors: \(if .config.authors == null then "any (not checked)" elif (.config.authors | length) == 0 then "no valid login (nothing is deployed)" else .config.authors | join(", ") end)",
          "  signed commits: \(if .config.requireVerified then "required" else "not required" end)" end),
    "  quiet time \(.config.quietMinutes) min, \(if .config.maxPerDay == 0 then "maxPerDay is 0: nothing is deployed" else "at most \(.config.maxPerDay) a project a day" end)",
    (.runs[0:10][] | "  \(.at | strflocaltime("%m-%d %H:%M"))  \(.project)  \(.code): \(.reason)")' <<<"$out"
}

autoship_main() {
  case "${1:-status}" in
    on)
      [ "$#" -le 1 ] || die_usage "Usage: deploys autoship on"
      require_write "autoship on"
      local cfg every
      cfg="$(autoship_config)" || die "$(autoship_file) is not valid JSON"
      every="$(jq -r .intervalMinutes <<<"$cfg")"
      job_on "$AUTOSHIP_LABEL" "$((every * 60))" DeployCenter-autoship autoship run --yes
      echo "$every" > "$CONFIG_DIR/autoship-job" 2>/dev/null || true
      ! command -v launchctl >/dev/null 2>&1 || echo "Autoship checks every $every minutes (log: ~/Library/Logs/DeployCenter-autoship.log)."
      jq -e '(.projects | length) > 0 and (.patterns | length) > 0' >/dev/null <<<"$cfg" \
        || echo "Nothing will be deployed until projects and patterns are set in $(autoship_file) (app: Settings > Deploy & guard)."
      [ "$(jq -r .maxPerDay <<<"$cfg")" != 0 ] || echo "maxPerDay is 0 in $(autoship_file), so nothing will be deployed." ;;
    off) job_off "$AUTOSHIP_LABEL"; echo "Autoship is off." ;;
    status) autoship_status ;;
    run) shift; autoship_run "$@" ;;
    *) die_usage "Usage: deploys autoship on | off | status [--json] | run [--dry-run] [--yes]" ;;
  esac
}

# shellcheck shell=bash
# lib/x-speed.sh — `deploys speed`: the speed mode for a backlog of pull requests. Off by default.
#
#   deploys speed on | off | status [--json]       on: rounds without a pause instead of a pass every 5 minutes
#   deploys speed auto on [--threshold 50] | auto off   on by itself while at least that many PRs can be merged or brought up
#                                                  to date, off again below half of it (off by default)
#   deploys speed set deploy|autofix on|off        what follows each round (autofix on, deploy off by default)
#   deploys speed set threshold <n>                the auto mode's threshold (50 by default)
#   deploys speed set workers <n>                  parallel workers (0 = one per CPU core, the default)
#   deploys speed deploy-now [--yes]               ship what is merged and not live now (without --yes only the list)
#   deploys speed kick                             start now: ends a normal pass that holds the lock, then a tick at once
#   deploys speed set shards <n>                   up to n workers per repo for its conflicts (1 = off, the default)
#   deploys speed set priority <owner/name,…>|none these repos first, in this order; workers left over go to their conflicts
#   deploys speed set loadguard on|off             step back while deploys perf says RED: a quarter of the workers,
#                                                  heavy work to the cloud or paused; full power again with room (lib/loadguard.sh)
#   deploys speed tick                             one stretch of rounds (the launchd job app.deploycenter.speed runs it)
#   deploys speed focus on [--yes] | off | status [--json] | apps <A,B>
#                                                  make room: quit Claude (and its sessions) until the backlog is worked off,
#                                                  then start it again (lib/speedfocus.sh)
#
# A round: GitHub is read once; every repo with work gets its own worker (`deploys prs run --yes` for that repo, its own
# lock locks/prs.<owner>__<name> and its own state file), as many at once as there are workers. The round holds the global
# lock locks/prs, so the normal 5-minute pass waits meanwhile. Workers have no caps and may merge several PRs per base.
# After a round that merged something: `deploy-changed --yes --skip-failed` only with `set deploy on` (off by default: going live stays with you),
# and autofix without caps (the cloud engine needs a routine; set autofix off to leave it). A round waits only while memory or swap is
# tight (the same brake as deploys prs); CPU load never stops merging. The Mac must never hang.
# What `prs run` allows still holds: autoResolve and autoMerge (prs.json) decide what a worker may do at all.
# Settings: speed.json, state: speed-state.json in the config folder. Sourced by deploys; uses CONFIG_DIR, SELF, job_on,
# job_off, job_plist, prs_report, prs_brake, prs_conf, job_lock, job_unlock (lib/x-joblock.sh), af_routine, af_engine, atomic_write, die, die_usage, json.
# x-command: speed | the speed mode for a PR backlog: parallel merges without a pause, then autofix (a deploy only after set deploy on) | deploys speed on|off|status [--json] | auto on [--threshold N]|auto off | set deploy|autofix|loadguard on|off | set threshold|workers <n> | set priority <owner/name,…>|none | focus on [--yes]|off|status | log [-n N] [--follow] [--json]

SPEED_LABEL="app.deploycenter.speed"
speed_file() { echo "$CONFIG_DIR/speed.json"; }
speed_state_file() { echo "$CONFIG_DIR/speed-state.json"; }
# shellcheck source=lib/speedfocus.sh
. "${BASH_SOURCE[0]%/*}/speedfocus.sh"
speed_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_NOW:-}" ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
# The speed journal: one JSON line per event in speed-journal/<day>.jsonl (config folder), for the app's live panel and
# `deploys speed log`. Kept 14 days. Short single-line appends, so parallel workers do not interleave.
speed_jdir() { echo "$CONFIG_DIR/speed-journal"; }
speed_jlog() {  # speed_jlog <kind> <text> [repo] [pr] [url] [result]
  local d; d="$(speed_jdir)"; mkdir -p "$d" 2>/dev/null || return 0
  jq -nc --argjson at "$(speed_now)" --arg k "$1" --arg t "${2:0:300}" --arg repo "${3:-}" --arg pr "${4:-}" --arg url "${5:-}" --arg res "${6:-}" \
    '{at: $at, kind: $k, text: $t} + (if $repo != "" then {repo: $repo} else {} end) + (if $pr != "" then {pr: ($pr | tonumber? // $pr)} else {} end)
     + (if $url != "" then {url: $url} else {} end) + (if $res != "" then {result: $res} else {} end)' \
    >> "$d/$(date -r "$(speed_now)" +%F 2>/dev/null || date -d "@$(speed_now)" +%F 2>/dev/null || date +%F).jsonl" 2>/dev/null || true
}
speed_say() { echo "speed: $*"; speed_jlog info "$*"; }
speed_jprune() { find "$(speed_jdir)" -name '*.jsonl' -mtime +14 -delete 2>/dev/null || true; }
# speed_log [-n N] [--follow] [--json] [--day YYYY-MM-DD]: the journal, oldest first.
speed_log() {
  local n=200 follow="" asjson="" day="" f
  while [ $# -gt 0 ]; do case "$1" in -n) n="${2:-}"; [ $# -lt 2 ] || shift ;; --follow|-f) follow=1 ;; --json) asjson=1 ;;
    --day) day="${2:-}"; [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die_usage "deploys speed log --day YYYY-MM-DD"; shift ;;
    *) die_usage "deploys speed log [-n N] [--follow] [--json] [--day YYYY-MM-DD]" ;; esac; shift; done
  [ "${json:-0}" != 1 ] || asjson=1   # deploys takes --json off the command line itself
  [[ "$n" =~ ^[0-9]+$ ]] || die_usage "deploys speed log -n <number>"
  f="$(speed_jdir)/${day:-$(date +%F)}.jsonl"
  [ -f "$f" ] || { [ -n "$asjson" ] || echo "speed log: nothing yet for ${day:-today} ($f)"; [ -n "$follow" ] && [ -z "$day" ] || return 0; }
  local fmt='(.at | localtime | strftime("%H:%M:%S")) + "  " + (.kind | . + "        " | .[0:8]) + (if .repo then .repo + (if .pr then "#\(.pr)" else "" end) + "  " else "" end) + .text + (if .url then "  " + .url else "" end)'
  local seen=0 total today
  [ ! -f "$f" ] || seen=$(($(wc -l < "$f")))
  if [ "$seen" -gt 0 ]; then
    if [ -n "$asjson" ]; then head -n "$seen" "$f" | tail -n "$n"; else head -n "$seen" "$f" | tail -n "$n" | jq -r "$fmt" 2>/dev/null; fi
  fi
  # Without --day: follow the journal of the day it is, polled, so midnight (and a first entry of today) is picked up.
  while [ -n "$follow" ] && [ -z "$day" ]; do
    sleep 1
    today="$(speed_jdir)/$(date +%F).jsonl"
    total=0; [ ! -f "$f" ] || total=$(($(wc -l < "$f")))
    if [ "$total" -gt "$seen" ]; then
      if [ -n "$asjson" ]; then sed -n "$((seen + 1)),${total}p" "$f"; else sed -n "$((seen + 1)),${total}p" "$f" | jq -r "$fmt" 2>/dev/null || true; fi
      seen="$total"
    fi
    [ "$today" = "$f" ] || { f="$today"; seen=0; }
  done
  [ -z "$follow" ] || if [ -n "$asjson" ]; then tail -n 0 -F "$f"; else tail -n 0 -F "$f" | jq --unbuffered -r "$fmt"; fi
}

# speed_conf: the settings with their defaults (other keys, such as focus, are kept: speed_save writes the whole of it).
speed_conf() {
  { cat "$(speed_file)" 2>/dev/null || echo '{}'; } | jq -c '(if type == "object" then . else {} end) as $f
    | $f + {on: ($f.on == true), since: ($f.since // null),
       auto: {enabled: ($f.auto.enabled == true), threshold: ($f.auto.threshold | if type == "number" and . >= 1 then floor else 50 end)},
       deploy: ($f.deploy == true), autofix: ($f.autofix != false),
       workers: ($f.workers | if type == "number" and . >= 0 then floor else 0 end), loadGuard: ($f.loadGuard == true),
       shards: ($f.shards | if type == "number" and . >= 1 then floor else 1 end),
       priority: ($f.priority | if type == "array" then [.[] | strings | select(test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))] | reduce .[] as $r ([]; if any(.[]; ascii_downcase == ($r | ascii_downcase)) then . else . + [$r] end) else [] end)}' 2>/dev/null \
    || echo '{"on":false,"since":null,"auto":{"enabled":false,"threshold":50},"deploy":false,"autofix":true,"workers":0,"loadGuard":false,"shards":1,"priority":[]}'
}
speed_save() { jq . | atomic_write "$(speed_file)" || die "Could not write $(speed_file)"; }
speed_state() { { [ -s "$(speed_state_file)" ] && jq -c 'if type == "object" then . else {} end' "$(speed_state_file)" 2>/dev/null; } || echo '{}'; }
speed_put() { speed_state | jq -c "$@" | atomic_write "$(speed_state_file)" 2>/dev/null || true; }

speed_cpus() {
  local n="${DEPLOYS_SPEED_CPUS:-}"
  [ -n "$n" ] || n="$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || echo 4)"
  case "$n" in ''|*[!0-9]*|0) n=4 ;; esac
  echo "$n"
}
# speed_load: the 1-minute load average (macOS: vm.loadavg "{ 1.2 1.4 1.6 }", Linux: /proc/loadavg).
speed_load() {
  if [ -n "${DEPLOYS_SPEED_LOAD:-}" ]; then echo "$DEPLOYS_SPEED_LOAD"; return 0; fi
  local l; l="$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1}')"
  [ -n "$l" ] || l="$(awk '{print $1}' /proc/loadavg 2>/dev/null)"
  echo "${l:-0}"
}
speed_workers() { local w; w="$(speed_conf | jq -r .workers)"; [ "$w" -gt 0 ] 2>/dev/null || w="$(speed_cpus)"; echo "$w"; }

# speed_brake: why a round waits now, or nothing. Only memory and swap (as deploys prs): merging must never stop for CPU
# load. A busy CPU only slows a round down; with the load guard on, it runs with fewer workers instead.
speed_brake() { prs_brake 2>/dev/null || true; }

# speed_backlog <report>: the pull requests a round can work on (ready, behind, conflict, queued).
speed_backlog() { jq '[.prs[]? | select(.state == "ready" or .state == "behind" or .state == "conflict" or .state == "queued")] | length' <<<"$1"; }

# speed_decide <backlog>: "active<TAB>reason" by the settings and the last state (auto keeps it on down to half the threshold).
speed_decide() {
  local c; c="$(speed_conf)"
  jq -r --argjson b "$1" --argjson st "$(speed_state)" '
    if .on then "true\ton by hand"
    elif .auto.enabled and ($b >= .auto.threshold) then "true\tauto: \($b) pull requests to work on (threshold \(.auto.threshold))"
    elif .auto.enabled and ($st.active == true) and (($st.reason // "") | startswith("auto")) and ($b * 2 >= .auto.threshold) and $b > 0
      then "true\tauto: \($b) pull requests left (off below \((.auto.threshold + 1) / 2 | floor))"
    else "false\t" + (if .auto.enabled then "auto: \($b) pull requests to work on, below the threshold \(.auto.threshold)" else "off" end) end' <<<"$c"
}

# speed_job_sync: the launchd job is there while speed or its auto mode is on, and gone otherwise.
speed_job_sync() {
  if speed_conf | jq -e '.on or .auto.enabled' >/dev/null; then
    JOB_RUN_AT_LOAD=1 job_on "$SPEED_LABEL" 300 DeployCenter-speed speed tick
  else job_off "$SPEED_LABEL" >/dev/null; fi
}

# speed_blocker: {by, pid, since} when the global lock is held by something other than the speed job (a normal pass of
# deploys prs), else nothing. That pass would make the speed job wait until it ends, possibly hours.
speed_blocker() {
  local l="$CONFIG_DIR/locks/prs" pid cmd since
  declare -F job_locked >/dev/null && job_locked "$l" || return 0
  pid="$(cat "$l/pid" 2>/dev/null)"; [[ "$pid" =~ ^[0-9]+$ ]] || return 0
  cmd="$(ps -o command= -p "$pid" 2>/dev/null)"
  case "$cmd" in *"speed tick"*|*"disk clear git-share"*|"") return 0 ;; esac  # git-share holds it too: never ended mid-repack
  # GNU first: GNU `stat -f` prints file-system lines before it fails, which broke the JSON below.
  since="$(stat -c %W "$l/pid" 2>/dev/null || stat -f %B "$l/pid" 2>/dev/null || true)"; [[ "$since" =~ ^[0-9]+$ ]] || since=0
  jq -nc --argjson p "$pid" --argjson s "${since:-0}" '{by: "prs", pid: $p, since: $s}'
}
# Whether the pass <pid> is inside a step that must not be cut off: a merge, a push or a deploy below it.
speed_in_step() {  # speed_in_step <pid>
  ps -axo pid=,ppid=,command= 2>/dev/null | awk -v root="$1" '
    { p = $1; par[p] = $2; $1 = ""; $2 = ""; cmd[p] = $0 }
    END { for (p in par) { q = par[p]; h = 0; while (q > 1 && q != root && h++ < 30) q = par[q]
            if (q == root && cmd[p] ~ /gh pr (merge|update-branch)|git .* push( |$)|git push|deploys (deploy|deploy-changed)( |$)/) f = 1 }
          exit !f }'
}

# speed_kick: start the speed job now: a normal pass that holds the lock is ended (its work is kept: what it merged is
# merged), then launchd starts a tick at once. Called by `speed on` and the app's "Start now".
speed_kick() {
  local b pid
  b="$(speed_blocker)"
  if [ -n "$b" ]; then
    pid="$(jq -r .pid <<<"$b")"
    if [ -n "${DEPLOYS_TESTING:-}" ]; then echo "speed: would end the normal pass $pid"
    else
      # Up to two minutes for the merge, push or deploy under way to finish.
      for ((_w = 0; _w < 120; _w++)); do speed_in_step "$pid" || break; sleep 1; done
      pkill -TERM -P "$pid" 2>/dev/null || true; kill -TERM "$pid" 2>/dev/null || true
      for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
      echo "speed: ended the normal pass of deploys prs that held the lock (pid $pid)."
    fi
  fi
  speed_conf | jq -e '.on or .auto.enabled' >/dev/null || { echo "speed: off, nothing to start (deploys speed on)"; return 0; }
  if [ -n "${DEPLOYS_TESTING:-}" ]; then echo "speed: would start the speed job now"; return 0; fi
  launchctl kickstart -k "gui/$(id -u)/$SPEED_LABEL" >/dev/null 2>&1 && echo "speed: the speed job starts now." \
    || echo "speed: could not start the job now; launchd starts it within 5 minutes."
}

# speed_worker <owner/name>: one repo's pass, with its own state file seeded with the attempts so far.
# owner/name@k/n: shard k of n, the conflicts whose place in the repo's list modulo n is k (speed set shards).
speed_worker() {
  local repo="${1%@*}" shard="" d sf
  [ "$1" = "$repo" ] || shard="${1##*@}"
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "speed worker: owner/name[@k/n]"
  [ -z "$shard" ] || [[ "$shard" =~ ^[0-9]+/[0-9]+$ ]] || die "speed worker: shard k/n"
  d="${DEPLOYS_SPEED_DIR:?}"; sf="$d/${repo//\//__}${shard:+.s${shard%/*}}.json"
  # Everything the passes remember (attempts, refused merges, red bases of prs check ...), without the events and the run:
  # what the worker adds is then exactly its own.
  jq -c 'del(.run, .lastRun, .running, .firstRunPending) | .events = []' "$CONFIG_DIR/prs-state.json" 2>/dev/null > "$sf" \
    || echo '{"events":[]}' > "$sf"
  cp "$sf" "$sf.seed"   # what the worker started with: only what differs from it is its own
  # DEPLOYS_SINGLE=0: the worker must not take the one agent-prs lock, or all but one worker of a round is skipped.
  DEPLOYS_PRS_REPO="$repo" DEPLOYS_PRS_SHARD="$shard" DEPLOYS_PRS_STATE_FILE="$sf" DEPLOYS_PRS_SPEED=1 DEPLOYS_SINGLE=0 bash "$SELF" prs run --yes 2>&1 | sed "s#^#[$repo${shard:+ $shard}] #"
}

# Hard limits (a hung job must never stall the round, a hung round never the tick): speed.json jobSeconds / roundSeconds,
# or DEPLOYS_SPEED_JOB_SECONDS / DEPLOYS_SPEED_ROUND_SECONDS. Waiting (load guard, clone, GitHub) counts against them.
speed_limit() {  # speed_limit job|round
  local v k=jobSeconds d=600 e="${DEPLOYS_SPEED_JOB_SECONDS:-}"
  [ "$1" != round ] || { k=roundSeconds; d=900; e="${DEPLOYS_SPEED_ROUND_SECONDS:-}"; }
  v="$e"; [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge 1 ] || v="$(jq -r --arg k "$k" '.[$k] // empty' "$(speed_file)" 2>/dev/null)"
  [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge 1 ] || v="$d"
  echo "$v"
}
# speed_job <job>: speed_worker in its own process group with a deadline. Over the limit (or when the round sets
# $DEPLOYS_SPEED_DIR/abort): the whole group is killed, the journal gets kind "error" with the pull request and the
# reason, and the round goes on with the next job.
speed_job() {
  local job="$1" repo="${1%@*}" shard="" d="${DEPLOYS_SPEED_DIR:?}" lim t=$SECONDS pid why="" pr sf
  [ "$job" = "$repo" ] || shard="${job##*@}"
  lim="$(speed_limit job)"
  sf="$d/${repo//\//__}${shard:+.s${shard%/*}}.json"
  perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' bash "$SELF" speed worker "$job" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ $((SECONDS - t)) -ge "$lim" ]; then why="job over its limit of ${lim} s"; break; fi
    if [ -e "$d/abort" ]; then why="round aborted"; break; fi
    sleep "${DEPLOYS_SPEED_POLL:-1}"
  done
  if [ -n "$why" ]; then
    pr="$(jq -r '.running.pr // empty' "$sf" 2>/dev/null)"
    kill -TERM -- "-$pid" 2>/dev/null || true; sleep 2; kill -KILL -- "-$pid" 2>/dev/null || true
    echo "[$repo${shard:+ $shard}] killed: $why after $((SECONDS - t)) s${pr:+ (PR #$pr)}"
    speed_jlog error "Job killed: $why after $((SECONDS - t)) s" "$repo" "$pr"
  fi
  wait "$pid" 2>/dev/null || true
  return 0
}

# The workers' attempts and events go into the one state file of deploys prs (the app and `deploys prs` read it).
# Sets SPEED_MERGED, SPEED_RESOLVED, SPEED_FAILED.
speed_collect() {  # speed_collect <dir of the workers' state files>
  local d="$1" f st n seed main merged=0 resolved=0 failed=0
  main="$CONFIG_DIR/prs-state.json"
  for f in "$d"/*__*.json; do
    [ -f "$f" ] || continue
    st="$(jq -c 'del(.run, .running, .firstRunPending) | .events = (.events // [])' "$f" 2>/dev/null)" || continue
    n="$(jq '[.events[] | select(.kind == "merge" and .result == "merged")] | length' <<<"$st" 2>/dev/null)"; merged=$((merged + ${n:-0}))
    n="$(jq '[.events[] | select((.kind == "resolve" or .kind == "update") and .result == "pushed")] | length' <<<"$st" 2>/dev/null)"; resolved=$((resolved + ${n:-0}))
    n="$(jq '[.events[] | select(.result == "failed")] | length' <<<"$st" 2>/dev/null)"; failed=$((failed + ${n:-0}))
    seed="$(jq -c . "$f.seed" 2>/dev/null)" || seed=""
    [ -n "$seed" ] || seed='{}'
    # Entry by entry against the seed: every worker carries the whole state, so its untouched copies must not
    # overwrite what another one changed; what it removed stays removed.
    { cat "$main" 2>/dev/null || echo '{}'; } | jq -c --slurpfile w <(printf '%s' "$st") --slurpfile s <(printf '%s' "$seed") --argjson now "$(prs_now)" "$PRS_KEEP"'$w[0] as $w | $s[0] as $s
      | (if type == "object" then . else {} end)
      | reduce ($w | del(.events, .lastRun) | to_entries[]) as $e (.;
          if ($e.value | type) == "object" and (.[$e.key] | type) == "object" then
            ($s[$e.key] // {}) as $old
            | reduce ($e.value | to_entries[]) as $x (.;
                if ($old | has($x.key)) and $old[$x.key] == $x.value then . else .[$e.key][$x.key] = $x.value end)
            | reduce (($old | keys) - ($e.value | keys))[] as $k (.; del(.[$e.key][$k]))
          elif ($s | has($e.key)) and $s[$e.key] == $e.value then .
          elif ($e.value | type) == "number" and (.[$e.key] | type) == "number" then .[$e.key] = ([.[$e.key], $e.value] | max)
          else .[$e.key] = $e.value end)
      | .events = (((.events // []) + $w.events) | sort_by(.at) | keep($now))' \
      | atomic_write "$main" 2>/dev/null || true
  done
  SPEED_MERGED=$merged SPEED_RESOLVED=$resolved SPEED_FAILED=$failed
}
# A round that is cut off still keeps what its workers did (the attempt counts) and removes its folder.
speed_abandon() { speed_put '.live = null'; [ ! -d "$1" ] || { speed_collect "$1"; rm -rf "$1"; }; }

# speed_now_json: what the running round does right now, for the app's live window and `speed status`: when it started,
# and per job (repo, shard) the pull request and step it is on, read from the workers' state files. Clones that run in
# the background are listed too. null while no round runs.
speed_now_json() {
  local live dir f job st rows="[]" clones="[]" m pid at
  live="$(speed_state | jq -c '.live // empty')"
  for m in "${PRS_CACHE:-$CONFIG_DIR/prs-cache}"/*.git.cloning; do
    [ -f "$m" ] || continue; read -r pid at < "$m" 2>/dev/null || continue
    kill -0 "$pid" 2>/dev/null || continue
    clones="$(jq -c --arg r "$(basename "$m" .git.cloning)" --argjson at "${at:-0}" '. + [{repo: $r, since: $at}]' <<<"$clones")"
  done
  if [ -z "$live" ]; then [ "$clones" = "[]" ] && echo null || jq -nc --argjson c "$clones" '{at: null, jobs: [], clones: $c}'; return; fi
  dir="$(jq -r .dir <<<"$live")"
  while IFS= read -r job; do
    [ -n "$job" ] || continue
    local repo="${job%@*}" shard=""; [ "$job" = "$repo" ] || shard="${job##*@}"
    f="$dir/${repo//\//__}${shard:+.s${shard%/*}}.json"
    st="$( { [ -f "$f" ] && jq -c '.running // null' "$f" 2>/dev/null; } || echo null)"
    rows="$(jq -c --arg r "$repo" --arg s "$shard" --argjson run "${st:-null}" --argjson started "$([ -f "$f" ] && echo true || echo false)" \
      '. + [{repo: $r, shard: (if $s == "" then null else $s end), started: $started,
             pr: ($run.pr // null), since: ($run.at // null), step: ($run.step // null), stepAt: ($run.stepAt // $run.at // null)}]' <<<"$rows")"
  done < <(jq -r '.jobs[]' <<<"$live")
  jq -nc --argjson l "$live" --argjson j "$rows" --argjson c "$clones" '{at: $l.at, jobs: $j, clones: $c}'
}

# speed_round: one round. Prints a summary line; returns 0 when it did something, 1 when there was nothing to do or it waited.
# speed_jobs <report> <shards> <workers> <priority JSON array> <boost 0|1>: the round's jobs in the order xargs starts them,
# one line each: owner/name, or owner/name@k/n for shard k of n. Priority repos first (in the list's order, case ignored),
# then the rest, oldest pull request first. With boost, workers left over after one per repo are shared out among the
# priority repos that have more than one conflict (never more shards than conflicts).
speed_jobs() {
  jq -r --argjson n "$2" --argjson w "$3" --argjson p "$4" --argjson b "$5" '
    ($p | map(ascii_downcase)) as $pl
    | [.prs[]? | select(.state == "ready" or .state == "behind" or .state == "conflict" or .state == "queued" or .state == "draft")]
    | [group_by(.repo)[] | .[0].repo as $r
       | {repo: $r, age: (map(.createdAt // .updatedAt // "9999") | min), prio: (($pl | index($r | ascii_downcase)) // 9999),
          c: (map(select(.state == "conflict")) | length)}]
    | length as $repos
    | ([.[] | select(.prio < 9999 and .c > 1)] | length) as $pc
    | (if $b == 1 and $pc > 0 and $w > $repos then ((($w - $repos) / $pc) | floor) + 1 else 1 end) as $extra
    | sort_by([.prio, .age])[]
    | ([.c, (if .prio < 9999 then ([$n, $extra] | max) else $n end)] | min) as $k
    | if $k <= 1 then .repo else range(0; $k) as $i | "\(.repo)@\($i)/\($k)" end' <<<"$1"
}

speed_backoff() { local n="$1" w=30; while [ "$n" -gt 1 ] && [ "$w" -lt 600 ]; do w=$((w * 2)); n=$((n - 1)); done; [ "$w" -le 600 ] || w=600; echo "$w"; }

speed_round() {
  local now report backlog dec active reason brake d repos w merged=0 resolved=0 failed=0 t0
  now="$(speed_now)"; t0=$SECONDS
  local until_; until_="$(speed_state | jq -r '.ghUntil // 0')"
  if [ "${until_%.*}" -gt "$now" ] 2>/dev/null; then speed_put '.outcome = "error"'; return 1; fi
  speed_put 'if .outcome == "hung" then .outcome = null else . end'
  report="$(prs_report)"
  if jq -e '.errors | length > 0' <<<"$report" >/dev/null; then
    speed_put --arg e "$(jq -r '.errors[0].error' <<<"$report" | head -1)" --argjson now "$now" '.at = $now | .error = $e | .outcome = "error"'
    local ge n; ge="$(jq -r '.errors[0].error' <<<"$report" | head -1)"
    n="$(speed_state | jq -r '(.ghFails // 0) + 1')"
    # Backoff: 30 s, 60 s, 120 s ... up to 10 minutes; one journal line per failure streak step, not per try.
    speed_put --argjson n "$n" --argjson now "$now" --argjson w "$(speed_backoff "$n")" '.ghFails = $n | .ghUntil = ($now + $w) | .warning = {kind: "github", since: (.warning.since // $now), tries: $n}'
    speed_say "GitHub was not read: $ge (try $n, next in $(speed_backoff "$n") s)"; return 1
  fi
  speed_put '.ghFails = 0 | .ghUntil = null | .warning = null'
  backlog="$(speed_backlog "$report")"
  dec="$(speed_decide "$backlog")"; active="${dec%%$'\t'*}"; reason="${dec#*$'\t'}"
  speed_put --argjson now "$now" --argjson a "$active" --arg r "$reason" --argjson b "$backlog" --argjson load "$(speed_load)" --argjson cpus "$(speed_cpus)" '
    (if $a and (.active != true) then .since = $now elif ($a | not) then .since = null else . end)
    | .active = $a | .reason = $r | .backlog = $b | .at = $now | .error = null | .load = {avg: $load, cpus: $cpus, percent: (($load / $cpus * 100) | floor)}'
  if [ "$active" != true ]; then speed_put '.outcome = "inactive"'; speed_say "$reason"; return 1; fi
  # The load guard (lib/loadguard.sh): while perf says RED the round goes on with fewer workers and without the load
  # brake (what is left here is light); memory and swap still stop it.
  local lg=full; ! declare -F lg_check >/dev/null || lg="$(lg_check)"
  if [ "$lg" = throttled ]; then brake="$(prs_brake 2>/dev/null || true)"; else brake="$(speed_brake)"; fi
  speed_put --arg g "$lg" '.loadGuard = $g'
  speed_put --arg b "$brake" '.brake = (if $b == "" then null else $b end) | .outcome = (if $b == "" then .outcome else "brake" end)'
  if [ -n "$brake" ]; then speed_say "waiting, the Mac is busy ($brake)"; return 1; fi
  repos="$(jq -r '[.prs[]? | select(.state == "ready" or .state == "behind" or .state == "conflict" or .state == "queued" or .state == "draft") | .repo] | unique | .[]' <<<"$report")"
  if [ -z "$repos" ]; then speed_put '.outcome = "nothing"'; speed_summary "the backlog is empty" "$backlog"; speed_say "nothing to merge or bring up to date"; return 1; fi
  d="$(mktemp -d)"; printf '%s' "$report" > "$d/report.json"
  trap_fn speed_abandon "$d"
  w="$(speed_workers)"
  local off=""; if [ "$lg" = throttled ]; then off=1; reason="$reason; load guard: $(lg_workers "$w") of $w workers, heavy work to the cloud or paused"; w="$(lg_workers "$w")"; fi
  # Shards (speed set shards n): a repo with several conflicts gets up to n workers, each on its share of the conflicts;
  # shard 0 also merges. Not while the load guard has stepped back.
  # Priority (speed set priority): those repos first, in their order; with the load guard not stepped back, workers left
  # over after one per repo go to the priority repos' conflicts as extra shards.
  local sh jobs prio; sh="$(speed_conf | jq -r .shards)"; [ -z "$off" ] || sh=1; prio="$(speed_conf | jq -c .priority)"
  jobs="$(speed_jobs "$report" "$sh" "$w" "$prio" "$([ -z "$off" ] && echo 1 || echo 0)")"
  speed_say "$backlog pull requests in $(printf '%s\n' "$repos" | wc -l | tr -d ' ') repos, $(printf '%s\n' "$jobs" | wc -l | tr -d ' ') jobs, $w workers ($reason)$(jq -r 'if length > 0 then "; first: " + join(", ") else "" end' <<<"$prio")"
  speed_put --arg d "$d" --argjson now "$now" --arg j "$jobs" '.live = {dir: $d, at: $now, jobs: ($j | split("\n") | map(select(. != "")))}'
  local xp rl hung=""; rl="$(speed_limit round)"
  printf '%s\n' "$jobs" | DEPLOYS_SPEED_DIR="$d" DEPLOYS_PRS_REPORT="$d/report.json" DEPLOYS_PRS_OFFLOAD="$off" xargs -P "$w" -n 1 bash "$SELF" speed job &
  xp=$!
  while kill -0 "$xp" 2>/dev/null; do
    if [ $((SECONDS - t0)) -ge "$rl" ]; then
      hung=1; : > "$d/abort"
      for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$xp" 2>/dev/null || break; sleep 1; done
      kill -TERM "$xp" 2>/dev/null || true; break
    fi
    sleep "${DEPLOYS_SPEED_POLL:-1}"
  done
  wait "$xp" 2>/dev/null || true
  speed_collect "$d"
  if [ -n "$hung" ]; then
    speed_put --argjson now "$now" --argjson s "$((SECONDS - t0))" '.outcome = "hung" | .hung = {at: $now, seconds: $s}'
    speed_jlog error "Runde hing, abgebrochen (round hung, aborted) after $((SECONDS - t0)) s; next round starts at once"
    echo "speed: round hung, aborted after $((SECONDS - t0)) s"
  else speed_put '.hung = null'; fi
  speed_put '.live = null'
  merged="$SPEED_MERGED" resolved="$SPEED_RESOLVED" failed="$SPEED_FAILED"
  rm -rf "$d"
  speed_put --argjson now "$now" --argjson m "$merged" --argjson r "$resolved" --argjson fl "$failed" --argjson s "$((SECONDS - t0))" --argjson w "$w" '
    .round = {at: $now, seconds: $s, merged: $m, resolved: $r, failed: $fl, workers: $w}
    | .outcome = (if .outcome == "hung" then "hung" elif $m + $r > 0 then "worked" else "nothing" end)
    | .merges = (((.merges // []) + [range(0; $m) | $now]) | map(select(. >= $now - 3600)))'
  speed_say "round done in $((SECONDS - t0)) s: $merged merged, $resolved brought up to date, $failed failed"
  speed_put --argjson m "$merged" '.tally.merged = ((.tally.merged // 0) + $m)'
  [ "$merged" -gt 0 ] && speed_after "$now"
  [ $((merged + resolved)) -gt 0 ]
}

# speed_summary <why> <left>: one notification with what speed mode did since the last one (merged, deploys started,
# still open), when the backlog is worked off or the mode is switched off. Nothing merged and nothing started: silent.
speed_summary() {
  local m d msg
  m="$(speed_state | jq -r '.tally.merged // 0')"; d="$(speed_state | jq -r '.tally.deploys // 0')"
  [ $(( ${m:-0} + ${d:-0} )) -gt 0 ] || return 0
  if declare -F disk_de >/dev/null && disk_de; then msg="Speed: $m gemergt, $d Deploys gestartet, $2 noch offen."
  else msg="Speed mode, $1: $m merged, $d deploys started, $2 still open."; fi
  speed_put '.tally = null'
  speed_jlog info "$msg"
  af_notify "$msg" >/dev/null 2>&1 || true
}

# speed_switched_off: `deploys speed off` ran since the round began (the next round writes its own reason).
speed_switched_off() { [ "$(speed_state | jq -r '.reason // ""' 2>/dev/null)" = off ]; }

# speed_after <now>: what follows a round that merged something: live (deploy) and autofix, each when its setting is on.
speed_after() {
  local c out n err; c="$(speed_conf)"
  # `speed off` during the round: it said nothing is deployed any more.
  ! speed_switched_off || return 0
  if jq -e .deploy <<<"$c" >/dev/null; then
    speed_put --argjson now "$1" '.deploying = {at: $now}'
    # --json: the count comes from the records, not from parsing "N started" out of the text.
    err="$(mktemp)"; out="$(bash "$SELF" deploy-changed --yes --skip-failed --json 2>"$err")"
    jq -e 'type == "array"' <<<"$out" >/dev/null 2>&1 || out='[]'
    { jq -r '.[] | "\(.platform)/\(.name) \(.action)" + (if .reason then ": \(.reason)" else "" end) + (if .url then " -> \(.url)" else "" end)' <<<"$out"
      grep -v '^[[:space:]]*$' "$err" 2>/dev/null; } | tail -n 40 | while IFS= read -r l; do echo "[deploy] $l"; speed_jlog deploy "$l"; done
    rm -f "$err"
    n="$(jq '[.[] | select(.action == "started")] | length' <<<"$out")"
    speed_put --argjson now "$1" --argjson n "${n:-0}" '.tally.deploys = ((.tally.deploys // 0) + $n) | .deploying = null | .deploys = (((.deploys // []) + [range(0; $n) | $now]) | map(select(. >= $now - 3600)))'
  fi
  if ! speed_switched_off && jq -e .autofix <<<"$c" >/dev/null && { [ "$(af_engine 2>/dev/null)" = local ] || [ -n "$(af_routine 2>/dev/null)" ]; }; then
    DEPLOYS_AUTOFIX_PER_DAY=0 DEPLOYS_AUTOFIX_PER_PROJECT=0 bash "$SELF" autofix 2>&1 | while IFS= read -r l; do echo "[autofix] $l"; case "$l" in *[![:space:]]*) speed_jlog autofix "$l" ;; esac; done
  fi
}

# speed_tick [--once]: rounds while speed is active, at most DEPLOYS_SPEED_MAX seconds (launchd starts the next stretch);
# a round with nothing to do waits 30 s. It holds the global lock of deploys prs the whole time.
speed_tick() {
  local once="" lock t0=$SECONDS max="${DEPLOYS_SPEED_MAX:-3000}" rc w
  [ "${1:-}" != --once ] || once=1
  speed_conf | jq -e '.on or .auto.enabled' >/dev/null || { echo "speed: off"; return 0; }
  command -v gh >/dev/null 2>&1 || die "deploys speed needs the GitHub CLI (gh), logged in: gh auth login"
  require_write "speed tick"
  mkdir -p "$CONFIG_DIR/locks"; lock="$CONFIG_DIR/locks/prs"
  job_lock "$lock" || { echo "speed: a pass of deploys prs is running; the next tick tries again."; return 0; }
  trap_fn job_unlock "$lock"
  speed_jprune
  while :; do
    touch "$lock" 2>/dev/null || true
    speed_focus_step               # focus on: close Claude first (lib/speedfocus.sh)
    rc=0; speed_round || rc=$?
    speed_focus_after              # focus: start it again once the backlog is worked off
    [ -z "$once" ] || break
    [ $((SECONDS - t0)) -lt "$max" ] || break
    speed_conf | jq -e '.on or .auto.enabled' >/dev/null || break
    # Auto mode below its threshold: this stretch ends; launchd asks again in 5 minutes.
    [ "$(speed_state | jq -r '.active // false')" = true ] || break
    if [ "$rc" != 0 ]; then
      w="$(speed_state | jq -r '(.ghUntil // 0) - '"$(speed_now)"' | if . > 0 then . else 0 end')"
      [ "${w:-0}" -gt 0 ] 2>/dev/null || w="${DEPLOYS_SPEED_IDLE:-30}"
      [ "$w" -le 30 ] || [ "$w" -le $((max - (SECONDS - t0))) ] || break
      sleep "$w"
    fi
  done
  return 0
}

# speed_status_json: settings, state and throughput for the app (merges per minute over the last 10 minutes).
speed_status_json() {
  local now sch=false; now="$(speed_now)"
  [ -f "$(job_plist "$SPEED_LABEL")" ] && sch=true
  local blk; blk="$(speed_blocker)"; [ -n "$blk" ] || blk=null
  jq -n --argjson nowr "$(speed_now_json)" --argjson blk "$blk" --argjson c "$(speed_conf)" --argjson s "$(speed_state)" --argjson now "$now" --argjson sch "$sch" --argjson w "$(speed_workers)" \
    --argjson lg "$(declare -F lg_status_json >/dev/null && lg_status_json || echo '{"on":false,"throttled":false}')" '
    $c + {blocked: $blk, loadGuard: $lg, scheduled: $sch, workers: $w, active: ($s.active == true), reason: ($s.reason // (if $c.on then "on by hand" else "off" end)),
      activeSince: ($s.since // null), backlog: ($s.backlog // null), brake: ($s.brake // null), load: ($s.load // null),
      mergesPerMinute: ((([$s.merges[]? | select(. >= $now - 600)] | length) / 10 * 10 | floor) / 10),
      mergedLastHour: ([$s.merges[]? | select(. >= $now - 3600)] | length),
      deploysLastHour: ([$s.deploys[]? | select(. >= $now - 3600)] | length),
      deploying: ($s.deploying != null), lastRound: ($s.round // null), error: ($s.error // null), outcome: ($s.outcome // null), hung: ($s.hung // null), warning: ($s.warning // null), now: $nowr,
      focus: ($s.focus // {} | {active: (.wanted == true), phase: (.phase // null), since: (.since // null), waitingFor: (.waitingFor // null),
              closed: [.closed[]? | if .kind == "app" then .name else "session \(.pid)" end], endedSessions: (.endedSessions // null),
              last: (.last // null)})}'
}

x_speed_main() {
  local c
  case "${1:-status}" in
    on)
      require_write "speed on"
      speed_conf | jq --argjson now "$(speed_now)" '.on = true | .since = $now' | speed_save
      speed_job_sync
      speed_kick >/dev/null 2>&1 || true
      speed_jlog info "speed mode switched on (by $(ps -o comm= -p $PPID 2>/dev/null | sed "s|.*/||" || echo "?"))"
      echo "Speed mode is on: pull requests are merged in parallel rounds without a pause ($(speed_workers) workers)$(speed_conf | jq -r 'if .deploy then ", then deploy-changed --yes --skip-failed" else "" end + if .autofix then ", then autofix without caps" else "" end'). Off: deploys speed off"
      prs_conf | jq -e '.autoMerge or .autoResolve' >/dev/null || echo "Note: resolving and merging are off in deploys prs, so a round does nothing yet (deploys prs set autoMerge on)." ;;
    off)
      speed_jlog info "speed mode switched off (by $(ps -o comm= -p $PPID 2>/dev/null | sed "s|.*/||" || echo "?"))"
      speed_conf | jq '.on = false | .since = null' | speed_save
      speed_job_sync
      speed_summary "switched off" "$(speed_state | jq -r '.backlog // 0')"
      speed_put '.active = false | .since = null | .reason = "off"'
      ! sf_wanted || sf_restore "speed mode turned off"
      echo "Speed mode is off$(speed_conf | jq -r 'if .auto.enabled then " (auto mode stays on: it turns on again at \(.auto.threshold) pull requests)" else "" end'). Nothing is deployed by it any more." ;;
    auto)
      case "${2:-}" in
        on) local th="" u="deploys speed auto on [--threshold <pull requests, 1 or more>]"
            if [ $# -gt 2 ]; then
              [ $# = 4 ] && [ "$3" = --threshold ] && [[ "$4" =~ ^[0-9]{1,5}$ ]] && [ "$((10#$4))" -ge 1 ] || die_usage "$u"
              th="$((10#$4))"
            fi
            require_write "speed auto"
            speed_conf | jq --arg t "$th" '.auto.enabled = true | (if $t != "" then .auto.threshold = ($t | tonumber) else . end)' | speed_save
            speed_job_sync
            echo "Speed mode turns on by itself at $(speed_conf | jq -r .auto.threshold) pull requests to work on, and off again below half of that (checked every 5 minutes)." ;;
        off) speed_conf | jq '.auto.enabled = false' | speed_save; speed_job_sync; echo "Speed mode no longer turns on by itself." ;;
        *) die_usage "deploys speed auto on [--threshold N] | auto off" ;;
      esac ;;
    set)
      case "${2:-}" in
        deploy|autofix)
          case "${3:-}" in on) c=true ;; off) c=false ;; *) die_usage "deploys speed set $2 on|off" ;; esac
          speed_conf | jq --arg k "$2" --argjson v "$c" '.[$k] = $v' | speed_save
          echo "speed: $2 after a round is $3." ;;
        loadguard)
          case "${3:-}" in on) c=true ;; off) c=false ;; *) die_usage "deploys speed set loadguard on|off" ;; esac
          speed_conf | jq --argjson v "$c" '.loadGuard = $v' | speed_save
          if [ "$c" = true ]; then echo "Load guard on: while deploys perf says RED or memory gets tight, a quarter of the speed workers run, conflicts go to the Claude routine (prs set cloudResolve) or wait, local checks wait; full power again when the Mac has room."
          else echo "Load guard off."; ! declare -F lg_check >/dev/null || lg_check >/dev/null 2>&1 || true; fi ;;
        threshold)
          [[ "${3:-}" =~ ^[0-9]{1,5}$ ]] && [ "$((10#$3))" -ge 1 ] || die_usage "deploys speed set threshold <pull requests, 1 or more>"
          speed_conf | jq --argjson v "$((10#$3))" '.auto.threshold = $v' | speed_save
          echo "speed: the auto mode's threshold is $((10#$3)) pull requests$(speed_conf | jq -r 'if .auto.enabled then "" else " (auto mode is off: deploys speed auto on)" end')." ;;
        shards)
          [[ "${3:-}" =~ ^[0-9]{1,2}$ ]] && [ "$((10#$3))" -ge 1 ] || die_usage "deploys speed set shards <n> (1 = one worker per repo, the default)"
          speed_conf | jq --argjson v "$((10#$3))" '.shards = $v' | speed_save
          echo "speed: up to $((10#$3)) workers per repo for its conflicts." ;;
        workers)
          [[ "${3:-}" =~ ^[0-9]{1,3}$ ]] || die_usage "deploys speed set workers <n> (0 = one per CPU core)"
          speed_conf | jq --argjson v "$((10#$3))" '.workers = $v' | speed_save
          echo "speed: $(speed_workers) workers." ;;
        priority)
          # set priority a/b,c/d (also spaces); none or an empty list clears it. Order = order of the list.
          shift 2; local list="${*:-}"; list="${list//,/ }"
          case "$list" in none|clear|off|"") list="" ;; esac
          local r arr='[]'
          for r in $list; do
            [[ "$r" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "deploys speed set priority <owner/name,…> | none   ($r is not owner/name)"
            arr="$(jq -c --arg r "$r" '. + [$r]' <<<"$arr")"
          done
          speed_conf | jq --argjson v "$arr" '.priority = $v' | speed_save
          speed_conf | jq -r 'if (.priority | length) > 0 then "speed: these repos first: " + (.priority | join(", ")) + "." else "speed: no priority, oldest pull request first." end' ;;
        *) die_usage "deploys speed set deploy|autofix|loadguard on|off | set threshold <n> | set workers <n> | set shards <n> | set priority <owner/name,…>|none" ;;
      esac ;;
    deploy-now)
      # What is merged and not live goes out now, without waiting for a round that merges something.
      case "${2:-}" in
        --yes) bash "$SELF" deploy-changed --yes --skip-failed ;;
        "") bash "$SELF" deploy-changed --skip-failed; echo "Nothing was started. To start: deploys speed deploy-now --yes" ;;
        *) die_usage "deploys speed deploy-now [--yes]" ;;
      esac ;;
    log) shift; speed_log "$@" ;;
    kick|start) speed_kick ;;
    job) shift; speed_job "$@" ;;
    tick) shift; speed_tick "$@" ;;
    focus) shift; speed_focus_main "$@" ;;
    focus-step) speed_focus_step ;;      # the job's steps alone (tests/x/speed-focus.sh)
    focus-after) speed_focus_after ;;
    worker) speed_worker "${2:-}" ;;
    jobs)   # the order a round would start its jobs in, for a report on stdin (tests): speed jobs [workers] [boost 0|1]
      local rep; rep="$(cat)"; speed_jobs "$rep" "$(speed_conf | jq -r .shards)" "${2:-$(speed_workers)}" "$(speed_conf | jq -c .priority)" "${3:-1}" ;;
    status|--json)
      if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ] || [ "${2:-}" = --json ]; then speed_status_json; return 0; fi
      speed_status_json | jq -r '
        "speed mode: \(if .active then "ACTIVE" else "off" end) (\(.reason))",
        "  by hand: \(if .on then "on" else "off" end); auto: \(if .auto.enabled then "on at \(.auto.threshold) pull requests" else "off" end); workers: \(.workers), per repo: \(.shards // 1)",
        (if (.priority // []) | length > 0 then "  first: \(.priority | join(", "))" else empty end),
        "  after a round: deploy \(if .deploy then "on" else "off" end), autofix \(if .autofix then "on" else "off" end)",
        (if .backlog != null then "  backlog: \(.backlog) pull requests" else empty end),
        "  throughput: \(.mergesPerMinute) merges/min, \(.mergedLastHour) merged and \(.deploysLastHour) deploys started in the last hour\(if .deploying then ", deploying now" else "" end)",
        (if .load then "  load: \(.load.percent) % of \(.load.cpus) cores" else empty end),
        (if .brake then "  waiting: \(.brake)" else empty end),
        (if .blocked then "  BLOCKED: a normal pass of deploys prs holds the lock (pid \(.blocked.pid)); deploys speed kick starts the speed job now" else empty end),
        (if .loadGuard.on then "  load guard: \(if .loadGuard.throttled then "STEPPED BACK (\(.loadGuard.reasons | join("; ")))" else "on, full power" end)" else empty end),
        (if .focus.active then "  focus: Claude closed until the backlog is worked off (\(.focus.phase // "pending"))" else empty end),
        (now | floor) as $t | def ago($x): if $x == null then "?" else "\((($t - $x) / 60) | floor) min" end;
        (if .now.at != null then "  now: round running for \(ago(.now.at))" else empty end),
        (.now.jobs[]? | "    \(.repo)\(if .shard then " " + .shard else "" end): \(if .pr then "#\(.pr) \(.step // "starting") (\(ago(.stepAt)))\(if .stepAt != null and ($t - .stepAt) > 1200 then "  STUCK?" else "" end)" elif .started then "between pull requests or done" else "waiting for a worker" end)"),
        (.now.clones[]? | "    background clone: \(.repo) (\(ago(.since)))")' ;;
    *) die_usage "Usage: deploys speed on|off|status [--json] | deploy-now [--yes] | auto on [--threshold N]|auto off | set deploy|autofix on|off | set threshold <n> | set workers <n> | set shards <n> | set priority <owner/name,…>|none | focus on [--yes]|off|status [--json]|apps <A,B>" ;;
  esac
}

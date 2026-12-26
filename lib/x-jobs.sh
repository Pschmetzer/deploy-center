# shellcheck shell=bash
# lib/x-jobs.sh — `deploys jobs`: every background job of Deploy Center in one list, each with its switch.
#
#   deploys jobs [--json]               every job: on or off, what it does, whether it can deploy or merge
#   deploys jobs <name> on|off          the same as the job's own command (deploys schedule every 1h, deploys guard schedule on ...)
#
# Nothing here knows how a job is installed: `on` and `off` run the job's own command, so its checks, questions and
# defaults stay where they are (perf and disk need --yes there; jobs passes it, because naming the job and "on" is the
# explicit choice). All jobs but opus-saver are off until someone turns them on. The app's Settings read `deploys jobs --json`.
# Sourced by deploys; uses SELF, CONFIG_DIR, job_plist, die, die_usage, json, table.
# x-command: jobs | every background job with its on/off switch (auto-deploy, PRs, autofix, guard, nightly ...) | deploys jobs [--json] | <name> on|off

# One row per job: name|launchd label (or "cfg:<file>:<key>" for a switch the perf agent reads)|can deploy (d) or merge (m)|
# the words of `on`|the words of `off`|what it does. The words are split on spaces.
jobs_rows() {
  cat <<'ROWS'
deploy-every|app.deploycenter.every|d|schedule every 1h|schedule every off|deploy-changed --yes every 15 min to 24 h (deploys schedule every)
deploy-daily|app.deploycenter.daily|d|schedule daily 09:00|schedule off|deploy-changed --yes once a day (deploys schedule daily)
prepare|app.deploycenter.prepare|d|prepare on|prepare off|gets a deploy ready every morning; starts it only when set up with --yes
autoship|app.deploycenter.autoship|d|autoship on|autoship off|deploys the projects and commit patterns set in autoship.json
speed|app.deploycenter.speed|d|speed on|speed off|the speed mode: parallel PR rounds without a pause, then autofix; deploys only with speed set deploy on (deploys speed)
todo-auto|app.deploycenter.todo-auto|d|todo auto on|todo auto off|Claude works through your open points every 10 minutes; merges or deploys only where your CLAUDE.md allows
loadguard|cfg:speed.json:loadGuard||speed set loadguard on|speed set loadguard off|steps back while deploys perf says RED: fewer speed workers, conflicts and checks to the cloud or paused
prs|app.deploycenter.prs|m|prs schedule on|prs schedule off|resolves conflicts and merges your pull requests every 5 minutes (as prs.json allows)
prs-cloud|cfg:prs.json:cloudResolve||prs set cloudResolve on|prs set cloudResolve off|conflicts deploys prs cannot resolve on this Mac go to your Claude routine, which merges the base and pushes
autofix|app.deploycenter.autofix||autofix schedule on|autofix schedule off|hands failed builds to your Claude routine, which opens a fix pull request
autofix-persist|cfg:autofix-persist.json:on||autofix persist on|autofix persist off|autofix hands a build over again while no fix pull request came in 90 minutes, until it is green
tasks|app.deploycenter.tasks||tasks schedule on|tasks schedule off|sends your scheduled prompts to a Claude routine
live-errors|app.deploycenter.live-errors||live-errors schedule on|live-errors schedule off|reads the live logs every 15 minutes and lists the errors
live-errors-fix|app.deploycenter.live-errors-fix||live-errors fix on|live-errors fix off|hands open live errors to a Claude bug scan every hour, which opens a pull request
site-walk|app.deploycenter.site-walk||site-walk schedule on|site-walk schedule off|opens every page of the live sites once a day and lists what is broken
guard|app.deploycenter.guard||guard schedule on|guard schedule off|checks every 30 minutes that auto-deploy stays off on the hosts
nightly|app.deploycenter.nightly||nightly schedule on|nightly schedule off|the security check and bug scan on every repo, every night
morning|app.deploycenter.morning||morning schedule on|morning schedule off|the morning report: what was deployed, failed and merged overnight
evening|app.deploycenter.evening||evening schedule on|evening schedule off|the evening report at 20:00: PRs merged per owner, live, failed, fixed by autofix, still open
codex|app.deploycenter.codex||codex schedule on|codex schedule off|OpenAI Codex reads the new commits of each repo every morning and lists bugs (read-only)
repos|com.deploycenter.repos||repos schedule on|repos schedule off|keeps the checkouts on top of origin/main every 30 minutes
repos-clean|com.deploycenter.repos-clean||repos clean schedule on|repos clean schedule off|removes merged worktrees and branches once a week
rescue|com.deploycenter.rescue||repos rescue schedule on|repos rescue schedule off|rescues left-behind work to draft pull requests every hour
clean|com.deploycenter.clean||clean schedule on|clean schedule off|deletes build folders in old worktrees at 04:30 when the disk is low
cloud-move|cfg:desktop-sessions.json:cloudMove||cloud-move on|cloud-move off|asks sessions that need nothing of this Mac to continue in the cloud (perf agent)
opus-saver|cfg:desktop-sessions.json:opusSaver||opus-saver on|opus-saver off|asks Opus sessions to use Sonnet while the week's usage runs ahead; on by default (perf agent)
claude-auto|cfg:claude.json:auto||prs claude auto on|prs claude auto off|switches to the Claude account with room whose week resets soonest (perf agent)
idle-archive|cfg:desktop-sessions.json:idleArchive||idle-archive on|idle-archive off|ends Claude sessions that only wait and queues them for archiving (perf agent)
clean-worktrees|cfg:clean.json:worktrees||clean schedule worktrees on|clean schedule worktrees off|removes merged worktrees without changes, every few hours (perf agent)
perf|app.deploycenter.perf||perf install --yes|perf uninstall|the perf agent: Mac status every minute, notifications, cleanup report
disk|cfg:disk.json:auto||disk schedule on --yes|disk schedule off|the perf agent frees caches that come back when the disk is low
disk-daily|cfg:disk.json:autoAll||disk auto-all on|disk auto-all off|the perf agent also clears old Claude things once a day (with backups)
wake|app.deploycenter.wake||desktop-sessions wake on|desktop-sessions wake off|every 10 minutes: leaves a "weiter" for stopped Claude sessions once their limit reset; does not start them
env-diff|cfg:env-diff.json:warn||env-diff warn on|env-diff warn off|before a deploy, preview, plan and the app name projects whose production and preview variable names differ
warn-archive|cfg:desktop-sessions.json:warnAutoArchive||desktop-sessions warn on|desktop-sessions warn off|one notification per Claude account whose auto-archive after a PR merge is off
settings-backup|app.deploycenter.settings-backup||settings backup schedule on|settings backup schedule off|backs up the settings once a day
dispatch|app.deploycenter.dispatch||dispatch schedule on|dispatch schedule off|hands out backlog items to new Claude sessions every 10 minutes when there is room
night-queue|app.deploycenter.nightqueue||night-queue schedule on|night-queue schedule off|runs the queued tasks in the night window, at full load
logins-watch|app.deploycenter.logins||logins schedule on|logins schedule off|checks every 4 hours that your sign-ins still work and warns before one runs out
balances-watch|app.deploycenter.balances||balances schedule on|balances schedule off|reads the credit of your accounts every hour and warns when one runs low
local-apps|app.deploycenter.local-apps||local-apps schedule on|local-apps schedule off|builds, installs and restarts your own Mac apps after a merge (local-apps.json)
ROWS
  # The named daily deploys (schedule daily --name): one launchd job each, listed while they exist.
  jq -r '(.named // {}) | to_entries[] | (if .value.weekdays then " --weekdays" else "" end) as $w
    | "deploy-daily-\(.key)|app.deploycenter.daily.\(.key)|d|schedule daily \(.value.at) --name \(.key)\($w)\([.value.args[]? | " " + gsub("[|]"; "/")] | add // "")|schedule off --name \(.key)|deploy-changed --yes every \(if $w == "" then "day" else "weekday" end) at \(.value.at)"' \
    "$CONFIG_DIR/schedule.json" 2>/dev/null || true
}

# jobs_on <label>: true when the job is installed (and launchd has it, where there is launchd).
jobs_on() {
  case "$1" in
    cfg:*) local r="${1#cfg:}"; # opusSaver is on unless set to false; every other switch is off until set to true.
      if [ "${r#*:}" = opusSaver ]; then declare -F opussaver_on >/dev/null && opussaver_on
      else [ "$(jq -r --arg k "${r#*:}" '.[$k] // false' "$CONFIG_DIR/${r%%:*}" 2>/dev/null)" = true ]; fi ;;
    *) [ -f "$(job_plist "$1")" ] || return 1
       ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$1" >/dev/null 2>&1 ;;
  esac
}

# jobs_log <label>: "<mtime>\t<last Error: line>\t<last line>" of the job's log (all empty without one).
jobs_log() {
  local p log t="" e="" l=""
  case "$1" in cfg:*) printf '\t\t'; return 0 ;; esac
  p="$(job_plist "$1")"
  [ ! -f "$p" ] || log="$(sed -n 's|.*<key>StandardOutPath</key><string>\([^<]*\)</string>.*|\1|p' "$p" | head -n 1)"
  if [ -n "${log:-}" ] && [ -s "$log" ]; then
    t="$(stat -c %Y "$log" 2>/dev/null || stat -f %m "$log" 2>/dev/null)" || t=""
    e="$(tail -n 40 "$log" 2>/dev/null | grep '^Error:' | tail -n 1 | tr -d '\000-\010\013-\037' | tr '\t' ' ' | cut -c1-200)" || e=""
    [ -z "$e" ] || ! declare -F af_mask >/dev/null || e="$(printf '%s\n' "$e" | af_mask)"
    # What it last did: without the masker, nothing is quoted from the log.
    if declare -F af_mask >/dev/null; then
      l="$(tail -n 40 "$log" 2>/dev/null | grep '[^[:space:]]' | tail -n 1 | tr -d '\000-\010\013-\037' | tr '\t' ' ' | cut -c1-200 | af_mask)" || l=""
    fi
  fi
  printf '%s\t%s\t%s' "$t" "$e" "$l"
}

jobs_json() {
  local name label kind on off what
  while IFS='|' read -r name label kind on off what; do
    [ -n "$name" ] || continue
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$label" "$kind" "$on" "$off" "$what" \
      "$(jobs_on "$label" && echo true || echo false)" "$(jobs_log "$label")"
  done < <(jobs_rows) | jq -cRn '[inputs | split("\t") | {name:.[0], enabled:(.[6] == "true"), deploys:(.[2] == "d"), merges:(.[2] == "m"), what:.[5],
      on:("deploys " + .[3]), off:("deploys " + .[4]), label:(if (.[1] | startswith("cfg:")) then null else .[1] end),
      lastOutput:(if (.[7] // "") == "" then null else (.[7] | tonumber) end), lastError:(if (.[8] // "") == "" then null else .[8] end), lastLine:(if (.[9] // "") == "" then null else .[9] end)}]'
}

x_jobs_main() {
  case "${1:-}" in
    ""|--json|list)
      if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ] || [ "${2:-}" = --json ]; then jobs_json; return 0; fi
      local j; j="$(jobs_json)"
      jq -r --argjson now "$(date +%s)" 'def ago: if . == null then "-" else (($now - .) / 60 | floor) as $m
          | if $m < 60 then "\($m) min" elif $m < 2880 then "\($m / 60 | floor) h" else "\($m / 1440 | floor) days" end end;
        .[] | [.name, (if .enabled then "on" else "off" end), (if .deploys then "deploys" elif .merges then "merges" else "" end), (.lastOutput | ago), .what] | @tsv' <<<"$j" \
        | (printf 'JOB\tSTATE\tCAN\tLAST\tWHAT\n'; cat) | table
      jq -r '.[] | select(.enabled and .lastError != null) | "  \(.name), last error: \(.lastError)"' <<<"$j"
      echo "All are off until turned on, except opus-saver. Switch one: deploys jobs <name> on|off" ;;
    *)
      local row words
      row="$(jobs_rows | grep "^$1|" || true)"
      [ -n "$row" ] && [[ "$1" =~ ^[a-z0-9-]+$ ]] || die_usage "deploys jobs: no job \"$1\". The jobs: $(jobs_rows | cut -d'|' -f1 | paste -sd ' ' -)"
      case "${2:-}" in
        on) words="$(cut -d'|' -f4 <<<"$row")" ;;
        off) words="$(cut -d'|' -f5 <<<"$row")" ;;
        *) die_usage "Usage: deploys jobs <name> on|off" ;;
      esac
      # The words are fixed above (no user text), so splitting them on spaces is safe. A named daily deploy's `on` takes
      # its saved options one by one instead: a project name may have a space.
      local w=() a
      if [[ "$1" == deploy-daily-?* && "$2" == on ]]; then
        while IFS= read -r a; do w+=("$a"); done < <(jq -r --arg n "${1#deploy-daily-}" \
          '.named[$n] | "schedule", "daily", .at, "--name", $n, (if .weekdays then "--weekdays" else empty end), .args[]?' "$CONFIG_DIR/schedule.json")
      else read -r -a w <<<"$words"; fi
      bash "$SELF" "${w[@]}" ;;
  esac
}

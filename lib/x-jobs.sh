# shellcheck shell=bash
# lib/x-jobs.sh — `deploys jobs`: every background job of Deploy Center in one list, each with its switch.
#
#   deploys jobs [--json]               every job: on or off, what it does, whether it can deploy or merge
#   deploys jobs <name> on|off          the same as the job's own command (deploys schedule every 1h, deploys guard schedule on ...)
#
# Nothing here knows how a job is installed: `on` and `off` run the job's own command, so its checks, questions and
# defaults stay where they are (perf and disk need --yes there; jobs passes it, because naming the job and "on" is the
# explicit choice). All jobs are off until someone turns them on. The app's Settings read `deploys jobs --json`.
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
speed|app.deploycenter.speed|d|speed on|speed off|the speed mode: parallel PR rounds without a pause, then deploy and autofix (deploys speed)
loadguard|cfg:speed.json:loadGuard||speed set loadguard on|speed set loadguard off|steps back while deploys perf says RED: fewer speed workers, conflicts and checks to the cloud or paused
prs|app.deploycenter.prs|m|prs schedule on|prs schedule off|resolves conflicts and merges your pull requests every 5 minutes (as prs.json allows)
prs-cloud|cfg:prs.json:cloudResolve||prs set cloudResolve on|prs set cloudResolve off|conflicts deploys prs cannot resolve on this Mac go to your Claude routine, which merges the base and pushes
autofix|app.deploycenter.autofix||autofix schedule on|autofix schedule off|hands failed builds to your Claude routine, which opens a fix pull request
autofix-persist|cfg:autofix-persist.json:on||autofix persist on|autofix persist off|autofix hands a build over again while no fix pull request came in 90 minutes, until it is green
tasks|app.deploycenter.tasks||tasks schedule on|tasks schedule off|sends your scheduled prompts to a Claude routine
guard|app.deploycenter.guard||guard schedule on|guard schedule off|checks every 30 minutes that auto-deploy stays off on the hosts
nightly|app.deploycenter.nightly||nightly schedule on|nightly schedule off|the security check and bug scan on every repo, every night
morning|app.deploycenter.morning||morning schedule on|morning schedule off|the morning report: what was deployed, failed and merged overnight
evening|app.deploycenter.evening||evening schedule on|evening schedule off|the evening report at 20:00: PRs merged per owner, live, failed, fixed by autofix, still open
repos|com.deploycenter.repos||repos schedule on|repos schedule off|keeps the checkouts on top of origin/main every 30 minutes
repos-clean|com.deploycenter.repos-clean||repos clean schedule on|repos clean schedule off|removes merged worktrees and branches once a week
rescue|com.deploycenter.rescue||repos rescue schedule on|repos rescue schedule off|rescues left-behind work to draft pull requests every hour
clean|com.deploycenter.clean||clean schedule on|clean schedule off|deletes build folders in old worktrees at 04:30 when the disk is low
perf|app.deploycenter.perf||perf install --yes|perf uninstall|the perf agent: Mac status every minute, notifications, cleanup report
disk|cfg:disk.json:auto||disk schedule on --yes|disk schedule off|the perf agent frees caches that come back when the disk is low
disk-daily|cfg:disk.json:autoAll||disk auto-all on|disk auto-all off|the perf agent also clears old Claude things once a day (with backups)
wake|app.deploycenter.wake||desktop-sessions wake on|desktop-sessions wake off|every 10 minutes: a "weiter" for stopped Claude sessions once their limit reset (never one you stopped)
env-diff|cfg:env-diff.json:warn||env-diff warn on|env-diff warn off|before a deploy, preview, plan and the app name projects whose production and preview variable names differ
warn-archive|cfg:desktop-sessions.json:warnAutoArchive||desktop-sessions warn on|desktop-sessions warn off|one notification per Claude account whose auto-archive after a PR merge is off
settings-backup|app.deploycenter.settings-backup||settings backup schedule on|settings backup schedule off|backs up the settings once a day
ROWS
}

# jobs_on <label>: true when the job is installed (and launchd has it, where there is launchd).
jobs_on() {
  case "$1" in
    cfg:*) local r="${1#cfg:}"; [ "$(jq -r --arg k "${r#*:}" '.[$k] // false' "$CONFIG_DIR/${r%%:*}" 2>/dev/null)" = true ] ;;
    *) [ -f "$(job_plist "$1")" ] || return 1
       ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$1" >/dev/null 2>&1 ;;
  esac
}

jobs_json() {
  local name label kind on off what out=""
  while IFS='|' read -r name label kind on off what; do
    [ -n "$name" ] || continue
    out="$out$(jq -nc --arg n "$name" --arg l "$label" --arg k "$kind" --arg on "$on" --arg off "$off" --arg w "$what" \
      --argjson e "$(jobs_on "$label" && echo true || echo false)" \
      '{name:$n, enabled:$e, deploys:($k == "d"), merges:($k == "m"), what:$w, on:("deploys " + $on), off:("deploys " + $off),
        label:(if ($l | startswith("cfg:")) then null else $l end)}')"$'\n'
  done < <(jobs_rows)
  printf '%s' "$out" | jq -sc .
}

x_jobs_main() {
  case "${1:-}" in
    ""|--json|list)
      if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ] || [ "${2:-}" = --json ]; then jobs_json; return 0; fi
      jobs_json | jq -r '.[] | [.name, (if .enabled then "on" else "off" end), (if .deploys then "deploys" elif .merges then "merges" else "" end), .what] | @tsv' \
        | (printf 'JOB\tSTATE\tCAN\tWHAT\n'; cat) | table
      echo "All are off until turned on. Switch one: deploys jobs <name> on|off" ;;
    *)
      local row words
      row="$(jobs_rows | grep "^$1|" || true)"
      [ -n "$row" ] && [[ "$1" =~ ^[a-z-]+$ ]] || die "deploys jobs: no job \"$1\". The jobs: $(jobs_rows | cut -d'|' -f1 | paste -sd ' ' -)"
      case "${2:-}" in
        on) words="$(cut -d'|' -f4 <<<"$row")" ;;
        off) words="$(cut -d'|' -f5 <<<"$row")" ;;
        *) die_usage "Usage: deploys jobs <name> on|off" ;;
      esac
      # The words are fixed above (no user text), so splitting them on spaces is safe.
      local w=(); read -r -a w <<<"$words"
      bash "$SELF" "${w[@]}" ;;
  esac
}

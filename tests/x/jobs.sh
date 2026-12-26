#!/bin/bash
# deploys jobs (lib/x-jobs.sh), deploys schedule every (lib/schedule.sh) and deploys autofix schedule|limits
# (lib/autofixcfg.sh): every automatic part has a switch, and all are off until turned on. A stand-in launchctl, no real job.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/lc" "$tmp/agents"; cat > "$tmp/lc/launchctl" <<'SH'
#!/bin/bash
# What job_on and job_off see: print answers only for a job that was loaded and not booted out.
d="${0%/*}/loaded"; mkdir -p "$d"
case "$1" in
  bootstrap) n="${3##*/}"; : > "$d/${n%.plist}" ;;
  bootout) rm -f "$d/${2##*/}" ;;
  print) [ -f "$d/${2##*/}" ] ;;
esac
SH
chmod +x "$tmp/lc/launchctl"
export PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents"
c() { bash ./deploys "$@" 2>&1; }

# --- jobs: the list, all off ---
expect "jobs: every job is off at first" "$(c jobs --json | jq '[.[] | select(.enabled and .name != "opus-saver")] | length')" "0"
expect "jobs: the auto-deploy jobs say they deploy" "$(c jobs --json | jq -c '[.[] | select(.deploys) | .name]')" '["deploy-every","deploy-daily","prepare","autoship","speed","todo-auto"]'
expect "jobs: prs merges" "$(c jobs --json | jq -r '.[] | select(.name == "prs") | .merges')" "true"
has "jobs: the table" "$(c jobs)" "All are off until turned on"
c jobs nope on >/dev/null; expect "jobs: an unknown job is refused" "$?" "2"
c jobs guard >/dev/null; expect "jobs: without on|off: usage" "$?" "2"
has "jobs guard on: runs guard schedule on" "$(c jobs guard on)" "The guard runs every 30 minutes"
expect "jobs: guard is on now" "$(c jobs --json | jq -r '.[] | select(.name == "guard") | .enabled')" "true"
c jobs guard off >/dev/null
expect "jobs guard off: the job file is gone" "$([ -f "$tmp/agents/app.deploycenter.guard.plist" ] && echo there || echo gone)" "gone"
c jobs disk on >/dev/null
expect "jobs disk on: the switch in disk.json" "$(jq -r .auto "$DEPLOYS_CONFIG/disk.json")" "true"
expect "jobs: disk counts as on" "$(c jobs --json | jq -r '.[] | select(.name == "disk") | .enabled')" "true"
c jobs disk off >/dev/null
expect "jobs disk off" "$(jq -r .auto "$DEPLOYS_CONFIG/disk.json")" "false"

# --- schedule every: off by default, 15m to 24h, one automatic deploy at a time ---
expect "every: off at first" "$(c schedule every status)" "off"
expect "every: status --json off" "$(c schedule status --json | jq -c .every.minutes)" "null"
c schedule every 5m >/dev/null; expect "every: under 15 minutes is refused" "$?" "1"
c schedule every 2d >/dev/null; expect "every: over a day is refused" "$?" "1"
c schedule every soon >/dev/null; expect "every: no duration: usage" "$?" "2"
c schedule daily 03:00 >/dev/null
has "every: replaces the daily deploy" "$(c schedule every 30m --skip-failed)" "The daily deploy is off; the interval one replaces it."
p="$tmp/agents/app.deploycenter.every.plist"
expect "every: the job runs deploy-changed --yes --skip-failed" "$(grep -c '<string>deploy-changed</string><string>--yes</string><string>--skip-failed</string>' "$p")" "1"
expect "every: every 1800 s" "$(grep -c '<key>StartInterval</key><integer>1800</integer>' "$p")" "1"
expect "every: the daily job is gone" "$([ -f "$tmp/agents/app.deploycenter.daily.plist" ] && echo there || echo gone)" "gone"
expect "every: status --json" "$(c schedule status --json | jq -c '[.every.minutes, .every.args, .every.scheduled, .at]')" '[30,["--skip-failed"],true,null]'
expect "every: status text" "$(c schedule status)" "every 30 min (--skip-failed): on"
expect "jobs: deploy-every is on" "$(c jobs --json | jq -r '.[] | select(.name == "deploy-every") | .enabled')" "true"
c schedule every 1h >/dev/null
expect "every: 1h" "$(c schedule every status --json | jq -c '[.minutes, .args]')" '[60,[]]'
has "daily replaces it again" "$(c schedule daily 09:00)" "The interval deploy is off; the daily one replaces it."
expect "every: off after daily" "$(c schedule every status)" "off"
c schedule every 15m >/dev/null; c schedule off >/dev/null
expect "schedule off: both are off" "$(ls "$tmp/agents" | awk '/daily|every/{n++} END{print n+0}')" "0"
expect "schedule off: every status" "$(c schedule status --json | jq -c '[.every.minutes, .at]')" '[null,null]'

# --- autofix: interval and caps without editing a file ---
c autofix schedule on >/dev/null
expect "autofix: 10 minutes by default" "$(grep -c '<integer>600</integer>' "$tmp/agents/app.deploycenter.autofix.plist")" "1"
has "autofix schedule on 30m" "$(c autofix schedule on 30m)" "every 30 minutes"
expect "autofix: the job every 1800 s" "$(grep -c '<integer>1800</integer>' "$tmp/agents/app.deploycenter.autofix.plist")" "1"
expect "autofix: the interval is kept" "$(c autofix schedule status --json)" '{"scheduled":true,"everyMinutes":30}'
c autofix schedule on 1m >/dev/null; expect "autofix: under 5 minutes is refused" "$?" "2"
expect "autofix: status names interval and caps" "$(c autofix status | jq -c '[.everyMinutes, .limits.perProject, .limits.perDay]')" '[30,2,6]'
c autofix limits perDay 0 >/dev/null; c autofix limits perProject 4 >/dev/null
expect "autofix limits: written" "$(jq -c '[.perProject, .perDay]' "$DEPLOYS_CONFIG/autofix-limits.json")" '[4,0]'
expect "autofix limits --json" "$(c autofix limits --json | jq -c '[.perProject, .perDay]')" '[4,0]'
has "autofix limits: 0 is no cap" "$(c autofix limits)" "per account and 24 h: no cap"
expect "autofix limits: the variable wins" "$(DEPLOYS_AUTOFIX_PER_DAY=3 c autofix limits --json | jq -c '[.perDay, .perDayFromEnv]')" '[3,true]'
c autofix limits perDay lots >/dev/null; expect "autofix limits: not a number: usage" "$?" "2"
c autofix schedule off >/dev/null
expect "autofix schedule off" "$(c autofix schedule status)" "off"

# --- every job that installs itself is in the list (deploy-at runs once; named dailies are listed by name) ---
missing=""
for t in $(grep -hE '(^|[;) ])job_on "?(\$[A-Z_]+|(app|com)\.deploycenter)' deploys lib/*.sh | grep -oE 'job_on "?[^" ]+' | sed 's/^job_on //; s/"//g' | sort -u); do
  case "$t" in '$DEPLOY_AT_LABEL'|app.deploycenter.daily.*) continue ;; '$'*) t="$(grep -hE "(^|[; ])${t#?}=" deploys lib/*.sh | grep -oE '(app|com)\.deploycenter\.[a-z-]+' | head -n 1)" ;; esac
  [ "$(c jobs --json | jq --arg l "$t" 'any(.[]; .label == $l)')" = true ] || missing="$missing ${t:-?}"
done
expect "jobs: every job that installs itself is listed" "$missing" ""
c schedule daily 03:00 --name late2 --weekdays --skip-failed >/dev/null
expect "jobs: a named daily deploy is listed and on" "$(c jobs --json | jq -c '.[] | select(.name == "deploy-daily-late2") | [.enabled, .deploys, .on, .off]')" \
  '[true,true,"deploys schedule daily 03:00 --name late2 --weekdays --skip-failed","deploys schedule off --name late2"]'

c schedule daily 04:00 --name spaced --only "My App" >/dev/null
c jobs deploy-daily-spaced on >/dev/null; rc=$?
expect "jobs: on keeps a project name with a space whole" "$rc:$(jq -c '.named.spaced.args' "$DEPLOYS_CONFIG/schedule.json")" '0:["--only","My App"]'
c schedule off --name spaced >/dev/null

c jobs deploy-daily-late2 off >/dev/null
expect "jobs: a named daily deploy can be switched off" "$(c jobs --json | jq '[.[] | select(.name == "deploy-daily-late2")] | length')" "0"

echo; [ "$fails" = 0 ] && echo "jobs tests: all ok" || { echo "jobs tests: $fails failed"; exit 1; }

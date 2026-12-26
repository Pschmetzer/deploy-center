#!/bin/bash
# systemd timers in place of launchd, the end and the rights of the GitHub token, diff --files, changed --watch, the Atom feed
# of the journal, what a command does beside its completion. Stand-ins only, no network. Run: bash tests/x/linux-and-logs.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
lib() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; '"$1"; }

# --- systemd timers: only where there is no launchctl ---
# tests/stubs has a launchctl of its own (isolate.sh): these checks run without it, or they would never run on Linux.
cp -R tests/stubs "$tmp/stubs"; rm -f "$tmp/stubs/launchctl"
with_stubs="$PATH"; PATH="${PATH//"$PWD/tests/stubs"/$tmp/stubs}"
if type -P launchctl >/dev/null 2>&1; then
  [ "$(uname)" = Darwin ] && echo "skip systemd timers: this Mac has launchd" || fail "systemd timers" "a launchctl is still in PATH, so they were not checked"
else
  mkdir -p "$tmp/sbin"; units="$HOME/.config/systemd/user"; unset XDG_CONFIG_HOME
  cat > "$tmp/sbin/systemctl" <<'H'
#!/bin/sh
echo "$*" >> "$SYSD_LOG"
case "$*" in
  *is-active*) [ ! -e "$SYSD_LOG.away" ] || exit 1; [ -e "$SYSD_LOG.stopped" ] && { echo inactive; exit 3; }; [ ! -e "$SYSD_LOG.stopping" ] || { echo deactivating; exit 3; }; case "$*" in *--quiet*) ;; *) echo active ;; esac ;;
  *disable*) [ ! -e "$SYSD_LOG.stuck" ] && [ ! -e "$SYSD_LOG.stopping" ] && [ ! -e "$SYSD_LOG.away" ] && : > "$SYSD_LOG.stopped" ;;
  *"enable --now"*) [ ! -e "$SYSD_LOG.refuse" ] && rm -f "$SYSD_LOG.stopped" ;;
  *ExecMainStatus*) echo 3 ;;
esac
H
  chmod +x "$tmp/sbin/systemctl"; export SYSD_LOG="$tmp/sysd.log"; : > "$SYSD_LOG.stopped"
  s() { PATH="$tmp/sbin:$PATH" bash ./deploys "$@" 2>&1; }
  expect "without DEPLOYS_SYSTEMD: the cron line, as before" "$(s schedule daily 09:05 | grep -c 'crontab -e'),$(ls "$units" 2>/dev/null | wc -l | tr -d ' ')" "1,0"
  expect "with it: a timer" "$(DEPLOYS_SYSTEMD=1 s schedule daily 09:05 --weekdays | grep -c 'every weekday')" 1
  expect "timer: the time and the days" "$(grep '^On' "$units/app.deploycenter.daily.timer")" "OnCalendar=Mon,Tue,Wed,Thu,Fri *-*-* 09:05:00"
  expect "service: the command" "$(grep -c '^ExecStart="/bin/bash" ".*/deploys" "deploy-changed" "--yes"$' "$units/app.deploycenter.daily.service")" 1
  expect "it was started" "$(grep -c 'enable --now app.deploycenter.daily.timer' "$SYSD_LOG")" 1
  expect "later runs know it without the variable: status" "$(s schedule status --json | jq -c '[.. | objects | select(has("scheduled")) | .scheduled] | any')" true
  expect "status: the exit code of the last run" "$(PATH="$tmp/sbin:$PATH" lib 'sched_last app.deploycenter.daily DeployCenter-daily' | jq .lastExit)" 3
  expect "timers: listed" "$(s timers --json | jq -c '.[0] | [.label, .active, .when]')" '["app.deploycenter.daily",true,"Mon,Tue,Wed,Thu,Fri *-*-* 09:05:00"]'
  # A timer systemd does not stop, or a systemd that cannot be asked: the files stay, and it is said.
  for w in stuck away stopping; do
    touch "$SYSD_LOG.$w"
    expect "off, $w: said, and the units stay" "$(s schedule off | grep -c 'Could not unload app.deploycenter.daily'),$(ls "$units" | grep -c '^app.deploycenter.daily.\(timer\|service\|plist\)$')" "1,3"
    rm "$SYSD_LOG.$w"
  done
  mv "$units/app.deploycenter.daily.timer" "$tmp/t"
  expect "a timer that runs without its file is still seen" "$(PATH="$tmp/sbin:$PATH" lib 'sysd_launchctl print gui/1/app.deploycenter.daily' | head -1)" app.deploycenter.daily
  mv "$tmp/t" "$units/app.deploycenter.daily.timer"
  : > "$SYSD_LOG"; s schedule off >/dev/null
  expect "off: stopped and removed" "$(grep -c 'disable --now app.deploycenter.daily.timer' "$SYSD_LOG"),$(ls "$units" | wc -l | tr -d ' ')" "1,0"
  # Text in the job file is data: nothing of it becomes a specifier, a variable or a second line.
  cat > "$tmp/j.plist" <<'H'
<key>EnvironmentVariables</key><dict><key>A</key><string>50% "$x" \ &amp;</string></dict><key>ProgramArguments</key><array><string>/bin/echo</string><string>%h $HOME</string></array>
<key>StandardOutPath</key><string>/tmp/a%b.log</string><key>StartInterval</key><integer>600</integer>
H
  mkdir -p "$units"; lib 'sysd_units "'"$tmp/j.plist"'" app.deploycenter.t'
  expect "units: special characters are escaped" "$(grep -E '^(Environment|ExecStart|StandardOutput)=' "$units/app.deploycenter.t.service")" 'Environment="A=50%% \"$x\" \\ &"
ExecStart="/bin/echo" "%%h $$HOME"
StandardOutput=append:/tmp/a%%b.log'
  expect "units: an interval" "$(grep '^On' "$units/app.deploycenter.t.timer" | tr '\n' ' ')" "OnActiveSec=600 OnUnitActiveSec=600 "
  sed -i.bak 's/StartInterval/KeepAlive/' "$tmp/j.plist"
  expect "units: a server that is kept alive is no timer" "$(lib 'sysd_units "'"$tmp/j.plist"'" app.deploycenter.u'; ls "$units" | grep -c '\.u\.')" 0
  rm "$units"/app.deploycenter.t.*; touch "$SYSD_LOG.refuse"
  expect "a timer systemd refuses leaves no units and says so" "$(DEPLOYS_SYSTEMD=1 s schedule daily 09:05 | grep -c 'systemd did not take'),$(ls "$units" | grep -c 'service\|timer$')" "1,0"
fi
PATH="$with_stubs"

# --- gh-token ---
tok() { TOK="$1" lib 'gh() { printf "$TOK"; }; json=1 x_gh_token_main; echo "rc=$?"'; }
far="$(jq -nr 'now + 100 * 86400 + 3600 | strftime("%Y-%m-%d %H:%M:%S")')"; near="$(jq -nr 'now + 3 * 86400 + 3600 | strftime("%Y-%m-%d %H:%M:%S")')"
out="$(tok "HTTP/2.0 200 OK\r\nX-Oauth-Scopes: repo, delete_repo\r\nGithub-Authentication-Token-Expiration: $far UTC\r\n\r\n{}")"
expect "gh-token: days, rights, the ones not needed" "$(head -1 <<<"$out" | jq -c '[.daysLeft, .scopes, .wide]') $(tail -1 <<<"$out")" '[100,["repo","delete_repo"],["delete_repo"]] rc=0'
expect "gh-token: soon is exit 1" "$(tok "HTTP/2.0 200 OK\r\nGithub-Authentication-Token-Expiration: $near UTC\r\n\r\n{}" | jq -Rrc 'fromjson? // . | if type == "object" then .daysLeft else . end' | paste -sd' ' -)" "3 rc=1"
expect "gh-token: no end date" "$(tok "HTTP/2.0 200 OK\r\nDate: x\r\n\r\n{}" | head -1 | jq -c '[.expires, .scopes]')" "[null,null]"
expect "gh-token: no answer is an error" "$( { tok "" 2>&1 || true; } | grep -q 'did not answer' && echo said)" said
expect "doctor: a line only when it ends soon" "$(TOK="HTTP/2.0 200 OK\r\nGithub-Authentication-Token-Expiration: $near UTC\r\n\r\n{}" lib 'gh() { printf "$TOK"; }; gh_token_doctor' | cut -c1-39),$(TOK="HTTP/2.0 200 OK\r\n\r\n{}" lib 'gh() { printf "$TOK"; }; gh_token_doctor')" "FIX  the GitHub token ends in 3 day(s) ,"

# --- diff --files ---
cat > "$tmp/self" <<'H'
#!/bin/sh
echo '[{"id":"1","name":"shop","repo":"me/shop","lastSha":"abc1234","ref":"main"}]'
H
chmod +x "$tmp/self"
df() { lib 'SELF="'"$tmp/self"'"; safe_repo() { :; }; safe_ref() { :; }; resolve() { PLAT=vercel; PID=1; PNAME=shop; }; gh() { echo "{\"files\":[{\"filename\":\"package-lock.json\",\"additions\":5,\"deletions\":1},{\"filename\":\"a.md\",\"additions\":2,\"status\":\"added\"}]}"; }; '"$1"; }
expect "diff --files" "$(df 'json=0 diff_files_main shop --files' | paste -sd, -)" "package-lock.json,a.md"
expect "diff --only risky" "$(df 'json=0 diff_files_main shop --only risky')" "package-lock.json"
expect "diff --stat: the sum" "$(df 'json=0 diff_files_main shop --stat' | tail -1 | tr -s ' ')" "2 files +7 -1"
expect "diff --files --json" "$(df 'json=1 diff_files_main shop --files' | jq -c '.[1]')" '{"file":"a.md","status":"added","additions":2,"deletions":0,"risky":false}'
# 300 files are all GitHub lists: said on stderr, whatever is left of them after --only.
big() { DEPLOYS_LIB=1 N="$1" J="$2" bash -c '. ./deploys 2>/dev/null; set +e; SELF="$0"; safe_repo() { :; }; safe_ref() { :; }; resolve() { PLAT=vercel; PID=1; PNAME=shop; }
  gh() { jq -nc --argjson n "$N" "{files:[range(\$n) | {filename:\"a\(.).md\"}]}"; }; json="$J"; diff_files_main shop --only risky' "$tmp/self" 2>&1 >/dev/null | grep -c '300 files at most.*compare/abc1234...main'; }
expect "diff --files: a cut list is said, as text and with --json" "$(big 300 0),$(big 300 1),$(big 299 0)" "1,1,0"
expect "diff --only takes risky" "$(df 'diff_files_main shop --only big' 2>&1 | grep -c 'takes risky')" 1

# --- changed --watch ---
a='[{"platform":"vercel","name":"web","headSha":"a","pendingCommits":1},{"platform":"render","name":"api","headSha":"b","pendingCommits":2}]'
b='[{"platform":"vercel","name":"web","headSha":"c","pendingCommits":3},{"platform":"fly","name":"new","headSha":"d","pendingCommits":1}]'
expect "changed --watch: what is news" "$(A="$a" B="$b" lib 'changed_news "$A" "$B"' | tr '\t' ' ')" "+vercel:web 3
+fly:new 1
-render:api"
cat > "$tmp/self2" <<'H'
#!/bin/sh
n="$(cat "$N" 2>/dev/null || echo 0)"; echo $((n + 1)) > "$N"
case "$n" in 0) echo "$A" ;; 1) echo "[]"; exit 1 ;; *) echo "$B" ;; esac
H
chmod +x "$tmp/self2"
out="$(N="$tmp/n" A="$a" B="$b" DEPLOYS_WATCH_ROUNDS=3 lib 'SELF="'"$tmp/self2"'"; af_notify() { echo "NOTE $1"; }; changed_watch --watch --every 1' | sed 's/[0-9][0-9]:[0-9][0-9]  //')"
expect "changed --watch: a look that failed is no news" "$(sed 1d <<<"$out")" "NOTE vercel:web: 3 commits not live
NOTE fly:new: 1 commit not live
render:api: no longer waiting (live, or being built)"

# --- export --format atom ---
printf '%s\n' '{"at":"2026-03-01T10:00:00Z","platform":"Vercel","name":"<a>&b","result":"live","detail":"x \ufffe\uffff> y"}' '{"at":"2026-03-02T10:00:00Z","platform":"Render","name":"api","result":"failed","detail":""}' > "$DEPLOYS_JOURNAL"
cli export --format atom --since 2026-03-01 --until 2026-03-02 > "$tmp/feed.xml"
expect "atom: well-formed, the newest first" "$(python3 -c '
import sys, xml.etree.ElementTree as E
n = "{http://www.w3.org/2005/Atom}"; r = E.parse(sys.argv[1]).getroot(); e = r.findall(n + "entry")
print([x.find(n + "title").text for x in e], r.find(n + "updated").text, len({x.find(n + "id").text for x in e}))' "$tmp/feed.xml")" "['api: failed', '<a>&b: live'] 2026-03-02T10:00:00Z 2"
expect "atom: costs have none" "$(cli export --format atom --what costs >/dev/null 2>&1; echo $?)" 2

# --- completion ---
expect "completion: what a command does, zsh and fish" "$(cli completion zsh | grep -c "'snooze:leave a project out"),$(cli completion fish | grep -c -- "-a 'snooze' -d 'leave a project out")" "1,1"

echo
[ "$fails" = 0 ] && echo "All timer, token and feed tests passed." || { echo "$fails failed."; exit 1; }

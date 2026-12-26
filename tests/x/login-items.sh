#!/bin/bash
# deploys login-items with made-up plists: what is listed, what can be switched, and the way back.
. "$(dirname "$0")/lib.sh"
set +e
# No plutil (Linux): read the one-line plists written below; a key that is not there fails, as plutil does.
if ! command -v plutil >/dev/null 2>&1; then
  mkdir -p "$tmp/bin"
  printf '#!/bin/sh\nv="$(grep -o "<key>$2</key><string>[^<]*" "$6" 2>/dev/null)" || exit 1\nprintf "%%s\\n" "${v##*<string>}"\n' > "$tmp/bin/plutil"
  chmod +x "$tmp/bin/plutil"; export PATH="$tmp/bin:$PATH"
fi
fx="$tmp/fx"; mkdir -p "$fx/user" "$fx/daemons" "$fx/apps/Tool.app/Contents/Library/LaunchAgents"
export DEPLOYS_LOGINITEMS_FIXTURE="$fx"
pl() { printf '<?xml version="1.0"?><plist version="1.0"><dict><key>Label</key><string>%s</string><key>Program</key><string>%s</string></dict></plist>\n' "$2" "$3" > "$1"; }
pl "$fx/user/a.plist" com.example.sync /opt/sync
pl "$fx/daemons/d.plist" com.example.daemon /opt/daemon
pl "$fx/apps/Tool.app/Contents/Library/LaunchAgents/m.plist" com.example.monitor "/Applications/Tool.app/Contents/MacOS/m"
printf '\t"com.example.monitor" => disabled\n\t"com.apple.x" => disabled\n' > "$fx/disabled"; : > "$fx/system-disabled"; : > "$fx/loginitems"
printf 'PID\tStatus\tLabel\n77\t0\tcom.example.sync\n' > "$fx/list"
printf '77 20480 1.5 /opt/sync\n' > "$fx/ps"
j="$(cli login-items --json)"
expect "listed" "$(jq -r '[.items[]|.label+":"+.type+":"+(.enabled|tostring)]|sort|join(" ")' <<<"$j")" \
  "com.example.daemon:daemon:true com.example.monitor:app-agent:false com.example.sync:user-agent:true"
expect "memory of the running one" "$(jq -r '.items[]|select(.label=="com.example.sync")|"\(.mb) \(.cpu)"' <<<"$j")" "20 1.5"
cli login-items off com.example.daemon --yes >/dev/null 2>&1; expect "a daemon is not switched" "$?" 1
cli login-items off com.example.sync >/dev/null; expect "without --yes nothing is called" "$(cat "$fx/calls" 2>/dev/null)" ""
cli login-items off com.example.sync --yes >/dev/null
expect "disable and stop" "$(cut -d' ' -f1 "$fx/calls" | tr '\n' ' ')" "disable bootout "
expect "way back kept" "$(jq -r '.off["com.example.sync"].plist' "$DEPLOYS_CONFIG/login-items.json")" "$fx/user/a.plist"
: > "$fx/calls"; cli login-items on com.example.sync --yes >/dev/null
expect "enable and load" "$(cut -d' ' -f1 "$fx/calls" | tr '\n' ' ')" "enable bootstrap "
expect "state cleared" "$(jq -r '.off|length' "$DEPLOYS_CONFIG/login-items.json")" 0
export LC_ALL=en_US.UTF-8
expect "an alert names the switch" "$(bash -c '. lib/x-login-items.sh; loginitems_hint 77; loginitems_hint 5')" \
  " Starts with the Mac; switch that off: Settings → General → Starts with the Mac, or deploys login-items off com.example.sync --yes"
printf 'PID\tStatus\tLabel\n88\t0\tcom.example.bundled\n' > "$fx/list"
expect "a job without a plist gets the hint too" "$(bash -c '. lib/x-login-items.sh; loginitems_hint 88' | grep -c 'off com.example.bundled')" 1
exit "$fails"

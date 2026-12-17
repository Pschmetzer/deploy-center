#!/bin/bash
# deploys startup with a made-up HOME, /Library and launchctl.
. "$(dirname "$0")/lib.sh"
set +e
H="$(mktemp -d)"; export HOME="$H/home" DEPLOYS_STARTUP_ROOT="$H/root" CTL_LOG="$H/ctl.log" DEPLOYS_LAUNCHCTL="$H/launchctl"
mkdir -p "$HOME/Library/LaunchAgents" "$H/root/Library/LaunchDaemons"
cat > "$H/launchctl" <<'S'
#!/bin/bash
case "$1" in
  print-disabled) case "$2" in gui/*) printf '\t\t"com.example.old" => disabled\n' ;; esac ;;
  list) printf '42\t0\tcom.example.helper\n-\t0\tcom.example.old\n' ;;
  *) echo "$*" >> "$CTL_LOG" ;;
esac
S
chmod +x "$H/launchctl"
plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Label</key><string>%s</string><key>ProgramArguments</key><array><string>%s</string></array></dict></plist>\n' "$2" "$3" > "$1"; }
u="$HOME/Library/LaunchAgents"
plist "$u/a.plist" com.example.helper "/Applications/Example.app/Contents/MacOS/helper"
plist "$u/b.plist" com.example.old /usr/local/bin/old
plist "$u/c.plist" com.apple.thing /usr/libexec/thing
plist "$u/d.plist" com.example.vpn /usr/local/bin/nordvpnd
plist "$H/root/Library/LaunchDaemons/e.plist" com.example.daemon /usr/local/bin/d
j="$(cli startup --json)"
expect "helper: on, running, app" "$(jq -r '.items[]|select(.label=="com.example.helper")|"\(.disabled) \(.running) \(.app)"' <<<"$j")" "false true Example"
expect "old: off" "$(jq -r '.items[]|select(.label=="com.example.old")|.disabled' <<<"$j")" true
expect "apple: protected" "$(jq -r '.items[]|select(.label=="com.apple.thing")|.protected' <<<"$j")" true
plist "$u/f.plist" com.example.gone /nowhere/bin/x; plist "$u/g.plist" com.example.updater /bin/ls
j="$(cli startup --json)"
expect "advice: leftover, updater, none for vpn" "$(jq -r '[.items[]|select(.label|test("gone|updater|vpn"))|.label+"="+.advice]|sort|join(" ")' <<<"$j")" "com.example.gone=leftover com.example.updater=updater com.example.vpn="
cli startup off com.example.helper >/dev/null 2>&1; expect "off without --yes: no call" "$(cat "$CTL_LOG" 2>/dev/null)" ""
cli startup off com.apple.thing --yes >/dev/null 2>&1; expect "apple: refused" "$([ $? -ne 0 ] && echo refused)" refused
cli startup off com.example.vpn --yes >/dev/null 2>&1; expect "vpn without --force: refused" "$([ $? -ne 0 ] && echo refused)" refused
cli startup off nope --yes >/dev/null 2>&1; expect "unknown label: refused" "$([ $? -ne 0 ] && echo refused)" refused
has "daemon: only the command" "$(cli startup off com.example.daemon --yes 2>&1)" "sudo launchctl disable system/com.example.daemon"
expect "no call so far" "$(cat "$CTL_LOG" 2>/dev/null)" ""
cli startup off com.example.helper --yes >/dev/null 2>&1
expect "off: disable and bootout" "$(sed 's#gui/[0-9]*#gui/U#' "$CTL_LOG" | tr '\n' ' ')" "disable gui/U/com.example.helper bootout gui/U/com.example.helper "
: > "$CTL_LOG"; cli startup on com.example.old --yes >/dev/null 2>&1
expect "on: enable and bootstrap" "$(sed 's#gui/[0-9]*#gui/U#' "$CTL_LOG" | tr '\n' ' ')" "enable gui/U/com.example.old bootstrap gui/U $u/b.plist "
rm -rf "$H"
exit "$fails"

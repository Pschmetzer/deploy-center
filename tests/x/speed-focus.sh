#!/bin/bash
# deploys speed focus (lib/speedfocus.sh): closing and starting again, with stand-ins only. osascript, open, plutil and
# launchctl are fakes on PATH; nothing on this Mac is quit or opened. Rounds are not run: the outcome a round leaves in
# speed-state.json is written by hand, then the job's steps run alone: `speed focus-step` and `speed focus-after`.
. "$(dirname "$0")/lib.sh"
bin="$tmp/bin"; run="$tmp/running"; log="$tmp/calls.log"; apps="$tmp/Applications"
mkdir -p "$bin" "$run" "$tmp/agents" "$tmp/sessions" "$apps/Claude.app/Contents" "$apps/Heavy.app/Contents"
for a in Claude:com.example.claude Heavy:com.example.heavy; do
  printf '<plist><dict><key>CFBundleIdentifier</key>\n<string>%s</string>\n<key>CFBundleExecutable</key>\n<string>%s</string>\n</dict></plist>\n' \
    "${a#*:}" "${a%%:*}" > "$apps/${a%%:*}.app/Contents/Info.plist"
done
printf '#!/bin/bash\n[ "$1" != print ]\n' > "$bin/launchctl"   # nothing stays loaded, so a job can be turned off
# plutil -extract <key> raw -o - <file>; anything else (job_on's -lint) to the real one, where there is one (not on Linux)
printf '#!/bin/bash\nif [ "$1" != -extract ]; then [ -x /usr/bin/plutil ] && exec /usr/bin/plutil "$@"; exit 0; fi\nsed -n "/<key>$2<\\/key>/{n;s/.*<string>\\(.*\\)<\\/string>.*/\\1/p;}" "$6"\n' > "$bin/plutil"
cat > "$bin/osascript" <<EOF
#!/bin/bash
s="\$2"; id="\$(printf '%s' "\$s" | sed -n 's/.*application id "\\([^"]*\\)".*/\\1/p')"
case "\$s" in
  *"is running"*) [ -f "$run/\$id" ] && echo true || echo false ;;
  *"to quit"*) echo "quit \$id" >> "$log"; [ -f "$run/stuck" ] || rm -f "$run/\$id" ;;
  *notification*) echo "notify" >> "$log" ;;
esac
EOF
printf '#!/bin/bash\n[ "$2" = -b ] && { echo "open $3" >> "%s"; touch "%s/$3"; }\nexit 0\n' "$log" "$run" > "$bin/open"
chmod +x "$bin"/*
export PATH="$bin:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" DEPLOYS_SPEED_CPUS=6 DEPLOYS_SPEED_LOAD=1 \
  DEPLOYS_SPEED_FOCUS_APPS_DIR="$apps" DEPLOYS_SPEED_FOCUS_GRACE=0 DEPLOYS_SPEED_FOCUS_WAIT=1 DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions"
c() { bash ./deploys "$@" 2>&1; }
st() { jq -c "$1" "$DEPLOYS_CONFIG/speed-state.json"; }
# One step of the job without GitHub: the step before a round, a made-up outcome, the step after it.
step() { jq --arg o "$1" --argjson b "$2" '.outcome = $o | .backlog = $b' "$DEPLOYS_CONFIG/speed-state.json" > "$tmp/s" && mv "$tmp/s" "$DEPLOYS_CONFIG/speed-state.json"
  c speed focus-after >/dev/null; }

touch "$run/com.example.claude"
expect "off by default" "$(c speed focus status --json | jq -c '[.active, .apps]')" '[false,["Claude"]]'
has "on without --yes only says it" "$(c speed focus on)" "Would close: Claude"
expect "  and changes nothing" "$(c speed focus status --json | jq .active)" "false"
has "on --yes" "$(c speed focus on --yes)" "Speed focus is on"
expect "  records the wish, speed on, was off before" "$(st '[.focus.wanted, .focus.phase, .focus.speedWasOn]')$(c speed status --json | jq .on)" '[true,"pending",false]true'
expect "  the caller closes nothing itself" "$([ -f "$run/com.example.claude" ] && echo running)" "running"
has "on twice: already" "$(c speed focus on --yes)" "on already"

c speed focus-step >/dev/null
expect "the job's step quits Claude" "$(grep -c 'quit com.example.claude' "$log")$([ -f "$run/com.example.claude" ] || echo gone)" "1gone"
expect "  and records it" "$(st '[.focus.phase, (.focus.closed | map(.name))]')" '["closed",["Claude"]]'
c speed focus-step >/dev/null
expect "  a second step does not quit again" "$(grep -c 'quit com.example.claude' "$log")" "1"
has "status shows it" "$(c speed focus status)" "closed: Claude"
expect "speed status carries focus" "$(c speed status --json | jq -c '[.focus.active, .focus.closed]')" '[true,["Claude"]]'

step brake 200
expect "a round held by the brake does not end it" "$(st .focus.wanted)" "true"
step worked 150; step nothing 150
expect "one round with nothing: not yet" "$(st '[.focus.wanted, .focus.idleRounds]')" '[true,1]'
step worked 120
expect "  progress resets the count" "$(st .focus.idleRounds)" "0"
step nothing 0
expect "backlog 0: Claude opens again" "$(grep -c 'open com.example.claude' "$log")$([ -f "$run/com.example.claude" ] && echo running)" "1running"
expect "  focus is off, its record kept" "$(st '[.focus.wanted, .focus.last.reason, .focus.last.reopened]')" '[false,"backlog worked off",["Claude"]]'
expect "  speed back off (focus turned it on)" "$(c speed status --json | jq .on)" "false"
has "  status names the last one" "$(c speed focus status)" "backlog worked off"

c speed on >/dev/null; c speed focus on --yes >/dev/null; c speed focus-step >/dev/null
step nothing 40; step nothing 40
expect "two rounds with nothing: stuck, starts again" "$(st '[.focus.wanted, .focus.last.reason]')" '[false,"nothing more to merge, 40 pull requests are stuck"]'
expect "  speed stays on (it was on before)" "$(c speed status --json | jq .on)" "true"

c speed focus on --yes >/dev/null; c speed focus-step >/dev/null; : > "$log"
jq '.error = "gh: not logged in"' "$DEPLOYS_CONFIG/speed-state.json" > "$tmp/s" && mv "$tmp/s" "$DEPLOYS_CONFIG/speed-state.json"
DEPLOYS_NOW=1000 step error 40; DEPLOYS_NOW=2500 step error 40
expect "errors for less than 30 minutes: it waits" "$(st .focus.wanted)" "true"
DEPLOYS_NOW=2600 step nothing 40; DEPLOYS_NOW=3000 step error 40; DEPLOYS_NOW=4700 step error 40
expect "  a round that read GitHub starts the count again" "$(st .focus.wanted)" "true"
DEPLOYS_NOW=4800 step error 40
expect "only errors for 30 minutes: everything opens again, naming the error" "$(st '[.focus.wanted, .focus.last.reason]')$(grep -c '^open' "$log")" \
  '[false,"GitHub could not be read for 30 minutes: gh: not logged in"]1'

c speed focus apps "Claude, Heavy" >/dev/null
expect "apps setting" "$(c speed focus status --json | jq -c .apps)" '["Claude","Heavy"]'
touch "$run/com.example.heavy"; : > "$log"
c speed focus on --yes >/dev/null; c speed focus-step >/dev/null
expect "both apps quit" "$(sort "$log" | grep -c quit)" "2"
has "focus off by hand opens them again" "$(c speed focus off)" "starting again"
expect "  both open" "$(grep -c '^open' "$log")" "2"

: > "$log"; touch "$run/stuck"
c speed focus on --yes >/dev/null; c speed focus-step >/dev/null
expect "an app that does not quit is left and not reopened later" "$(st '[.focus.closed[] | select(.name == "Claude") | .closed][0]')" "false"
c speed off >/dev/null
expect "speed off ends focus too" "$(st '[.focus.wanted, .focus.last.reason]')$(grep -c '^open' "$log")" '[false,"speed mode turned off"]0'
c speed focus fast >/dev/null; expect "unknown word: usage" "$?" "2"
echo; [ "$fails" = 0 ] && echo "speed focus tests: all ok" || { echo "speed focus tests: $fails failed"; exit 1; }

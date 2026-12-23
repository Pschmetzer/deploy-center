#!/bin/bash
# Tests for the warnings of the perf agent (lib/x-perf-warn.sh): estimates, unusual load, leaks, long swap, a free Mac, the agent off;
# one notice per change and cause, bundled, quiet hours, the message after a long red. Made-up minute lines; nothing real is read or
# sent. Run: bash tests/perf-warn-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
now=1800000000   # 2027-01-15 08:00:00 UTC, a Friday
export HOME="$tmp/home" NO_COLOR=1 TZ=UTC LC_ALL=C DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_NOTIFY=0
mkdir -p "$HOME"
printf '#!/bin/bash\nprintf "%%s | %%s\\n" "$1" "$2" >> "%s/told"\n' "$tmp" > "$tmp/notify"; chmod +x "$tmp/notify"
export DEPLOYS_PERF_NOTIFY_CMD="$tmp/notify" DEPLOYS_NOTIFY_CMD="cat >> '$tmp/sent'"
part=0; fresh() { part=$((part + 1)); export DEPLOYS_CONFIG="$tmp/config$part"; P="$DEPLOYS_CONFIG/perf"; mkdir -p "$P"; : > "$tmp/told"; : > "$tmp/sent"; }
fx="$tmp/fx"; cp -R tests/fixtures/perf-guard "$fx"; export DEPLOYS_PERF_FIXTURE="$fx"; : > "$fx/ps-leak"
# lines <minutes> <jq fields; $m = minutes before now, 0 = now>: the history, on top of a calm line
lines() { jq -nc --argjson now "$now" --argjson n "$1" "range(\$n - 1; -1; -1) as \$m | {t: (\$now - \$m * 60), lvl: \"green\", lr: \"green\", lpc: 0.3, swap: 500, free: 60, checks: 0, adm: 1, g: [[\"claude\", 4000], [\"chrome\", 2000]]} + $2" > "$P/history.jsonl"; }
status() { local x="${1:-}"; [ -n "$x" ] || x="{}"   # bash 3.2 keeps the backslash of ${1:-{\}}
  jq -nc --argjson t "$now" "{time: \$t, level: \"green\", admit: true, reasons: [], load: {perCore: 0.3}, checks: {running: 0, runs: []}, groups: [{key: \"claude\", label: \"Claude Code sessions\", mb: 4000}, {key: \"chrome\", label: \"Chrome\", mb: 2000}], top: [{name: \"Editor\", mb: 900}]} + $x" > "$P/status.json"; }
warn() { DEPLOYS_PERF_NOW=$now bash ./deploys perf warn "$@"; }
keys() { warn --json | jq -c '[.warnings[].key]'; }
# shellcheck source=/dev/null
lib() { ( export json=0 CONFIG_DIR="$DEPLOYS_CONFIG"; for f in lib/perf.sh lib/perfclean.sh lib/cliout.sh lib/x-notify.sh lib/x-perf-report.sh lib/x-perf-usage.sh lib/x-perf-store.sh lib/x-perf-warn.sh; do . "./$f"; done
  with_timeout() { shift; "$@"; }; notify_text() { printf -v "$1" %s "$2"; }; "$@" ); }
# at <seconds after now>: one run of the agent's part with the status as it is
at() { lib perfwarn_tick "$(jq -c --argjson t $((now + $1)) '.time = $t' "$P/status.json")"; }
shift_lines() { jq -c --argjson d "$1" '.t += $d' "$P/history.jsonl" > "$P/h.new" && mv "$P/h.new" "$P/history.jsonl"; }
told() { wc -l < "$tmp/told" | tr -d ' '; }

# --- the estimates ---
fresh; status; lines 60 '{}'
expect "a calm Mac: nothing" "$(keys)" '[]'
status '{checks: {running: 2, runs: [{name: "vitest"}, {name: "vitest"}, {name: "tsc"}]}}'
lines 60 '{lpc: (if $m < 10 then 3 - $m * 0.2 else 1 end)}'
expect "red soon: a line through the last ten minutes, called an estimate, with the cause" "$(warn --json | jq -c '.warnings[0] | [.key, .estimate, .title, .text]')" '["red-soon",true,"Red in about 5 min (estimate)","running: 1x tsc, 2x vitest"]'
lines 60 '{lpc: (if $m % 2 == 0 then 3 else 1 end)}'
expect "up and down is no trend" "$(keys)" '[]'
lines 60 '{lpc: (if $m < 10 then 1 - $m * 0.05 else 0.5 end)}'
expect "too slow to matter in 15 minutes" "$(keys)" '[]'
status; lines 60 '{free: (20 + $m * 1.5), g: [["claude", 4000], ["chrome", (if $m >= 9 then 500 else 2000 end)]]}'
expect "red soon by memory names the group that grew" "$(warn --json | jq -c '.warnings[0] | [.title, .text]')" '["Red in about 7 min (estimate)","Chrome +1.5 GB"]'
lines 60 '{tc: (80 - $m * 3), th: 0}'
expect "throttling soon: over 2 °C a minute" "$(warn --json | jq -c '.warnings[] | [.key, .estimate, .text]')" '["throttle-soon",true,"80 °C, 3 °C more a minute; biggest process: Editor"]'
lines 60 '{tc: (50 - $m * 3), th: 0}'; expect "warming up from cold is no warning" "$(keys)" '[]'
lines 60 '{tc: null, lim: (if $m < 2 then 70 else 100 end)}'; expect "throttled" "$(warn --json | jq -c '.warnings[] | [.key, .text]')" '["throttled","macOS holds the CPU at 70 %; biggest process: Editor"]'
mkdir -p "$DEPLOYS_CONFIG/disk"; lines 60 '{}'
jq -nc --argjson now "$(date +%s)" 'range(8; -1; -1) | {time: ($now - . * 86400), freeKB: ((90 + . * 10) * 1048576)}' > "$DEPLOYS_CONFIG/disk/history.jsonl"
expect "disk full in 9 days, as an estimate" "$(warn --json | jq -c '.warnings[] | [.key, .estimate, .title]')" '["disk-full",true,"Disk full in 9 days (estimate)"]'
at 0; expect "the disk has its own notice already" "$(told)" 0

# --- the own normal value ---
fresh; status '{checks: {running: 1, runs: [{name: "tsc"}]}}'; lines 60 '{lpc: 1.8}'
jq -nc --argjson now "$now" 'range(1; 6) | {t: ($now - . * 604800), n: 60, y: 0, r: 0, lpc: (0.3 + . * 0.05), swap: 400, tz: 0}, {t: ($now - . * 604800 - 3600), n: 60, y: 0, r: 0, lpc: 3, swap: 400, tz: 0}' > "$P/hourly.jsonl"
expect "unusual: against this weekday and hour" "$(warn --json | jq -c '.warnings[] | [.key, .text]')" '["unusual","Load 1.8 per core, normal at this weekday and hour is 0.5; running: 1x tsc"]'
fresh; status; lines 60 '{lpc: 1.8}'; jq -nc --argjson now "$now" '{t: ($now - 604800), n: 60, y: 0, r: 0, lpc: 0.3, swap: 400, tz: 0}' > "$P/hourly.jsonl"
expect "one week is no normal value yet" "$(keys)" '[]'

# --- a leak ---
fresh; status; lines 60 '{}'
ps_leak() { printf '  700 %s 1-02:%s:00 /Applications/Big Editor.app/Contents/MacOS/Editor\n  800 %s 03:%s:00 /usr/local/bin/steady\n  900 %s 03:%s:00 /usr/local/bin/updown\n' "$1" "$2" 900000 "$2" "$3" "$2" > "$fx/ps-leak"; }
for i in 0 1 2 3 4 5 6; do
  ps_leak $((1024 * (1000 + i * 100))) "1$i" $((1024 * (1000 + (i % 2) * 500)))
  lib perfwarn_leak_sample $((now - 3600 + i * 600))
done
expect "a process that only grew: name, age, MB per hour" "$(warn --json | jq -c '.warnings[] | [.title, .text]')" '["Editor keeps growing","1.6 GB after 26 h, 600 MB more an hour (process 700)"]'
awk -F'\t' -v OFS='\t' '$1 >= '$((now - 1200))' { $3 = $3 - 90000 } { print }' "$P/leak.tsv" > "$P/leak.new"; mv "$P/leak.new" "$P/leak.tsv"
expect "the process id of a new process starts again" "$(keys)" '[]'

# --- hours of swap, a free Mac, the agent off ---
fresh; status; lines 239 '{swap: 5000, up: 1000000}'
expect "swap for hours: a restart, as advice" "$(warn --json | jq -c '.warnings[] | [.key, .text]')" '["restart","4.9 GB of swap for 4 hours, running for 11 d. A restart empties it; Claude Code sessions 3.9 GB"]'
lines 100 '{swap: 5000}'; expect "an hour and a half is not enough" "$(keys)" '[]'
lines 80 '(if $m > 12 then {lvl: "yellow", adm: 0, lpc: 1.2} else {} end)'
expect "free after a busy hour: full tests now?" "$(warn --json | jq -c '.warnings[] | [.key, .text]')" '["free","Run the full tests? It was busy for most of the last hour."]'
lines 80 '(if $m > 5 then {lvl: "yellow", adm: 0, lpc: 1.2} else {} end)'; expect "free for five minutes only: not yet" "$(keys)" '[]'
lines 5 '(if $m == 4 then {gap: 2400, gw: "agent"} else {} end)'; expect "the agent was off" "$(warn --json | jq -c '.warnings[].title')" '"The perf agent did not run for 40 min"'
lines 5 '(if $m == 4 then {gap: 2400, gw: "sleep"} else {} end)'; expect "asleep is no fault" "$(keys)" '[]'
expect "the agent stands still: the exact command" "$(DEPLOYS_PERF_NOW=$((now + 1200)) bash ./deploys perf warn | sed -n 1p)" "The perf agent does not run (last figures 20 min ago), so nothing is watched. Start it again: deploys perf install --yes"
expect "perf status says so too" "$(DEPLOYS_PERF_NOW=$((now + 1200)) bash ./deploys perf status | tail -n 1)" "  The perf agent does not run (last 20 min ago): deploys perf install --yes"

# --- the notices ---
fresh; status '{checks: {running: 1, runs: [{name: "tsc"}]}}'; lines 60 '{lpc: (if $m < 10 then 3 - $m * 0.2 else 1 end), tc: null, lim: 70}'
at 0
expect "two at once are one notice, each with its cause" "$(cat "$tmp/told")" "Mac: 2 notices | Red in about 5 min (estimate): running: 1x tsc
The Mac is throttled: macOS holds the CPU at 70 %; running: 1x tsc"
at 60; expect "nothing new while it lasts" "$(told)" 2
lines 60 '{}'; shift_lines 300; at 300; lines 60 '{lim: 70}'; shift_lines 360; at 360
expect "gone for a few minutes is still the same one" "$(told)" 2
lines 60 '{}'; shift_lines 1000; at 1000; lines 60 '{lim: 70}'; shift_lines 1060; at 1060
expect "it starts again within 30 minutes: the same cause is not told twice" "$(told)" 2
lines 60 '{}'; shift_lines 2400; at 2400; lines 60 '{lim: 70}'; shift_lines 2460; at 2460
expect "after 30 minutes it is" "$(told)" 3
fresh; status; lines 60 '{lim: 70}'
{ ( export LC_ALL=de_DE.UTF-8; . ./lib/diskhistory.sh; export -f disk_de; at 0 ); } 2>/dev/null
expect "in German where the Mac is German" "$(cat "$tmp/told")" "Der Mac ist gedrosselt | macOS hält die CPU bei 70 %; größter Prozess: Editor"

fresh; status; lines 60 '{lim: 70}'
expect "quiet hours can be set" "$(warn quiet 7-9 | tail -n 1)" "Notices: on, quiet 7-9 (now) · message after a long red: off"
at 0; expect "quiet hours: nothing is told" "$(told)" 0
lines 60 '{lim: 70}'; shift_lines 3600; at 3600; expect "what still holds is told after them" "$(told)" 1
fresh; status; lines 60 '{lim: 70}'; warn off >/dev/null; at 0; expect "off: nothing is told" "$(told)" 0
expect "off: warn still shows it" "$(keys)" '["throttled"]'
echo '{"warn":{"off":["throttled"]}}' > "$DEPLOYS_CONFIG/perf.json"; expect "one kind can be switched off" "$(keys)" '[]'

# --- the message after a long red ---
fresh; status '{level: "red", admit: false, reasons: ["load 70 is over 4 per core"], checks: {running: 1, runs: [{name: "tsc"}]}}'; lines 60 '{lvl: "red", adm: 0, lpc: 5}'; echo $((now - 960)) > "$P/red-since"
at 0; expect "the message is off by default" "$(cat "$tmp/sent")" ""
fresh; status '{level: "red", admit: false, reasons: ["load 70 is over 4 per core"], checks: {running: 1, runs: [{name: "tsc"}]}}'; lines 60 '{lvl: "red", adm: 0, lpc: 5}'; echo $((now - 960)) > "$P/red-since"
warn red-message on >/dev/null; at 0; at 60
expect "switched on: once, through the channels of deploys notify" "$(cat "$tmp/sent") $(told)" "The Mac has been red for 16 min: load 70 is over 4 per core; running: 1x tsc 0"
for a in "quiet 7" "quiet 25-3" "quiet 7-7" "red-message" "red-message maybe" nope "on off"; do rc=0; warn $a >/dev/null 2>&1 || rc=$?; expect "perf warn $a is a wrong call" "$rc" 2; done
expect "no setting of the load brake was touched" "$(jq -c 'keys' "$DEPLOYS_CONFIG/perf.json")" '["warn"]'

# --- the agent itself ---
fresh; DEPLOYS_PERF_NOW=$now DEPLOYS_NOW=$now bash ./deploys perf tick
expect "a run of the agent keeps the state, tells nothing" "$(jq -c .active "$P/warn.json") $(told)" '{} 0'

echo
if [ "$fails" = 0 ]; then echo "all perf warn tests passed"; else echo "$fails perf warn test(s) failed"; exit 1; fi

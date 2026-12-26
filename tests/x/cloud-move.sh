#!/bin/bash
# deploys cloud-move with made-up sessions: who is asked, and only once.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOTIFY=0
repo="$tmp/web"; git init -q "$repo"; git -C "$repo" remote add origin https://github.com/o/web.git
mac="$tmp/app"; git init -q "$mac"; git -C "$mac" remote add origin https://github.com/o/app.git; mkdir -p "$mac/App.xcodeproj"
beats="$DEPLOYS_CONFIG/control/sessions"; mkdir -p "$beats"
beat() { jq -nc --arg s "$1" --argjson p "$2" --arg e "$3" '{session:$s, pid:$p, entrypoint:$e, state:"working", lastAt:1}' > "$beats/$1.json"; }
beat aaa 101 claude-desktop; beat bbb 102 claude-desktop; beat ccc 103 cli
SNAPFX="$(jq -nc --arg w "$repo" --arg m "$mac" '{sessions:[{pid:101,title:"web",folder:"web",cwd:$w,mb:1,cpu:0,idleMin:0},
  {pid:102,title:"app",folder:"app",cwd:$m,mb:1,cpu:0,idleMin:0},{pid:103,title:"term",folder:"web",cwd:$w,mb:1,cpu:0,idleMin:0}]}')"
run() { ( DEPLOYS_LIB=1; . ./deploys; lsess_snapshot() { echo "$SNAPFX"; }; lsess_ps() { :; }; x_cloud_move_main "$@" ); }
expect "only the desktop session without Mac needs" "$(run --json | jq -r '[.sessions[].session]|join(",")')" aaa
run --yes >/dev/null 2>&1
expect "the message is waiting for it" "$(ls "$DEPLOYS_CONFIG/control/inbox")" aaa.jsonl
expect "asked only once" "$(run --json | jq '.sessions|length')" 0
run on >/dev/null; expect "switch" "$(run status)" on
# --json only lists: with --yes it is refused, not silently ignored
rc=0; run --yes --json >/dev/null 2>&1 || rc=$?; expect "--yes with --json is refused" "$rc" 2
exit "$fails"

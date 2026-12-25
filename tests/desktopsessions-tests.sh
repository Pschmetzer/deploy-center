#!/bin/bash
# Tests for the desktop session monitor (lib/desktopsessions.sh): made-up account folders with made-up UUIDs, live
# session files and claude answers in a temporary folder (DEPLOYS_DESKTOP_SESSIONS_BASE, DEPLOYS_LOCAL_SESSIONS_DIR,
# DEPLOYS_DESKTOP_SESSIONS_FIXTURE), a fixed clock. claude is never called and nothing is written to the session files.
# Run: bash tests/desktopsessions-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
now=1800000000
base="$tmp/Application Support/Claude/claude-code-sessions"   # a space in the path, as on a Mac
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_DESKTOP_SESSIONS_NOW=$now
export DEPLOYS_DESKTOP_SESSIONS_BASE="$base" DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/live" DEPLOYS_DESKTOP_SESSIONS_FIXTURE="$tmp/fx"
export DEPLOYS_CLAUDE_BIN="$tmp/no-claude"   # would fail loudly if the fixture were ignored
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/live" "$tmp/fx"
d() { bash lib/desktopsessions.sh "$@"; }

A1=11111111-aaaa-4000-8000-000000000001; A2=22222222-bbbb-4000-8000-000000000002; A3=33333333-cccc-4000-8000-000000000003
O1=0000000a-0000-4000-8000-00000000000a; O2=0000000b-0000-4000-8000-00000000000b

# desk <account> <org> <n> <json fields>: one desktop file local_<made-up uuid>.json
desk() {
  local dir="$base/$1/$2" id; id="local_dddddddd-0000-4000-8000-$(printf '%012d' "$3")"; mkdir -p "$dir"
  jq -n --argjson f "$4" --argjson la "$(( (now - 7200) * 1000 ))" \
    '{sessionId: "x", title: "Task", cwd: "/work/shop", branch: "claude/x", isArchived: false, prs: [],
      lastActivityAt: $la, interruptedAwaitingPerson: null, postTurnSummary: {status_category: "completed", needs_action: ""},
      cliSessionId: "cccccccc-0000-4000-8000-000000000000"} + $f' > "$dir/$id.json"
}
# live <pid> <host n> <cli id> <status>
live() {
  jq -n --argjson pid "$1" --arg h "local_dddddddd-0000-4000-8000-$(printf '%012d' "$2")" --arg s "$3" --arg st "$4" \
    '{pid: $pid, sessionId: $s, hostSessionId: $h, status: $st}' > "$tmp/live/$1.json"
}
M='{"state":"MERGED","prNumber":1}'; C='{"state":"CLOSED","prNumber":2}'; O='{"state":"OPEN","prNumber":3}'

desk $A1 $O1 1 "{\"title\":\"Merged one\",\"prs\":[$M]}"                                   # done
desk $A1 $O1 2 "{\"title\":\"Merged and closed\",\"prs\":[$M,$C],\"cwd\":\"/work/blog\"}"    # done
desk $A1 $O1 3 "{\"title\":\"One still open\",\"prs\":[$M,$O]}"                             # open
desk $A1 $O1 4 "{\"title\":\"Asks you\",\"prs\":[$M],\"interruptedAwaitingPerson\":{\"kind\":\"q\"}}"  # waiting
desk $A1 $O1 5 "{\"title\":\"Busy\",\"prs\":[$M],\"cliSessionId\":\"cccccccc-0000-4000-8000-000000000005\"}"  # running (live, busy)
desk $A1 $O1 6 "{\"title\":\"Review ready\",\"prs\":[$M],\"postTurnSummary\":{\"status_category\":\"review_ready\"}}"
desk $A1 $O1 7 "{\"title\":\"Blocked\",\"prs\":[$C],\"postTurnSummary\":{\"status_category\":\"blocked\"}}"
desk $A1 $O1 8 "{\"title\":\"Archived\",\"prs\":[$M],\"isArchived\":true}"                  # not counted
desk $A1 $O2 9 "{\"title\":\"No PR, idle\",\"lastActivityAt\":$(( (now - 30 * 3600) * 1000 ))}"   # idle 30 h
desk $A2 $O1 10 "{\"title\":\"Needs action\",\"prs\":[$M],\"postTurnSummary\":{\"status_category\":\"completed\",\"needs_action\":\"Merge it\"}}"
desk $A2 $O1 11 "{\"title\":\"Dead pid busy\",\"prs\":[$M]}"                                # live file busy, pid gone: done
desk $A2 $O1 12 "{\"title\":\"Agents says busy\",\"prs\":[$M],\"cliSessionId\":\"cccccccc-0000-4000-8000-000000000012\"}"
desk $A2 $O1 13 "{\"title\":\"Waits live\",\"prs\":[$M]}"
desk $A2 $O1 14 "{\"title\":\"Idle process\",\"prs\":[$M]}"                                 # alive but idle: done
desk $A3 $O2 15 "{\"title\":\"\",\"cwd\":\"/work/api\",\"prs\":[{\"state\":\"merged\",\"prNumber\":4}]}"  # lower case state
echo '{broken' > "$base/$A2/$O1/local_dddddddd-0000-4000-8000-999999999999.json"
echo '[1,2]' > "$base/$A2/$O1/local_dddddddd-0000-4000-8000-999999999998.json"
echo '{"isArchived":false,"title":"Not a local file","prs":[{"state":"MERGED"}]}' > "$base/$A2/$O1/deleted_dddddddd.json"
echo 'SECRET-KEY-MATERIAL' > "$base/$A2/$O1/local_x.key"
echo 'SECRET-KEY-MATERIAL' > "$tmp/live/501.0123abcd.key"

live 501 5 cccccccc-0000-4000-8000-000000000005 busy
live 502 11 cccccccc-0000-4000-8000-000000000011 busy       # dead
live 503 13 cccccccc-0000-4000-8000-000000000013 waiting
live 504 14 cccccccc-0000-4000-8000-000000000014 idle
printf '501\n503\n504\n' > "$tmp/fx/alive"
echo '[{"sessionId":"cccccccc-0000-4000-8000-000000000012","status":"busy","pid":9}]' > "$tmp/fx/agents.json"
echo "{\"orgId\":\"$O2\",\"email\":\"someone@example.invalid\",\"orgName\":\"Example org\"}" > "$tmp/fx/auth.json"

# The files must not change: a checksum of the whole tree before and after.
sum() { find "$base" "$tmp/live" -type f -exec cksum {} + | sort; }
before="$(sum)"
j="$(d --json)" || fail "json runs" "exit $?"
expect "files untouched" "$(sum)" "$before"

st() { jq -r --arg t "$1" '[.accounts[].sessions[] | select(.title == $t) | .state] | join(",")' <<<"$j"; }
expect "merged is done" "$(st 'Merged one')" "done"
expect "merged and closed is done" "$(st 'Merged and closed')" "done"
expect "an open PR is not done" "$(st 'One still open')" open
expect "interruptedAwaitingPerson waits" "$(st 'Asks you')" waiting
expect "live busy runs" "$(st 'Busy')" running
expect "review_ready is not done" "$(st 'Review ready')" review
expect "blocked is not done" "$(st 'Blocked')" blocked
expect "archived is left out" "$(st 'Archived')" ""
expect "no PR, completed: idle" "$(st 'No PR, idle')" idle
expect "needs_action waits" "$(st 'Needs action')" waiting
expect "a dead pid does not count as busy" "$(st 'Dead pid busy')" "done"
expect "claude agents busy runs" "$(st 'Agents says busy')" running
expect "live waiting waits" "$(st 'Waits live')" waiting
expect "an idle process is done" "$(st 'Idle process')" "done"
expect "lower-case state is read" "$(st '')" "done"
expect "deleted_ and broken files are skipped" "$(jq -r '[.accounts[].sessions[] | select(.title == "Not a local file")] | length' <<<"$j")" 0

expect "totals" "$(jq -c '.totals' <<<"$j")" '{"accounts":3,"open":14,"done":5,"waiting":3,"running":2,"stopped":0,"scheduledNotes":0,"closable":1,"accountsWithDone":3}'
expect "per account" "$(jq -c '[.accounts[] | [.open, .done, .waiting, .running, .idle]]' <<<"$j")" '[[8,2,1,1,1],[5,2,2,1,0],[1,1,0,0,0]]'
expect "idle hours" "$(jq -r '[.accounts[].sessions[] | select(.title == "No PR, idle") | .idleHours][0]' <<<"$j")" 30
expect "fallback labels, sorted" "$(jq -c '[.accounts[].label]' <<<"$j")" '["Account 1 (11111111)","Account 2 (22222222)","Account 3 (33333333)"]'
expect "active marks every account with the org" "$(jq -c '[.accounts[].active]' <<<"$j")" '[true,false,true]'
expect "ambiguous active" "$(jq -r '.activeAmbiguous' <<<"$j")" true
expect "hint" "$(jq -r '.hint | test("Auto-archive")' <<<"$j")" true
case "$j" in *example.invalid*|*"Example org"*|*SECRET*) fail "no email, org name or key material" "found in output" ;; *) ok "no email, org name or key material" ;; esac

# labels from the config; a wrong type is ignored
echo "{\"labels\":{\"$A2\":\"Work\",\"$A3\":7}}" > "$DEPLOYS_CONFIG/desktop-sessions.json"
expect "label from config" "$(d --json | jq -c '[.accounts[].label]')" '["Account 1 (11111111)","Work","Account 3 (33333333)"]'

t="$(d)"
case "$t" in *"done, still open: 5"*) ok "text: summary line" ;; *) fail "text: summary line" "$t" ;; esac
case "$t" in *"Work: 5 open, 2 done but open, 2 waiting on you, 0 stopped, 1 running"*) ok "text: account line" ;; *) fail "text: account line" "$t" ;; esac
case "$t" in *"done     Merged one"*) ok "text: done row" ;; *) fail "text: done row" "$t" ;; esac
case "$t" in *"Auto-archive sessions when their pull request closes"*) ok "text: archive hint" ;; *) fail "text: archive hint" "$t" ;; esac
case "$t" in *"(signed in now)"*) ok "text: active mark" ;; *) fail "text: active mark" "$t" ;; esac

# through deploys
expect "deploys desktop-sessions --json" "$(./deploys desktop-sessions --json | jq -r '.totals.done')" 5
./deploys desktop-sessions nonsense >/dev/null 2>&1; expect "unknown subcommand" "$?" 2

# no folder at all
expect "no base folder" "$(DEPLOYS_DESKTOP_SESSIONS_BASE="$tmp/none" d --json | jq -c '.totals')" '{"accounts":0,"open":0,"done":0,"waiting":0,"running":0,"stopped":0,"scheduledNotes":0,"closable":0,"accountsWithDone":0}'

# A scheduled run that ended and left a note waits on nobody: idle, never stopped and never closable. One whose
# process is still there, or that asked a question, waits.
keep="$base"; base="$tmp/notes"
note='"scheduledTaskId":"nightly","postTurnSummary":{"status_category":"blocked","needs_action":"Sign in again"}'
old30="\"lastActivityAt\":$(( (now - 30 * 3600) * 1000 ))"
desk $A1 $O1 41 "{\"title\":\"Ended run\",$note,$old30}"
desk $A1 $O1 42 "{\"title\":\"Live run\",$note,$old30}"; live "$$" 42 "cccccccc-0000-4000-8000-000000000042" idle
desk $A1 $O1 43 "{\"title\":\"Asking run\",$note,$old30,\"interruptedAwaitingPerson\":{\"kind\":\"q\"}}"
echo "$$" >> "$tmp/fx/alive"
notes="$(DEPLOYS_DESKTOP_SESSIONS_BASE="$base" d --json)"
expect "scheduled notes: states" "$(jq -c '[.accounts[].sessions[] | {(.title): [.state, .closable]}] | add | [."Ended run", ."Live run", ."Asking run"]' <<<"$notes")" \
  '[["idle",false],["waiting",false],["waiting",false]]'
expect "scheduled notes: counted apart" "$(jq -c '[.totals.waiting, .totals.scheduledNotes]' <<<"$notes")" '[2,1]'
rm -f "$tmp/live/$$.json"; base="$keep"

expect "no fixture answers" "$(rm -f "$tmp/fx/agents.json" "$tmp/fx/auth.json"; d --json | jq -c '[.accounts[].active]')" '[false,false,false]'

# Stopped sessions: a fourth account with transcripts (DEPLOYS_CLAUDE_PROJECTS).
export DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"; mkdir -p "$tmp/projects/-work-x"
A4=44444444-dddd-4000-8000-000000000004
# tr <n> <minutes ago> <jsonl lines...>: the transcript of cli id cccccccc-...-00000000020n
tr() {
  local f ago="$2"; f="$tmp/projects/-work-x/cccccccc-0000-4000-8000-0000000002$(printf '%02d' "$1").jsonl"; shift 2
  printf '%s\n' "$@" > "$f"; perl -e 'utime $ARGV[0], $ARGV[0], $ARGV[1]' "$((now - ago * 60))" "$f"
}
cli() { echo "\"cliSessionId\":\"cccccccc-0000-4000-8000-0000000002$(printf '%02d' "$1")\""; }
old="\"lastActivityAt\":$(( (now - 3 * 3600) * 1000 ))"
U='{"type":"user","uuid":"u1","message":{"content":"Do the thing"}}'
AT='{"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"All done."}]}}'
STOP='{"type":"system","subtype":"stop_hook_summary","uuid":"s1"}'
LIM='{"type":"assistant","uuid":"lim1","isApiErrorMessage":true,"error":"rate_limit","message":{"content":[{"type":"text","text":"You hit your weekly limit · resets Dec 1 at 11am (Europe/Example)"}]}}'
ERR='{"type":"system","subtype":"api_error","uuid":"err1","level":"error"}'
TU='{"type":"assistant","uuid":"tu1","message":{"content":[{"type":"tool_use","name":"Bash","input":{}}]}}'
TR='{"type":"user","uuid":"tr1","message":{"content":[{"type":"tool_result","content":"ok"}]}}'
INT='{"type":"user","uuid":"int1","message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]}}'
NOISE='{"type":"cost-state"}'
desk $A4 $O1 20 "{\"title\":\"Limit\",$(cli 20),$old}";            tr 20 120 "$U" "$LIM" "$NOISE"
desk $A4 $O1 21 "{\"title\":\"Api error\",$(cli 21),$old}";        tr 21 120 "$U" "$AT" "$ERR" '{"type":"api-request"}'
desk $A4 $O1 22 "{\"title\":\"Cut off\",$(cli 22),$old}";          tr 22 120 "$U" "$TU" "$TR"
desk $A4 $O1 23 "{\"title\":\"User stopped\",$(cli 23),$old}";     tr 23 120 "$U" "$TU" "$INT"
desk $A4 $O1 24 "{\"title\":\"Finished\",$(cli 24),$old}";         tr 24 120 "$U" "$AT" "$STOP" "$NOISE"
desk $A4 $O1 25 "{\"title\":\"Tool pending\",$(cli 25),$old}";     tr 25 120 "$U" "$TU"
desk $A4 $O1 26 "{\"title\":\"Asks, then error\",$(cli 26),$old,\"postTurnSummary\":{\"status_category\":\"blocked\",\"needs_action\":\"Pick one\"}}"; tr 26 120 "$U" "$ERR"
desk $A4 $O1 27 "{\"title\":\"Done, then error\",$(cli 27),$old,\"prs\":[$M]}"; tr 27 120 "$U" "$ERR"
desk $A4 $O1 28 "{\"title\":\"Fresh error\",$(cli 28),\"lastActivityAt\":$(( (now - 120) * 1000 ))}"; tr 28 2 "$U" "$ERR"
desk $A4 $O1 30 "{\"title\":\"Notice after the turn\",$(cli 30),$old}"; tr 30 120 "$U" "$AT" "$STOP" '{"type":"user","uuid":"n1","message":{"content":"<task-notification>\\n<task-id>x</task-id>"}}'
desk $A4 $O1 29 "{\"title\":\"Broken tail\",$(cli 29),$old}";      tr 29 120 'not json' "$U" '{"type":"assistant","uu'
jt="$(find "$tmp/projects" -type f -exec cksum {} + | sort)"
j="$(d --json)"
expect "transcripts untouched" "$(find "$tmp/projects" -type f -exec cksum {} + | sort)" "$jt"
s4() { jq -r --arg t "$1" '[.accounts[].sessions[] | select(.title == $t) | "\(.state):\(.stopReason // "")"] | join(",")' <<<"$j"; }
expect "usage limit is stopped" "$(s4 Limit)" "stopped:limit"
expect "limit note" "$(jq -r '[.accounts[].sessions[] | select(.title == "Limit") | .stopNote][0]' <<<"$j")" "resets Dec 1 at 11am (Europe/Example)"
expect "api error is stopped" "$(s4 'Api error')" "stopped:error"
expect "a tool result without an answer is stopped" "$(s4 'Cut off')" "stopped:cut"
expect "stopped by the person: not stopped" "$(s4 'User stopped')" "idle:"
expect "user-stopped is marked" "$(jq -r '[.accounts[].sessions[] | select(.title == "User stopped") | .userStopped][0]' <<<"$j")" true
expect "a finished turn is not stopped" "$(s4 Finished)" "idle:"
expect "a pending tool call is left alone" "$(s4 'Tool pending')" "idle:"
expect "waiting beats stopped" "$(s4 'Asks, then error')" "waiting:"
expect "done beats stopped" "$(s4 'Done, then error')" "done:"
expect "under stoppedMin: not yet" "$(s4 'Fresh error')" "idle:"
expect "a task notice after a finished turn is no stop" "$(s4 'Notice after the turn')" "idle:"
expect "a broken tail line is skipped" "$(s4 'Broken tail')" "stopped:cut"
expect "stop key is the last entry" "$(jq -r '[.accounts[].sessions[] | select(.title == "Api error") | .stopKey][0]' <<<"$j")" err1
expect "open link" "$(jq -r '[.accounts[].sessions[] | select(.title == "Limit") | .openUrl][0]' <<<"$j")" "claude://claude.ai/epitaxy/local_dddddddd-0000-4000-8000-000000000020"
expect "stopped per account" "$(jq -r '.accounts[] | select(.id == "'"$A4"'") | .stopped' <<<"$j")" 4
case "$j" in *"Do the thing"*|*"All done."*) fail "no conversation text in the output" "found" ;; *) ok "no conversation text in the output" ;; esac

# --- wake: stopped sessions get one "weiter" (not started by it) through the control inbox; never one the person stopped
cid() { echo "cccccccc-0000-4000-8000-0000000002$1"; }
wj="$(d wake run --json)"
expect "wake: due now are the error and the cut-off ones" "$(jq -c '[.[] | select(.due) | .title] | sort' <<<"$wj")" '["Api error","Broken tail","Cut off"]'
expect "wake: the limit waits for its reset (11am + 2 min)" "$(jq -r '.[] | select(.title == "Limit") | [.due, .dueAt] | @tsv' <<<"$wj")" "false	$((1800000000 + 3 * 3600 + 120))"
case "$(jq -r '.[].title' <<<"$wj")" in *"User stopped"*) fail "wake: never one the person stopped" "$wj" ;; *) ok "wake: never one the person stopped" ;; esac
o="$(d wake run)"
case "$o" in *"Would leave \"weiter\" for 3 now"*"Add --yes"*) ok "wake run without --yes only lists" ;; *) fail "wake run without --yes only lists" "$o" ;; esac
[ ! -d "$DEPLOYS_CONFIG/control/inbox" ] && ok "wake: nothing handed over without --yes" || fail "wake: nothing handed over without --yes" "inbox exists"
bw="$(sum)"
o="$(d wake run --yes)"
case "$o" in *"Left \"weiter\" for 3. No session was started"*) ok "wake --yes wakes the three due" ;; *) fail "wake --yes wakes the three due" "$o" ;; esac
expect "wake: one inbox message each, the word weiter" "$(cat "$DEPLOYS_CONFIG/control/inbox/$(cid 21).jsonl" "$DEPLOYS_CONFIG/control/inbox/$(cid 22).jsonl" "$DEPLOYS_CONFIG/control/inbox/$(cid 29).jsonl" | jq -r '.text[0:6]' | sort -u)" "weiter"
expect "wake: marked as written by Deploy Center (dropped when old)" "$(jq -r .from "$DEPLOYS_CONFIG/control/inbox/$(cid 21).jsonl")" "auto"
expect "wake: the inbox is the user's own" "$(stat -c %a "$DEPLOYS_CONFIG/control/inbox/$(cid 21).jsonl" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/control/inbox/$(cid 21).jsonl")" 600
[ ! -e "$DEPLOYS_CONFIG/control/inbox/$(cid 23).jsonl" ] && ok "wake: the user-stopped one got nothing" || fail "wake: the user-stopped one got nothing" "inbox file"
expect "wake: the Claude app's files are untouched" "$(sum)" "$bw"
expect "wake: once per stop point" "$(d wake run --yes)" "Left \"weiter\" for 0. No session was started: it is read at a session's next step, so send a stopped one a message yourself."
expect "wake: after the reset the limit is due (and the fresh error by now)" "$(DEPLOYS_DESKTOP_SESSIONS_NOW=$((now + 3 * 3600 + 300)) d wake run --json | jq -c '[.[] | select(.due) | .title] | sort')" '["Fresh error","Limit"]'
expect "wake: nothing is reported as woken" "$(DEPLOYS_DESKTOP_SESSIONS_NOW=$((now + 3 * 3600 + 300)) d wake run --yes --json | jq -c '[.woken, .queued]')" "[0,2]"
# A damaged state file: who was woken is unknown, so nobody is, in this run or the next.
st="$DEPLOYS_CONFIG/wake-state.json"; printf '{"cut' > "$st"
later() { DEPLOYS_DESKTOP_SESSIONS_NOW=$((now + 9 * 3600)) d wake run "$@"; }
expect "wake: a damaged state file lists nobody" "$(later --json 2>/dev/null)" "[]"
expect "wake: a damaged state file wakes nobody and says so" "$(later --yes 2>&1 | grep -c 'cannot be read: nobody is woken')" 1
expect "wake: the damaged file is kept" "$(cat "$st".damaged.*)" '{"cut'
expect "wake: the next run does not wake them again" "$(later --yes)" "Left \"weiter\" for 0. No session was started: it is read at a session's next step, so send a stopped one a message yourself."
expect "wake: switch off by default" "$(d wake status)" "Wake stopped sessions: off"
expect "wake: a wrong word is a usage error" "$(d wake maybe >/dev/null 2>&1; echo $?)" 2
# the switch: a launchd job through deploys (a stand-in launchctl, a made-up LaunchAgents folder)
mkdir -p "$tmp/lc" "$tmp/agents"; printf '#!/bin/bash\n# after bootout, print finds nothing (job_off checks that the job is really unloaded)\ncase "$1" in bootstrap) rm -f "$(dirname "$0")/gone" ;; bootout) : > "$(dirname "$0")/gone" ;; print) [ ! -e "$(dirname "$0")/gone" ] || exit 1 ;; esac\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
wk() { PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" ./deploys desktop-sessions wake "$@"; }
wk on >/dev/null 2>&1
expect "wake on: the job runs wake run --yes" "$(grep -c '<string>wake</string>' "$tmp/agents/app.deploycenter.wake.plist" 2>/dev/null):$(grep -c '<string>--yes</string>' "$tmp/agents/app.deploycenter.wake.plist" 2>/dev/null)" "1:1"
expect "wake status: on" "$(wk status 2>&1)" "Wake stopped sessions: on"
wk off >/dev/null 2>&1
expect "wake off: the job is gone" "$([ -e "$tmp/agents/app.deploycenter.wake.plist" ] && echo there || echo gone)" "gone"
# the reset time from the note
rs() { ( . lib/desktopsessions.sh; TZ=UTC dsess_reset_at "$1" "$2" ); }
expect "reset: 3pm the same day" "$(rs 1800000000 'resets 3pm')" "$((1800000000 + 7 * 3600))"
expect "reset: 7am is the next day" "$(rs 1800000000 'resets 7am')" "$((1800000000 + 23 * 3600))"
expect "reset: 12:30am" "$(rs 1800000000 'resets 12:30am')" "$((1800000000 + 16 * 3600 + 1800))"
expect "reset: in the note's zone" "$(rs 1800000000 'resets 10am (Europe/Berlin)')" "$((1800000000 + 1 * 3600))"
expect "reset: no time, nothing" "$(rs 1800000000 'resets soon')" ""
echo "{\"stoppedMin\":180}" > "$DEPLOYS_CONFIG/desktop-sessions.json"
expect "stoppedMin from the config" "$(d --json | jq -r '.totals.stopped')" 0
case "$(d)" in *"stopped  Limit"*) fail "text: stopped row" "shown above stoppedMin" ;; *) ok "text: stopped row hidden under stoppedMin" ;; esac
rm -f "$DEPLOYS_CONFIG/desktop-sessions.json"
case "$(d)" in *"stopped  Limit — shop — limit (resets Dec 1 at 11am (Europe/Example)) — open: claude://"*) ok "text: stopped row" ;; *) fail "text: stopped row" "$(d)" ;; esac

# The signed-in account from ~/.claude.json (accountUuid) wins over the org guess.
echo "{\"oauthAccount\":{\"accountUuid\":\"$A2\",\"emailAddress\":\"someone@example.invalid\"}}" > "$tmp/fx/claude.json"
expect "active by account uuid" "$(d --json | jq -c '[[.accounts[].active], .activeAmbiguous]')" '[[false,true,false,false],false]'
case "$(d --json)" in *example.invalid*) fail "no email from claude.json" "found" ;; *) ok "no email from claude.json" ;; esac

# The nudge switch: on when missing, off and on again, nothing else in the file.
expect "nudge: on when missing" "$(d nudge status | head -1)" "Keep idle sessions going: on"
d nudge off >/dev/null
expect "nudge: off" "$(d nudge status | head -1)" "Keep idle sessions going: off"
expect "nudge: file" "$(jq -c . "$DEPLOYS_CONFIG/nudge.json")" '{"enabled":false}'
d nudge on >/dev/null
expect "nudge: on again" "$(jq -r .enabled "$DEPLOYS_CONFIG/nudge.json")" true
d nudge maybe >/dev/null 2>&1; expect "nudge: bad value is a usage error" "$?" 2
# Window and interval keep the other keys; due honours off, the window and the interval.
d nudge every 45 >/dev/null; d nudge window 00:00 24:00 >/dev/null
expect "nudge: keys kept" "$(jq -c '{enabled, from, to, everyMin}' "$DEPLOYS_CONFIG/nudge.json")" '{"enabled":true,"from":"00:00","to":"24:00","everyMin":45}'
d nudge every 5 >/dev/null 2>&1; expect "nudge: interval too short" "$?" 2
d nudge window 25:00 08:00 >/dev/null 2>&1; expect "nudge: bad time" "$?" 2
expect "nudge: due first" "$(d nudge due)" due
expect "nudge: not due right after" "$(d nudge due | cut -d: -f1)" "not due"
d nudge off >/dev/null; expect "nudge: off is not due" "$(d nudge due)" "not due: off"
d nudge on >/dev/null; jq '.lastRun = 0' "$DEPLOYS_CONFIG/nudge.json" > "$DEPLOYS_CONFIG/n.tmp" && mv "$DEPLOYS_CONFIG/n.tmp" "$DEPLOYS_CONFIG/nudge.json"
h="$(date +%H)"; nh=$(( (10#$h + 1) % 24 )); nh2=$(( (10#$h + 2) % 24 ))
d nudge window "$(printf %02d $nh):00" "$(printf %02d $nh2):00" >/dev/null
expect "nudge: outside the window" "$(d nudge due | cut -d' ' -f1-3)" "not due: outside"
d nudge window always >/dev/null

echo
# --- close: candidates, threshold, confirmation (the fixture sends no signal: nothing real is ended) ---
desk $A3 $O2 16 "{\"title\":\"Pinned done\",\"prs\":[$M],\"pinned\":true}"
cand() { d --json "$@" | jq -r '[.candidates[].title] | sort | join(",")'; }
expect "default threshold is 4 h" "$(d --json | jq -r '.idleHours')" 4
expect "at 4 h: only the long idle one without a PR" "$(cand)" "No PR, idle"
c1="$(cand --idle-hours 1)"
case ",$c1," in *",Merged one,"*) case "$c1" in *"Idle process"*) ok "1 h: done sessions count" ;; *) fail "1 h: done sessions count" "$c1" ;; esac ;; *) fail "1 h: done sessions count" "$c1" ;; esac
for t in "One still open" "Asks you" "Busy" "Review ready" "Blocked" "Needs action" "Waits live" "Pinned done" "Tool pending"; do
  case ",$c1," in *",$t,"*) fail "never a candidate: $t" "$c1" ;; *) ok "never a candidate: $t" ;; esac
done
expect "pid of the live candidate" "$(d --json --idle-hours 1 | jq -r '.candidates[] | select(.title == "Idle process") | .pid')" 504
expect "--idle-hours needs a number" "$(d close --idle-hours x >/dev/null 2>&1; echo $?)" 2
expect "--idle-hours 00 is refused (every session would be ready)" "$(d close --idle-hours 00 >/dev/null 2>&1; echo $?)" 2
expect "--idle-hours 00 before the subcommand too" "$(d --idle-hours 00 >/dev/null 2>&1; echo $?)" 2
b2="$(sum)"
o="$(d close --idle-hours 1)"
case "$o" in *"Would end 1 of"*"Add --yes"*) ok "close without --yes only lists" ;; *) fail "close without --yes only lists" "$o" ;; esac
o="$(d close --idle-hours 1 --yes)"
case "$o" in *"Ended pid 504"*"Archiving stays with the Claude app"*) ok "close --yes ends the live one only" ;; *) fail "close --yes ends the live one only" "$o" ;; esac
expect "files untouched by close" "$(sum)" "$b2"
# --- the archive queue: it writes only its own file, never the Claude app's
ID1=local_dddddddd-0000-4000-8000-000000000001; ID3=local_dddddddd-0000-4000-8000-000000000003; ID5=local_dddddddd-0000-4000-8000-000000000005
b3="$(sum)"
expect "archive: an id that is not an id is a wrong call" "$(d archive 'local_x;rm' >/dev/null 2>&1; echo $?)" 2
o="$(d archive $ID3 $ID5 2>&1)"
case "$o" in *"Not queued: $ID3"*"Not queued: $ID5"*"Queued 0"*) ok "archive: open and running sessions are refused" ;; *) fail "archive: open and running sessions are refused" "$o" ;; esac
expect "archive: nothing refused is written" "$(d archive --status | jq length)" 0
o="$(d archive $ID1 2>&1)"
case "$o" in *"Queued 1"*) ok "archive: a finished session is queued" ;; *) fail "archive: a finished session is queued" "$o" ;; esac
d archive $ID1 >/dev/null 2>&1
expect "archive: queued once" "$(d archive --status | jq length)" 1
expect "archive: the entry says pending and names the account" "$(d archive --status | jq -r '.[0] | [.state, (.account | length > 0), (.accountId | length > 0)] | join(",")')" "pending,true,true"
expect "archive: the queue file holds only its fields" "$(jq -r '.queue[0] | keys | join(",")' "$DEPLOYS_CONFIG/archive-queue.json")" "account,accountId,id,queuedAt,title"
p="$(d archive --prompt 2>&1)"
case "$p" in *"archive_session"*"$ID1"*) ok "archive: the prompt names the id and the tool" ;; *"Nothing queued for the signed-in account"*) ok "archive: the prompt waits for the signed-in account" ;; *) fail "archive: the prompt" "$p" ;; esac
case "$p" in *"Merged one"*) fail "archive: the prompt carries no titles" "$p" ;; *) ok "archive: the prompt carries no titles" ;; esac
expect "archive: the Claude app's files are untouched" "$(sum)" "$b3"
# once the session's own file says isArchived, the entry says archived
f="$(find "$base" -name "$ID1.json")"; jq '.isArchived = true' "$f" > "$f.new" && mv "$f.new" "$f"
expect "archive: archived once the file says so" "$(d archive --status | jq -r '.[0].state')" "archived"
DEPLOYS_JOURNAL="$tmp/aj.jsonl" bash ./deploys desktop-sessions archive $ID1 >/dev/null 2>&1
expect "archive: an archived session is noted before it leaves the queue" "$(grep -c "Session $ID1 is archived" "$tmp/aj.jsonl" 2>/dev/null):$(d archive --status | jq length)" "1:0"

# --- the auto-archive warning (off until turned on; once per account and change)
wb="$tmp/warnbase"; A9=99999999-eeee-4000-8000-000000000009; mkdir -p "$wb/$A9/$O1" "$tmp/wfx" "$tmp/wcfg"
echo '{"title":"T","prs":[]}' > "$wb/$A9/$O1/local_dddddddd-0000-4000-8000-000000000099.json"
cp "$tmp/fx/"* "$tmp/wfx/" 2>/dev/null || true
w() { DEPLOYS_CONFIG="$tmp/wcfg" DEPLOYS_DESKTOP_SESSIONS_BASE="$wb" DEPLOYS_DESKTOP_SESSIONS_FIXTURE="$tmp/wfx" DEPLOYS_NOTIFY=0 \
      DEPLOYS_NOTIFY_CMD="cat >> '$tmp/told'" bash lib/desktopsessions.sh "$@"; }
told() { grep -c . "$tmp/told" 2>/dev/null || echo 0; }
echo '{"preferences":{"ccAutoArchiveOnPrClose":false}}' > "$tmp/wfx/desktop_config.json"
expect "warn: off by default" "$(w warn)" "Warn when auto-archive after a PR merge is off in a Claude account: off"
w --json >/dev/null
expect "warn: nothing told while the switch is off" "$(told)" 0
expect "warn: the JSON says the switch is off" "$(w --json | jq -c '[.warnAutoArchive, .archiveWarnings]')" '[false,[]]'
echo '{"labels":{"x":"Work"},"idleHours":6}' > "$tmp/wcfg/desktop-sessions.json"
w warn on >/dev/null
expect "warn: on keeps the other keys" "$(jq -c '[.labels.x, .idleHours, .warnAutoArchive]' "$tmp/wcfg/desktop-sessions.json")" '["Work",6,true]'
expect "warn: the account is named in the JSON once" "$(w --json | jq -r '.archiveWarnings | length')" 1
expect "warn: one notification" "$(told)" 1
case "$(cat "$tmp/told")" in *"auto-archive after a PR merge is off"*"Settings → Claude Code"*) ok "warn: the notification says where the setting is" ;; *) fail "warn: says where" "$(cat "$tmp/told")" ;; esac
w --json >/dev/null; w >/dev/null
expect "warn: not again for the same setting" "$(told)" 1
echo '{"preferences":{"ccAutoArchiveOnPrClose":true}}' > "$tmp/wfx/desktop_config.json"; w --json >/dev/null
expect "warn: nothing while it is on" "$(told)" 1
echo '{"preferences":{"ccAutoArchiveOnPrClose":false}}' > "$tmp/wfx/desktop_config.json"; w --json >/dev/null
expect "warn: told again after it was turned off again" "$(told)" 2
echo '{"preferences":{"ccAutoArchiveOnPrClose":true}}' > "$tmp/wfx/desktop_config.json"; w --json >/dev/null
echo '{"preferences":{"ccAutoArchiveOnPrClose":false}}' > "$tmp/wfx/desktop_config.json"; DEPLOYS_READONLY=1 w --json >/dev/null
expect "warn: a read-only run tells nothing" "$(told)" 2
w warn off >/dev/null; w --json >/dev/null
expect "warn: off again tells nothing" "$(told)" 2
expect "warn: a wrong word is a usage error" "$(w warn maybe >/dev/null 2>&1; echo $?)" 2

# today: finished since midnight, archived included; blocked without a merged PR and yesterday's are not
tj="$(DEPLOYS_DESKTOP_SESSIONS_MIDNIGHT=$((now - 10 * 3600)) d today --json)"
has() { jq -e --arg t "$1" 'any(.sessions[]; .title == $t)' <<<"$tj" >/dev/null && echo yes || echo no; }
expect "today: an archived session that finished counts" "$(has Archived)" yes
expect "today: review_ready counts" "$(has 'Review ready')" yes
expect "today: blocked without a merged PR does not" "$(has Blocked)" no
expect "today: one before midnight does not" "$(has 'No PR, idle')" no
expect "today: count matches the list" "$(jq '.count == (.sessions | length)' <<<"$tj")" true
expect "today: newest first" "$(jq '[.sessions[].time] | . == (sort | reverse)' <<<"$tj")" true
expect "today: the folder is the last part of cwd" "$(jq -r '.sessions[] | select(.title == "Merged and closed") | .folder' <<<"$tj")" blog
expect "today: nothing finished says so" "$(DEPLOYS_DESKTOP_SESSIONS_MIDNIGHT=$((now + 60)) d today)" "No Claude session finished today yet."

# cloud sessions: a repo that gh cannot read (offline, not signed in) keeps the old state, marked stale, never "no PR"
cb="$tmp/cloudbase"; cr="$tmp/cloudrepo"; mkdir -p "$cb/acc/org" "$tmp/ghbin" "$tmp/cloudcfg"; git init -q "$cr"
jq -n --arg d "$cr" '{cloudSpawnedTasks:[{sessionId:"session_Done1",taskId:"t1",title:"Finished work"}], originCwd:$d}' > "$cb/acc/org/local_cccccccc-0000-4000-8000-000000000001.json"
printf '#!/bin/sh\necho '"'"'[{"number":7,"state":"MERGED","body":"https://claude.ai/code/session_Done1"}]'"'"'\n' > "$tmp/ghbin/gh"; chmod +x "$tmp/ghbin/gh"
cloud() { PATH="$tmp/ghbin:$PATH" DEPLOYS_DESKTOP_SESSIONS_BASE="$cb" DEPLOYS_CONFIG="$tmp/cloudcfg" CONFIG_DIR="$tmp/cloudcfg" DEPLOYS_DESKTOP_SESSIONS_FIXTURE='' bash lib/desktopsessions.sh cloud "$@"; }
cloud refresh >/dev/null 2>&1
expect "cloud: a readable repo gives done" "$(cloud --json 2>/dev/null | jq -r '.sessions[0].state')" "done"
printf '#!/bin/sh\nexit 1\n' > "$tmp/ghbin/gh"
cloud refresh >/dev/null 2>&1
expect "cloud: the sessions of an unreadable repo are named" "$(cloud --json 2>/dev/null | jq -c '.unreadable')" '["session_Done1"]'
expect "cloud: an unreadable repo keeps done, marked stale" "$(cloud --json 2>/dev/null | jq -r '.sessions[0] | [.state, .stale] | join(" ")')" "done true"
expect "cloud: and says which sessions and repos it could not check" "$(cloud --json 2>/dev/null | jq -c '[.unchecked, .unreadable]')" '[["session_Done1"],["cloudrepo"]]'
expect "cloud: the text says it too" "$(cloud 2>/dev/null | grep -c 'could not be checked in 1 repo')" "1"
rm "$tmp/cloudcfg/cloud-sessions.json"; cloud refresh >/dev/null 2>&1
expect "cloud: a session never read is named too" "$(cloud --json 2>/dev/null | jq -c '[(.sessions | length), .unchecked]')" '[0,["session_Done1"]]'
printf '#!/bin/sh\necho "[]"\n' > "$tmp/ghbin/gh"
cloud refresh >/dev/null 2>&1
expect "cloud: a readable repo leaves nothing unchecked" "$(cloud --json 2>/dev/null | jq -c '[.unchecked, .unreadable]')" '[[],[]]'

# More session data than one argument list holds (about 1 MB on macOS): 16 sessions with titles of 90 000 characters.
lb="$tmp/largebase"; long="$(head -c 90000 /dev/zero | command tr '\0' a)"   # tr is a helper of this file
old=$(( (now - 30 * 3600) * 1000 ))   # numbers from 101: no live process of the tests above belongs to them
for n in 101 102 103 104 105 106 107 108 109 110 111 112 113 114 115 116; do base="$lb" desk "$A1" "$O1" "$n" "{\"title\":\"$long\",\"prs\":[$M],\"lastActivityAt\":$old}"; done
large() { DEPLOYS_DESKTOP_SESSIONS_BASE="$lb" DEPLOYS_CONFIG="$tmp/largecfg" d "$@"; }
expect "large: the list comes through" "$(large --json 2>&1 | jq -r '.totals.done' 2>&1)" 16
expect "large: close lists them" "$(large close 2>&1 | tail -n 1)" "Would end 0 of 16. Add --yes. Archiving stays with the Claude app."
expect "large: archive queues them" "$(large archive --finished 2>&1 | grep -c '^Queued 16\.')" 1
expect "large: and tells their state" "$(large archive --status 2>&1 | jq -r '[.[] | select(.state == "pending")] | length' 2>&1)" 16

[ "$fails" = 0 ] && echo "all desktop-sessions tests passed" || { echo "$fails failed"; exit 1; }

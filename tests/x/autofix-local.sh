#!/bin/bash
# Autofix on this Mac (lib/autofixlocal.sh): the run checks out, lets Claude fix, opens the PR itself, and records
# its steps and its end, so the app never shows a dead run as working.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0
DEPLOYS_LIB=1 . ./deploys; set +e
o="$tmp/o"; mkdir -p "$o/src"
git -C "$o/src" init -q -b main && echo 'x=1' > "$o/src/a.js" && git -C "$o/src" add -A && git -C "$o/src" -c user.name=t -c user.email=t@t commit -q -m init
git clone -q --bare "$o/src" "$o/remote.git"
SCAN_DIR="$tmp/scan"; CALLS="$tmp/calls"; : > "$CALLS"
gh() { case "$*" in "repo clone"*) git clone -q "$o/remote.git" "$4";; *) echo "gh $*" >> "$CALLS";; esac; }
sc_pr() { echo "pr $4" >> "$CALLS"; echo "https://github.com/me/web/pull/42"; }
FIX=1
sc_claude() { [ "$FIX" = 1 ] && echo 'x=2' > "$1/a.js"; grep -q 'project: web' "$3" && printf 'Cause: a typo in a.js\nFix: x=2\nVerified: npm run build\n'; }
fire() { printf '{"fires":[{"deployId":"d1","project":"web","platform":"vercel","repo":"me/web","sha":"abcdef1234","branch":"main","engine":"local","status":"fired","at":1,"tries":%s}]}' "${1:-1}" > "$AUTOFIX_STATE"; }
printf 'project: web\nlog\n' > "$tmp/pay"; mkdir -p "$(af_local_dir)"; cp "$tmp/pay" "$(af_local_dir)/d1.payload"

fire; ( af_local_run d1 ) >/dev/null 2>&1
expect "a fix: PR open, ended, step done" "$(jq -c '.fires[0] | [.prState, .prNumber, .step, (.localEnd != null), .fixBranch, .error]' "$AUTOFIX_STATE")" \
  '["open",42,"done",true,"claude/autofix-web-abcdef1",null]'
has "the PR is titled for af_prs" "$(cat "$CALLS")" "pr autofix(web): a typo in a.js"
expect "the branch is pushed, main untouched" "$(git -C "$o/remote.git" branch --list 'claude/autofix-*' | wc -l | tr -d ' '):$(git -C "$o/remote.git" log --oneline main | wc -l | tr -d ' ')" "1:1"
expect "the payload file is gone" "$(ls "$(af_local_dir)" | grep -c payload)" "0"

FIX=0; fire 2; cp "$tmp/pay" "$(af_local_dir)/d1.payload"; ( af_local_run d1 ) >/dev/null 2>&1
expect "no change: ended with the cause, no PR" "$(jq -c '.fires[0] | [.prState, .step, .error, .fixBranch]' "$AUTOFIX_STATE")" \
  '[null,"done","No code change: a typo in a.js","claude/autofix-web-abcdef1-r2"]'

# Ended without a fix: said once per commit, and the next run of it waits 10 min, 30 min, 1 h, then 4 h.
( af_notify() { echo "$*" >> "$tmp/told"; }; sc_claude() { :; }
  fire; for _ in 1 2; do cp "$tmp/pay" "$(af_local_dir)/d1.payload"; af_local_run d1 >/dev/null 2>&1; done )
expect "no answer: said once, counted twice" "$(grep -c 'Claude gave no answer' "$tmp/told"):$(jq -c '.fires[0] | [.noFix, .told]' "$AUTOFIX_STATE")" '1:[2,["error"]]'
due() { jq -c --argjson n "$1" '.fires[0].noFix = $n | .fires[0].localEnd = 1000' "$AUTOFIX_STATE" | af_due d1 "$2" && echo due || echo waits; }
expect "no fix: the wait grows, it never ends" "$(due 0 1001) $(due 1 1599) $(due 1 1600) $(due 2 2799) $(due 3 4600) $(due 9 15399) $(due 9 15400)" \
  "due waits due waits due waits due"
( FIX=1; sc_pr() { return 1; }; af_notify() { echo "$*" >> "$tmp/told"; }; fire 3; cp "$tmp/pay" "$(af_local_dir)/d1.payload"; af_local_run d1 >/dev/null 2>&1 )
has "no PR: the fix is kept as a patch" "$(cat "$(af_local_dir)/d1.patch")" "+x=2"
has "no PR: said, with where the patch is" "$(cat "$tmp/told")" "the fix is saved as $(af_local_dir)/d1.patch"
# Also when an earlier run of the same commit already reported another error.
: > "$tmp/told"
jq -c '.fires[0] |= (del(.localEnd) | .told = ["error"])' "$AUTOFIX_STATE" > "$tmp/s" && cp "$tmp/s" "$AUTOFIX_STATE"
( FIX=1; sc_pr() { return 1; }; af_notify() { echo "$*" >> "$tmp/told"; }; cp "$tmp/pay" "$(af_local_dir)/d1.payload"; af_local_run d1 >/dev/null 2>&1 )
has "no PR after another error: the patch is still named" "$(cat "$tmp/told")" "the fix is saved as"
# The next hand-over of the same commit keeps the count.
( af_all() { echo '[{"platform":"vercel","name":"web","repo":"me/web","latestId":"d1","latestSha":"abcdef1234","lastState":"ERROR","ref":"main"}]'; }
  af_prs() { echo '[]'; }; af_payload() { echo 'project: web'; }; af_local_start() { echo 1; }; prs_brake() { :; }; af_local_alive() { echo '[]'; }
  fire; jq -c '.fires[0] |= . + {noFix:2, told:["nochange"], localEnd:1}' "$AUTOFIX_STATE" > "$tmp/s" && cp "$tmp/s" "$AUTOFIX_STATE"
  DEPLOYS_AUTOFIX_ENGINE=local autofix_run "" vercel web >/dev/null 2>&1 )
expect "handed over again: the count stays" "$(jq -c '.fires[0] | [.tries, .noFix, .told, .pid]' "$AUTOFIX_STATE")" '[2,2,["nochange"],1]'

# a leftover branch: the same name again (tries back at 1) checks out, and an unpushed commit stays on a branch
cache="$SCAN_DIR/repos/$(sc_slug me/web)"; b=claude/autofix-web-abcdef1
g() { git -C "$cache" -c user.name=t -c user.email=t@t "$@"; }
only="$(g commit-tree -p "$b" -m unpushed "$b^{tree}")"; g update-ref "refs/heads/$b" "$only"
fire; cp "$tmp/pay" "$(af_local_dir)/d1.payload"; ( af_local_run d1 ) >/dev/null 2>&1
expect "leftover branch: the run still checks out" "$(jq -r '.fires[0].error' "$AUTOFIX_STATE")" "No code change: a typo in a.js"
expect "leftover branch: its own commit is kept" "$(g for-each-ref --contains "$only" --format=x | wc -l | tr -d ' ')" "1"

# the sync finds a retry's PR by the stored branch
st='{"fires":[{"deployId":"r","project":"web","platform":"vercel","repo":"me/web","sha":"abcdef1234","status":"fired","at":1,"fixBranch":"claude/autofix-web-abcdef1-r2"}]}'
af_prs() { [ "$3" = open ] && echo '[{"number":7,"ref":"claude/autofix-web-abcdef1-r2","url":"u","merged_at":null,"closed_at":null}]' || echo '[]'; }
now=100; all='[]'; dry=""; rc=0; af_sync_fires >/dev/null
expect "sync: the retry branch's PR is tracked" "$(echo "$st" | jq -c '.fires[0] | [.prNumber, .prState]')" '[7,"open"]'

sc_claude() { echo 'x=3' > "$1/a.js"; echo 'k' > "$1/server.pem"; printf 'Cause: a typo\nFix: x=3\n'; }
: > "$CALLS"; fire 3; cp "$tmp/pay" "$(af_local_dir)/d1.payload"; ( af_local_run d1 ) >/dev/null 2>&1
has "a secret file in the fix is not pushed" "$(jq -r '.fires[0].error' "$AUTOFIX_STATE")" "Not pushed: secret-like file: server.pem"
expect "and no PR" "$(grep -c '^pr ' "$CALLS")" "0"

# GitHub cannot be asked: counted per run, said once at the third, listed in status, gone with the next answer.
af_prs() { echo "gh: Not Found (HTTP 404)" >&2; return 1; }
st='{"fires":[]}'; said="$o/said"; : > "$said"
for now in 1 2 2 3 4; do af_ask_prs vercel web me/web open >> "$said" 2>/dev/null; done
expect "github: said once, at the third run in a row" "$(grep -c 'three runs in a row (gh: Not Found (HTTP 404))' "$said"):$(jq -c '.ghFail["vercel/web"].n' <<<"$st")" "1:4"
echo "$st" > "$AUTOFIX_STATE"
expect "github: listed in autofix status" "$(af_status_json | jq -c '.githubFailed')" '[{"platform":"vercel","project":"web","reason":"gh: Not Found (HTTP 404)","runs":4}]'
af_prs() { echo '[]'; }; af_ask_prs vercel web me/web open
expect "github: an answer clears it" "$AF_PRS $(jq -c '.ghFail' <<<"$st")" "[] {}"
st='{"fires":[],"ghFail":{"vercel/web":{"n":4},"vercel/api":{"n":3}}}'; all='[{"platform":"vercel","name":"web","lastState":"READY"},{"platform":"vercel","name":"api","lastState":"ERROR"}]'
dry=1 af_green_sweep
expect "github: a live project is no longer listed" "$(jq -c '.ghFail | keys' <<<"$st")" '["vercel/api"]'

# alive: only a running pid without an end counts
sleep 30 & sp=$!
printf '{"fires":[{"deployId":"a","engine":"local","pid":%s},{"deployId":"b","engine":"local","pid":%s,"localEnd":5},{"deployId":"c","engine":"local","pid":999999}]}' "$sp" "$sp" > "$AUTOFIX_STATE"
expect "alive: running and not ended" "$(af_local_alive)" '["a"]'
kill "$sp" 2>/dev/null
expect "engine: cloud in tests, local otherwise" "$(af_engine):$(DEPLOYS_TESTING=0 af_engine)" "cloud:local"
echo cloud > "$DEPLOYS_CONFIG/autofix-engine"; expect "engine: the file wins" "$(DEPLOYS_TESTING=0 af_engine)" "cloud"
[ "$fails" = 0 ]

#!/bin/bash
# notify/watch.sh: the journal since the last run, routed per project and event, quiet hours, bursts.
# A stand-in curl records what would be posted; nothing leaves the machine. Made-up projects only.
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
contains() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<SH
#!/bin/bash
# One line per post: the URL from the config on stdin, then the body. (The --help probe of post.sh is no post.)
case "\$*" in *--help*) exit 0 ;; esac
url="\$(sed -n 's/^url = "\(.*\)"$/\1/p')"
case "\$url" in *"\${FAKE_DOWN:-none}"*) echo "curl: (7) Failed to connect" >&2; exit 7 ;; esac
prev=""; for a in "\$@"; do case "\$a" in @*) body="\$(cat "\${a#@}")" ;; esac; prev="\$a"; done
printf '%s %s\n' "\$url" "\$body" >> "$tmp/posts"
SH
chmod +x "$tmp/bin/curl"
printf '#!/bin/sh\ncase "$1" in 1|2|4|9) echo "$1" >> "%s/slept" ;; *) exec /bin/sleep "$@" ;; esac\n' "$tmp" > "$tmp/bin/sleep"; chmod +x "$tmp/bin/sleep"   # a retry's pause takes no time here
export PATH="$tmp/bin:$PATH" DEPLOYS_CONFIG="$tmp/cfg" DEPLOYS_TZ=UTC
unset DEPLOYS_NOTIFY_URL DEPLOYS_NOTIFY_URLS DEPLOYS_NOTIFY_URL_FILE DEPLOYS_NOTIFY_FORMAT DEPLOYS_NOTIFY_TZ DEPLOYS_NOTIFY_ROUTES DEPLOYS_LANG DEPLOYS_NOTIFY_LINK
j="$tmp/journal.jsonl"
w() { notify/watch.sh --journal "$j" "$@"; }
add() { printf '%s\n' "$@" >> "$j"; }
posts() { cat "$tmp/posts" 2>/dev/null; }
# 2026-12-11 10:00 UTC
t0=1796983200

add '{"at":"2026-12-11T09:00:00Z","platform":"Vercel","name":"site-one","result":"live","seconds":80}'
export DEPLOYS_NOTIFY_URL=https://hooks.example.test/T/main
expect "first run: remembers, posts nothing" "$(w --now $t0)" "Watching the journal from now on; nothing posted the first time."
expect "first run: no post" "$(posts | wc -l | tr -d ' ')" 0
expect "nothing new: no post" "$(w --now $t0; posts | wc -l | tr -d ' ')" 0

add '{"at":"2026-12-11T10:01:00Z","platform":"Vercel","name":"site-one","result":"failed","seconds":30,"sha":"abcdef1234","by":"dev-one"}'
w --now $t0 >/dev/null
expect "a failure: one post" "$(posts | wc -l | tr -d ' ')" 1
contains "a failure: Slack blocks with who started it" "$(posts | cut -d' ' -f2- | jq -r '.blocks[1].fields[-1].text')" 'dev-one'
contains "a failure: the commit" "$(posts | cut -d' ' -f2- | jq -r '.blocks[1].fields | map(.text) | join(" ")')" 'abcdef1'
: > "$tmp/posts"
expect "the same line is not posted twice" "$(w --now $t0 >/dev/null; posts | wc -l | tr -d ' ')" 0

# Same second, a new line: still new.
add '{"at":"2026-12-11T10:01:00Z","platform":"Netlify","name":"api-two","result":"rollback"}'
w --now $t0 >/dev/null
contains "a second line in the same second is new" "$(posts)" 'api-two is Rolled back'
: > "$tmp/posts"

# Railway and Northflank: a name with one "/" (project/service) is a project like any other.
add '{"at":"2026-12-11T10:01:30Z","platform":"Railway","name":"shop/web","result":"failed"}'
w --now $t0 >/dev/null
contains "a failed project/service is posted" "$(posts)" 'shop/web'
: > "$tmp/posts"

# The CLI's own chores are not deploys.
add '{"at":"2026-12-11T10:02:00Z","platform":"cli","name":"disk","result":"live"}' '{"at":"2026-12-11T10:02:00Z","platform":"Vercel","name":"site-one","result":"preview"}'
expect "disk lines and previews are not posted" "$(w --now $t0 >/dev/null; posts | wc -l | tr -d ' ')" 0

# A burst: three at once become one list.
add '{"at":"2026-12-11T10:03:00Z","platform":"Vercel","name":"a-one","result":"live","seconds":61}' \
    '{"at":"2026-12-11T10:03:01Z","platform":"Vercel","name":"b-two","result":"live"}' \
    '{"at":"2026-12-11T10:03:02Z","platform":"Render","name":"c-three","result":"failed"}'
w --now $t0 >/dev/null
expect "a burst is one post" "$(posts | wc -l | tr -d ' ')" 1
expect "a burst: the list" "$(posts | cut -d' ' -f2- | jq -r .text)" $'Deploy Center: 3 deploys\n- a-one is live (1 min 01 s)\n- b-two is live\n- c-three failed'
: > "$tmp/posts"
add '{"at":"2026-12-11T10:04:00Z","platform":"Vercel","name":"a-one","result":"live"}' '{"at":"2026-12-11T10:04:01Z","platform":"Vercel","name":"b-two","result":"live"}'
expect "DEPLOYS_NOTIFY_BURST=2 groups two" "$(DEPLOYS_NOTIFY_BURST=2 w --now $t0 >/dev/null; posts | cut -d' ' -f2- | jq -r .text | head -1)" "Deploy Center: 2 deploys"
: > "$tmp/posts"
expect "a bad DEPLOYS_NOTIFY_BURST is refused" "$(DEPLOYS_NOTIFY_BURST=1 w --now $t0 2>&1 >/dev/null)" "DEPLOYS_NOTIFY_BURST must be a number of 2 or more"

# Routes: per project and per event, to URLs named by variables.
cat > "$tmp/routes.json" <<'JSON'
{"routes": [
  {"to": "OPS_URL", "projects": ["api-*"], "events": ["failed", "rolledback"]},
  {"to": "ALL_URL", "format": "plain"}],
 "quiet": {"from": "22:00", "to": "07:00", "except": ["failed"]}}
JSON
export OPS_URL=https://ops.example.test/hook ALL_URL=https://all.example.test/hook
add '{"at":"2026-12-11T10:05:00Z","platform":"Vercel","name":"api-two","result":"failed"}' '{"at":"2026-12-11T10:05:01Z","platform":"Vercel","name":"site-one","result":"live"}'
w --now $t0 --routes "$tmp/routes.json" >/dev/null
expect "routes: the failure goes to both, the live one only to all" "$(posts | cut -d' ' -f1 | sort | uniq -c | awk '{print $2"="$1}' | tr '\n' ' ')" "https://all.example.test/hook=2 https://ops.example.test/hook=1 "
expect "routes: a route's own format" "$(posts | grep '^https://all' | head -1 | cut -d' ' -f2- | jq -c keys)" '["text"]'
case "$(posts)" in *main*) fail "routes: the default URL is not used when routes are set" "posted" ;; *) ok "routes: the default URL is not used when routes are set" ;; esac
: > "$tmp/posts"

# Quiet hours: 23:00 UTC. A live deploy waits; a failure comes (except).
night=$((t0 + 13 * 3600))
add '{"at":"2026-12-11T22:59:00Z","platform":"Vercel","name":"site-one","result":"live"}' '{"at":"2026-12-11T22:59:30Z","platform":"Vercel","name":"api-two","result":"failed"}'
out="$(w --now $night --routes "$tmp/routes.json")"
contains "quiet: says what waits" "$out" "Quiet hours: 1 message(s) wait until they end."
expect "quiet: only the failure, to both" "$(posts | cut -d' ' -f1 | sort | tr '\n' ' ')" "https://all.example.test/hook https://ops.example.test/hook "
: > "$tmp/posts"
expect "quiet: still quiet at 06:00" "$(w --now $((t0 + 20 * 3600)) --routes "$tmp/routes.json" >/dev/null; posts | wc -l | tr -d ' ')" 0
w --now $((t0 + 21 * 3600 + 60)) --routes "$tmp/routes.json" >/dev/null
contains "quiet: after 07:00 what waited comes" "$(posts)" 'site-one is Live'
expect "quiet: and only once" "$(: > "$tmp/posts"; w --now $((t0 + 22 * 3600)) --routes "$tmp/routes.json" >/dev/null; posts | wc -l | tr -d ' ')" 0

# German.
add '{"at":"2026-12-12T08:00:00Z","platform":"Vercel","name":"site-one","result":"live"}' '{"at":"2026-12-12T08:00:01Z","platform":"Vercel","name":"b-two","result":"failed"}' '{"at":"2026-12-12T08:00:02Z","platform":"Vercel","name":"a-one","result":"rollback"}'
expect "German list" "$(DEPLOYS_LANG=de w --now $((t0 + 22 * 3600)) --dry-run | sed -n 3p | jq -r .text)" $'Deploy Center: 3 Deploys\n- site-one ist live\n- b-two fehlgeschlagen\n- a-one zurückgerollt'
contains "dry run: says the route" "$(w --now $((t0 + 22 * 3600)) --dry-run | head -1)" "route: default"
expect "dry run: remembers nothing" "$(w --now $((t0 + 22 * 3600)) --dry-run | head -1)" "route: default"
: > "$tmp/posts"

# Lines older than a day (the Mac was off): not posted.
add '{"at":"2026-12-01T08:00:00Z","platform":"Vercel","name":"old-one","result":"failed"}'
w --now $((t0 + 22 * 3600)) >/dev/null
case "$(posts)" in *old-one*) fail "a line older than a day is not posted" "posted" ;; *) ok "a line older than a day is not posted" ;; esac

# Bad routes files say why.
bad() { printf '%s' "$1" > "$tmp/bad.json"; { w --now $t0 --routes "$tmp/bad.json" >/dev/null; } 2>&1; }
contains "routes: no routes" "$(bad '{}')" 'needs "routes"'
contains "routes: a URL in to is refused" "$(bad '{"routes":[{"to":"https://hooks.example.test/x"}]}')" 'must name an environment variable'
contains "routes: an unknown event" "$(bad '{"routes":[{"to":"A","events":["done"]}]}')" '"events" may hold'
contains "routes: a bad quiet time" "$(bad '{"routes":[{"to":"A"}],"quiet":{"from":"25:00","to":"07:00"}}')" '"quiet" needs'
contains "routes: a route without its variable says so" "$(add '{"at":"2026-12-12T09:00:00Z","platform":"Vercel","name":"site-one","result":"failed"}'; printf '%s' '{"routes":[{"to":"UNSET_URL_X"}]}' > "$tmp/r2.json"; w --now $((t0 + 23 * 3600)) --routes "$tmp/r2.json" 2>&1 >/dev/null)" 'Route UNSET_URL_X: no URL'
case "$(cat "$tmp/cfg/notify-watch.json")" in *example.test*) fail "the state file holds no URL" "found" ;; *) ok "the state file holds no URL" ;; esac

# Failed twice in a row, and a much slower build: their own journal and state.
export DEPLOYS_CONFIG="$tmp/cfg2"; j="$tmp/j2.jsonl"; : > "$tmp/posts"
for d in 01 02 03 04 05; do add "{\"at\":\"2026-12-${d}T10:00:00Z\",\"platform\":\"Vercel\",\"name\":\"shop-x\",\"result\":\"live\",\"seconds\":100}"; done
add '{"at":"2026-12-06T10:00:00Z","platform":"Vercel","name":"api-y","result":"live","seconds":50}'
w --now $t0 >/dev/null
add '{"at":"2026-12-11T09:00:00Z","platform":"Vercel","name":"api-y","result":"failed"}'
w --now $t0 >/dev/null
case "$(posts)" in *"In a row"*) fail "one failure is not failed-twice" "marked" ;; *) ok "one failure is not failed-twice" ;; esac
: > "$tmp/posts"
add '{"at":"2026-12-11T09:30:00Z","platform":"Vercel","name":"api-y","result":"failed"}'
w --now $t0 >/dev/null
expect "the second failure in a row says so" "$(posts | cut -d' ' -f2- | jq -r '.blocks[1].fields[-1].text')" $'*In a row*\n2 failures'
: > "$tmp/posts"
add '{"at":"2026-12-11T09:40:00Z","platform":"Vercel","name":"shop-x","result":"live","seconds":200}'
w --now $t0 >/dev/null
expect "a slower build says how much" "$(posts | cut -d' ' -f2- | jq -r '.blocks[1].fields[-1].text')" $'*Usually*\n1 min 40 s (+100 %, slower)'
: > "$tmp/posts"
add '{"at":"2026-12-11T09:41:00Z","platform":"Vercel","name":"shop-x","result":"live","seconds":110}'
w --now $t0 >/dev/null
case "$(posts)" in *Usually*) fail "a build near its usual time is not slower" "marked" ;; *) ok "a build near its usual time is not slower" ;; esac
: > "$tmp/posts"
add '{"at":"2026-12-11T09:42:00Z","platform":"Vercel","name":"shop-x","result":"live","seconds":300}'
expect "DEPLOYS_NOTIFY_SLOWER=0 turns it off" "$(DEPLOYS_NOTIFY_SLOWER=0 w --now $t0 --dry-run | grep -c Usually)" 0
# Routes by alert: only failed-twice and slower to the on-call channel.
printf '%s' '{"routes":[{"to":"ONCALL_URL","events":["failed-twice","slower"]}],"quiet":{"from":"00:00","to":"23:59","except":["failed-twice"]}}' > "$tmp/r3.json"
add '{"at":"2026-12-11T09:50:00Z","platform":"Vercel","name":"api-y","result":"failed"}' '{"at":"2026-12-11T09:51:00Z","platform":"Vercel","name":"other-z","result":"failed"}'
out="$(ONCALL_URL=https://oncall.example.test/h w --now $t0 --routes "$tmp/r3.json")"
expect "routes by alert: the slower build waits (quiet), the third failure comes, the single failure does not" "$(posts | cut -d' ' -f1 | sort | uniq -c | awk '{print $1, $2}' | tr '\n' ' ')" "1 https://oncall.example.test/h "
contains "routes by alert: three in a row" "$(posts | cut -d' ' -f2- | jq -r '.blocks[1].fields[-1].text')" '3 failures'
contains "routes by alert: the slower one waits" "$out" 'Quiet hours: 1 message(s)'
contains "the list names the streak" "$(add '{"at":"2026-12-11T09:52:00Z","platform":"Vercel","name":"api-y","result":"failed"}' '{"at":"2026-12-11T09:52:01Z","platform":"Vercel","name":"a1","result":"live"}' '{"at":"2026-12-11T09:52:02Z","platform":"Vercel","name":"a2","result":"live"}'; w --now $t0 --dry-run | sed -n 3p | jq -r .text)" 'api-y failed – 4 times in a row'
contains "routes: an unknown alert is refused" "$(bad '{"routes":[{"to":"A","events":["slow"]}]}')" 'failed-twice, slower'

# A reminder, once, of what waits longer than N hours (a stand-in deploys answers `changed --json`).
export DEPLOYS_CONFIG="$tmp/cfg3"; j="$tmp/j3.jsonl"; : > "$j"; : > "$tmp/posts"
cat > "$tmp/bin/fake-deploys" <<SH
#!/bin/bash
[ "\$*" = "changed --json" ] || exit 2
echo "\$((\$(date +%s) - 0))" >> "$tmp/changed-calls"
cat "$tmp/changed.json"
SH
chmod +x "$tmp/bin/fake-deploys"
export DEPLOYS="$tmp/bin/fake-deploys"
printf '[{"name":"shop-x","platform":"vercel","oldestPendingAt":%s,"pendingCommits":4},{"name":"new-one","platform":"vercel","oldestPendingAt":%s,"pendingCommits":1}]' $((t0 - 30 * 3600)) $((t0 - 3600)) > "$tmp/changed.json"
w --now $t0 >/dev/null
expect "remind: off by default, deploys is not asked" "$(DEPLOYS_NOTIFY_REMIND_HOURS=0 w --now $t0 >/dev/null; [ -f "$tmp/changed-calls" ] && echo asked || echo not)" not
DEPLOYS_NOTIFY_REMIND_HOURS=24 w --now $t0 >/dev/null
expect "remind: one post, for what waits longer than 24 h" "$(posts | wc -l | tr -d ' ')" 1
contains "remind: the title" "$(posts | cut -d' ' -f2- | jq -r '.blocks[0].text.text')" 'shop-x is waiting'
expect "remind: hours and commits as facts" "$(posts | cut -d' ' -f2- | jq -r '.blocks[1].fields[-2:] | map(.text | gsub("\n"; " ")) | join("|")')" '*Waiting for* 30 h|*Commits* 4'
case "$(posts)" in *new-one*) fail "remind: what waits 1 h is not reminded" "posted" ;; *) ok "remind: what waits 1 h is not reminded" ;; esac
: > "$tmp/posts"
DEPLOYS_NOTIFY_REMIND_HOURS=24 w --now $((t0 + 600)) >/dev/null
expect "remind: deploys is asked at most once an hour" "$(wc -l < "$tmp/changed-calls" | tr -d ' ')" 1
DEPLOYS_NOTIFY_REMIND_HOURS=24 w --now $((t0 + 3700)) >/dev/null
expect "remind: once only, an hour later nothing again" "$(posts | wc -l | tr -d ' ')" 0
# shop-x went live, then waits anew: reminded again once it is old enough.
printf '[{"name":"shop-x","platform":"vercel","oldestPendingAt":%s,"pendingCommits":2}]' $((t0 + 4000)) > "$tmp/changed.json"
DEPLOYS_NOTIFY_REMIND_HOURS=24 w --now $((t0 + 8000)) >/dev/null
DEPLOYS_NOTIFY_REMIND_HOURS=24 w --now $((t0 + 4000 + 25 * 3600)) >/dev/null
expect "remind: a new wait is reminded again" "$(posts | cut -d' ' -f2- | jq -r '.blocks[1].fields[-1].text')" $'*Commits*\n2'
: > "$tmp/posts"
printf '%s' '[{"name":"shop-x","platform":"vercel","oldestPendingAt":1,"pendingCommits":9}]' > "$tmp/changed.json"
expect "remind: German" "$(DEPLOYS_LANG=de DEPLOYS_NOTIFY_REMIND_HOURS=24 w --now $((t0 + 40 * 3600)) --dry-run | sed -n 3p | jq -r '.blocks[0].text.text')" 'shop-x wartet'
contains "remind: a bad value is refused" "$(DEPLOYS_NOTIFY_REMIND_HOURS=1d w --now $t0 2>&1)" 'DEPLOYS_NOTIFY_REMIND_HOURS must be'
cat > "$tmp/bin/fake-deploys" <<'SH'
#!/bin/bash
exit 1
SH
contains "remind: a deploys that fails is said, not taken as nothing waits" "$(DEPLOYS_NOTIFY_REMIND_HOURS=24 w --now $((t0 + 50 * 3600)) 2>&1)" 'Could not read what waits'
unset DEPLOYS

# Not delivered: kept and tried again at the next run, for up to a day; a run that delivers it does so once.
export DEPLOYS_CONFIG="$tmp/cfg4"; j="$tmp/j4.jsonl"; : > "$j"; : > "$tmp/posts"
add '{"at":"2026-12-11T09:00:00Z","platform":"Vercel","name":"site-one","result":"live"}'
w --now $t0 >/dev/null
add '{"at":"2026-12-11T09:59:00Z","platform":"Vercel","name":"site-one","result":"failed"}'
contains "a post that fails is kept for the next run" "$(FAKE_DOWN=hooks.example.test w --now $t0 2>&1 >/dev/null)" 'Not delivered: 1 message(s)'
expect "and nothing was posted" "$(posts | wc -l | tr -d ' ')" 0
w --now $((t0 + 300)) >/dev/null
expect "the next run posts it" "$(posts | wc -l | tr -d ' ')" 1
expect "once" "$(w --now $((t0 + 600)) >/dev/null; posts | wc -l | tr -d ' ')" 1
: > "$tmp/posts"
add '{"at":"2026-12-11T10:05:00Z","platform":"Vercel","name":"site-one","result":"failed"}'
FAKE_DOWN=hooks.example.test w --now $((t0 + 600)) >/dev/null 2>&1
expect "a message not delivered for more than a day is given up" "$(w --now $((t0 + 2 * 86400)) >/dev/null; posts | wc -l | tr -d ' ')" 0

# A line written a little late (the app stamps a line before it is written) is still posted.
add '{"at":"2026-12-11T10:20:00Z","platform":"Vercel","name":"site-one","result":"live"}'
w --now $((t0 + 1500)) >/dev/null; : > "$tmp/posts"
add '{"at":"2026-12-11T10:18:00Z","platform":"Netlify","name":"api-late","result":"live"}'
w --now $((t0 + 1500)) >/dev/null
contains "a line stamped before the last one seen is posted" "$(posts)" 'api-late'
expect "and only once" "$(: > "$tmp/posts"; w --now $((t0 + 1500)) >/dev/null; posts | wc -l | tr -d ' ')" 0

# Two failures in the same second: the first is not "twice in a row".
add '{"at":"2026-12-11T10:30:00Z","platform":"Vercel","name":"same-s","result":"live"}'
w --now $((t0 + 1900)) >/dev/null; : > "$tmp/posts"
add '{"at":"2026-12-11T10:31:00Z","platform":"Vercel","name":"same-s","result":"failed"}' '{"at":"2026-12-11T10:31:00Z","platform":"Vercel","name":"same-s","result":"failed"}'
w --now $((t0 + 1900)) >/dev/null
expect "a streak ends at its own line, not at the same second" "$(posts | grep -c 'In a row')" 1

# The lock: a run that is gone does not block; a running one does.
mkdir "$tmp/cfg4/notify-watch.json.lock"; echo 999999 > "$tmp/cfg4/notify-watch.json.lock/pid"
case "$(w --now $((t0 + 2000)) 2>&1)" in *"Another run"*) fail "the lock of a run that is gone is taken over" "blocked" ;; *) ok "the lock of a run that is gone is taken over" ;; esac
expect "and released" "$([ -d "$tmp/cfg4/notify-watch.json.lock" ] && echo kept || echo gone)" gone
( sleep 5 & echo $! > "$tmp/livepid"; wait ) & sleep 0.3
mkdir "$tmp/cfg4/notify-watch.json.lock"; cat "$tmp/livepid" > "$tmp/cfg4/notify-watch.json.lock/pid"
contains "a running one's lock is kept" "$(w --now $((t0 + 2000)) 2>&1)" 'Another run is posting'
expect "and not removed by the run it stopped" "$([ -d "$tmp/cfg4/notify-watch.json.lock" ] && echo kept || echo gone)" kept
# After a crash the pid may belong to another live process: a lock older than an hour is taken over anyway.
mkdir -p "$tmp/cfg4/notify-watch.json.lock"; cat "$tmp/livepid" > "$tmp/cfg4/notify-watch.json.lock/pid"
touch -t 202001010000 "$tmp/cfg4/notify-watch.json.lock"
case "$(w --now $((t0 + 2000)) 2>&1)" in *"Another run"*) fail "a lock older than an hour is taken over, even with a live pid" "blocked" ;; *) ok "a lock older than an hour is taken over, even with a live pid" ;; esac
expect "no stale lock folder is left" "$(find "$tmp/cfg4" -maxdepth 1 -name '*.lock*' | wc -l | tr -d ' ')" 0
kill "$(cat "$tmp/livepid")" 2>/dev/null; rm -rf "$tmp/cfg4/notify-watch.json.lock"
expect "no state temp file is left" "$(find "$tmp/cfg4" -maxdepth 1 -name 'notify-watch.json.[0-9]*' | wc -l | tr -d ' ')" 0

# A time zone the system does not know is refused (it would read the clock as UTC).
if [ -d /usr/share/zoneinfo ]; then contains "an unknown time zone is refused" "$(DEPLOYS_TZ=Europe/Berln w --now $t0 2>&1)" 'Unknown time zone'; fi

# Routes keep their identity: held messages of a removed route are not passed to another.
printf '%s' '{"routes":[{"to":"Q_URL","projects":["quiet-*"]}],"quiet":{"from":"00:00","to":"23:59"}}' > "$tmp/r5.json"
add '{"at":"2026-12-11T10:40:00Z","platform":"Vercel","name":"quiet-a","result":"live"}'
Q_URL=https://q.example.test/h w --now $((t0 + 2500)) --routes "$tmp/r5.json" >/dev/null
printf '%s' '{"routes":[{"to":"OTHER_URL"}]}' > "$tmp/r6.json"; : > "$tmp/posts"
contains "a removed route's held messages are dropped, and said" "$(OTHER_URL=https://other.example.test/h w --now $((t0 + 2600)) --routes "$tmp/r6.json" 2>&1)" '1 held message(s) dropped'
expect "not sent to another route" "$(posts | wc -l | tr -d ' ')" 0

# A build faster than usual says no "slower" (the event can carry both times).
. lib/post.sh
webhook_event_body slack '{"project":"fast-x","status":"live","duration":50,"usualDuration":100}' "" Open
case "$WEBHOOK_BODY" in *slower*|*"+-"*) fail "a faster build is not called slower" "$WEBHOOK_BODY" ;; *) ok "a faster build is not called slower" ;; esac

# A deploy refused for missing approvals (lib/team.sh journals it as skipped): event approval, the PR as the button.
: > "$tmp/posts"
add '{"at":"2026-12-11T10:50:00Z","platform":"Vercel","name":"shop-web","result":"skipped","by":"dev-one","detail":"Waiting for approval: 0 of 2 for 1234567890abcdef1234567890abcdef12345678 (https://github.com/acme/shop/pull/13)"}' \
    '{"at":"2026-12-11T10:50:01Z","platform":"cli","name":"deploy","result":"skipped","detail":"Refused in observer mode (x): deploys deploy"}'
w --now $((t0 + 3100)) >/dev/null
ap="$(posts | cut -d' ' -f2-)"
expect "approval: one post (other skipped lines are no event)" "$(posts | wc -l | tr -d ' ')" 1
expect "approval: the title" "$(jq -r '.blocks[0].text.text' <<<"$ap")" "shop-web waits for approval"
contains "approval: how many it has and needs" "$(jq -r '.blocks[1].fields | map(.text) | join(" ")' <<<"$ap")" $'*Approvals*\n0 of 2'
expect "approval: the button opens the pull request" "$(jq -r '.blocks[-1].elements[0] | "\(.text.text) \(.url)"' <<<"$ap")" "Approve https://github.com/acme/shop/pull/13"
: > "$tmp/posts"
add '{"at":"2026-12-11T10:51:00Z","platform":"Vercel","name":"shop-web","result":"skipped","detail":"Waiting for approval: 0 of 2 for 1234567890abcdef1234567890abcdef12345678 (https://github.com/acme/shop/pull/13)"}'
expect "approval: trying again the same commit posts nothing new that day" "$(w --now $((t0 + 3200)) >/dev/null; posts | wc -l | tr -d ' ')" 0
add '{"at":"2026-12-11T10:52:00Z","platform":"Vercel","name":"shop-web","result":"skipped","detail":"Waiting for approval: 1 of 2 for abcdef1234567890abcdef1234567890abcdef12 (https://evil.example/pull/1)"}'
w --now $((t0 + 3300)) >/dev/null
expect "approval: a new commit is asked for, a link that is no GitHub PR is not taken" "$(posts | wc -l | tr -d ' '):$(posts | grep -c evil)" "1:0"
: > "$tmp/posts"
add '{"at":"2026-12-11T10:52:30Z","platform":"Vercel","name":"shop-web","result":"skipped","detail":"Waiting for approval: 2 of 2, from 1 of 2 groups for fedcba1234567890abcdef1234567890abcdef12 (https://github.com/acme/shop/pull/14)"}'
w --now $((t0 + 3350)) >/dev/null
expect "approval: one still waiting for another group (approvalsFromGroups) is an approval event too" "$(posts | wc -l | tr -d ' '):$(posts | grep -c 'pull/14')" "1:1"
printf '%s' '{"routes":[{"to":"APPROVERS_URL","events":["approval"]}]}' > "$tmp/r7.json"; : > "$tmp/posts"
add '{"at":"2026-12-11T10:53:00Z","platform":"Render","name":"shop-api","result":"skipped","detail":"Waiting for approval: 0 of 1 for 0000000000000000000000000000000000000abc"}' \
    '{"at":"2026-12-11T10:53:01Z","platform":"Render","name":"shop-api","result":"live"}'
APPROVERS_URL=https://approvers.example.test/h w --now $((t0 + 3400)) --routes "$tmp/r7.json" >/dev/null
expect "approval: a route can pick only that event" "$(posts | wc -l | tr -d ' '):$(posts | grep -c 'shop-api waits for approval')" "1:1"


# Escalation: a failure still not fixed DEPLOYS_NOTIFY_ESCALATE_AFTER minutes later is posted once more (IDEEN-12 E #52).
export DEPLOYS_CONFIG="$tmp/cfg-esc"; j="$tmp/j-esc.jsonl"; : > "$tmp/posts"
add '{"at":"2026-12-11T09:00:00Z","platform":"Vercel","name":"esc-one","result":"live"}'
w --now $t0 >/dev/null
add '{"at":"2026-12-11T10:00:00Z","platform":"Vercel","name":"esc-one","result":"failed","sha":"abcdef1234"}'
DEPLOYS_NOTIFY_ESCALATE_AFTER=30 w --now $((t0 + 60)) >/dev/null
expect "escalate: the failure itself, once" "$(posts | wc -l | tr -d ' ')" 1
: > "$tmp/posts"
DEPLOYS_NOTIFY_ESCALATE_AFTER=30 w --now $((t0 + 1200)) >/dev/null
expect "escalate: not before the time" "$(posts | wc -l | tr -d ' ')" 0
DEPLOYS_NOTIFY_ESCALATE_AFTER=30 w --now $((t0 + 1900)) >/dev/null
contains "escalate: posted again, how long it fails" "$(posts)" "Still failing after*\\n31 min"
: > "$tmp/posts"
DEPLOYS_NOTIFY_ESCALATE_AFTER=30 w --now $((t0 + 2500)) >/dev/null
expect "escalate: only once per failure" "$(posts | wc -l | tr -d ' ')" 0
expect "escalate: off by default" "$(w --now $((t0 + 2600)) >/dev/null; posts | wc -l | tr -d ' ')" 0
printf '%s' '{"routes":[{"to":"ONCALL_URL","events":["escalated"]}]}' > "$tmp/r-esc.json"; : > "$tmp/posts"
add '{"at":"2026-12-11T10:40:00Z","platform":"Render","name":"esc-two","result":"failed"}'
ONCALL_URL=https://oncall.example.test/h DEPLOYS_NOTIFY_ESCALATE_AFTER=30 w --now $((t0 + 2700)) --routes "$tmp/r-esc.json" >/dev/null
expect "escalate: a route for escalations skips the first failure" "$(posts | wc -l | tr -d ' ')" 0
ONCALL_URL=https://oncall.example.test/h DEPLOYS_NOTIFY_ESCALATE_AFTER=30 w --now $((t0 + 4500)) --routes "$tmp/r-esc.json" >/dev/null
expect "escalate: and gets the escalation" "$(posts | grep -c 'oncall.example.test.*esc-two')" 1
# The owner from owners.json (deploys owners) is named in the message (IDEEN-12 E #48).
printf '%s' '{"owners":{"own-*":"team-web","render:own-api":"team-api"}}' > "$DEPLOYS_CONFIG/owners.json"; : > "$tmp/posts"
add '{"at":"2026-12-11T11:00:00Z","platform":"Vercel","name":"own-web","result":"live"}' '{"at":"2026-12-11T11:00:01Z","platform":"Render","name":"own-api","result":"failed"}'
w --now $((t0 + 3700)) >/dev/null
contains "owner: by prefix" "$(posts | grep own-web)" 'Owner*\nteam-web'
contains "owner: platform:name wins" "$(posts | grep own-api)" 'Owner*\nteam-api'
# A stand-in for today (deploys deputies) is named with the owner; one that starts later is not.
printf '%s' '{"deputies":{"team-web":{"deputy":"sam","until":"2099-01-01"},"team-api":{"deputy":"kim","from":"2099-01-01"}}}' > "$DEPLOYS_CONFIG/deputies.json"; : > "$tmp/posts"
add '{"at":"2026-12-11T12:00:00Z","platform":"Vercel","name":"own-web","result":"failed"}' '{"at":"2026-12-11T12:00:01Z","platform":"Render","name":"own-api","result":"live"}'
w --now $((t0 + 7300)) >/dev/null
contains "owner: the stand-in for today" "$(posts | grep own-web)" 'Owner*\nteam-web (away: sam)'
contains "owner: a later stand-in is not named yet" "$(posts | grep own-api)" 'Owner*\nteam-api'
expect "owner: no later stand-in in the text" "$(posts | grep -c 'away: kim')" 0
rm -f "$DEPLOYS_CONFIG/owners.json" "$DEPLOYS_CONFIG/deputies.json"
expect "escalate: a bad value is refused" "$(DEPLOYS_NOTIFY_ESCALATE_AFTER=x w --now $((t0 + 2700)) >/dev/null 2>&1; echo $?)" 1

# A journal longer than the 3000 lines read at once (only the app shortens it): the run goes through.
export DEPLOYS_CONFIG="$tmp/cfg-long"; j="$tmp/j-long.jsonl"; : > "$tmp/posts"
add '{"at":"2026-12-11T09:00:00Z","platform":"Vercel","name":"long-one","result":"live"}'
w --now $t0 >/dev/null
awk 'BEGIN { for (i = 0; i < 3500; i++) print "{\"at\":\"2026-12-11T09:30:00Z\",\"platform\":\"cli\",\"name\":\"disk\",\"result\":\"live\",\"detail\":\"line " i "\"}" }' >> "$j"
add '{"at":"2026-12-11T09:59:00Z","platform":"Vercel","name":"long-one","result":"failed"}'
expect "a journal over 3000 lines: the run ends well" "$(w --now $t0 >/dev/null 2>&1; echo $?)" 0
expect "and the new failure is posted" "$(posts | grep -c 'long-one is Failed')" 1

# PagerDuty is never sent a list: every event opens or closes its own incident.
export DEPLOYS_CONFIG="$tmp/cfg-pd"; j="$tmp/j-pd.jsonl"; : > "$j"; : > "$tmp/posts"
w --now $t0 >/dev/null
add '{"at":"2026-12-11T09:59:00Z","platform":"Vercel","name":"a-one","result":"failed"}' '{"at":"2026-12-11T09:59:01Z","platform":"Vercel","name":"b-two","result":"failed"}' \
    '{"at":"2026-12-11T09:59:02Z","platform":"Vercel","name":"c-three","result":"live"}'
printf '%s' '{"routes":[{"to":"PD_URL","format":"pagerduty"}]}' > "$tmp/r-pd.json"
expect "PagerDuty: a burst stays one event each, each with its incident key" "$(PD_URL=https://events.pagerduty.com/v2/enqueue w --now $t0 --dry-run --routes "$tmp/r-pd.json" 2>&1 | grep '^{' | jq -r '"\(.event_action) \(.dedup_key)"' | tr '\n' ' ')" "trigger deploy-center/a-one trigger deploy-center/b-two resolve deploy-center/c-three "

# A live deploy says what went live: the pull requests of its journal line, 10 at most.
export DEPLOYS_CONFIG="$tmp/cfg-pr"; j="$tmp/j-pr.jsonl"; : > "$j"; : > "$tmp/posts"
w --now $t0 >/dev/null
prs="$(jq -cn '[range(12) | {n: (100 - .), title: "Change \(.)"}] | .[0].title = "Fix <!channel> [x](https://evil.example)\nsecond"')"
add "{\"at\":\"2026-12-11T09:59:00Z\",\"platform\":\"Vercel\",\"name\":\"pr-web\",\"result\":\"live\",\"prs\":$prs,\"prsPartial\":true}"
w --now $t0 >/dev/null
block="$(posts | cut -d' ' -f2- | jq -r '.blocks[2].text.text')"
expect "now live: the heading, 10 titles, then how many more, and that the list is partial" "$(printf '%s\n' "$block" | wc -l | tr -d ' '):$(head -n 1 <<<"$block"):$(tail -n 2 <<<"$block" | tr '\n' '|')" "13:*Now live*:+2 more|(list incomplete)|"
contains "now live: Slack cannot be pinged by a title" "$block" '#100 Fix &lt;!channel&gt; [x](https://evil.example) second'
ev="$(jq -cn --argjson p "$prs" '{project:"pr-web", status:"live", prs:$p}')"
. lib/post.sh
webhook_event_body discord "$ev" "" Open
expect "now live: Discord gets no link of a title" "$(jq -r '.embeds[0].fields[-1] | .name + ":" + (.value | split("\n")[0])' <<<"$WEBHOOK_BODY")" "Now live:#100 Fix <!channel> (x)(https://evil.example) second"
webhook_event_body teams "$ev" "" Open
contains "now live: Teams lists them too" "$(jq -r '[.attachments[0].content.body[].text // empty] | join("|")' <<<"$WEBHOOK_BODY")" 'Now live|#100 Fix <!channel> (x)'
DEPLOYS_LANG=de webhook_event_body plain "$ev" "" Open
contains "now live: German text" "$(jq -r .text <<<"$WEBHOOK_BODY")" $'Jetzt live:\n#100 Fix'
contains "now live: German more" "$(jq -r .text <<<"$WEBHOOK_BODY")" '+2 weitere'
: > "$tmp/posts"
add '{"at":"2026-12-11T09:59:10Z","platform":"Vercel","name":"pr-a","result":"live","prs":[{"n":7,"title":"New cart"}]}' '{"at":"2026-12-11T09:59:11Z","platform":"Vercel","name":"pr-b","result":"live"}' '{"at":"2026-12-11T09:59:12Z","platform":"Vercel","name":"pr-c","result":"failed","prs":[{"n":8,"title":"Not live"}]}'
w --now $t0 >/dev/null
expect "now live: a burst names them after all its lines, not for a failure" "$(posts | cut -d' ' -f2- | jq -r .text)" $'Deploy Center: 3 deploys\n- pr-a is live\n- pr-b is live\n- pr-c failed\nNow live, pr-a:\n    #7 New cart'
long="$(jq -cn '[range(10) | {n: ., title: ("A long pull request title, number \(.) of this release " * 2)}]')"
: > "$tmp/posts"; printf '%s' '{"routes":[{"to":"DC_URL","format":"discord"}]}' > "$tmp/r-dc.json"
add "{\"at\":\"2026-12-11T09:59:20Z\",\"platform\":\"Vercel\",\"name\":\"big-a\",\"result\":\"live\",\"prs\":$long}" "{\"at\":\"2026-12-11T09:59:21Z\",\"platform\":\"Vercel\",\"name\":\"big-b\",\"result\":\"live\",\"prs\":$long}" \
    "{\"at\":\"2026-12-11T09:59:22Z\",\"platform\":\"Vercel\",\"name\":\"big-c\",\"result\":\"failed\"}"
DC_URL=https://dc.example.test/h w --now $t0 --routes "$tmp/r-dc.json" >/dev/null
contains "now live: titles cut off for Discord never take a failure with them" "$(posts | cut -d' ' -f2- | jq -r .content)" '- big-c failed'

# A deploy forced past a gate: said with who and why. The app writes "forced" for the live deploy itself.
export DEPLOYS_CONFIG="$tmp/cfg-force"; j="$tmp/j-force.jsonl"; : > "$j"; : > "$tmp/posts"
add '{"at":"2026-12-11T09:00:00Z","platform":"Vercel","name":"f-web","result":"failed"}'
w --now $t0 >/dev/null
add '{"at":"2026-12-11T09:59:00Z","platform":"Vercel","name":"f-web","result":"forced","seconds":40,"by":"dev-one","detail":"Deployed inside the deploy window: hotfix key FAKE-TOKEN-aaaaaaaaaaaaaaaaaaaaaaaa","prs":[{"n":3,"title":"Fix pay"}]}'
DEPLOYS_NOTIFY_ESCALATE_AFTER=1 w --now $t0 >/dev/null
fp="$(posts | cut -d' ' -f2- | jq -r '[.blocks[0].text.text] + [.blocks[1].fields[] | .text | gsub("\n"; " ")] + [.blocks[2].text.text // ""] | join("|")')"
expect "forced: one message (the live deploy ends the failure, nothing is escalated)" "$(posts | wc -l | tr -d ' ')" 1
contains "forced: it is live" "$fp" 'f-web is Live'
contains "forced: who" "$fp" '*Started by* dev-one'
contains "forced: why, keys masked" "$fp" '*Forced* Deployed inside the deploy window: hotfix key [masked]'
contains "forced: and what went live" "$fp" '#3 Fix pay'
: > "$tmp/posts"
printf '%s' '{"routes":[{"to":"LEAD_URL","events":["forced"]}],"quiet":{"from":"00:00","to":"23:59","except":["forced"]}}' > "$tmp/r-force.json"
add '{"at":"2026-12-11T09:59:30Z","platform":"Vercel","name":"f-api","result":"forced","by":"dev-two","detail":"Deployed in the window \"Friday\": incident"}' \
    '{"at":"2026-12-11T09:59:31Z","platform":"Vercel","name":"f-shop","result":"failed","detail":"Forced inside the deploy window (incident): build broke"}' \
    '{"at":"2026-12-11T09:59:32Z","platform":"Vercel","name":"f-doc","result":"live"}'
LEAD_URL=https://lead.example.test/h w --now $t0 --routes "$tmp/r-force.json" >/dev/null
expect "forced: a route of its own gets the start of the CLI and the failed one, through quiet hours" "$(posts | wc -l | tr -d ' ')" 2
contains "forced: the start of the CLI says the rule and the reason, not that it is live" "$(posts | grep f-api | cut -d' ' -f2- | jq -r '.blocks[0].text.text + "|" + (.blocks[1].fields[-1].text | gsub("\n"; " "))')" 'f-api: deploy forced|*Forced* Deployed in the window "Friday": incident'
contains "forced: a failed one stays failed" "$(posts | grep f-shop | cut -d' ' -f2- | jq -r '.blocks[0].text.text')" 'f-shop is Failed'
: > "$tmp/posts"
add '{"at":"2026-12-11T09:59:40Z","platform":"Vercel","name":"f-a","result":"forced","detail":"Deployed in the window \"Friday\": x"}' '{"at":"2026-12-11T09:59:41Z","platform":"Vercel","name":"f-b","result":"live"}' '{"at":"2026-12-11T09:59:42Z","platform":"Vercel","name":"f-c","result":"live"}'
expect "forced: in a list too" "$(w --now $t0 >/dev/null; posts | cut -d' ' -f2- | jq -r .text | sed -n 2p)" '- f-a was forced – forced: Deployed in the window "Friday": x'
expect "forced: the app still writes the two texts watch.sh knows" "$(grep -c -e 'L("Deployed inside the deploy window: ", "Im Deploy-Fenster deployt: ")' -e 'L("Forced inside the deploy window (\\($0)): ", "Im Deploy-Fenster erzwungen (\\($0)): ")' ../app/Store.swift)" 2

# A forced deploy that went live is timed as itself, not as the build before it.
export DEPLOYS_CONFIG="$tmp/cfg-fslow" j="$tmp/j-fslow.jsonl"; : > "$j"; : > "$tmp/posts"
for d in 01 02 03 04 05; do add "{\"at\":\"2026-12-${d}T10:00:00Z\",\"platform\":\"Vercel\",\"name\":\"fs-web\",\"result\":\"live\",\"seconds\":100}"; done
add '{"at":"2026-12-06T10:00:00Z","platform":"Vercel","name":"fs-web","result":"live","seconds":300}'
w --now $t0 >/dev/null
add '{"at":"2026-12-11T09:59:00Z","platform":"Vercel","name":"fs-web","result":"forced","seconds":100,"detail":"Deployed inside the deploy window: x"}'
w --now $t0 >/dev/null
case "$(posts)" in *Usually*) fail "forced: a build of usual time is not called slower for the one before it" "marked" ;; *fs-web*) ok "forced: a build of usual time is not called slower for the one before it" ;; *) fail "forced: a build of usual time is not called slower for the one before it" "nothing posted" ;; esac

# In a burst, the list keeps the pull request an approval waits on.
(
  export DEPLOYS_CONFIG="$tmp/burstcfg" DEPLOYS_NOTIFY_URL=https://hooks.example.test/T/burst
  j="$tmp/burst.jsonl"; : > "$j"; w --now $t0 >/dev/null; : > "$tmp/posts"
  add '{"at":"2026-12-11T11:00:00Z","platform":"Vercel","name":"b-one","result":"live"}' \
      '{"at":"2026-12-11T11:00:01Z","platform":"Vercel","name":"b-two","result":"live"}' \
      '{"at":"2026-12-11T11:00:02Z","platform":"Vercel","name":"b-three","result":"skipped","detail":"Waiting for approval: 0 of 2 for 1234567890abcdef1234567890abcdef12345678 (https://github.com/acme/shop/pull/21)"}'
  w --now $t0 >/dev/null
)
contains "a burst: the approval line has its pull request" "$(posts | cut -d' ' -f2- | jq -r .text | grep b-three)" 'https://github.com/acme/shop/pull/21'

# --only-changes: a dead target does not make the others get the same summary again, and is tried again itself.
oc() { echo '[{"name":"a","platform":"vercel","changed":true}]' | DEPLOYS_CONFIG="$tmp/occ" DEPLOYS_NOTIFY_URLS=https://ok.example.test/h,https://dead.example.test/h FAKE_DOWN=dead.example notify/notify.sh --only-changes - 2>&1; }
: > "$tmp/posts"; oc >/dev/null; second="$(oc)"
expect "only-changes: the target that got it is not posted to again" "$(grep -c '^https://ok.example' "$tmp/posts")" 1
contains "only-changes: the dead one is still tried" "$second" 'Failed to connect'
case "$(cat "$tmp/occ/notify-last.json")" in *example*) fail "only-changes: no URL in the state file" found ;; *) ok "only-changes: no URL in the state file" ;; esac

# webhook_send repeats only what surely did not arrive.
mkdir -p "$tmp/rbin"
cat > "$tmp/rbin/curl" <<SH
#!/bin/bash
case "\$*" in *--help*) exit 0 ;; esac
cat >/dev/null
echo x >> "$tmp/tries"
printf '%s' "\$FAKE_W"; exit "\$FAKE_RC"
SH
chmod +x "$tmp/rbin/curl"
send() { : > "$tmp/tries"; : > "$tmp/slept"; (PATH="$tmp/rbin:$PATH"; webhook_body slack hi; FAKE_W="$1" FAKE_RC="$2" webhook_send https://hooks.example.test/r slack) >/dev/null 2>&1; echo "$? $(wc -l < "$tmp/tries" | tr -d ' ')"; }
expect "retry: a 503 is tried four times" "$(send '503 10 ' 22)" "22 4"
expect "retry: no connection is tried again" "$(send '000 0 ' 7)" "7 4"
expect "retry: a timeout after the message was sent is not" "$(send '000 10 ' 28)" "28 1"
expect "retry: a timeout with nothing sent is" "$(send '000 0 ' 28)" "28 4"
expect "retry: a 400 is not" "$(send '400 10 ' 22)" "22 1"
send '429 10 9' 22 >/dev/null
expect "retry: the server's Retry-After is kept" "$(tr '\n' ' ' < "$tmp/slept")" "9 9 9 "

# ntfy counts bytes: umlauts stay below its 4096.
webhook_body ntfy "$(printf 'ü%.0s' $(seq 1 3000))"
expect "ntfy: cut by bytes" "$(jq -rn --arg t "$WEBHOOK_BODY" '$t | utf8bytelength < 4096 and test("cut")')" true

# `deploys notify`'s webhook file is the fallback, with `plain` as ntfy's bare text and the same permission check.
mkdir -p "$tmp/hookcfg"; printf 'https://push.example.test/topic\nplain\n' > "$tmp/hookcfg/notify-webhook"; chmod 600 "$tmp/hookcfg/notify-webhook"
expect "notify-webhook: used when no variable is set" "$(DEPLOYS_CONFIG="$tmp/hookcfg" DEPLOYS_NOTIFY_URL='' webhook_urls)" https://push.example.test/topic
expect "notify-webhook: plain means ntfy" "$(DEPLOYS_CONFIG="$tmp/hookcfg" DEPLOYS_NOTIFY_URL='' webhook_format https://push.example.test/topic)" ntfy
expect "notify-webhook: a variable wins" "$(DEPLOYS_CONFIG="$tmp/hookcfg" DEPLOYS_NOTIFY_URL=https://hooks.example.test/x webhook_urls)" https://hooks.example.test/x
chmod 644 "$tmp/hookcfg/notify-webhook"
expect "notify-webhook: readable by others is refused" "$(DEPLOYS_CONFIG="$tmp/hookcfg" DEPLOYS_NOTIFY_URL='' webhook_urls >/dev/null 2>&1; echo $?)" 1

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }

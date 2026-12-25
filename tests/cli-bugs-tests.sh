#!/bin/bash
# Bug fixes of the CLI (docs/IDEEN-72.md #326-#340, #394, #409, #433, #346): typo hints for extra commands, the version
# compare, ETag files, process trees, the list of options with a value, error codes in JSON, busy config locks, the
# trace of http_call, the notification test, completion uninstall and its kept copy. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0 SHELL=/bin/zsh
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"

# 326: a typo of an extra command gets a hint too.
has "typo: flakey -> flaky" "$(bash deploys flakey 2>&1)" "Did you mean: flaky"
has "typo: dns-chek -> dns-check" "$(bash deploys dns-chek 2>&1)" "dns-check"

# 329: a version with a suffix compares by its number.
sn() { ( . lib/selfupdate.sh; selfupdate_newer "$1" "$2" && echo newer || echo not ); }
expect "selfupdate_newer: 1.4.0-beta is newer than 1.3.9" "$(sn 1.4.0-beta 1.3.9)" newer
expect "selfupdate_newer: 2rc1.0.0 is newer than 1.9.9" "$(sn 2rc1.0.0 1.9.9)" newer
expect "selfupdate_newer: 1.2.0 is not newer than 1.2.0-rc1" "$(sn 1.2.0 1.2.0-rc1)" not
expect "selfupdate_newer: 1.2.1 is newer than 1.2.0" "$(sn 1.2.1 1.2.0)" newer

# 327: gh_etag leaves no shared or left-over file and keeps working with two readers at once.
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
printf 'HTTP/2.0 200 OK\r\nEtag: "abc"\r\nContent-Type: application/json\r\n\r\n{"sha":"1"}'
SH
chmod +x "$tmp/bin/gh"
et="$tmp/etag"; mkdir -p "$et"
g1="$(mktemp)"; g2="$(mktemp)"   # two processes (the app and a command of yours), as in life
for g in "$g1" "$g2"; do PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 DEPLOYS_ETAG_DIR="$et" bash -c '. ./deploys; gh_etag repos/a/b/commits/main > "$1"' _ "$g" 2>>"$tmp/gerr" & done; wait
r1="$(cat "$g1" "$g2")"; [ ! -s "$tmp/gerr" ] || r1="$r1 $(cat "$tmp/gerr")"
expect "gh_etag: two readers of one path get the body" "$r1" '{"sha":"1"}{"sha":"1"}'
expect "gh_etag: no .out file is left" "$(find "$et" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c '\.out' || true)" 0
expect "gh_etag: answer and etag are kept in one file" "$(find "$et" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c "\.cache$")" 1

# 331: watch_kill_tree ends three levels.
( . lib/verify.sh; bash -c 'bash -c "sleep 30 & wait" & wait' & top=$!; sleep 0.5
  tree="$(proc_descendants "$top") $top"; watch_kill_tree "$top"; sleep 0.5
  left=0; n=0; for p in $tree; do n=$((n+1)); ! kill -0 "$p" 2>/dev/null || left=$((left+1)); done; echo "$n:$left" > "$tmp/tree" )
expect "watch_kill_tree: the whole tree is gone" "$(cat "$tmp/tree")" 3:0

# 334: the trace shows curl's own time in milliseconds, and one line per try.
tr1="$( ( . lib/http.sh 2>/dev/null; DEPLOYS_HTTP_TRACE=1 http_trace GET 'https://a.test/v1/x?token=zzz' 200 0.1234 2 ) 2>&1 )"
expect "http_trace: milliseconds from time_total, no query" "$tr1" "http: GET /v1/x -> 200 (123 ms, try 2)"
tr2="$( ( . lib/http.sh 2>/dev/null; DEPLOYS_HTTP_TRACE=1 http_trace GET 'https://a.test/' 200 3 ) 2>&1 )"
tr3="$( (export DEPLOYS_HTTP_TRACE=1; . lib/http.sh; x="$(http_trace GET https://a.test/ 200 1 2>&1)"; printf %s "$x") 2>/dev/null )"
expect "http_trace: a caller capturing 2>&1 gets no trace line" "$tr3" ""
bd="$(mktemp -d)"; echo '{"org":' > "$bd/fly.json"; echo '{"branches":{"p":"x",}}' > "$bd/deno.json"
expect "fly_org: a broken fly.json is an error, not the personal org" "$( (export DEPLOYS_CONFIG="$bd"; . providers/fly.sh 2>/dev/null; fly_org >/dev/null 2>&1; echo $?) )" "1"
rm -rf "$bd"
expect "http_trace: whole seconds" "$tr2" "http: GET / -> 200 (3000 ms)"

# 335: the value of --match (or any option with a value) is not read as a flag.
eval "$(sed -n '/^VALUE_FLAGS=/p;/^args_has()/,/^}/p' deploys)"
expect "args_has: --match --help is a value" "$( (args_has "--help" web --match --help && echo flag || echo value) )" value
expect "args_has: --help alone is a flag" "$( (args_has "--help" web --help && echo flag || echo value) )" flag

# 336: the error code of --json comes from the call, not from a word in the text.
dj() { bash -c 'DEPLOYS_LIB=1 . ./deploys; json=1; args=(x); "$@"' _ "$@" 2>/dev/null | jq -r .error.code; }
expect "die_json: 'token usage over budget' is no auth error" "$(dj die "token usage over budget")" error
expect "die_json: HTTP 401 is auth" "$(dj die "Render GET /x -> HTTP 401 (the key is wrong or expired)")" auth
expect "die_json: die_auth says auth" "$(dj die_auth "no way in")" auth
expect "die_json: die_conflict says conflict" "$(dj die_conflict "already there")" conflict
expect "die_json: Usage says usage" "$(dj die "Usage: deploys x")" usage

# 330: the checks a host's GitHub app posts are no CI.
echo '{"statuses":[]}' > "$tmp/s.json"
echo '{"check_runs":[{"name":"Header rules - x","status":"completed","conclusion":"failure","app":{"slug":"netlify"}},{"name":"test","status":"completed","conclusion":"success","app":{"slug":"github-actions"}}]}' > "$tmp/r.json"
expect "CI: a red Netlify check run does not make CI red" "$( (DEPLOYS_LIB=1 . ./deploys; jq -nc --slurpfile s "$tmp/s.json" --slurpfile r "$tmp/r.json" "$CI_RULE" | jq -r .state) )" green
sed 's/"conclusion":"success"/"conclusion":"failure"/' "$tmp/r.json" > "$tmp/r2.json" && mv "$tmp/r2.json" "$tmp/r.json"   # no sed -i: BSD differs
expect "CI: a red check of the repo itself is red" "$( (DEPLOYS_LIB=1 . ./deploys; jq -nc --slurpfile s "$tmp/s.json" --slurpfile r "$tmp/r.json" "$CI_RULE" | jq -r .state) )" red

# 328, 339: a config file that another run holds is not written over; ignore makes its file whole and leaves no temp file.
: > "$DEPLOYS_CONFIG/stars.json.lock"
out="$(bash deploys star alpha 2>&1)"; rc=$?
expect "star: a busy file stops with exit 1" "$rc" 1
has "star: says it is busy" "$out" "stars.json is busy"
rm -f "$DEPLOYS_CONFIG/stars.json.lock"
# lock/unlock and freeze are config commands too: a held file lock stops them, they do not write anyway.
: > "$DEPLOYS_CONFIG/project-locks.json.lock"
out="$(bash deploys lock alpha "freeze for a test" 2>&1)"; rc=$?
expect "lock: a busy locks file stops with exit 1" "$rc" 1
has "lock: says it is busy" "$out" "project-locks.json is busy"
expect "lock: nothing was written while it was busy" "$(ls "$DEPLOYS_CONFIG/project-locks.json" 2>/dev/null | wc -l | tr -d ' ')" 0
rm -f "$DEPLOYS_CONFIG/project-locks.json.lock"
: > "$DEPLOYS_CONFIG/window.json.lock"
out="$(bash deploys freeze add fri 15:00 2>&1)"; rc=$?
expect "freeze add: a busy window file stops with exit 1" "$rc" 1
has "freeze add: says it is busy" "$out" "window.json is busy"
expect "freeze add: nothing was written while it was busy" "$(ls "$DEPLOYS_CONFIG/window.json" 2>/dev/null | wc -l | tr -d ' ')" 0
rm -f "$DEPLOYS_CONFIG/window.json.lock"
bash deploys star alpha >/dev/null 2>&1; expect "star: works when the lock is gone" "$(jq -r '.[0]' "$DEPLOYS_CONFIG/stars.json")" alpha
rm -f "$DEPLOYS_CONFIG/ignored.json"; bash deploys ignore --list >/dev/null 2>&1
expect "ignore: the list file is made whole" "$(cat "$DEPLOYS_CONFIG/ignored.json")" "[]"
echo alpha > "$DEPLOYS_CONFIG/names"; bash deploys ignore zzz >/dev/null 2>&1
expect "ignore: a typo leaves no temp file" "$(find "$DEPLOYS_CONFIG" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c '^\.ignore\.')" 0

# 394: version --json is made by jq.
expect "version --json: valid, with the providers" "$(bash deploys --version --json | jq -r '.providers | length > 5')" true

# 433: notify-test shows the exit code of your command.
out="$(DEPLOYS_NOTIFY_CMD='cat >/dev/null; exit 3' bash deploys notify-test 2>&1)"; rc=$?
expect "notify-test: a failing command is exit 1" "$rc" 1
has "notify-test: shows the exit code" "$out" "DEPLOYS_NOTIFY_CMD: exit 3"
expect "notify-test --json: the command's message arrives" "$(DEPLOYS_NOTIFY_CMD='cat > '"$tmp"'/got' bash deploys notify-test --json | jq -r .command.exit):$(cat "$tmp/got")" "0:Deploy Center: test message"

# 409: completion uninstall takes out the line install added, and only that.
printf 'export A=1\n' > "$HOME/.zshrc"
bash deploys completion install zsh --yes >/dev/null
has "completion uninstall: says what it would remove" "$(bash deploys completion uninstall zsh)" "Would remove"
bash deploys completion uninstall zsh --yes >/dev/null
expect "completion uninstall: the rest of the file stays" "$(cat "$HOME/.zshrc")" "export A=1"
has "completion uninstall: nothing left to remove" "$(bash deploys completion uninstall zsh --yes)" "Nothing to remove"

# 346: the completion script is kept and used again.
a="$(bash deploys completion zsh)"; kept="$(find "$DEPLOYS_CONFIG/completions" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c '^zsh\.')"
b="$(bash deploys completion zsh)"
expect "completion: a copy is kept" "$kept" 1
expect "completion: the second answer is the same" "$b" "$a"
printf '#changed\n' > "$DEPLOYS_CONFIG/completions/$(find "$DEPLOYS_CONFIG/completions" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep '^zsh\.')"
expect "completion: a kept copy is used" "$(bash deploys completion zsh)" "#changed"
sleep 1; touch lib/x-star.sh   # a newer lib file: made again
expect "completion: a newer lib file makes it again" "$([ "$(bash deploys completion zsh)" = "$a" ] && echo same)" same

# Values for `rollback --to`, `logs --id`, `watch` and `verify --path`, from local files; the names refresh.
cj="$DEPLOYS_JOURNAL"; export DEPLOYS_JOURNAL="$tmp/comp.jsonl"
printf '%s\n' '{"name":"web","detail":"Started from the terminal (dpl_one)"}' '{"name":"web","deployId":"dpl_two"}' '{"name":"api","detail":"(dpl_other)"}' '{"name":"web","detail":"Started from the terminal (no id)"}' 'broken' > "$DEPLOYS_JOURNAL"
expect "completion values: this project's deploy ids, newest first" "$(bash deploys completion values ids vercel:web | tr '\n' ' ')" "dpl_two dpl_one "
expect "completion values: health paths" "$(bash deploys completion values paths web | tr '\n' ' ')" "/health / "
export DEPLOYS_JOURNAL="$cj"
has "completion bash: values after --to" "$(bash deploys completion bash)" "completion values ids"
has "completion zsh: stale names are read again in the background" "$(bash deploys completion zsh)" "command deploys list --json"
has "completion fish: the same" "$(bash deploys completion fish)" "__deploys_fresh"

# http_call: a redirect never goes down to plain http
expect "http_call: redirects only to https" "$(grep -c -e '--proto-redir "=https"' lib/http.sh)" 1

# deploy-at: an observer cannot plan a deploy; nothing is asked of a host and nothing is written (the preview stays open).
out="$(DEPLOYS_READONLY=1 bash deploys deploy-at some-app 23:59 --yes 2>&1)"; rc=$?
expect "deploy-at --yes as an observer: exit 1" "$rc" 1
has "deploy-at --yes as an observer: refused" "$out" "Observer mode"
expect "deploy-at --yes as an observer: nothing planned" "$([ -e "$DEPLOYS_CONFIG/deploy-at.json" ] && echo file || echo none)" none
has "deploy-at --yes as an observer: journal" "$(cat "$DEPLOYS_JOURNAL" 2>/dev/null)" "Refused in observer mode"

# deploy-at cancel: an observer cannot drop a planned deploy either.
out="$(DEPLOYS_READONLY=1 bash deploys deploy-at cancel some-app 2>&1)"; rc=$?
expect "deploy-at cancel as an observer: exit 1" "$rc" 1
has "deploy-at cancel as an observer: refused" "$out" "Observer mode"

echo; [ "$fails" = 0 ] && echo "cli bug tests: all ok" || { echo "cli bug tests: $fails failed"; exit 1; }

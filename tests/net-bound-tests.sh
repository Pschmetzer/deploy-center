#!/bin/bash
# No background run waits for ever for the network or for another run (lib/netbound.sh, cli_limit, job_limited): a git or gh
# that hangs is ended, an answer that never came is not taken for "nothing changed", and a scheduled job has an end.
# Temp folders and fake commands only. Run: tests/net-bound-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }
quick() { [ "$2" -lt 15 ] && ok "$1: within its limit" || fail "$1" "took ${2}s"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
export HOME="$tmp/home" DEPLOYS_CONFIG="$tmp/config" DEPLOYS_JOURNAL="$tmp/journal.jsonl" NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1 DEPLOYS_NOTIFY=0
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
real_git="$(command -v git)"
# git: whatever goes to a remote hangs, the rest is the real one. gh: every call hangs, except what $tmp/gh-merged answers.
cat > "$tmp/bin/git" <<SH
#!/bin/bash
for a in "\$@"; do case " \${HANG:-fetch push pull clone ls-remote} " in *" \$a "*) echo "\$a" >> "$tmp/git.log"; exec sleep 40 ;; esac; done
exec "$real_git" "\$@"
SH
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in *"--jq .merged"*) [ ! -e "$tmp/gh-merged" ] || { echo true; exit 0; }; echo false; exit 0 ;; esac
exec sleep 40
SH
chmod +x "$tmp/bin/git" "$tmp/bin/gh"
lib() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 DEPLOYS_GIT_NET_SECS=1 DEPLOYS_GIT_CLONE_SECS=1 DEPLOYS_CLI_TIMEOUT=1 bash -c ". ./deploys; set +e; $1" 2>&1; }

# each <command>: in the background, its verdict into a file of its own (read after the last wait).
en=0; each() { en=$((en + 1)); ( s=$SECONDS; out="$(lib "$1; echo rc=\$?")"; n="${1//$tmp/}"; has "$n: 124" "$out" "rc=124"; quick "$n" $((SECONDS - s)) ) > "$tmp/each.$en" & }

"$real_git" init -q -b main "$tmp/repo"; echo a > "$tmp/repo/a"; "$real_git" -C "$tmp/repo" add a; "$real_git" -C "$tmp/repo" commit -qm a
"$real_git" -C "$tmp/repo" remote add origin https://git.example.com/acme/app.git

# --- git ------------------------------------------------------------------------------------------------------------
for c in "git_net -C '$tmp/repo' fetch -q origin" "repos_git -C '$tmp/repo' push -q origin main" "stranded_git -C '$tmp/repo' ls-remote origin" \
         "prs_git -C '$tmp/repo' fetch -q origin" "prs_git clone -q https://git.example.com/acme/app.git '$tmp/c'"; do
  each "$c"
done
wait
has "the message names the command and the setting" "$(lib "git_net -C '$tmp/repo' push origin main")" "git push: no answer after 1s (DEPLOYS_GIT_NET_SECS)"
expect "a local command runs as it is" "$(lib "git_net -C '$tmp/repo' -c core.x=fetch log --format=%s")" a
s=$SECONDS; has "main-check: a fetch that hangs is said" "$(lib "mc_check_one acme/app '$tmp/repo' true 1")" "git fetch failed"; quick "main-check" $((SECONDS - s))
s=$SECONDS; lib "dispatch_base() { :; }; codex_scan_fetch '$tmp/repo'" >/dev/null; quick "codex fetch" $((SECONDS - s))
# A clone in the background ends too, and leaves no mark and no half clone behind.
lib "prs_clone_bg acme/app '$tmp/cache.git'" >/dev/null
for _ in $(seq 1 80); do [ -e "$tmp/cache.git.cloning" ] || break; sleep 0.1; done
expect "background clone: ended, mark and half clone gone" "$(ls -d "$tmp/cache.git"* 2>/dev/null)" ""
echo "$$ 1000" > "$tmp/old.cloning"
expect "background clone: a mark from before a restart does not count" "$(lib "prs_cloning '$tmp/old' && echo yes || echo no")" no
echo "$$ $(date +%s)" > "$tmp/old.cloning"
expect "background clone: a running one does" "$(lib "DEPLOYS_GIT_CLONE_SECS=100; prs_cloning '$tmp/old' && echo yes || echo no")" yes
# The checkout of a scan reads the files from GitHub (a clone without contents): it has the limit of a clone, and gives its lock back.
"$real_git" clone -q "$tmp/repo" "$tmp/scan/repos/acme_app" 2>/dev/null
s=$SECONDS; out="$(HANG="worktree" lib "SCAN_DIR='$tmp/scan'; sc_slug() { echo acme_app; }; git() { [ \"\$4\" = prune ] || command git \"\$@\"; }; DEPLOYS_GIT_NET_SECS=20; sc_checkout acme/app main '$tmp/w'; echo rc=\$?; ls \"\$CONFIG_DIR/locks\"")"
expect "scan checkout: a hanging worktree is ended, the lock is free" "$out" $'git worktree failed\nrc=1'; quick "scan checkout" $((SECONDS - s))
# Every git call to a remote goes through git_net (or has its own limit): a new one without fails here.
left="$(grep -nE '(^|[^a-z_])git( -[cC] ("[^"]*"|'"'[^']*'"'|[^ ]+))* (fetch|clone|push|pull|ls-remote)( |$)' deploys lib/*.sh \
  | grep -vE '^[^:]*:[0-9]+:[[:space:]]*(#|[A-Z0-9-])|alarm|with_timeout|`git|echo |x-speed.sh|x-stale-branches.sh|dispatchplan.sh|x-tasks.sh|git fetch failed' || true)"
expect "no git call to a remote without a limit" "$left" ""

# --- gh -------------------------------------------------------------------------------------------------------------
for c in "pr create --repo acme/app --title secret" "pr ready 1" "pr merge 1" "repo clone acme/app '$tmp/x'"; do
  each "gh $c"
done
wait; cat "$tmp"/each.*; fails=$((fails + $(cat "$tmp"/each.* | grep -c '^FAIL')))
has "gh pr create: three times the limit" "$(lib "gh pr create --repo acme/app")" "gh: pr create: no answer after 3s"
row='{"pr":7,"headOid":"abc","methods":["merge"],"repo":"acme/app","base":"main"}'
out="$(lib "prs_merge_method() { echo merge; }; prs_gh_merge '$row' acme/app; echo rc=\$?")"
has "merge without an answer, not merged: failed" "$out" "rc=1"
: > "$tmp/gh-merged"
out="$(lib "prs_merge_method() { echo merge; }; prs_gh_merge '$row' acme/app; echo rc=\$?")"
expect "merge without an answer, but merged: counts as merged" "$out" $'merge\nrc=0'

# Two pull requests in a group: after the first merge GitHub does not say where the base is. The second must wait.
out="$(lib 'n=0; prs_remote_url() { echo x; }; prs_merge_method() { echo merge; }; prs_event() { echo "$1 $(jq -r .pr <<<"$2") $3"; }
  prs_skip() { echo "skip $(jq -r .pr <<<"$1"): $2"; }; prscheck_status() { :; }; prs_gh_merge() { echo merge; }
  prs_git() { [ -e "'"$tmp"'/asked" ] && return 124; : > "'"$tmp"'/asked"; echo "aaa	refs/heads/main"; }
  prscheck_merge acme/app main aaa "[{\"pr\":1,\"headOid\":\"a\"},{\"pr\":2,\"headOid\":\"b\"}]"')"
has "group: the first is merged" "$out" "merge 1 merged"
has "group: no answer about the base, the second waits" "$out" "skip 2: GitHub did not say where main is"
case "$out" in *"merge 2"*) fail "group: the second is not merged" "$out" ;; *) ok "group: the second is not merged" ;; esac

# --- waits ----------------------------------------------------------------------------------------------------------
echo x > "$tmp/file"
s=$SECONDS; out="$(lib "DEPLOYS_QUEUE_WAIT=1; dsess_queue_file() { echo '$tmp/file/queue.json'; }; idlearch_queue_add '{\"id\":\"a\"}'; echo rc=\$?")"
has "archive queue: a folder that cannot be written ends the wait" "$out" "rc=1"; quick "archive queue" $((SECONDS - s))
mkdir -p "$tmp/q/queue.json.lock"; ( : ) & dead=$!; wait "$dead"; echo "$dead" > "$tmp/q/queue.json.lock/pid"
out="$(lib "DEPLOYS_QUEUE_WAIT=1; dsess_queue_file() { echo '$tmp/q/queue.json'; }; dsess_queue_read() { echo '[]'; }; dsess_queue_write() { cat; }; idlearch_queue_add '{\"id\":\"a\"}'")"
expect "archive queue: the lock of a dead run is free" "$out" '[{"id":"a"}]'
s=$SECONDS
lib 'DEPLOYS_CODEX_WAIT=2; codex_scan_lock() { echo scan; }; job_locked() { return 0; }; cfa_change() { :; }; cfa_sync() { :; }; cfa_pass() { return 0; }
  x_codex_main() { echo "A bug scan is already running." >&2; return 1; }; cfa_note() { echo "note $2"; }; cfa_run "" 0' > "$tmp/cfa.out" & pid=$!
for _ in $(seq 1 150); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
kill -0 "$pid" 2>/dev/null && { fail "fix-all: a scan that hangs does not hold it for ever" "still waiting"; pkill -P "$pid"; kill "$pid"; } || ok "fix-all: a scan that hangs does not hold it for ever"
has "fix-all: it says so" "$(cat "$tmp/cfa.out")" "already running"

# --- scheduled jobs -------------------------------------------------------------------------------------------------
# main-check with a command that hangs, as launchd would run it: ended after the limit, its children too.
cat > "$tmp/fake" <<SH
#!/bin/bash
echo "\$BASHPID limited=\${DEPLOYS_BG_LIMITED:-} \$*" >> "$tmp/job.log"
sleep 40 & echo \$! > "$tmp/kid"; wait
SH
chmod +x "$tmp/fake"
gone() { case "$(ps -o stat= -p "$1" 2>/dev/null)" in ''|Z*) return 0 ;; esac; return 1; }
s=$SECONDS; out="$(lib "SELF='$tmp/fake' DEPLOYS_LOG_ROTATE=1 DEPLOYS_BG_MAX_SECS=1; job_limited nightly run; echo not here")"
has "scheduled job: ended after its limit" "$out" "deploys nightly run: stopped after 1 seconds"; quick "scheduled job" $((SECONDS - s))
case "$out" in *"not here"*) fail "scheduled job: nothing runs after it" "$out" ;; *) ok "scheduled job: nothing runs after it" ;; esac
has "scheduled job: the same arguments, marked" "$(cat "$tmp/job.log")" "limited=1 nightly run"
gone "$(cat "$tmp/kid")" && ok "scheduled job: its child is gone" || fail "scheduled job: its child is gone" "still running"
expect "by hand: no limit" "$(lib "SELF='$tmp/fake'; unset DEPLOYS_LOG_ROTATE; job_limited nightly run; echo on")" on
expect "night queue: its own limits" "$(lib "SELF='$tmp/fake' DEPLOYS_LOG_ROTATE=1; job_limited night-queue run --yes; echo on")" on
expect "inside a limited run: not twice" "$(lib "SELF='$tmp/fake' DEPLOYS_LOG_ROTATE=1 DEPLOYS_BG_LIMITED=1; job_limited nightly run; echo on")" on
# launchctl bootout sends TERM to the job: the run behind the limit ends as well.
rm -f "$tmp/kid"; DEPLOYS_LIB=1 bash -c ". ./deploys; SELF='$tmp/fake' DEPLOYS_LOG_ROTATE=1; job_limited guard" >/dev/null 2>&1 & pid=$!
for _ in $(seq 1 100); do [ -s "$tmp/kid" ] && break; sleep 0.1; done
kill -TERM "$pid"; wait "$pid" 2>/dev/null
gone "$(cat "$tmp/kid")" && ok "scheduled job: a TERM ends its children" || fail "scheduled job: a TERM ends its children" "still running"
expect "a real scheduled command works as before" "$(DEPLOYS_LOG_ROTATE=1 bash ./deploys --version)" "$(bash ./deploys --version)"
# The detached runs (autofix on this Mac, scan, check, codex fix-all) start with a limit.
for f in deploys lib/autofixlocal.sh lib/x-codexfixall.sh; do
  expect "$f: no detached run without a limit" "$(grep -nE '^[^#]*(nohup|setsid).*"\$SELF"' "$f")" ""
done

[ "$fails" = 0 ] && echo "All tests passed." || { echo "$fails test(s) failed."; exit 1; }

#!/bin/bash
# Tests for small CLI commands that had none: `where`, an unknown command, --version, and `help` listing
# every command the dispatcher knows. gh, vercel and security are stand-ins (no real login is read). No network.
# Run: bash tests/cli-misc-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$2] holds [$3]" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home"
unset RENDER_API_KEY VERCEL_TOKEN
for t in gh vercel security glab; do printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/$t"; chmod +x "$tmp/bin/$t"; done
cli() {  # cli <args...>: stdout and stderr, the exit code on the last line
  local out rc
  out="$(env -u DEPLOYS_LIB -u DEPLOYS_JOURNAL PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" \
    NO_COLOR=1 DEPLOYS_NO_GITHUB=1 bash ./deploys "$@" 2>&1)"; rc=$?
  printf '%s\n%s' "$out" "$rc"
}

# --- no command: a short overview; --help stays complete ---
o="$(cli)"
expect "no command: exit 2 (a wrong call)" "${o##*$'\n'}" 2
has "no command: the overview points at --help" "$o" "All commands: deploys --help"
[ "$(wc -l <<<"$o")" -lt 20 ] && ok "no command: short" || fail "no command: short" "$(wc -l <<<"$o") lines"
h="$(PAGER=false cli --help)"
has "--help without a terminal: not through the pager" "$h" "deploys doctor"

# --- where ---
w="$(RENDER_API_KEY=rnd_NOTAREALKEY0123456789 cli where)"
has "where: version" "$w" "version      $(bash ./deploys --version)"
has "where: the config folder" "$w" "config       $tmp/config"
has "where: render's key comes from the environment" "$w" "render key   environment (RENDER_API_KEY)"
hasnt "where: the key itself is never printed" "$w" "NOTAREALKEY"
has "where: no login is shown as such" "$w" "github user  not logged in"
has "where: autofix without routine or token" "$w" "autofix      routine none, token none"
expect "where: exit 0" "${w##*$'\n'}" 0
w2="$(cli where)"
has "where: without a key, none" "$w2" "render key   none"

# --- global flags: a flag that is a text stays a text ---
n="$(cli note web --json)"; has "note: --json alone is the text" "$n" "Noted for web: --json"
expect "note: exit 0" "${n##*$'\n'}" 0
has "note: --json after the text is still the flag" "$(cli note web hello --json)" '"note":"hello"'
has "lock: a flag as the reason" "$(cli lock web --force)" "web is locked: --force"
has "lock list: --json still counts" "$(cli lock list --json)" '"web"'
f="$(cli deploy --force web)"
expect "--force before the project: a wrong call" "${f##*$'\n'}" 2
has "--force before the project: says where the word went" "$f" 'reason, here "web"'
q="$(cli quiet-days --days 2 --json)"
expect "quiet-days --json is JSON" "$(printf '%s' "${q%$'\n'*}" | jq -r .days 2>/dev/null)" 2

# --- unknown command and options ---
u="$(cli frobnicate)"
expect "unknown command: exit 2 (a wrong call)" "${u##*$'\n'}" 2
has "unknown command: points to help" "$u" "help"
expect "--version: one line, a version number" "$(bash ./deploys --version | grep -cE '^[0-9]+\.[0-9]+\.[0-9]+$')" 1
expect "--version matches VERSION" "$(bash ./deploys --version)" "$(tr -d '[:space:]' < VERSION)"

# The test guard knows this account's home folder, whatever HOME says: the real history is refused.
if [ "$DEPLOYS_TEST_REAL_HOME" = "$(eval "echo ~$(id -un)")" ]; then   # not in a container that moved HOME
  g="$(DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$DEPLOYS_TEST_REAL_HOME/.config/deploys/journal.jsonl" bash ./deploys --version 2>&1)"
  has "test run: the real history is refused" "$g" "must not write the real history"
fi

# --- time limits, locks, journal ---
lib() {  # lib <script>: run it with deploys sourced as a library
  env PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/config" DEPLOYS_JOURNAL="$tmp/journal.jsonl" HOME="$tmp/home" NO_COLOR=1 bash -c ". ./deploys; $1" 2>&1
}
printf '#!/bin/bash\ntrap "" TERM\nsleep 30 &\necho $! > "%s"\nwait\nsleep 30\n' "$tmp/kid" > "$tmp/bin/deaf"; chmod +x "$tmp/bin/deaf"
gone() { ! pid_alive "$1"; }
for call in "with_timeout 1 deaf" "DEPLOYS_CLI_TIMEOUT=1 cli_limit deaf"; do
  # Timed around the call alone: sourcing deploys takes many seconds on a busy Mac.
  rm -f "$tmp/kid"; r="$(lib "rc=0; s=\$SECONDS; $call >/dev/null 2>&1 || rc=\$?; echo \$rc \$((SECONDS - s))")"
  expect "$call: exit 124" "${r% *}" 124
  [ "${r#* }" -lt 10 ] && ok "$call: a program that ignores TERM does not hold it" || fail "$call" "took ${r#* }s"
  kid="$(cat "$tmp/kid" 2>/dev/null)"; [ -z "$kid" ] || wait_for 5 gone "$kid"
  [ -n "$kid" ] && ok "$call: the child was started" || fail "$call: the child was started" "no pid written"
  [ -n "$kid" ] && pid_alive "$kid" && fail "$call: its child is gone" "still running" || ok "$call: its child is gone"
done
expect "with_timeout: the exit code of the command" "$(lib 'rc=0; with_timeout 5 bash -c "exit 7" || rc=$?; echo $rc')" 7

j="$(lib 'journal_add cli ghp_NOTAREALTOKEN0123456789 note x; tail -n 1 "$DEPLOYS_JOURNAL"')"
hasnt "journal: a token as a name is masked" "$j" NOTAREALTOKEN
printf '{"at":"2026-01-01T00:00:00Z","name":"a"}\r\n' > "$tmp/journal.jsonl"
lib 'journal_add cli web note hi' >/dev/null
has "journal verify: CRLF lines keep the link" "$(DEPLOYS_JOURNAL="$tmp/journal.jsonl" lib 'env -u DEPLOYS_LIB bash ./deploys journal verify --json')" '"linked":1,"unlinked":0,"broken":[]'

# mtime: GNU stat first, else BSD stat. lock_clear_stale gives back a lock a new holder made in between.
printf '#!/bin/bash\n[ "$1" = -c ] && { echo 111; exit 0; }\necho 222\n' > "$tmp/bin/stat"; chmod +x "$tmp/bin/stat"
expect "mtime: GNU stat" "$(lib 'mtime x')" 111
printf '#!/bin/bash\n[ "$1" = -c ] && exit 1\necho 222\n' > "$tmp/bin/stat"
expect "mtime: BSD stat" "$(lib 'mtime x')" 222
rm -f "$tmp/bin/stat"
: > "$tmp/a.lock"
r="$(lib "mtime() { case \$1 in *.stale.*) echo 2 ;; *) echo 1 ;; esac; }; lock_clear_stale '$tmp/a.lock' 60; ls '$tmp' | grep -c 'a.lock'")"
expect "lock_clear_stale: a lock made in between is given back" "$r" 1

# --- help lists what the dispatcher knows (a command nobody can find is a command nobody uses) ---
h="$(bash ./deploys help 2>&1)"
# every command the dispatcher knows, read from the script, so a new one cannot be forgotten
cmds="$(sed -n 's/^  "\([a-z][a-z-]*\)[ "*].*/\1/p' deploys | sort -u)"
cmds="$(grep -vx -e details -e github-budget <<<"$cmds")"   # for the app: JSON only, not in the help
[ "$(wc -w <<<"$cmds")" -ge 29 ] && ok "help: the command list was read" || fail "help: the command list was read" "$cmds"
for c in $cmds; do
  has "help: names $c" "$h" "deploys $c"
done

# --- tables, the followed log ---
flib() { env PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 bash -c ". ./deploys; $1"; }
t="$(flib "printf 'a\\t\\tc\\nxx\\tyy\\tzz\\n' | table")"
row="$(sed -n 1p <<<"$t")"; two="$(sed -n 2p <<<"$t")"; row="${row%%c*}"; two="${two%%zz*}"
expect "table: an empty field keeps its column" "${#row}" "${#two}"
printf 'one\ntwo\n' > "$tmp/old"; printf 'seven\neight\n' > "$tmp/new"
has "logs --follow: a gap is said" "$(flib "log_new_lines '$tmp/old' '$tmp/new' 2>&1")" "some lines may be missing"
printf 'two\nthree\n' > "$tmp/new"
expect "logs --follow: with an overlap only the new line" "$(flib "log_new_lines '$tmp/old' '$tmp/new' 2>&1")" "three"

# --- vercel token from the keychain (instead of the refreshing CLI login) ---
vt="$tmp/vt"; mkdir -p "$vt"
printf '#!/bin/bash\necho "token=[${VERCEL_TOKEN:-}] $*" >> "%s/calls"\n[ "${VERCEL_TOKEN:-}" = vcp_good ] || [ -z "${VERCEL_TOKEN:-}" ] || exit 1\necho someone\n' "$vt" > "$vt/vercel"
printf '#!/bin/bash\ncase "$*" in *find-generic-password*deploy-center-vercel*) [ -f "%s/item" ] && cat "%s/item" && exit 0; exit 44;; -i) cat > "%s/saved"; exit 0;; esac\nexit 44\n' "$vt" "$vt" "$vt" > "$vt/security"
chmod +x "$vt/vercel" "$vt/security"
vcli() { env -u DEPLOYS_LIB -u DEPLOYS_JOURNAL -u VERCEL_TOKEN PATH="$vt:$tmp/bin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" \
  NO_COLOR=1 DEPLOYS_NO_GITHUB=1 bash ./deploys "$@" 2>&1; echo "rc=$?"; }
: > "$vt/calls"; vcli where >/dev/null
has "vercel: no keychain item, the CLI login is used (no token set)" "$(cat "$vt/calls")" "token=[] whoami"
printf 'vcp_good' > "$vt/item"; : > "$vt/calls"; vcli where >/dev/null
has "vercel: the keychain token goes to the CLI in its environment" "$(cat "$vt/calls")" "token=[vcp_good] whoami"
hasnt "vercel: the token is never an argument" "$(cat "$vt/calls")" "--token"
rm -f "$vt/item" "$vt/saved"
o="$(echo vcp_bad | vcli vercel set-key)"
has "vercel set-key: a token Vercel refuses is not saved" "$o" "nothing was saved"
expect "vercel set-key: nothing reached the keychain" "$([ -f "$vt/saved" ] && echo saved || echo none)" "none"
o="$(echo vcp_good | vcli vercel set-key)"
has "vercel set-key: a good token is saved" "$o" "Saved."
has "vercel set-key: under deploy-center-vercel" "$(cat "$vt/saved" 2>/dev/null)" "-s deploy-center-vercel -w \"vcp_good\""

# --- observer mode: every command is in one of two lists, and what writes is refused ---
ro() { DEPLOYS_READONLY=1 env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NO_GITHUB=1 bash ./deploys "$@" 2>&1; }
refused=(
  "deploy web" "rollback web" "cancel web" "deploy-changed --yes" "verify web" "freeze clear" "freeze remove 1"
  "unlock web" "limit web off" "config import x.json --yes" "scan start" "check start" "nightly run" "autoship on" "autoship run --yes"
  "autofix" "guard" "autodeploy allow web" "autodeploy revoke web" "vercel deploy web" "vercel map web o/r" "vercel autodeploy-off web"
  "render deploy web" "render rollback web" "hook deploy web" "netlify on web" "speed on"
  "claude cleanup" "claude archive session_x" "worklog 1 post --yes" "ticket-status web --yes" "sentry report web --yes"
)
for c in "${refused[@]}"; do
  has "observer: \"$c\" is refused" "$(ro $c)" "Observer mode"
done
o="$(ro freeze add fri 15:00; echo "rc=$?")"
hasnt "observer: freeze add only closes, so it is allowed" "$o" "Observer mode"
has "observer: freeze add really adds the rule" "$o" "Closed: fri 15:00"
expect "observer: freeze add ends well" "${o##*$'\n'}" "rc=0"
o="$(ro limit; echo "rc=$?")"
hasnt "observer: limit list only reads" "$o" "Observer mode"
expect "observer: limit list ends well" "${o##*$'\n'}" "rc=0"
# Every command of the dispatcher and of lib/x-*.sh is named here: a new one has to be sorted in. A command that changes
# something on a platform or GitHub, or opens what was closed for starts, belongs in the guard (and in the list above).
# The lists are tests/commands/writes.txt and reads.txt, one command per line in sorted order, so two pull requests that
# each add a command do not collide on one long line (IDEEN-44-big #11).
writes="$(tr '\n' ' ' < tests/commands/writes.txt)"
reads="$(tr '\n' ' ' < tests/commands/reads.txt)"
for f in writes reads; do
  expect "observer: tests/commands/$f.txt is sorted, one command a line" "$(LC_ALL=C sort -u "tests/commands/$f.txt" | cmp -s - "tests/commands/$f.txt" && echo ok)" ok
done
expect "observer: no command is in both lists" "$(cat tests/commands/writes.txt tests/commands/reads.txt | sort | uniq -d | tr '\n' ' ')" ""
# every label of a case line ("lock "*|"unlock "*), not only the first
names="$( { grep -E '^  "[a-z]' deploys | sed 's/).*//' | grep -oE '"[a-z][a-z-]*[ "*]' | sed 's/^"//; s/.$//'; sed -n 's/^# x-command: \([a-z][a-z0-9-]*\).*/\1/p' lib/x-*.sh; } | sort -u)"
unsorted=""
for c in $names; do case " $(echo $writes $reads) " in *" $c "*) ;; *) unsorted="$unsorted $c" ;; esac; done
expect "observer: every command is sorted into writes or reads" "$unsorted" ""

# A missing project name is a usage line, not bash's "unbound variable"
for c in logs url latest has; do
  o="$(cli vercel "$c")"
  has "vercel $c without a name: a usage line" "$o" "Usage: deploys vercel $c <project>"
  hasnt "vercel $c without a name: no unbound variable" "$o" "unbound variable"
done

echo
# --- every command with a required argument: without it, a usage line and exit 2 ---
needs="$(sed -n '2,/^$/p' deploys | sed -n 's/^#   deploys \([a-z][a-z-]*\) <[^p>][^>]*>.*/\1/p; s/^#   deploys \([a-z][a-z-]*\) <p[^>]\{1,\}>.*/\1/p' | sort -u)"
[ "$(wc -w <<<"$needs")" -ge 10 ] && ok "usage: the help names commands with a required argument" || fail "usage" "only: $needs"
for c in $needs; do
  o="$(cli "$c")"
  case "${o##*$'\n'}:$o" in 2:"Error: Usage:"*) ok "usage: $c" ;; *) fail "usage: $c without an argument" "$o" ;; esac
done

# --- --json: what comes on stdout is JSON, errors go to stderr ---
for c in doctor window freeze "lock list" ignore digest timeline recovery outages quiet-days when weeks streak failing pairs bursts by-platform \
         after-hours buildtimes overdue slo besttime flaky trend shortcuts heatmap limit snooze owners zones oncall cost ledger providers --version \
         "journal verify" changed plan agenda rules "group list" tips team-budget claim; do
  # shellcheck disable=SC2086
  out="$(env -u DEPLOYS_LIB -u DEPLOYS_JOURNAL PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NO_GITHUB=1 bash ./deploys $c --json 2>"$tmp/err")"; rc=$?
  if [ -n "$out" ] && jq -e -s 'length == 1' <<<"$out" >/dev/null 2>&1; then ok "json: $c"
  elif [ -z "$out" ] && [ "$rc" != 0 ] && [ -s "$tmp/err" ]; then ok "json: $c (an error, on stderr only)"
  else fail "json: $c (exit $rc)" "$(head -c 200 <<<"$out")"; fi
done

# --- shortcuts: the list of ⌘/ (app/ShortcutSheet.swift) ---
expect "shortcuts: every entry of the app's list" "$(cli shortcuts --json | sed '$d' | jq '[.groups[].entries[]] | length')" "$(grep -c '\.init(keys:' app/ShortcutSheet.swift)"
has "shortcuts: a word narrows it, in German" "$(cli shortcuts --lang de palette)" "Befehlspalette"
has "shortcuts: as a Markdown table" "$(cli shortcuts --markdown)" "| --- | --- |"
has "shortcuts: nothing fits" "$(cli shortcuts xyzzy)" "No shortcut matches."

# --- cache_name_v: different keys, different files; no name leaves the folder ---
cn() { env DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" bash -c '. ./deploys; for k in "$@"; do cache_name_v v "$k"; printf "%s\n" "$v"; done' _ "$@"; }
keys=("a_b/c@x" "a/b_c@x" "a/b/c_x" "a_b_c/x@y" "o/r@main" "o/r@main_x" "o/r_main@x" "../..@x" "a/..@.." "a/.@.")
names="$(cn "${keys[@]}")"
expect "cache_name: no two keys share a file" "$(sort -u <<<"$names" | grep -c .)" "${#keys[@]}"
expect "cache_name: no name holds a slash or is a folder" "$(grep -cE '/|^\.\.?$' <<<"$names")" 0

# --- main-check: --force needs no reason (it starts nothing), and one broken repo does not end the run ---
mck() { DEPLOYS_CONFIG="$tmp/mck" DEPLOYS_NOTIFY=0 env -u DEPLOYS_LIB bash ./deploys main-check "$@" 2>/dev/null; }
mkdir -p "$tmp/mck"
has "main-check --force: nothing configured is said" "$(mck --force)" "main-check: nothing configured"
has "deploy --force still needs a reason" "$(cli deploy acme --force)" "--force needs a reason"
git init -q --bare "$tmp/mck/origin.git"; git clone -q "$tmp/mck/origin.git" "$tmp/mck/clone" 2>/dev/null
git -C "$tmp/mck/clone" -c user.email=a@b.invalid -c user.name=t commit -q --allow-empty -m one
git -C "$tmp/mck/clone" push -q origin HEAD:main; git -C "$tmp/mck/clone" remote set-head origin main
jq -n --arg d "$tmp/mck" '{repos: {"acme/gone": {dir: ($d + "/none")}, "acme/ok": {dir: ($d + "/clone"), cmd: "true"}}}' > "$tmp/mck/main-check-config.json"
o="$(mck --force)"; rc=$?
has "main-check: the good repo is checked after a broken one" "$o" "acme/ok: main is green"
expect "main-check: and the run still ends with 1" "$rc" 1
has "main-check: the broken one says why" "$(DEPLOYS_CONFIG="$tmp/mck" DEPLOYS_NOTIFY=0 env -u DEPLOYS_LIB bash ./deploys main-check --force 2>&1 >/dev/null)" "acme/gone: $tmp/mck/none is not a git clone"

if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "All misc CLI tests passed."

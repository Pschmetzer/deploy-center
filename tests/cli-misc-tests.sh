#!/bin/bash
# Tests for small CLI commands that had none: `where`, an unknown command, --version, and `help` listing
# every command the dispatcher knows. gh, vercel and security are stand-ins (no real login is read). No network.
# Run: bash tests/cli-misc-tests.sh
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

# --- time limits, locks, journal ---
lib() {  # lib <script>: run it with deploys sourced as a library
  env PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/config" DEPLOYS_JOURNAL="$tmp/journal.jsonl" HOME="$tmp/home" NO_COLOR=1 bash -c ". ./deploys; $1" 2>&1
}
printf '#!/bin/bash\ntrap "" TERM\nsleep 30 &\necho $! > "%s"\nwait\nsleep 30\n' "$tmp/kid" > "$tmp/bin/deaf"; chmod +x "$tmp/bin/deaf"
for call in "with_timeout 1 deaf" "DEPLOYS_CLI_TIMEOUT=1 cli_limit deaf"; do
  rm -f "$tmp/kid"; s="$(date +%s)"; r="$(lib "rc=0; $call >/dev/null 2>&1 || rc=\$?; echo \$rc")"
  expect "$call: exit 124" "$r" 124
  [ "$(( $(date +%s) - s ))" -lt 10 ] && ok "$call: a program that ignores TERM does not hold it" || fail "$call" "took too long"
  sleep 0.3; kill -0 "$(cat "$tmp/kid" 2>/dev/null)" 2>/dev/null && fail "$call: its child is gone" "still running" || ok "$call: its child is gone"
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
for c in doctor changed deploy-changed plan deploy rollback cancel journal status watch logs history explain diff notes open ignore \
         certs creds idle list verify secrets risk ci window freeze digest timeline where triggers; do
  has "help: names $c" "$h" "deploys $c"
done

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
has "vercel set-key: under deploy-center-vercel" "$(cat "$vt/saved" 2>/dev/null)" "-s deploy-center-vercel -w vcp_good"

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
         after-hours buildtimes overdue slo besttime flaky trend heatmap limit snooze owners zones oncall cost ledger providers --version \
         "journal verify" changed plan agenda rules "group list" tips team-budget claim; do
  # shellcheck disable=SC2086
  out="$(env -u DEPLOYS_LIB -u DEPLOYS_JOURNAL PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NO_GITHUB=1 bash ./deploys $c --json 2>"$tmp/err")"; rc=$?
  if [ -n "$out" ] && jq -e -s 'length == 1' <<<"$out" >/dev/null 2>&1; then ok "json: $c"
  elif [ -z "$out" ] && [ "$rc" != 0 ] && [ -s "$tmp/err" ]; then ok "json: $c (an error, on stderr only)"
  else fail "json: $c (exit $rc)" "$(head -c 200 <<<"$out")"; fi
done

# --- cache_name_v: different keys, different files; no name leaves the folder ---
cn() { env DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" bash -c '. ./deploys; for k in "$@"; do cache_name_v v "$k"; printf "%s\n" "$v"; done' _ "$@"; }
keys=("a_b/c@x" "a/b_c@x" "a/b/c_x" "a_b_c/x@y" "o/r@main" "o/r@main_x" "o/r_main@x" "../..@x" "a/..@.." "a/.@.")
names="$(cn "${keys[@]}")"
expect "cache_name: no two keys share a file" "$(sort -u <<<"$names" | grep -c .)" "${#keys[@]}"
expect "cache_name: no name holds a slash or is a folder" "$(grep -cE '/|^\.\.?$' <<<"$names")" 0

if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "All misc CLI tests passed."

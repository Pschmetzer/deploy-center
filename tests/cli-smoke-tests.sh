#!/bin/bash
# Every command of the dispatcher and of lib/x-*.sh, run bare and with --json: none may end in a bash or jq error
# ("unbound variable", "command not found", "jq: error", a syntax error) or hang. Each runs in an empty home and
# config, from an empty folder, with stand-ins for every platform CLI and a curl that reaches nothing, so nothing
# can start a build or touch an account. A command that waits or runs on by design is left out (SKIP).
# Run: bash tests/cli-smoke-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }

root="$PWD"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/cwd" "$tmp/home"
for x in gh vercel claude codex launchctl security osascript netlify flyctl railway heroku doctl aws firebase deployctl \
  wrangler pmset sysctl lsof pgrep docker npm whois open pbcopy terminal-notifier; do
  printf '#!/bin/sh\necho "$0 $*" >> "%s/called"\nexit 1\n' "$tmp" > "$tmp/bin/$x"
done
printf '#!/bin/sh\necho "curl $*" >> "%s/called"\necho "curl: (7) no network in the smoke test" >&2\nexit 7\n' "$tmp" > "$tmp/bin/curl"
chmod +x "$tmp/bin"/*

# Commands that follow, watch or wait until stopped: they would only time out here.
# whatsnew prints the change log, which quotes old shell errors.
SKIP=" control watch journal-tail whatsnew "

names="$( { grep -E '^  "[a-z]' deploys | sed 's/).*//' | grep -oE '"[a-z][a-z-]*[ "*]' | sed 's/^"//; s/.$//'
  sed -n 's/^# x-command: \([a-z][a-z-]*\).*/\1/p' lib/x-*.sh; } | grep .. | sort -u)"
n="$(wc -w <<<"$names" | tr -d ' ')"
[ "$n" -ge 100 ] && ok "found $n commands" || fail "the command list" "only $n found"

# macOS has no `timeout`: perl's alarm does the same (exit 142).
command -v timeout >/dev/null 2>&1 || timeout() { perl -e 'alarm shift; exec @ARGV' "$@"; }

crash='unbound variable|syntax error|command not found|jq: error|parse error|bad substitution|integer expression expected'
bad=""
for c in $names; do
  case "$SKIP" in *" $c "*) continue ;; esac
  for a in "" --json; do
    out="$(cd "$tmp/cwd" && timeout 20 env PATH="$tmp/bin:/usr/bin:/bin" HOME="$tmp/home" DEPLOYS_CONFIG="$tmp/config" \
      DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_TESTING=1 DEPLOYS_NO_GITHUB=1 NO_COLOR=1 bash "$root/deploys" "$c" $a 2>&1)"
    rc=$?
    if [ "$rc" -ge 124 ] && [ "$rc" -le 127 ] || [ "$rc" = 142 ] || grep -qiE "$crash" <<<"$out"; then
      bad="$bad"$'\n'"  deploys $c $a (exit $rc): $(grep -iE "$crash" <<<"$out" | head -n 1)"
    fi
  done
done
[ -z "$bad" ] && ok "every command, bare and with --json, ends without a bash or jq error" || fail "commands that crash or hang" "$bad"
# deploys <command> --help: the help of that command, exit 0, and nothing else: no platform CLI, no curl, no journal.
bad=""
for c in $names; do
  case "$SKIP" in *" $c "*) continue ;; esac
  rm -f "$tmp/called" "$tmp/journal.jsonl"
  out="$(cd "$tmp/cwd" && timeout 20 env PATH="$tmp/bin:/usr/bin:/bin" HOME="$tmp/home" DEPLOYS_CONFIG="$tmp/config" \
    DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_TESTING=1 DEPLOYS_NO_GITHUB=1 NO_COLOR=1 bash "$root/deploys" "$c" --help 2>&1)"
  rc=$?
  if [ "$rc" != 0 ] || ! grep -q "deploys $c" <<<"$out"; then bad="$bad"$'\n'"  deploys $c --help (exit $rc): $(head -n 1 <<<"$out")"
  elif [ -s "$tmp/called" ] || [ -e "$tmp/journal.jsonl" ]; then bad="$bad"$'\n'"  deploys $c --help did more: $(head -n 1 "$tmp/called" 2>/dev/null)"; fi
done
[ -z "$bad" ] && ok "every command answers --help with its help and does nothing else" || fail "--help" "$bad"
# bash 3.2 reads this file for 40 s under UTF-8 without the C locale around it (deploys, after set -euo).
t0=$SECONDS; a="$(LC_ALL='' LC_CTYPE=C.UTF-8 /bin/bash "$root/deploys" --version 2>&1)"
[ $((SECONDS - t0)) -lt 20 ] && ok "a UTF-8 terminal does not slow the start down" || fail "UTF-8 start" "$((SECONDS - t0)) s: $a"
# Nothing was written outside the test's own folders (the empty working folder stays empty).
[ -z "$(ls -A "$tmp/cwd")" ] && ok "nothing was written to the working folder" || fail "files in the working folder" "$(ls -A "$tmp/cwd")"

echo
[ "$fails" = 0 ] && echo "cli-smoke: all passed" || { echo "cli-smoke: $fails failed"; exit 1; }

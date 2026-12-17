#!/bin/bash
# Tests for integrations/vercel-shim/vercel: which vercel it runs, when it reads the keychain, and that it cannot
# call itself forever. Stand-ins for `vercel` and `security`; no network, no real account, nothing is deployed.
# Run on its own (integrations/tests/vercel-shim.sh) or from integrations/tests/run.sh.
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
shim="$PWD/vercel-shim/vercel"
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect()   { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
contains() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/shim" "$tmp/shim2" "$tmp/real" "$tmp/sec" "$tmp/nosec"
cp "$shim" "$tmp/shim/vercel"; cp "$shim" "$tmp/shim2/vercel"
# The real CLI stand-in says what it got: its arguments and whether a token came in its environment.
cat > "$tmp/real/vercel" <<'SH'
#!/bin/bash
echo "real args=[$*] token=[${VERCEL_TOKEN:-}]"
SH
# security: answers with a token for the default service, and logs every call.
cat > "$tmp/sec/security" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/security.log"
case "\$*" in *"-s deploy-center-vercel "*|*"-s other-service "*) echo "tok-from-keychain" ;; *) exit 44 ;; esac
SH
chmod +x "$tmp/shim/vercel" "$tmp/shim2/vercel" "$tmp/real/vercel" "$tmp/sec/security"
# Only the tools the shim needs, so a real `security` (macOS) or a real `vercel` on this machine is never reached.
mkdir -p "$tmp/base"
for t in bash env dirname basename head grep id cat; do ln -s "$(command -v "$t")" "$tmp/base/$t"; done
base="$tmp/base"
to=""; command -v timeout >/dev/null 2>&1 && to="$(command -v timeout) 10"
run() { env -u VERCEL_TOKEN -u VERCEL_REAL_BIN -u DEPLOY_CENTER_VERCEL_SHIMS "$@" 2>&1; echo "rc=$?"; }

out="$(run PATH="$tmp/shim:$tmp/sec:$tmp/real:$base" vercel ls --prod)"
contains "vercel shim: runs the real CLI with the same arguments" "$out" "real args=[ls --prod]"
contains "vercel shim: hands the keychain token over" "$out" "token=[tok-from-keychain]"
contains "vercel shim: the account is the user" "$(cat "$tmp/security.log")" "find-generic-password -a "
out="$(run PATH="$tmp/shim:$tmp/sec:$tmp/real:$base" VERCEL_TOKEN=mine vercel ls)"
contains "vercel shim: an explicit VERCEL_TOKEN wins" "$out" "token=[mine]"
: > "$tmp/security.log"
for a in login logout --version help; do
  out="$(run PATH="$tmp/shim:$tmp/sec:$tmp/real:$base" vercel "$a")"
  contains "vercel shim: $a passes through without a token" "$out" "args=[$a] token=[]"
done
expect "vercel shim: login, logout, --version and help never read the keychain" "$(cat "$tmp/security.log")" ""
out="$(run PATH="$tmp/shim:$tmp/sec:$tmp/real:$base" VERCEL_KEYCHAIN=other-service vercel ls)"
contains "vercel shim: VERCEL_KEYCHAIN names the service" "$out" "token=[tok-from-keychain]"
out="$(run PATH="$tmp/shim:$tmp/sec:$tmp/real:$base" VERCEL_KEYCHAIN=missing vercel ls)"
contains "vercel shim: no keychain entry, no token, still runs" "$out" "token=[]"
# Linux, or a Mac without `security` in PATH: it runs the CLI as it is.
out="$(run PATH="$tmp/shim:$tmp/real:$base" vercel ls)"
contains "vercel shim: without security it still runs" "$out" "real args=[ls] token=[]"
# Two copies of the shim in PATH: the second is skipped, not taken for the real CLI.
out="$(run PATH="$tmp/shim:$tmp/shim2:$tmp/sec:$tmp/real:$base" vercel ls)"
contains "vercel shim: a second copy further down PATH is skipped" "$out" "real args=[ls] token=[tok-from-keychain]"
# VERCEL_REAL_BIN pointing at the shim itself: stops with a message instead of a loop.
out="$(run PATH="$tmp/shim:$tmp/real:$base" VERCEL_REAL_BIN="$tmp/shim/vercel" $to "$tmp/shim/vercel" ls)"
contains "vercel shim: pointed at itself it stops" "$out" "called itself again"
contains "vercel shim: pointed at itself exit 127" "$out" "rc=127"
out="$(run PATH="$tmp/shim:$tmp/real:$base" VERCEL_REAL_BIN="$tmp/real/vercel" "$tmp/shim/vercel" ls)"
contains "vercel shim: VERCEL_REAL_BIN is used" "$out" "real args=[ls]"
# No real CLI anywhere.
out="$(run PATH="$tmp/shim:$base" vercel ls)"
contains "vercel shim: no real CLI is named" "$out" "the real vercel CLI was not found"
contains "vercel shim: no real CLI exit 127" "$out" "rc=127"
# Called through a symlink (installed with ln -s): it still skips itself.
mkdir -p "$tmp/link"; ln -s "$tmp/shim/vercel" "$tmp/link/vercel"
out="$(run PATH="$tmp/link:$tmp/shim:$tmp/real:$base" vercel whoami)"
contains "vercel shim: through a symlink it finds the real CLI" "$out" "real args=[whoami]"
# build and dev run project code: no token in their environment.
for a in build dev "--cwd /tmp build"; do
  read -ra av <<<"$a"
  out="$(run PATH="$tmp/shim:$tmp/sec:$tmp/real:$base" vercel "${av[@]}")"
  contains "vercel shim: $a gets no token" "$out" "token=[]"
done
# The token never on a command line: the real CLI is exec'd with only the user's arguments.
lacks_tok="$(run PATH="$tmp/shim:$tmp/sec:$tmp/real:$base" vercel deploy --help | grep -c 'args=\[[^]]*tok-from-keychain')"
expect "vercel shim: the token is not an argument" "$lacks_tok" 0

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }

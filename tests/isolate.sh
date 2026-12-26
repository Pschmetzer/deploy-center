# shellcheck shell=bash
# Sourced first by every test suite: no test may touch this account's real history or config.
# With this set, `deploys` keeps the history in DEPLOYS_CONFIG (never in the Mac app's file) and never uses
# the real ~/.config/deploys.
export DEPLOYS_TESTING=1
# Files the tests make are not writable by the group, whatever this account's umask: the CLI and the integrations refuse
# such a config file (Linux accounts often have umask 002).
umask 022
# No input: a stand-in that reads stdin (`$(cat)`) would wait for ever when the suite is started with an open one
# (in the background, over ssh). A test that feeds a command pipes into it.
exec </dev/null
# Your own settings (DEPLOYS_AUTOFIX_PER_DAY, DEPLOYS_TIMEOUT …) change what the tests expect.
for _v in $(env | sed -n 's/^\(DEPLOYS_[A-Z0-9_]*\)=.*/\1/p'); do
  case "$_v" in DEPLOYS_TESTING|DEPLOYS_CONFIG|DEPLOYS_JOURNAL|DEPLOYS_TEST_*|DEPLOYS_BIN|DEPLOYS_LIB) ;; *) unset "$_v" ;; esac
done
unset _v
# Nor this shell's tokens: a suite that misses a stand-in must not reach a real account.
for _v in $(env | sed -n 's/^\([A-Z][A-Z0-9_]*\)=.*/\1/p'); do
  case "$_v" in *_TOKEN|*_TOKEN_CMD|*_API_KEY|*_API_KEY_CMD|*_PAT|CLOUDFLARE_ACCOUNT_ID|COOLIFY_URL) unset "$_v" ;; esac
done
unset _v
# Nor the network: every http(s) request goes to a proxy that is not there, so a test that misses a stand-in fails
# at once instead of asking a real host (a made-up project on gitlab.com did). Servers on this machine stay reachable.
for _v in HTTPS_PROXY https_proxy HTTP_PROXY http_proxy ALL_PROXY all_proxy; do export "$_v=http://127.0.0.1:9"; done
for _v in NO_PROXY no_proxy; do export "$_v=localhost,127.0.0.1,::1"; done
unset _v
# A HOME of its own: no suite sees this account's settings, keychain or logins. (The real one is kept for what may use a
# cache of the Mac, like the compiled app tests: DEPLOYS_TEST_REAL_HOME.)
: "${DEPLOYS_TEST_REAL_HOME:=$HOME}"; export DEPLOYS_TEST_REAL_HOME
HOME="$(mktemp -d "${TMPDIR:-/tmp}/dc-test-home.XXXXXX")" || exit 1
export HOME
# The folder goes with the suite: a suite sets its own EXIT trap, so a trap here would be replaced; a small watcher outlives
# the shell and removes the folder once it is gone (1600 of them piled up in $TMPDIR).
case "$HOME" in */dc-test-home.*) ( _h="$HOME"; _p=$$; while kill -0 "$_p" 2>/dev/null; do sleep 1; done; rm -rf "$_h" ) >/dev/null 2>&1 </dev/null & disown 2>/dev/null ;; esac
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n' > "$HOME/.gitconfig"
unset XDG_CONFIG_HOME CLAUDE_CONFIG_DIR
# Harmless stand-ins for CLIs that would touch the account (vercel, gh, security, launchctl), also for a suite
# started on its own. A suite with stand-ins of its own puts them before these.
PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/stubs:$PATH"
export PATH
# pid_alive <pid>: the process runs. kill -0 alone also says yes for a zombie, and in a container whose PID 1 does
# not reap, every stopped orphan stays one.
pid_alive() {
  kill -0 "$1" 2>/dev/null || return 1
  case "$(ps -o stat= -p "$1" 2>/dev/null)" in Z*|"") return 1 ;; esac
}
# wait_for <seconds> <command...>: runs the command every tenth of a second until it succeeds (0) or the time is up (1). Use it
# instead of a fixed `sleep`: a slow Mac turns a sleep that is long enough today into a flaky test, and a fast one waits for nothing.
wait_for() {
  local n=$(( ${1:-5} * 10 )); shift
  while [ "$n" -gt 0 ]; do
    "$@" >/dev/null 2>&1 && return 0
    sleep 0.1; n=$((n - 1))
  done
  "$@" >/dev/null 2>&1
}
export DEPLOYS_UPDATE_HINT="${DEPLOYS_UPDATE_HINT:-off}"   # no test asks for the newest release by itself
# free_port: a port nobody listens on, asked from the system (a fixed port is taken the day another run is still going).
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }

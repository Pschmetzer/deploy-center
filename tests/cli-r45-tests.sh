#!/bin/bash
# CLI hardening, part 2 (IDEEN-NEU-2026-12-17 CLI): the yes question on stderr and from the terminal, https only for http_call,
# the Retry-After date forms. Fakes only.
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
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"

# confirm_live: no terminal, no question; with a terminal the question goes to stderr (stdout stays clean for pipes and --json).
cl() { ( export DEPLOYS_LIB=1; . ./deploys; confirm_live "Go?" "$1" "deploys x" ); }
out="$(cl "" 2>&1)"; rc=$?
expect "confirm_live: no terminal is refused" "$rc" 1
has "confirm_live: the refusal says how to go ahead" "$out" "deploys x --yes"
expect "confirm_live: --yes goes without a question" "$(cl 1 >/dev/null 2>&1; echo $?)" 0
cat > "$tmp/pty.py" <<'PY'
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", "-c", sys.argv[1]])
out = b""; sent = False; t0 = time.time()
while time.time() - t0 < 20:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try: d = os.read(fd, 4096)
        except OSError: break
        if not d: break
        out += d
    if not sent and b"[y/N]" in out:
        if sys.argv[2]: os.write(fd, sys.argv[2].encode())
        sent = True
print(out.decode(errors="replace").replace("\r", ""))
PY
if python3 -I -c 'import pty' 2>/dev/null; then
  pc='cd "$1"; export DEPLOYS_LIB=1; . ./deploys; set +e; confirm_live "Go?" "" "deploys x" | cat; echo "rc=${PIPESTATUS[0]}"'
  got="$(python3 -I "$tmp/pty.py" "set -- $PWD; $pc" $'y\n' 2>&1)"
  has "confirm_live: a yes on the terminal goes ahead, also when stdout is a pipe" "$got" "rc=0"
  got="$(python3 -I "$tmp/pty.py" "set -- $PWD; $pc" $'n\n' 2>&1)"
  has "confirm_live: a no changes nothing" "$got" "rc=1"
  got="$(python3 -I "$tmp/pty.py" "set -- $PWD; DEPLOYS_CONFIRM_TIMEOUT=1; export DEPLOYS_CONFIRM_TIMEOUT; $pc" "" 2>&1)"
  has "confirm_live: DEPLOYS_CONFIRM_TIMEOUT ends the wait with no" "$got" "rc=1"
fi

# http_call: Retry-After in the date forms, and http only for this machine.
ra() { ( export DEPLOYS_LIB=1; . ./deploys; printf 'HTTP/1.1 429\r\nRetry-After: %s\r\n\r\n' "$1" > "$tmp/h"; http_retry_after "$tmp/h" ); }
fut="$(LC_ALL=C date -u -d '+30 seconds' '+%a, %d %b %Y %H:%M:%S' 2>/dev/null || LC_ALL=C date -u -v+30S '+%a, %d %b %Y %H:%M:%S')"
for z in GMT UTC; do
  w="$(ra "$fut $z")"; [ "${w:-0}" -ge 20 ] && [ "${w:-0}" -le 31 ] && ok "Retry-After: date with $z waits about 30 s" || fail "Retry-After: date with $z" "[$w]"
done
w="$(ra "$fut +0000")"; [ "${w:-0}" -ge 20 ] && [ "${w:-0}" -le 31 ] && ok "Retry-After: date with +0000 waits about 30 s" || fail "Retry-After: date with +0000" "[$w]"
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
printf '%s\n' "$*" > "${CURL_ARGS:?}"
printf '{}\n200'
SH
chmod +x "$tmp/bin/curl"
hc() { ( export PATH="$tmp/bin:$PATH" CURL_ARGS="$tmp/args"; DEPLOYS_LIB=1; . ./deploys; HTTP_AUTH=k http_call "${2:-test}" GET "$1" >/dev/null 2>&1 ); cat "$tmp/args"; }
has "http_call: a remote address is https only" "$(hc https://api.example.test/x)" "--proto =https "
has "http_call: a plain http address is closed too" "$(hc http://api.example.test/x)" "--proto =https "
has "http_call: http is open for 127.0.0.1" "$(hc http://127.0.0.1:8080/x)" "--proto =http,https"
has "http_call: DEPLOYS_COOLIFY_ALLOW_HTTP keeps http open for a self-hosted instance" "$(DEPLOYS_COOLIFY_ALLOW_HTTP=1 hc http://coolify.lan/x Coolify)" "--proto =http,https"
has "http_call: DEPLOYS_COOLIFY_ALLOW_HTTP does not open http for another host" "$(DEPLOYS_COOLIFY_ALLOW_HTTP=1 hc http://api.example.test/x Vercel)" "--proto =https "
has "http_call: the time of one try is the budget that is left" "$( ( export PATH="$tmp/bin:$PATH" CURL_ARGS="$tmp/args"; DEPLOYS_LIB=1; . ./deploys; HTTP_DEADLINE=25 HTTP_AUTH=k http_call test GET https://api.example.test/x >/dev/null 2>&1 ); cat "$tmp/args")" "--max-time 25 "

echo; [ "$fails" = 0 ] && echo "cli r45 tests: all ok" || { echo "cli r45 tests: $fails failed"; exit 1; }

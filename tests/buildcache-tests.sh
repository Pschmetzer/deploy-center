#!/bin/bash
# Tests for `deploys build-cache` (lib/x-build-cache.sh): setup (Vercel, a server of your own), the token through a fake
# keychain from stdin (never an argument, never printed), on/off per repo, env without the token, exec with the token
# only in the command's environment, the cloud hints and check. Fakes only: no network, no real keychain.
# Run: tests/buildcache-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/j.jsonl" KC="$tmp/kc" SECCALLS="$tmp/sec"
mkdir -p "$DEPLOYS_CONFIG" "$tmp/bin"
# A keychain in a file: `security -i` reads its command on stdin; the arguments are logged to see no token in them.
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
echo "argv $*" >> "$SECCALLS"
case "$1" in
  -i) read -r line; set -- $line; while [ "$#" -gt 0 ]; do [ "$1" = -w ] && printf '%s' "$2" > "$KC"; shift; done ;;
  find-generic-password) [ -s "$KC" ] && cat "$KC" || exit 44 ;;
  delete-generic-password) [ -s "$KC" ] && rm -f "$KC" || exit 44 ;;
esac
SEC
chmod +x "$tmp/bin/security"
export PATH="$tmp/bin:$PATH"
d() { bash ./deploys build-cache "$@" 2>&1; }
SECRET="vca_TESTTOKEN123"

expect "status: nothing set up" "$(d status --json | jq -c '[.kind, .tokenSaved, .repos]')" '[null,false,[]]'
has "on before setup is refused" "$(d on acme/web)" "Set up the cache first"
has "setup vercel needs a team" "$(d setup vercel)" "Usage"
has "setup self: plain http only on localhost" "$(d setup self --url http://cache.example.com)" "Usage"
o="$(d setup vercel --team acme-team)"
has "setup vercel" "$o" "Build cache: vercel, team acme-team."
has "setup: asks for the token" "$o" "set-token"
o="$(printf '%s\n' "$SECRET" | d set-token)"
has "set-token: saved" "$o" "saved in the keychain"
hasnt "set-token: the token is no argument of security" "$(grep '^argv' "$SECCALLS" | tr '\n' ' ')" "$SECRET"
has "set-token: a bad token is refused" "$(printf 'a b;c\n' | d set-token)" "does not look like"
expect "status: the token is saved, never shown" "$(d status --json | jq -c '[.kind, .team, .tokenSaved]')" '["vercel","acme-team",true]'
hasnt "status: no token in the text" "$(d status)" "$SECRET"

# --- on/off and env ---
expect "env: nothing while the repo is off" "$(d env acme/web)" ""
d on acme/web acme/api >/dev/null
expect "on: two repos" "$(jq -c .repos "$DEPLOYS_CONFIG/build-cache.json")" '["acme/api","acme/web"]'
expect "env: the team, no token" "$(d env acme/web)" "export TURBO_TEAM='acme-team'"
expect "env --json" "$(d env acme/web --json | jq -c .)" '{"TURBO_TEAM":"acme-team"}'
d off acme/api >/dev/null
expect "off: one repo" "$(jq -c .repos "$DEPLOYS_CONFIG/build-cache.json")" '["acme/web"]'
has "on: a bad name is refused" "$(d on 'acme/x;rm')" "not a repo"

# --- exec: the token only in the command's environment ---
o="$(d exec --repo acme/web -- bash -c 'echo "team=$TURBO_TEAM token=${TURBO_TOKEN:+set}"')"
expect "exec: team and token in the environment" "$o" "team=acme-team token=set"
o="$(d exec --repo acme/api -- bash -c 'echo "token=${TURBO_TOKEN:-none}"')"
has "exec: a repo that is off runs without the cache" "$o" "token=none"
has "exec: and says so" "$o" "off for acme/api"
mkdir -p "$tmp/repo" && git -C "$tmp/repo" init -q && git -C "$tmp/repo" remote add origin git@github.com:acme/web.git
o="$(cd "$tmp/repo" && bash "$OLDPWD/deploys" build-cache exec -- bash -c 'echo "team=$TURBO_TEAM"' 2>&1)"
expect "exec: the repo from the folder's origin" "$o" "team=acme-team"
rm -f "$KC"
o="$(d exec --repo acme/web -- bash -c 'echo "token=${TURBO_TOKEN:-none}"')"
has "exec: no token, no remote cache" "$o" "no token saved"
printf '%s\n' "$SECRET" | d set-token >/dev/null

# --- a server of your own, the cloud hints, check ---
d setup self --url https://cache.example.com/ >/dev/null
expect "self: url without the last /, a team of its own" "$(d env acme/web | tr '\n' ' ')" "export TURBO_TEAM='team_deploys' export TURBO_API='https://cache.example.com' "
o="$(d cloud acme/web)"
has "cloud: the host of the network secret" "$o" "network secret for the host cache.example.com"
has "cloud: only a stand-in token as a variable" "$o" "TURBO_TOKEN=stand-in"
hasnt "cloud: never the token" "$o" "$SECRET"
d setup vercel --team acme-team >/dev/null
has "cloud: Vercel's API host" "$(d cloud)" "api.vercel.com"
echo '{"dependencies":{"next":"15.0.0"}}' > "$tmp/repo/package.json"
o="$(d check "$tmp/repo")"; rc=$?
has "check: a Next.js app gets a turbo.json to add" "$o" '".next/**", "!.next/cache/**"'
expect "check: not ready yet is exit 1" "$rc" "1"
echo '{"tasks":{"build":{"outputs":["dist/**"]}}}' > "$tmp/repo/turbo.json"; echo .turbo > "$tmp/repo/.gitignore"
o="$(d check "$tmp/repo")"; rc=$?
has "check: turbo.json with outputs" "$o" "tasks name their outputs"
has "check: the cache is on for the repo" "$o" "the cache is on for acme/web"
expect "check: ready is exit 0" "$rc" "0"
d forget-token >/dev/null
expect "forget-token" "$(d status --json | jq .tokenSaved)" "false"

echo
[ "$fails" = 0 ] && echo "buildcache: all passed" || echo "buildcache: $fails failed"
[ "$fails" = 0 ]

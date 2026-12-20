#!/bin/bash
# deploys leak-check: a fake curl serves a made-up site; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 SITE="$tmp/site"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$SITE/.git" "$tmp/bin"
cat > "$tmp/bin/curl" <<'EOS'
#!/bin/bash
p="${!#}"; p="${p#https://shop.example}"; [ "$p" != / ] || p=/index.html
cat "$SITE$p" 2>/dev/null || exit 22
EOS
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

echo '<script src="/app.js"></script><script src="https://cdn.example/x.js"></script>' > "$SITE/index.html"
echo 'fetch("http://localhost:3000/a")' > "$SITE/app.js"
r="$(lib x_leak_check_main shop.example --json)"
expect "localhost in the script, the foreign script not read" "$(jq -c '[.scripts, [.findings[].kind]]' <<<"$r")" '[1,["localhost"]]'
echo '{"version":3,"sources":[]}' > "$SITE/app.js.map"; echo 'ref: refs/heads/main' > "$SITE/.git/HEAD"; echo 'API_KEY=x' > "$SITE/.env"
rc=0; r="$(lib x_leak_check_main shop.example --json)" || rc=$?
expect "public files and map" "$(jq -c '[.findings[].kind]' <<<"$r") $rc" '["env","git","localhost","sourceMap"] 1'
rm "$SITE/index.html"; rc=0; lib x_leak_check_main shop.example >/dev/null 2>&1 || rc=$?
expect "no answer is not a clean result" "$rc" 2
exit "$fails"

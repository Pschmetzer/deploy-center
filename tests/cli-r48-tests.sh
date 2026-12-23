#!/bin/bash
# CLI hardening, part 5 (IDEEN-NEU-2026-12-17 CLI): site-check says which check gave no answer and cleans up after itself.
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
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"

# site_check_cleanup: the folder goes and the running checks end.
d="$tmp/sc"; mkdir -p "$d"; : > "$d/x"
out="$( ( export DEPLOYS_LIB=1; . ./deploys; sleep 30 & site_check_cleanup "$d"; sleep 0.3; kill -0 $! 2>/dev/null && echo alive || echo ended ) )"
expect "site_check_cleanup: the running check ends" "$out" ended
expect "site_check_cleanup: the folder is gone" "$([ -e "$d" ] && echo left || echo gone)" gone

# A SELF that answers nothing for most checks: each is named, with its last error line.
cat > "$tmp/fakeself" <<'SH'
#!/bin/bash
case "$1" in
  seo-check) echo '{"sites":[],"problems":0}' ;;
  dns-check) echo "Error: dig is not installed" >&2; exit 1 ;;
  *) exit 0 ;;
esac
SH
chmod +x "$tmp/fakeself"
out="$( ( export DEPLOYS_LIB=1; . ./deploys; export SELF="$tmp/fakeself"; x_site_check_main --exit-zero 2>&1 >/dev/null ) )"
has "site-check: a check without an answer is named, with its error" "$out" "dns-check gave no answer: Error: dig is not installed"
has "site-check: also one that said nothing at all" "$out" "tls-check gave no answer"
case "$out" in *"seo-check gave no answer"*) fail "site-check: an answering check is not named" "$out" ;; *) ok "site-check: an answering check is not named" ;; esac

# A page that could not be read never counts as in order.
report='{"problems":1,"meta":{"problems":0,"sites":[{"project":"vercel:shop","reached":false,"problems":[]}]},
  "mixed":{"blocked":1,"warned":0,"sites":[{"project":"vercel:shop","reached":true,"blocked":[{}],"warned":[]},{"project":"render:api","reached":false,"blocked":[],"warned":[]}]},
  "notfound":{"problems":0,"sites":[{"project":"vercel:shop","state":"ok","problems":[]}]}}'
out="$( ( export DEPLOYS_LIB=1; . ./deploys; . lib/x-site-check.sh; site_check_print "$report" ) )"
has "site-check: an unread page is not in order" "$out" "  Head tags       1 not checked"
has "site-check: findings stay, the unread page is added" "$out" "  Mixed content   1 blocked, 0 warned: vercel:shop; 1 not checked"
has "site-check: a read page stays in order" "$out" "  Missing pages   a missing page answers 404"

echo; [ "$fails" = 0 ] && echo "cli r48 tests: all ok" || { echo "cli r48 tests: $fails failed"; exit 1; }

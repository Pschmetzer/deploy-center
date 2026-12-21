#!/bin/bash
# deploys launch-check: a fake curl serves a made-up site; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 SITE="$tmp/site"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$SITE" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
cat > "$tmp/bin/curl" <<'EOS'
#!/bin/bash
p="${!#}"; p="${p#https://shop.example}"; [ "$p" != / ] || p=/index.html
case " $* " in *" -w "*) if [ -f "$SITE$p.code" ]; then cat "$SITE$p.code"; elif [ -f "$SITE$p" ]; then printf 200; else printf 404; fi ;;
  *) cat "$SITE$p" 2>/dev/null || exit 22 ;; esac
EOS
chmod +x "$tmp/bin/curl"
echo '<link rel="icon" href="/i.png"><a href="/imprint">x</a><a href="/privacy">y</a><script src="https://plausible.io/js/s.js"></script>' > "$SITE/index.html"
echo a > "$SITE/imprint"; echo b > "$SITE/privacy"
printf 'User-agent: *\nDisallow: /admin\nSitemap: https://shop.example/sitemap.xml\n' > "$SITE/robots.txt"
r="$(lib x_launch_check_main shop.example --json)"; expect "all green" "$(jq -r .light <<<"$r") $?" "green 0"
printf 'User-agent: *\r\nDisallow: /\r\n' > "$SITE/robots.txt"; echo 200 > "$SITE/launch-check-no-such-page-4711.code"
rc=0; r="$(lib x_launch_check_main shop.example --json)" || rc=$?
expect "closed robots and soft 404 are red" "$(jq -c '[.checks[] | select(.light != "green") | [.check, .light]]' <<<"$r") $rc" '[["notFound","red"],["robots","red"],["sitemap","yellow"]] 1'
exit "$fails"

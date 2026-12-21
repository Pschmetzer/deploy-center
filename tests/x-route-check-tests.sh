#!/bin/bash
# deploys route-check: a fake curl; no network.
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
echo home > "$SITE/index.html"; echo x > "$SITE/pricing"
rc=0; lib x_route_check_main shop.example >/dev/null 2>&1 || rc=$?; expect "nothing saved yet" "$rc" 1
r="$(lib x_route_check_main shop.example --save --path / --path /pricing --json)"; expect "saved" "$(jq -c '[.saved, .checked]' <<<"$r")" '[true,2]'
r="$(lib x_route_check_main shop.example --json)"; expect "same" "$(jq -c .changes <<<"$r") $?" '[] 0'
rm "$SITE/pricing"; rc=0; r="$(lib x_route_check_main shop.example --json)" || rc=$?
expect "gone route" "$(jq -c .changes <<<"$r") $rc" '[{"path":"/pricing","before":200,"after":404}] 1'
exit "$fails"

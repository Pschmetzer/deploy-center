#!/bin/bash
# deploys webhook-check: a fake curl; no network.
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
mkdir -p "$SITE/api"; echo 401 > "$SITE/api/pay.code"; echo 200 > "$SITE/api/mail.code"
r="$(lib x_webhook_check_main shop.example --path /api/pay --save --json)"; expect "401 refuses" "$(jq -c '[.paths[].state]' <<<"$r") $?" '["refused"] 0'
r="$(lib x_webhook_check_main shop.example --json)"; expect "saved paths" "$(jq -r '.paths[0].path' <<<"$r")" /api/pay
rc=0; r="$(lib x_webhook_check_main shop.example --path /api/mail --path /api/gone --json)" || rc=$?
expect "200 is an alarm" "$(jq -c '[.paths[].state]' <<<"$r") $rc" '["accepted","missing"] 1'
echo 000 > "$SITE/api/pay.code"; rc=0; lib x_webhook_check_main shop.example >/dev/null || rc=$?; expect "no answer" "$rc" 2
exit "$fails"

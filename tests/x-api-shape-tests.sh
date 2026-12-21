#!/bin/bash
# deploys api-shape: a fake curl serves made-up JSON; no network.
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
u=https://shop.example/api
echo '{"id":1,"name":"a","items":[{"sku":"x"}],"note":null}' > "$SITE/api"
r="$(lib x_api_shape_main "$u" --save --json)"; expect "saved" "$(jq -c '[.saved, .endpoints[0].ok]' <<<"$r")" '[true,true]'
echo '{"id":2,"name":"b","items":[],"note":"n","extra":1}' > "$SITE/api"
r="$(lib x_api_shape_main --json)"; expect "empty list and new field are fine" "$(jq -c '.endpoints[0] | [.ok, .added]' <<<"$r") $?" '[true,["$.extra"]] 0'
echo '{"id":"2","items":[{}],"note":null}' > "$SITE/api"
rc=0; r="$(lib x_api_shape_main "$u" --json)" || rc=$?
expect "missing and changed" "$(jq -c '.endpoints[0] | [.missing, [.changed[].field]]' <<<"$r") $rc" '[["$.items[].sku","$.name"],["$.id"]] 1'
rc=0; lib x_api_shape_main "$u?api_key=x" --save >/dev/null 2>&1 || rc=$?; expect "a key in the address is refused" "$rc" 2
exit "$fails"

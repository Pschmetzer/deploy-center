#!/bin/bash
# `deploys render blueprints` and `blueprint-off`: paging, one PATCH with autoSync false, refusals. A fake curl; no network.
# Run: tests/render-blueprints-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" RENDER_API_KEY=rnd_test LOG="$tmp/calls"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '{"enabled":["render"]}' > "$DEPLOYS_CONFIG/providers.json"
cat > "$tmp/bin/curl" <<'STUB'
#!/bin/bash
cat >/dev/null
method=GET body="" prev=""
for a in "$@"; do case "$prev" in -X|--request) method="$a" ;; -d|--data|--data-raw|--data-binary) body="$a" ;; esac; prev="$a"; url="$a"; done
for a in "$@"; do case "$a" in https://*) url="$a" ;; esac; done
case "$body" in @*) body="$(cat "${body#@}")" ;; esac
echo "$method ${url#https://api.render.com/v1} $body" >> "$LOG"
bp() { printf '{"blueprint":{"id":"%s","name":"%s","autoSync":%s,"branch":"main","repo":"https://example.com/x"},"cursor":"c-%s"}' "$1" "$2" "$3" "$1"; }
case "$method $url" in
  "GET "*/blueprints\?*cursor=*) printf '[%s,%s]\n200' "$(bp exs-last shop true)" "$(bp exs-twin2 twin true)" ;;
  "GET "*/blueprints\?*)
    printf '['; for i in $(seq 1 48); do printf '%s,' "$(bp "exs-$i" "old-$i" false)"; done
    printf '%s,%s]\n200' "$(bp exs-api api true)" "$(bp exs-twin1 twin true)" ;;
  "PATCH "*/blueprints/*) printf '{"id":"x","autoSync":%s}\n200' "${STAYS:-false}" ;;
  *) printf '{}\n404' ;;
esac
STUB
chmod +x "$tmp/bin/curl"
run() { : > "$LOG"; PATH="$tmp/bin:$PATH" /bin/bash ./deploys render "$@" 2>&1; }
patches() { grep -c '^PATCH' "$LOG"; }

j="$(run blueprints --json)"
expect "list: both pages" "$(jq -c '[length, (.[-2].name)]' <<<"$j")" '[52,"shop"]'
expect "list: a table" "$(run blueprints | grep -c '^api  *on  *main  *exs-api')" 1
out="$(run blueprint-off shop)"; rc=$?
expect "off: by name, from the second page" "$rc $(grep '^PATCH' "$LOG")" '0 PATCH /blueprints/exs-last {"autoSync":false}'
expect "off: says so" "$(grep -c 'auto-sync of Blueprint shop is off' <<<"$out")" 1
run blueprint-off exs-api >/dev/null; expect "off: by id" "$(patches)" 1
run blueprint_off api >/dev/null; expect "off: the underscore spelling" "$(patches)" 1
out="$(run blueprint-off api --dry-run)"; expect "dry run: no PATCH" "$(patches) $(grep -c 'would turn auto-sync off' <<<"$out")" "0 1"
out="$(run blueprint-off old-1)"; expect "off already: no PATCH" "$? $(patches) $(grep -c 'off already' <<<"$out")" "0 0 1"
out="$(run blueprint-off twin)"; rc=$?; expect "two of one name: refused" "$((rc != 0)) $(patches) $(grep -c 'exs-twin1 exs-twin2' <<<"$out")" "1 0 1"
run blueprint-off nosuch >/dev/null; rc=$?; expect "unknown name: refused" "$((rc != 0)) $(patches)" "1 0"
run blueprint-off >/dev/null; rc=$?; expect "no name: refused" "$((rc != 0))" 1
out="$(STAYS=true run blueprint-off api)"; rc=$?; expect "answer still on: an error" "$((rc != 0)) $(grep -c 'does not show auto-sync off' <<<"$out")" "1 1"
out="$(DEPLOYS_READONLY=1 run blueprint-off api)"; rc=$?; expect "observer mode: refused" "$((rc != 0)) $(patches)" "1 0"
exit "$fails"

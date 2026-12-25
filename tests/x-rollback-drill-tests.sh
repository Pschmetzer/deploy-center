#!/bin/bash
# deploys rollback-drill: made-up projects and a fake deploys; nothing is asked or rolled back.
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
cat > "$tmp/bin/fake" <<'EOS'
#!/bin/bash
case "$2" in
  vercel:web) echo '{"known":true,"target":{"id":"d1","sha":"abc1234","wasLive":true}}' ;;
  vercel:new) echo "Error: no deploy before this one" >&2; exit 1 ;;
  *) echo '{"known":false,"target":null}' ;;
esac
EOS
chmod +x "$tmp/bin/fake"
# shellcheck disable=SC2034  # SELF is read by the function called here
run() { ( DEPLOYS_LIB=1 . ./deploys; SELF="$tmp/bin/fake"; all_json() { echo '[{"platform":"vercel","name":"web"},{"platform":"vercel","name":"new"}]'; }; meta_flag() { return 0; }; x_rollback_drill_main "$@" ); }
rc=0; r="$(run --json)" || rc=$?
expect "one ready, one without" "$(jq -c '[.projects[].state]' <<<"$r") $(jq .problems <<<"$r") $rc" '["ready","none"] 1 1'
expect "the reason" "$(jq -r '.projects[1].detail' <<<"$r")" "no deploy before this one"
rc=0; r="$(run web --json)" || rc=$?
expect "only the named one" "$(jq -c '[.projects[].detail]' <<<"$r") $rc" '["abc1234"] 0'
exit "$fails"

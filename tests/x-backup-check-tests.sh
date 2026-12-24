#!/bin/bash
# deploys backup-check: a fake curl serves made-up backup lists; no network, no key of anyone.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 FX="$tmp/fx" CALLS="$tmp/calls"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$FX" "$tmp/bin"; : > "$CALLS"
# The key arrives on stdin (curl -K -), the URL is the last argument; the answer comes from $FX/<host>-<id>.
cat > "$tmp/bin/curl" <<'EOS'
#!/bin/bash
cfg="$(cat)"; url="${!#}"; echo "curl $* | cfg[$cfg]" >> "$CALLS"
case "$url" in
  https://api.supabase.com/v1/projects/*/database/backups) id="${url#https://api.supabase.com/v1/projects/}"; f="$FX/supabase-${id%%/*}" ;;
  https://api.render.com/v1/postgres/*/export) id="${url#https://api.render.com/v1/postgres/}"; f="$FX/render-${id%%/*}" ;;
  https://api.render.com/v1/postgres/*/recovery) id="${url#https://api.render.com/v1/postgres/}"; f="$FX/recovery-${id%%/*}" ;;
  *) f=/nonexistent ;;
esac
[ -f "$f" ] || { printf '{}\n404'; exit 0; }
cat "$f"; printf '\n200'
EOS
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" SUPABASE_ACCESS_TOKEN=sbp_test_token RENDER_API_KEY=rnd_test_key
export BACKUP_CHECK_NOW=1793872800   # 2026-11-05T10:00:00Z
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
run() { local rc=0 o; o="$(lib x_backup_check_main "$@" 2>&1)" || rc=$?; printf '%s\n' "$o"; echo "rc=$rc"; }

echo '{"backups":[{"status":"COMPLETED","inserted_at":"2026-11-05T05:00:00.123Z"},{"status":"FAILED","inserted_at":"2026-11-05T09:00:00Z"}],"pitr_enabled":false}' > "$FX/supabase-prjabc"
r="$(run supabase prjabc --json)"
expect "supabase: a failed backup does not count, 5 hours is green" "$(sed -n 1p <<<"$r" | jq -c '[.light,.ageHours]') $(sed -n 2p <<<"$r")" '["green",5] rc=0'
expect "the key goes to curl on stdin, not on the command line" "$(grep -c 'sbp_test_token' "$CALLS") $(grep -c 'cfg\[header = "Authorization: Bearer sbp_test_token"\]' "$CALLS")" "1 1"
r="$(BACKUP_CHECK_NOW=$((1793872800 + 30*3600)) run supabase prjabc --json)"
expect "supabase: 35 hours is yellow, exit 1" "$(sed -n 1p <<<"$r" | jq -c '.light') $(sed -n 2p <<<"$r")" '"yellow" rc=1'
r="$(BACKUP_CHECK_NOW=$((1793872800 + 90*3600)) run supabase prjabc)"
expect "supabase: text names the age" "$(sed -n 1p <<<"$r" | cut -c1-62) $(sed -n 2p <<<"$r")" 'red: the newest backup of prjabc at supabase is 95 hour(s) old rc=1'
echo '[{"id":"exp-1","createdAt":"2026-11-04T10:00:00Z"},{"id":"exp-2","createdAt":"2026-11-03T10:00:00Z"}]' > "$FX/render-dpg-1"
r="$(run render dpg-1 --max-age 48 --json)"
expect "render: the newest export, 24 hours, within 48" "$(sed -n 1p <<<"$r" | jq -c '[.light,.ageHours,.maxAgeHours]') $(sed -n 2p <<<"$r")" '["green",24,48] rc=0'
echo '[]' > "$FX/render-dpg-2"
r="$(run render dpg-2)"
expect "render: no export at all is red" "$(sed -n 1p <<<"$r" | cut -c1-34) $(sed -n 2p <<<"$r")" 'red: render has no export of dpg-2 rc=1'
echo '{"recoveryStatus":"NOT_AVAILABLE"}' > "$FX/recovery-dpg-2"
r="$(run render dpg-2)"
expect "render: recovery not available changes nothing" "$(sed -n 2p <<<"$r")" "rc=1"
echo '{"recoveryStatus":"AVAILABLE","startsAt":"2026-11-02T10:00:00Z"}' > "$FX/recovery-dpg-2"
r="$(run render dpg-2)"
expect "render: point-in-time recovery needs no export" "$r" "$(printf 'green: point-in-time recovery of dpg-2 is available at render (back to 2026-11-02T10:00:00Z).\nrc=0')"
expect "  in JSON too" "$(run render dpg-2 --json | sed -n 1p | jq -c '[.light,.pitr,.recoverySince]')" '["green",true,"2026-11-02T10:00:00Z"]'
r="$(run render dpg-404)"
expect "an unknown id is not a clean result (exit 2)" "$(sed -n 2p <<<"$r")" "rc=2"
r="$(SUPABASE_ACCESS_TOKEN="" run supabase prjabc)"
expect "no key: exit 2, nothing asked" "$(sed -n 2p <<<"$r")" "rc=2"
for bad in "supabase" "supabase a/b" "other x" "render x --max-age 0" "render x --max-age y" "render x --nope"; do
  r="$(lib x_backup_check_main $bad >/dev/null 2>&1; echo $?)"; expect "usage: [$bad] is refused" "$r" 2
done
exit "$fails"

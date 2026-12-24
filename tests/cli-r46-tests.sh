#!/bin/bash
# CLI hardening, part 3 (IDEEN-NEU-2026-12-17 CLI): scan helpers (slug, paginated PR list, lost state, fetch reason), the
# command in a timeout message, --paginate time, and the clean-up of left-over temp files. Fakes only.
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
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
lib() { ( export DEPLOYS_LIB=1; . ./deploys; "$@" ); }

expect "sc_slug: a plain name stays as it was" "$(lib sc_slug acme/web-app)" "acme-web-app"
s="$(lib sc_slug 'Фирма/Сайт')"
case "$s" in *[A-Za-z0-9]*) ok "sc_slug: a name without Latin letters gets a checksum slug ($s)" ;; *) fail "sc_slug: non-Latin name" "[$s]" ;; esac
expect "sc_slug: two such names differ" "$([ "$s" != "$(lib sc_slug 'Фирма/Другой')" ] && echo differ)" differ

# sc_open_prs reads every page: two arrays from gh --paginate are one list.
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
case "$*" in *--paginate*) ;; *) echo "no --paginate: $*" >&2; exit 1 ;; esac
echo '[{"number":1,"html_url":"u1","head":{"ref":"claude/scan-web-aaa"}},{"number":2,"html_url":"u2","head":{"ref":"other"}}]'
echo '[{"number":101,"html_url":"u101","head":{"ref":"claude/scan-web-bbb"}},{"number":102,"html_url":"u102","base":{"repo":{"full_name":"acme/web"}},"head":{"ref":"claude/scan-web-ccc","repo":{"full_name":"other/web"}}}]'
SH
chmod +x "$tmp/bin/gh"
expect "sc_open_prs: scan PRs of every page" "$(PATH="$tmp/bin:$PATH" lib sc_open_prs acme/web | jq -c 'map(.number)')" "[1,101]"

# sc_edit says when a change is lost.
out="$(DEPLOYS_LIB=1 SCAN_STATE="$tmp/scan.json" bash -c '. ./deploys; SCAN_STATE="'"$tmp"'/scan.json"; echo "{\"runs\":[]}" > "$SCAN_STATE"; sc_edit ".runs |= bogus(" 2>&1')"
has "sc_edit: a failed change is said on stderr" "$out" "could not be updated"

# A slow gh: the message names the command (never a header or a query), and --paginate gets three times the time.
printf '#!/bin/bash\nsleep 4\n' > "$tmp/bin/gh"
out="$(PATH="$tmp/bin:$PATH" DEPLOYS_CLI_TIMEOUT=1 lib gh api -H 'Authorization: token SECRET' 'repos/o/r/pulls?token=zzz' 2>&1)"
has "cli_limit: the message names the command" "$out" "api repos/o/r/pulls: no answer after 1s"
case "$out" in *SECRET*|*zzz*) fail "cli_limit: no header or query in the message" "$out" ;; *) ok "cli_limit: no header or query in the message" ;; esac
has "cli_limit: --paginate waits three times as long" "$(PATH="$tmp/bin:$PATH" DEPLOYS_CLI_TIMEOUT=1 lib gh api --paginate repos/o/r/pulls 2>&1)" "no answer after 3s"

# tmp_sweep clears left-over temp files of the config folder after a day, and nothing else.
touch "$DEPLOYS_CONFIG/names.123.456" "$DEPLOYS_CONFIG/window.json.AbC123" "$DEPLOYS_CONFIG/window.json" "$DEPLOYS_CONFIG/names.new"
for f in names.123.456 window.json.AbC123 window.json; do touch -d '3 days ago' "$DEPLOYS_CONFIG/$f" 2>/dev/null || touch -t 202001010000 "$DEPLOYS_CONFIG/$f"; done
rm -f "$DEPLOYS_CONFIG/.tmp-swept"; lib tmp_sweep
expect "tmp_sweep: left-over temp files are gone, real files stay" "$(cd "$DEPLOYS_CONFIG" && ls -d names.* window.json* | tr '\n' ' ')" "names.new window.json "

echo; [ "$fails" = 0 ] && echo "cli r46 tests: all ok" || { echo "cli r46 tests: $fails failed"; exit 1; }

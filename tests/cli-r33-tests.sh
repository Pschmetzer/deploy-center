#!/bin/bash
# Round 33 (docs/IDEEN-33-cli.md): small CLI commands and filters. No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
export PATH="$tmp/bin:$PWD/tests/stubs:$PATH"
root="$PWD"
# deploy, rollback and cancel need --yes here (no terminal; the refusal has its own checks in cli-deploy-safety-tests.sh).
yes_for() { case " ${1:-} ${2:-} " in *" deploy "*|*" rollback "*|*" cancel "*) echo --yes ;; esac; }
# shellcheck disable=SC2046  # yes_for prints several words or none
cli() { bash "$root/deploys" "$@" $(yes_for "$@"); }

# --- window next ---
expect "window next: no window" "$(cli window next)" "No deploy window set: deploys are allowed at any time."
echo '{"deny":[{"days":["fri"],"from":"15:00","reason":"weekend"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "window next: open, closes Friday" "$(DEPLOYS_NOW="thu 12:00 2026-12-10" cli window next)" "Open now; closes fri 15:00 2026-12-11 (weekend)."
expect "window next: closed, opens at midnight" "$(DEPLOYS_NOW="fri 16:00 2026-12-11" cli window next)" "Closed now (weekend); opens sat 00:00 2026-12-12."
expect "window next --json" "$(DEPLOYS_NOW="thu 12:00 2026-12-10" cli window next --json | jq -r '"\(.closed) \(.next.closes)"')" "false true"
cli window next extra >/dev/null 2>&1; expect "window next: extra word is a wrong call" "$?" 2
rm "$DEPLOYS_CONFIG/window.json"

# A copy of the program with one made-up platform, so nothing real is asked.
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"logs":true}}'; }
zfake_ready() { return 0; }
zfake_json() { echo '[{"id":"p1","name":"shop","repo":"acme/shop","ref":"main","lastSha":"abc","auto":false},{"id":"p2","name":"blog","repo":"gitlab.com/acme/blog","ref":"main","auto":true},{"id":"p3","name":"bare","auto":false}]'; }
zfake_has() { case "$1" in shop) echo p1;; blog) echo p2;; bare) echo p3;; *) return 1;; esac; }
zfake_url() { echo "https://shop.example"; }
zfake_history() { printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n2026-12-10 10:00\tERROR\tabc1234\tcli\t-\n2026-12-09 10:00\tREADY\tdef5678\tgit\t40s\n2026-12-08 10:00\tbuild_failed\t9999999\tcli\t-\n'; }
zfake_logs() { printf 'installing\nError: module not found\nwarning: old\ntoken=abcdefghijklmnopqrstuvwxyz123456\n'; }
FAKE
# shellcheck disable=SC2046  # yes_for prints several words or none
fake() { bash "$app/deploys" "$@" $(yes_for "$@"); }
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"

# --- history --failed ---
expect "history --failed keeps only failures" "$(fake history shop --failed --json | jq -r '[.[].commit] | join(" ")')" "abc1234 9999999"
expect "history --failed table" "$(fake history shop --failed | grep -c -e READY -e 40s)" 0
expect "history --failed table has both" "$(fake history shop 3 --failed | grep -c -i -e error -e failed)" 2
# --plain leaves the header row out of what is printed, not out of the host's table that --failed and --json read.
sed 's/^zfake_history() \(.*\); }$/zfake_history() \1 | table; }/' "$app/providers/zfake.sh" > "$tmp/z" && cp "$app/providers/zfake.sh" "$tmp/z.keep" && cp "$tmp/z" "$app/providers/zfake.sh"
expect "history --failed --plain: the rows, no header" "$(fake history shop --failed --plain | cut -f2,3 | tr '\t\n' '  ')" "ERROR abc1234 build_failed 9999999 "
expect "history --json --plain: the fields keep their names" "$(fake history shop --json --plain | jq -r '[.[].commit] | join(" ")')" "abc1234 def5678 9999999"
cp "$tmp/z.keep" "$app/providers/zfake.sh"

# --- logs --grep ---
expect "logs --errors: from before the first error line, secrets masked" "$(fake logs shop --errors | tr '\n' ' ' | cut -c1-34)|$(fake logs shop --errors | grep -c abcdefghijklmnop)" "installing Error: module not found|0"
expect "logs --grep: only matching lines, case does not count" "$(fake logs shop --grep error | tr '\n' ' ')" "Error: module not found "
fake logs shop --grep nothing-here >/dev/null 2>&1; expect "logs --grep: no match is exit 1" "$?" 1
fake logs shop --grep abcdefghij >/dev/null 2>&1; expect "logs --grep: searches the masked text" "$?" 1
expect "logs --grep: a search text that looks like a flag" "$(fake logs shop --grep --force 2>&1 | grep -c -- 'needs a reason')" 0
fake logs shop --grep x --follow >/dev/null 2>&1; expect "logs --grep: not with --follow" "$?" 1

# --- open --repo ---
expect "open --repo: GitHub" "$(fake open shop --repo --print)" "https://github.com/acme/shop"
expect "open --repo: another host" "$(fake open blog --repo --print)" "https://gitlab.com/acme/blog"
fake open bare --repo --print >/dev/null 2>&1; expect "open --repo: no repo is an error" "$?" 1

# --- list --repo ---
expect "list --repo: the projects of that repo, case does not count" "$(fake list --repo Acme/Shop --json | jq -r '[.[].name] | join(" ")')" "shop"
expect "list --repo: none" "$(fake list --repo acme/none --json)" "[]"
fake list --repo >/dev/null 2>&1; expect "list --repo: a repo is needed" "$?" 2

# --- outages --open ---
now=$(date -u +%s); iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
{ printf '{"at":"%s","platform":"vercel","name":"done","result":"failed"}\n' "$(iso $((now-7200)))"
  printf '{"at":"%s","platform":"vercel","name":"done","result":"live"}\n' "$(iso $((now-3600)))"
  printf '{"at":"%s","platform":"vercel","name":"still","result":"failed"}\n' "$(iso $((now-1800)))"; } > "$DEPLOYS_JOURNAL"
expect "outages: both" "$(cli outages --json | jq .total)" 2
expect "outages --open: only the one still going" "$(cli outages --open --json | jq -r '[.total, .outages[].name] | join(" ")')" "1 still"

# --- --help of every extra command ---
miss=""; for c in $(cli more --json | jq -r '.[].name'); do cli "$c" --help >/dev/null 2>&1 || miss="$miss $c"; done
expect "every extra command has --help" "$miss" ""
case "$(cli checklist --help)" in *"deploys checklist"*) ok "checklist --help names its usage" ;; *) fail "checklist --help names its usage" "$(cli checklist --help)" ;; esac

# --- completion knows the new flags and `window next` ---
comp="$(cli completion bash)"
for w in -- "--failed --json" "--dashboard --repo --print" "--follow --grep" "--manual --repo" "--limit --open" "next test"; do
  [ "$w" = -- ] && continue
  case "$comp" in *"$w"*) ok "completion offers $w" ;; *) fail "completion offers $w" missing ;; esac
done

# --- a typo after window is a wrong call ---
cli window nxt >/dev/null 2>&1; expect "window <typo>: exit 2" "$?" 2
cli window >/dev/null 2>&1; expect "window alone still works" "$?" 0

# --- the German overview names every command of the help ---
miss=""; for c in $(grep -oE '^#   deploys [a-z][a-z-]+' deploys | awk '{print $3}' | sort -u); do grep -qE "deploys ([a-z-]+ \| )*$c([^a-z-]|$)|\`$c\`|deploys $c" docs/CLI.de.md || miss="$miss $c"; done
expect "docs/CLI.de.md names every command of the help" "$miss" ""

# --- Round 34 (docs/IDEEN-34.md, cli) ---
cat > "$app/providers/zroll.sh" <<'FAKE'
zroll_meta() { printf '%s\n' '{"id":"zroll","label":"Roll","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"rollback":true,"cancel":true}}'; }
zroll_ready() { return 0; }
zroll_json() { echo '[{"id":"r1","name":"roll","auto":false}]'; }
zroll_has() { [ "$1" = roll ] && echo r1; }
zroll_rollback() { echo "rollback $*" >> "$ROLLLOG"; echo '{}'; }
zroll_cancel() { echo "cancel $*" >> "$ROLLLOG"; echo '{}'; }
FAKE
printf '{"enabled":["zroll"]}' > "$DEPLOYS_CONFIG/providers.json"
export ROLLLOG="$tmp/roll.log"; : > "$ROLLLOG"
fake rollback roll --yes >/dev/null 2>&1; expect "rollback --yes: taken, never sent as a deploy id" "$?:$(cat "$ROLLLOG")" "0:rollback r1"
: > "$ROLLLOG"; fake rollback roll --to dpl_1 >/dev/null 2>&1; expect "rollback --to <id>: the id goes along" "$(cat "$ROLLLOG")" "rollback r1 dpl_1"
: > "$ROLLLOG"; fake rollback roll -n >/dev/null 2>&1; expect "rollback -n: refused, nothing sent" "$?:$(wc -l < "$ROLLLOG" | tr -d ' ')" "2:0"
: > "$ROLLLOG"; fake cancel roll --dry-run >/dev/null 2>&1; expect "cancel --dry-run: refused, nothing sent" "$?:$(wc -l < "$ROLLLOG" | tr -d ' ')" "2:0"
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
fake notes shop --days 7 >/dev/null 2>&1; expect "notes: an unknown option is refused" "$?" 2
fake diff shop --format slack >/dev/null 2>&1; expect "diff: --format is notes only" "$?" 2
fake deploy shop --sha abcdef1 --ref main >/dev/null 2>&1; expect "deploy: --sha and --ref together are refused" "$?" 2
fake logs shop -f >/dev/null 2>"$tmp/lf.err"; expect "logs -f: not read as a project name" "$(grep -c 'Invalid name' "$tmp/lf.err")" 0
start=$(date +%s); fake lock shop >/dev/null 2>&1; fake lock shop "release" >/dev/null 2>&1
expect "lock without a reason leaves no file lock behind (the next lock does not wait)" "$(( $(date +%s) - start < 4 ))" 1
fake unlock shop >/dev/null 2>&1
fake verify shop --path >/dev/null 2>&1; expect "verify: --path without a value is a wrong option (3)" "$?" 3
# ci: one of the two GitHub answers missing is unknown, never green.
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in *check-runs*) exit 1 ;; *status*) echo '{"state":"success","statuses":[{"state":"success","context":"lint"}]}' ;; *) exit 1 ;; esac
GH
chmod +x "$tmp/bin/gh"
expect "ci: check runs unreadable is unknown, not green" "$(cli ci acme/shop abc1234 --json 2>/dev/null | jq -r .state)" "unknown"
# notes --since: compared from that commit or tag instead of from what is live.
printf '#!/bin/bash\necho "$*" >> "$GHCALLS"\ncase "$*" in *compare*) echo "{}" ;; *) exit 1 ;; esac\n' > "$tmp/bin/gh"; export GHCALLS="$tmp/ghcalls"; : > "$GHCALLS"
fake notes shop --since v1.4.0 >/dev/null 2>&1; expect "notes --since: compared from the tag" "$(grep -c 'compare/v1\.4\.0\.\.\.' "$GHCALLS" | sed 's/^[1-9][0-9]*$/yes/')" yes
fake notes shop >/dev/null 2>&1; fake notes shop --since >/dev/null 2>&1; expect "notes --since without a value is refused" "$?" 2
: > "$GHCALLS"; fake notes shop --since '../x?y' >/dev/null 2>&1; expect "notes --since: an odd name is refused before anything is asked" "$?,$(wc -l < "$GHCALLS" | tr -d ' ')" "1,0"
fake diff shop --since v1 >/dev/null 2>&1; expect "diff: --since is notes only" "$?" 2
rm -f "$tmp/bin/gh"
# DEPLOYS_NOW counts only in tests: a stray one in a shell is not read.
expect "DEPLOYS_NOW outside tests is not read" "$(DEPLOYS_TESTING="" DEPLOYS_NOW="fri 15:30 2026-11-13" bash -c '. lib/prs.sh 2>/dev/null; prs_now' | grep -c '^[0-9][0-9]*$')" 1
# completion: each command has one line in the flag table (a second one was never reached).
expect "completion: no command twice in the flag table" "$(sed -n '/flags_table="/,/"$/p' lib/completion.sh | sed 's/^ *flags_table="//' | cut -d: -f1 | sort | uniq -d | tr '\n' ' ')" ""

echo; [ "$fails" = 0 ] && echo "cli-r33: all passed" || echo "cli-r33: $fails failed"
[ "$fails" = 0 ]

#!/bin/bash
# Tests for `deploys local-apps` (lib/x-local-apps.sh): update after a merge, app in use, refused quit, rollback, load,
# failed build, off without the file. A local git repo and stand-ins for open, osascript, lsappinfo and ioreg; the
# "app" is a shell script that sleeps. Run: tests/local-apps-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }

tmp="$(mktemp -d)"; trap 'pkill -f "$tmp/Applications" 2>/dev/null; rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/journal.jsonl" GIT_CONFIG_NOSYSTEM=1
export DEPLOYS_LOCALAPPS_WAIT=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/Applications"
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n' > "$HOME/.gitconfig"
D="$PWD/deploys"; APP="$tmp/Applications/Shop Helper.app"
green='{"level":"green","memoryTight":false,"reasons":[]}'; red='{"level":"red","memoryTight":true,"reasons":["load"]}'
export DEPLOYS_LOADGUARD_SNAPSHOT="$green"

git init -q --bare -b main "$tmp/origin.git"
git init -q -b main "$tmp/seed"; git -C "$tmp/seed" remote add origin "$tmp/origin.git"
# merge <version> [<what the app does>]: a new commit on main whose build makes an app of that version.
merge() {
  echo "$1" > "$tmp/seed/version"; echo "${2:-sleep 600}" > "$tmp/seed/main.sh"
  cat > "$tmp/seed/build.sh" <<'B'
a="build/Shop Helper.app/Contents"; mkdir -p "$a/MacOS"; cp version "$a/version"
{ echo '#!/bin/bash'; cat main.sh; } > "$a/MacOS/app"; chmod +x "$a/MacOS/app"
B
  git -C "$tmp/seed" add -A; git -C "$tmp/seed" commit -qm "$1"; git -C "$tmp/seed" push -q origin main
}
merge v1
git clone -q "$tmp/origin.git" "$tmp/code"

printf '#!/bin/bash\n"$1/Contents/MacOS/app" >/dev/null 2>&1 &\necho open >> "%s/opened"\n' "$tmp" > "$tmp/bin/open"
cat > "$tmp/bin/osascript" <<SH
#!/bin/bash
echo "\${@: -1}" >> "$tmp/quit.log"
[ -e "$tmp/refuse" ] || pkill -f "$tmp/Applications/Shop Helper.app/Contents/MacOS/"
SH
printf '#!/bin/bash\n[ "$1" = front ] && { echo ASN; exit; }\nprintf %s "$(cat "%s/front" 2>/dev/null)"\n' "'\"LSBundlePath\"=\"%s\"'" "$tmp" > "$tmp/bin/lsappinfo"
printf '#!/bin/bash\necho "  \\"HIDIdleTime\\" = $(cat "%s/idle" 2>/dev/null || echo 0)000000000"\n' "$tmp" > "$tmp/bin/ioreg"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

T=1000000
tick() { out="$(DEPLOYS_NOW=$T "$D" local-apps tick --yes 2>&1)"; }
version() { cat "$APP/Contents/version" 2>/dev/null || echo none; }
running() { ps -axo command= | grep -F "$APP/Contents/MacOS/" | grep -v grep >/dev/null && echo yes || echo no; }
pid() { pgrep -f "$APP/Contents/MacOS/" | head -1; }
quits() { cat "$tmp/quit.log" 2>/dev/null | wc -l | tr -d " "; }

# --- off without the file ---
tick; expect "off without the file: nothing" "$? $out $(version)" "0  none"
has "status says off" "$("$D" local-apps status)" "Off:"
jq -n --arg r "$tmp/code" --arg i "$APP" '{apps: [{name: "Shop Helper", repo: $r, build: "bash build.sh", install: $i}]}' > "$DEPLOYS_CONFIG/local-apps.json"
"$D" local-apps tick >/dev/null 2>&1; expect "tick without --yes: exit 2" "$?" 2
"$D" local-apps run "Shop Helper" >/dev/null 2>&1; expect "run without --yes: exit 2" "$? $(version)" "2 none"

# --- load ---
DEPLOYS_LOADGUARD_SNAPSHOT="$red" tick; expect "under load nothing is built" "$(version)" none
has "under load it says so" "$out" "waits for the Mac"

# --- first install: the app is not running, so it is not opened ---
tick; expect "installed" "$(version) $(running) $(quits)" "v1 no 0"
tick; expect "nothing new: quiet" "$out" ""

# --- update while the app is in use ---
open "$APP"; : > "$tmp/opened"; sleep 0.3; old="$(pid)"
merge v2; T=$((T + 700)); echo "$APP" > "$tmp/front"; tick
expect "update: installed beside the running app" "$(version) $(cat "${APP%/*}/.Shop Helper.app.previous/Contents/version")" "v2 v1"
T=$((T + 400)); tick
expect "in use (in front, you type): not asked to quit" "$(quits) $(pid)" "0 $old"
has "in use: says so" "$("$D" local-apps status)" "restart pending"
T=$((T + 100)); echo /Applications/Other.app > "$tmp/front"; tick
expect "left for 100 s: still waits" "$(quits)" 0

# --- refused quit ---
T=$((T + 300)); touch "$tmp/refuse"; tick
expect "5 minutes unused: asked, it says no, it keeps running" "$(quits) $(pid)" "1 $old"
T=$((T + 120)); tick; expect "not asked again right away" "$(quits)" 1
rm "$tmp/refuse"; T=$((T + 600)); tick
expect "asked again later: quit and reopened" "$(quits) $(running) $(wc -l < "$tmp/opened" | tr -d ' ')" "2 yes 1"
[ "$(pid)" != "$old" ] && ok "a new process runs" || fail "a new process runs" "$old"
has "restarted: says so" "$out" "restarted with"
has "status: not pending any more" "$("$D" local-apps status --json | jq -c '.apps[0] | [.restartPending, .running]')" "[false,true]"

# --- the new version does not stay open: the one before comes back ---
merge v3 "exit 1"; T=$((T + 700)); tick; T=$((T + 400)); tick
expect "rollback: the version before is installed and runs" "$(version) $(running)" "v2 yes"
has "rollback: says so" "$out" "the version before is back"
T=$((T + 700)); tick; expect "rollback: that commit is left alone" "$(version) $out" "v2 "

# --- a build that fails changes nothing ---
merge v4; echo 'exit 1' > "$tmp/seed/build.sh"; git -C "$tmp/seed" commit -qam broken; git -C "$tmp/seed" push -q origin main
T=$((T + 700)); n="$(quits)"; tick
expect "failed build: the installed app stays and is not asked to quit" "$(version) $(quits)" "v2 $n"
has "failed build: says so" "$out" "could not be built"

# --- run: now, also in front and under load ---
merge v5; echo "$APP" > "$tmp/front"
out="$(DEPLOYS_NOW=$T DEPLOYS_LOADGUARD_SNAPSHOT="$red" "$D" local-apps run "Shop Helper" --yes 2>&1)"
expect "run: built, installed and restarted now" "$? $(version) $(running)" "0 v5 yes"
"$D" local-apps run Nothing --yes >/dev/null 2>&1; expect "run: an unknown app" "$?" 1
expect "no worktree stays behind" "$(git -C "$tmp/code" worktree list | wc -l | tr -d ' ')" 1

[ "$fails" = 0 ] && echo "local-apps: all passed" || { echo "local-apps: $fails failed"; exit 1; }

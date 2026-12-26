#!/bin/bash
# Tests for `deploys disk` (lib/disk.sh). No network, no real tool: a made-up home and fakes on PATH that log calls.
# Run: tests/disk-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_DISK_TIMEOUT=5
export TMPDIR="$tmp/T" DEPLOYS_DISK_APPS="$tmp/Applications" DEPLOYS_DISK_LIBRARY="$tmp/Library"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$TMPDIR" "$DEPLOYS_DISK_APPS" "$DEPLOYS_DISK_LIBRARY"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
calls="$tmp/calls.log"; : > "$calls"

# Fakes: each logs its arguments. docker answers info and system df; no other docker call is allowed.
# lsof: a process has a file open in the "busy" temp folder.
printf '#!/bin/bash\necho p1\necho "n%s/busy/sock.log"\n' "$TMPDIR" > "$tmp/bin/lsof"
printf '#!/bin/bash\necho "Snapshots for disk /:"\necho com.apple.os.update-ABC\necho com.apple.TimeMachine.2026-01-01-000000.local\n' > "$tmp/bin/tmutil"
printf '#!/bin/bash\necho "yarn $*" >> "%s"\n[ "$1" = --version ] && echo "${FAKE_YARN:-1.22.19}"\nexit 0\n' "$calls" > "$tmp/bin/yarn"
for t in npm pnpm brew xcrun; do
  printf '#!/bin/bash\necho "%s $*" >> "%s"\n' "$t" "$calls" > "$tmp/bin/$t"
done
cat > "$tmp/bin/docker" <<EOF
#!/bin/bash
echo "docker \$*" >> "$calls"
case "\$1" in
  info) exit 0 ;;
  system) [ "\$2" = df ] || exit 1
    if [ "\$3" = -v ]; then echo '{"Volumes":[{"Name":"vol-a","Size":"100MB","Links":0},{"Name":"named-db","Size":"156MB","Links":0}]}'; exit 0; fi
    echo '{"Reclaimable":"1GB (50%)","Size":"2GB","Type":"Images"}'
    echo '{"Reclaimable":"256MB","Size":"512MB","Type":"Local Volumes"}'
    echo '{"Reclaimable":"1.5GB","Size":"1.5GB","Type":"Build Cache"}' ;;
  volume) [ "\$2" = ls ] || exit 0
    case "\$*" in *com.docker.volume.anonymous*) printf 'vol-a\n' ;; *) printf 'vol-a\nnamed-db\n' ;; esac ;;
esac
EOF
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" DEPLOYS_DOCKER_BIN="$tmp/bin/docker" DEPLOYS_PERF_NOTIFY_CMD="$tmp/bin/notify"
# This Mac's own Xcode or xcodebuild would (rightly) keep simulators, device support and DerivedData: ps without them.
calm_ps() { printf '#!/bin/bash\n/bin/ps "$@" | grep -vE "xcodebuild|swift-build|Xcode[.]app/Contents/MacOS/Xcode"\n' > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"; }
calm_ps
printf '#!/bin/bash\necho "notify $*" >> "%s"\n' "$calls" > "$tmp/bin/notify"; chmod +x "$tmp/bin/notify"
cli() { env DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash ./deploys "$@"; }
# <kb> of zeros, at least, in few large writes: written in 1 KB blocks, APFS keeps up to 15 % of extra blocks for a
# while (du says more, then less), and the map's "unchanged" and "grew by" checks fail.
zeros() { if [ "$2" -ge 1024 ]; then dd if=/dev/zero of="$1" bs=1048576 count=$(( ($2 + 1023) / 1024 )) 2>/dev/null; else dd if=/dev/zero of="$1" bs=$(( $2 * 1024 )) count=1 2>/dev/null; fi; }
fill() { mkdir -p "$1"; zeros "$1/blob" "$2"; }

# A made-up home: caches, models, transcripts, the Trash, old and new DerivedData.
fill "$HOME/.npm/_cacache" 2048
fill "$HOME/Library/Caches/Yarn" 1024
fill "$HOME/Library/Caches/Other" 512
fill "$HOME/.cache/huggingface/hub" 1024
fill "$HOME/.claude/projects/p" 1024
fill "$HOME/.Trash" 256
fill "$HOME/Library/Application Support/Claude/vm_bundles" 300
fill "$HOME/Library/Developer/Xcode/DerivedData/Old-abc" 400
fill "$HOME/Library/Developer/Xcode/DerivedData/New-def" 400
touch -t 202001010000 "$HOME/Library/Developer/Xcode/DerivedData/Old-abc/blob" "$HOME/Library/Developer/Xcode/DerivedData/Old-abc"
# Built into today, the folder's own time old: it stays.
fill "$HOME/Library/Developer/Xcode/DerivedData/Built-ghi" 8; touch -t 202001010000 "$HOME/Library/Developer/Xcode/DerivedData/Built-ghi"
# Temp: old and unused (goes), old but open in a process (stays), old with a fresh file inside (stays), new (stays),
# Apple's own (stays).
for d in old busy fresh new com.apple.x; do fill "$TMPDIR/$d" 64; done
touch -t 202001010000 "$TMPDIR/old/blob" "$TMPDIR/old" "$TMPDIR/busy/blob" "$TMPDIR/busy" "$TMPDIR/fresh" "$TMPDIR/com.apple.x/blob" "$TMPDIR/com.apple.x"
fill "$HOME/.cache/other" 128
fill "$DEPLOYS_DISK_APPS/Some.app" 64

out="$(cli disk --json)"
expect "report has every category" "$(echo "$out" | jq '.categories | length')" 20
kb() { echo "$out" | jq -r --arg i "$1" '.categories[] | select(.id == $i) | .kb'; }
expect "npm measured" "$([ "$(kb npm)" -ge 2048 ] && echo yes)" yes
expect "caches: Yarn is not counted twice" "$([ "$(kb caches)" -lt 1024 ] && [ "$(kb caches)" -ge 512 ] && echo yes)" yes
expect ".cache without the models" "$([ "$(kb dotcache)" -ge 128 ] && [ "$(kb dotcache)" -lt 1024 ] && echo yes)" yes
expect "/Applications shown, never freed" "$(echo "$out" | jq -r '.categories[] | select(.id == "applications") | .action')" never
expect "snapshots listed, never freed" "$(echo "$out" | jq -r '.categories[] | select(.id == "snapshots") | "\(.action) \(.parts | length)"')" "never 2"
expect "unassigned space reported" "$(echo "$out" | jq '.unassignedKB >= 0')" true
expect "claude-app found" "$([ "$(kb claude-app)" -ge 300 ] && echo yes)" yes
expect "docker parts parsed" "$(echo "$out" | jq -r '.categories[] | select(.id == "docker") | .parts | map(.name) | join(",")')" "Images,Local Volumes,Build Cache"
expect "docker freeable is build cache + images, not volumes" "$(echo "$out" | jq '.categories[] | select(.id == "docker") | .freeableKB')" "$((1048576 + 1572864))"
expect "huggingface stays" "$(echo "$out" | jq -r '.categories[] | select(.id == "huggingface") | .action')" never
expect "transcripts: by you, hint names cleanupPeriodDays" "$(echo "$out" | jq -r '.categories[] | select(.id == "claude-projects") | .action + " " + (.hint | test("cleanupPeriodDays") | tostring)')" "manual true"
expect "xcode: only folders unchanged for 7 days count as freeable" "$(echo "$out" | jq -r '.categories[] | select(.id == "xcode") | (.freeableKB >= 400 and .freeableKB < .kb)')" true
expect "first report is not cached" "$(echo "$out" | jq .cached)" false
expect "second report comes from the cache" "$(cli disk --json | jq .cached)" true
expect "text report" "$(cli disk | grep -c 'deploys disk free')" 1

# A du that hangs: the category times out instead of blocking the report.
mkdir -p "$tmp/slow"; printf '#!/bin/bash\nexec sleep 300\n' > "$tmp/slow/du"; chmod +x "$tmp/slow/du"
start=$(date +%s)
slow="$(PATH="$tmp/slow:$PATH" DEPLOYS_DISK_TIMEOUT=2 cli disk --refresh --json)"
expect "slow du: timedOut" "$(echo "$slow" | jq '[.categories[] | select(.id == "npm") | .timedOut][0]')" true
expect "slow du: done within the limit" "$([ $(( $(date +%s) - start )) -lt 200 ] && echo yes)" yes   # far under the du's 300 s, also on a loaded Mac
# Two timeouts in a row keep the last full count, also when the partial count equals it.
full="$(cli disk --refresh --json | jq '.categories[] | select(.id == "npm") | .kb')"
# This du prints the full count and then hangs: the timed-out count equals the last full one.
mkdir -p "$tmp/eq"; printf '#!/bin/bash\n/usr/bin/du "$@"\nexec sleep 30\n' > "$tmp/eq/du"; chmod +x "$tmp/eq/du"
for _ in 1 2; do PATH="$tmp/eq:$PATH" DEPLOYS_DISK_TIMEOUT=1 cli disk --refresh --json >/dev/null; done
again="$(cli disk --json | jq -c '.categories[] | select(.id == "npm") | {kb, stale}')"
expect "two timeouts: last full count, stale" "$again" "{\"kb\":$full,\"stale\":true}"
# The .cache remainder is never the raw total: an overlap that times out makes it unknown, never "all of .cache".
dc_full="$(cli disk --refresh --json | jq '.categories[] | select(.id == "dotcache") | .kb')"
printf '#!/bin/bash\ncase "$*" in *huggingface*) exec sleep 30 ;; esac\nexec /usr/bin/du "$@"\n' > "$tmp/slow2-du"
mkdir -p "$tmp/slow2"; mv "$tmp/slow2-du" "$tmp/slow2/du"; chmod +x "$tmp/slow2/du"
dc="$(PATH="$tmp/slow2:$PATH" DEPLOYS_DISK_TIMEOUT=2 cli disk --refresh --json | jq -c '.categories[] | select(.id == "dotcache") | {kb, stale}')"
expect "overlap timeout: last remainder, not the raw total" "$dc" "{\"kb\":$dc_full,\"stale\":true}"
# The parent (.cache itself) times out: the last remainder, or unknown without one; never the overlap's own count.
mkdir -p "$tmp/slow3"; printf '#!/bin/bash\ncase "$*" in *"/.cache") exec sleep 30 ;; esac\nexec /usr/bin/du "$@"\n' > "$tmp/slow3/du"; chmod +x "$tmp/slow3/du"
cli disk --refresh --json >/dev/null
dc="$(PATH="$tmp/slow3:$PATH" DEPLOYS_DISK_TIMEOUT=2 cli disk --refresh --json | jq -c '.categories[] | select(.id == "dotcache") | {kb, stale}')"
expect "parent timeout: last remainder" "$dc" "{\"kb\":$dc_full,\"stale\":true}"
rm -f "$DEPLOYS_CONFIG/disk/report.json"
dc="$(PATH="$tmp/slow3:$PATH" DEPLOYS_DISK_TIMEOUT=2 cli disk --refresh --json | jq -c '.categories[] | select(.id == "dotcache") | {kb, timedOut}')"
expect "parent timeout without an earlier count: unknown (0)" "$dc" '{"kb":0,"timedOut":true}'
rm -f "$DEPLOYS_CONFIG/disk/report.json"
dc="$(PATH="$tmp/slow2:$PATH" DEPLOYS_DISK_TIMEOUT=2 cli disk --refresh --json | jq -c '.categories[] | select(.id == "dotcache") | {kb, timedOut}')"
expect "overlap timeout without an earlier count: unknown (0)" "$dc" '{"kb":0,"timedOut":true}'
cli disk --refresh --json >/dev/null   # a good cache again

: > "$calls"
dry="$(cli disk free --json)"
expect "dry run deletes nothing" "$(echo "$dry" | jq .deleted)" false
expect "dry run calls no tool but docker's read-only df" "$(grep -cv '^docker info\|^docker system df' "$calls")" 0
expect "dry run: steps" "$(echo "$dry" | jq -r '[.steps[].id] | join(",")')" "clean,npm,pnpm,yarn,brew,xcode,tmp,simulators"
expect "dry run: untouched lists the Trash" "$(echo "$dry" | jq '[.untouched[] | select(.id == "trash")] | length')" 1
expect "text dry run says nothing was deleted" "$(cli disk free | grep -c 'nothing was deleted')" 1
expect "text dry run sums the steps" "$(cli disk free | grep -c 'GB  in all, estimated')" 1

: > "$calls"
res="$(cli disk free --yes --json)"
expect "free: deleted" "$(echo "$res" | jq .deleted)" true
expect "npm cache clean --force" "$(grep -c '^npm cache clean --force$' "$calls")" 1
expect "pnpm store prune" "$(grep -c '^pnpm store prune$' "$calls")" 1
expect "yarn cache clean" "$(grep -c '^yarn cache clean$' "$calls")" 1
expect "brew cleanup -s" "$(grep -c '^brew cleanup -s$' "$calls")" 1
expect "simctl delete unavailable" "$(grep -c '^xcrun simctl delete unavailable$' "$calls")" 1
expect "docker build cache > 3 days" "$(grep -c '^docker builder prune -f --filter until=72h$' "$calls")" 1
expect "docker dangling images" "$(grep -c '^docker image prune -f$' "$calls")" 1
expect "never volumes, containers or system prune" "$(grep -cE 'volume|container|system prune|-a( |$)|--all' "$calls")" 0
expect "old DerivedData gone" "$([ -d "$HOME/Library/Developer/Xcode/DerivedData/Old-abc" ] || echo gone)" gone
expect "new DerivedData stays" "$([ -d "$HOME/Library/Developer/Xcode/DerivedData/New-def" ] && echo yes)" yes
expect "DerivedData built into today stays" "$([ -d "$HOME/Library/Developer/Xcode/DerivedData/Built-ghi" ] && echo yes)" yes
expect "old unused temp entry gone" "$([ -d "$TMPDIR/old" ] || echo gone)" gone
expect "temp entries in use, fresh, new or Apple's stay" "$(ls "$TMPDIR" | sort | tr '\n' ' ')" "busy com.apple.x fresh new "
expect "Trash untouched" "$([ -f "$HOME/.Trash/blob" ] && echo yes)" yes
expect "transcripts untouched" "$([ -f "$HOME/.claude/projects/p/blob" ] && echo yes)" yes
expect "models untouched" "$([ -f "$HOME/.cache/huggingface/hub/blob" ] && echo yes)" yes
expect "Claude app folders untouched" "$([ -f "$HOME/Library/Application Support/Claude/vm_bundles/blob" ] && echo yes)" yes
expect "lock released" "$([ -d "$DEPLOYS_CONFIG/disk/lock" ] || echo free)" free
expect "journal line" "$(grep -c '"disk"' "$tmp/journal.jsonl" 2>/dev/null)" 1

# lsof failing: no temp file is deleted, and the step is reported as failed.
fill "$TMPDIR/old2" 64; touch -t 202001010000 "$TMPDIR/old2/blob" "$TMPDIR/old2"
printf '#!/bin/bash\necho p1\necho "n%s/other/x"\nexit 1\n' "$TMPDIR" > "$tmp/bin/lsof"; : > "$calls"
lres="$(cli disk free --yes --json)"
expect "lsof failed: tmp step failed" "$(echo "$lres" | jq -r '.steps[] | select(.id == "tmp") | .status')" failed
expect "lsof failed: old temp entry stays" "$([ -d "$TMPDIR/old2" ] && echo yes)" yes

# Stopped with SIGTERM while a step runs: the step ends, nothing after it runs, the lock is released.
printf '#!/bin/bash\necho "lsof ok"\n' > "$tmp/bin/lsof"
printf '#!/bin/bash\necho "npm $*" >> "%s"\nsleep 3\n' "$calls" > "$tmp/bin/npm"; : > "$calls"
env DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash ./deploys disk free --yes --json > /dev/null 2>&1 &
p=$!
for _ in $(seq 1 600); do grep -q '^npm cache clean' "$calls" && break; sleep 0.1; done
expect "SIGTERM: the run reached the step (within 60 s)" "$(grep -c '^npm cache clean' "$calls")" 1
kill -TERM "$p"; wait "$p" 2>/dev/null
expect "SIGTERM: lock released" "$([ -d "$DEPLOYS_CONFIG/disk/lock" ] || echo free)" free
expect "SIGTERM: later steps do not run" "$(grep -c '^brew' "$calls")" 0
printf '#!/bin/bash\necho "npm $*" >> "%s"\n' "$calls" > "$tmp/bin/npm"
# Stopped between taking the lock and recording that it owns it: still released, no step runs.
printf '#!/bin/bash\nkill -TERM "$PPID"\nsleep 0.2\n' > "$tmp/bin/stop-me"; chmod +x "$tmp/bin/stop-me"; : > "$calls"
DEPLOYS_DISK_TEST_AFTER_LOCK="$tmp/bin/stop-me" cli disk free --yes --json >/dev/null 2>&1
expect "SIGTERM while locking: lock released" "$([ -d "$DEPLOYS_CONFIG/disk/lock" ] || echo free)" free
expect "SIGTERM while locking: no step ran" "$(grep -c '^npm\|^brew' "$calls")" 0
# Yarn 2+: its global cache folder goes, a project's own .yarn/cache stays.
fill "$HOME/.yarn/berry/cache" 64; fill "$tmp/proj/.yarn/cache" 64
(cd "$tmp/proj" && FAKE_YARN=4.1.0 env DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash "$OLDPWD/deploys" disk free --yes >/dev/null 2>&1)
expect "yarn 2+: global cache gone" "$([ -d "$HOME/.yarn/berry/cache" ] || echo gone)" gone
fill "$tmp/proj2/.yarn/cache" 64; git init -q "$tmp/proj2"
mkdir -p "$HOME/ws"; ln -s "$tmp/proj2" "$HOME/ws/linked"
for g in "$tmp/proj2/.yarn" "$HOME/ws/linked/.yarn" "$HOME/../$(basename "$tmp")/proj2/.yarn"; do
  (cd "$tmp/proj" && YARN_GLOBAL_FOLDER="$g" FAKE_YARN=4.1.0 env DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash "$OLDPWD/deploys" disk free --yes >/dev/null 2>&1)
done
expect "yarn 2+: a project's cache via YARN_GLOBAL_FOLDER, a link or .. stays" "$([ -f "$tmp/proj2/.yarn/cache/blob" ] && echo yes)" yes
# An in-home project (package.json) whose cache sits at cache/: left alone, and also when git is missing.
fill "$HOME/proj3/cache" 32; echo '{}' > "$HOME/proj3/package.json"
(cd "$tmp/proj" && YARN_GLOBAL_FOLDER="$HOME/proj3" FAKE_YARN=4.1.0 env DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash "$OLDPWD/deploys" disk free --yes >/dev/null 2>&1)
expect "yarn 2+: an in-home project's cache/ stays" "$([ -f "$HOME/proj3/cache/blob" ] && echo yes)" yes
fill "$HOME/.yarn/berry/cache" 16; mkdir -p "$tmp/nogit"
for b in bash jq awk sed perl find du df rm mkdir rmdir cat grep sort tr wc date id head tail mv basename dirname nice xargs touch ls printf env uname cut seq mktemp chmod stat ps; do
  [ -x "/usr/bin/$b" ] && ln -sf "/usr/bin/$b" "$tmp/nogit/$b"; [ -x "/bin/$b" ] && ln -sf "/bin/$b" "$tmp/nogit/$b"; command -v "$b" >/dev/null && [ ! -e "$tmp/nogit/$b" ] && ln -sf "$(command -v "$b")" "$tmp/nogit/$b"
done
for b in yarn lsof npm pnpm brew xcrun docker tmutil; do ln -sf "$tmp/bin/$b" "$tmp/nogit/$b"; done
(cd "$tmp/proj" && PATH="$tmp/nogit" FAKE_YARN=4.1.0 DEPLOYS_JOURNAL="$tmp/journal.jsonl" "$tmp/nogit/bash" "$OLDPWD/deploys" disk free --yes >/dev/null 2>&1)
grep -q "No git to check" "$DEPLOYS_CONFIG/disk/free.log" && ok "without git: the step said so" || fail "without git" "no log line"
expect "yarn 2+: without git the cache stays" "$([ -f "$HOME/.yarn/berry/cache/blob" ] && echo yes)" yes
expect "yarn 2+: project cache stays" "$([ -f "$tmp/proj/.yarn/cache/blob" ] && echo yes)" yes

# An automatic run that is not due any more: lock released, last-free not written.
rm -f "$DEPLOYS_CONFIG/disk/last-free"; echo '{"auto":false}' > "$DEPLOYS_CONFIG/disk.json"; : > "$calls"
rm -f "$DEPLOYS_CONFIG/disk/last-free"; cli disk free --yes --auto >/dev/null 2>&1
expect "auto not due: lock released" "$([ -d "$DEPLOYS_CONFIG/disk/lock" ] || echo free)" free
expect "auto not due: last-free not written, no step" "$([ -f "$DEPLOYS_CONFIG/disk/last-free" ] && echo written || echo none) $(grep -c '^npm' "$calls")" "none 0"
rm -f "$DEPLOYS_CONFIG/disk.json"
# A TMPDIR with pattern characters in its name: the open file is still matched, its folder stays.
weird="$tmp/we[ir]d*#"; mkdir -p "$weird"; fill "$weird/held" 8; fill "$weird/loose" 8
touch -t 202001010000 "$weird/held/blob" "$weird/held" "$weird/loose/blob" "$weird/loose"
printf '#!/bin/bash\necho p1\necho "n%s/held/f"\n' "$weird" > "$tmp/bin/lsof"
TMPDIR="$weird" cli disk free --yes >/dev/null 2>&1
expect "TMPDIR with [ * #: held entry stays, loose one goes" "$(ls "$weird" | tr '\n' ' ')" "held "
# A TMPDIR with a backslash: lsof would escape it, so nothing there is deleted and the step fails.
bs="$tmp/back\\tslash"; mkdir -p "$bs"; fill "$bs/loose" 8; touch -t 202001010000 "$bs/loose/blob" "$bs/loose"
printf '#!/bin/bash\necho p1\n' > "$tmp/bin/lsof"
bres="$(TMPDIR="$bs" cli disk free --yes --json)"
expect "TMPDIR with a backslash: entry stays" "$([ -d "$bs/loose" ] && echo yes)" yes
expect "TMPDIR with a backslash: tmp step failed" "$(echo "$bres" | jq -r '[.steps[] | select(.id == "tmp") | .status][0]')" failed
printf '#!/bin/bash\necho "lsof ok"\n' > "$tmp/bin/lsof"

export DEPLOYS_DISK_BG=1  # these ticks start their runs in the background for real
# The schedule: opt-in, writes disk.json, the tick runs free below the minimum and not again within 6 hours.
expect "schedule on without --yes changes nothing" "$(cli disk schedule on >/dev/null; [ -f "$DEPLOYS_CONFIG/disk.json" ] || echo none)" none
cli disk schedule on --min-free 100 --yes >/dev/null
expect "disk.json" "$(jq -c '{auto, minFreeGB}' "$DEPLOYS_CONFIG/disk.json")" '{"auto":true,"minFreeGB":100}'
expect "status on" "$(cli disk schedule status | head -n 1 | cut -d: -f1)" on
# The ticks below may start the daily map in the background: over an empty folder, not this machine's disk, whose
# scan (a CI runner's tool caches) could end late and land on top of the map checks further down.
mkdir -p "$tmp/noroots"; export DEPLOYS_DISK_MAP_ROOTS="$tmp/noroots"
# The disk of this machine has less than a huge minimum free: the tick must run free (in the background).
jq '.minFreeGB = 999999' "$DEPLOYS_CONFIG/disk.json" > "$tmp/d.json" && mv "$tmp/d.json" "$DEPLOYS_CONFIG/disk.json"
rm -f "$DEPLOYS_CONFIG/disk/last-free" "$DEPLOYS_CONFIG/disk/last-check"; : > "$calls"
LC_ALL=en_US.UTF-8 cli disk tick
for _ in $(seq 1 180); do grep -q '^notify ' "$calls" && break; sleep 1; done
expect "tick below the minimum: free ran" "$(grep -c '^npm cache clean --force$' "$calls")" 1
expect "tick: a notification with the freed GB" "$(grep -c '^notify Disk space freed .* GB freed' "$calls")" 1
: > "$calls"; rm -f "$DEPLOYS_CONFIG/disk/last-check"
cli disk tick; sleep 1
expect "tick again within 6 hours: nothing" "$(grep -c '^npm' "$calls")" 0
cli disk schedule off >/dev/null
expect "schedule off" "$(cli disk schedule status | head -n 1)" off
rm -f "$DEPLOYS_CONFIG/disk/last-free" "$DEPLOYS_CONFIG/disk/last-check"; : > "$calls"
cli disk tick; sleep 1
expect "tick when off: nothing" "$(grep -c '^npm' "$calls")" 0

# Old Claude Code transcripts go with --yes; new ones and memory stay.
P="$HOME/.claude/projects/-x-proj"; mkdir -p "$P/memory" "$P/old-sess" "$P/new-sess"
echo '{}' > "$P/old-sess.jsonl"; echo '{}' > "$P/new-sess.jsonl"; echo note > "$P/memory/MEMORY.md"; echo x > "$P/old-sess/t.txt"
touch -t 202001010000 "$P/old-sess.jsonl" "$P/memory/MEMORY.md"
out="$(json=1 cli disk free --json)"
expect "plan lists old transcripts" "$(echo "$out" | jq -r '[.steps[] | select(.id == "transcripts")] | length')" 1
cli disk free --yes >/dev/null 2>&1
expect "old transcript deleted" "$([ -e "$P/old-sess.jsonl" ] || [ -e "$P/old-sess" ] && echo kept || echo gone)" gone
expect "new transcript stays" "$([ -e "$P/new-sess.jsonl" ] && [ -d "$P/new-sess" ] && echo kept)" kept
expect "memory stays" "$([ -e "$P/memory/MEMORY.md" ] && echo kept)" kept

# disk clear: nothing without --yes; with --yes only that category.
printf '#!/bin/bash\necho "pip3 $*" >> "%s"\n' "$calls" > "$tmp/bin/pip3"; chmod +x "$tmp/bin/pip3"
: > "$calls"
cli disk clear docker >/dev/null
expect "clear without --yes: no prune" "$(grep -c 'prune' "$calls")" 0
cli disk clear docker --yes >/dev/null 2>&1
expect "clear docker: all unused images" "$(grep -c '^docker image prune -a -f$' "$calls")" 1
expect "clear docker: no volume prune" "$(grep -c 'volume' "$calls")" 0
cli disk clear pip --yes >/dev/null 2>&1
expect "clear pip" "$(grep -c '^pip3 cache purge$' "$calls")" 1
mkdir -p "$HOME/.Trash/old" "$HOME/Library/Caches/some.app" "$HOME/Library/Caches/com.apple.x" "$HOME/Library/Caches/JetBrains/Idea/LocalHistory" "$HOME/Library/Caches/Google/AndroidStudio1/LocalHistory"
cli disk clear trash --yes >/dev/null 2>&1
expect "clear trash empties it" "$(find "$HOME/.Trash" -mindepth 1 | wc -l | tr -d ' ')" 0
cli disk clear caches --yes >/dev/null 2>&1
expect "clear caches: app cache gone" "$([ -e "$HOME/Library/Caches/some.app" ] && echo kept || echo gone)" gone
expect "clear caches: Apple's stays" "$([ -e "$HOME/Library/Caches/com.apple.x" ] && echo kept)" kept
expect "clear caches: the IDEs' local history stays" "$([ -d "$HOME/Library/Caches/JetBrains/Idea/LocalHistory" ] && [ -d "$HOME/Library/Caches/Google/AndroidStudio1/LocalHistory" ] && echo kept)" kept
# Unticked folders ("cacheKeep") are listed as kept and stay.
mkdir -p "$HOME/Library/Caches/offline.music" "$HOME/Library/Caches/some.app"
cli disk cache-keep add offline.music other.app >/dev/null 2>&1
cli disk cache-keep remove other.app >/dev/null 2>&1
expect "cache-keep: the list" "$(cli disk cache-keep)" offline.music
expect "cache-keep: a path is refused" "$(cli disk cache-keep add ../x >/dev/null 2>&1 && echo ran || echo refused)" refused
plan="$(cli disk clear caches --json)"   # as the app calls it
expect "clear caches plan: a kept folder is marked" "$(jq -r '.items[] | select(.name == "offline.music") | .keep' <<<"$plan")" true
expect "clear caches plan: the others go, with a size" "$(jq -r '.items[] | select(.name == "some.app") | (.keep == false and .kb != null)' <<<"$plan")" true
expect "clear caches plan: the total is what goes" "$(jq -r '.kb == ([.items[] | select(.keep | not) | .kb // 0] | add)' <<<"$plan")" true
cli disk clear caches --yes >/dev/null 2>&1
expect "clear caches: the kept folder stays" "$([ -e "$HOME/Library/Caches/offline.music" ] && echo kept || echo gone)" kept
expect "clear caches: the ticked one is gone" "$([ -e "$HOME/Library/Caches/some.app" ] && echo kept || echo gone)" gone
cfg="$DEPLOYS_CONFIG/disk.json"; cp "$cfg" "$cfg.bak"; echo '{broken' > "$cfg"
cli disk clear caches --yes >/dev/null 2>&1
expect "clear caches: an unreadable disk.json deletes nothing" "$([ -e "$HOME/Library/Caches/offline.music" ] && echo kept || echo gone)" kept
mv "$cfg.bak" "$cfg"
cli disk cache-keep remove offline.music >/dev/null 2>&1; rm -rf "$HOME/Library/Caches/offline.music"
expect "clear unknown: refused" "$(cli disk clear volumes --yes >/dev/null 2>&1 && echo ran || echo refused)" refused

# Finished Claude worktrees: only merged (same commit), clean ones go; branches stay.
R="$tmp/code/proj"; mkdir -p "$R"; git -C "$R" init -q -b main; git -C "$R" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
for b in a b c d; do git -C "$R" worktree add -q -b "br-$b" "$R/.claude/worktrees/$b" 2>/dev/null; git -C "$R/.claude/worktrees/$b" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "$b"; done
# Ignored files are not "changes": a finished worktree goes, but its .env is backed up first. When a copy fails (d:
# the fake cp fails for a.env, the copy after it works), the worktree stays.
printf '.env\n*.env\n' >> "$R/.git/info/exclude"; echo SECRET=done > "$R/.claude/worktrees/a/.env"
echo x > "$R/.claude/worktrees/d/a.env"; echo y > "$R/.claude/worktrees/d/z.env"
printf '#!/bin/bash\ncase "$*" in *a.env*) exit 1 ;; esac\nexec /bin/cp "$@"\n' > "$tmp/bin/cp"; chmod +x "$tmp/bin/cp"
echo dirty > "$R/.claude/worktrees/b/file.txt"
git -C "$R/.claude/worktrees/b" add file.txt; git -C "$R/.claude/worktrees/b" -c user.email=t@t -c user.name=t commit -q -m b2; echo more >> "$R/.claude/worktrees/b/file.txt"
oa="$(git -C "$R/.claude/worktrees/a" rev-parse HEAD)"; ob="$(git -C "$R/.claude/worktrees/b" rev-parse HEAD)"; od="$(git -C "$R/.claude/worktrees/d" rev-parse HEAD)"
printf '#!/bin/bash\nprintf "br-a\\t%s\\nbr-b\\t%s\\nbr-c\\tdeadbeef\\nbr-d\\t%s\\n"\n' "$oa" "$ob" "$od" > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
printf '{"roots":["%s"]}' "$tmp/code" > "$DEPLOYS_CONFIG/clean.json"
out="$(json=1 cli disk free --json)"
expect "plan lists finished worktrees" "$(echo "$out" | jq -r '[.steps[] | select(.id == "worktrees-done")] | length')" 1
cli disk free --yes >/dev/null 2>&1
expect "merged clean worktree removed" "$([ -d "$R/.claude/worktrees/a" ] && echo kept || echo gone)" gone
expect "dirty worktree stays" "$([ -d "$R/.claude/worktrees/b" ] && echo kept)" kept
expect "other commit than the PR stays" "$([ -d "$R/.claude/worktrees/c" ] && echo kept)" kept
expect "branch stays" "$(git -C "$R" rev-parse -q --verify br-a >/dev/null && echo kept)" kept
expect "finished worktree: .env backed up" "$(cat "$DEPLOYS_CONFIG/disk/backup/proj-a/.env" 2>/dev/null)" SECRET=done
expect "finished worktree: a failed backup keeps it" "$([ -d "$R/.claude/worktrees/d" ] && echo kept || echo gone)" kept
rm -f "$tmp/bin/cp"

# transcript-days: a 5-day-old transcript goes with 3 days, stays with 14.
P2="$HOME/.claude/projects/-x-days"; mkdir -p "$P2"; echo '{}' > "$P2/s5.jsonl"; touch -t "$(date -v-5d +%Y%m%d%H%M 2>/dev/null || date -d "5 days ago" +%Y%m%d%H%M)" "$P2/s5.jsonl"
expect "transcript-days default" "$(cli disk transcript-days)" 30
mkdir -p "$HOME/.claude"; [ ! -f "$HOME/.claude/settings.json" ] || cp "$HOME/.claude/settings.json" "$tmp/claude-settings.bak"
for v in 0 '"3650"' 1.5; do
  echo "{\"cleanupPeriodDays\":$v}" > "$HOME/.claude/settings.json"
  expect "doctor: cleanupPeriodDays $v is invalid" "$(cli doctor --text | grep -c 'cleanupPeriodDays is invalid')" 1
done
expect "invalid cleanupPeriodDays: the default is shown" "$(cli disk transcript-days)" 30
echo '{"cleanupPeriodDays":2}' > "$HOME/.claude/settings.json"
expect "doctor: a very short period is named" "$(cli doctor --text | grep -c 'after 2 day(s)')" 1
echo '{"cleanupPeriodDays":90}' > "$HOME/.claude/settings.json"
expect "doctor: nothing to say about 90 days" "$(cli doctor --text | grep -c cleanupPeriodDays)" 0
rm "$HOME/.claude/settings.json"; [ ! -f "$tmp/claude-settings.bak" ] || cp "$tmp/claude-settings.bak" "$HOME/.claude/settings.json"
cli disk free --yes >/dev/null 2>&1
expect "5 days old stays with 14" "$([ -e "$P2/s5.jsonl" ] && echo kept)" kept
cli disk transcript-days 3 >/dev/null
expect "transcript-days set" "$(cli disk transcript-days)" 3
cli disk free --yes >/dev/null 2>&1
expect "5 days old goes with 3" "$([ -e "$P2/s5.jsonl" ] && echo kept || echo gone)" gone
expect "transcript-days 0 refused" "$(cli disk transcript-days 0 >/dev/null 2>&1 && echo ran || echo refused)" refused

unset DEPLOYS_DISK_MAP_ROOTS
# A map a tick started in the background has ended before the map checks start.
for _ in $(seq 1 30); do [ -f "$DEPLOYS_CONFIG/disk/map.pid" ] || break; sleep 1; done
# disk map: folders of 0.5 GB and more under the given roots, with their kind.
expect "map kind: a folder in ~/Downloads is your files" "$(bash -c '. lib/diskmap.sh; disk_map_kind "$HOME/Downloads/old"')" your-files
expect "map kind: a project named MusicPlayer is not" "$(bash -c '. lib/diskmap.sh; disk_map_kind "$HOME/code/MusicPlayer"')" ""
M="$tmp/maproot"; fill "$M/proj/node_modules" 600000; fill "$M/proj/.git/objects" 700000; fill "$M/small" 100
out="$(DEPLOYS_DISK_MAP_ROOTS="$M" json=1 cli disk map --refresh --json)"
expect "map: node_modules with kind deps" "$(echo "$out" | jq -r --arg p "$M/proj/node_modules" '.nodes[] | select(.path == $p) | .kind')" deps
expect "map: .git with kind git" "$(echo "$out" | jq -r --arg p "$M/proj/.git" '.nodes[] | select(.path == $p) | .kind')" git
expect "map: small folder left out" "$(echo "$out" | jq -r --arg p "$M/small" '[.nodes[] | select(.path == $p)] | length')" 0
expect "map: root counted once" "$(echo "$out" | jq -r '.measuredKB >= 1300000')" true
expect "map: cached second time" "$(DEPLOYS_DISK_MAP_ROOTS="$M" json=1 cli disk map --json | jq -r .cached)" true

# The tick refreshes a map older than 24 hours in the background, but not while the Mac is red.
mkdir -p "$DEPLOYS_CONFIG/perf"; D="$DEPLOYS_CONFIG/disk"
jq -n --argjson t "$(date +%s)" '{time:$t}' > "$D/report.json"
jq '.time = 1' "$D/map.json" > "$tmp/m.json" && mv "$tmp/m.json" "$D/map.json"
echo '{"level":"red"}' > "$DEPLOYS_CONFIG/perf/status.json"; rm -f "$D/last-check"
DEPLOYS_DISK_MAP_ROOTS="$M" cli disk tick; sleep 2
expect "tick: red, old map stays" "$(jq -r .time "$D/map.json")" 1
echo '{"level":"yellow"}' > "$DEPLOYS_CONFIG/perf/status.json"; rm -f "$D/last-check"
DEPLOYS_DISK_MAP_ROOTS="$M" cli disk tick
for _ in $(seq 1 180); do [ "$(jq -r .time "$D/map.json")" != 1 ] && [ ! -f "$D/map.pid" ] && break; sleep 1; done
expect "tick: old map refreshed in the background" "$(jq -r '.time > 1 and (.nodes | length) > 0' "$D/map.json")" true
t1="$(jq -r .time "$D/map.json")"; rm -f "$D/last-check"
DEPLOYS_DISK_MAP_ROOTS="$M" cli disk tick; sleep 2
expect "tick: fresh map left alone" "$(jq -r .time "$D/map.json")" "$t1"
for _ in $(seq 1 180); do [ -f "$D/apps.json" ] && [ -f "$D/large.json" ] && [ ! -f "$D/large.pid" ] && break; sleep 1; done
expect "tick: with the map fresh, large files and apps in the background" "$(jq -r '.limit' "$D/large.json") $(jq -r '.apps | type' "$D/apps.json")" "100 array"

unset DEPLOYS_DISK_BG
# Growth: the previous map stays; each node gets deltaKB against it, new nodes null.
zeros "$M/proj/node_modules/more" 200000; fill "$M/new/big" 600000
out="$(DEPLOYS_DISK_MAP_ROOTS="$M" json=1 cli disk map --refresh --json)"
expect "growth: previous map kept" "$(jq -r .time "$D/map.prev.json")" "$t1"
expect "growth: prevTime" "$(echo "$out" | jq -r .prevTime)" "$t1"
expect "growth: node_modules grew" "$(echo "$out" | jq -r --arg p "$M/proj/node_modules" '.nodes[] | select(.path == $p) | .deltaKB >= 190000 and .deltaKB <= 210000')" true
expect "growth: .git unchanged" "$(echo "$out" | jq -r --arg p "$M/proj/.git" '.nodes[] | select(.path == $p) | .deltaKB | fabs < 1000')" true
expect "growth: new folder has no delta" "$(echo "$out" | jq -r --arg p "$M/new" '.nodes[] | select(.path == $p) | .deltaKB')" null
expect "growth: cached map keeps deltaKB" "$(DEPLOYS_DISK_MAP_ROOTS="$M" json=1 cli disk map --json | jq -r --arg p "$M/proj/node_modules" '.cached and (.nodes[] | select(.path == $p) | .deltaKB > 0)')" true
expect "growth: printed list" "$(DEPLOYS_DISK_MAP_ROOTS="$M" cli disk map | grep -A3 '^Grew since the last scan:' | grep -c 'node_modules')" 1
rm -rf "$M/new"

# git-repack: a repository with the same objects in 25 packs is packed once; its commits stay.
G="$tmp/code/bloat"; mkdir -p "$G"; git -C "$G" init -q -b main
dd if=/dev/urandom of="$G/blob.bin" bs=1024 count=512 2>/dev/null
git -C "$G" add blob.bin; git -C "$G" -c user.email=t@t -c user.name=t commit -q -m blob
git -C "$G" repack -a -d -q; pk="$(ls "$G/.git/objects/pack/"*.pack)"
for i in $(seq 10 34); do h="$(printf '%040d' "$i")"; cp "$pk" "$G/.git/objects/pack/pack-$h.pack"; cp "${pk%.pack}.idx" "$G/.git/objects/pack/pack-$h.idx"; done
expect "git: many packs before" "$([ "$(ls "$G/.git/objects/pack/"*.pack | wc -l)" -ge 20 ] && echo yes)" yes
out="$(DEPLOYS_GIT_BLOAT_MIN_KB=100 json=1 cli disk clear git-repack --json)"
expect "git-repack plan finds the repo" "$(echo "$out" | jq -r .count)" 1
DEPLOYS_GIT_BLOAT_MIN_KB=100 cli disk clear git-repack --yes >/dev/null 2>&1
expect "git-repack: one pack left" "$(ls "$G/.git/objects/pack/"*.pack | wc -l | tr -d ' ')" 1
expect "git-repack: commit stays" "$(git -C "$G" log --oneline | wc -l | tr -d ' ')" 1

# Old Claude worktrees: unused ones go, with their changes and .env backed up; held or recent ones stay.
O="$tmp/code/oldproj"; mkdir -p "$O"; git -C "$O" init -q -b main
printf '.env\nnode_modules/\n' > "$O/.gitignore"; echo a > "$O/a.txt"; git -C "$O" add -A; git -C "$O" -c user.email=t@t -c user.name=t commit -q -m init
export DEPLOYS_CLAUDE_SESSIONS_DIR="$tmp/sessions"; mkdir -p "$DEPLOYS_CLAUDE_SESSIONS_DIR/x"
old_wt() { git -C "$O" worktree add -q -b "o-$1" "$O/.claude/worktrees/$1" 2>/dev/null; }
age_wt() { find "$O/.claude/worktrees/$1" -mindepth 1 -exec touch -h -t 202001010000 {} +; touch -t 202001010000 "$O/.git/worktrees/$1/HEAD" "$O/.git/worktrees/$1/logs/HEAD"; }
for w in clean dirty held recent big; do old_wt "$w"; done
echo change >> "$O/.claude/worktrees/dirty/a.txt"; echo SECRET=1 > "$O/.claude/worktrees/dirty/.env"
mkdir -p "$O/.claude/worktrees/dirty/pfad mit ü"; echo X=2 > "$O/.claude/worktrees/dirty/pfad mit ü/.env"; ln -s /nonexistent "$O/.claude/worktrees/dirty/.env.link"
fill "$O/.claude/worktrees/big/video" 210000
printf '{"cwd":"%s","isArchived":false}' "$(cd "$O" && pwd -P)/.claude/worktrees/held" > "$DEPLOYS_CLAUDE_SESSIONS_DIR/x/local_1.json"
for w in clean dirty held recent big; do age_wt "$w"; done
RP="$HOME/.claude/projects/$(printf '%s' "$(cd "$O" && pwd -P)/.claude/worktrees/recent" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$RP"; echo '{}' > "$RP/s.jsonl"
cli disk transcript-days 7 >/dev/null
list="$(cli disk old-worktrees)"
expect "old: clean one listed to go" "$(echo "$list" | grep -c '^go-clean .*worktrees/clean$')" 1
expect "old: held by an open session" "$(echo "$list" | grep -c '^keep .*session .*worktrees/held$')" 1
expect "old: recent transcript keeps it" "$(echo "$list" | grep -c '^keep .*recent .*worktrees/recent$')" 1
expect "old: big untracked keeps it" "$(echo "$list" | grep -c '^keep .*big-untracked .*worktrees/big$')" 1
cli disk free --yes >/dev/null 2>&1
expect "old clean worktree removed" "$([ -d "$O/.claude/worktrees/clean" ] && echo kept || echo gone)" gone
expect "old dirty worktree removed" "$([ -d "$O/.claude/worktrees/dirty" ] && echo kept || echo gone)" gone
expect "dirty change kept in a backup ref" "$(git -C "$O" show "refs/deploy-center/backup/oldproj-dirty:a.txt" 2>/dev/null | tail -n 1)" change
expect ".env backed up" "$(cat "$DEPLOYS_CONFIG/disk/backup/oldproj-dirty/.env" 2>/dev/null)" SECRET=1
expect ".env in a path with ü and spaces backed up" "$(cat "$DEPLOYS_CONFIG/disk/backup/oldproj-dirty/pfad mit ü/.env" 2>/dev/null)" X=2
expect "held worktree stays" "$([ -d "$O/.claude/worktrees/held" ] && echo kept)" kept
expect "branches stay" "$(git -C "$O" rev-parse -q --verify o-dirty >/dev/null && echo kept)" kept

# Unused named worktrees (next to the project) go only by click, with the same backups.
git -C "$O" worktree add -q -b o-side "$tmp/code/oldproj-side" 2>/dev/null
echo side >> "$tmp/code/oldproj-side/a.txt"
find "$tmp/code/oldproj-side" -mindepth 1 -maxdepth 1 -exec touch -h -t 202001010000 {} +; touch -t 202001010000 "$O/.git/worktrees/oldproj-side/HEAD" "$O/.git/worktrees/oldproj-side/logs/HEAD"
cli disk free --yes >/dev/null 2>&1
expect "named worktree stays with the button" "$([ -d "$tmp/code/oldproj-side" ] && echo kept)" kept
rm -f "$DEPLOYS_CONFIG/disk/report.json"
json=1 cli disk clear worktrees-idle --json >/dev/null 2>&1; cli disk clear git-repack >/dev/null 2>&1
expect "disk clear: an id with its own list builds no full report" "$([ -e "$DEPLOYS_CONFIG/disk/report.json" ] && echo built || echo none)" none
expect "named worktree listed" "$(json=1 cli disk clear worktrees-idle --json | jq -r .count)" 1
# A size that cannot be measured (du hangs) is {kb:0, sizeUnknown:true}, not a jq error.
mkdir -p "$tmp/slowdu"; printf '#!/bin/bash\nexec sleep 30\n' > "$tmp/slowdu/du"; chmod +x "$tmp/slowdu/du"
expect "disk clear --json: unknown size keeps the preview" "$(PATH="$tmp/slowdu:$PATH" DEPLOYS_DISK_TIMEOUT=1 cli disk clear worktrees-idle --json 2>&1 | jq -c '[.deleted, .kb, .sizeUnknown, .count]')" '[false,0,true,1]'
cli disk clear worktrees-idle --yes >/dev/null 2>&1
expect "named worktree removed by click" "$([ -d "$tmp/code/oldproj-side" ] && echo kept || echo gone)" gone
expect "named change backed up" "$(git -C "$O" show "refs/deploy-center/backup/oldproj-oldproj-side:a.txt" 2>/dev/null | tail -n 1)" side
# The backup folder is reserved before anything is copied (two retirements never share it); with nothing to copy it goes again.
expect "no empty backup folder left" "$([ -e "$DEPLOYS_CONFIG/disk/backup/oldproj-oldproj-side" ] && echo left || echo none)" none

# auto-all: the automatic run also retires old worktrees, once a day even with room.
expect "auto-all off by default" "$(cli disk auto-all)" off
cli disk auto-all on >/dev/null
expect "auto-all on" "$(cli disk auto-all)" on
git -C "$O" worktree add -q -b o-auto "$O/.claude/worktrees/auto" 2>/dev/null; age_wt auto
rm -f "$DEPLOYS_CONFIG/disk/last-free"; cli disk free --yes --auto >/dev/null 2>&1
expect "auto-all: old worktree retired by the automatic run" "$([ -d "$O/.claude/worktrees/auto" ] && echo kept || echo gone)" gone
expect "auto-all: the weekly dedupe ran and noted the time" "$([ -s "$DEPLOYS_CONFIG/disk/last-dedupe" ] && echo noted || echo none)" noted
cli disk auto-all off >/dev/null
expect "auto-all off: the automatic run it turned on is off again" "$(cli disk schedule status | head -n 1)" off
cli disk schedule on --yes >/dev/null; cli disk auto-all on >/dev/null; cli disk auto-all off >/dev/null
expect "auto-all off: a schedule turned on by hand stays" "$(cli disk schedule status | head -n 1 | cut -c1-3)" "on:"
cli disk schedule off >/dev/null

# schedule status also says whether the daily run (autoAll) is on and when it last ran.
expect "the automatic run is noted" "$([ -s "$DEPLOYS_CONFIG/disk/last-auto" ] && echo yes)" yes
expect "status: daily run off" "$(cli disk schedule status | sed -n 2p | cut -c1-26)" "daily run (auto-all): off "
cli disk auto-all on >/dev/null; rm -f "$DEPLOYS_CONFIG/disk/last-auto"
expect "status: daily run on, not run yet" "$(cli disk schedule status | sed -n 2p)" "daily run (auto-all): on, has not run yet"
echo 1700000000 > "$DEPLOYS_CONFIG/disk/last-auto"
expect "status: daily run on, last run" "$(TZ=UTC cli disk schedule status | sed -n 2p)" "daily run (auto-all): on, last ran 2023-11-14 22:13"
cli disk auto-all off >/dev/null; rm -f "$DEPLOYS_CONFIG/disk/last-auto"
# Duplicate big files: same content twice (and a hard link, which counts once), same size but other content, a copy
# under Library and node_modules (skipped). Nothing is deleted.
D="$HOME/dupes"; mkdir -p "$D/a" "$D/b" "$HOME/Library/dup" "$D/proj/node_modules"
dd if=/dev/urandom of="$D/a/video.mov" bs=1024 count=2100 2>/dev/null
cp "$D/a/video.mov" "$D/b/video copy.mov"; ln "$D/a/video.mov" "$D/a/hardlink.mov"
cp "$D/a/video.mov" "$HOME/Library/dup/v.mov"; cp "$D/a/video.mov" "$D/proj/node_modules/v.mov"
for p in P.photoslibrary F.fcpbundle T.app V.utm; do mkdir -p "$D/$p"; cp "$D/a/video.mov" "$D/$p/inside.mov"; done
# Same size, same first and last MB, another middle: only the full hash tells them apart.
cp "$D/a/video.mov" "$D/b/other.mov"; printf 'X' | dd of="$D/b/other.mov" bs=1 seek=1075000 conv=notrunc 2>/dev/null
dd if=/dev/zero of="$D/small1" bs=1024 count=100 2>/dev/null; cp "$D/small1" "$D/small2"
out="$(json=1 cli disk dupes --min-mb 2 --json)"
expect "dupes: one group" "$(echo "$out" | jq '.groups | length')" 1
expect "dupes: the two copies, hard link once, not Library or node_modules" "$(echo "$out" | jq -r '.groups[0].paths | map(sub(".*/dupes/"; "")) | join(",")' | tr ',' '\n' | grep -c 'video')" 2
expect "dupes: nothing inside a library, an app or a virtual machine" "$(echo "$out" | jq '[.groups[].paths[] | select(test("inside"))] | length')" 0
expect "dupes: other content left out" "$(echo "$out" | jq '[.groups[].paths[] | select(test("other"))] | length')" 0
expect "dupes: wasted is one copy" "$(echo "$out" | jq '.wastedKB == .groups[0].kb and .wastedKB >= 2100')" true
expect "dupes: small files left out" "$(echo "$out" | jq '[.groups[].paths[] | select(test("small"))] | length')" 0
expect "dupes: text names APFS clones" "$(cli disk dupes --min-mb 2 | grep -c 'APFS clones')" 1
expect "dupes: a search that ran out of time says so" "$(disk_dupes_cut="$(ls "$DEPLOYS_CONFIG"/disk/*dupes*.json | head -n 1)"; cp "$disk_dupes_cut" "$tmp/dupes.keep"; jq -c '.timedOut = true' "$tmp/dupes.keep" > "$disk_dupes_cut"; cli disk dupes --min-mb 2 | grep -c 'ran out of time'; cp "$tmp/dupes.keep" "$disk_dupes_cut")" 1
expect "dupes: second run from the cache" "$(json=1 cli disk dupes --min-mb 2 --json | jq .cached)" true
c="$DEPLOYS_CONFIG/disk/dupes.json"; jq -c 'del(.v)' "$c" > "$c.old" && mv "$c.old" "$c"
expect "dupes: a cache of the older search is not used" "$(json=1 cli disk dupes --min-mb 2 --json | jq .cached)" false
# --clone: on another system it says so; on a Mac without --yes it only lists, and nothing changes.
expect "dupes --clone: needs APFS clones off the Mac" "$(DEPLOYS_DISK_DEDUPE_OS=Linux cli disk dupes --min-mb 2 --clone --yes)" "Sharing identical files needs APFS clones (macOS)."
out="$(DEPLOYS_DISK_DEDUPE_OS=Darwin cli disk dupes --min-mb 2 --clone)"
expect "dupes --clone: without --yes, one copy would be cloned from the first" "$(echo "$out" | grep -c '^would clone  .*video.*  from  .*video')" 1
expect "dupes --clone: without --yes, nothing changed" "$(echo "$out" | tail -n 1)" "1 extra copies could share their blocks. Nothing was changed; add --yes."
expect "dupes --clone: the usage names --clone and --yes" "$(cli disk dupes --bogus 2>&1 | grep -c -- '--clone \[--yes\]')" 1
rm -f "$D/b/video copy.mov"
expect "dupes: a copy gone drops the group from the cache" "$(json=1 cli disk dupes --min-mb 2 --json | jq '.groups | length')" 0
expect "dupes: nothing deleted" "$([ -f "$D/a/video.mov" ] && [ -f "$HOME/Library/dup/v.mov" ] && echo kept)" kept
expect "dupes: --min-mb 0 refused" "$(cli disk dupes --min-mb 0 >/dev/null 2>&1 && echo ran || echo refused)" refused
rm -rf "$D" "$HOME/Library/dup"


# History: the tick records the free space at most once an hour, keeps 90 days; `disk history` gives the trend.
H="$tmp/hcfg"; mkdir -p "$H/disk"; echo '{"time":9999999999}' > "$H/disk/report.json"
htick() { DEPLOYS_CONFIG="$H" DEPLOYS_DISK_NOW="$1" DEPLOYS_DISK_FREE_KB="$2" cli disk tick; }
hist() { DEPLOYS_CONFIG="$H" DEPLOYS_DISK_NOW="$1" cli disk history "${@:2}"; }
expect "history: none yet" "$(hist 1000000 | head -n 1 | cut -c1-15)" "No history yet:"
t0=1000000; d=86400
htick "$t0" 104857600
htick $(( t0 + 1200 )) 104000000
expect "history: at most one point an hour" "$(wc -l < "$H/disk/history.jsonl" | tr -d ' ')" 1
# 2 GB less every day for 8 days, one tick a day.
for i in 1 2 3 4 5 6 7 8; do htick $(( t0 + i * d )) $(( 104857600 - i * 2097152 )); done
expect "history: one point per tick an hour apart" "$(wc -l < "$H/disk/history.jsonl" | tr -d ' ')" 9
now=$(( t0 + 8 * d ))
expect "history: GB per day" "$(json=1 hist "$now" --json | jq -c .gbPerDay)" -2
expect "history: days until full" "$(json=1 hist "$now" --json | jq -c .daysUntilFull)" 42
expect "history: text says when full" "$(hist "$now" | grep -c 'Full in about 42 days')" 1
# A big jump up is a cleanup: the trend stays.
htick $(( now + d )) 419430400
expect "history: more free than a week ago: no forecast, the trend stays" "$(json=1 hist $(( now + d )) --json | jq -c '[.gbPerDay, .daysUntilFull]')" "[-2,null]"
# 90 days later the old points are gone.
htick $(( t0 + 100 * d )) 50000000
expect "history: 90 days kept" "$(jq -s "map(select(.time < $(( t0 + 10 * d )))) | length" "$H/disk/history.jsonl")" 0
expect "history: too little data, no trend" "$(json=1 hist $(( t0 + 100 * d )) --json | jq -c '[.gbPerDay, .daysUntilFull, .freeKB]')" '[null,null,50000000]'
expect "history: reset" "$(hist $(( t0 + 100 * d )) reset | cut -c1-21)" "History started again"
expect "history: reset keeps the old points, starts empty" "$([ -s "$H/disk/history.jsonl.bak" ] && [ ! -e "$H/disk/history.jsonl" ] && echo yes)" yes
expect "history: reset twice is fine" "$(hist 1 reset | cut -c1-15)" "No history yet,"
out="$(json=1 cli disk free --dry-run --yes --top 1 --json)"
expect "free --dry-run wins over --yes; --top 1" "$(echo "$out" | jq -c '[.deleted, (.steps | length), (.estimateKB >= .steps[0].kb)]')" "[false,1,true]"
expect "free --top with --yes refused" "$(cli disk free --yes --top 3 >/dev/null 2>&1 && echo ran || echo refused)" refused
# A cleanup in between (+20 GB) does not hide that the disk fills by 1 GB a day.
J="$tmp/jump"; mkdir -p "$J/disk"; : > "$J/disk/history.jsonl"
for i in 0 1 2 3 4 5 6; do kb=$(( (50 - i) * 1048576 )); [ "$i" -lt 5 ] || kb=$(( kb + 20 * 1048576 )); printf '{"time":%s,"freeKB":%s}\n' $(( 2000000 + i * 86400 )) "$kb" >> "$J/disk/history.jsonl"; done
expect "history: a cleanup jump is left out of the trend" "$(DEPLOYS_CONFIG="$J" DEPLOYS_DISK_NOW=$(( 2000000 + 6 * 86400 )) cli disk history --json | jq -c '[.gbPerDay, .daysUntilFull]')" "[-1,null]"
# Free space growing by 1 GB a day: no days until full.
G="$tmp/grow"; mkdir -p "$G/disk"; for i in 0 1 2 3; do printf '{"time":%s,"freeKB":%s}\n' $(( 2000000 + i * 86400 )) $(( (50 + i) * 1048576 )); done > "$G/disk/history.jsonl"
expect "history: growing gives null" "$(DEPLOYS_CONFIG="$G" DEPLOYS_DISK_NOW=$(( 2000000 + 3 * 86400 )) cli disk history --json | jq -c '[.gbPerDay, .daysUntilFull]')" "[1,null]"
# Own leftovers: old deploys-prs temp folders, old Node compile cache entries, stale scan mirrors.
mkdir -p "$TMPDIR/deploys-prs.old1/wt" "$TMPDIR/deploys-prs.new1" "$TMPDIR/node-compile-cache/v1" "$TMPDIR/node-compile-cache/v2"
touch -t 202001010000 "$TMPDIR/deploys-prs.old1" "$TMPDIR/node-compile-cache/v1"
SM="$DEPLOYS_CONFIG/scan/repos"; mkdir -p "$SM/old-repo/.git" "$SM/new-repo/.git"
touch -t 202001010000 "$SM/old-repo/.git/HEAD"; touch "$SM/new-repo/.git/HEAD"
cli disk free --yes >/dev/null 2>&1
expect "own temp: old folder gone" "$([ -d "$TMPDIR/deploys-prs.old1" ] && echo kept || echo gone)" gone
expect "own temp: new folder stays" "$([ -d "$TMPDIR/deploys-prs.new1" ] && echo kept)" kept
expect "node cache: old entry gone" "$([ -d "$TMPDIR/node-compile-cache/v1" ] && echo kept || echo gone)" gone
expect "node cache: fresh entry stays" "$([ -d "$TMPDIR/node-compile-cache/v2" ] && echo kept)" kept
expect "scan mirror: stale one gone" "$([ -d "$SM/old-repo" ] && echo kept || echo gone)" gone
expect "scan mirror: fresh one stays" "$([ -d "$SM/new-repo" ] && echo kept)" kept
# Full in fewer than 7 days: one notification, at most once a day.
H="$tmp/hcfg2"; mkdir -p "$H/disk"; echo '{"time":9999999999}' > "$H/disk/report.json"; : > "$calls"
for i in 0 1 2; do LC_ALL=en_US.UTF-8 htick $(( t0 + i * d )) $(( 20971520 - i * 4194304 )); done
expect "full soon: a notification" "$(grep -c '^notify Disk full soon Full in about 3 days' "$calls")" 1
n_warn="$(grep -c '^notify Disk full soon' "$calls")"
LC_ALL=en_US.UTF-8 htick $(( t0 + 2 * d + 3600 )) 12000000
expect "full soon: not again the same day" "$(grep -c '^notify Disk full soon' "$calls")" "$n_warn"
LC_ALL=de_DE.UTF-8 htick $(( t0 + 3 * d + 7200 )) 8000000
expect "full soon: next day again, in German" "$(grep -c '^notify Speicher bald voll Voll in etwa' "$calls")" 1

# Simulators: test devices go with disk free, not while xcodebuild runs. Runtimes: all but the newest per platform go
# by click; one that comes with Xcode (not deletable) stays but still counts as the newest.
mkdir -p "$HOME/Library/Developer/XCTestDevices/ABC"; : > "$calls"
cat > "$tmp/runtimes.json" <<'J'
{"A1":{"identifier":"A1","platformIdentifier":"com.apple.platform.iphonesimulator","version":"17.5","sizeBytes":8589934592,"deletable":true},
 "A2":{"identifier":"A2","platformIdentifier":"com.apple.platform.iphonesimulator","version":"18.2","sizeBytes":9663676416,"deletable":true},
 "A3":{"identifier":"A3","platformIdentifier":"com.apple.platform.iphonesimulator","version":"17.10","sizeBytes":1073741824,"deletable":true},
 "W1":{"identifier":"W1","platformIdentifier":"com.apple.platform.watchsimulator","version":"10.5","sizeBytes":4294967296,"deletable":false},
 "W2":{"identifier":"W2","platformIdentifier":"com.apple.platform.watchsimulator","version":"11.0","sizeBytes":4294967296,"deletable":false},
 "V1":{"identifier":"V1","platformIdentifier":"com.apple.platform.xrsimulator","version":"2.0","sizeBytes":4294967296,"deletable":true}}
J
printf '#!/bin/bash\necho "xcrun $*" >> "%s"\n[ "$*" = "simctl runtime list -j" ] && cat "%s"\nexit 0\n' "$calls" "$tmp/runtimes.json" > "$tmp/bin/xcrun"
cli disk free --yes >/dev/null 2>&1
expect "simulators: test devices deleted" "$(grep -c '^xcrun simctl --set testing delete all$' "$calls")" 1
# xcodebuild early in a long list: a piped grep -q would stop reading and ps would die of SIGPIPE (pipefail).
printf '#!/bin/bash\necho "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild test"\necho /Applications/Xcode.app/Contents/MacOS/Xcode\nseq 1 300000\n' > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"; : > "$calls"
fill "$HOME/Library/Developer/Xcode/DerivedData/Busy-x" 400; touch -t 202001010000 "$HOME/Library/Developer/Xcode/DerivedData/Busy-x/blob" "$HOME/Library/Developer/Xcode/DerivedData/Busy-x"
cli disk free --yes >/dev/null 2>&1
expect "simulators: not while xcodebuild runs" "$(grep -c 'set testing' "$calls") $(grep -c '^xcrun simctl delete unavailable$' "$calls")" "0 1"
expect "DerivedData: left alone while Xcode runs" "$([ -d "$HOME/Library/Developer/Xcode/DerivedData/Busy-x" ] && echo kept || echo gone)" kept
plan="$(json=1 cli disk clear sim-runtimes --json)"
expect "sim-runtimes: plan lists the older iOS ones" "$(echo "$plan" | jq -r '[.items[].id] | sort | join(",")') $(echo "$plan" | jq .kb)" "A1,A3 9437184"
expect "sim-runtimes: plan deletes nothing" "$(grep -c 'runtime delete' "$calls")" 0
expect "sim-runtimes: refused while xcodebuild runs" "$(cli disk clear sim-runtimes --yes >/dev/null 2>&1 && echo ran || echo refused) $(grep -c 'runtime delete' "$calls")" "refused 0"
# (a ps that shows nothing: a real xcodebuild on this Mac would refuse the delete)
printf '#!/bin/bash\n' > "$tmp/bin/ps"
res="$(json=1 cli disk clear sim-runtimes --yes --json)"
expect "sim-runtimes: deleted A1 and A3 only" "$(grep '^xcrun simctl runtime delete' "$calls" | awk '{print $NF}' | sort | tr '\n' ' ')" "A1 A3 "
expect "sim-runtimes: result" "$(echo "$res" | jq -c '{deleted, ok}')" '{"deleted":true,"ok":true}'
printf '#!/bin/bash\necho "xcrun $*" >> "%s"\n' "$calls" > "$tmp/bin/xcrun"

# Local Time Machine snapshots: only com.apple.TimeMachine.*, one by one, by click; update snapshots stay; never sudo.
: > "$calls"
cat > "$tmp/bin/tmutil" <<TM
#!/bin/bash
echo "tmutil \$*" >> "$calls"
case "\$1" in
  listlocalsnapshots) printf 'Snapshots for disk /:\ncom.apple.TimeMachine.2026-01-02-030405.local\ncom.apple.os.update-ABC123\ncom.apple.TimeMachine.2026-01-03-040506.local\n' ;;
  deletelocalsnapshots) [ "\$2" != 2026-01-03-040506 ] ;;
esac
TM
chmod +x "$tmp/bin/tmutil"
plan="$(json=1 cli disk clear tm-snapshots --json)"
expect "tm-snapshots: plan lists the Time Machine ones only" "$(echo "$plan" | jq -c '{deleted, count, ids:[.items[].id]}')" '{"deleted":false,"count":2,"ids":["2026-01-02-030405","2026-01-03-040506"]}'
expect "tm-snapshots: plan deletes nothing" "$(grep -c deletelocalsnapshots "$calls")" 0
expect "tm-snapshots: never by disk free" "$(cli disk free --yes >/dev/null 2>&1; grep -c deletelocalsnapshots "$calls")" 0
res="$(cli disk clear tm-snapshots --yes --json 2>/dev/null)"
expect "tm-snapshots: each date by itself, no sudo, the update snapshot stays" "$(grep '^tmutil deletelocalsnapshots' "$calls" | awk '{print $NF}' | tr '\n' ' ')" "2026-01-02-030405 2026-01-03-040506 "
expect "tm-snapshots: a refused delete is a failed run" "$(echo "$res" | jq -c '{deleted, ok}')" '{"deleted":true,"ok":false}'
rm -f "$tmp/bin/tmutil"

# Docker volumes: only by click, the plan says the data is lost, the run is `docker volume prune -f`.
: > "$calls"
plan="$(json=1 cli disk clear docker-volumes --json)"
# The plan is what prune removes: the anonymous volume and its own size, not the named one (prune keeps it).
expect "docker-volumes: plan" "$(echo "$plan" | jq -c '{deleted, count, kb}')" '{"deleted":false,"count":1,"kb":102400}'
expect "docker-volumes: the plan warns of data loss" "$(cli disk clear docker-volumes | grep -c 'cannot be undone')" 1
expect "docker-volumes: no prune without --yes" "$(grep -c 'prune' "$calls")" 0
cli disk free --yes >/dev/null 2>&1
expect "docker-volumes: never by disk free" "$(grep -c 'volume prune' "$calls")" 0
cli disk clear docker-volumes --yes >/dev/null 2>&1
expect "docker-volumes: docker volume prune -f, anonymous ones only" "$(grep -c '^docker volume prune -f --filter label=com.docker.volume.anonymous$' "$calls")" 1

# dedupe: identical files in node_modules and worktrees become APFS clones (macOS only).
D="$tmp/dd"; mkdir -p "$D/a/node_modules/x" "$D/b/node_modules/x" "$D/c/.claude/worktrees/w/lib" "$D/a/src"
printf '{"roots":["%s"]}' "$D" > "$DEPLOYS_CONFIG/clean.json"
head -c 200000 /dev/urandom > "$D/a/node_modules/x/big.js"
cp "$D/a/node_modules/x/big.js" "$D/b/node_modules/x/big.js"; cp "$D/a/node_modules/x/big.js" "$D/c/.claude/worktrees/w/lib/big.js"
cp "$D/a/node_modules/x/big.js" "$D/a/src/big.js"                       # outside node_modules and worktrees: stays
head -c 1000 /dev/urandom > "$D/a/node_modules/x/small.js"; cp "$D/a/node_modules/x/small.js" "$D/b/node_modules/x/small.js"   # under 64 KB
head -c 100000 /dev/urandom > "$D/a/node_modules/x/linked.js"; ln "$D/a/node_modules/x/linked.js" "$D/b/node_modules/x/linked.js"   # hard link
chmod 600 "$D/b/node_modules/x/big.js"; touch -t 202001020304 "$D/b/node_modules/x/big.js"
if [ "$(uname -s)" = Darwin ]; then
  head -c 150000 /dev/urandom > "$D/a/node_modules/x/cloned.js"; cp -c "$D/a/node_modules/x/cloned.js" "$D/b/node_modules/x/cloned.js"   # shares already
  plan="$(json=1 cli disk clear dedupe --json)"
  expect "dedupe: plan counts the two extra copies" "$(echo "$plan" | jq -c '{deleted, count, supported}')" '{"deleted":false,"count":2,"supported":true}'
  expect "dedupe: plan reports the KB saved" "$(echo "$plan" | jq '.kb >= 390')" true
  ino="$(ls -i "$D/b/node_modules/x/big.js" | awk '{print $1}')"
  expect "dedupe: the plan changes nothing" "$(ls -i "$D/b/node_modules/x/big.js" | awk '{print $1}')" "$ino"
  res="$(json=1 cli disk clear dedupe --yes --json)"
  expect "dedupe: result" "$(echo "$res" | jq -c '{deleted, ok, count}')" '{"deleted":true,"ok":true,"count":2}'
  expect "dedupe: same content" "$(cmp -s "$D/a/node_modules/x/big.js" "$D/b/node_modules/x/big.js" && cmp -s "$D/a/node_modules/x/big.js" "$D/c/.claude/worktrees/w/lib/big.js" && echo same)" same
  expect "dedupe: the file was replaced" "$([ "$(ls -i "$D/b/node_modules/x/big.js" | awk '{print $1}')" != "$ino" ] && echo yes)" yes
  expect "dedupe: mode and mtime kept" "$(stat -f '%Lp %Sm' -t '%Y%m%d%H%M' "$D/b/node_modules/x/big.js")" "600 202001020304"
  expect "dedupe: a hard link stays a hard link" "$(stat -f '%l' "$D/a/node_modules/x/linked.js")" 2
  expect "dedupe: no temp file left" "$(find "$D" -name '.dc-dedupe.*' | wc -l | tr -d ' ')" 0
  expect "dedupe: nothing left to share" "$(json=1 cli disk clear dedupe --refresh --json | jq .count)" 0
else
  plan="$(json=1 cli disk clear dedupe --json)"
  expect "dedupe: not on this system" "$(echo "$plan" | jq -c '{supported, count}')" '{"supported":false,"count":0}'
  cli disk clear dedupe --yes >/dev/null 2>&1
  expect "dedupe: --yes changes nothing here" "$(cli disk clear dedupe --yes | grep -c 'needs APFS clones') $(find "$D" -name '.dc-dedupe.*' | wc -l | tr -d ' ')" "1 0"
  # The search itself works anywhere: the plan of a pretended Mac finds the two copies (cp -c is never run).
  expect "dedupe: the search finds the copies" "$(DEPLOYS_DISK_DEDUPE_OS=Darwin json=1 cli disk clear dedupe --refresh --json | jq -c '{count, kb}')" '{"count":2,"kb":392}'
fi

# hf-old: revisions in the Hugging Face hub cache that no ref names go; the current one stays.
H="$HOME/.cache/huggingface/hub/models--acme--tiny-model"
mkdir -p "$H/refs" "$H/blobs" "$H/snapshots/aaa1111/sub" "$H/snapshots/bbb2222"
echo bbb2222 > "$H/refs/main"
dd if=/dev/zero of="$H/blobs/b-old" bs=1024 count=300 2>/dev/null; dd if=/dev/zero of="$H/blobs/b-new" bs=1024 count=100 2>/dev/null
echo shared > "$H/blobs/b-shared"
ln -s ../../../blobs/b-old "$H/snapshots/aaa1111/sub/weights.bin"; ln -s ../../blobs/b-shared "$H/snapshots/aaa1111/config.json"
ln -s ../../blobs/b-new "$H/snapshots/bbb2222/weights.bin"; ln -s ../../blobs/b-shared "$H/snapshots/bbb2222/config.json"
N="$HOME/.cache/huggingface/hub/datasets--acme--norefs"   # no refs: the newest snapshot stays
mkdir -p "$N/blobs" "$N/snapshots/c1" "$N/snapshots/c2"
echo x > "$N/blobs/x1"; echo y > "$N/blobs/x2"; ln -s ../../blobs/x1 "$N/snapshots/c1/f"; ln -s ../../blobs/x2 "$N/snapshots/c2/f"
touch -t 202001010000 "$N/snapshots/c1"
P="$HOME/.cache/huggingface/hub/models--acme--loading"   # a download in progress: left alone
mkdir -p "$P/refs" "$P/blobs" "$P/snapshots/d1" "$P/snapshots/d2"; echo d2 > "$P/refs/main"; echo z > "$P/blobs/z.incomplete"
plan="$(json=1 cli disk clear hf-old --json)"
expect "hf-old: plan lists the models" "$(echo "$plan" | jq -r '[.items[].name] | join(",")')" "acme/tiny-model (model),acme/norefs (dataset)"
expect "hf-old: plan counts the old blob" "$(echo "$plan" | jq '.items[0].kb >= 300 and .items[0].kb < 400')" true
expect "hf-old: the plan deletes nothing" "$(ls "$H/blobs" | wc -l | tr -d ' ')" 3
expect "hf-old: text plan" "$(cli disk clear hf-old | grep -c 'acme/tiny-model')" 1
res="$(json=1 cli disk clear hf-old --yes --json)"
expect "hf-old: result" "$(echo "$res" | jq -c '{deleted, ok}')" '{"deleted":true,"ok":true}'
expect "hf-old: old revision and its blob gone, current one stays" "$(ls "$H/snapshots" | tr '\n' ' ')$(ls "$H/blobs" | tr '\n' ' ')" "bbb2222 b-new b-shared "
expect "hf-old: the current revision still resolves" "$(cat "$H/snapshots/bbb2222/config.json")" shared
expect "hf-old: without refs the newest stays" "$(ls "$N/snapshots" | tr '\n' ' ')$(ls "$N/blobs" | tr '\n' ' ')" "c2 x2 "
expect "hf-old: a download in progress is left alone" "$(ls "$P/snapshots" | tr '\n' ' ')" "d1 d2 "
expect "hf-old: nothing left" "$(json=1 cli disk clear hf-old --json | jq .count)" 0
# compress: idle projects get transparent APFS compression (macOS only).
C="$tmp/cc"; P="$C/idle"; Q="$C/busy"
for r in "$P" "$Q"; do mkdir -p "$r/src" "$r/media"; git -C "$r" init -q -b main; git -C "$r" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init; done
printf '{"roots":["%s"]}' "$C" > "$DEPLOYS_CONFIG/clean.json"
for i in $(seq 1 3000); do echo "line $i of a made-up file that compresses well"; done > "$P/src/data.txt"
cp "$P/src/data.txt" "$P/src/held.txt"; cp "$P/src/data.txt" "$P/media/clip.mp4"; cp "$P/src/data.txt" "$Q/src/data.txt"
mkdir -p "$P/.git/objects/pack"; cp "$P/src/data.txt" "$P/.git/objects/pack/pack-x.pack"
echo small > "$P/src/small.txt"; chmod 600 "$P/src/data.txt"
find "$P" -exec touch -t 202001020304 {} +   # untouched for years; $Q is fresh
ncomp() { local f n=0; for f in "$@"; do [ $(( $(stat -f %f "$f") & 32 )) = 0 ] || n=$(( n + 1 )); done; echo "$n"; }   # UF_COMPRESSED
if [ "$(uname -s)" = Darwin ]; then
  mv "$tmp/bin/lsof" "$tmp/lsof.fake"   # the real lsof sees the held file
  (exec 3<"$P/src/held.txt"; sleep 60) & holder=$!
  plan="$(json=1 cli disk clear compress --json)"
  expect "compress: plan counts the idle project's file only" "$(echo "$plan" | jq -c '{deleted, count, supported, estimated}')" '{"deleted":false,"count":1,"supported":true,"estimated":true}'
  expect "compress: plan estimates savings from a sample" "$(echo "$plan" | jq '.kb > 0 and .savedPercent > 10')" true
  expect "compress: the plan changes nothing" "$(ncomp "$P/src/data.txt")" 0
  res="$(json=1 cli disk clear compress --yes --json)"
  expect "compress: result" "$(echo "$res" | jq -c '{deleted, ok, count}')" '{"deleted":true,"ok":true,"count":1}'
  expect "compress: the file is compressed" "$(ncomp "$P/src/data.txt")" 1
  expect "compress: same content" "$(cmp -s "$P/src/data.txt" "$Q/src/data.txt" && echo same)" same
  expect "compress: mode and mtime kept" "$(stat -f '%Lp %Sm' -t '%Y%m%d%H%M' "$P/src/data.txt")" "600 202001020304"
  expect "compress: open, media, pack files and fresh projects stay" "$(ncomp "$P/src/held.txt" "$P/media/clip.mp4" "$P/.git/objects/pack/pack-x.pack" "$Q/src/data.txt")" 0
  expect "compress: no temp file left" "$(find "$C" -name '.dc-compress.*' | wc -l | tr -d ' ')" 0
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; mv "$tmp/lsof.fake" "$tmp/bin/lsof"
  expect "compress: nothing left but the once-open file" "$(json=1 cli disk clear compress --refresh --json | jq .count)" 1
else
  expect "compress: not on this system" "$(json=1 cli disk clear compress --json | jq -c '{supported, count}')" '{"supported":false,"count":0}'
  expect "compress: --yes changes nothing here" "$(cli disk clear compress --yes | grep -c 'needs APFS')" 1
  # The search works anywhere: a pretended Mac finds the idle project's two text files (no ditto here: no estimate).
  expect "compress: the search finds the idle files" "$(DEPLOYS_DISK_COMPRESS_OS=Darwin json=1 cli disk clear compress --refresh --json | jq -c '{count, filesKB}')" '{"count":2,"filesKB":286}'
fi

# archive-projects: idle checkouts whose every commit is pushed go, with .env kept; restore brings one back.
A="$tmp/aa"; mkdir -p "$A/remotes" "$A/code"
printf '{"roots":["%s"]}' "$A/code" > "$DEPLOYS_CONFIG/clean.json"
for p in ok unpushed stash dirty wt fresh noremote sub fork; do
  git init -q --bare "$A/remotes/$p.git"
  git -C "$A/code" clone -q "$A/remotes/$p.git" "$p" 2>/dev/null
  printf '.env\nnode_modules/\n' > "$A/code/$p/.gitignore"; echo "x" > "$A/code/$p/app.js"
  git -C "$A/code/$p" add -A; git -C "$A/code/$p" -c user.email=t@t -c user.name=t commit -q -m init
  git -C "$A/code/$p" push -q origin HEAD 2>/dev/null
done
echo "SECRET=made-up" > "$A/code/ok/.env"; mkdir -p "$A/code/ok/node_modules/x"; echo y > "$A/code/ok/node_modules/x/i.js"
git -C "$A/code/unpushed" -c user.email=t@t -c user.name=t commit -q --allow-empty -m local
echo z >> "$A/code/stash/app.js"; git -C "$A/code/stash" stash -q
echo z >> "$A/code/dirty/app.js"
git -C "$A/code/wt" worktree add -q "$A/wt-other" -b other 2>/dev/null
git -C "$A/code/noremote" remote remove origin
# A submodule keeps its commits in .git/modules; a commit pushed only to a second remote is not on the recorded one.
git -C "$A/code/sub" -c protocol.file.allow=always submodule add -q "$A/remotes/ok.git" lib 2>/dev/null
git -C "$A/code/sub" -c user.email=t@t -c user.name=t commit -q -m sub; git -C "$A/code/sub" push -q origin HEAD 2>/dev/null
git init -q --bare "$A/remotes/fork-2.git"; git -C "$A/code/fork" remote add mine "$A/remotes/fork-2.git"
git -C "$A/code/fork" -c user.email=t@t -c user.name=t commit -q --allow-empty -m mine; git -C "$A/code/fork" push -q mine HEAD:refs/heads/x 2>/dev/null
for p in ok unpushed stash dirty wt noremote sub fork; do find "$A/code/$p" -exec touch -t 202001020304 {} +; done
plan="$(json=1 cli disk clear archive-projects --json)"
expect "archive: only the pushed, clean, idle project" "$(echo "$plan" | jq -c '[.items[].path | split("/") | last]')" '["ok"]'
expect "archive: the plan deletes nothing" "$([ -d "$A/code/ok" ] && echo kept)" kept
res="$(json=1 cli disk clear archive-projects --yes --json)"
expect "archive: result" "$(echo "$res" | jq -c '{deleted, ok, count}')" '{"deleted":true,"ok":true,"count":1}'
expect "archive: the folder is gone, the others stay" "$([ -d "$A/code/ok" ] && echo kept || echo gone) $(ls "$A/code" | tr '\n' ' ')" "gone dirty fork fresh noremote stash sub unpushed wt "
expect "archive: .env kept, node_modules not" "$(cat "$DEPLOYS_CONFIG/disk/backup/ok/.env") $([ -e "$DEPLOYS_CONFIG/disk/backup/ok/node_modules" ] && echo nm || echo no-nm)" "SECRET=made-up no-nm"
expect "archive: the remote is recorded" "$(jq -r '.[0] | .name + " " + .remote' "$DEPLOYS_CONFIG/disk/archived.json")" "ok $A/remotes/ok.git"
expect "restore: the list" "$(cli disk restore | head -n 1 | awk '{print $1}')" ok
cli disk restore ok >/dev/null 2>&1
expect "restore: cloned back with .env" "$(cat "$A/code/ok/app.js") $(cat "$A/code/ok/.env")" "x SECRET=made-up"
expect "restore: the record is gone" "$(jq length "$DEPLOYS_CONFIG/disk/archived.json")" 0
expect "restore: an unknown name fails" "$(cli disk restore nope >/dev/null 2>&1 && echo ran || echo refused)" refused

# scratchDirs: your own scratch folders go after transcriptDays, unless in use, a live Postgres, a link or git work.
sc="$HOME/.cache"; mkdir -p "$sc/acme-old/sub" "$sc/acme-new" "$sc/acme-busy" "$sc/acme-pg/pgdata" "$sc/acme-git" "$tmp/outside/acme-out"
for d in acme-old acme-busy acme-pg acme-git; do touch "$sc/$d/f"; done; touch "$sc/acme-new/f"
echo "$$" > "$sc/acme-pg/pgdata/postmaster.pid"
ln -s "$tmp/outside/acme-out" "$sc/acme-link"
git -C "$sc/acme-git" init -q && git -C "$sc/acme-git" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x
touch "$sc/acme-git/dirty"
find "$sc"/acme-old "$sc"/acme-busy "$sc"/acme-pg "$sc"/acme-git -exec touch -h -t 202001010000 {} + 2>/dev/null
touch -h -t 202001010000 "$sc/acme-link"
scr() { (CONFIG_DIR="$DEPLOYS_CONFIG"; export DEPLOYS_DISK_PS="node $sc/acme-busy/run.js" DEPLOYS_DISK_LSOF=""; . lib/disk.sh; . lib/diskworktrees.sh; disk_transcript_days() { echo 3; }; disk_scratch_list 2>/dev/null) | sed "s#^$(cd "$HOME" && pwd -P)/##" | sort | tr '\n' ' '; }
echo '{}' > "$DEPLOYS_CONFIG/disk.json"
expect "scratch: nothing without scratchDirs" "$(scr)" ""
echo '{"scratchDirs":["~/.cache/acme-*","'"$tmp"'/outside/*"]}' > "$DEPLOYS_CONFIG/disk.json"
expect "scratch: only the old idle folder" "$(scr)" ".cache/acme-old "
rm -rf "$sc"/acme-* "$tmp/outside"; rm -f "$DEPLOYS_CONFIG/disk.json"
# repo-copies: a second clone of the same origin goes once idle (local-only commits into a verified bundle first);
# the newest-touched copy, a dirty copy and a copy with a stash stay. app-copies: a folder of only .app bundles goes
# to the Trash; one with other files, a running app or a recent change stays.
R="$tmp/rc"; mkdir -p "$R/remotes" "$R/code/old" "$R/apps"
git init -q --bare -b main "$R/remotes/widget.git"
git -C "$R/code" clone -q "$R/remotes/widget.git" widget 2>/dev/null
echo a > "$R/code/widget/a.txt"; printf '.env\n' > "$R/code/widget/.gitignore"
git -C "$R/code/widget" add -A; git -C "$R/code/widget" -c user.email=t@t -c user.name=t commit -q -m init; git -C "$R/code/widget" push -q origin HEAD 2>/dev/null
for c in widget-copy widget-dirty widget-stash; do git -C "$R/code/old" clone -q "$R/remotes/widget.git" "$c" 2>/dev/null; done
git -C "$R/code/old/widget-copy" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "local merge"
git -C "$R/code/old/widget-copy" checkout -q -b side; git -C "$R/code/old/widget-copy" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "side work"
git -C "$R/code/old/widget-copy" checkout -q -
echo "TOKEN=made-up" > "$R/code/old/widget-copy/.env"
echo z >> "$R/code/old/widget-dirty/a.txt"
echo z >> "$R/code/old/widget-stash/a.txt"; git -C "$R/code/old/widget-stash" stash -q
for c in widget-copy widget-dirty widget-stash; do find "$R/code/old/$c" -exec touch -t 202001020304 {} +; done
# The same folder twice through a linked root is no copy of itself.
ln -s "$R/code" "$R/link"
printf '{"roots":["%s","%s"]}' "$R/code" "$R/link" > "$DEPLOYS_CONFIG/clean.json"
plan="$(json=1 cli disk clear repo-copies --json)"
expect "repo-copies: only the clean idle copy, the newest stays" "$(echo "$plan" | jq -c '[.items[] | (.path | split("/") | last) + ">" + (.main | split("/") | last)]')" '["widget-copy>widget"]'
expect "repo-copies: the plan deletes nothing" "$([ -d "$R/code/old/widget-copy" ] && echo kept)" kept
head_main="$(git -C "$R/code/old/widget-copy" rev-parse HEAD)"
res="$(json=1 cli disk clear repo-copies --yes --json)"
expect "repo-copies: result" "$(echo "$res" | jq -c '{deleted, ok, count}')" '{"deleted":true,"ok":true,"count":1}'
expect "repo-copies: the copy goes, main, dirty and stash stay" "$([ -d "$R/code/old/widget-copy" ] && echo kept || echo gone) $(ls "$R/code/old" | tr '\n' ' ')$([ -d "$R/code/widget" ] && echo main)" "gone widget-dirty widget-stash main"
bun="$(jq -r '[.[] | select(.kind == "repo-copy")][0].bundle' "$DEPLOYS_CONFIG/disk/archived.json")"
expect "repo-copies: a verified bundle with both branches" "$(case "$bun" in ("$DEPLOYS_CONFIG"/disk/backup/widget-copy-*.bundle) echo path ;; esac) $(git -C "$R/code/widget" bundle verify -q "$bun" >/dev/null 2>&1 && echo verified) $(git bundle list-heads "$bun" | awk '{print $2}' | sort | tr '\n' ' ')" "path verified refs/heads/main refs/heads/side " 
expect "repo-copies: .env kept" "$(cat "$DEPLOYS_CONFIG/disk/backup/widget-copy/.env" 2>/dev/null)" "TOKEN=made-up"
cli disk restore widget-copy >/dev/null 2>&1
expect "repo-copies: restore brings the local commits back" "$(git -C "$R/code/old/widget-copy" rev-parse HEAD 2>/dev/null) $(git -C "$R/code/old/widget-copy" log -1 --format=%s side 2>/dev/null) $(cat "$R/code/old/widget-copy/.env" 2>/dev/null)" "$head_main side work TOKEN=made-up"
expect "repo-copies: the restored copy is new, so it stays" "$(json=1 cli disk clear repo-copies --json | jq .count)" 0
rm -rf "$R/code/old/widget-copy"
# A submodule keeps work no check or bundle of the clone sees: such a copy stays and says so, a plain one still goes.
for c in widget-sub widget-mods widget-plain; do git -C "$R/code/old" clone -q "$R/remotes/widget.git" "$c" 2>/dev/null; done
git -C "$R/code/old/widget-sub" -c protocol.file.allow=always submodule add -q "$R/remotes/widget.git" vendor 2>/dev/null
git -C "$R/code/old/widget-sub" -c user.email=t@t -c user.name=t commit -q -m "add submodule"
git -C "$R/code/old/widget-sub/vendor" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "only here"
git -C "$R/code/old/widget-sub" add vendor; git -C "$R/code/old/widget-sub" -c user.email=t@t -c user.name=t commit -q -m "move submodule"
mkdir -p "$R/code/old/widget-mods/.git/modules/gone"   # a submodule removed from .gitmodules leaves its repository there
for c in widget-sub widget-mods widget-plain; do find "$R/code/old/$c" -exec touch -t 202001020304 {} +; done
res="$(json=1 cli disk clear repo-copies --yes --json)"
expect "repo-copies: clones with submodules stay, a plain one goes" "$(echo "$res" | jq -c '{ok, count}') $(cd "$R/code/old" && for d in *widget-mods* *widget-plain* *widget-sub*; do [ ! -e "$d" ] || printf '%s ' "$d"; done)" '{"ok":true,"count":1} widget-mods widget-sub '
expect "repo-copies: the plan says why it keeps one" "$(cli disk clear repo-copies 2>&1 | grep -cE '^kept .*/widget-(sub|mods): submodules$')" 2
rm -rf "$R/code/old/widget-sub" "$R/code/old/widget-mods"
expect "repo-copies: bad flag refused" "$(cli disk clear repo-copies --nope >/dev/null 2>&1 && echo ran || echo refused)" refused

mkdir -p "$R/code/OldBuilds/Gadget 1.0.app/Contents/MacOS" "$R/code/OldBuilds/Gadget 1.1.app/Contents/MacOS" "$R/code/mixed/Gadget.app/Contents" "$R/code/running/Tool.app/Contents/MacOS" "$R/code/fresh/Fresh.app/Contents"
fill "$R/code/OldBuilds/Gadget 1.0.app/Contents/MacOS" 64; touch "$R/code/OldBuilds/.DS_Store"; echo notes > "$R/code/mixed/notes.txt"
for d in OldBuilds mixed running; do find "$R/code/$d" -exec touch -t 202001020304 {} +; done
printf '#!/bin/bash\necho "%s/code/running/Tool.app/Contents/MacOS/Tool -psn"\n' "$R" > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"
plan="$(json=1 cli disk clear app-copies --json)"
expect "app-copies: only the idle folder of apps" "$(echo "$plan" | jq -c '[.items[] | (.path | split("/") | last) + ":" + (.apps | join("|"))]')" '["OldBuilds:Gadget 1.0.app|Gadget 1.1.app"]'
DEPLOYS_DISK_APPS="$R/code" json=1 cli disk clear app-copies --json | jq .count > "$tmp/n"
expect "app-copies: never the Applications folder itself" "$(cat "$tmp/n")" 0
res="$(json=1 cli disk clear app-copies --yes --json)"
expect "app-copies: result" "$(echo "$res" | jq -c '{deleted, ok, count}')" '{"deleted":true,"ok":true,"count":1}'
expect "app-copies: moved to the Trash, the others stay" "$([ -d "$HOME/.Trash/OldBuilds/Gadget 1.1.app" ] && echo trash) $(ls "$R/code" | tr '\n' ' ')" "trash fresh mixed old running widget "
calm_ps

# The daily automatic run (autoAll on) takes both.
git -C "$R/code/old" clone -q "$R/remotes/widget.git" widget-auto 2>/dev/null; find "$R/code/old/widget-auto" -exec touch -t 202001020304 {} +
mkdir -p "$R/code/AutoApps/Old.app/Contents"; find "$R/code/AutoApps" -exec touch -t 202001020304 {} +
cli disk auto-all on >/dev/null
rm -f "$DEPLOYS_CONFIG/disk/last-free"; cli disk free --yes --auto >/dev/null 2>&1
expect "auto-all: repo copy and app copies cleared" "$([ -d "$R/code/old/widget-auto" ] && echo kept || echo gone) $([ -d "$HOME/.Trash/AutoApps" ] && echo trash)" "gone trash"
cli disk auto-all off >/dev/null

# lib/diskjunk.sh: installers, app leftovers, Mail downloads, iOS leftovers, Xcode archives, iOS backups, logs, AI models.
old() { find "$@" -exec touch -t 202001010000 {} +; }
pl() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n<dict>\n'; while [ $# -gt 1 ]; do printf '\t<key>%s</key>\n\t<%s>%s</%s>\n' "$1" "${2%%:*}" "${2#*:}" "${2%%:*}"; shift 2; done; printf '</dict>\n</plist>\n'; }
printf '#!/bin/bash\n[ "$1" = info ] && printf "image-path      : %%s\\n" "%s/Desktop/mounted.dmg"\nexit 0\n' "$HOME" > "$tmp/bin/hdiutil"; chmod +x "$tmp/bin/hdiutil"

# installers: older than 14 days, at most 3 levels deep, not mounted; they go to the Trash.
# Spotlight's "date added": old for every file here but "unindexed.dmg", for which it has none.
printf '#!/bin/bash\nfor a in "$@"; do f="$a"; done\ncase "$f" in *unindexed*) printf "(null)" ;; *) printf "2020-01-01 00:00:00 +0000" ;; esac\n' > "$tmp/bin/mdls"; chmod +x "$tmp/bin/mdls"
mkdir -p "$HOME/Downloads/a/b/c" "$HOME/Desktop" "$HOME/Documents"
for f in Downloads/old-tool.dmg Downloads/fresh.dmg Downloads/a/b/deep.pkg Downloads/a/b/c/too-deep.xip Desktop/mounted.dmg Documents/Phone.ipsw Downloads/notes.txt; do echo x > "$HOME/$f"; done
old "$HOME/Downloads/old-tool.dmg" "$HOME/Downloads/a/b/deep.pkg" "$HOME/Downloads/a/b/c/too-deep.xip" "$HOME/Desktop/mounted.dmg" "$HOME/Documents/Phone.ipsw" "$HOME/Downloads/notes.txt"
plan="$(json=1 cli disk clear installers --json)"
tl='~'
expect "installers: plan" "$(echo "$plan" | jq -r '[.items[].name] | sort | join(",")')" "$tl/Documents/Phone.ipsw,$tl/Downloads/a/b/deep.pkg,$tl/Downloads/old-tool.dmg"
echo x > "$HOME/Downloads/unindexed.dmg"; old "$HOME/Downloads/unindexed.dmg"   # arrived now, with a server's old time
expect "installers: without a date added, a file that just arrived stays" "$(json=1 cli disk clear installers --json | jq '[.items[] | select(.name | endswith("unindexed.dmg"))] | length')" 0
rm -f "$HOME/Downloads/unindexed.dmg"
mkdir -p "$HOME/Documents/my-app/dist"; git -C "$HOME/Documents/my-app" init -q; echo x > "$HOME/Documents/my-app/dist/MyApp.dmg"; old "$HOME/Documents/my-app/dist/MyApp.dmg"
expect "installers: a build result in a git checkout is never offered" "$(json=1 cli disk clear installers --json | jq '[.items[] | select(.name | endswith("MyApp.dmg"))] | length')" 0
rm -rf "$HOME/Documents/my-app"
expect "installers: the plan moves nothing" "$([ -f "$HOME/Downloads/old-tool.dmg" ] && echo kept)" kept
mkdir -p "$HOME/.Trash"; echo y > "$HOME/.Trash/old-tool.dmg"
res="$(json=1 cli disk clear installers --yes --json)"
expect "installers: result" "$(echo "$res" | jq -c '{deleted, ok, t:(.trashedKB > 0)}')" '{"deleted":true,"ok":true,"t":true}'
expect "installers: in the Trash, a name taken there gets a number" "$([ -f "$HOME/.Trash/old-tool.dmg 2" ] && [ "$(cat "$HOME/.Trash/old-tool.dmg")" = y ] && [ -f "$HOME/.Trash/deep.pkg" ] && [ -f "$HOME/.Trash/Phone.ipsw" ] && [ ! -e "$HOME/Downloads/old-tool.dmg" ] && echo yes)" yes
expect "installers: fresh, mounted, too deep and other files stay" "$([ -f "$HOME/Downloads/fresh.dmg" ] && [ -f "$HOME/Desktop/mounted.dmg" ] && [ -f "$HOME/Downloads/a/b/c/too-deep.xip" ] && [ -f "$HOME/Downloads/notes.txt" ] && echo yes)" yes
expect "installers: the text says to empty the Trash" "$(echo x > "$HOME/Documents/Again.dmg"; old "$HOME/Documents/Again.dmg"; cli disk clear installers --yes | grep -c 'empty it')" 1

# app-leftovers: ids of apps that are not installed, untouched for 30 days, not in use, not Apple's, not kept.
export DEPLOYS_APP_ROOTS="$tmp/Apps"
mkdir -p "$tmp/Apps/Utilities/Kept.app/Contents"; pl CFBundleIdentifier string:com.acme.Kept > "$tmp/Apps/Utilities/Kept.app/Contents/Info.plist"
LB="$HOME/Library"
fill "$LB/Application Support/com.gone.app" 64; fill "$LB/Application Support/com.acme.kept.helper" 8; fill "$LB/Application Support/com.apple.thing" 8
fill "$LB/Application Support/Some Name" 8; fill "$LB/Caches/com.gone.busy" 8; fill "$LB/Containers/com.spotlit.app" 8
fill "$LB/Application Support/com.gone.keepme" 8; fill "$LB/Group Containers/ABCDE12345.com.gone.group" 8
fill "$LB/Saved Application State/com.gone.app.savedState" 8
fill "$LB/Group Containers/group.is.workflow.shortcuts" 8; fill "$LB/Group Containers/systemgroup.com.apple.x" 8
mkdir -p "$LB/Preferences"; echo p > "$LB/Preferences/com.gone.app.plist"; echo p > "$LB/Preferences/com.acme.Kept.plist"
old "$LB/Application Support" "$LB/Caches/com.gone.busy" "$LB/Containers" "$LB/Group Containers" "$LB/Preferences" "$LB/Saved Application State"
fill "$LB/WebKit/com.gone.fresh" 8
# Command line tools have no app: a known one, and one whose program is on the PATH.
printf '#!/bin/bash\n' > "$tmp/bin/acmectl"; chmod +x "$tmp/bin/acmectl"
fill "$LB/Application Support/com.vercel.cli" 8; fill "$LB/Application Support/dev.tools.acmectl" 8; fill "$LB/Application Support/org.acmectl.data" 8
old "$LB/Application Support/com.vercel.cli" "$LB/Application Support/dev.tools.acmectl" "$LB/Application Support/org.acmectl.data"
printf '#!/bin/bash\necho p1\necho "n%s/Library/Caches/com.gone.busy/blob"\n' "$HOME" > "$tmp/bin/lsof"
printf '#!/bin/bash\ncase "$*" in *com.spotlit*) echo /Volumes/Other/Spot.app ;; esac\n' > "$tmp/bin/mdfind"; chmod +x "$tmp/bin/lsof" "$tmp/bin/mdfind"
jq '.leftoverKeep = ["com.gone.keepme"]' "$DEPLOYS_CONFIG/disk.json" > "$tmp/dj" 2>/dev/null || echo '{"leftoverKeep":["com.gone.keepme"]}' > "$tmp/dj"; mv "$tmp/dj" "$DEPLOYS_CONFIG/disk.json"
plan="$(json=1 cli disk clear app-leftovers --json)"
expect "app-leftovers: plan" "$(echo "$plan" | jq -r '[.items[].name] | sort | join(",")')" "Application Support/com.gone.app,Group Containers/ABCDE12345.com.gone.group,Preferences/com.gone.app.plist,Saved Application State/com.gone.app.savedState"
expect "app-leftovers: no app found, nothing offered" "$(DEPLOYS_APP_ROOTS="$tmp/none" json=1 cli disk clear app-leftovers --json | jq .count)" 0
cli disk clear app-leftovers --yes >/dev/null 2>&1
expect "app-leftovers: in the Trash" "$([ -d "$HOME/.Trash/com.gone.app" ] && [ -f "$HOME/.Trash/com.gone.app.plist" ] && [ ! -e "$LB/Application Support/com.gone.app" ] && echo yes)" yes
expect "app-leftovers: the rest stays" "$(for p in "Application Support/com.acme.kept.helper" "Application Support/com.apple.thing" "Application Support/Some Name" "Caches/com.gone.busy" "Containers/com.spotlit.app" "Application Support/com.gone.keepme" "WebKit/com.gone.fresh" Preferences/com.acme.Kept.plist "Group Containers/group.is.workflow.shortcuts" "Group Containers/systemgroup.com.apple.x" "Application Support/com.vercel.cli" "Application Support/dev.tools.acmectl" "Application Support/org.acmectl.data"; do [ -e "$LB/$p" ] || echo "gone: $p"; done)" ""
# A Spotlight search that fails, or Spotlight switched off, is no proof that an app is gone.
fill "$LB/Application Support/com.gone.later" 8; old "$LB/Application Support/com.gone.later"
offered() { json=1 cli disk clear app-leftovers --json 2>/dev/null | jq '[.items[] | select(.name | endswith("com.gone.later"))] | length'; }
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/mdfind"; expect "app-leftovers: an empty Spotlight answer offers it" "$(offered)" 1
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/mdfind"; expect "app-leftovers: a failed Spotlight search keeps it" "$(offered)" 0
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/mdfind"; printf '#!/bin/bash\necho "Indexing disabled."\n' > "$tmp/bin/mdutil"; chmod +x "$tmp/bin/mdutil"
expect "app-leftovers: Spotlight off keeps it" "$(offered)" 0
rm -rf "$tmp/bin/mdutil" "$LB/Application Support/com.gone.later"
unset DEPLOYS_APP_ROOTS; rm -f "$tmp/bin/mdfind"

# mail-downloads: entries older than 30 days.
MD="$LB/Containers/com.apple.mail/Data/Library/Mail Downloads"
fill "$MD/OLD-1" 32; fill "$MD/NEW-2" 32; old "$MD/OLD-1"
expect "mail-downloads: plan" "$(json=1 cli disk clear mail-downloads --json | jq -r '[.items[].name] | join(",")')" "Mail Downloads/OLD-1"
cli disk clear mail-downloads --yes >/dev/null 2>&1
ls() { return 1; }; export -f ls
expect "mail-downloads: a folder macOS does not show says so" "$(json=1 cli disk clear mail-downloads --json 2>/dev/null | jq -c '[.noAccess, .count]')" '[true,0]'
unset -f ls
expect "mail-downloads: readable, no such key" "$(json=1 cli disk clear mail-downloads --json | jq -c 'has("noAccess")')" false
expect "mail-downloads: old gone, new stays" "$([ ! -e "$MD/OLD-1" ] && [ -d "$MD/NEW-2" ] && echo yes)" yes

# logs: files older than 14 days, per entry of ~/Library/Logs.
fill "$LB/Logs/SomeApp" 16; echo n > "$LB/Logs/SomeApp/new.log"; mkdir -p "$LB/Logs/DiagnosticReports"; echo c > "$LB/Logs/DiagnosticReports/Tool-2020.ips"
old "$LB/Logs/SomeApp/blob" "$LB/Logs/DiagnosticReports/Tool-2020.ips"
expect "logs: plan" "$(json=1 cli disk clear logs --json | jq -r '[.items[].name] | sort | join(",")')" "Logs/DiagnosticReports (1 files),Logs/SomeApp (1 files)"
cli disk clear logs --yes >/dev/null 2>&1
expect "logs: old files gone, new stays" "$([ ! -e "$LB/Logs/SomeApp/blob" ] && [ ! -e "$LB/Logs/DiagnosticReports/Tool-2020.ips" ] && [ -f "$LB/Logs/SomeApp/new.log" ] && echo yes)" yes

# An open file early in a long list still counts (no SIGPIPE read as "not in use").
fill "$LB/Application Support/com.gone.long" 8; old "$LB/Application Support/com.gone.long"
cp "$tmp/bin/lsof" "$tmp/lsof.before-long"
printf '#!/bin/bash\necho p1\necho "n%s/Library/Application Support/com.gone.long/db"\nseq 1 300000 | sed "s|^|n/zzzz/|"\n' "$HOME" > "$tmp/bin/lsof"
expect "app-leftovers: open early in a long list is not offered" "$(json=1 cli disk clear app-leftovers --json | jq '[.items[] | select(.name | endswith("com.gone.long"))] | length')" 0
cp "$tmp/lsof.before-long" "$tmp/bin/lsof"; rm -rf "$LB/Application Support/com.gone.long"
# ios-leftovers: device support but the newest per platform, downloaded updates; xcode-archives older than 90 days.
X="$LB/Developer/Xcode"
fill "$X/iOS DeviceSupport/16.0 (20A1)" 32; fill "$X/iOS DeviceSupport/17.0 (21A1)" 32; fill "$X/watchOS DeviceSupport/10.0" 32
old "$X/iOS DeviceSupport/16.0 (20A1)"
mkdir -p "$LB/iTunes/iPhone Software Updates"; echo u > "$LB/iTunes/iPhone Software Updates/Phone_1.0_Restore.ipsw"
expect "ios-leftovers: plan" "$(json=1 cli disk clear ios-leftovers --json | jq -r '[.items[].name] | sort | join(",")')" "iOS DeviceSupport/16.0 (20A1),~/Library/iTunes/iPhone Software Updates/Phone_1.0_Restore.ipsw"
printf '#!/bin/bash\necho "/Applications/Xcode.app/Contents/MacOS/Xcode"\n' > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"
cli disk clear ios-leftovers --yes >/dev/null 2>&1
expect "ios-leftovers: device support stays while Xcode runs, the update goes" "$([ -d "$X/iOS DeviceSupport/16.0 (20A1)" ] && [ ! -e "$LB/iTunes/iPhone Software Updates/Phone_1.0_Restore.ipsw" ] && echo yes)" yes
calm_ps; cli disk clear ios-leftovers --yes >/dev/null 2>&1
expect "ios-leftovers: the older device support goes, the newest stay" "$([ ! -e "$X/iOS DeviceSupport/16.0 (20A1)" ] && [ -d "$X/iOS DeviceSupport/17.0 (21A1)" ] && [ -d "$X/watchOS DeviceSupport/10.0" ] && echo yes)" yes
fill "$X/Archives/2020-01-01/App 1.xcarchive" 16; fill "$X/Archives/2026-01-01/App 2.xcarchive" 16; old "$X/Archives/2020-01-01/App 1.xcarchive"
expect "xcode-archives: plan" "$(json=1 cli disk clear xcode-archives --json | jq -r '[.items[].name] | join(",")')" "2020-01-01/App 1.xcarchive"
cli disk clear xcode-archives --yes >/dev/null 2>&1
expect "xcode-archives: old one in the Trash, new stays" "$([ -d "$HOME/.Trash/App 1.xcarchive" ] && [ -d "$X/Archives/2026-01-01/App 2.xcarchive" ] && echo yes)" yes

# ios-backups: listed with device and date; only one at a time, with --only, to the Trash.
BK="$LB/Application Support/MobileSync/Backup"
fill "$BK/0000-AAAA" 64; pl "Device Name" "string:Test Phone" "Last Backup Date" "date:2025-01-02T03:04:05Z" "Product Name" "string:iPhone" > "$BK/0000-AAAA/Info.plist"
fill "$BK/0000-BBBB" 32
plan="$(json=1 cli disk clear ios-backups --json)"
expect "ios-backups: plan" "$(echo "$plan" | jq -r '[.items[] | "\(.id)=\(.name)"] | join(",")')" "0000-AAAA=Test Phone, 2025-01-02T03:04:05Z,0000-BBBB=unknown device, date unknown"
expect "ios-backups: --yes alone is refused" "$(cli disk clear ios-backups --yes >/dev/null 2>&1 && echo ran || echo refused)" refused
expect "ios-backups: an unknown or odd folder is refused" "$(cli disk clear ios-backups --yes --only ../0000-AAAA >/dev/null 2>&1 && echo ran || echo refused) $(cli disk clear ios-backups --yes --only nope >/dev/null 2>&1 && echo ran || echo refused)" "refused refused"
res="$(json=1 cli disk clear ios-backups --yes --only 0000-AAAA --json)"
expect "ios-backups: one goes to the Trash" "$(echo "$res" | jq -c '{ok, t:(.trashedKB > 0)}') $([ -d "$HOME/.Trash/0000-AAAA" ] && [ -d "$BK/0000-BBBB" ] && echo yes)" '{"ok":true,"t":true} yes'

# ai-models: shown only, with each tool's command.
mkdir -p "$HOME/.ollama/models/manifests/registry.ollama.ai/library/tiny"
echo '{"config":{"size":1024},"layers":[{"size":2097152},{"size":1024}]}' > "$HOME/.ollama/models/manifests/registry.ollama.ai/library/tiny/latest"
fill "$HOME/.cache/whisper" 16; mv "$HOME/.cache/whisper/blob" "$HOME/.cache/whisper/base.pt"
plan="$(json=1 cli disk clear ai-models --json)"
expect "ai-models: ollama model with its command" "$(echo "$plan" | jq -r '.items[] | select(.tool == "Ollama") | "\(.name) \(.kb) \(.remove)"')" "Ollama tiny:latest 2050 ollama rm tiny:latest"
expect "ai-models: whisper and Hugging Face listed" "$(echo "$plan" | jq -r '[.items[].tool] | map(select(. == "Whisper" or . == "Hugging Face")) | sort | join(",")')" "Hugging Face,Whisper"
expect "map: kinds for models, device support, backups, Mail and logs" "$(bash -c '. lib/diskmap.sh; for p in "$@"; do disk_map_kind "$p"; done' _ /u/.ollama/models /u/.cache/whisper "/u/Library/Developer/Xcode/iOS DeviceSupport" "/u/Library/Application Support/MobileSync/Backup" "/u/Library/Containers/com.apple.mail/Data/Library/Mail Downloads" /u/Library/Logs | tr '\n' ' ')" "models models ios-leftovers ios-backups mail-downloads logs "
expect "ai-models: --yes is refused" "$(cli disk clear ai-models --yes >/dev/null 2>&1 && echo ran || echo refused)" refused

# The daily automatic run takes installers, Mail downloads and logs only when autoAll is on.
echo x > "$HOME/Downloads/auto.dmg"; old "$HOME/Downloads/auto.dmg"
jq '.autoAll = false | .auto = true' "$DEPLOYS_CONFIG/disk.json" > "$tmp/dj" && mv "$tmp/dj" "$DEPLOYS_CONFIG/disk.json"
expect "auto: without autoAll no installers" "$(json=1 cli disk free --auto --json | jq '[.steps[].id] | index("installers")')" null
jq '.autoAll = true' "$DEPLOYS_CONFIG/disk.json" > "$tmp/dj" && mv "$tmp/dj" "$DEPLOYS_CONFIG/disk.json"
expect "auto: with autoAll installers are a step" "$(json=1 cli disk free --auto --json | jq -r '[.steps[].id] | map(select(. == "installers" or . == "logs" or . == "mail-downloads")) | join(",")')" installers
expect "auto: a manual disk free leaves them out" "$(json=1 cli disk free --json | jq '[.steps[].id] | index("installers")')" null
DEPLOYS_DISK_NOW=$(( $(date +%s) + 9999999 )) cli disk free --yes --auto >/dev/null 2>&1
expect "auto: the run moves the old installer to the Trash" "$([ -f "$HOME/.Trash/auto.dmg" ] && [ ! -e "$HOME/Downloads/auto.dmg" ] && echo yes)" yes
rm -f "$tmp/bin/hdiutil"
printf '#!/bin/bash\necho p1\necho "n%s/busy/sock.log"\n' "$TMPDIR" > "$tmp/bin/lsof"; chmod +x "$tmp/bin/lsof"
# dev-caches: the caches build tools make again, a tool skipped while it builds. android-avds: one at a time, to the Trash.
fill "$HOME/.gradle/caches/x" 32; fill "$HOME/.cargo/registry/x" 32; fill "$HOME/go/pkg/mod/x" 32
fill "$HOME/Library/Developer/Xcode/DocumentationCache/x" 32; fill "$HOME/Library/Developer/Xcode/UserData/Previews/x" 32
fill "$HOME/Library/Caches/go-build/x" 32; fill "$HOME/Library/Caches/org.swift.swiftpm/x" 32
printf '#!/bin/bash\n[ "$1 $2" = "env GOMODCACHE" ] && echo "%s/go/pkg/mod"\n[ "$1 $2" = "env GOCACHE" ] && echo "%s/Library/Caches/go-build"\n[ "$1" = clean ] && echo "go $*" >> "%s"\nexit 0\n' "$HOME" "$HOME" "$calls" > "$tmp/bin/go"; chmod +x "$tmp/bin/go"
expect "dev-caches: plan" "$(json=1 cli disk clear dev-caches --json | jq -r '[.items[].id] | join(",")')" "gradle,cargo,go,go-build,xcode-docs,swiftpm,previews"
printf '#!/bin/bash\necho "/opt/homebrew/bin/cargo build"\nseq 1 300000\n' > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"
cli disk clear dev-caches --yes >/dev/null 2>&1
expect "dev-caches: a tool that builds is left alone, the others go" "$([ -d "$HOME/.cargo/registry" ] && [ ! -e "$HOME/.gradle/caches" ] && [ ! -e "$HOME/Library/Developer/Xcode/DocumentationCache" ] && echo yes)" yes
expect "dev-caches: go and simctl clean their own" "$(grep -cE '^(go clean -modcache|go clean -cache|xcrun simctl --set previews delete all)$' "$calls")" 3
expect "dev-caches: the Swift package cache goes" "$([ -e "$HOME/Library/Caches/org.swift.swiftpm" ] && echo kept || echo gone)" gone
fill "$HOME/Library/Caches/org.swift.swiftpm/x" 32
printf '#!/bin/bash\necho "/usr/bin/swift-package resolve"\n' > "$tmp/bin/ps"; cli disk clear dev-caches --yes >/dev/null 2>&1
expect "dev-caches: not while Swift resolves packages" "$([ -d "$HOME/Library/Caches/org.swift.swiftpm" ] && echo kept)" kept
AV="$HOME/.android/avd"; fill "$AV/Pixel.avd" 32; fill "$AV/Tablet.avd" 32; echo x > "$AV/Pixel.ini"
expect "android-avds: plan" "$(json=1 cli disk clear android-avds --json | jq -r '[.items[].name] | join(",")')" "Pixel,Tablet"
expect "android-avds: --yes alone and odd names are refused" "$(cli disk clear android-avds --yes >/dev/null 2>&1 && echo ran || echo refused) $(cli disk clear android-avds --yes --only ../avd >/dev/null 2>&1 && echo ran || echo refused)" "refused refused"
printf '#!/bin/bash\necho "/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64 -avd Pixel"\n' > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"
expect "android-avds: not while an emulator runs" "$(cli disk clear android-avds --yes --only Pixel.avd >/dev/null 2>&1 && echo ran || echo refused) $([ -d "$AV/Pixel.avd" ] && echo kept)" "refused kept"
printf '#!/bin/bash\necho /sbin/launchd\n' > "$tmp/bin/ps"; cli disk clear android-avds --yes --only Pixel.avd >/dev/null 2>&1
expect "android-avds: one goes to the Trash with its .ini" "$([ -d "$HOME/.Trash/Pixel.avd" ] && [ -f "$HOME/.Trash/Pixel.ini" ] && [ -d "$AV/Tablet.avd" ] && echo yes)" yes
expect "map: kinds for developer caches and virtual devices" "$(bash -c '. lib/diskmap.sh; for p in "$@"; do disk_map_kind "$p"; done' _ /u/.gradle/caches /u/go/pkg/mod /u/.android/avd | tr '\n' ' ')" "dev-caches dev-caches android-avds "
rm -f "$tmp/bin/go"; calm_ps

# media-caches: render files, proxies and previews of libraries and catalogs unchanged for 30 days, not while the app runs.
printf '#!/bin/bash\ncase "$*" in *Final*) [ -n "${FAKE_FCP_RUNS:-}" ] ;; *) exit 1 ;; esac\n' > "$tmp/bin/pgrep"; chmod +x "$tmp/bin/pgrep"
M="$HOME/Movies"; L="$HOME/Pictures/Lightroom"
fill "$M/Old.fcpbundle/Event 1/Render Files/High Quality Media" 200
fill "$M/Old.fcpbundle/Event 1/Transcoded Media/Proxy Media" 100
fill "$M/Old.fcpbundle/Event 1/Original Media" 50
fill "$M/New.fcpbundle/Event/Render Files" 64
fill "$HOME/Library/Old2.fcpbundle/Event/Render Files" 64     # inside ~/Library: not searched
fill "$HOME/.hidden/Old3.fcpbundle/Event/Render Files" 64     # hidden folder: not searched
fill "$L/Cat Previews.lrdata" 120; fill "$L/Cat Smart Previews.lrdata" 80; echo cat > "$L/Cat.lrcat"
fill "$L/Open Previews.lrdata" 60; echo cat > "$L/Open.lrcat"; echo lock > "$L/Open.lrcat.lock"   # open in Lightroom
find "$M/Old.fcpbundle" "$L" "$HOME/Library/Old2.fcpbundle" "$HOME/.hidden" -exec touch -t 202001010000 {} +
plan="$(json=1 cli disk clear media-caches --json)"
expect "media-caches: plan lists the old library and catalog" "$(echo "$plan" | jq -r '[.items[].name] | sort | join(",")')" "Cat.lrcat (Lightroom),Old.fcpbundle (Final Cut Pro)"
expect "media-caches: plan sizes" "$(echo "$plan" | jq '[.items[] | select(.name | test("fcp")) | .kb][0] >= 300 and .kb >= 500')" true
expect "media-caches: the plan says it takes time" "$(cli disk clear media-caches | grep -c 'makes them again')" 1
expect "media-caches: nothing while Final Cut Pro runs" "$(FAKE_FCP_RUNS=1 json=1 cli disk clear media-caches --json | jq -r '[.items[].name] | join(",")')" "Cat.lrcat (Lightroom)"
expect "media-caches: the plan deletes nothing" "$([ -d "$M/Old.fcpbundle/Event 1/Render Files" ] && [ -d "$L/Cat Previews.lrdata" ] && echo kept)" kept
res="$(json=1 cli disk clear media-caches --yes --json)"
expect "media-caches: result" "$(echo "$res" | jq -c '{deleted, ok}')" '{"deleted":true,"ok":true}'
expect "media-caches: caches gone, media and catalog stay" "$([ ! -e "$M/Old.fcpbundle/Event 1/Render Files" ] && [ ! -e "$M/Old.fcpbundle/Event 1/Transcoded Media/Proxy Media" ] && [ -d "$M/Old.fcpbundle/Event 1/Original Media" ] && [ ! -e "$L/Cat Previews.lrdata" ] && [ ! -e "$L/Cat Smart Previews.lrdata" ] && [ -f "$L/Cat.lrcat" ] && echo yes)" yes
expect "media-caches: recent, open, hidden and ~/Library ones stay" "$([ -d "$M/New.fcpbundle/Event/Render Files" ] && [ -d "$L/Open Previews.lrdata" ] && [ -d "$HOME/Library/Old2.fcpbundle/Event/Render Files" ] && [ -d "$HOME/.hidden/Old3.fcpbundle/Event/Render Files" ] && echo yes)" yes
# A cache path with a newline is left alone: a list line must never turn into another folder to delete.
fill "$M/Nl.fcpbundle/Event"$'\n'"X/Render Files" 64; fill "$M/Nl.fcpbundle/Event/keep" 8
find "$M/Nl.fcpbundle" -exec touch -t 202001010000 {} +
cli disk clear media-caches --yes >/dev/null 2>&1
expect "media-caches: a path with a newline is left alone" "$([ -f "$M/Nl.fcpbundle/Event/keep/blob" ] && [ -d "$M/Nl.fcpbundle/Event"$'\n'"X/Render Files" ] && echo kept)" kept
# A bad DEPLOYS_MEDIA_DAYS does not switch the age check off.
fill "$M/Fresh.fcpbundle/Event/Render Files" 64
expect "media-caches: a bad DEPLOYS_MEDIA_DAYS counts as 30" "$(DEPLOYS_MEDIA_DAYS=x json=1 cli disk clear media-caches --json | jq -r '[.items[].name] | join(",")')" ""
# Five days old: -mtime -00 would match only the last day, so a bad value must not admit it.
fill "$M/Week.fcpbundle/Event/Render Files" 64
find "$M/Week.fcpbundle" -exec perl -e '$t = time - 5 * 86400; utime $t, $t, @ARGV' {} +
for v in 0 00 000 -1 1x; do
  expect "media-caches: DEPLOYS_MEDIA_DAYS=$v counts as 30" "$(DEPLOYS_MEDIA_DAYS=$v json=1 cli disk clear media-caches --json | jq -r '[.items[].name | select(test("Fresh|Week"))] | length')" 0
done
expect "media-caches: DEPLOYS_MEDIA_DAYS=0 says 30 in the plan" "$(DEPLOYS_MEDIA_DAYS=00 json=1 cli disk clear media-caches --json | jq -r .what | grep -c 'for 30 days')" 1
if [ "$(id -u)" != 0 ]; then   # root reads every folder
  fill "$M/Locked.fcpbundle/Event/Render Files" 64; mkdir -p "$M/Locked.fcpbundle/Private"
  find "$M/Locked.fcpbundle" -exec touch -t 202001010000 {} +; chmod 000 "$M/Locked.fcpbundle/Private"
  expect "media-caches: a library find cannot read fully is left alone" "$(json=1 cli disk clear media-caches --json | jq -r '[.items[].name | select(test("Locked"))] | length')" 0
  chmod 755 "$M/Locked.fcpbundle/Private"
fi
rm -f "${tmp:?}/bin/pgrep"
# disk idle: idle folders under the clean roots, rated with reasons and a plan; apply moves only the plan to the Trash.
I="$tmp/idle"; IC="$I/code"; mkdir -p "$IC"
printf '{"roots":["%s"]}' "$IC" > "$DEPLOYS_CONFIG/clean.json"
rnd() { mkdir -p "$(dirname "$1")"; head -c "$2" /dev/urandom > "$1"; }
# A training run with step checkpoints and its final file; one without a final; a model copy of the Hugging Face cache.
for s in 000000500 000001000 000001500; do rnd "$IC/lora-alpha/demo_$s.safetensors" 1100000; done
rnd "$IC/lora-alpha/demo.safetensors" 1100000; echo "lr: 1e-4" > "$IC/lora-alpha/config.yaml"
for s in 000000500 000001000; do rnd "$IC/lora-beta/beta_$s.safetensors" 1100000; done
rnd "$HOME/.cache/huggingface/hub/models--made-up--base/blobs/0a1b" 1300000
mkdir -p "$IC/zoo/base-copy"; cp "$HOME/.cache/huggingface/hub/models--made-up--base/blobs/0a1b" "$IC/zoo/base-copy/base.safetensors"
# A folder another, active project names; one with a marker; a finished benchmark; a render with its video.
rnd "$IC/zoo/shared-weights/w.safetensors" 1100000
# A resolution or a version at the end of a name is no step.
rnd "$IC/sizes/unet_256.safetensors" 1100000; rnd "$IC/sizes/unet_512.safetensors" 1100000
mkdir -p "$IC/zoo/live-app"; echo 'W = "../shared-weights/w.safetensors"' > "$IC/zoo/live-app/train.py"
rnd "$IC/keep-this/data.bin" 4096; echo "made-up" > "$IC/keep-this/NICHT-LOESCHEN.txt"
mkdir -p "$IC/zoo/bench-sort"; echo "# Result: the made-up variant is 2x faster" > "$IC/zoo/bench-sort/ERGEBNIS.md"
echo 'print("bench")' > "$IC/zoo/bench-sort/run.py"; rnd "$IC/zoo/bench-sort/samples/m1.npy" 300000; mkdir -p "$IC/zoo/bench-sort/venv/lib"; echo x > "$IC/zoo/bench-sort/venv/lib/a.py"
rnd "$IC/clip-render/out/final.mp4" 400000; echo "notes" > "$IC/clip-render/README.md"
# A checkout with a commit on no remote.
git init -q "$IC/unpushed-tool"; echo x > "$IC/unpushed-tool/a.txt"
git -C "$IC/unpushed-tool" add -A; git -C "$IC/unpushed-tool" -c user.email=t@t -c user.name=t commit -q -m local
find "$IC" "$HOME/.cache/huggingface" -mindepth 1 -exec touch -t 202001020304 {} +
touch "$IC/zoo/live-app/train.py"
idle="$(DEPLOYS_IDLE_MIN_MB=0 json=1 cli disk idle --json --refresh)"
rating() { echo "$idle" | jq -r --arg n "$1" '.folders[] | select(.name == $n) | .rating'; }
expect "idle: the active folder is not listed" "$(echo "$idle" | jq -r '[.folders[].name] | index("live-app")')" null
expect "idle: marker file keeps" "$(rating keep-this) $(echo "$idle" | jq -r '.folders[] | select(.name == "keep-this") | .reasons[0].code')" "red marker"
expect "idle: checkpoints with a final file are safe" "$(rating lora-alpha)" green
expect "idle: the checkpoints go, the final and the config stay" "$(echo "$idle" | jq -c '.folders[] | select(.name == "lora-alpha") | [([.goes[].path] | sort), ([.stays[].path] | sort)]')" \
  '[["demo_000000500.safetensors","demo_000001000.safetensors","demo_000001500.safetensors"],["config.yaml","demo.safetensors"]]'
expect "idle: without a final the last step stays" "$(echo "$idle" | jq -c '.folders[] | select(.name == "lora-beta") | [.rating, [.goes[].path], [.stays[].path]]')" \
  '["green",["beta_000000500.safetensors"],["beta_000001000.safetensors"]]'
expect "idle: name_256 and name_512 are no steps of one run" "$(echo "$idle" | jq -c '.folders[] | select(.name == "sizes") | [.goes[].path]')" '[]'
expect "idle: weights identical to the Hugging Face cache are safe" "$(rating base-copy) $(echo "$idle" | jq -r '.folders[] | select(.name == "base-copy") | .reasons[0].code')" "green duplicates"
expect "idle: the duplicate check keeps its answer (device, inode, size, mtime)" "$(grep -c "$(printf '\t1$')" "$DEPLOYS_CONFIG/disk/idle-same.tsv")" "1"
# a kept answer is used: a made-up "not the same" for that pair makes the next run read no bytes and believe it
sed -i.bak "s/$(printf '\t')1\$/$(printf '\t')0/" "$DEPLOYS_CONFIG/disk/idle-same.tsv"
expect "idle: the next run uses the kept answer" "$(DEPLOYS_IDLE_MIN_MB=0 json=1 cli disk idle --json --refresh | jq -r '.folders[] | select(.name == "base-copy") | .reasons[0].code // "none"')" "models"
mv -f "$DEPLOYS_CONFIG/disk/idle-same.tsv.bak" "$DEPLOYS_CONFIG/disk/idle-same.tsv"
# progress on stderr before each long search, then one line per rated folder
expect "idle: progress for each search and folder" "$(DEPLOYS_IDLE_MIN_MB=0 cli disk idle --json --refresh 2>&1 >/dev/null | sed -n 's/^idle: \(rating\) .*/\1/p; s/^idle: \([a-z]* [a-z]*\) .*/\1/p' | uniq | tr '\n' '|')" "looking for|listing weight|searching active|rating|"
# a failed search (no temp folder) keeps the old list with its real age and says it failed; never "fresh"
failed="$(TMPDIR=/nonexistent-deploys DEPLOYS_IDLE_MIN_MB=0 cli disk idle --json --refresh 2>/dev/null)"
expect "idle: a failed search shows the old list as failed" "$(echo "$failed" | jq -r '[.searchFailed, .cached, (.folders | length > 0)] | join(" ")')" "true true true"
expect "idle: a failed search says so in text" "$(TMPDIR=/nonexistent-deploys DEPLOYS_IDLE_MIN_MB=0 cli disk idle --refresh 2>&1 | grep -c 'search failed\|search for idle folders failed')" "2"
expect "idle: a folder named by an active project keeps" "$(rating shared-weights) $(echo "$idle" | jq -r '.folders[] | select(.name == "shared-weights") | .reasons[0].arg | split("/") | last')" "red train.py"
expect "idle: commits on no remote keep" "$(rating unpushed-tool) $(echo "$idle" | jq -r '.folders[] | select(.name == "unpushed-tool") | .reasons[0].code')" "red git-unpushed"
expect "idle: a finished benchmark drops its data, keeps doc and script" "$(echo "$idle" | jq -c '.folders[] | select(.name == "bench-sort") | [.rating, ([.goes[].path] | sort), ([.stays[].path] | sort)]')" \
  '["green",["samples","venv"],["ERGEBNIS.md","run.py"]]'
expect "idle: a video output is your call" "$(rating clip-render)" yellow
expect "idle: green total" "$(echo "$idle" | jq '.greenKB == ([.folders[] | select(.rating == "green") | .freesKB] | add) and .greenKB > 0')" true
expect "idle: the text list" "$(DEPLOYS_IDLE_MIN_MB=0 cli disk idle | grep -c '^  \[')" 9
# apply: red and yellow refused, without --yes nothing moves, with --yes exactly the plan goes to the Trash.
expect "idle apply: red refused" "$(DEPLOYS_IDLE_MIN_MB=0 cli disk idle apply keep-this --yes >/dev/null 2>&1 && echo ran || echo refused)" refused
expect "idle apply: yellow needs --include-yellow" "$(DEPLOYS_IDLE_MIN_MB=0 cli disk idle apply clip-render --yes 2>&1 | grep -c include-yellow)" 1
DEPLOYS_IDLE_MIN_MB=0 cli disk idle apply lora-alpha >/dev/null 2>&1
expect "idle apply: without --yes nothing moves" "$(ls "$IC/lora-alpha" | wc -l | tr -d ' ')" 5
# A process that works in the folder (its own directory, or a file of it in its arguments) keeps all of it.
cp "$tmp/bin/lsof" "$tmp/lsof.idle"; ic="$(cd "$IC" && pwd -P)"
in_use() { echo "$(DEPLOYS_IDLE_MIN_MB=0 cli disk idle apply lora-alpha --yes 2>&1 | grep -c 'A process works in') $(ls "$IC/lora-alpha" | wc -l | tr -d ' ')"; }
printf '#!/bin/bash\necho p1\necho "n%s/lora-alpha"\n' "$ic" > "$tmp/bin/lsof"
expect "idle apply: a folder a process runs in is refused" "$(in_use)" "1 5"
cp "$tmp/lsof.idle" "$tmp/bin/lsof"
printf '#!/bin/bash\necho "python3 %s/lora-alpha/serve.py"\n' "$ic" > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"
expect "idle apply: a folder a process names is refused" "$(in_use)" "1 5"
calm_ps
res="$(DEPLOYS_IDLE_MIN_MB=0 json=1 cli disk idle apply "$IC/lora-alpha" --yes --json)"
expect "idle apply: result" "$(echo "$res" | jq -c '{moved, count, failed}')" '{"moved":true,"count":3,"failed":0}'
expect "idle apply: only the planned paths left" "$(ls "$IC/lora-alpha" | tr '\n' ' ')" "config.yaml demo.safetensors "
expect "idle apply: they are in the Trash" "$(ls "$HOME/.Trash" | awk '/^demo_0/{n++} END{print n+0}')" 3
expect "idle apply: putback knows them" "$(cli disk putback | grep -c "lora-alpha/demo_0")" 3
expect "idle apply: the list drops the folder" "$(jq -r '[.folders[].name] | index("lora-alpha")' "$DEPLOYS_CONFIG/disk/idle.json")" null
touch -t 202001020304 "$IC/zoo/bench-sort/run.py"; rnd "$IC/zoo/bench-sort/samples/m2.npy" 1000; touch -t 202001020304 "$IC/zoo/bench-sort/samples/m2.npy" "$IC/zoo/bench-sort/samples"
rm -rf "$IC/zoo/bench-sort/venv"
expect "idle apply: a changed plan is refused" "$(DEPLOYS_IDLE_MIN_MB=0 cli disk idle apply bench-sort --yes 2>&1 | grep -c 'changed since')" 1
# A date at the end of a name is no training step: two models of different days both stay.
rnd "$IC/dated/flux_20250101.safetensors" 1100000; rnd "$IC/dated/flux_20250301.safetensors" 1100000
# A repository far down with a change keeps the whole folder.
deep="$IC/nested/a/b/c/d/e/repo"; mkdir -p "$deep"; git init -q "$deep"; echo x > "$deep/f"
git -C "$deep" add f; git -C "$deep" -c user.email=t@t -c user.name=t commit -q -m one; echo more >> "$deep/f"
find "$IC/dated" "$IC/nested" -exec touch -t 202001020304 {} +
idle="$(DEPLOYS_IDLE_MIN_MB=0 json=1 cli disk idle --json --refresh)"
expect "idle: a date in the name is no checkpoint step" "$(echo "$idle" | jq -c '.folders[] | select(.name == "dated") | [.rating, .goes]')" '["red",[]]'
expect "idle: uncommitted work six folders down keeps" "$(rating nested) $(echo "$idle" | jq -r '.folders[] | select(.name == "nested") | [.reasons[].code] | index("git-changes") != null')" "red true"
# Repositories git cannot fully read keep their folder: a missing commit in the history, and an empty .git inside a
# clean checkout, where git would answer for the outer one.
mkdir -p "$IC/torn" "$IC/outer/inner/.git"; git init -q "$IC/torn"; git init -q "$IC/outer"; echo 'inner/' > "$IC/outer/.gitignore"
for m in one two; do echo "$m" > "$IC/torn/f"; git -C "$IC/torn" add f; git -C "$IC/torn" -c user.email=t@t -c user.name=t commit -q -m "$m"; done
old_commit="$(git -C "$IC/torn" rev-parse HEAD~1)"; rm -f "$IC/torn/.git/objects/${old_commit:0:2}/${old_commit:2}"
git -C "$IC/outer" add .gitignore; git -C "$IC/outer" -c user.email=t@t -c user.name=t commit -q -m one; echo x > "$IC/outer/inner/work.txt"
find "$IC/torn" "$IC/outer" -exec touch -t 202001020304 {} +
idle="$(DEPLOYS_IDLE_MIN_MB=0 json=1 cli disk idle --json --refresh)"
unreadable() { echo "$idle" | jq -r --arg n "$1" '.folders[] | select(.name == $n) | [.reasons[] | select(.code == "git-unreadable") | .arg] | join(",")'; }
expect "idle: a history git cannot walk keeps" "$(rating torn) $(echo "$idle" | jq -r '.folders[] | select(.name == "torn") | .reasons[0].code')" "red unchecked"
expect "idle: a broken repository inside a checkout keeps" "$(rating outer) $(unreadable outer)" "red inner"

# A hard link to weights outside the folder frees nothing, also when a real copy of them exists.
rnd "$IC/linked/w.safetensors" 1100000; mkdir -p "$tmp/elsewhere"; ln "$IC/linked/w.safetensors" "$tmp/elsewhere/w.safetensors"
cp "$IC/linked/w.safetensors" "$HOME/.cache/huggingface/hub/models--made-up--base/blobs/2c3d"
find "$IC/linked" -exec touch -t 202001020304 {} +
idle="$(DEPLOYS_IDLE_MIN_MB=0 json=1 cli disk idle --json --refresh)"
expect "idle: a hard link frees nothing" "$(echo "$idle" | jq -c '.folders[] | select(.name == "linked") | [.goes, .freesKB, [.reasons[].code]]')" '[[],0,["linked","nothing"]]'

# `disk large` and `disk apps` (lib/disklarge.sh): a made-up home with big files in every folder group, things that
# must be left out, and apps (one installed twice, one unused). Nothing may be deleted or changed.
L="$tmp/large"; mkdir -p "$L"
big() { mkdir -p "$(dirname "$1")"; dd if=/dev/zero of="$1" bs=1024 count="$2" 2>/dev/null; }
big "$HOME/Downloads/installer-sample.dmg" 6144
big "$HOME/Movies/holiday/clip-one.MOV" 8192
big "$HOME/Documents/scan-archive.zip" 4096
big "$HOME/Desktop/photo-big.heic" 3584
big "$HOME/.cache/huggingface/hub/models--acme--tiny/blobs/weights.safetensors" 5120
big "$HOME/Library/Application Support/SomeTool/data.db" 3200
big "$HOME/misc/notes.bin" 3100
big "$HOME/Downloads/small.zip" 1024
big "$HOME/proj/node_modules/pkg/huge.bin" 9000
big "$HOME/proj/.git/objects/pack/pack-x.pack" 9000
big "$HOME/.Trash/thrown.mov" 9000
big "$HOME/Applications/Tool.app/Contents/Resources/blob.dat" 9000
big "$HOME/Library/Containers/com.docker.docker/Data/vms/0/Docker.raw" 9000
big "$HOME/.orbstack/data/data.img" 9000
big "$HOME/Library/Containers/com.apple.mail/Data/x.mbox" 9000
big "$HOME/Pictures/Lib.photoslibrary/originals/a.heic" 9000
N="$(date +%s)"; recent="$(jq -rn --argjson t "$((N - 86400))" '$t | strftime("%Y-%m-%d %H:%M:%S")')"
printf '#!/bin/bash\nfor a in "$@"; do f="$a"; done\ncase "$f" in *Unused*) printf "2020-01-02 03:04:05 +0000" ;; *clip-one*|*Fresh*) printf "%s +0000" ;; *) printf "(null)" ;; esac\n' "$recent" > "$tmp/bin/mdls"; chmod +x "$tmp/bin/mdls"
lg="$(json=1 DEPLOYS_DISK_NOW="$N" cli disk large --min-mb 3 --refresh --json)"
expect "large: the files, biggest first" "$(echo "$lg" | jq -r '[.files[].name] | join(",")')" \
  "clip-one.MOV,installer-sample.dmg,weights.safetensors,scan-archive.zip,photo-big.heic,data.db,notes.bin"
expect "large: kind per file" "$(echo "$lg" | jq -r '[.files[].kind] | join(",")')" "video,disk-image,model,archive,image,app-data,other"
expect "large: folder group per file" "$(echo "$lg" | jq -r '[.files[].group] | join(",")')" "movies,downloads,other,documents,desktop,other,other"
expect "large: total of the shown files" "$(echo "$lg" | jq '.totalKB')" "$((8192+6144+5120+4096+3584+3200+3100))"
expect "large: last opened from Spotlight, else the access time" "$(echo "$lg" | jq --argjson N "$N" '(.files[0].opened == ($N - 86400)) and (.files[1].opened > 0) and (.files[0].modified > 0)')" true
expect "large: nothing under node_modules, .git, Trash, apps, VM disks, Apple's containers, photo libraries" \
  "$(echo "$lg" | jq '[.files[].path | select(test("node_modules|/\\.git/|\\.Trash|\\.app/|Docker\\.raw|orbstack|com\\.apple|photoslibrary"))] | length')" 0
expect "large: no real path, only the fake home" "$(echo "$lg" | jq --arg h "$HOME" '[.files[].path | select(startswith($h + "/") | not)] | length')" 0
expect "large: second call from the cache" "$(DEPLOYS_DISK_NOW=$((N + 100)) cli disk large --min-mb 3 --json | jq -c '{cached, ageSec}')" '{"cached":true,"ageSec":100}'
expect "large: a higher minimum and a lower limit come from the cache" \
  "$(DEPLOYS_DISK_NOW=$((N + 100)) cli disk large --min-mb 5 --limit 2 --json | jq -c '{cached, n:(.files | length), minMB, totalKB}')" '{"cached":true,"n":2,"minMB":5,"totalKB":14336}'
rm -f "$HOME/Desktop/photo-big.heic"
expect "large: a file gone since drops out" "$(DEPLOYS_DISK_NOW=$((N + 100)) cli disk large --min-mb 3 --json | jq '[.files[].name] | index("photo-big.heic")')" null
expect "large: a lower minimum searches again" "$(DEPLOYS_DISK_NOW=$((N + 100)) cli disk large --min-mb 2 --json | jq -c '{cached, small:([.files[].name] | index("small.zip"))}')" '{"cached":false,"small":null}'
expect "large: text report" "$(DEPLOYS_DISK_NOW=$((N + 100)) cli disk large --min-mb 3 | head -n 1)" "The 6 biggest files of 3 MB and more: 29 MB together."
expect "large: nothing was deleted" "$(for f in Downloads/installer-sample.dmg Downloads/small.zip proj/node_modules/pkg/huge.bin .Trash/thrown.mov Movies/holiday/clip-one.MOV; do [ -f "$HOME/$f" ] && echo y; done | grep -c y)" 5
expect "large: a leading zero is a decimal number" "$(DEPLOYS_DISK_NOW=$((N + 100)) cli disk large --min-mb 08 --limit 09 --json | jq -c '{minMB, limit}')" '{"minMB":8,"limit":9}'
# The search stopped by its time limit: the previous list stays, with its real age, and the stop is said.
printf '#!/bin/bash\nexit 142\n' > "$tmp/bin/find"; chmod +x "$tmp/bin/find"
cut_out="$(DEPLOYS_DISK_NOW=$((N + 200)) cli disk large --min-mb 3 --refresh --json 2>"$tmp/large.err")"
expect "large: a stopped search keeps the previous list" "$(echo "$cut_out" | jq -c '{cached, ageSec, n:(.files | length)}')" '{"cached":true,"ageSec":100,"n":6}'
expect "large: a stopped search says so" "$(grep -c 'stopped after' "$tmp/large.err")" 1
rm -f "$tmp/bin/find"
expect "large: bad --limit refused" "$(cli disk large --limit 0 >/dev/null 2>&1 && echo ran || echo refused)" refused

plist() { mkdir -p "$1/Contents/MacOS"; printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n<dict>\n\t<key>CFBundleIdentifier</key>\n\t<string>%s</string>\n\t<key>CFBundleShortVersionString</key>\n\t<string>%s</string>\n</dict>\n</plist>\n' "$2" "$3" > "$1/Contents/Info.plist"; big "$1/Contents/MacOS/bin" "$4"; }
plist "$DEPLOYS_DISK_APPS/Fresh Editor.app" com.example.fresheditor 3.2 300
plist "$DEPLOYS_DISK_APPS/Unused Viewer.app" com.example.unusedviewer 1.0 200
plist "$DEPLOYS_DISK_APPS/Vendor Suite/Suite Tool.app" com.example.suitetool 5 100
plist "$HOME/Applications/Fresh Editor.app" com.example.fresheditor 3.1 280
mkdir -p "$DEPLOYS_DISK_APPS/Fresh Editor.app/Contents/Helpers/Inner.app"
ln -s "$DEPLOYS_DISK_APPS/Unused Viewer.app" "$DEPLOYS_DISK_APPS/Link.app"
big "$HOME/Library/Caches/com.example.fresheditor/c" 64
big "$HOME/Library/Caches/com.example.fresheditor.ShipIt/update.zip" 128
big "$HOME/Library/Caches/unused-viewer-updater/pending/u.zip" 32
before="$(find "$DEPLOYS_DISK_APPS" "$HOME/Applications" | sort | md5sum)"
expect "large: --older-than far back keeps none" "$(DEPLOYS_DISK_NOW="$N" cli disk large --older-than 100000 --json | jq '.files | length')" 0
ap="$(json=1 DEPLOYS_DISK_NOW="$N" cli disk apps --refresh --json)"
expect "apps: every bundle once, vendor folder included, no symlink, nothing inside an app" \
  "$(echo "$ap" | jq -r '[.apps[].name] | sort | join(",")')" "Fresh Editor,Fresh Editor,Some,Suite Tool,Tool,Unused Viewer"
expect "apps: biggest first, with version and folder" "$(echo "$ap" | jq -r '.apps[:2] | map(.name + " " + .version + " " + .folder) | join(",")')" "Tool  user,Fresh Editor 3.2 system"
expect "apps: installed twice" "$(echo "$ap" | jq -c '[.apps[] | select(.duplicate) | .folder] | sort')" '["system","user"]'
expect "apps: the other copy is named" "$(echo "$ap" | jq -r --arg h "$HOME" '.apps[] | select(.duplicate and .folder == "system") | .duplicates[0] | ltrimstr($h)')" "/Applications/Fresh Editor.app"
expect "apps: unused for 90 days" "$(echo "$ap" | jq -c '[.apps[] | select(.unused) | .name]')" '["Unused Viewer"]'
expect "apps: last used from Spotlight" "$(echo "$ap" | jq --argjson N "$N" '[.apps[] | select(.name == "Fresh Editor") | .lastUsed] | unique | length == 1 and .[0] == ($N - 86400)')" true
expect "apps: extras outside the bundle (cache, ShipIt, updater)" \
  "$(echo "$ap" | jq -r '.apps[] | select(.folder == "system" and .name == "Fresh Editor" or .name == "Unused Viewer") | "\(.name):\(.extras | map(.path | split("/") | last) | join("+"))"' | sort | tr '\n' ' ')" \
  "Fresh Editor:com.example.fresheditor+com.example.fresheditor.ShipIt Unused Viewer:unused-viewer-updater "
expect "apps: extras counted once for an app installed twice" "$(echo "$ap" | jq '.extrasKB >= 224 and .extrasKB < 300')" true
expect "apps: no app bundle changed" "$(find "$DEPLOYS_DISK_APPS" "$HOME/Applications" | sort | md5sum)" "$before"
expect "apps: cached" "$(DEPLOYS_DISK_NOW=$((N + 60)) cli disk apps --json | jq -c '{cached, ageSec}')" '{"cached":true,"ageSec":60}'
expect "apps: text report flags" "$(DEPLOYS_DISK_NOW=$((N + 60)) cli disk apps | grep -c 'installed twice\|\[unused\]')" 3
expect "apps: extras with their own size" "$(echo "$ap" | jq '[.apps[] | select(.name == "Unused Viewer") | .extras[0].kb >= 32 and .extrasKB == .extras[0].kb][0]')" true
# A bundle id that would lead out of ~/Library/Caches names no extras.
plist "$DEPLOYS_DISK_APPS/Odd.app" "../Application Support" 1 8
mkdir -p "$HOME/Library/Application Support"
expect "apps: a bundle id with a slash has no extras" \
  "$(DEPLOYS_DISK_NOW="$N" cli disk apps --refresh --json | jq -c '[.apps[] | select(.name == "Odd") | .extras][0]')" '[]'
rm -rf "$DEPLOYS_DISK_APPS/Odd.app"
# One copy gone since the scan: the other is no longer installed twice.
mv "$HOME/Applications/Fresh Editor.app" "$tmp/moved-away.app"
expect "apps: a copy gone since, the other no longer twice" \
  "$(DEPLOYS_DISK_NOW="$((N + 30))" cli disk apps --json | jq -c '[.apps[] | select(.name == "Fresh Editor") | {duplicate, n:(.duplicates | length)}]')" '[{"duplicate":false,"n":0}]'
mv "$tmp/moved-away.app" "$HOME/Applications/Fresh Editor.app"
expect "apps: bad flag refused" "$(cli disk apps --nope >/dev/null 2>&1 && echo ran || echo refused)" refused
rm -f "$DEPLOYS_CONFIG/disk/large.json" "$DEPLOYS_CONFIG/disk/apps.json"
DEPLOYS_DISK_NOW="$N" cli disk large-scan >/dev/null 2>&1
expect "large-scan: both caches, no pid left" "$(jq '.limit' "$DEPLOYS_CONFIG/disk/large.json") $(jq '.apps | length' "$DEPLOYS_CONFIG/disk/apps.json") $([ -f "$DEPLOYS_CONFIG/disk/large.pid" ] && echo pid || echo none)" "100 6 none"
due() { env DEPLOYS_DISK_NOW="$1" bash -c '. lib/disk.sh 2>/dev/null; . lib/disklarge.sh; DISK_DIR="$DEPLOYS_CONFIG/disk"; disk_large_due && echo due || echo not' ; }
expect "large-scan: not due within a day" "$(due $((N + 600)))" not
expect "large-scan: due after a day" "$(due $((N + 90000)))" due
rm -f "$tmp/bin/mdls"

# worktree-deps: a worktree with the main checkout's lockfile gets its node_modules as an APFS clone (cp -c -R).
W="$tmp/wd/app"; mkdir -p "$W/node_modules/pkg"; git init -q "$W"
echo '{"lockfileVersion":3}' > "$W/package-lock.json"; printf 'node_modules/\n' > "$W/.gitignore"
head -c 100000 /dev/urandom > "$W/node_modules/pkg/index.js"
git -C "$W" add package-lock.json .gitignore && git -C "$W" -c user.email=t@t -c user.name=t commit -q -m init
git -C "$W" worktree add -q -b wd-a "$W/.claude/worktrees/a" 2>/dev/null
git -C "$W" worktree add -q -b wd-b "$W/.claude/worktrees/b" 2>/dev/null; echo '{"lockfileVersion":3,"x":1}' > "$W/.claude/worktrees/b/package-lock.json"
if [ "$(uname -s)" != Darwin ]; then
  expect "worktree-deps: says it needs macOS, does nothing" "$(cli worktree-deps "$W/.claude/worktrees/a" | grep -c 'need macOS') $([ -e "$W/.claude/worktrees/a/node_modules" ] && echo made || echo none)" "1 none"
  printf '#!/bin/bash\necho "cp $*" >> "%s"\n[ "$1 $2" = "-c -R" ] && exec cp -R "$3" "$4"\nexit 1\n' "$calls" > "$tmp/bin/clonecp"; chmod +x "$tmp/bin/clonecp"
  export DEPLOYS_WTDEPS_OS=Darwin DEPLOYS_WTDEPS_CP="$tmp/bin/clonecp"
fi
expect "worktree-deps: different lockfile, nothing done" "$(cli worktree-deps "$W/.claude/worktrees/b" | grep -c 'package-lock.json differs') $([ -e "$W/.claude/worktrees/b/node_modules" ] && echo made || echo none)" "1 none"
expect "worktree-deps: main checkout itself, nothing done" "$(json=1 cli worktree-deps "$W" --json | jq -r .action)" skipped
res="$(json=1 cli worktree-deps "$W/.claude/worktrees/a" --json)"
expect "worktree-deps: cloned" "$(echo "$res" | jq -r .action) $(cmp -s "$W/node_modules/pkg/index.js" "$W/.claude/worktrees/a/node_modules/pkg/index.js" && echo same)" "cloned same"
expect "worktree-deps: no temp folder left" "$(find "$W/.claude/worktrees/a" -maxdepth 1 -name '.node_modules.dc-*' | wc -l | tr -d ' ')" 0
expect "worktree-deps: node_modules there already, nothing done" "$(cli worktree-deps "$W/.claude/worktrees/a" | grep -c 'there already')" 1
expect "worktree-deps --hook: reads .cwd, quiet when skipped" "$(echo "{\"cwd\":\"$W/.claude/worktrees/b\"}" | cli worktree-deps --hook; echo "rc=$?")" "rc=0"
# disk free: an existing worktree whose node_modules is a real copy gets the clone.
rm -rf "$W/.claude/worktrees/a/node_modules"; cp -R "$W/node_modules" "$W/.claude/worktrees/a/node_modules"
printf '{"roots":["%s"]}' "$tmp/wd" > "$DEPLOYS_CONFIG/clean.json"
plan="$(json=1 cli disk free --json)"
expect "disk free: wt-deps step for the worktree with the same lockfile" "$(echo "$plan" | jq -r '.steps[] | select(.id == "wt-deps") | .what' | grep -c '1 worktrees')" 1
: > "$calls"; cli disk free --yes >/dev/null 2>&1
expect "disk free: wt-deps ran" "$(cmp -s "$W/node_modules/pkg/index.js" "$W/.claude/worktrees/a/node_modules/pkg/index.js" && echo same) $(find "$W/.claude/worktrees/a" -maxdepth 1 -name '.node_modules.dc-*' | wc -l | tr -d ' ')" "same 0"
[ "$(uname -s)" = Darwin ] || expect "disk free: wt-deps used cp -c -R" "$(grep -c '^cp -c -R .*/node_modules' "$calls")" 1
unset DEPLOYS_WTDEPS_OS DEPLOYS_WTDEPS_CP

# git-share: the local check's clones borrow the scan clone's objects; a borrowed scan clone survives scan-mirrors.
gs="$tmp/gs"; mkdir -p "$gs/src"; git -C "$gs/src" init -q -b main
for i in 1 2 3; do head -c 200000 /dev/urandom > "$gs/src/f$i"; git -C "$gs/src" add -A; git -C "$gs/src" -c user.email=t@t -c user.name=t commit -qm "c$i"; done
mkdir -p "$DEPLOYS_CONFIG/scan/repos" "$DEPLOYS_CONFIG/prscheck"
git clone -q --no-local "$gs/src" "$DEPLOYS_CONFIG/scan/repos/acme-app"
git clone -q --no-local "$gs/src" "$DEPLOYS_CONFIG/prscheck/acme-app"
git clone -q --no-local "$gs/src" "$DEPLOYS_CONFIG/prscheck/acme-busy"; git clone -q --no-local "$gs/src" "$DEPLOYS_CONFIG/scan/repos/acme-busy"
# The hash of the installed lockfile next to a clone is no lock.
echo 0123456789ab > "$DEPLOYS_CONFIG/prscheck/acme-app.lock"
expect "git-share: the plan names both clones" "$(cli disk clear git-share --json | jq .count)" 2
# A pass of `deploys prs`, or a worker of speed mode, is at work: nothing is shared.
for l in prs prs.acme__app; do
  mkdir -p "$DEPLOYS_CONFIG/locks/$l"; echo $$ > "$DEPLOYS_CONFIG/locks/$l/pid"
  cli disk clear git-share --yes >/dev/null 2>&1
  expect "git-share: $l holds, a running check is left alone" "$(ls "$DEPLOYS_CONFIG"/prscheck/*/.git/objects/info/alternates 2>/dev/null | wc -l | tr -d ' ')" 0
  rm -rf "$DEPLOYS_CONFIG/locks/$l"
done
mv "$DEPLOYS_CONFIG/prscheck/acme-busy" "$tmp/gs/busy"
b4="$(du -sk "$DEPLOYS_CONFIG/prscheck/acme-app/.git/objects" | cut -f1)"
cli disk clear git-share --yes >/dev/null 2>&1
af="$(du -sk "$DEPLOYS_CONFIG/prscheck/acme-app/.git/objects" | cut -f1)"
expect "git-share: the clone borrows" "$([ -s "$DEPLOYS_CONFIG/prscheck/acme-app/.git/objects/info/alternates" ] && echo yes)" yes
expect "git-share: the clone shrank" "$([ "$af" -lt "$b4" ] && echo smaller || echo "$b4 -> $af")" smaller
expect "git-share: fsck passes" "$(git -C "$DEPLOYS_CONFIG/prscheck/acme-app" fsck --connectivity-only >/dev/null 2>&1 && echo ok)" ok
expect "git-share: the lock is given back" "$([ -e "$DEPLOYS_CONFIG/locks/prs" ] && echo held || echo free)" free
mv "$tmp/gs/busy" "$DEPLOYS_CONFIG/prscheck/acme-busy"
touch -t 202001010000 "$DEPLOYS_CONFIG/scan/repos/acme-app/.git/HEAD" "$DEPLOYS_CONFIG/scan/repos/acme-busy/.git/HEAD"; rm -f "$DEPLOYS_CONFIG"/scan/repos/*/.git/FETCH_HEAD
mirrors="$( (export CONFIG_DIR="$DEPLOYS_CONFIG" SCAN_DIR="$DEPLOYS_CONFIG/scan" PRSCHECK_DIR="$DEPLOYS_CONFIG/prscheck"; . lib/disk.sh; . lib/diskgitshare.sh; disk_own_list scan-mirrors) | sed 's#.*/##' | tr '\n' ' ')"
expect "git-share: a lending scan clone is kept, the other may go" "$mirrors" "acme-busy "
(PRSCHECK_DIR="$DEPLOYS_CONFIG/prscheck"; . lib/prscheck.sh 2>/dev/null; prscheck_alt_ok "$DEPLOYS_CONFIG/prscheck/acme-app") && r1=ok || r1=broken
mv "$DEPLOYS_CONFIG/scan/repos/acme-app" "$tmp/gs/moved"
(PRSCHECK_DIR="$DEPLOYS_CONFIG/prscheck"; . lib/prscheck.sh 2>/dev/null; prscheck_alt_ok "$DEPLOYS_CONFIG/prscheck/acme-app") && r2=ok || r2=broken
expect "git-share: a missing lender is noticed (the clone is made again)" "$r1 $r2" "ok broken"
mkdir -p "$DEPLOYS_CONFIG/prscheck/acme-app/node_modules/x"
dd_dirs() { (export CONFIG_DIR="$DEPLOYS_CONFIG" PRSCHECK_DIR="$DEPLOYS_CONFIG/prscheck"; clean_cfg() { :; }; . lib/x-joblock.sh; . lib/diskgitshare.sh; . lib/diskdedupe.sh; disk_dedupe_dirs) | sed 's#.*/prscheck/##' | tr '\n' ' '; }
dd="$(dd_dirs)"; mkdir -p "$DEPLOYS_CONFIG/locks/prs"; echo $$ > "$DEPLOYS_CONFIG/locks/prs/pid"; dd="$dd/$(dd_dirs)"; rm -rf "$DEPLOYS_CONFIG/locks/prs"
expect "dedupe: the check clones' node_modules are looked at, not while a check runs" "$dd" "acme-app/node_modules /"
# A check clone that borrowed before its lender was told to keep its objects: set on its next use (prscheck_clone).
pc() {  # prscheck_clone against $gs/src, the clone and its lender named acme-new
  ( export CONFIG_DIR="$DEPLOYS_CONFIG" SCAN_DIR="$DEPLOYS_CONFIG/scan" PRSCHECK_DIR="$DEPLOYS_CONFIG/prscheck"; . lib/prscheck.sh
    sc_slug() { echo acme-new; }; prs_remote_url() { echo "file://$gs/src"; }; prs_git() { git "$@"; }; prs_union_attrs() { :; }
    prscheck_clone acme/new main >/dev/null )
}
git clone -q --no-local "$gs/src" "$DEPLOYS_CONFIG/scan/repos/acme-new"
L="$DEPLOYS_CONFIG/scan/repos/acme-new"
pc; git -C "$L" config --unset gc.pruneExpire; pc
expect "borrowing clone made before: the lender keeps its objects" "$([ -s "$DEPLOYS_CONFIG/prscheck/acme-new/.git/objects/info/alternates" ] && git -C "$L" config --get gc.pruneExpire)" never
rm -rf "$gs" "$DEPLOYS_CONFIG/scan" "$DEPLOYS_CONFIG/prscheck"

# --- the age check of a folder is bounded; a second --auto run ends at once ---
fnd="$tmp/slowfind"; mkdir -p "$fnd/bin" "$fnd/old" "$fnd/new"
printf '#!/bin/bash\nexec sleep 30\n' > "$fnd/bin/find"; chmod +x "$fnd/bin/find"
touch -t 202001010000 "$fnd/old/f" "$fnd/old"; touch "$fnd/new/f"
rec() { env DEPLOYS_DISK_FIND_SECS=1 bash -c 'CONFIG_DIR="$DEPLOYS_CONFIG"; . lib/disk.sh 2>/dev/null; disk_recent 3 "$FD" && echo recent || echo idle'; }
expect "disk_recent: an old folder is idle" "$(FD="$fnd/old" rec)" idle
expect "disk_recent: a folder with a new file is recent" "$(FD="$fnd/new" rec)" recent
t0=$SECONDS
expect "disk_recent: a search that runs out of time counts as in use" "$(FD="$fnd/old" PATH="$fnd/bin:$PATH" rec)" recent
[ $((SECONDS - t0)) -lt 15 ] && ok "disk_recent: gave up after about the limit" || fail "disk_recent: gave up after about the limit" "took $((SECONDS - t0)) s"
mkdir -p "$DEPLOYS_CONFIG/disk/auto-run"; echo "$$" > "$DEPLOYS_CONFIG/disk/auto-run/pid"
out="$(cli disk free --auto --yes 2>&1)"; rc=$?
expect "disk free --auto: a second run ends at once while one runs" "$rc:$(grep -c 'runs already' <<<"$out")" "0:1"
rm -rf "$DEPLOYS_CONFIG/disk/auto-run"
mkdir -p "$DEPLOYS_CONFIG/disk/auto-run"; echo 999999 > "$DEPLOYS_CONFIG/disk/auto-run/pid"
# The suite's own ps says yes to every pid: here the real one answers.
printf '#!/bin/bash\nPATH=/usr/bin:/bin exec ps "$@"\n' > "$fnd/ps"; chmod +x "$fnd/ps"; mkdir -p "$fnd/real"; mv "$fnd/ps" "$fnd/real/ps"
out="$(PATH="$fnd/real:$PATH" cli disk free --auto --dry-run 2>&1)"
expect "disk free --auto: the lock of a dead process does not block" "$(grep -c 'runs already' <<<"$out")" 0
rm -rf "$DEPLOYS_CONFIG/disk/auto-run"

# the perf tick starts no new --auto run while one is planning (its run lock only exists after the plan)
tk() { ( CONFIG_DIR="$DEPLOYS_CONFIG"; DEPLOYS_DISK_BG=1; . lib/x-joblock.sh; . lib/disk.sh 2>/dev/null; disk_auto_due() { return 0; }; disk_detach() { shift; echo "started $1 $2"; }
  rm -f "$DISK_DIR/last-check"; disk_tick 2>/dev/null | head -1 ); }
mkdir -p "$DEPLOYS_CONFIG/disk"; rm -rf "$DEPLOYS_CONFIG/disk/auto-run"
expect "disk tick: starts an --auto run when none runs" "$(tk)" "started disk free"
mkdir -p "$DEPLOYS_CONFIG/disk/auto-run"; echo "$$" > "$DEPLOYS_CONFIG/disk/auto-run/pid"
expect "disk tick: no second --auto run while one runs" "$(tk | grep -c 'disk free')" 0
# The daily scan does not start on top of a slow one (it had no guard at all: a new one could come every 10 minutes).
due() { rm -f "$DEPLOYS_CONFIG/disk/report.json"; tk | grep -c 'disk --refresh'; }
expect "disk tick: the daily scan starts" "$(due)" 1
sleep 60 & scan=$!; echo "$scan" > "$DEPLOYS_CONFIG/disk/report.pid"
expect "disk tick: no second daily scan while one runs" "$(due)" 0
kill "$scan" 2>/dev/null; wait "$scan" 2>/dev/null
expect "disk tick: a dead scan does not block it" "$(due)" 1
rm -f "$DEPLOYS_CONFIG/disk/report.pid"
rm -rf "$DEPLOYS_CONFIG/disk/auto-run"

# Every "is it in use" check with its hit in the first line of a long list: a piped grep -q stops reading there, the
# writer dies of SIGPIPE and, with pipefail, the hit reads as "not found".
printf '{"roots":["%s"]}' "$R/code" > "$DEPLOYS_CONFIG/clean.json"
long_ps() { printf '#!/bin/bash\necho "%s"\nseq 1 300000\n' "$1" > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"; }
mkdir -p "$R/code/BusyApps/Live.app/Contents"; find "$R/code/BusyApps" -exec touch -t 202001020304 {} +
live="$(cd "$R/code/BusyApps" && pwd -P)/Live.app/Contents/MacOS/Live"
listed() { json=1 cli disk clear app-copies --json | jq '[.items[] | select(.path | endswith("/BusyApps"))] | length'; }
calm_ps; expect "app-copies: the idle folder is listed" "$(listed)" 1
long_ps "$live"; expect "app-copies: a running app early in a long list is not listed" "$(listed)" 0
# Started between the list and the move: the two lists (count, then work) see a calm ps, the check before the move not.
: > "$tmp/ps.seen"
printf '#!/bin/bash\necho x >> "%s"\n[ "$(wc -l < "%s")" -gt 2 ] || exit 0\necho "%s"\nseq 1 300000\n' "$tmp/ps.seen" "$tmp/ps.seen" "$live" > "$tmp/bin/ps"
cli disk clear app-copies --yes >/dev/null 2>&1
expect "app-copies: checked again before the move" "$(grep -c '/BusyApps: an app in it runs' "$DEPLOYS_CONFIG/disk/free.log") $([ -d "$R/code/BusyApps/Live.app" ] && echo kept)" "1 kept"
long_ps "/System/Library/PrivateFrameworks/MobileDevice.framework/AppleMobileBackup"
expect "ios-backups: not while a backup early in a long list runs" "$(cli disk clear ios-backups --yes --only 0000-BBBB >/dev/null 2>&1 && echo ran || echo refused) $([ -d "$BK/0000-BBBB" ] && echo kept)" "refused kept"
# Old dependencies of a project that a process only names in its arguments.
calm_ps
P="$tmp/depsold"; mkdir -p "$P/shop/node_modules/pkg"; git -C "$P/shop" init -q; echo '{}' > "$P/shop/package.json"; echo node_modules/ > "$P/shop/.gitignore"
echo x > "$P/shop/node_modules/pkg/i.js"; find "$P/shop" -exec touch -t 202001020304 {} +
printf '{"roots":["%s"]}' "$P" > "$DEPLOYS_CONFIG/clean.json"
deps() { (CONFIG_DIR="$DEPLOYS_CONFIG"; . lib/disk.sh; . lib/clean.sh; disk_deps_old) | grep -c '/shop/node_modules$'; }
expect "deps: old node_modules are listed" "$(deps)" 1
long_ps "node $P/shop/server.js"; expect "deps: kept for a process early in a long list" "$(deps)" 0
# Rust and Swift build folders of an idle project go too, only next to their manifest.
calm_ps; printf 'target/\n.build/\n' >> "$P/shop/.gitignore"; mkdir -p "$P/shop/cli/target/debug" "$P/shop/mac/.build/release" "$P/shop/data/target"
echo '[package]' > "$P/shop/cli/Cargo.toml"; echo '// swift' > "$P/shop/mac/Package.swift"; echo x > "$P/shop/data/target/keep"
find "$P/shop" -exec touch -t 202001020304 {} +
builds() { (CONFIG_DIR="$DEPLOYS_CONFIG"; . lib/disk.sh; . lib/clean.sh; disk_deps_old) | grep -E '/(target|\.build)$' | sed 's#.*/shop/##' | sort | tr '\n' ' '; }
expect "deps: target next to Cargo.toml and .build next to Package.swift, no other target" "$(builds)" "cli/target mac/.build "
# scratchDirs: the same for the process list and the open files (variables, so set without export).
calm_ps; mkdir -p "$HOME/.cache/acme-run" "$HOME/.cache/acme-open"; touch -t 202001010000 "$HOME/.cache/acme-run" "$HOME/.cache/acme-open"
echo '{"scratchDirs":["~/.cache/acme-*"]}' > "$DEPLOYS_CONFIG/disk.json"
many="$(seq 1 300000)"
scratch() { (CONFIG_DIR="$DEPLOYS_CONFIG"; DEPLOYS_DISK_PS="$1"; DEPLOYS_DISK_LSOF="$2"; . lib/disk.sh; . lib/diskworktrees.sh; disk_transcript_days() { echo 3; }; disk_scratch_list 2>/dev/null) | grep -c '/acme-'; }
expect "scratch: both idle folders are listed" "$(scratch "" "")" 2
expect "scratch: in use or open, early in a long list" "$(scratch "node $HOME/.cache/acme-run/x.js
$many" "n$HOME/.cache/acme-open/log
$many")" 0
rm -rf "$HOME/.cache/acme-run" "$HOME/.cache/acme-open"; rm -f "$DEPLOYS_CONFIG/disk.json"
# repo-copies: a process whose folder is the first of many open ones.
git -C "$R/code/old" clone -q "$R/remotes/widget.git" widget-live 2>/dev/null; find "$R/code/old/widget-live" -exec touch -t 202001020304 {} +
printf '{"roots":["%s"]}' "$R/code" > "$DEPLOYS_CONFIG/clean.json"
copies() { json=1 cli disk clear repo-copies --json | jq '[.items[] | select(.path | endswith("/widget-live"))] | length'; }
cp "$tmp/bin/lsof" "$tmp/lsof.keep" 2>/dev/null || true
printf '#!/bin/bash\n' > "$tmp/bin/lsof"; chmod +x "$tmp/bin/lsof"
expect "repo-copies: the idle copy is listed" "$(copies)" 1
printf '#!/bin/bash\necho p1\necho "n%s"\nseq 1 300000 | sed "s|^|n/zzzz/|"\n' "$(cd "$R/code/old/widget-live" && pwd -P)" > "$tmp/bin/lsof"
expect "repo-copies: a process early in a long list keeps the copy" "$(copies)" 0
# The last look right before rm -rf: a git stand-in makes the clone busy while it fetches, after the list was made.
W="$R/code/old/widget-live"; printf '#!/bin/bash\n' > "$tmp/bin/lsof"; cp "$tmp/bin/lsof" "$tmp/lsof.calm"
printf '#!/bin/bash\necho p1\necho "n%s"\n' "$(cd "$W" && pwd -P)" > "$tmp/lsof.busy"
git -C "$W" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "local work"
real_git="$(command -v git)"
during_fetch() { printf '#!/bin/bash\ncase " $* " in *"/widget-live fetch "*) %s ;; esac\nexec "%s" "$@"\n' "$1" "$real_git" > "$tmp/bin/git"; chmod +x "$tmp/bin/git"; }
kept_again() {  # "<messages> <folder> <bundles left>" after one clear
  find "$W" -exec touch -t 202001020304 {} +; cp "$tmp/lsof.calm" "$tmp/bin/lsof"; : > "$DEPLOYS_CONFIG/disk/free.log"
  cli disk clear repo-copies --yes >/dev/null 2>&1
  echo "$(grep -c '/widget-live: used again$' "$DEPLOYS_CONFIG/disk/free.log") $([ -d "$W/.git" ] && echo kept) $(find "$DEPLOYS_CONFIG/disk/backup" -name 'widget-live-*.bundle' | wc -l | tr -d ' ')"
}
during_fetch "touch \"$W/a.txt\""; expect "repo-copies: a change after the list keeps the clone" "$(kept_again)" "1 kept 0"
during_fetch "cp \"$tmp/lsof.busy\" \"$tmp/bin/lsof\""; expect "repo-copies: a process after the list keeps the clone" "$(kept_again)" "1 kept 0"
rm -f "$tmp/bin/git"
calm_ps

# derived-data: DerivedData listed by project; --yes takes the folders of projects that are gone, --only one folder,
# nothing while Xcode or a build runs.
printf '#!/bin/bash\n' > "$tmp/bin/ps"
DD="$HOME/Library/Developer/Xcode/DerivedData"; rm -rf "$DD"; mkdir -p "$tmp/dd src/Live.xcodeproj" "$DD/ModuleCache.noindex"
dd_make() { fill "$DD/$1" 100; printf '<plist version="1.0"><dict>\n<key>WorkspacePath</key>\n<string>%s</string>\n</dict></plist>\n' "$2" > "$DD/$1/info.plist"; }
dd_make Live-abc "$tmp/dd src/Live.xcodeproj"; dd_make Gone-def "$tmp/nowhere/Gone.xcworkspace"; dd_make Away-ghi "/Volumes/no-such-drive/Away.xcodeproj"
dd_left() { ls "$DD" | tr '\n' ' '; }
expect "derived-data: listed by project, gone ones marked" "$(json=1 cli disk clear derived-data --json | jq -r '[.items[] | "\(.name)=\(.gone)"] | sort | join(",")')" "Away=false,Gone=true,Live=false"
expect "derived-data: the list deletes nothing" "$(dd_left)" "Away-ghi Gone-def Live-abc ModuleCache.noindex "
long_ps /usr/bin/xcodebuild
expect "derived-data: not while xcodebuild runs" "$(cli disk clear derived-data --yes >/dev/null 2>&1 && echo ran || echo refused) $(dd_left)" "refused Away-ghi Gone-def Live-abc ModuleCache.noindex "
printf '#!/bin/bash\n' > "$tmp/bin/ps"
expect "derived-data: an empty or unknown folder is refused" "$(cli disk clear derived-data --yes --only '' >/dev/null 2>&1 && echo ran || echo refused) $(cli disk clear derived-data --yes --only ../Live-abc >/dev/null 2>&1 && echo ran || echo refused)" "refused refused"
expect "derived-data: --yes takes only projects that are gone" "$(json=1 cli disk clear derived-data --yes --json | jq -c '{ok, count}') $(dd_left)" '{"ok":true,"count":1} Away-ghi Live-abc ModuleCache.noindex '
cli disk clear derived-data --yes --only Live-abc >/dev/null 2>&1
expect "derived-data: --only takes that one" "$(dd_left)" "Away-ghi ModuleCache.noindex "
calm_ps

[ "$fails" = 0 ] && echo "disk tests: all ok" || echo "disk tests: $fails failed"
exit "$fails"

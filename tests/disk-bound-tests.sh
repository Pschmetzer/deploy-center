#!/bin/bash
# Nothing in `deploys disk`, `clean` and `repos cleanup` waits for ever (lib/diskbound.sh): with a find, du or lsof that
# hangs, a check before a deletion says "stays", a size says "unknown", and a background run ends with all it started.
# Temp folders and fake commands only. Run: tests/disk-bound-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
yn() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
export HOME="$tmp/home" DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME/Library" "$DEPLOYS_CONFIG/disk" "$DEPLOYS_CONFIG/perf"
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n' > "$HOME/.gitconfig"
export CONFIG_DIR="$DEPLOYS_CONFIG" DISK_DIR="$DEPLOYS_CONFIG/disk" PERF_DIR="$DEPLOYS_CONFIG/perf"
export DEPLOYS_DISK_FIND_SECS=1 DEPLOYS_DISK_DU_SECS=1 DEPLOYS_DISK_LSOF_SECS=1
die() { echo "$*" >&2; exit 1; }
tmp_base() { echo "$tmp"; }
pid_alive() { kill -0 "$1" 2>/dev/null; }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
for l in x-joblock disk diskworktrees clean diskextra diskapps diskjunk diskarchive diskcopies disklarge diskidle diskcompress diskdedupe diskgitshare diskmap repos x-pgidle perfmaint; do
  # shellcheck source=/dev/null
  . "lib/$l.sh"
done
journal_add() { :; }
disk_free_kb() { echo 1000; }

# slow <name>: a folder for PATH in which this program hangs.
slow() { local d="$tmp/slow-$1"; mkdir -p "$d"; printf '#!/bin/bash\nexec sleep 30\n' > "$d/$1"; chmod +x "$d/$1"; echo "$d"; }
sfind="$(slow find)"; sdu="$(slow du)"; slsof="$(slow lsof)"
start=$SECONDS

# --- the helpers ----------------------------------------------------------------------------------------------------
mkdir -p "$tmp/a" "$tmp/opt"; dd if=/dev/zero of="$tmp/a/f" bs=1024 count=64 2>/dev/null
touch -t 202001010000 "$tmp/a/f" "$tmp/a"
expect "size: measured" "$(yn disk_kb_fits "$(disk_kb "$tmp/a")" 200)" yes
expect "size: du hangs, unknown" "$(PATH="$sdu:$PATH" disk_kb "$tmp/a")" "?"
expect "size: a path that is not there, unknown" "$(disk_kb "$tmp/none")" "?"
expect "size: no paths are 0" "$(printf '' | disk_sum_kb)" 0
expect "size: a name that looks like an option" "$(cd "$tmp/opt" && : > ./--help && yn disk_kb_fits "$(disk_kb --help)" 10)" yes
expect "size: unknown fits no limit" "$(yn disk_kb_fits '?' 999999)" no
expect "size: unknown in a text line" "$(printf '?\n1048576\n' | awk "$DISK_GB_AWK"'{ print gb($1) }' | tr -s ' ' | tr '\n' '|')" " ? GB| 1.0 GB|"
expect "size: unknown in JSON" "$(jq -nc "$DISK_KB_JQ"'["?", "12"] | map(kbof)')" '[{"kb":0,"sizeUnknown":true},{"kb":12}]'
expect "changed lately: no" "$(yn disk_recent 3 "$tmp/a")" no
expect "changed lately: the search hangs, so yes" "$(PATH="$sfind:$PATH" yn disk_recent 3 "$tmp/a")" yes

# A Go program (docker, gitleaks, osv-scanner, glab) ignores SIGALRM: the limit has to end it all the same.
mkdir -p "$tmp/go"; printf '#!/bin/bash\ntrap "" ALRM\nexec sleep 30\n' > "$tmp/go/docker"; chmod +x "$tmp/go/docker"
s=$SECONDS; rc=0; PATH="$tmp/go:$PATH" disk_limit 1 docker info || rc=$?
expect "limit: a program that ignores SIGALRM is ended" "$rc $([ $((SECONDS - s)) -lt 15 ] && echo soon)" "124 soon"
s=$SECONDS; rc=0; ( . lib/perfdocker.sh; PATH="$tmp/go:$PATH" perfdocker_to 1 docker ps ) || rc=$?
expect "limit: the same for the performance agent" "$rc $([ $((SECONDS - s)) -lt 15 ] && echo soon)" "124 soon"
expect "limit: output and status come through" "$(disk_limit 5 sh -c 'echo out; exit 3'; echo $?)" "out
3"
expect "limit: a program that is not there" "$(disk_limit 5 "$tmp/none" 2>/dev/null; echo $?)" 127
expect "no Go program behind alarm and exec" "$(grep -nE "alarm shift; exec" deploys lib/*.sh providers/*.sh | grep -E 'gitleaks|osv-scanner|docker|glab|CHECK_TIMEOUT|"\$d"')" ""

# --- checks before a deletion ---------------------------------------------------------------------------------------
expect "junk: idle" "$(yn disk_junk_idle "$tmp/a" 30)" yes
expect "junk: the search hangs, not idle" "$(PATH="$sfind:$PATH" yn disk_junk_idle "$tmp/a" 30)" no
expect "junk: lsof hangs, no list of open files" "$(PATH="$slsof:$PATH" yn disk_junk_open_files)" no

git init -q "$tmp/repo"; git -C "$tmp/repo" commit -qm a --allow-empty
find "$tmp/repo" -exec touch -h -t 202001010000 {} + 2>/dev/null
nocount() { git() { case " $* " in *" rev-list "*) return 128 ;; esac; command git "$@"; }; disk_idle_git "$tmp/repo" | cut -f1,2; }
expect "idle: commits git cannot count keep the folder" "$(nocount)" "$(printf 'unchecked\tunpushed commits in .')"
expect "clean: idle checkout" "$(yn clean_recent "$tmp/repo" 7)" no
expect "clean: the search hangs, in use" "$(PATH="$sfind:$PATH" yn clean_recent "$tmp/repo" 7)" yes
expect "repos: idle checkout" "$(REPOS_IDLE_MIN=60 yn repos_recent "$tmp/repo")" no
expect "repos: the search hangs, in use" "$(REPOS_IDLE_MIN=60 PATH="$sfind:$PATH" yn repos_recent "$tmp/repo")" yes
expect "repos: lsof hangs, in use" "$(unset DEPLOYS_REPOS_NO_LSOF; REPOS_CWDS="" PATH="$slsof:$PATH" yn repos_in_use "$tmp/repo")" yes

git init -q "$tmp/keep"; printf 'local.db\n' > "$tmp/keep/.gitignore"; echo x > "$tmp/keep/local.db"
expect "archive: ignored files to keep" "$(disk_archive_keep "$tmp/keep")" local.db
expect "archive: their size is unknown, no archive" "$(PATH="$sdu:$PATH" yn disk_archive_keep "$tmp/keep")" no

expect "large files: lsof hangs, in use" "$(PATH="$slsof:$PATH" yn disk_listed_busy large "$tmp/a/f")" yes
expect "compress: lsof hangs, no plan" "$(PATH="$slsof:$PATH" yn disk_compress_plan)" no
expect "compress: a failed plan is not kept" "$(PATH="$slsof:$PATH" yn disk_compress_cached 1; [ ! -e "$DISK_DIR/compress.tsv" ] || echo kept)" no

# Hugging Face: old revisions go only with a whole list of refs and links.
hf="$tmp/hub/models--acme--tiny"; mkdir -p "$hf/refs" "$hf/blobs" "$hf/snapshots/aaaaaaa" "$hf/snapshots/bbbbbbb"
echo aaaaaaa > "$hf/refs/main"; echo 1 > "$hf/blobs/one"; echo 2 > "$hf/blobs/two"
ln -s ../../blobs/one "$hf/snapshots/aaaaaaa/w"; ln -s ../../blobs/two "$hf/snapshots/bbbbbbb/w"
expect "hf-old: the old revision and its blob" "$(disk_hf_old_paths "$hf" | sed 's#.*/##' | tr '\n' ' ')" "bbbbbbb two "
real_find="$(command -v find)"
for what in incomplete refs snapshots; do
  mkdir -p "$tmp/part-$what"
  # shellcheck disable=SC2016  # the $ belong to the script this writes
  printf '#!/bin/bash\ncase "$*" in *%s*) exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$what" "$real_find" > "$tmp/part-$what/find"; chmod +x "$tmp/part-$what/find"
  expect "hf-old: the search for $what hangs, nothing goes" "$(PATH="$tmp/part-$what:$PATH" disk_hf_old_paths "$hf")" ""
done

# Apps: one that a slow search did not reach must not look removed.
mkdir -p "$tmp/apps/Tool.app/Contents" "$tmp/half"; echo x > "$tmp/apps/Tool.app/Contents/Info.plist"
disk_junk_plist() { echo com.example.tool; }
lsappinfo() { :; }   # not the apps that really run on this Mac
printf '#!/bin/bash\n"%s" "\x24@"\nexec sleep 30\n' "$real_find" > "$tmp/half/find"; chmod +x "$tmp/half/find"
expect "leftovers: the installed apps" "$(DEPLOYS_APP_ROOTS="$tmp/apps" disk_installed_ids 2>/dev/null)" com.example.tool
expect "leftovers: half a list of apps is none" "$(DEPLOYS_APP_ROOTS="$tmp/apps" PATH="$tmp/half:$PATH" disk_installed_ids 2>/dev/null)" ""

# An idle folder whose repositories or mentions could not all be searched is no candidate.
mkdir -p "$tmp/idle/old-run" "$tmp/late"; echo x > "$tmp/idle/old-run/f"
printf '#!/bin/bash\nkill -ALRM $$\n' > "$tmp/late/find"; chmod +x "$tmp/late/find"   # as when the time ran out
expect "idle: the repositories could not be listed" "$(PATH="$tmp/late:$PATH" disk_idle_git "$tmp/idle/old-run")" "unchecked	git repositories	0"
printf 'place\t%s\t\n' "$tmp/idle" > "$tmp/scan"; echo old-run > "$tmp/names"
expect "idle: mentions, all searched" "$(disk_idle_refs "$tmp/scan" "$tmp/names")" ""
expect "idle: mentions, out of time" "$(PATH="$tmp/late:$PATH" disk_idle_refs "$tmp/scan" "$tmp/names")" "old-run	?"
: > "$tmp/index"; printf 'old-run\t?\n' > "$tmp/refs"
expect "idle: then it stays" "$(disk_idle_rate "$tmp/idle/old-run" "$tmp/index" "$tmp/refs" | jq -r '"\(.rating), \(.reasons[0].text), \(.goes | length)"')" "red, the search for code that names it ran out of time, 0"

# A change git status does not show keeps the folder, too.
git init -q "$tmp/idle/marked"; echo a > "$tmp/idle/marked/a"; git -C "$tmp/idle/marked" add a; git -C "$tmp/idle/marked" commit -qm a
git -C "$tmp/idle/marked" update-index --skip-worktree a; echo local-key > "$tmp/idle/marked/a"
expect "idle: a hidden change counts as a git change" "$(disk_idle_git "$tmp/idle/marked" | grep -c '^git-changes')" 1

# A Postgres in a scratchpad keeps running when the look for recent files does not end.
mkdir -p "$tmp/s/scratchpad/pg" "$tmp/s/scratchpad/w"
expect "postgres: nothing changed lately" "$(yn pgidle_session_uses "$tmp/s/scratchpad/pg" 60 "")" no
expect "postgres: the search hangs, in use" "$(PATH="$sfind:$PATH" yn pgidle_session_uses "$tmp/s/scratchpad/pg" 60 "")" yes

# --- what the lists say ---------------------------------------------------------------------------------------------
mkdir -p "$HOME/Library/Application Support/MobileSync/Backup/dev1"
expect "backups: size unknown in JSON" "$(export json=1; PATH="$sdu:$PATH" disk_ios_backups_main --json | jq -c '[.kb, .items[0].kb, .items[0].sizeUnknown]')" '[0,0,true]'
expect "backups: size unknown in the text" "$(export json=0; PATH="$sdu:$PATH" disk_ios_backups_main | grep -c 'size of 1 is unknown\|  ? GB')" 2

# --- one run at a time, each with an end ----------------------------------------------------------------------------
sleep 60 & live=$!
echo "$live" > "$DISK_DIR/map.pid"; expect "scan: a running one holds the next" "$(yn disk_scan_runs)" yes
touch -t 202001010000 "$DISK_DIR/map.pid"; expect "scan: a pid older than any run is another program's" "$(yn disk_scan_runs)" no
kill "$live" 2>/dev/null; wait "$live" 2>/dev/null
echo "$live" > "$DISK_DIR/map.pid"; expect "scan: a dead one does not" "$(yn disk_scan_runs)" no

# The weekly upkeep: the lock of a run that died does not stop it for good.
perf_maint_conf() { echo '{"enabled":true,"everyDays":7}'; }; perf_now() { date +%s; }; perf_stamp() { echo 0; }
echo '{"level":"green"}' > "$PERF_DIR/status.json"
mkdir -p "$PERF_DIR/maint.lock"; echo "$live" > "$PERF_DIR/maint.lock/pid"
expect "upkeep: a dead run's lock" "$(yn perf_maint_due)" yes
echo $$ > "$PERF_DIR/maint.lock/pid"
expect "upkeep: a running one's lock" "$(yn perf_maint_due)" no

# A whole run: ended after its time, with the programs it started, also one that ignores TERM; its own trap still runs.
cat > "$tmp/deploys" <<'S'
#!/bin/bash
trap 'echo unlocked >> "$OUT/trap"; exit 1' TERM
case "$1" in quick) echo "$2"; exit 3 ;; esac
sleep 300 & echo $! >> "$OUT/pids"
bash -c 'trap "" TERM; echo $$ >> "$OUT/pids"; while :; do sleep 1; done' &
wait
S
export SELF="$tmp/deploys" OUT="$tmp/out1"; mkdir -p "$OUT"
expect "run: output and exit code pass" "$(disk_run_limited quick hello; echo $?)" "hello
3"
expect "run: ended after its time" "$(DEPLOYS_BG_MAX_SECS=1 disk_run_limited hang 2>/dev/null; echo $?)" 124
expect "run: gave back its lock" "$(cat "$OUT/trap" 2>/dev/null)" unlocked
# A killed one that nobody collected yet (Z) is gone too.
sleep 0.2; left=""; for p in $(cat "$OUT/pids"); do case "$(ps -o stat= -p "$p" 2>/dev/null)" in ''|Z*) ;; *) left="$left $p" ;; esac; done
expect "run: its children are gone" "$left" ""
OUT="$tmp/out2"; mkdir -p "$OUT"; DEPLOYS_BG_MAX_SECS=1 disk_detach "$tmp/log" hang; wait
expect "background run: the same" "$(cat "$OUT/trap" 2>/dev/null) $(grep -c 'stopped after 1 seconds' "$tmp/log")" "unlocked 1"

[ $((SECONDS - start)) -lt 120 ] && ok "nothing waited for a hanging program" || fail "nothing waited for a hanging program" "$((SECONDS - start)) s"

# --- no new unlimited call ------------------------------------------------------------------------------------------
# A find, du -s or lsof in these files goes through lib/diskbound.sh. Not a deletion itself (the run's limit ends it) and
# not a look at one file (-maxdepth 0).
expect "no unlimited find, du or lsof" "$(grep -nE '(^|[^A-Za-z_./-])(find "?[$~/.]|du -[a-z]*s|lsof -)' lib/disk*.sh lib/clean.sh lib/repos.sh |
  grep -vE '^[^:]*:[0-9]+:[[:space:]]*#|^lib/diskbound.sh:|disk_limit |alarm shift|-exec rm|-maxdepth 0')" ""

[ "$fails" -eq 0 ] && echo "All disk time limit tests passed." || { echo "$fails failed"; exit 1; }

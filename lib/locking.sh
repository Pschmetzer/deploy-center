# shellcheck shell=bash
# lib/locking.sh: file locks and process checks, sourced by deploys (first of the libs; par_fn comes from deploys).
# The system's stat on macOS and BSD: -f only (a stat -c there fails first, a second process for every call; file_lock asks
# for each lock). Another stat first in PATH (GNU coreutils) means the file system by -f, so it is asked with -c.
case "${OSTYPE:-}:$(command -v stat)" in
  darwin*:/usr/bin/stat|freebsd*:/usr/bin/stat|openbsd*:/usr/bin/stat) mtime() { stat -f %m "$1"; } ;;
  *) mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; } ;;
esac
# A process id that lives: kill -0 answers "not permitted" (EPERM) for another user's process, which is alive all the same.
pid_alive() { kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1; }

# A lock (file or folder) older than <seconds> is taken away, and only that one: it is renamed
# to a name of its own first (one rename wins), and if what was moved is not the stale lock that
# was judged (a new holder made it in between), it is given back without ever overwriting one.
lock_clear_stale() {  # lock_clear_stale <path> <seconds>
  local f="$1" m t h="" o; [ -e "$f" ] || return 0
  m="$(mtime "$f" 2>/dev/null)" || return 0
  # A folder lock whose holder (owner or pid file) is gone is stale at once, however young: a killed run never blocks.
  if [ -d "$f" ]; then o="$(cat "$f/owner" 2>/dev/null || cat "$f/pid" 2>/dev/null || true)"
    case "$o" in ''|*[!0-9]*) [ $(( $(date +%s) - m )) -ge "$2" ] || return 0 ;; *) pid_alive "$o" && { [ $(( $(date +%s) - m )) -ge "$2" ] || return 0; } ;; esac
  else [ $(( $(date +%s) - m )) -ge "$2" ] || return 0; fi
  # A file lock names its holder (file_lock writes the pid in it): one that still lives is slow, not gone (a journal write on a
  # slow disk), and keeps the lock for up to six times the limit (at least a minute); only after that is it taken. A pid that
  # another program got since is no longer the holder after that wait.
  # A folder lock names its holder in an owner or pid file (ad_lock, job_lock): the same rule.
  if [ -f "$f" ]; then h="$(cat "$f" 2>/dev/null || true)"
  elif [ -d "$f" ]; then h="$(cat "$f/owner" 2>/dev/null || cat "$f/pid" 2>/dev/null || true)"; fi
  case "$h" in ''|*[!0-9]*) ;; *) if pid_alive "$h" && [ $(( $(date +%s) - m )) -lt $(( $2 * 6 > 60 ? $2 * 6 : 60 )) ]; then return 0; fi ;; esac
  t="$f.stale.$$.$RANDOM"
  mv "$f" "$t" 2>/dev/null || return 0
  if [ "$(mtime "$t" 2>/dev/null)" = "$m" ]; then rm -rf "$t"; return 0; fi
  if [ -d "$t" ]; then mkdir "$f" 2>/dev/null || true; rmdir "$t" 2>/dev/null || true
  else ln "$t" "$f" 2>/dev/null; rm -f "$t"; fi
  return 0
}
# A short lock for a small file that two runs may rewrite at once (counts, lists): waited for five
# seconds at most, taken over after <stale> seconds (0: never), and without it the write still
# happens (as before). No trap: callers unlock themselves, so AF_RUN_LOCK's trap stays theirs.
file_lock() {  # file_lock <file> [stale seconds, default 10]; then file_unlock <file>
  local i=0
  [ "${2:-10}" = 0 ] || lock_clear_stale "$1.lock" "${2:-10}"
  # A lock file made by the shell itself (noclobber: open with O_EXCL), not by mkdir: the Rust
  # coreutils of Ubuntu 26.04 answer a mkdir of an existing folder with success when two run at once.
  while [ "$i" -lt 50 ]; do ( set -C; echo "$$" > "$1.lock" ) 2>/dev/null && return 0; i=$((i + 1)); sleep 0.1; done
  return 1
}
# Only our own lock goes: one taken over from a slow holder (and now another run's) stays theirs. A lock without a pid
# (an older version made it) goes as before.
file_unlock() {
  local h; h="$(cat "$1.lock" 2>/dev/null || true)"
  case "$h" in ''|*[!0-9]*|"$$") rm -rf "$1.lock" 2>/dev/null || true ;; esac
  return 0
}
par_fn mtime   # team_fetch_one runs under xargs

# proc_descendants <pid>: every process below <pid>, deepest first, from ONE reading of the process table (a pgrep per level
# started many processes and raced against new children). Nothing when there are none.
proc_descendants() {
  ps -A -o pid= -o ppid= 2>/dev/null | awk -v root="$1" '
    { kids[$2] = kids[$2] " " $1 }
    function walk(p,   n, a, i) { n = split(kids[p], a, " "); for (i = 1; i <= n; i++) { walk(a[i]); print a[i] } }
    END { walk(root) }'
}
# sha256_stdin: the SHA-256 of stdin, as the hex word only (sha256sum, else shasum -a 256; nothing when neither exists).
sha256_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -d' ' -f1; fi
}

# journal_own_start <platform> <name> <fn> [<args>]: `<p> deploy` in a provider's own wording (vercel, render, hook),
# journaled like every start. Not captured, so --wait keeps printing as it goes. Returns the start's exit code.
journal_own_start() {
  local p="$1" name="$2" rc=0; shift 2
  set +e; ( set -e; "$@" ); rc=$?; set -e
  shift
  if [ "$rc" = 0 ]; then journal_cli "$p" "$name" other "Started from the terminal"
  elif [[ " $* " == *" --wait "* ]]; then journal_cli "$p" "$name" failed "deploy --wait failed (exit $rc): the start or the build"
  else journal_start_failed "$p" "$name" "deploy: the start failed" || true; fi
  return "$rc"
}

# A start refused by start_lock ("<name> is being started already (try again in N s)") is no failed build: the start
# that holds the lock is under way. start_lock leaves a mark for this process; the callers journal such a start as
# "skipped", not "failed", so it does not count in `deploys failing`, the digest or autofix.
start_busy_file() { echo "${CONFIG_DIR:-${TMPDIR:-/tmp}}/locks/busy-$$"; }
start_busy_mark() { mkdir -p "$(dirname "$(start_busy_file)")" 2>/dev/null; printf '%s\n' "$1" > "$(start_busy_file)" 2>/dev/null || true; }
# A mark older than five minutes is left over from another run with the same process id: not this start's.
start_busy_is() { local f m; f="$(start_busy_file)"; [ -f "$f" ] && m="$(mtime "$f" 2>/dev/null)" && [ $(( $(date +%s) - m )) -lt 300 ]; }
# journal_start_failed <platform> <name> <detail>: "skipped" (and exit 0) when the start lock refused it, else "failed" (exit 1).
journal_start_failed() {
  local f m; f="$(start_busy_file)"
  if start_busy_is; then
    m="$(head -n 1 "$f" 2>/dev/null)"; rm -f "$f"
    journal_cli "$1" "$2" skipped "Not started: ${m:-another start of it is under way} (not a build failure)"; return 0
  fi
  rm -f "$f" 2>/dev/null; journal_cli "$1" "$2" failed "$3"; return 1
}

# journal_drain <journal>: the entries written aside while another run held the lock (<journal>.pending) go to the end
# of the journal, each linked to the line before it. Only for the holder of the journal's lock: that is what keeps two
# lines from getting the same prevHash. What cannot be appended stays in <journal>.draining for the next holder.
journal_drain() {
  local f="$1" d="$1.draining" line out="" prev="" one n=0
  [ -s "$d" ] || { [ -s "$f.pending" ] && mv -f "$f.pending" "$d" 2>/dev/null; } || return 0
  [ ! -s "$f" ] || { [ -z "$(tail -c 1 "$f" 2>/dev/null | tr -d '\n')" ] || printf '\n' >> "$f" 2>/dev/null; prev="$(tail -n 1 "$f" | sha256_stdin)" || prev=""; }
  while IFS= read -r line || [ -n "$line" ]; do
    one="$(printf '%s' "$line" | jq -c --arg h "$prev" 'select(type == "object") | .prevHash = (if $h == "" then null else $h end)' 2>/dev/null)" && [ -n "$one" ] || continue
    out="$out$one"$'\n'; n=$((n + 1))
    prev="$(printf '%s\n' "$one" | sha256_stdin)" || prev=""
  done < "$d"
  if [ "$n" -gt 0 ]; then printf '%s' "$out" >> "$f" 2>/dev/null || return 0; journal_head "$f" "${one:-}"; fi
  rm -f "$d"
}
# journal_head <journal> <line>: the hash of the line just written goes to <journal>.head (mode 600): `journal verify`
# and `doctor` find a journal whose end was cut off (a chain cannot show that). Only the hash, nothing else.
journal_head() {
  local hasher; hasher="$(journal_hasher)"
  [ -n "$2" ] && [ -n "$hasher" ] || return 0
  ( umask 077; printf '%s\n' "$2" | $hasher | cut -d' ' -f1 > "$1.head.$$" 2>/dev/null && mv -f "$1.head.$$" "$1.head" 2>/dev/null ) || rm -f "$1.head.$$" 2>/dev/null
}

# journal_finish <platform> <name> <watch exit> <seconds> <deployId> <sha> <project id>: how a deploy that was waited for ended,
# with the time it took. A second line beside the "Started …" one, marked followUp so it is not counted as another
# deploy. Only for an end that was seen: 0 live, 1 failed or cancelled; a time-out (3, 4) says nothing.
journal_finish() {
  local r w
  [ "${DEPLOYS_CALLER:-}" != app ] && [ -z "${DEPLOYS_NO_JOURNAL:-}" ] || return 0
  case "$3" in
    0) r=live; w="Live" ;;
    1) r=failed; w="Did not go live"
       case "$( ("${1}_status" "$7" "$5" </dev/null) 2>/dev/null | cut -f2)" in canceled) r=cancelled; w="Cancelled" ;; esac ;;
    *) return 0 ;;
  esac
  journal_add "$1" "$2" "$r" "$w after ${4} s ($5)" "$(jq -nc --argjson s "$4" --arg d "$5" --arg c "$6" '{followUp:true, seconds:$s, deployId:$d} + (if $c == "" then {} else {sha:$c} end)' 2>/dev/null)" 2>/dev/null || true
}

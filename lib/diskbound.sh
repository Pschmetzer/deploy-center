# shellcheck shell=bash
# lib/diskbound.sh — every search, size and background run of `deploys disk` and `deploys clean` ends (lib/disk*.sh,
# lib/clean.sh). A database folder with millions of files, a dead network volume or a hanging tool held such a run for
# days, and the next one piled up on it. Two rules for everything that uses these:
#   a check before a deletion that runs out of time counts as "in use": the item stays
#   a size that could not be measured is "?", never 0 (awk adds a "?" as nothing, so a sum is what is known; disk_kb_note says how many are not)
# Limits in seconds: DEPLOYS_DISK_FIND_SECS (20) per search, DEPLOYS_DISK_DU_SECS (60) per size, DEPLOYS_DISK_LSOF_SECS
# (30) for the list of open files, DEPLOYS_BG_MAX_SECS (21600) for a whole background run.
# Sourced by lib/disk.sh and lib/clean.sh.

disk_secs() { case "${1:-}" in ''|*[!0-9]*|0) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }  # disk_secs <value> <default>

# disk_limit <seconds> <program> <args...>: its output and status, 124 when the time ran out (perl waits and kills it, else
# timeout(1); without both it runs unbounded). For one program that starts no others. Not `alarm` and `exec`: a Go program
# (docker) ignores SIGALRM and ran on for as long as it liked.
disk_limit() {
  local t="$1" rc=0; shift
  if command -v perl >/dev/null 2>&1; then perl -e 'my $t = shift; my $p = fork(); defined $p or exit 127;
      if (!$p) { exec { $ARGV[0] } @ARGV; exit 127 }
      $SIG{ALRM} = sub { kill "KILL", $p; exit 124 }; $SIG{$_} = sub { kill "TERM", $p; exit 143 } for qw(TERM HUP INT);
      alarm $t; waitpid $p, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$t" "$@" || rc=$?
  elif command -v timeout >/dev/null 2>&1; then timeout "$t" "$@" || rc=$?
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$t" "$@" || rc=$?
  else command "$@" || rc=$?; fi
  [ "$rc" -lt 128 ] || rc=124
  return "$rc"
}

# disk_docker_last <docker> <args...>: the last line of a docker prune, at most DEPLOYS_DOCKER_PRUNE_SECS (600) seconds; 124
# when the engine did not answer in time. Through a file, not a pipe: a helper (buildx) that outlives the killed docker
# would keep the pipe open and the caller waiting.
disk_docker_last() {
  local out rc=0
  out="$(mktemp)" || return 1
  disk_limit "$(disk_secs "${DEPLOYS_DOCKER_PRUNE_SECS:-}" 600)" "$@" > "$out" 2>&1 || rc=$?
  if [ "$rc" = 124 ]; then echo "no answer in time: stopped"; else tail -n 1 "$out"; fi
  rm -f "$out"
  return "$rc"
}

# disk_find_limited <seconds> <find args...>: find's output; 124 when the time ran out (what was found until then is
# printed). A cache folder with millions of files must not hold a run for hours.
disk_find_limited() { local t="$1"; shift; disk_limit "$t" nice -n 19 find "$@" 2>/dev/null; }
# disk_find <find args...>: the same with the usual limit, for lists of candidates (a short list only means less goes).
disk_find() { disk_find_limited "$(disk_secs "${DEPLOYS_DISK_FIND_SECS:-}" 20)" "$@"; }
# disk_found <find args...>: 0 when the search finds something, or did not get to the end: then nothing may be deleted.
disk_found() {
  local out rc=0
  out="$(disk_find "$@" -print -quit)" || rc=$?
  [ -n "$out" ] || [ "$rc" = 124 ]
}
# disk_recent <days> <path>: 0 when something below <path> changed within <days> days, or when that could not be told.
disk_recent() { disk_found "$2" -mtime "-$1"; }

# disk_lsof <lsof args...>: lsof's output, without its warnings; fails when lsof fails or runs out of time (a dead
# network volume hangs it). Every caller leaves things alone then: without the list everything would look unused.
disk_lsof() { disk_limit "$(disk_secs "${DEPLOYS_DISK_LSOF_SECS:-}" 30)" lsof "$@" 2>/dev/null; }

# disk_du <seconds> <path>...: "<kb> <timedOut 0|1>" — what du finished in time.
disk_du() {
  local t="$1" out rc=0; shift
  [ $# -gt 0 ] || { echo "0 0"; return 0; }
  out="$(disk_limit "$t" nice -n 19 du -sk "$@" 2>/dev/null)" || rc=$?
  printf '%s %s\n' "$(printf '%s\n' "$out" | awk '{s+=$1} END{print s+0}')" "$([ "$rc" = 124 ] && echo 1 || echo 0)"
}

# disk_sum0_kb: the KB of all paths on stdin (NUL-separated) together, 0 without any; "?" when du ran out of time or
# measured none of them. du runs as a child whose output goes through perl: also one that cannot be ended (stuck in the
# kernel on a dead volume) does not hold up the caller.
disk_sum0_kb() {
  local t; t="$(disk_secs "${DEPLOYS_DISK_DU_SECS:-}" 60)"
  if command -v perl >/dev/null 2>&1; then
    perl -MPOSIX -e '
      my $t = shift; my @p = do { local $/ = "\0"; map { chomp; $_ } <STDIN> }; my ($s, $n, $pid, $any) = (0, 0, 0, scalar @p);
      $SIG{ALRM} = sub { kill "KILL", $pid if $pid; syswrite STDOUT, "?\n"; POSIX::_exit(0) };
      alarm $t;
      while (my @b = splice @p, 0, 500) {
        $pid = open(my $h, "-|"); last unless defined $pid;
        if (!$pid) { open STDERR, ">", "/dev/null"; exec "nice", "-n", "19", "du", "-sk", "--", @b or POSIX::_exit(127) }
        while (<$h>) { if (/^\s*(\d+)\s/) { $s += $1; $n++ } }
        close $h; $pid = 0;
      }
      print $any && !$n ? "?" : $s, "\n";' "$t"
    return 0
  fi
  local out rc=0 paths=() p
  while IFS= read -r -d '' p; do paths+=("$p"); done
  [ "${#paths[@]}" -gt 0 ] || { echo 0; return 0; }
  out="$(disk_du "$t" "${paths[@]}")" || rc=$?
  case "$rc:$out" in 0:"0 0"|*" 1") echo "?" ;; *) echo "${out% *}" ;; esac
}
disk_sum_kb() { tr '\n' '\0' | disk_sum0_kb; }        # the same for one path per line
disk_kb() { printf '%s\0' "$1" | disk_sum0_kb; }      # disk_kb <path>
# disk_kb_fits <kb> <limit>: whether a measured size is at most <limit>; an unknown one is not.
disk_kb_fits() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) [ "$1" -le "$2" ] ;; esac; }
# disk_kb_note <column>: " (the size of <n> is unknown: measuring took too long)" for a list on stdin, or nothing.
disk_kb_note() { awk -F'\t' -v c="$1" '$c == "?" { n++ } END { if (n) printf " (the size of %d is unknown: measuring took too long)", n }'; }
# For awk: a size column as "    1.2 GB", an unknown one as "      ? GB".
export DISK_GB_AWK='function gb(k) { return k == "?" ? "      ? GB" : sprintf("%7.1f GB", k / 1048576) }'
# For jq: a size field as {kb:<n>}; an unknown one as {kb:0, sizeUnknown:true} (kb stays a number for the apps).
export DISK_KB_JQ='def kbof: if . == "?" then {kb:0, sizeUnknown:true} else {kb:(tonumber? // 0)} end;'

# --- background runs --------------------------------------------------------------------------------------------------

# disk_run_limited [--detach] <deploys args...>: runs `deploys <args>` in a session of its own for at most
# DEPLOYS_BG_MAX_SECS seconds (6 hours), then ends it and everything it started (TERM, so it gives back its locks; what is
# left 10 seconds later KILL) with exit 124. A TERM to the waiting process is passed on the same way. --detach: the waiting
# process leaves this one's group too (launchd ends the rest of a job's group with the job). --own: the same at the usual
# priority (a run that waits for Claude). --max <seconds>: the default for a longer kind of run. --exec: in place of this shell,
# so a TERM from launchd reaches the run and not only the shell that waits for it.
disk_run_limited() {
  local d=0 pre=(nice -n 19) t max=21600 own="" ex=""
  while :; do case "${1:-}" in --own) own=1; shift ;; --exec) ex="exec"; shift ;; --max) max="$2"; shift 2 ;; *) break ;; esac; done
  t="$(disk_secs "${DEPLOYS_BG_MAX_SECS:-}" "$max")"
  # The lowest priority: background QoS on macOS (efficiency cores, throttled disk), else nice 19.
  if [ "${1:-}" = --detach ]; then d=1; shift; if command -v taskpolicy >/dev/null 2>&1; then pre=(taskpolicy -b); fi; else pre=(env); fi
  [ -z "$own" ] || d=1
  command -v perl >/dev/null 2>&1 || { DEPLOYS_BG_LIMITED=1 $ex "${pre[@]}" /bin/bash "${SELF:?}" "$@"; return; }
  DEPLOYS_BG_LIMITED=1 $ex perl -MPOSIX -e '
    my ($d, $t, $what) = splice @ARGV, 0, 3; POSIX::setsid() if $d; my $pid = fork(); defined $pid or die "fork: $!\n";
    if (!$pid) { POSIX::setsid(); exec { $ARGV[0] } @ARGV; print STDERR "$ARGV[0]: $!\n"; POSIX::_exit(127) }
    $0 = "deploy-center time limit";
    sub stop { $SIG{$_} = "IGNORE" for qw(TERM INT HUP ALRM); kill "TERM", -$pid;
      for (1 .. 100) { waitpid $pid, WNOHANG; last unless kill 0, -$pid; select undef, undef, undef, 0.1 }
      kill "KILL", -$pid; POSIX::_exit($_[0]) }
    $SIG{ALRM} = sub { print STDERR "deploys $what: stopped after $t seconds (DEPLOYS_BG_MAX_SECS)\n"; stop(124) };
    $SIG{$_} = sub { stop(143) } for qw(TERM INT HUP);
    alarm $t; waitpid $pid, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8);' \
    "$d" "$t" "$*" "${pre[@]}" /bin/bash "${SELF:?}" "$@"
}
# disk_detach <log> <deploys args>...: the same in the background, its output into <log>.
disk_detach() { local log="$1"; shift; disk_run_limited --detach "$@" </dev/null >> "$log" 2>&1 & }
# job_limited <deploys args...>: a run a scheduled job started (job_on sets DEPLOYS_LOG_ROTATE) goes on under a limit of 12
# hours. launchd starts no second run while one hangs, so without it one hanging run ended the schedule for good. The night
# queue has a limit per command and an end of its window.
job_limited() {
  [ "${DEPLOYS_LOG_ROTATE:-}" = 1 ] && [ -z "${DEPLOYS_BG_LIMITED:-}" ] && [ -n "${SELF:-}" ] || return 0
  case "${1:-}" in ''|night-queue) return 0 ;; esac
  disk_run_limited --exec --max 43200 "$@"
}
# disk_pid_runs <pid file>: whether the scan that wrote it still runs. One older than the longest run does not count: after a
# restart the number can be another program's.
disk_pid_runs() {
  local pid m; pid="$(cat "$1" 2>/dev/null)" || return 1
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null)" || return 1
  [ $(( $(date +%s) - m )) -le $(( $(disk_secs "${DEPLOYS_BG_MAX_SECS:-}" 21600) + 60 )) ]
}
# Whether any scan for the disk window runs (report, map, large files, idle folders): the next one waits for it.
disk_scan_runs() {
  local n; for n in report map large idle; do ! disk_pid_runs "$DISK_DIR/$n.pid" || return 0; done
  return 1
}

#!/bin/bash
# Every test suite CI runs, in one go, with a summary at the end. No network, no real projects.
# The list is tests/suites.txt.
#   tests/all.sh                   CLI, team, install, release, iPhone and (on macOS) app tests, plus integrations
#   tests/all.sh --quick           without the app, iPhone and integration tests (no Swift build, no node)
#   tests/all.sh --fast            without the suites flagged `slow` in tests/suites.txt (a run for working at the desk)
#   tests/all.sh --list            the suites that would run, one per line
#   tests/all.sh --only <name>     only the suites whose path contains <name> (e.g. --only team, --only release)
#   tests/all.sh --tag <tag>       only the suites with that tag in tests/suites.txt (cli, app, site, release, integrations, slow)
#   tests/all.sh --changed         only the suites whose sources changed against origin/main (CHANGED_BASE=<ref> to compare elsewhere;
#                                  CHANGED_FILES="<paths, one per line>" instead of git, for tests)
#   tests/all.sh --changed --why   also say which changed file and which line of tests/suites-map.txt picked each suite
#   tests/all.sh --jobs N|auto     N suites at a time (default 1; `auto` is the number of cores, at most 4, the RAM rule of docs/PERF.md).
#                                  A job list, not batches: a free slot takes the next suite at once, the longest of the last runs first.
#                                  Each suite runs with its own HOME and temp folder as always, its output is kept and printed when it
#                                  ends. A suite that binds a fixed port or writes into the repo should not run next to another
#   tests/all.sh --fail-fast       stop after the first failed suite (running ones finish, no new one starts)
#   tests/all.sh --timeout N       a suite that runs longer than N seconds is stopped and counts as failed (default 600, 0 = off;
#                                  DEPLOYS_TEST_SUITE_TIMEOUT sets the default)
#   tests/all.sh --junit FILE      also write the result as JUnit XML, one test case per suite
#   tests/all.sh --slowest N       list the N slowest suites of this run
#   tests/all.sh --update-baseline write tests/ok-baseline.txt from this run (80 % of each suite's `ok` lines)
#   tests/all.sh --tz ZONE         run the suites under TZ=ZONE (e.g. Pacific/Auckland); --locale NAME under LC_ALL=NAME (e.g. de_DE.UTF-8):
#                                  date and decimal-comma slips show up early. Both together are a good second run
#   tests/all.sh --bash PATH       run the suites with another bash (the macOS /bin/bash 3.2 and a bash 5 from Homebrew)
#   tests/all.sh --sandbox-net     (macOS) run each suite under sandbox-exec with outgoing network refused except this Mac: a test that
#                                  goes around the dead proxy of tests/isolate.sh (--noproxy, nc) fails instead of reaching a host
# A suite listed in tests/quarantine.txt (one path per line, with a reason after it) that fails is run once more; passing the second
# time is said in the summary ("flaky") and counts as passed, failing again counts as failed. scripts/flaky-check.sh finds the candidates.
# A suite fails when it prints no `ok` line at all (a silent early exit), or fewer than its line in tests/ok-baseline.txt asks for
# (a test that is skipped quietly). A suite whose output is not `ok` lines carries the flag `nook` in tests/suites.txt.
# The summary lists the time, the `ok` lines and the skipped cases (`skip` lines) per suite; a suite that took more than twice its
# median of the last runs (kept in ~/.cache/deploy-center/suite-times.txt, DEPLOYS_TEST_TIMES for another file) is named.
# In GitHub Actions the summary is also written to the job summary.
# The integration tests need `npm ci` in integrations/mcp and integrations/vscode for their full run.
_real_home="$HOME" _start_pwd="$PWD"
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
# No suite may reach the real vercel CLI (a suite with a stand-in of its own puts it before this one).
export PATH="$PWD/tests/stubs:$PATH"
bash_bin=bash tz="" locale_name="" sandbox_net=0
quick=0 list=0 only="" changed=0 jobs=1 why=0 failfast=0 fast=0 tag="" junit="" slowest=0 update_baseline=0
limit="${DEPLOYS_TEST_SUITE_TIMEOUT:-600}"
# (DEPLOYS_TEST_SUITES and DEPLOYS_TEST_OK_BASELINE name other lists, for the tests of this script)
suites_file="${DEPLOYS_TEST_SUITES:-tests/suites.txt}" baseline_file="${DEPLOYS_TEST_OK_BASELINE:-tests/ok-baseline.txt}"
cores() { getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1; }
num() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }
while [ $# -gt 0 ]; do
  case "$1" in
    --quick) quick=1 ;;
    --fast) fast=1 ;;
    --list) list=1 ;;
    --changed) changed=1 ;;
    --why) why=1 ;;
    --fail-fast) failfast=1 ;;
    --update-baseline) update_baseline=1 ;;
    --sandbox-net) sandbox_net=1 ;;
    --tz) [ $# -ge 2 ] || { echo "all.sh: --tz needs a zone name" >&2; exit 2; }; tz="$2"; shift ;;
    --locale) [ $# -ge 2 ] || { echo "all.sh: --locale needs a locale name" >&2; exit 2; }; locale_name="$2"; shift ;;
    --bash) [ $# -ge 2 ] && [ -x "$(command -v "$2")" ] || { echo "all.sh: --bash needs a bash that runs" >&2; exit 2; }; bash_bin="$(command -v "$2")"; shift ;;
    --jobs)
      if [ "${2:-}" = auto ]; then jobs="$(cores)"; [[ "$jobs" =~ ^[1-9][0-9]*$ ]] || jobs=1; [ "$jobs" -le 4 ] || jobs=4
      else [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || { echo "all.sh: --jobs needs a number, 1 or more, or auto" >&2; exit 2; }; jobs="$2"; fi
      shift ;;
    --timeout) num "${2:-}" || { echo "all.sh: --timeout needs a number of seconds (0 = off)" >&2; exit 2; }; limit="$2"; shift ;;
    --slowest) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || { echo "all.sh: --slowest needs a number, 1 or more" >&2; exit 2; }; slowest="$2"; shift ;;
    --junit) [ $# -ge 2 ] || { echo "all.sh: --junit needs a file name" >&2; exit 2; }; junit="$2"; shift ;;
    --only) [ $# -ge 2 ] || { echo "all.sh: --only needs a name" >&2; exit 2; }; only="$2"; shift ;;
    --tag) [ $# -ge 2 ] || { echo "all.sh: --tag needs a name" >&2; exit 2; }; tag="$2"; shift ;;
    -h|--help) sed -n '2,/^[^#]/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "all.sh: unknown option $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done
[ -z "$tz" ] || export TZ="$tz"
[ -z "$locale_name" ] || export LC_ALL="$locale_name"
if [ "$sandbox_net" = 1 ]; then
  [ "$(uname -s)" = Darwin ] && command -v sandbox-exec >/dev/null || { echo "all.sh: --sandbox-net needs macOS (sandbox-exec)" >&2; exit 2; }
fi
num "$limit" || { echo "all.sh: DEPLOYS_TEST_SUITE_TIMEOUT must be a number of seconds" >&2; exit 2; }
if [ -n "$junit" ]; then case "$junit" in /*) ;; *) junit="$_start_pwd/$junit" ;; esac; fi

# Which suites does a changed file belong to? A suite runs when a changed path starts with one of its patterns
# (tests/suites-map.txt), or when the suite file itself, tests/lib, tests/suites*.txt or tests/all.sh changed
# (a fixture runs the suites its path is mapped to in tests/suites-map.txt, not every suite).
changed_files=""
if [ "$changed" = 1 ]; then
  if [ -n "${CHANGED_FILES+x}" ]; then
    changed_files="$CHANGED_FILES"   # a fixed list, one path per line (for tests)
  else
    base="${CHANGED_BASE:-origin/main}"
    git rev-parse --verify -q "$base" >/dev/null || { echo "all.sh: --changed needs $base (git fetch)" >&2; exit 2; }
    d1="$(git diff --no-renames --name-only "$base"...HEAD)" || { echo "all.sh: git diff against $base failed (shallow clone? git fetch --unshallow)" >&2; exit 2; }
    d2="$(git diff --no-renames --name-only HEAD)" || { echo "all.sh: git diff failed" >&2; exit 2; }
    d3="$(git ls-files --others --exclude-standard)" || { echo "all.sh: git ls-files failed" >&2; exit 2; }
    changed_files="$(printf '%s\n%s\n%s\n' "$d1" "$d2" "$d3" | sort -u)"
  fi
fi
why_text=""
suite_changed() {   # $1 suite path; sets why_text to the file and the rule that picked it
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in "$1") why_text="$f (the suite itself)"; return 0 ;; tests/all.sh|tests/suites.txt|tests/suites-map.txt|tests/lib/*) why_text="$f (shared by every suite)"; return 0 ;; esac
    while read -r sp pat; do
      [ "$sp" = "$1" ] || continue
      # shellcheck disable=SC2254 # the table's second column is a glob on purpose
      case "$f" in $pat) why_text="$f (tests/suites-map.txt: $sp $pat)"; return 0 ;; esac
    done < tests/suites-map.txt
  done <<EOF2
$changed_files
EOF2
  return 1
}

suites=() whys=()
while read -r path flags; do
  case "$path" in ""|"#"*) continue ;; esac
  case " $flags " in *" mac "*) [ "$(uname -s)" = Darwin ] || continue ;; esac
  case " $flags " in *" full "*) [ "$quick" = 0 ] || continue ;; esac
  case " $flags " in *" slow "*) [ "$fast" = 0 ] || continue ;; esac
  [ -z "$tag" ] || case " $flags " in *" tag:$tag "*|*" $tag "*) ;; *) continue ;; esac
  [ -z "$only" ] || case "$path" in *"$only"*) ;; *) continue ;; esac
  why_text=""
  if [ "$changed" = 1 ]; then suite_changed "$path" || continue; fi
  suites+=("$path"); whys+=("$why_text")
done < "$suites_file"

if [ "${#suites[@]}" -eq 0 ]; then
  [ "$changed" = 1 ] && { echo "all.sh: no suite is affected by the changes" >&2; exit 0; }
  echo "all.sh: no suite matches" >&2; exit 2
fi
if [ "$list" = 1 ]; then
  n=0
  for s in "${suites[@]}"; do
    if [ "$why" = 1 ] && [ -n "${whys[$n]}" ]; then echo "$s  <- ${whys[$n]}"; else echo "$s"; fi
    n=$((n + 1))
  done
  exit 0
fi
if [ "$why" = 1 ] && [ "$changed" = 1 ]; then
  n=0; for s in "${suites[@]}"; do echo "why: $s <- ${whys[$n]}"; n=$((n + 1)); done
fi

# --- times of the last runs (five per suite, newest last) and the floor of `ok` lines per suite ---------------
times_file="${DEPLOYS_TEST_TIMES:-$_real_home/.cache/deploy-center/suite-times.txt}"
hist() { [ -f "$times_file" ] || return 0; awk -v s="$1" '$1 == s { for (i = 2; i <= NF; i++) print $i }' "$times_file"; }
median() { sort -n | awk '{ a[NR] = $1 } END { if (NR) print a[int((NR + 1) / 2)] }'; }
baseline_of() { [ -f "$baseline_file" ] || return 0; awk -v s="$1" '$1 == s { print $2 }' "$baseline_file"; }
has_flag() { awk -v s="$1" -v f="$2" '$1 == s { for (i = 2; i <= NF; i++) if ($i == f) { print "y"; exit } }' "$suites_file"; }

# kill_tree <pid>: the process and everything below it (a suite's servers and sleeps would keep its output open otherwise).
kill_tree() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done; kill -TERM "$1" 2>/dev/null; return 0; }
# suite_cmd <suite>: the suite with the chosen bash, and with --sandbox-net inside a profile that refuses outgoing network
# except to this Mac (loopback and local sockets).
suite_cmd() {
  if [ "$sandbox_net" = 1 ]; then
    sandbox-exec -p '(version 1)(allow default)(deny network-outbound)(allow network-outbound (remote ip "localhost:*"))(allow network-outbound (remote unix-socket))' "$bash_bin" "$1"
  else "$bash_bin" "$1"; fi
}
# run_limited <suite>: the suite's output on stdout, its exit code returned; 124 when it ran longer than $limit seconds.
run_limited() {
  local s="$1" p w flag rc
  if [ "$limit" = 0 ]; then suite_cmd "$s"; return; fi
  flag="$(mktemp "${TMPDIR:-/tmp}/all-sh-to.XXXXXX")"; rm -f "$flag"
  suite_cmd "$s" & p=$!
  # The watchdog counts seconds and gives up by itself when the suite is gone (killing its `sleep` would let it fire).
  ( n=0; while [ "$n" -lt "$limit" ]; do sleep 1; kill -0 "$p" 2>/dev/null || exit 0; n=$((n + 1)); done
    : > "$flag"; kill_tree "$p" ) & w=$!
  wait "$p"; rc=$?
  kill "$w" 2>/dev/null; { wait "$w"; } 2>/dev/null
  if [ -e "$flag" ]; then rm -f "$flag"; echo "all.sh: $s was stopped after ${limit}s (--timeout)"; return 124; fi
  return "$rc"
}

# Run order: the longest of the last runs first, so a slow suite does not start last (only with --jobs, the list order otherwise).
order=()
n=0
for s in "${suites[@]}"; do
  if [ "$jobs" -gt 1 ]; then t="$(hist "$s" | tail -1)"; else t=0; fi
  order+=("$(printf '%08d %05d %d' "${t:-30}" "$n" "$n")"); n=$((n + 1))
done
sorted="$(printf '%s\n' "${order[@]}" | if [ "$jobs" -gt 1 ]; then sort -k1,1nr -k2,2n; else cat; fi | awk '{ print $3 }')"
order=()
while IFS= read -r n; do order+=("$n"); done <<EOF3
$sorted
EOF3

total="${#suites[@]}"
res_rc=() res_t=() res_ok=() res_skip=() res_note=() res_tail=()
is_quarantined() { local q="${DEPLOYS_TEST_QUARANTINE:-tests/quarantine.txt}"; [ -f "$q" ] && awk -v s="$1" '$1 == s { f = 1 } END { exit f ? 0 : 1 }' "$q"; }
# retry <suite>: a quarantined suite that failed is run once more (its output follows the first run's); returns that exit code.
res_flaky=()
retry() {
  echo "all.sh: $1 is in tests/quarantine.txt and failed: running it once more"
  echo "--- second run of $1"
  run_limited "$1"
}
finish() {   # finish <index> <rc> <seconds> <log>: record one suite's result
  local i="$1" rc="$2" t="$3" log="$4" oks skips note="" min
  # (a suite that ran twice counts the lines of its last run)
  oks="$(sed -n '/^--- second run of /,$p;' "$log" | grep -c '^ok' || true)"
  [ -n "${res_flaky[$i]:-}" ] || oks="$(grep -c '^ok' "$log" || true)"
  skips="$(grep -ci '^skip' "$log" || true)"
  oks="${oks:-0}"; skips="${skips:-0}"
  if [ "$rc" = 124 ]; then note="timed out"
  elif [ "$rc" = 0 ] && [ "$oks" = 0 ] && [ -z "$(has_flag "${suites[$i]}" nook)" ]; then rc=1; note="no ok line at all (a silent early exit?)"
  elif [ "$rc" = 0 ]; then
    min="$(baseline_of "${suites[$i]}")"
    if [ -n "$min" ] && [ "$oks" -lt "$min" ]; then rc=1; note="$oks ok lines, tests/ok-baseline.txt asks for $min (a test skipped quietly?)"; fi
  fi
  [ "$rc" = 0 ] || res_tail[$i]="$(tail -n 20 "$log" | sed 's/[^[:print:]\t]//g')"
  res_rc[$i]="$rc"; res_t[$i]="$t"; res_ok[$i]="$oks"; res_skip[$i]="$skips"; res_note[$i]="$note"
}
failed=()
stop=0
if [ "$jobs" -gt 1 ]; then
  # A job list: at most $jobs suites run, a free slot takes the next one at once, each into its own log.
  logs="$(mktemp -d "${TMPDIR:-/tmp}/all-sh.XXXXXX")"
  next=0 started=""
  while :; do
    running=0
    for i in $started; do [ -e "$logs/$i.t" ] || running=$((running + 1)); done
    while [ "$next" -lt "$total" ] && [ "$running" -lt "$jobs" ] && [ "$stop" = 0 ]; do
      i="${order[$next]}"; next=$((next + 1)); started="$started $i"; running=$((running + 1))
      ( t0=$SECONDS; rc=0; run_limited "${suites[$i]}" > "$logs/$i.log" 2>&1 || rc=$?
        if [ "$rc" != 0 ] && is_quarantined "${suites[$i]}"; then
          rc=0; retry "${suites[$i]}" >> "$logs/$i.log" 2>&1 || rc=$?; [ "$rc" != 0 ] || echo 1 > "$logs/$i.flaky"
        fi
        echo "$rc" > "$logs/$i.rc"; echo $((SECONDS - t0)) > "$logs/$i.t" ) &
    done
    [ "$running" -gt 0 ] || break
    if [ "$failfast" = 1 ]; then
      for i in $started; do
        [ -e "$logs/$i.t" ] && [ "$(cat "$logs/$i.rc" 2>/dev/null)" != 0 ] && stop=1
      done
    fi
    sleep 0.3
  done
  wait
  n=0
  for s in "${suites[@]}"; do
    if [ -e "$logs/$n.t" ]; then
      echo "=== $s"; cat "$logs/$n.log"
      [ ! -e "$logs/$n.flaky" ] || res_flaky[$n]=1
      finish "$n" "$(cat "$logs/$n.rc" 2>/dev/null || echo 1)" "$(cat "$logs/$n.t" 2>/dev/null || echo 0)" "$logs/$n.log"
      [ "${res_rc[$n]}" = 0 ] || { failed+=("$s"); [ -z "${res_note[$n]}" ] || echo "all.sh: $s: ${res_note[$n]}"; }
    fi
    n=$((n + 1))
  done
  rm -rf "$logs"
else
  n=0
  for s in "${suites[@]}"; do
    echo "=== $s"
    t0=$SECONDS
    log="$(mktemp "${TMPDIR:-/tmp}/all-sh.XXXXXX")"
    run_limited "$s" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    if [ "$rc" != 0 ] && is_quarantined "$s"; then
      retry "$s" 2>&1 | tee -a "$log"
      rc=${PIPESTATUS[0]}
      [ "$rc" != 0 ] || res_flaky[$n]=1
    fi
    finish "$n" "$rc" "$((SECONDS - t0))" "$log"
    rm -f "$log"
    if [ "${res_rc[$n]}" != 0 ]; then
      failed+=("$s"); [ -z "${res_note[$n]}" ] || echo "all.sh: $s: ${res_note[$n]}"
      [ "$failfast" = 0 ] || { echo "all.sh: --fail-fast: stopping after $s"; break; }
    fi
    n=$((n + 1))
  done
fi

echo
ran=0
lines=()
n=0
for s in "${suites[@]}"; do
  if [ -n "${res_t[$n]:-}" ]; then
    ran=$((ran + 1))
    sk=""; [ "${res_skip[$n]}" = 0 ] || sk=" (${res_skip[$n]} skip)"
    [ -z "${res_flaky[$n]:-}" ] || sk="$sk (flaky: passed on the second run)"
    lines+=("${res_t[$n]}s ${res_ok[$n]} ok$sk $s")
  fi
  n=$((n + 1))
done
printf 'Time and ok lines: %s\n' "${lines[@]}"
echo
if [ "$slowest" -gt 0 ]; then
  echo "Slowest suites:"
  n=0; for s in "${suites[@]}"; do [ -z "${res_t[$n]:-}" ] || echo "${res_t[$n]} $s"; n=$((n + 1)); done | sort -k1,1nr | head -n "$slowest" | awk '{ print "  " $1 "s " $2 }'
  echo
fi
# Slower than usual: more than twice the median of the last runs (three runs at least, ten seconds at least).
slow_lines=""
n=0
for s in "${suites[@]}"; do
  t="${res_t[$n]:-}"
  if [ -n "$t" ] && [ "$t" -ge 10 ]; then
    prev="$(hist "$s")"
    if [ "$(printf '%s\n' "$prev" | grep -c .)" -ge 3 ]; then
      m="$(printf '%s\n' "$prev" | median)"
      [ -z "$m" ] || [ "$m" -lt 1 ] || [ "$t" -le $((m * 2)) ] || slow_lines="$slow_lines  $s: ${t}s, the median of the last runs is ${m}s
"
    fi
  fi
  n=$((n + 1))
done
[ -z "$slow_lines" ] || { echo "Slower than usual (more than twice the median of the last runs):"; printf '%s' "$slow_lines"; echo; }
# Remember the times (a full or partial run alike), the last five per suite.
if [ "${DEPLOYS_TEST_TIMES_OFF:-0}" != 1 ] && mkdir -p "$(dirname "$times_file")" 2>/dev/null; then
  new="$(mktemp "${TMPDIR:-/tmp}/all-sh-times.XXXXXX")"
  {
    [ ! -f "$times_file" ] || cat "$times_file"
    n=0; for s in "${suites[@]}"; do [ -z "${res_t[$n]:-}" ] || echo "$s ${res_t[$n]}"; n=$((n + 1)); done
  } | awk '{ s = $1; if (!(s in seen)) { seen[s] = 1; order[++k] = s } for (i = 2; i <= NF; i++) v[s] = v[s] " " $i }
           END { for (j = 1; j <= k; j++) { s = order[j]; c = split(v[s], a, " "); out = s; st = c > 5 ? c - 4 : 1; for (i = st; i <= c; i++) out = out " " a[i]; print out } }' > "$new" \
    && mv "$new" "$times_file" || rm -f "$new"
fi
if [ "$update_baseline" = 1 ]; then
  rows="$(mktemp "${TMPDIR:-/tmp}/all-sh-base.XXXXXX")"
  n=0; for s in "${suites[@]}"; do
    if [ -n "${res_t[$n]:-}" ] && [ "${res_rc[$n]}" = 0 ] && [ "${res_ok[$n]}" -gt 0 ]; then echo "$s $((res_ok[$n] * 8 / 10))"; fi
    n=$((n + 1))
  done > "$rows"
  # the rows of this run, and the old rows of the suites this run did not cover
  { echo "# The fewest \`ok\` lines a suite must print (tests/all.sh fails a suite below it): 80 % of a good run, so a platform that"
    echo "# skips a few cases still passes. A suite that loses tests quietly falls under it. Rewrite with: bash tests/all.sh --update-baseline"
    { cat "$rows"; [ ! -f "$baseline_file" ] || grep -v '^#' "$baseline_file"; } | awk 'NF && !seen[$1]++' | sort; } > "$baseline_file.new" \
    && mv "$baseline_file.new" "$baseline_file"
  rm -f "$rows"
  echo "all.sh: $baseline_file written"
fi
if [ -n "$junit" ]; then
  xml() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
  nf="${#failed[@]}"
  {
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo "<testsuites name=\"deploy-center\" tests=\"$ran\" failures=\"$nf\">"
    n=0
    for s in "${suites[@]}"; do
      if [ -n "${res_t[$n]:-}" ]; then
        echo "  <testsuite name=\"$(printf '%s' "$s" | xml)\" tests=\"1\" failures=\"$([ "${res_rc[$n]}" = 0 ] && echo 0 || echo 1)\" time=\"${res_t[$n]}\">"
        echo "    <properties><property name=\"ok-lines\" value=\"${res_ok[$n]}\"/><property name=\"skip-lines\" value=\"${res_skip[$n]}\"/></properties>"
        echo "    <testcase classname=\"$(printf '%s' "$s" | xml)\" name=\"suite\" time=\"${res_t[$n]}\">"
        if [ "${res_rc[$n]}" != 0 ]; then
          echo "      <failure message=\"$(printf '%s' "${res_note[$n]:-exit code ${res_rc[$n]}}" | xml)\">$(printf '%s\n' "${res_tail[$n]:-}" | xml)</failure>"
        fi
        echo "    </testcase>"
        echo "  </testsuite>"
      fi
      n=$((n + 1))
    done
    echo "</testsuites>"
  } > "$junit"
  echo "all.sh: JUnit result in $junit"
fi
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  { echo "### Test suites"; echo; echo "| Suite | Seconds | ok lines |"; echo "| --- | ---: | ---: |"
    n=0; for s in "${suites[@]}"; do [ -z "${res_t[$n]:-}" ] || echo "| $s | ${res_t[$n]} | ${res_ok[$n]} |"; n=$((n + 1)); done; } >> "$GITHUB_STEP_SUMMARY"
fi
if [ "${#failed[@]}" -gt 0 ]; then
  printf 'Failed: %s\n' "${failed[@]}"
  exit 1
fi
echo "All $ran suites passed."

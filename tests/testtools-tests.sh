#!/bin/bash
# tests/all.sh itself: the job list, --fail-fast, --timeout, --junit, --slowest, tags, --fast, --why, a silent suite, the floor of
# `ok` lines, the remembered times. Made-up suites in a temp folder; nothing of the repo runs.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -u
cd "$(dirname "$0")/.." || exit 1
repo="$PWD"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails + 1)); }
expect()   { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
contains() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }

mk() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/$1.sh"; }
mk good 'echo "ok   one"; echo "ok   two"; echo "skip   no jq"'
mk quiet 'exit 0'
mk bad 'echo "ok   one"; echo "FAIL   something <broken> & more"; exit 1'
mk slow 'sleep 5; echo "ok   late"'
mk plain 'echo "all fine"'
mk fast 'echo "ok   quick"'
mk flaky 'f="'"$tmp"'/flaky.flag"; if [ -e "$f" ]; then echo "ok   second"; else : > "$f"; echo "ok   first"; exit 1; fi'
mk tzshow 'echo "ok   TZ=$TZ LC_ALL=${LC_ALL:-}"'
mk bashver 'echo "ok   $BASH_VERSION"'
cat > "$tmp/suites.txt" <<EOL
# fake list
$tmp/good.sh tag:cli
$tmp/quiet.sh tag:cli
$tmp/bad.sh tag:app
$tmp/slow.sh slow tag:app
$tmp/plain.sh nook
$tmp/fast.sh tag:site
EOL
export DEPLOYS_TEST_SUITES="$tmp/suites.txt" DEPLOYS_TEST_TIMES="$tmp/times.txt" DEPLOYS_TEST_OK_BASELINE="$tmp/none.txt"
run() { bash "$repo/tests/all.sh" "$@" 2>&1; }

expect "list: every suite of the file, comments left out" "$(run --list | wc -l | tr -d ' ')" 6
expect "--tag app picks the tagged suites" "$(run --tag app --list | sed "s|$tmp/||" | tr '\n' ' ')" "bad.sh slow.sh "
expect "--tag slow works through the flag" "$(run --tag slow --list | sed "s|$tmp/||" | tr '\n' ' ')" "slow.sh "
expect "--fast leaves the slow suites out" "$(run --fast --list | grep -c slow.sh)" 0
expect "--only still matches the path" "$(run --only good --list | sed "s|$tmp/||")" "good.sh"
expect "--jobs auto is accepted" "$(run --jobs auto --only good --list >/dev/null; echo $?)" 0
expect "--jobs 0 is refused" "$(run --jobs 0 --list >/dev/null; echo $?)" 2
expect "--timeout needs a number" "$(run --timeout x --list >/dev/null; echo $?)" 2
expect "--slowest needs a number" "$(run --slowest 0 --list >/dev/null; echo $?)" 2

out="$(run --only good)"; rc=$?
expect "a good suite passes" "$rc" 0
contains "the summary counts ok lines and skips" "$out" "2 ok (1 skip)"
out="$(run --only quiet)"; rc=$?
expect "a suite without any ok line fails" "$rc" 1
contains "and says why" "$out" "no ok line at all"
expect "the nook flag allows it" "$(run --only plain >/dev/null; echo $?)" 0
expect "a failing suite fails the run" "$(run --only bad >/dev/null; echo $?)" 1

out="$(run --only fast.sh)"
contains "the first run records the time" "$(cat "$tmp/times.txt")" "$tmp/fast.sh "

# fail-fast: sequentially and with jobs, the suites after the failure do not run
out="$(run --fail-fast --only "$tmp" )"
contains "--fail-fast stops after the failure" "$out" "stopping after"
expect "--fail-fast: the later suites did not run" "$(printf '%s\n' "$out" | grep -c '^=== .*\(plain\|fast\).sh')" 0

# timeout
t0=$SECONDS; out="$(run --timeout 1 --tag slow)"; rc=$?
expect "--timeout fails a suite that runs on" "$rc" 1
contains "--timeout says so" "$out" "stopped after 1s"
[ $((SECONDS - t0)) -lt 5 ] && ok "--timeout really stops it" || fail "--timeout really stops it" "took $((SECONDS - t0))s"

# the job list
out="$(run --jobs 3 --only "$tmp" --fast)"
contains "--jobs 3: the failing one is listed" "$out" "Failed: $tmp/bad.sh"
contains "--jobs 3: the good one ran" "$out" "ok (1 skip) $tmp/good.sh"

# quarantine: a failing suite on the list is run once more
printf '%s\n' "$tmp/flaky.sh" > "$tmp/quarantine.txt"
printf '%s\n' "$tmp/flaky.sh" > "$tmp/s-flaky.txt"
out="$(DEPLOYS_TEST_SUITES="$tmp/s-flaky.txt" DEPLOYS_TEST_QUARANTINE="$tmp/quarantine.txt" run)"; rc=$?
expect "quarantine: a suite that passes the second time passes" "$rc" 0
contains "quarantine: the summary says flaky" "$out" "flaky: passed on the second run"
rm -f "$tmp/flaky.flag"
out="$(DEPLOYS_TEST_SUITES="$tmp/s-flaky.txt" DEPLOYS_TEST_QUARANTINE="$tmp/none.txt" run)"; expect "quarantine: a suite not on the list fails at once" "$?" 1

# --tz, --locale, --bash
printf '%s\n' "$tmp/tzshow.sh" > "$tmp/s-tz.txt"
out="$(DEPLOYS_TEST_SUITES="$tmp/s-tz.txt" run --tz Pacific/Auckland --locale de_DE.UTF-8)"
contains "--tz and --locale reach the suite" "$out" "TZ=Pacific/Auckland LC_ALL=de_DE.UTF-8"
printf '%s\n' "$tmp/bashver.sh" > "$tmp/s-bash.txt"
out="$(DEPLOYS_TEST_SUITES="$tmp/s-bash.txt" run --bash "$(command -v bash)")"; expect "--bash runs the suites with that bash" "$?" 0
expect "--bash refuses a missing program" "$(DEPLOYS_TEST_SUITES="$tmp/s-bash.txt" run --bash /nonexistent/bash >/dev/null; echo $?)" 2
expect "--sandbox-net is refused off macOS" "$([ "$(uname -s)" = Darwin ] && echo 2 || (DEPLOYS_TEST_SUITES="$tmp/s-bash.txt" run --sandbox-net >/dev/null; echo $?))" 2

# junit
run --only "$tmp" --fast --junit "$tmp/r.xml" >/dev/null
contains "junit: a test suite per suite" "$(cat "$tmp/r.xml")" "<testsuite name=\"$tmp/bad.sh\" tests=\"1\" failures=\"1\""
contains "junit: the failure is escaped" "$(cat "$tmp/r.xml")" "something &lt;broken&gt; &amp; more"
expect "junit: the XML is well formed" "$(python3 -I -c "import sys,xml.dom.minidom as m; m.parse(sys.argv[1]); print('yes')" "$tmp/r.xml")" yes

# slowest
out="$(run --slowest 2 --only "$tmp" --fast)"
contains "--slowest lists the suites" "$out" "Slowest suites:"

# baseline
printf '%s 5\n' "$tmp/good.sh" > "$tmp/floor.txt"
out="$(DEPLOYS_TEST_OK_BASELINE="$tmp/floor.txt" run --only good)"; rc=$?
expect "below the baseline fails" "$rc" 1
contains "the baseline is named" "$out" "asks for 5"
printf '%s 9\n' "$tmp/other.sh" > "$tmp/floor2.txt"
out="$(DEPLOYS_TEST_OK_BASELINE="$tmp/floor2.txt" run --only good --update-baseline)"
expect "--update-baseline writes 80 %" "$(grep "good.sh" "$tmp/floor2.txt")" "$tmp/good.sh 1"
expect "--update-baseline keeps the rows of suites it did not run" "$(grep -c "other.sh 9" "$tmp/floor2.txt")" 1

# remembered times and the slower-than-usual note
printf '%s 10 10 10\n' "$tmp/good.sh" > "$tmp/times.txt"
printf '#!/bin/bash\nsleep 21\necho "ok  x"\n' > "$tmp/good.sh"
out="$(run --only good --timeout 60)"
contains "twice the median is said" "$out" "Slower than usual"
expect "the times keep five entries" "$(awk -v s="$tmp/good.sh" '$1 == s { print NF - 1 }' "$tmp/times.txt")" 4

# --changed --why names the file and the rule
unset DEPLOYS_TEST_SUITES
out="$(CHANGED_FILES='lib/clean.sh' bash tests/all.sh --changed --why --list 2>&1)"
contains "--why: the file and the map line" "$out" "<- lib/clean.sh (tests/suites-map.txt: "
out="$(CHANGED_FILES='tests/lib/fake-curl.sh' bash tests/all.sh --changed --why --list 2>&1 | head -1)"
contains "--why: a shared file" "$out" "shared by every suite"

# A suite started with a stdin nobody closes: after isolate.sh, reading it ends at once, so a stand-in that does
# `$(cat)` cannot hang it.
mkfifo "$tmp/open"; exec 9<>"$tmp/open"
out="$(perl -e 'alarm 20; exec @ARGV' bash -c '. "$1/tests/isolate.sh"; echo "read [$(cat)]"' _ "$repo" <&9 2>/dev/null)"
exec 9>&-
expect "isolate.sh: an open stdin does not hang a stand-in that reads it" "$out" "read []"

# wait_for and free_port (tests/isolate.sh)
# What it asks sleep for, not the wall clock: on a busy Mac the 30 rounds themselves take longer than 3 s.
sleep() { echo "$1" >> "$tmp/slept"; }
wait_for 3 false; rc=$?
unset -f sleep
expect "wait_for gives up after the time" "$rc" 1
expect "wait_for does not wait longer than asked" "$(awk '{ s += $1 } END { printf "%.1f", s }' "$tmp/slept")" 3.0
( sleep 0.4; : > "$tmp/flag" ) &
wait_for 5 test -e "$tmp/flag"; expect "wait_for returns as soon as the command succeeds" "$?" 0
p="$(free_port)"; [[ "$p" =~ ^[0-9]+$ ]] && [ "$p" -gt 1023 ] && ok "free_port names an unprivileged port" || fail "free_port names an unprivileged port" "[$p]"

# scripts/check-fixture-age.py: the recording date, or the last commit's
mkdir -p "$tmp/fx/old" "$tmp/fx/new" "$tmp/fx/nohost"
echo h > "$tmp/fx/old/HOST"; echo 2026-01-01 > "$tmp/fx/old/RECORDED"
echo h > "$tmp/fx/new/HOST"; echo 2026-12-01 > "$tmp/fx/new/RECORDED"
out="$(python3 -I scripts/check-fixture-age.py --dir "$tmp/fx" --today 2026-12-17)"; rc=$?
expect "fixture age: old ones are named, exit 0" "$rc" 0
contains "fixture age: names the old folder" "$out" "old: 2026-01-01"
case "$out" in *"new:"*) fail "fixture age: a young folder stays out" "$out" ;; *) ok "fixture age: a young folder stays out" ;; esac
python3 -I scripts/check-fixture-age.py --dir "$tmp/fx" --today 2026-12-17 --strict >/dev/null; expect "fixture age: --strict fails on an old one" "$?" 1
out="$(python3 -I scripts/check-fixture-age.py --dir "$tmp/fx/new" --today 2026-12-17)"; expect "fixture age: a folder without recordings is fine" "$?" 0

# the shared masking corpus (tests/fixtures/mask-corpus.txt): every secret in it carries "SECRET", and none may survive af_mask
masked="$(DEPLOYS_LIB=1 bash -c '. ./deploys; af_mask' < tests/fixtures/mask-corpus.txt)"
expect "mask corpus: no value with SECRET survives af_mask" "$(printf '%s\n' "$masked" | grep -cE '[A-Za-z0-9]SECRET|SECRET[A-Za-z0-9]')" 0
miss=0; while IFS= read -r line; do grep -qxF -- "$line" tests/fixtures/mask-corpus.txt || miss=$((miss + 1)); done < <(cat tests/fixtures/mask/secrets.txt tests/fixtures/mask/secrets-new.txt ios/Tests/fixtures/mask-in.txt)
expect "mask corpus: holds every line of the older mask fixtures (add new secrets here)" "$miss" 0

# tests/suites-map.txt: every row is for a suite in suites.txt, and every pattern still matches a tracked file (a row that matches
# nothing is a file that was renamed or removed: its suite no longer runs for that path)
unknown="$(awk '!/^#/ && NF { print $1 }' tests/suites-map.txt | sort -u | while read -r s; do awk -v s="$s" '$1 == s { f = 1 } END { exit f ? 0 : 1 }' tests/suites.txt || echo "$s"; done | tr '\n' ' ')"
expect "suites-map.txt: every row is for a suite in suites.txt" "$unknown" ""
dead="$(python3 -I - <<'PY'
import fnmatch, subprocess
files = subprocess.run(["git", "ls-files"], capture_output=True, text=True).stdout.split("\n")
for line in open("tests/suites-map.txt"):
    if not line.strip() or line.startswith("#"):
        continue
    suite, pat = line.split(None, 1)
    if not any(fnmatch.fnmatchcase(f, pat.strip()) for f in files):
        print(suite, pat.strip())
PY
)"
expect "suites-map.txt: every pattern matches a tracked file" "$dead" ""

[ "$fails" = 0 ] && { echo "All tests/all.sh tests passed."; exit 0; }
echo "$fails failed."; exit 1

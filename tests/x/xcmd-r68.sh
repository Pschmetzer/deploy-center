#!/bin/bash
# Round 68 (docs/IDEEN-68.md): repos, perf, schedule, preview, prs, savings. Stand-ins only; nothing is deployed,
# stopped or pushed.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# repos: a repo with many untracked files is "uncommitted changes", not "git failed" (head ended the pipe: 141).
git init -q --bare "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/many" 2>/dev/null
( cd "$tmp/many" && git -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init && git push -q origin HEAD:main 2>/dev/null && git fetch -q origin )
i=0; while [ $i -lt 3000 ]; do : > "$tmp/many/untracked-file-with-a-long-name-$i.txt"; i=$((i+1)); done
o="$(strict 'repos_one "$1" 0 0' "$tmp/many" 2>&1)"
has "repos: many untracked files are uncommitted changes" "$o" "3000 untracked: untracked-file-with-a-long-name-"

# perf: a duration is a number with s, m or h, a decimal too; anything else is no number, not the end of deploys.
expect "perf_dur 1.5h" "$(strict 'perf_dur 1.5h || echo failed' 2>/dev/null)" "5400"
expect "perf_dur 1.5.0h fails" "$(strict 'perf_dur 1.5.0h || echo failed' 2>/dev/null)" "failed"
expect "perf_dur 10m" "$(strict 'perf_dur 10m')" "600"
o="$(strict 'perf_main brake pause 1.5.0h' 2>&1)"; rc=$?
expect "perf brake pause 1.5.0h: a usage error" "$rc" "2"

# perf finished: a server with no port keeps its folder and its command line apart.
printf '1\tarchived\t100\t50\t1,2\t-\t/work/proj\tnodemon worker.js\n' > "$tmp/shed.tsv"
o="$(SHED="$tmp/shed.tsv" DEPLOYS_PERF_NOW=1000000 strict 'perf_shed_list() { cat "$SHED"; }; perf_finished_list')"
expect "perf finished: folder and command" "$(printf '%s\n' "$o" | awk -F'\t' '{print $6 "|" $7}')" "/work/proj|nodemon worker.js"

# schedule: a damaged schedule.json is not replaced by a named daily deploy.
printf '{"daily": {"at": "08:00"' > "$DEPLOYS_CONFIG/schedule.json"
o="$(cli schedule daily 09:00 --name late 2>&1)"; rc=$?
expect "schedule: a damaged file ends the command" "$rc" "1"
has "schedule: and names it" "$o" "schedule.json could not be read"
expect "schedule: the file is kept" "$(cat "$DEPLOYS_CONFIG/schedule.json")" '{"daily": {"at": "08:00"'
rm -f "$DEPLOYS_CONFIG/schedule.json"

# usage errors exit 2.
cli simulate --days 0 >/dev/null 2>&1; expect "simulate --days 0: exit 2" "$?" "2"
cli schedule every 5m >/dev/null 2>&1; expect "schedule every 5m: a value out of range (exit 1, tests/x/jobs.sh)" "$?" "1"
cli schedule daily 25:00 >/dev/null 2>&1; expect "schedule daily 25:00: refused (exit 1, FEA-068)" "$?" "1"

# prs: a pushed fix is "fixed" in the journal, not "fixd".
: > "$DEPLOYS_JOURNAL"
strict 'prs_put() { :; }; prs_event fix "{\"repo\":\"acme/web\",\"pr\":4,\"key\":\"k\",\"title\":\"t\",\"url\":\"u\"}" pushed "merged main"' >/dev/null 2>&1
expect "prs: fix pushed is fixed" "$(jq -r .result "$DEPLOYS_JOURNAL" 2>/dev/null | tail -n 1)" "fixed"
expect "prs: one file" "$(strict 'prs_nfiles "a.txt"') / $(strict 'prs_nfiles "$1"' "$(printf 'a\nb')")" "1 file / 2 files"

# preview: a damaged window file is no "open" and no "ok".
printf '#!/bin/sh\ncase "$1" in notes) echo "{\\"commits\\":[{\\"sha\\":\\"abc\\"}]}";; risk) echo "{\\"level\\":\\"low\\",\\"reasons\\":[]}";; rules) echo "[]";; esac\n' > "$tmp/self"; chmod +x "$tmp/self"
printf '{"days": [' > "$DEPLOYS_CONFIG/window.json"
o="$(FAKE_SELF="$tmp/self" strict 'json=1; SELF="$FAKE_SELF"; WINDOW="$DEPLOYS_CONFIG/window.json"; safe_name() { :; }; resolve() { PLAT=vercel; PNAME=web; PID=1; }; preview_main web' 2>/dev/null)"
expect "preview: a damaged window is unknown" "$(jq -r .verdict <<<"$o" 2>/dev/null)" "unknown"
has "preview: and says why" "$o" "the deploy window could not be read"
rm -f "$DEPLOYS_CONFIG/window.json"
o="$(FAKE_SELF="$tmp/self" strict 'json=1; SELF="$FAKE_SELF"; safe_name() { :; }; resolve() { PLAT=vercel; PNAME=web; PID=1; }; preview_main web' 2>/dev/null)"
expect "preview: without a window file the verdict is ok" "$(jq -r .verdict <<<"$o" 2>/dev/null)" "ok"

[ "$fails" -eq 0 ] && echo "All round 68 tests passed." || { echo "$fails failed"; exit 1; }

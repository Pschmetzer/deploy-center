#!/bin/bash
# deploys ci-health (lib/x-ci-health.sh): workflows on the default branch, red now, pass rate, flaky re-runs, with a
# stand-in gh and a stand-in project list (all_json). Never a real account; nothing is re-run.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
u=""; for a; do case "$a" in repos/*) u="$a" ;; esac; done
echo "$u" >> "$GH_LOG"
r() { printf '{"name":"%s","status":"%s","conclusion":%s,"head_sha":"%s","run_started_at":"%s","html_url":"https://github.com/x/%s","run_attempt":%s}' "$1" "$2" "$3" "$4" "$5" "$6" "${7:-1}"; }
case "$u" in
  repos/acme/shop) echo main ;;
  repos/acme/shop/actions/runs*) echo "{\"workflow_runs\":[
    $(r CI completed '"success"' a1 2026-11-25T10:00:00Z 1),
    $(r CI completed '"failure"' a2 2026-11-27T10:00:00Z 2),
    $(r CI completed '"success"' a2 2026-11-27T11:00:00Z 3),
    $(r CI completed '"failure"' a3 2026-11-29T00:00:00Z 4),
    $(r CI completed '"failure"' a4 2026-11-29T20:00:00Z 5),
    $(r CI in_progress null a5 2026-11-30T01:00:00Z 6),
    $(r Deploy completed '"success"' a3 2026-11-29T01:00:00Z 7),
    $(r Deploy completed '"cancelled"' a4 2026-11-29T21:00:00Z 8)]}" ;;
  repos/acme/api) echo trunk ;;
  repos/acme/api/actions/runs*) echo "{\"workflow_runs\":[$(r Test completed '"success"' b1 2026-11-28T10:00:00Z 9),$(r Test completed '"failure"' b2 2026-11-28T12:00:00Z 10),$(r Test completed '"success"' b3 2026-11-29T10:00:00Z 11 2)]}" ;;
  repos/acme/quiet) echo main ;;
  repos/acme/quiet/actions/runs*) echo '{"workflow_runs":[]}' ;;
  *) echo '{"message":"Not Found"}' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"vercel\",\"name\":\"quiet\",\"repo\":\"acme/quiet\"},
      {\"platform\":\"vercel\",\"name\":\"gone\",\"repo\":\"acme/gone\"}]"; }
    json="$1"; shift; x_ci_health_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "red first" "$(jq -c '[.repos[] | [.repo, .red]]' <<<"$j")" '[["acme/shop",1],["acme/api",0]]'
expect "CI: red, since the first failure after the last pass" "$(jq -c '.repos[0].workflows[0] | [.name, .state, .redSince, .redHours, .lastUrl]' <<<"$j")" '["CI","red","2026-11-29T00:00:00Z",24,"https://github.com/x/5"]'
expect "CI: pass rate of finished runs; running ones not counted" "$(jq -c '.repos[0].workflows[0] | [.runs, .passed, .passRate]' <<<"$j")" '[5,2,40]'
expect "a failure that passed again on the same commit is flaky" "$(jq -c '.repos[0].workflows[0].flaky' <<<"$j")" "1"
expect "cancelled runs do not count" "$(jq -c '.repos[0].workflows[1] | [.name, .state, .runs]' <<<"$j")" '["Deploy","green",1]'
expect "api: green again; a pass on a re-run (run_attempt 2) is flaky" "$(jq -c '.repos[1].workflows[0] | [.state, .passRate, .flaky, .redSince]' <<<"$j")" '["green",66.7,1,null]'
expect "unreadable" "$(jq -c .unreadable <<<"$j")" '["acme/gone"]'
has "json carries the markdown of the same run" "$(jq -r .markdown <<<"$j")" "| acme/shop | CI | 🔴 red for 24h | 40% of 5 | 1 |"
expect "totals" "$(jq -c '[.red, .flaky]' <<<"$j")" '[1,2]'
expect "exit 1 when red" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "the default branch and the window are in the query" "$(grep -c 'acme/api/actions/runs?branch=trunk&created=%3E%3D2026-11-16' "$GH_LOG")" "2"
expect "--days 3" "$(: > "$GH_LOG"; run 1 --days 3 --exit-zero >/dev/null; grep -c 'created=%3E%3D2026-11-27' "$GH_LOG")" "3"
expect "--repo" "$(run 1 --repo acme/api | jq -c '[.repos[].repo]')" '["acme/api"]'
o="$(run 0)"
has "text: headline" "$o" "1 red now, 2 flaky runs"
has "text: red" "$o" "RED    CI  40% of 5 passed, 1 flaky, red for 24h: https://github.com/x/5"
has "text: green" "$o" "green  Test  66.7% of 3 passed"
has "markdown" "$(run 0 --markdown)" "| acme/shop | CI | 🔴 red for 24h | 40% of 5 | 1 |"
: > "$GH_LOG"
b="$(run 1 --markdown --exit-zero)"
expect "--json --markdown: numbers and table of one read" "$(jq -c '[.red, .flaky]' <<<"$b")" '[1,2]'
has "--json --markdown: the table" "$(jq -r .markdown <<<"$b")" "| acme/shop | CI | 🔴 red for 24h | 40% of 5 | 1 |"
expect "--json --markdown: each repo's runs are asked once" "$(grep -c 'acme/api/actions/runs' "$GH_LOG")" "1"
run 1 --days 91 >/dev/null 2>&1; expect "--days 91" "$?" "2"
run 1 --repo x >/dev/null 2>&1; expect "a bad --repo" "$?" "2"
expect "no write call" "$(grep -ci 'rerun\|cancel' "$GH_LOG")" "0"
p="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  gh() { case "$*" in *.default_branch*) echo main ;; *) jq -nc "{workflow_runs: [range(100) | {name:\"CI\", status:\"completed\", conclusion:\"success\"}]}" ;; esac; }
  cih_runs a/b 2026-01-01 | jq .partial')"
expect "three full pages are called partial" "$p" "true"
exit "$fails"

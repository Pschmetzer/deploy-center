#!/bin/bash
# deploys ci-minutes (lib/x-ci-minutes.sh): GitHub Actions minutes per repo and workflow, with a stand-in gh and a
# stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do u="$a"; done
echo "$u" >> "$GH_LOG"
run() { printf '{%s"name":"%s","conclusion":"%s","run_started_at":"%s","updated_at":"%s","event":"push"}' "${5:+\"id\":$5,}" "$1" "$2" "$3" "$4"; }
job() { printf '{"jobs":[{"labels":["%s"],"started_at":"2026-11-20T10:00:00Z","completed_at":"2026-11-20T10:%s:00Z"}]}' "$1" "$2"; }
case "$u" in
  repos/acme/shop/actions/runs/11/jobs*) job ubuntu-latest 10 ;;
  repos/acme/shop/actions/runs/12/jobs*) job macos-latest 30 ;;
  repos/acme/shop/actions/runs*page=1) echo "{\"workflow_runs\":[$(run CI success 2026-11-20T10:00:00Z 2026-11-20T10:12:30Z 11),$(run CI failure 2026-11-21T10:00:00Z 2026-11-21T10:05:00Z 10),$(run E2E success 2026-11-22T10:00:00Z 2026-11-22T10:30:00Z 12),$(run Lint success 2026-11-22T11:00:00Z 2026-11-22T11:00:20Z 13)]}" ;;
  repos/acme/api/actions/runs*page=1)
    printf '{"workflow_runs":['
    for i in $(seq 1 100); do [ "$i" = 1 ] || printf ','; run Test success 2026-11-10T10:00:00Z 2026-11-10T10:02:00Z; done
    printf ']}' ;;
  repos/acme/api/actions/runs*page=2) echo "{\"workflow_runs\":[$(run Test timed_out 2026-11-11T10:00:00Z 2026-11-11T11:00:00Z)]}" ;;
  repos/acme/closed/actions/runs*) echo '{"message":"Not Found"}'; exit 1 ;;
  *) echo '{"workflow_runs":[]}' ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"vercel\",\"name\":\"shop-staging\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"vercel\",\"name\":\"closed\",\"repo\":\"acme/closed\"},
      {\"platform\":\"vercel\",\"name\":\"quiet\",\"repo\":\"acme/quiet\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_ci_minutes_main "$@"' _ "$@"
}
j="$(run 1)"
expect "the most minutes first" "$(jq -c '[.repos[] | [.repo, .minutes, .runs, .failed]]' <<<"$j")" '[["acme/api",260,101,1],["acme/shop",49,4,1],["acme/quiet",0,0,0]]'
expect "per workflow, rounded up per run" "$(jq -c '.repos[1].workflows | map([.name, .minutes, .runs, .average])' <<<"$j")" '[["E2E",30,1,30],["CI",18,2,9],["Lint",1,1,1]]'
expect "totals" "$(jq -c '[.minutes, .runs, .usd]' <<<"$j")" '[309,105,null]'
expect "unreadable" "$(jq -c .unreadable <<<"$j")" '["acme/closed"]'
expect "pages: a full page asks for the next" "$(grep -c 'acme/api/actions/runs' "$GH_LOG")" "2"
expect "the window is in the query" "$(grep -c 'created=%3E%3D2026-10-31' "$GH_LOG")" "5"
expect "--price" "$(run 1 --price 0.008 | jq -c '[.usd, .repos[0].usd, .pricePerMinute]')" '[4.63,2.08,0.008]'
expect "--price: factors by runner label (macOS x10, Linux x1, unknown as Linux)" "$(run 1 --price 0.008 | jq -c '[.repos[1].workflows[] | [.name, .factor, .billedMinutes]], .osLooked, .osNot' | paste -sd' ' -)" '[["E2E",10,300],["CI",1,18],["Lint",null,1]] 2 1'
expect "no --price: no jobs asked" "$(: > "$GH_LOG"; run 1 >/dev/null; grep -c '/jobs' "$GH_LOG")" "0"
expect "--price: one jobs call per workflow with a run id, at most" "$(: > "$GH_LOG"; run 1 --price 0.008 >/dev/null; grep -c '/jobs' "$GH_LOG")" "3"
expect "--repo instead of the projects" "$(: > "$GH_LOG"; run 1 --repo acme/shop --repo acme/shop | jq -c '[.repos[].repo]'; grep -c . "$GH_LOG")" $'["acme/shop"]\n1'
expect "--days 7 moves the window" "$(: > "$GH_LOG"; run 1 --days 7 >/dev/null; grep -c 'created=%3E%3D2026-11-23' "$GH_LOG")" "5"
o="$(run 0 --price 0.008)"
has "text: total" "$o" "GitHub Actions, last 30 days: 309 min in 105 runs  \$4.63"
has "text: workflow" "$o" "    CI  18 min, 2 runs, 9 min each, 1 failed"
has "text: estimate" "$o" "an estimate"
has "text: the factors" "$o" "macOS 10"
has "text: a workflow not looked at" "$o" "1 workflow(s) could not be looked at and count as Linux"
run 1 --days 0 >/dev/null 2>&1; expect "--days 0" "$?" "2"
run 1 --repo nope >/dev/null 2>&1; expect "a bad --repo" "$?" "2"
run 1 --price cheap >/dev/null 2>&1; expect "a bad --price" "$?" "2"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo '{"workflow_runs":[]}'
G
has "no runs" "$(run 0 --repo acme/none)" "acme/none  0 min, 0 runs"
exit "$fails"

#!/bin/bash
# deploys wrapped (lib/x-wrapped.sh): the year in deploys from a made-up journal.
. "$(dirname "$0")/lib.sh"
set +e
export TZ=UTC DEPLOYS_NOW=1796000000   # 2026-11-30
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2025-12-31T10:00:00Z","platform":"Vercel","name":"old","result":"live","seconds":10}
{"at":"2026-01-05T09:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":95}
{"at":"2026-01-05T11:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":80}
{"at":"2026-01-05T12:00:00Z","platform":"Render","name":"api","result":"failed","seconds":30}
{"at":"2026-03-02T08:00:00Z","platform":"Render","name":"api","result":"live","seconds":300}
{"at":"2026-03-03T08:00:00Z","platform":"Vercel","name":"blog","result":"forced","seconds":42}
{"at":"2026-03-04T08:00:00Z","platform":"Vercel","name":"shop","result":"live"}
{"at":"2026-03-05T08:00:00Z","platform":"Vercel","name":"shop","result":"rollback"}
{"at":"2026-03-06T08:00:00Z","platform":"Vercel","name":"shop","result":"cancelled"}
not json
J
j="$(cli wrapped --json)"
expect "the year from the clock" "$(jq .year <<<"$j")" "2026"
expect "counts" "$(jq -c '[.live, .failed, .rollbacks, .projects]' <<<"$j")" "[5,1,1,3]"
expect "shipped most" "$(jq -c .topProject <<<"$j")" '{"name":"shop","deploys":3}'
expect "busiest day" "$(jq -c .busiestDay <<<"$j")" '{"day":"2026-01-05","deploys":2}'
expect "busiest month" "$(jq -r .busiestMonth.month <<<"$j")" "2026-03"
expect "fastest and slowest" "$(jq -c '[.fastest.name, .fastest.seconds, .slowest.name, .slowest.seconds]' <<<"$j")" '["blog",42,"api",300]'
expect "longest run: three after the failure" "$(jq .longestRun <<<"$j")" "3"
expect "build hours" "$(jq .buildHours <<<"$j")" "0.1"
expect "first and last" "$(jq -c '[.first.name, .first.day, .last.day]' <<<"$j")" '["shop","2026-01-05","2026-03-04"]'
o="$(cli wrapped)"
has "text: heading" "$o" "2026 in deploys"
has "text: counts" "$o" "5 deploys went live across 3 projects; 1 failed, 1 rollback"
has "text: fastest" "$o" "fastest build: 42s (blog, 2026-03-03)"
has "text: slowest" "$o" "slowest build: 5m 00s (api, 2026-03-02)"
m="$(cli wrapped --markdown)"
has "markdown heading" "$m" "## 2026 in deploys"
has "markdown list" "$m" "- shipped most: shop (3)"
expect "another year" "$(cli wrapped --year 2025 --json | jq -c '[.live, .topProject.name]')" '[1,"old"]'
has "a year without deploys" "$(cli wrapped --year 2024)" "No deploy went live in 2024"
expect "empty year json" "$(cli wrapped --year 2024 --json | jq -c '[.live, .topProject, .longestRun]')" '[0,null,0]'
cli wrapped --year 26 >/dev/null 2>&1; expect "a bad year is refused" "$?" "2"
cli wrapped --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
rm -f "$DEPLOYS_JOURNAL"; has "no journal" "$(cli wrapped)" "No deploy went live in 2026"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-04-01T08:00:00Z","platform":"vercel","name":"shop","result":"other","detail":"Started from the terminal"}
{"at":"2026-04-02T08:00:00Z","platform":"render","name":"api","result":"other","detail":"Started by deploy-changed from the terminal"}
{"at":"2026-04-02T09:00:00Z","platform":"cli","name":"disk","result":"live","detail":"Freed 2 GB"}
{"at":"2026-04-03T08:00:00Z","platform":"render","name":"api","result":"other","detail":"One-off job from the terminal"}
J
expect "a terminal alone: started counts, upkeep does not" "$(cli wrapped --json | jq -c '[.live, .started, .projects, .longestRun]')" '[0,2,2,2]'
has "text says started, not live" "$(cli wrapped)" "2 deploys started across 2 projects"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2025-01-05T08:00:00Z","platform":"vercel","name":"shop","result":"live","seconds":3600}
{"at":"2025-12-30T08:00:00Z","platform":"vercel","name":"shop","result":"failed"}
{"at":"2026-01-05T08:00:00Z","platform":"vercel","name":"shop","result":"live","seconds":3600}
{"at":"2026-01-06T08:00:00Z","platform":"vercel","name":"api","result":"live"}
J
t1="$(jq -n '"2026-06-01T00:00:00Z" | fromdateiso8601')"; t2="$(jq -n '"2027-06-01T00:00:00Z" | fromdateiso8601')"
expect "--compare: a running year against the same days" "$(DEPLOYS_NOW="$t1" cli wrapped --year 2026 --compare --json | jq -c '[.before.year, .before.live, .before.failed]')" '[2025,1,0]'
expect "--compare: a finished year against a whole one" "$(DEPLOYS_NOW="$t2" cli wrapped --year 2026 --compare --json | jq -c '[.before.live, .before.failed]')" '[1,1]'
has "--compare: the change in percent" "$(DEPLOYS_NOW="$t1" cli wrapped --year 2026 --compare)" "deploys: 2 (1, +100 %)"
has "--compare: nothing before" "$(DEPLOYS_NOW="$t1" cli wrapped --year 2025 --compare)" "nothing from 2024"
rm -f "$DEPLOYS_JOURNAL"; has "more lists it" "$(cli more)" "wrapped"
exit "$fails"

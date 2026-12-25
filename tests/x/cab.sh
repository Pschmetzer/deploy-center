#!/bin/bash
# deploys cab (lib/x-cab.sh): the change classes against the shared fixture (ios/Tests/fixtures/change-class, the same the
# iPhone's ChangeClass.swift is checked with), the report from the JSON of `changed`, the approvals of the team config.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NO_GITHUB=1
cases=ios/Tests/fixtures/change-class/cases.json
# The library of deploys (team_effective, die_usage); x_cab_main is called with SELF pointing at a fake `changed`.
# shellcheck source=../../deploys
DEPLOYS_LIB=1 . ./deploys >/dev/null 2>&1
set +e   # deploys turns on -e; the checks below look at exit codes themselves
json=0
while IFS=$'\t' read -r name want have; do
  expect "class: $name" "$have" "$want"
done < <(jq -r "$CAB_CLASS_JQ"'.[] | [.case, .want, (.thresholds as $t | .project | change_class($t) | .class)] | @tsv' "$cases")
expect "class: why names the kinds" "$(jq -c "$CAB_CLASS_JQ"'.[2].project | change_class | .why' "$cases")" '["touches: migrations"]'
expect "class: why names the title" "$(jq -r "$CAB_CLASS_JQ"'.[8].project | change_class | .why[0]' "$cases")" "title: Hotfix: checkout crashes on empty cart"

fake="$tmp/fake"
rows='[{"name":"shop-web","platform":"Vercel","pendingCommits":3,"risk":{"level":"green","reasons":[],"files":3},"pendingList":[{"n":12,"title":"Polish @someone https://example.test <b>x</b>"}]},
 {"name":"shop-api","platform":"Render","repo":"acme/shop-api","pendingCommits":2,"risk":{"level":"red","reasons":[{"kind":"migrations","level":"red"}],"files":5},"pendingList":[{"n":13,"title":"Add the orders table"}]},
 {"name":"shop-pay","platform":"Vercel","pendingCommits":1,"risk":{"level":"green","reasons":[],"files":1},"pendingList":[{"n":14,"title":"hotfix: double charge"}]},
 {"name":"shop-docs","platform":"Vercel","pendingCommits":0,"risk":{"level":"green","reasons":[],"files":0}},
 {"name":"shop-cron","platform":"Render","pendingCommits":null,"changed":true,"risk":null}]'
printf '#!/bin/bash\ncat <<'"'"'J'"'"'\n%s\nJ\n' "$rows" > "$fake"; chmod +x "$fake"
printf '{"projects":{"shop-api":{"approvals":2},"shop-web":{"approvals":1}}}' > "$DEPLOYS_CONFIG/overrides.json"
eff='{"projects":{"shop-web":{"changeClasses":{"value":{"maxFiles":2}}}}}'
expect "team limits of the project" "$(cab_from "$eff" <<<"$rows" | jq -r '.changes[] | select(.name == "shop-web") | "\(.class) \(.why[0])"')" "normal 3 files"

j="$(json=1; SELF="$fake"; x_cab_main)"
expect "json: waiting changes only" "$(jq -r '.total' <<<"$j")" "4"
expect "json: counts" "$(jq -c '.counts' <<<"$j")" '{"emergency":1,"normal":2,"standard":1}'
expect "json: emergency first" "$(jq -r '.changes[0].name' <<<"$j")" "shop-pay"
expect "json: approvals of the team config" "$(jq -r '.changes[] | select(.name == "shop-api") | .approvals' <<<"$j")" "2"
expect "json: commits not counted but changed" "$(jq -r '.changes[] | select(.name == "shop-cron") | .class' <<<"$j")" "normal"

t="$(SELF="$fake" x_cab_main)"
has "text: the head line" "$t" "4 changes waiting (1 emergency, 2 normal, 1 standard)"
has "text: a line with approvals" "$t" "shop-api (Render): 2 commits, risk red, needs 2 approvals — touches: migrations"
has "text: reads only" "$t" "nothing was deployed"
m="$(SELF="$fake" x_cab_main --markdown)"
has "markdown: a heading per class" "$m" "## Emergency (1)"
has "markdown: titles listed" "$m" "  - Add the orders table (acme/shop-api#13)"
expect "markdown: no mention survives" "$(grep -c '@someone' <<<"$m")" "0"
expect "markdown: no link survives" "$(grep -c 'https://' <<<"$m")" "0"
expect "markdown: no tag survives" "$(grep -c '<b>' <<<"$m")" "0"

printf '#!/bin/bash\necho "[]"\nexit 1\n' > "$fake"
out="$(SELF="$fake" x_cab_main)"; expect "exit code of changed is kept" "$?" "1"
has "nothing waiting" "$out" "Nothing is waiting."
has "and the report says it is incomplete" "$out" "could not be read"
cli cab --bad >/dev/null 2>&1; expect "unknown option: exit 2" "$?" "2"
has "listed in more" "$(cli more)" "cab"
exit "$fails"

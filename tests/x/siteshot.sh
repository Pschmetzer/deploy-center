#!/bin/bash
# deploys siteshot (lib/x-siteshot.sh): the paths and times of the app's before/after pictures; reads only.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYCENTER_DATA_DIR="$tmp/data"; d="$tmp/data/support/siteshots"; mkdir -p "$d"
list='[{"platform":"vercel","name":"shop","id":"prj_1"},{"platform":"railway","name":"api","id":"p1/s2"},{"platform":"vercel","name":"both","id":"a"},{"platform":"render","name":"both","id":"b"}]'
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; L="$1"; json="$2"; shift 2; all_json() { echo "$L"; }; x_siteshot_main "$@"' _ "$list" "$@" 2>&1; }
has "no picture yet: says how to get one" "$(run 0 shop)" "No picture of shop yet"
expect "no picture yet: nulls" "$(run 1 shop | jq -c '[.project, .before, .after]')" '["shop",null,null]'
: > "$d/vercel_prj_1-after.png"; : > "$d/vercel_prj_1-before.png"; : > "$d/vercel_prj_1_phone-after.png"
j="$(run 1 shop)"
expect "the two paths" "$(jq -r '.before.path, .after.path' <<<"$j")" "$d/vercel_prj_1-before.png
$d/vercel_prj_1-after.png"
expect "with a time" "$(jq '.after.at | test("^[0-9]{4}-.*Z$")' <<<"$j")" "true"
expect "the phone picture, none before it" "$(jq -c '[.phoneBefore, (.phoneAfter.path | endswith("vercel_prj_1_phone-after.png"))]' <<<"$j")" '[null,true]'
has "text" "$(run 0 vercel:shop)" "$d/vercel_prj_1-after.png"
expect "the app's own key" "$(run 1 vercel/prj_1 | jq -r .after.path)" "$d/vercel_prj_1-after.png"
: > "$d/railway_p1_s2-after.png"
expect "an id with a slash, as the app names it" "$(run 1 api | jq -r .after.path)" "$d/railway_p1_s2-after.png"
o="$(run 0 both)"; has "two platforms: says which" "$o" "vercel:both or render:both"
o="$(run 0 nosuch)"; has "an unknown project" "$o" "No project called nosuch"
run 1 >/dev/null; expect "no project: exit 2" "$?" "2"
has "more lists it" "$(cli more)" "siteshot"
exit "$fails"

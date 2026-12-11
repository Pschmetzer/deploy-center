#!/bin/bash
# deploys heatmap (lib/x-heatmap.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000   # a Monday
day=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
j="$(
  printf '{"at":"%s","platform":"vercel","name":"web","result":"live","detail":"x"}\n' "$(at $((now - 100)))" "$(at $((now - 200)))" "$(at $((now - 3*day)))"
  printf '{"at":"%s","platform":"vercel","name":"web","result":"failed","detail":"x"}\n' "$(at $((now - 3*day - 50)))"
  printf '{"at":"%s","platform":"render","name":"api","result":"live","detail":"x"}\n' "$(at $((now - 9*day)))"
  printf '{"at":"%s","platform":"render","name":"api","result":"live","detail":"old"}\n' "$(at $((now - 400*day)))"
  printf 'not json\n'
)"
h="$(heatmap_from "$now" 4 "" <<<"$j")"
expect "seven rows of four weeks" "$(jq -c '[(.grid|length), (.grid[0]|length)]' <<<"$h")" "[7,4]"
expect "totals count deploys and failures, the old line is out" "$(jq -c '[.total,.failures,.max]' <<<"$h")" "[4,1,2]"
expect "days after today are empty" "$(jq -c '[.grid[1][3], .grid[6][3]]' <<<"$h")" "[null,null]"
expect "today holds two deploys" "$(jq -c '.grid[0][3] | [.deploys, .failures]' <<<"$h")" "[2,0]"
expect "the first column starts on a Monday" "$(jq -r '.from' <<<"$h")" "2026-08-31"
expect "the project filter" "$(heatmap_from "$now" 4 api <<<"$j" | jq -c '[.total,.project]')" '[1,"api"]'
out="$(heatmap_print <<<"$h")"
has "text: a Monday row" "$out" "  Mon "
has "text: the failure mark" "$out" "!"
has "text: the total line" "$out" "4 deploys, 1 failures in 4 weeks"
expect "an empty journal is all dots" "$(heatmap_from "$now" 2 "" </dev/null | heatmap_print | sed -n 2p | tr -d ' ·' | sed 's/Mon//')" ""
cli heatmap --weeks 0 >/dev/null 2>&1; expect "cli: --weeks 0 refused" "$?" "1"
cli heatmap --weeks 105 >/dev/null 2>&1; expect "cli: --weeks 105 refused" "$?" "1"
cli heatmap --bad >/dev/null 2>&1; expect "cli: unknown option, exit 2" "$?" "2"
cli heatmap --weeks 3 >/dev/null 2>&1; expect "cli: an empty journal works" "$?" "0"
expect "cli: --json" "$(cli heatmap --weeks 2 --json | jq -c '[.weeks, .total]')" "[2,0]"
has "more lists it" "$(cli more)" "heatmap"
exit "$fails"

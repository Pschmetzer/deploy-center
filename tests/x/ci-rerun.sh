#!/bin/bash
# deploys ci-rerun (lib/x-ci-rerun.sh), with a stand-in gh and project list.
. "$(dirname "$0")/lib.sh"
set +e
export DEFRUNS='[{"databaseId":7,"displayTitle":"fix","workflowName":"CI","conclusion":"failure"}]'
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"o/shop\",\"ref\":\"main\"},{\"platform\":\"render\",\"name\":\"bare\"}]"; }
  gh() { echo "gh $*" >> "$HOME/calls"; [ "$2" != list ] || echo "${RUNS:-$DEFRUNS}"; }
  x_ci_rerun_main "$@"' _ "$@" 2>&1; }
: > "$HOME/calls"; run shop >/dev/null; expect "no terminal, no --yes: refused" "$?:$(grep -c rerun "$HOME/calls")" "1:0"
: > "$HOME/calls"; run shop --yes >/dev/null
expect "the failed jobs of the newest failed run" "$(tail -n 1 "$HOME/calls")" "gh run rerun 7 --failed --repo o/shop"
expect "nothing failed: said" "$(RUNS='[]' run shop --yes)" "No failed run of o/shop on main."
expect "green again: an older failure is left alone" "$(RUNS='[{"databaseId":8,"workflowName":"CI","conclusion":"success"},{"databaseId":7,"workflowName":"CI","conclusion":"failure"}]' run shop --yes)" "No failed run of o/shop on main."
for c in '""' '"cancelled"'; do
  expect "newer run without a result ($c): an older failure is left alone" "$(RUNS='[{"databaseId":8,"workflowName":"CI","conclusion":'"$c"'},{"databaseId":7,"workflowName":"CI","conclusion":"failure"}]' run shop --yes)" "No failed run of o/shop on main."
done
two='[{"databaseId":9,"displayTitle":"fix","workflowName":"CI","conclusion":"failure"},{"databaseId":8,"displayTitle":"fix","workflowName":"Lint","conclusion":"failure"},{"databaseId":6,"displayTitle":"old","workflowName":"CI","conclusion":"failure"}]'
: > "$HOME/calls"; out="$(RUNS="$two" run shop --yes)"
expect "every red workflow is started, each once" "$(grep 'run rerun' "$HOME/calls" | awk '{print $4}' | tr '\n' ' ')" "9 8 "
has "and they are named" "$out" '2 workflows are red on main: "fix" (CI), run 9, "fix" (Lint), run 8'
has "no repo" "$(run bare --yes)" "has no GitHub repo"
: > "$HOME/calls"; DEPLOYS_READONLY=1 run shop --yes >/dev/null; expect "observer: refused" "$(grep -c rerun "$HOME/calls")" "0"
exit "$fails"

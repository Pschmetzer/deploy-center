#!/bin/bash
# deploys vercel-budget (lib/x-vercel-budget.sh), with a stand-in vercel_run: what it would run, and nothing without a yes.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 DEPLOYS_VERCEL_TEAM=team_x bash -c '. ./deploys 2>/dev/null; set +e
  vercel_run() { echo "vercel $*"; }
  x_vercel_budget_main "$@"' _ "$@" 2>&1; }
expect "shows the team budget" "$(run)" "vercel billing budgets inspect --scope team_x"
expect "shows a project budget" "$(run shop)" "vercel billing budgets inspect --project shop --scope team_x"
o="$(run shop --set 50)"; expect "no terminal, no --yes: refused" "$?" "1"
has "says how" "$o" "--set 50 --yes"
expect "--yes sets the amount only" "$(run shop --set 50 --yes)" "vercel billing budgets set --amount 50 --project shop --scope team_x"
run --set 5.5 >/dev/null; expect "no cents" "$?" "2"
expect "observer: refused" "$(DEPLOYS_READONLY=1 run --set 5 --yes | grep -c 'Observer mode')" "1"
exit "$fails"

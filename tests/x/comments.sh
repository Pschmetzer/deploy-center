#!/bin/bash
# deploys comments (lib/x-comments.sh), with a stand-in vercel_run.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 DEPLOYS_VERCEL_TEAM=team_x bash -c '. ./deploys 2>/dev/null; set +e
  vercel_run() { echo "vercel $*"; }
  x_comments_main "$@"' _ "$@" 2>&1; }
expect "all branches" "$(run shop)" "vercel comments --project shop --all-branches --scope team_x"
expect "one branch" "$(run shop --branch feat/a)" "vercel comments --project shop --git-branch feat/a --scope team_x"
run >/dev/null; expect "a project is needed" "$?" "2"
run shop --branch -x >/dev/null; expect "a bad branch" "$?" "2"
exit "$fails"

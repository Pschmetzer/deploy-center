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

# --prs: the branch of each pull request, then its open threads; what cannot be read is null, never 0.
prs() { DEPLOYS_LIB=1 DEPLOYS_VERCEL_TEAM=team_x json="$J" bash -c '. ./deploys 2>/dev/null; set +e; json='"$J"'
  cli_limit() { case "$3" in */pulls/1) echo feat/two ;; */pulls/2) echo feat/none ;; */pulls/3) echo feat/text ;; *) return 1 ;; esac; }
  vercel_run() { case "$*" in
    *feat/two*--json*) echo "{\"threads\":[{\"id\":\"a\"},{\"id\":\"b\"}],\"pagination\":{\"next\":null}}" ;;
    *feat/two*) printf "thread \033a\nthread b\n" ;;
    *feat/none*) echo "{\"threads\":[]}" ;;
    *) echo "2 comments" ;; esac; }
  x_comments_main "$@"' _ "$@" 2>&1; }
J=1; out="$(prs shop --repo acme/shop --prs 1,2,3,4)"
expect "counts" "$(jq -c '[.prs[].open]' <<<"$out")" "[2,0,null,null]"
expect "the text of open threads, without control characters" "$(jq -r '.prs[0].text' <<<"$out")" "thread a
thread b"
expect "nothing skipped" "$(jq -r .skipped <<<"$out")" "0"
expect "at most ten" "$(prs shop --repo acme/shop --prs 1,1,1,1,1,1,1,1,1,1,1,1 | jq -c '[(.prs | length), .skipped]')" "[10,2]"
J=0; expect "as lines" "$(prs shop --repo acme/shop --prs 1,3)" "#1 feat/two: 2 open
#3 feat/text: comments not read"
run shop --prs 1 >/dev/null; expect "--prs needs --repo" "$?" "2"
run shop --repo acme/shop --prs '1;id' >/dev/null; expect "bad numbers" "$?" "2"
exit "$fails"

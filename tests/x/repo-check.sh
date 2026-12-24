#!/bin/bash
# deploys repo-check (lib/x-repo-check.sh): the seven repo checks in one run, with a stand-in deploys (SELF).
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
echo "$*" >> "$SELF_LOG"
case "$1" in
  vulns) echo '{"repos":[{"repo":"acme/shop","counts":{"critical":1,"high":0,"medium":1,"low":0}}],"open":2}' ;;
  scan-alerts) echo '{"repos":[{"repo":"acme/api"}],"secrets":1,"active":1,"code":2,"high":0}' ;;
  branch-protection) [ -n "$RC_FAIL" ] && exit 1; echo '{"repos":[{"repo":"acme/api","state":"unprotected"},{"repo":"acme/shop","state":"partial"}],"unprotected":1,"partial":1}' ;;
  actions-audit) echo '{"repos":[{"repo":"acme/shop","problems":0}],"problems":0,"warnings":3}' ;;
  runtimes) echo '{"projects":[],"problems":0}' ;;
  repo-hygiene) echo '{"repos":[{"repo":"acme/shop"},{"repo":"acme/api"}],"complete":1}' ;;
  bot-prs) echo '{"repos":[],"open":4,"green":2,"stale":1}' ;;
esac
S
chmod +x "$tmp/self"
export SELF_LOG="$tmp/self.log"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_repo_check_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1)"; rc=$?
expect "each check's JSON" "$(jq -c '[.vulns.open, .scan.secrets, .branches.unprotected, .actions.problems, .runtimes.problems, .hygiene.complete, .botPrs.open]' <<<"$j")" '[2,1,1,0,0,1,4]'
expect "problems: alerts, the secret, the branch" "$(jq .problems <<<"$j")" "4"
expect "nothing failed" "$(jq -c .failed <<<"$j")" "[]"
expect "exit 1 with a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
: > "$SELF_LOG"; run 1 --exit-zero >/dev/null
expect "each check once, the right flags" "$(sort "$SELF_LOG" | tr '\n' '|')" "actions-audit --json --exit-zero|bot-prs --json|branch-protection --json --exit-zero|repo-hygiene --json|runtimes --json --exit-zero|scan-alerts --json --exit-zero|vulns --json --exit-zero|"
# what could not be read is no all-clear
cat > "$tmp/blind" <<'S'
#!/bin/bash
case "$1" in
  vulns) echo '{"repos":[],"open":0,"unreadable":["acme/api"]}' ;;
  scan-alerts) echo '{"repos":[],"secrets":0,"code":0,"high":0,"readable":0,"secretsOff":["acme/api"],"codeOff":["acme/api"]}' ;;
  branch-protection) [ -n "$RC_FAIL" ] && exit 1; echo '{"repos":[],"unprotected":0,"partial":0,"unreadable":["acme/api"]}' ;;
  actions-audit) echo '{"repos":[],"problems":0,"warnings":0,"unreadable":[]}' ;;
  runtimes) echo '{"projects":[],"problems":0,"unreadable":[]}' ;;
  repo-hygiene) echo '{"repos":[],"complete":0,"unreadable":["acme/api"]}' ;;
  bot-prs) echo '{"repos":[],"open":0,"green":0,"stale":0,"unreadable":[]}' ;;
esac
S
chmod +x "$tmp/blind"
blind() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_repo_check_main "$@"' _ "$tmp/blind" "$@"; }
o="$(blind 0)"; rc=$?
expect "unread repos are named, not an exit code" "$rc" "0"
has "unread repos: named and marked" "$o" "Security alerts   ! not readable: acme/api; the rest: none open"
has "scanning off: named" "$o" "Scanning          ! off or not readable: acme/api; the rest:"
has "an info line is marked too" "$o" "Hygiene           ! not readable: acme/api"
has "a read line stays" "$o" "Actions             no risky pattern"
has "no all-clear" "$o" "this is no all-clear"
has "markdown heading without a count" "$(blind 0 --markdown)" "## Repo checks: not everything could be read"
expect "--exit-zero stays 0" "$(blind 0 --exit-zero >/dev/null; echo $?)" "0"
expect "a check that did not run is no exit 0" "$(RC_FAIL=1 blind 0 >/dev/null; echo $?)" "3"
expect "a check that cannot run is null" "$(RC_FAIL=1 run 1 --exit-zero | jq -c '[.branches, .failed, .problems]')" '[null,["branch-protection"],3]'
o="$(run 0 --exit-zero)"
has "text: vulns" "$o" "Security alerts   ! 2 open (1 critical, 0 high): acme/shop"
has "text: scan" "$o" "Scanning          ! 1 leaked secret, 2 code alerts: acme/api"
has "text: branches" "$o" "Branch protection ! 1 unprotected: acme/api"
has "text: actions" "$o" "Actions             no risky pattern, 3 warnings"
has "text: runtimes" "$o" "Runtimes            every pinned runtime supported"
has "text: hygiene" "$o" "Hygiene             1 of 2 repos have"
has "text: bot prs" "$o" "Bot pull requests   4 open, 2 green, 1 stale"
has "text: details" "$o" "Details: deploys vulns, scan-alerts"
has "text: failed" "$(RC_FAIL=1 run 0 --exit-zero)" "could not run (deploys branch-protection)"
m="$(run 0 --markdown --exit-zero)"
has "markdown: heading" "$m" "## Repo checks: 4 problems"
has "markdown: a line" "$m" "- **Branch protection** (needs a look): 1 unprotected: acme/api"
has "markdown: an info line" "$m" "- **Bot pull requests**: 4 open, 2 green, 1 stale"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"

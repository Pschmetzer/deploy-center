#!/bin/bash
# Tests for `deploys nightly-tests` (lib/x-nightly-tests.sh): the repos of the nightly check, the times spread over the
# window, one task per repo in tasks.json (new ones off, on/off kept by a sync), on/off per repo and for all, and the
# text a session gets. Fakes only: no network, no launchd, no routine is fired. Run: tests/nighttests-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 NO_COLOR=1 DEPLOYS_NOTIFY=0 LANG=C LC_ALL="" DEPLOYS_JOURNAL="$tmp/j.jsonl"
mkdir -p "$DEPLOYS_CONFIG"
# shellcheck source=../deploys
. ./deploys
set +e
ng_projects() {
  cat <<'JSON'
[{"name":"web","platform":"vercel","repo":"acme/shop","ref":"main"},
 {"name":"api","platform":"render","repo":"acme/shop","ref":"release"},
 {"name":"docs","platform":"vercel","repo":"acme/docs"},
 {"name":"blog","platform":"vercel","repo":"acme/blog","ref":"main"},
 {"name":"old","platform":"vercel","repo":"acme/old","ref":"main","paused":true}]
JSON
}
f="$DEPLOYS_CONFIG/tasks.json"
run() { ( x_nightly_tests_main "$@" ) 2>&1; }

# --- the plan: ids, times spread over the window, one task per repo ---
expect "id: owner and repo in a-z, 0-9 and -" "$(nt_id Acme/My_Shop.web)" "nt-acme-my-shop-web"
long="$(nt_id some-very-long-organisation-name/an-even-longer-repository-name)"
expect "id: a long name stays a valid task id" "$( [[ "$long" =~ ^[a-z0-9][a-z0-9-]{0,39}$ ]] && echo ok)" "ok"
expect "plan: acme/web-ui and acme/web_ui get different ids" "$(printf 'acme/web-ui\tmain\nacme/web_ui\tmain\nacme/x\tmain\n' | nt_plan 00:00-06:00 sonnet | jq -r '[.[].id] | (unique | length | tostring) + " " + (.[2])')" "3 nt-acme-x"
expect "plan: four repos spread over 00:00-06:00" "$(printf 'a/a\tmain\nb/b\tmain\nc/c\tmain\nd/d\tmain\n' | nt_plan 00:00-06:00 sonnet | jq -c '[.[].at]')" '["00:00","01:30","03:00","04:30"]'
expect "plan: a window over midnight wraps" "$(printf 'a/a\tmain\nb/b\tmain\n' | nt_plan 23:00-01:00 sonnet | jq -c '[.[].at]')" '["23:00","00:00"]'
expect "plan: no repo, no task" "$(printf '' | nt_plan 00:00-06:00 sonnet)" "[]"
expect "repos: once per repo (first branch), sorted, paused left out" "$(nt_repos | tr '\t' ' ' | tr '\n' ',')" "acme/blog main,acme/docs main,acme/shop main,"

# --- sync: new tasks are off, the block is there, tasks of others stay ---
jq -n '{version:1, blocks:[{id:"own", name:"Own", text:"x"}], tasks:[{id:"mine", repo:"acme/shop", blocks:["own"], schedule:{kind:"daily", at:"12:00", days:[1]}, model:"sonnet", on:true}]}' > "$f"
o="$(run sync)"
expect "sync: says how many" "$o" "3 repo(s) have a nightly test task (new ones are off), spread over 00:00-06:00."
expect "sync: one nt- task per repo, off, daily, spread" "$(jq -c '[.tasks[] | select(.id | startswith("nt-")) | [.id, .on, .schedule.at, .schedule.kind]]' "$f")" \
  '[["nt-acme-blog",false,"00:00","daily"],["nt-acme-docs",false,"02:00","daily"],["nt-acme-shop",false,"04:00","daily"]]'
expect "sync: the task of your own stays" "$(jq -c '[.tasks[] | select(.id == "mine") | .on]' "$f")" "[true]"
expect "sync: the block is there once" "$(jq '[.blocks[] | select(.id == "nightly-full-test")] | length' "$f")" "1"
expect "sync: the file passes the tasks check" "$(tasks_problems < "$f")" ""

# --- on / off ---
o="$(run on acme/docs)"
case "$o" in *"on for 1 repo(s)"*"deploys tasks schedule on"*) ok "on: one repo, and the hint to schedule tasks" ;; *) fail "on: one repo" "$o" ;; esac
expect "on: only that repo" "$(jq -c '[.tasks[] | select(.id | startswith("nt-")) | .on]' "$f")" "[false,true,false]"
run sync >/dev/null
expect "sync: keeps on/off" "$(jq -c '[.tasks[] | select(.id | startswith("nt-")) | .on]' "$f")" "[false,true,false]"
o="$(run on acme/nope)"
case "$o" in *"Not in the repos of the nightly check: acme/nope"*) ok "on: a repo outside the list is refused" ;; *) fail "on: unknown repo" "$o" ;; esac
o="$(run on 'acme/x;rm')"
case "$o" in *"not a repo"*) ok "on: a bad name is refused" ;; *) fail "on: bad name" "$o" ;; esac
run on --all >/dev/null
expect "on --all" "$(jq -c '[.tasks[] | select(.id | startswith("nt-")) | .on]' "$f")" "[true,true,true]"
run off acme/blog >/dev/null
expect "off: one repo" "$(jq -c '[.tasks[] | select(.id | startswith("nt-")) | .on]' "$f")" "[false,true,true]"

# --- a host that cannot be read must not keep a test running ---
( ng_projects() { [ -z "${NG_STRICT:-}" ] || return 1; echo '[]'; }; x_nightly_tests_main off acme/docs ) >/dev/null 2>&1
expect "off with an unreadable host" "$(jq -c '[.tasks[] | select(.id == "nt-acme-docs") | .on]' "$f")" "[false]"
run on acme/docs >/dev/null

# --- a repo that leaves the list loses its task; the window moves the times ---
ng_set --arg r acme/shop '.skip = [$r]'
run sync >/dev/null
expect "sync: a skipped repo's task goes" "$(jq -c '[.tasks[] | select(.id | startswith("nt-")) | .id]' "$f")" '["nt-acme-blog","nt-acme-docs"]'
expect "window: default" "$(run window)" "00:00-06:00"
o="$(run window 25:00-06:00)"; case "$o" in *Usage*) ok "window: a bad time is refused" ;; *) fail "window: bad" "$o" ;; esac
run window 01:00-05:00 >/dev/null
expect "window: times spread anew" "$(jq -c '[.tasks[] | select(.id | startswith("nt-")) | .schedule.at]' "$f")" '["01:00","03:00"]'

# --- list, status, the text that goes out ---
expect "status: rows with on and the time" "$(run status | jq -c '[.window, (.repos[] | [.repo, .at, .on])]')" '["01:00-05:00",["acme/blog","01:00",false],["acme/docs","03:00",true]]'
o="$(run list)"; case "$o" in *acme/docs*03:00*on*) ok "list: a table" ;; *) fail "list" "$o" ;; esac
p="$(tasks_conf | tasks_payload nt-acme-docs 2026-12-15)"
case "$p" in *"Task: Nightly full test: main"*"lint, typecheck, tests, build"*"Never switch a test"*"Work only in acme/docs"*) ok "payload: branch, the full test, the rules" ;; *) fail "payload" "$p" ;; esac
case "$(LANG=de_DE.UTF-8 run prompt)" in *Volltest*) ok "prompt: German when the system speaks German" ;; *) fail "prompt: German" "" ;; esac
o="$(env -u DEPLOYS_LIB bash ./deploys nightly tests window 2>&1)"
expect "deploys nightly tests: the same command" "$o" "01:00-05:00"

echo
[ "$fails" = 0 ] && echo "nighttests: all passed" || echo "nighttests: $fails failed"
[ "$fails" = 0 ]

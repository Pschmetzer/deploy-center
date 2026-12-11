#!/bin/bash
# deploys limit (lib/x-limit.sh): at most n production starts per hour or day; over it a start is refused like a lock.
. "$(dirname "$0")/lib.sh"
has "nothing set" "$(cli limit)" "No limit"
has "set 2/h" "$(cli limit shop 2/h)" "at most 2 production start(s) per hour"
expect "stored" "$(jq -c .shop "$DEPLOYS_CONFIG/limits.json")" '{"max":2,"per":"h"}'
cli limit vercel:blog 10/d >/dev/null
expect "platform:name is the bare name" "$(jq -r '.blog.per' "$DEPLOYS_CONFIG/limits.json")" "d"
expect "--json lists both, nothing counted yet" "$(cli limit --json | jq -c 'map([.project, .now]) | sort')" '[["blog",0],["shop",0]]'
# two starts in the last hour (one forced), one old start, one outcome line and one preview that do not count
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; old="$(date -u -d '-2 hours' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-2H +%Y-%m-%dT%H:%M:%SZ)"
{
  printf '{"at":"%s","platform":"Vercel","name":"shop","result":"other","detail":"Started from the terminal at abc1234 (dpl_1)"}\n' "$old"
  printf '{"at":"%s","platform":"Vercel","name":"shop","result":"other","detail":"Started from the terminal at abc1235 (dpl_2)"}\n' "$now"
  printf '{"at":"%s","platform":"Vercel","name":"shop","result":"live","seconds":40,"detail":""}\n' "$now"
  printf '{"at":"%s","platform":"Vercel","name":"shop","result":"preview","detail":"Started from the terminal"}\n' "$now"
  printf '{"at":"%s","platform":"Vercel","name":"shop","result":"forced","detail":"Deployed in the window \\"fri\\": hotfix"}\n' "$now"
  printf '{"at":"%s","platform":"Vercel","name":"blog","result":"other","detail":"Started by deploy-changed from the terminal"}\n' "$old"
} > "$DEPLOYS_JOURNAL"
expect "counted: 2 for shop in the hour, 1 for blog in the day" "$(cli limit --json | jq -c 'map([.project, .now]) | sort')" '[["blog",1],["shop",2]]'
has "the list says shop is closed" "$(cli limit)" "closed until"
# the lock path refuses it (lock_denied asks limit_denied), --force goes ahead
r="$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied vercel:shop' 2>&1)"
has "lock_denied names the limit" "$r" "shop had 2 production start(s) in the last hour, its limit is 2/h"
expect "another project is free" "$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied blog' 2>&1)" ""
( export DEPLOYS_LIB=1; . ./deploys; export forced=0 window_checked=""; freeze_check shop ) >/dev/null 2>&1; expect "freeze_check refuses shop" "$?" "1"
( export DEPLOYS_LIB=1; . ./deploys; export forced=1 window_checked=""; freeze_check shop ) >/dev/null 2>&1; expect "--force goes ahead" "$?" "0"
# a real lock still wins and says so
export DEPLOYS_LOCKS="$tmp/project-locks.json"
cli lock blog "migration" >/dev/null 2>&1
has "a lock is named first" "$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied blog' 2>&1)" "blog is locked: migration"
expect "a lock file without shop still asks the limit" "$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied shop' 2>&1 | cut -c1-8)" "shop had"
unset DEPLOYS_LOCKS
has "off" "$(cli limit shop off)" "shop has no limit any more"
expect "and shop is free" "$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied shop' 2>&1)" ""
cli limit shop off >/dev/null 2>&1; expect "off twice: exit 1" "$?" "1"
cli limit shop 0/h >/dev/null 2>&1; expect "0/h: exit 2" "$?" "2"
cli limit shop 3/w >/dev/null 2>&1; expect "3/w: exit 2" "$?" "2"
cli limit "../x" 3/h >/dev/null 2>&1; expect "a path is no project: exit 2" "$?" "2"
cli limit shop >/dev/null 2>&1; expect "no value: exit 2" "$?" "2"
# one limit for all projects together (IDEEN-21-cli-b #5)
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{ printf '{"at":"%s","platform":"Vercel","name":"a","result":"other","detail":"Started from the terminal"}\n' "$now"
  printf '{"at":"%s","platform":"Vercel","name":"b","result":"other","detail":"Started from the terminal"}\n' "$now"; } > "$DEPLOYS_JOURNAL"
has "set '*'" "$(cli limit '*' 2/h)" "at most 2 production start(s) per hour"
expect "counted over all projects" "$(cli limit --json | jq -c '.[] | select(.project == "*") | .now')" "2"
has "the list says all projects" "$(cli limit)" "* (all projects)"
has "a third project is refused by it" "$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied c' 2>&1)" "all projects together had 2 production start(s) in the last hour"
cli limit c 5/h >/dev/null
has "its own limit is not used up, the one for all is" "$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied c' 2>&1)" "the limit for all is 2/h"
cli limit '*' off >/dev/null
expect "without it c is free" "$(bash -c 'DEPLOYS_LIB=1; . ./deploys; lock_denied c' 2>&1)" ""
cli limit c off >/dev/null
has "listed in more" "$(cli more)" "limit"
exit "$fails"

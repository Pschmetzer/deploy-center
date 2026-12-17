#!/bin/bash
# Round 35 (docs/IDEEN-35.md, cli): schedules, closed times over midnight, agenda, small parsers. No network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in: $2" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
# No launchctl here (as on Linux): the schedules write their files and say how to run them from cron.
# A folder that has one (on macOS /bin, which also holds bash) is replaced by links to everything else in it.
pathnolc="" i=0; IFS=: read -ra parts <<<"$PATH"
for d in "${parts[@]}"; do
  if [ -x "$d/launchctl" ]; then
    m="$tmp/nolc$((i += 1))"; mkdir -p "$m"
    for f in "$d"/*; do [ "${f##*/}" = launchctl ] || ln -s "$f" "$m/"; done
    d="$m"
  fi
  pathnolc="$pathnolc${pathnolc:+:}$d"
done
cli() { PATH="$pathnolc" bash ./deploys "$@"; }

cli schedule daily 03:00 >/dev/null 2>&1; expect "schedule daily without launchctl: exit 0" "$?" 0
cli schedule daily 05:00 --name nightly-shop >/dev/null 2>&1; expect "schedule daily --name: exit 0" "$?" 0
cli morning schedule on 07:30 >/dev/null 2>&1; expect "morning schedule on without launchctl: exit 0" "$?" 0
out="$(DEPLOYS_NOW="mon 03:59 2026-12-14" cli agenda --days 1)"
has "agenda: the named daily deploy is listed" "$out" "nightly-shop"
has "agenda: and the unnamed one" "$out" "03:00"

cli freeze add sat-sun 22 06 >/dev/null 2>&1
has "zones: a closed time from last evening still shows this morning" "$(DEPLOYS_NOW="mon 03:59 2026-12-14" cli zones --days 1)" "Mon 06:00"
cal="$(DEPLOYS_NOW="mon 03:59 2026-12-14" cli calendar --days 1 --freezes-only 2>/dev/null)"
has "calendar: the closed time over midnight into today is an event" "$cal" "DTEND:20261214T060000"

for c in "morning --bogus" "streak --bogus" "calendar --bogus"; do
  # shellcheck disable=SC2086  # the words are the command
  cli $c >/dev/null 2>&1; expect "$c: a wrong option exits 2" "$?" 2
done

# nightly history: local time, not UTC.
mkdir -p "$DEPLOYS_CONFIG"
echo '[{"at":1700000000,"summary":"ok","repos":1,"tookSec":5,"results":[]}]' > "$tmp/h.json"
expect "nightly history: the time is local" "$(TZ=Europe/Berlin DEPLOYS_LIB=1 bash -c '. ./deploys; ng_history_print' < "$tmp/h.json" 2>/dev/null | cut -c12-16)" "23:13"

echo; [ "$fails" = 0 ] && echo "cli-r35: all passed" || echo "cli-r35: $fails failed"
[ "$fails" = 0 ]

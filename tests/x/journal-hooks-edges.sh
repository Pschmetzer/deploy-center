#!/bin/bash
# The journal chain when entries are written at the same time, and hook_run at its edges. Fixtures only.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e

for i in 1 2 3 4 5 6 7 8 9 10 11 12; do journal_add vercel "p$i" live "at the same time" 2>>"$tmp/err" & done
wait
expect "parallel entries: none is lost" "$(grep -c . "$DEPLOYS_JOURNAL")" "12"
v="$(cli journal verify --json)"; rc=$?
expect "parallel entries: the chain holds" "$rc:$(jq -r '[.linked, .unlinked, (.broken | length), .truncated] | join(",")' <<<"$v")" "0:11,0,0,false"
expect "parallel entries: every line is JSON" "$(jq -c . "$DEPLOYS_JOURNAL" | grep -c .)" "12"
expect "parallel entries: no lock is left" "$([ -e "$DEPLOYS_JOURNAL.lock" ] && echo locked)" ""

CONFIG_DIR="$DEPLOYS_CONFIG"; hd="$CONFIG_DIR/hooks.d"; mkdir -p "$hd"; chmod 700 "$hd"
hook() { printf '#!/bin/bash\n%s\n' "$2" > "$hd/$1"; chmod "${3:-755}" "$hd/$1"; }
hook pre-deploy-env 'echo "$DEPLOYS_HOOK $DEPLOYS_PLATFORM $DEPLOYS_PROJECT $DEPLOYS_SHA $DEPLOYS_TARGET" >&2'
hook_run pre-deploy fake web abc123 2>"$tmp/h"
expect "hook_run: the hook gets the start's values" "$(cat "$tmp/h")" "pre-deploy fake web abc123 production"
for n in pre-deploy.bak 'pre-deploy.sh~' pre-deploy.disabled; do hook "$n" "echo ran-$n >&2; exit 1"; done
hook_run pre-deploy fake web abc123 2>"$tmp/h"; rc=$?
expect "hook_run: backup and disabled files are no hooks" "$rc:$(grep -c '^ran-' "$tmp/h")" "0:0"
rm -f "${hd:?}"/*
hook outside 'echo outside >&2; exit 1'; mv "$hd/outside" "$tmp/outside"; ln -s "$tmp/outside" "$hd/pre-deploy-link"
hook_run pre-deploy fake web abc123 2>"$tmp/h"; rc=$?
expect "hook_run: a symbolic link is not run" "$rc:$(grep -c 'symbolic link' "$tmp/h"):$(grep -cx outside "$tmp/h")" "0:1:0"
rm -f "${hd:?}"/*
hook post-deploy-1 'exit 3'; hook post-deploy-2 'echo second >&2'
hook_run post-deploy fake web abc123 ready 2>"$tmp/h"; rc=$?
expect "hook_run: a failed post-deploy hook stops nothing" "$rc:$(grep -c 'exited 3' "$tmp/h"):$(grep -cx second "$tmp/h")" "0:1:1"
rm -f "${hd:?}"/*
hook pre-deploy-1 'echo ran >&2'; chmod 777 "$hd"
hook_run pre-deploy fake web abc123 2>"$tmp/h"
expect "hook_run: in a folder everyone can write, nothing runs" "$(grep -c 'no hook was run' "$tmp/h"):$(grep -cx ran "$tmp/h")" "1:0"
chmod 700 "$hd"

exit "$fails"

#!/bin/bash
# The update line of --version and doctor (lib/selfupdate.sh): stderr only, once a day. The release list is a local folder.
. "$(dirname "$0")/lib.sh"
rel="$tmp/rel/latest/download"; mkdir -p "$rel"
printf '%064d  deploys-cli-999.0.0.tar.gz\n' 0 > "$rel/checksums.txt"
export DEPLOYS_UPDATE_BASE="file://$tmp/rel" DEPLOYS_UPDATE_HINT=always
v="$(tr -d '[:space:]' < VERSION)"
out="$(cli --version 2>"$tmp/err")"
expect "--version: stdout is still only the version" "$out" "$v"
has "--version: names the newer release" "$(cat "$tmp/err")" "A newer deploys is out: 999.0.0"
rm "$rel/checksums.txt"
cli --version >/dev/null 2>"$tmp/err"
has "the same day: the kept answer, nothing asked" "$(cat "$tmp/err")" "999.0.0"
cli doctor >/dev/null 2>"$tmp/err"
has "doctor says it too" "$(cat "$tmp/err")" "999.0.0"
rm -f "$DEPLOYS_CONFIG"/latest.*
out="$(cli --version 2>"$tmp/err")"; rc=$?
expect "no release list: still fine" "$rc $out" "0 $v"
expect "no release list: says nothing" "$(cat "$tmp/err")" ""
rm -f "$DEPLOYS_CONFIG"/latest.*; printf '%064d  deploys-cli-999.0.0.tar.gz\n' 0 > "$rel/checksums.txt"
DEPLOYS_UPDATE_HINT=off cli --version >/dev/null 2>"$tmp/err"
expect "off: says nothing" "$(cat "$tmp/err")" ""
DEPLOYS_UPDATE_HINT='' cli --version >/dev/null 2>"$tmp/err"
expect "without a terminal: says nothing" "$(cat "$tmp/err")" ""
[ "$fails" = 0 ]

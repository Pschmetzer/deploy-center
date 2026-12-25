#!/bin/bash
# The website's sample status page (scripts/build-status-demo.sh): the committed files are what the script writes,
# and they keep to the site's rules (noindex, no inline script or style).
. "$(dirname "$0")/lib.sh"
command -v jq >/dev/null 2>&1 || { echo "skip: jq is missing"; exit 0; }
scripts/build-status-demo.sh "$tmp/site" >/dev/null 2>&1; expect "status demo: builds" "$?" 0
for d in status-demo de/status-demo; do
  expect "$d: committed files are current (else run scripts/build-status-demo.sh)" "$(diff -r "$tmp/site/$d" "site/$d" >/dev/null 2>&1; echo $?)" 0
  expect "$d: noindex, no inline script or style" \
    "$(grep -c 'content="noindex"' "site/$d/index.html") $(grep -cE '<style|<script>| style=|unsafe-inline' "site/$d/index.html")" "1 0"
done
exit "$fails"

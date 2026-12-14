#!/bin/bash
# Round 60 (docs/IDEEN-60.md): access-check, sitemap-check, page-weight (tests/x/page-weight.sh), is-live, deputies, pin, actions-audit, texts.
# Stand-ins and files only; no network, nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
# Under set -euo pipefail, as in the real CLI (tests that call set +e never see an early end).
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# A big home page or sitemap: read in part, not a silent end with exit 141.
{ printf '<html><body>'; i=0; while [ $i -lt 30000 ]; do printf '<a href="/p%05d">page %05d link text</a>\n' $i $i; i=$((i+1)); done; } > "$tmp/big.html"
expect "access-check: a page over 800 KB is scanned" "$(strict 'x="$(a11y_scan < "$1")"; jq -r ".links > 0" <<<"$x"' "$tmp/big.html" 2>&1)" true
{ printf '<urlset>'; i=0; while [ $i -lt 90000 ]; do printf '<url><loc>https://example.com/p%05d</loc></url>\n' $i; i=$((i+1)); done; } > "$tmp/big.xml"
expect "sitemap-check: a sitemap over 5 MB is read" "$(strict 'x="$(sm_parse < "$1")"; jq -r ".locs | length > 1000" <<<"$x"' "$tmp/big.xml" 2>&1)" true

# deputies: --until without a date is a wrong call that says so.
out="$(cli deputies set team-web sam --until 2>&1)"; rc=$?
expect "deputies --until without a date: exit 2" "$rc" 2
has "deputies: and says why" "$out" "--until takes a date"

# pin: a pin without a time does not stop the list.
printf '{"web":{"sha":"abcdef1234567"}}' > "$DEPLOYS_CONFIG/pins.json"
out="$(cli pin 2>&1)"; rc=$?
expect "pin: a pin without a time is listed" "$rc" 0
expect "pin: no jq error" "$(grep -c 'jq: error' <<<"$out")" 0
expect "pin web: no jq error" "$(cli pin web 2>&1 | grep -c 'jq: error')" 0

# actions-audit: pull_request.base.ref is the repo's own branch, head.ref is not.
y='jobs:
  a:
    steps:
      - run: echo "${{ github.event.pull_request.base.ref }}"
      - run: echo "${{ github.event.pull_request.head.ref }}"'
out="$(strict 'aa_scan <<<"$1"' "$y" 2>&1)"
expect "actions-audit: base.ref is no problem" "$(grep -c 'base.ref' <<<"$out")" 0
expect "actions-audit: head.ref still is" "$(grep -c 'head.ref' <<<"$out")" 1

# is-live: no repo holds it: --exit-zero is 0, --json is 1 like the text.
mkdir -p "$tmp/bin"
printf '#!/bin/bash\n[ "$1 ${2:-}" = "list --json" ] && echo %s\n' "'[{\"platform\":\"vercel\",\"name\":\"blog\",\"repo\":\"me/blog\",\"lastSha\":\"cccccccccccccccc\"}]'" > "$tmp/self"; chmod +x "$tmp/self"
printf '#!/bin/bash\necho "gh: Not Found (HTTP 404)" >&2; exit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
il() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_is_live_main "$@"' _ "$tmp/self" "$@"; }
il 0 1234567abc --exit-zero >/dev/null 2>&1; expect "is-live: no repo holds it, --exit-zero" "$?" 0
il 1 1234567abc >/dev/null 2>&1; expect "is-live: no repo holds it, --json" "$?" 1
il 0 1234567abc >/dev/null 2>&1; expect "is-live: no repo holds it, text" "$?" 1

# Singular texts.
has "actions-audit: 1 problem" "$(strict 'aa_print "$1"' '{"problems":1,"warnings":1,"repos":[{"repo":"acme/web","problems":1,"warnings":1,"workflows":[{"file":"ci.yml","problems":["p"],"warnings":["w"]}]}]}')" "1 workflow, 1 problem, 1 warning"
has "access-check: 1 link" "$(strict 'a11y_print "$1"' '{"problems":0,"sites":[{"project":"vercel:web","reached":true,"scan":{"links":1,"buttons":1,"fields":1},"problems":[],"notes":[]}]}')" "1 link, 1 button, 1 form field"
has "runtimes: 1 day" "$(strict 'rt_print "$1"' '{"problems":1,"projects":[{"platform":"vercel","name":"web","runtime":"node","version":"18","spec":"18","source":"package.json","eol":"2026-12-13","daysLeft":-1,"state":"ended"}]}' 2>&1)" "1 day ago"

[ "$fails" -eq 0 ] && echo "All round 60 tests passed." || { echo "$fails failed"; exit 1; }

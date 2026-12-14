#!/bin/bash
# Round 61 (docs/IDEEN-61.md): follow, asof, share, error-watch. Stand-ins only; no network, nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
# Under set -euo pipefail, as in the real CLI.
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }
now="$(date +%s)"

# follow: the journal names the platform by its label; a start of "Vercel" is followed as vercel:shop.
jq -nc --argjson t "$((now - 60))" '{t:$t, at:($t | todate), platform:"Vercel", name:"shop", result:"other", detail:"Started from the terminal (dpl_abc123)"}' > "$DEPLOYS_JOURNAL"
mkdir -p "$tmp/w"; printf '#!/bin/bash\n[ "$1" = watch ] && echo "{\\"project\\":\\"$2\\",\\"phase\\":\\"ready\\"}"\n' > "$tmp/w/self"; chmod +x "$tmp/w/self"
out="$(strict 'SELF="$1"; json=1; x_follow_main' "$tmp/w/self" 2>/dev/null)"
expect "follow: a start the journal names by label is followed" "$(jq -c '[.live, .projects[0].project]' <<<"$out")" '[1,"vercel:shop"]'
# A watch that answers nothing counts as unknown, not as nothing.
printf '#!/bin/bash\nexit 3\n' > "$tmp/w/none"; chmod +x "$tmp/w/none"
out="$(strict 'SELF="$1"; json=1; x_follow_main' "$tmp/w/none" 2>/dev/null)"
expect "follow: a watch without an answer is unknown" "$(jq -c '[.live, .other]' <<<"$out")" '[0,1]'

# asof: a moment out of range is a wrong call with a message, not a silent end.
for m in 99999d 1234567h 2026-13-45; do
  o="$(cli asof "$m" 2>&1)"; rc=$?
  expect "asof $m: exit 2" "$rc" 2
  has "asof $m: says why" "$o" "is no moment"
done

# share: one project that could not be read keeps the others; without --offline it does not blame --offline.
o="$(strict 'SELF=false; changed_json() { echo "[{\"name\":\"shop\",\"pendingCommits\":3}]"; return 1; }; x_share_main' 2>/dev/null)"
has "share: the projects that were read are kept" "$o" '`shop`'
o="$(strict 'SELF=false; changed_json() { return 1; }; x_share_main' 2>/dev/null)"
has "share: nothing read, not --offline" "$o" "Waiting: could not be read"
has "share: --offline says so" "$(strict 'SELF=false; x_share_main --offline' 2>/dev/null)" "not read (--offline)"

# error-watch: a runtime log that cannot be read is an error, not "0 new error lines".
printf '#!/bin/bash\necho "Error: no runtime logs here" >&2; exit 1\n' > "$tmp/w/nolog"; chmod +x "$tmp/w/nolog"
o="$(strict 'SELF="$1"; sleep() { :; }; x_error_watch_main shop --minutes 1 --every 30' "$tmp/w/nolog" 2>&1)"; rc=$?
expect "error-watch: an unreadable log: exit 1" "$rc" 1
has "error-watch: and says so" "$o" "Could not read the runtime log of shop"

[ "$fails" -eq 0 ] && echo "All round 61 tests passed." || { echo "$fails failed"; exit 1; }

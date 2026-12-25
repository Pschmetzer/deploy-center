#!/bin/bash
# deploys check-run (lib/x-check-run.sh): neutral while commits wait, green once live, nothing without --yes, with
# stand-ins for deploys and gh.
. "$(dirname "$0")/lib.sh"
set +e
H=1111111111111111111111111111111111111111
L=2222222222222222222222222222222222222222
cat > "$tmp/self" <<'S'
#!/bin/bash
cat "$PROJECT_JSON"
S
chmod +x "$tmp/self"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  *"-X POST"*|*"-X PATCH"*) [ -z "${REFUSE:-}" ] || { echo "gh: Resource not accessible (HTTP 403)" >&2; exit 1; } ;;
  *"commits?sha="*) echo 2222222222222222222222222222222222222222 ;;
  *"commits/2222222222222222222222222222222222222222/check-runs"*".check_runs[0].conclusion"*) echo neutral ;;
  *"commits/2222222222222222222222222222222222222222/check-runs"*) echo '{"id":7,"conclusion":"neutral","title":"Not live, 1 commit waiting"}' ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log" PROJECT_JSON="$tmp/p.json"
project() { printf '[{"id":"prj1","name":"shop","repo":"acme/shop","headSha":"%s","lastSha":"%s","changed":%s,"pendingCommits":%s%s}]' "$H" "$L" "$1" "$2" "${3:-}" > "$PROJECT_JSON"; : > "$GH_LOG"; }
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; resolve() { PLAT=vercel; PNAME=shop; PID=prj1; }; x_check_run_main "$@"' _ "$tmp/self" "$@" 2>&1; }

project true 3
has "without --yes: says what it would do" "$(run shop)" 'neutral, "Not live, 3 commits waiting"'
expect "without --yes: GitHub is not called" "$(wc -l < "$GH_LOG" | tr -d ' ')" 0
has "--yes: neutral on the head" "$(run shop --yes)" 'at 1111111: neutral'
has "a new check run is created" "$(cat "$GH_LOG")" "-X POST repos/acme/shop/check-runs -f name=Deploy Center: shop -f head_sha=$H"
project false 0
out="$(run shop --yes)"
has "live: success on the head" "$out" 'at 1111111: success, "Live on vercel"'
has "live: the earlier neutral check turns green" "$out" "Live now: 2222222."
has "the old one is updated, not doubled" "$(cat "$GH_LOG")" "-X PATCH repos/acme/shop/check-runs/7 -f status=completed -f conclusion=success"
project true 3 ',"fetchError":"timeout"'
has "an unread live deploy writes nothing" "$(run shop --yes; echo "rc=$?")" "could not be read"
expect "… and calls no GitHub" "$(wc -l < "$GH_LOG" | tr -d ' ')" 0
project true 2
has "a token that may not write checks is explained" "$(REFUSE=1 run shop --yes)" "Only a GitHub App's token"
has "a bad name is refused" "$(run shop --name 'a;b' --yes)" "Not a check name"
mkdir -p "$DEPLOYS_CONFIG"; : > "$DEPLOYS_CONFIG/readonly"
has "observers are refused" "$(run shop --yes)" "Observer mode"
exit "$fails"

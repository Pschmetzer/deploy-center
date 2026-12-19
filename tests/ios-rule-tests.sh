#!/bin/bash
# "Waiting" is decided twice: by `deploys` (CHANGED_RULE) and by the iPhone app (PhoneProject.changed).
# Both run here through the same cases (tests/fixtures/changed-rule/cases.json); ios/App/Clients.swift
# (and LogMask.swift, which it uses) is compiled along on macOS so a change there that breaks without UIKit shows. A case marked
# "known": "ios: ..." is a difference the iPhone app still has; it is reported, not failed.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -euo pipefail
cd "$(dirname "$0")/.."
cases=tests/fixtures/changed-rule/cases.json
fails=0

echo "--- the Siri phrases"
python3 -I scripts/check-shortcuts.py || fails=$((fails+1))
echo "--- the iPhone app's files without UIKit are all tested"
python3 -I scripts/check-ios-pure.py || fails=$((fails+1))
echo "--- the iPhone app's security and privacy rules (writes, Face ID, links, keychain, lock screen, logs, sharing)"
python3 -I ios/Tests/check-security.py || fails=$((fails+1))
echo "--- each of those rules catches a broken copy"
python3 -I ios/Tests/check-security-mutants.py || fails=$((fails+1))
echo "--- the QR code from the Mac: which codes the iPhone takes, and for how long"
python3 -I ios/Tests/check-qr-rules.py || fails=$((fails+1))
echo "--- the managed app configuration: the MDM form and the app read the same keys"
python3 -I ios/Tests/check-managed-config.py || fails=$((fails+1))
echo "--- the team rules of the iPhone app (ios/App/TeamRules.swift): its fixture is a file deploys accepts, and its checks"
if DEPLOYS_CONFIG="$(mktemp -d)" bash ./deploys team validate ios/Tests/fixtures/team/deploy-center.json >/dev/null; then echo "ok   the team fixture passes deploys team validate"
else echo "FAIL ios/Tests/fixtures/team/deploy-center.json: deploys team validate refuses it"; fails=$((fails+1)); fi
audit_out="$(mktemp)"; rm -f "$audit_out"
if team_out="$(AUDIT_OUT="$audit_out" bash ios/Tests/team-rules.sh 2>&1)"; then grep -v '^ok' <<<"$team_out" || true
else printf '%s\n' "$team_out" | grep -v '^ok' | tail -n 20; fails=$((fails+1)); fi
echo "--- the audit log of the iPhone app (ios/App/AuditLog.swift): deploys journal verify checks a file the app wrote"
if [ -s "$audit_out" ]; then
  v="$(DEPLOYS_CONFIG="$(mktemp -d)" DEPLOYS_JOURNAL="$audit_out" bash ./deploys journal verify --json 2>/dev/null)" || true
  if [ "$(jq -c '[.lines, .linked, (.broken | length)]' <<<"${v:-null}" 2>/dev/null)" = "[5,4,0]" ]; then echo "ok   deploys journal verify: the iPhone's chain holds"
  else echo "FAIL deploys journal verify on the iPhone's audit log: ${v:-no answer}"; fails=$((fails+1)); fi
  sed -i.bak '3s/shop-api/shop-apx/' "$audit_out"
  v="$(DEPLOYS_CONFIG="$(mktemp -d)" DEPLOYS_JOURNAL="$audit_out" bash ./deploys journal verify --json 2>/dev/null)" || true
  if [ "$(jq -c '.broken' <<<"${v:-null}" 2>/dev/null)" = "[4]" ]; then echo "ok   deploys journal verify: a changed iPhone line is found"
  else echo "FAIL deploys journal verify missed a changed line: ${v:-no answer}"; fails=$((fails+1)); fi
  rm -f "$audit_out" "$audit_out.bak"
else echo "skip the audit log cross-check (no swiftc here)"; fi

echo "--- the script's rule"
rule="$(DEPLOYS_LIB=1 DEPLOYS_CONFIG="$(mktemp -d)" bash -c '. ./deploys >/dev/null 2>&1; printf "%s" "$CHANGED_RULE"')"
[ -n "$rule" ] || { echo "FAIL CHANGED_RULE not found in deploys"; exit 1; }
# The script's names: lastSha/lastAt for what is live, phase for a running build.
got="$(jq '[.[] | {deployable, paused, fetchError, compareStatus, lastSha: .liveSha, headSha, lastAt: .liveAt, headAt,
               phase: (if .building then "building" else "ready" end)}]' "$cases" | jq -c "$rule | map(.changed)")"
while IFS=$'\t' read -r name want have; do
  if [ "$want" = "$have" ]; then echo "ok   $name"; else echo "FAIL $name: expected [$want], got [$have]"; fails=$((fails+1)); fi
done < <(jq -r --argjson got "$got" 'to_entries[] | [.value.name, (.value.want | tostring), ($got[.key] | tostring)] | @tsv' "$cases")

if [ "$(uname -s)" = Darwin ] && command -v swiftc >/dev/null; then
  echo "--- the iPhone app's rule"
  out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
  cp tests/ios-rule-tests.swift "$out/main.swift"
  swiftc -swift-version 5 -o "$out/rule" ios/App/Project.swift ios/App/Clients.swift ios/App/LogMask.swift shared/*.swift "$out/main.swift"
  "$out/rule" "$cases" || fails=$((fails+1))
else
  echo "skip the iPhone app's rule (needs macOS and swiftc)"
fi
echo
[ "$fails" = 0 ] && echo "All rule tests passed." || { echo "$fails failed."; exit 1; }

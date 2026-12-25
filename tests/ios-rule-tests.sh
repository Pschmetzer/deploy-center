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
echo "--- hardening: pasteboard, logging, keychain sync, keys in headers, Face ID reasons, key fields, file protection, links"
python3 -I ios/Tests/check-hardening.py || fails=$((fails+1))
echo "--- the managed app configuration: the MDM form and the app read the same keys"
python3 -I ios/Tests/check-managed-config.py || fails=$((fails+1))
echo "--- the team rules of the iPhone app (ios/App/TeamRules.swift): its fixture is a file deploys accepts, and its checks"
if DEPLOYS_CONFIG="$(mktemp -d)" bash ./deploys team validate ios/Tests/fixtures/team/deploy-center.json >/dev/null; then echo "ok   the team fixture passes deploys team validate"
else echo "FAIL ios/Tests/fixtures/team/deploy-center.json: deploys team validate refuses it"; fails=$((fails+1)); fi
audit_out="$(mktemp)"; rm -f "$audit_out"
if team_out="$(AUDIT_OUT="$audit_out" bash ios/Tests/team-rules.sh 2>&1)"; then grep -v '^ok' <<<"$team_out" || true
else printf '%s\n' "$team_out" | grep -v '^ok' | tail -n 20; fails=$((fails+1)); fi
echo "--- the privacy pages name every kind of data the iPhone app keeps"
python3 -I scripts/check-privacy-page.py || fails=$((fails+1))
echo "--- the network and privacy rules of the iPhone app (NetGuard, NetLog, Retention, Pseudonym, DataInventory, PrivacyMode, ChangeRecord)"
if priv_out="$(bash ios/Tests/privacy-rules.sh 2>&1)"; then grep -v '^ok' <<<"$priv_out" || true
else printf '%s\n' "$priv_out" | grep -v '^ok' | tail -n 20; fails=$((fails+1)); fi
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

echo "--- the two-person rule: lib/team.sh and ios/App/TeamRules.swift count ios/Tests/fixtures/team/approval-cases.json alike"
acases=ios/Tests/fixtures/team/approval-cases.json
abin="$(mktemp -d)"
# gh: answers `gh api <path>` from the case in $APC, as GitHub would (reviews, labels, issues, events, write access).
cat > "$abin/gh" <<'GH'
#!/bin/bash
[ "${1:-}" = api ] || exit 1; shift
path=""; jqx=""
while [ $# -gt 0 ]; do case "$1" in --jq) jqx="$2"; shift ;; -*) ;; *) path="$1" ;; esac; shift; done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
case "$path" in
  repos/acme/shop/commits/*/pulls) jq -c '.prs | map(del(.reviews))' "$APC" | answer ;;
  repos/acme/shop/commits/*) c="${path#repos/acme/shop/commits/}"
    jq -c --arg c "$c" '[.prs[] | select(.head.sha == $c) | .headDate // empty][0] // null | {commit:{committer:{date:.}}}' "$APC" | answer ;;
  repos/acme/shop/pulls/*/reviews) n="${path#repos/acme/shop/pulls/}"; n="${n%/reviews}"; jq -c --argjson n "$n" '[.prs[] | select(.number == $n) | .reviews[]]' "$APC" | answer ;;
  "repos/acme/shop/labels?per_page=100") jq -c '[.issues[]?.labels[]?, .prs[]?.labels[]?] | unique_by(.name)' "$APC" | answer ;;
  "repos/acme/shop/issues?state=open&per_page=100&labels="*) l="${path##*labels=}"
    jq -c --arg l "$l" '[.issues[] | select(any(.labels[]?; (.name | @uri) == $l))]' "$APC" | answer ;;
  "repos/acme/shop/issues?state=open&per_page=100") jq -c '.issues' "$APC" | answer ;;
  repos/acme/shop/issues/*/events) n="${path#repos/acme/shop/issues/}"; n="${n%/events}"; jq -c --arg n "$n" '.events[$n] // []' "$APC" | answer ;;
  repos/acme/shop/collaborators/*/permission) u="${path#*/collaborators/}"; u="${u%/permission}"
    jq -c --arg u "$u" 'if (.writers | index($u)) then {role_name:"write"} else {role_name:"read"} end' "$APC" | answer ;;
  orgs/acme/members/*) u="${path#orgs/acme/members/}"; jq -e --arg u "$u" '(.orgMembers // []) | index($u)' "$APC" >/dev/null || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; } ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH
chmod +x "$abin/gh"
aout="$(PATH="$abin:$PATH" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 DEPLOYS_NOW="fri 10:00 2026-12-18" DEPLOYS_CONFIG="$(mktemp -d)" ACASES="$acases" bash -c '
  . ./deploys >/dev/null 2>&1; set +e
  n="$(jq length "$ACASES")"; i=0
  while [ "$i" -lt "$n" ]; do
    APC="$(mktemp)"; export APC; jq -c ".[$i]" "$ACASES" > "$APC"
    a="$(team_approvals acme/shop "$(jq -r .sha "$APC")" "$(jq -r .me "$APC")" "$(jq -r ".dismissStale // false" "$APC")" false "$(jq -r ".membersOnly // false" "$APC")")"
    eff="$(jq -c "if .validHours then {projects:{shop:{approvalsValidHours:{value:.validHours}}}} else {} end" "$APC")"
    a="$(team_expire "$eff" shop "$a")"
    jq -c --slurpfile c "$APC" "{case:\$c[0].case, have:([.have[].user] | sort), expired:([(.expired // [])[].user] | sort), want:(\$c[0].want | sort), wantExpired:(\$c[0].expired | sort), blocked:([(.blocked // [])[].user] | sort), wantBlocked:((\$c[0].changesRequested // []) | sort)}" <<<"$a"
    rm -f "$APC"; i=$((i + 1))
  done')"
rm -rf "$abin"
[ "$(wc -l <<<"$aout" | tr -d ' ')" = "$(jq length "$acases")" ] || { echo "FAIL the approval cases did not all run through lib/team.sh"; fails=$((fails+1)); }
while IFS= read -r r; do
  name="$(jq -r '.case' <<<"$r")"
  if [ "$(jq -c '[.have, .expired, .blocked]' <<<"$r")" = "$(jq -c '[.want, .wantExpired, .wantBlocked]' <<<"$r")" ]; then echo "ok   team approvals: $name"
  else echo "FAIL team approvals: $name: expected $(jq -c '[.want, .wantExpired, .wantBlocked]' <<<"$r"), got $(jq -c '[.have, .expired, .blocked]' <<<"$r")"; fails=$((fails+1)); fi
done <<<"$aout"

echo "--- the shared window and freeze: lib/team.sh and ios/App/TeamRules.swift read ios/Tests/fixtures/team/time-cases.json alike"
tcases=ios/Tests/fixtures/team/time-cases.json
# Every case is a file deploys accepts: what an invalid file does is not the same on both sides (the phone refuses more).
tfile="$(mktemp)"; jq '{projects: (to_entries | map({key: "case-\(.key)", value: (.value | {window, freeze} | with_entries(select(.value != null)))}) | from_entries)}' "$tcases" > "$tfile"
if DEPLOYS_CONFIG="$(mktemp -d)" bash ./deploys team validate "$tfile" >/dev/null; then echo "ok   the time cases pass deploys team validate"
else echo "FAIL ios/Tests/fixtures/team/time-cases.json: deploys team validate refuses a case"; fails=$((fails+1)); fi
rm -f "$tfile"
trules="$(DEPLOYS_LIB=1 DEPLOYS_CONFIG="$(mktemp -d)" bash -c '. ./deploys >/dev/null 2>&1; jq -nc --arg w "$TEAM_WINDOW_RULE" --arg f "$TEAM_FREEZE_RULE" "{w:\$w, f:\$f}"')"
twin="$(jq -r '.w' <<<"$trules")"; tfreeze="$(jq -r '.f' <<<"$trules")"
[ -n "$twin" ] && [ -n "$tfreeze" ] || { echo "FAIL TEAM_WINDOW_RULE or TEAM_FREEZE_RULE not found in lib/team.sh"; exit 1; }
tparts() {  # tparts <epoch> <zone>: {day, time, date} there (a zone left empty is UTC here; the app takes its own zone)
  local z="${2:-UTC}" out
  out="$(TZ="$z" LC_ALL=C date -r "$1" '+%a %H:%M %Y-%m-%d' 2>/dev/null || TZ="$z" LC_ALL=C date -d "@$1" '+%a %H:%M %Y-%m-%d')"
  out="$(printf '%s' "$out" | tr '[:upper:]' '[:lower:]')"
  jq -nc --arg d "${out%% *}" --arg t "$(echo "$out" | cut -d' ' -f2)" --arg dt "${out##* }" '{day:$d, time:$t, date:$dt}'
}
while IFS= read -r tc; do
  name="$(jq -r '.case' <<<"$tc")"; want="$(jq -r '.want' <<<"$tc")"
  t="$(jq -r '.now | fromdateiso8601' <<<"$tc")"
  nows='{}'
  while IFS= read -r z; do
    nows="$(jq -c --arg z "$z" --argjson p "$(tparts "$t" "$z")" '. + {($z): $p}' <<<"$nows")"
  done < <(jq -r '((.window // []) | if type == "array" then . else [.] end | .[] | (.tz // "")), ((.freeze // [])[] | (.tz // "UTC")), ""' <<<"$tc" | sort -u)
  have=open
  why="$(jq -c '.freeze // []' <<<"$tc" | jq -r --argjson nows "$nows" "$tfreeze")"
  if [ -n "$why" ]; then have=freeze
  elif [ "$(jq -c '.window // null' <<<"$tc")" != null ] && [ "$(jq -c '.window' <<<"$tc" | jq -r --argjson nows "$nows" "$twin"' | .denied')" = true ]; then have=window; fi
  if [ "$have" = "$want" ]; then echo "ok   team time: $name"; else echo "FAIL team time: $name: expected $want, got $have"; fails=$((fails+1)); fi
done < <(jq -c '.[]' "$tcases")

echo "--- the iphone rules: deploys team validate and ios/App/TeamRules.swift take and refuse ios/Tests/fixtures/team/iphone-cases.json alike"
icases=ios/Tests/fixtures/team/iphone-cases.json
ifile="$(mktemp)"; icfg="$(mktemp -d)"
while IFS= read -r ic; do
  jq '.file' <<<"$ic" > "$ifile"
  if DEPLOYS_CONFIG="$icfg" bash ./deploys team validate "$ifile" >/dev/null 2>&1; then have=true; else have=false; fi
  if [ "$have" = "$(jq -r .valid <<<"$ic")" ]; then echo "ok   team validate, iphone: $(jq -r .case <<<"$ic")"
  else echo "FAIL team validate, iphone: $(jq -r .case <<<"$ic"): valid should be $(jq -r .valid <<<"$ic")"; fails=$((fails+1)); fi
done < <(jq -c '.[]' "$icases")
rm -rf "$ifile" "$icfg"

echo "--- the policy (ios/App/Policy.swift, lib/x-policy.sh): one decision table, the same codes, the team file's policy parts"
if python3 -I scripts/check-policy-codes.py >/dev/null; then echo "ok   the reason codes agree in Policy.swift, lib/x-policy.sh and docs/POLICY*.md"; else python3 -I scripts/check-policy-codes.py; fails=$((fails+1)); fi
if python3 -I scripts/check-team-schema.py >/dev/null; then echo "ok   docs/TEAM.md names every key of the schema, and its whole-file examples pass it"; else python3 -I scripts/check-team-schema.py; fails=$((fails+1)); fi
pol_cfg="$(mktemp -d)"
bad_cases="$(DEPLOYS_CONFIG="$pol_cfg" bash ./deploys policy decide tests/fixtures/shared/policy-table.json | jq -r '.[] | select(.ok | not) | "\(.case): \(.codes) ≠ \(.want)"')"
if [ -z "$bad_cases" ]; then echo "ok   deploys policy decide answers every case of the shared decision table as Policy.combine does"
else echo "FAIL deploys policy decide: $bad_cases"; fails=$((fails+1)); fi
for t in small regulated agency; do
  DEPLOYS_CONFIG="$pol_cfg" bash ./deploys policy template "$t" > "$pol_cfg/$t.json"
  if DEPLOYS_CONFIG="$pol_cfg" bash ./deploys team validate "$pol_cfg/$t.json" >/dev/null && python3 -I scripts/check-schema.py "$pol_cfg/$t.json" >/dev/null; then echo "ok   the template $t passes team validate and the schema"
  else echo "FAIL the template $t does not pass team validate or the schema"; fails=$((fails+1)); fi
done
printf '%s' '{"approvals":1,"projects":{"web":{},"api":{"approvals":2}}}' > "$pol_cfg/old.json"
printf '%s' '{"approvals":1,"requireTicket":true,"projects":{"web":{"approvals":0},"api":{"approvals":2}},"exceptions":[{"project":"api","rule":"window","until":"2099-01-01","reason":"Launch"},{"project":"web","rule":"ticket","until":"2000-01-01","reason":"Old"},{"project":"web","rule":"window","until":"2099-01-01","reason":""}]}' > "$pol_cfg/new.json"
pd="$(DEPLOYS_CONFIG="$pol_cfg" bash ./deploys policy diff "$pol_cfg/old.json" "$pol_cfg/new.json" --json)"
pd_want='[{"project":"(every other project)","keys":["requireTicket"]},{"project":"api","keys":["exceptions","requireTicket"]},{"project":"web","keys":["approvals","exceptions","requireTicket"]}]'
pd_got="$(jq -c 'map({project, keys:[.changes[].key]})' <<< "$pd" 2>/dev/null)"
if [ "$pd_got" = "$pd_want" ]; then echo "ok   deploys policy diff names what changes for which project"; else echo "FAIL deploys policy diff: got $pd_got"; fails=$((fails+1)); fi
pe="$(DEPLOYS_CONFIG="$pol_cfg" bash ./deploys policy exceptions --file "$pol_cfg/new.json" --json | jq -c '[.[].state]')"
if [ "$pe" = '["active","ended","invalid: no reason"]' ]; then echo "ok   deploys policy exceptions: active, ended, and one without a reason"; else echo "FAIL deploys policy exceptions: $pe"; fails=$((fails+1)); fi
# 1275: the same team file gives the same rules in the iPhone app (TeamRules + Policy.extras) and in deploys.
if command -v swiftc >/dev/null; then
  cat > "$pol_cfg/main.swift" <<'SWIFT'
import Foundation
func L(_ en: String, _ de: String) -> String { en }
let appLocale = Locale(identifier: "en_US_POSIX")
let d = FileManager.default.contents(atPath: CommandLine.arguments[1]) ?? Data()
let o = try! JSONSerialization.data(withJSONObject: Policy.export(d), options: [.sortedKeys])
print(String(data: o, encoding: .utf8)!)
SWIFT
  pol_src="$(sed -n 's/^swiftc -swift-version 5 -o "$out\/team-tests" \(.*\) \\$/\1/p' ios/Tests/team-rules.sh)"
  read -r -a pol_files <<< "$pol_src"   # the file list of ios/Tests/team-rules.sh, word by word
  if swiftc -swift-version 5 -o "$pol_cfg/rules" "${pol_files[@]}" "$pol_cfg/main.swift" 2>"$pol_cfg/err"; then
    swift_rules="$("$pol_cfg/rules" tests/fixtures/shared/team-file.json | jq -S .)"
    cli_rules="$(DEPLOYS_CONFIG="$pol_cfg" bash ./deploys policy rules tests/fixtures/shared/team-file.json | jq -S .)"
    if [ "$swift_rules" = "$cli_rules" ]; then echo "ok   tests/fixtures/shared/team-file.json gives the same rules in the iPhone app and in deploys policy rules"
    else echo "FAIL the rules of tests/fixtures/shared/team-file.json differ:"; diff <(echo "$swift_rules") <(echo "$cli_rules") | head -20; fails=$((fails+1)); fi
  else echo "FAIL the rules check did not compile: $(head -n 5 "$pol_cfg/err")"; fails=$((fails+1)); fi
else echo "skip the rules of the iPhone app against deploys policy rules (needs swiftc)"; fi
rm -rf "$pol_cfg"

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
  # Project.swift and what it uses, on top of the list of ios/Tests/team-rules.sh (above), which already holds the team rules.
  rule_files=(Project PendingInfo SupplyChain Clients NetGuard NetLog Diagnostics KeyHealth KeyPolicy AccountIdentity DeviceFlow GitHubSSO)
  rule_files=("${rule_files[@]/#/ios/App/}")
  read -r -a rule_files <<< "$(printf '%s\n' "${pol_files[@]}" "${rule_files[@]/%/.swift}" shared/*.swift | sort -u | tr '\n' ' ')"
  swiftc -swift-version 5 -o "$out/rule" "${rule_files[@]}" "$out/main.swift"
  "$out/rule" "$cases" || fails=$((fails+1))
else
  echo "skip the iPhone app's rule (needs macOS and swiftc)"
fi
echo
[ "$fails" = 0 ] && echo "All rule tests passed." || { echo "$fails failed."; exit 1; }

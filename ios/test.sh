#!/bin/bash
# Checks the iOS app's code without UIKit (the rule, the API clients, the snapshot) on this Mac:
# compiles ios/App/RemoteLog.swift, ios/App/Project.swift, Clients.swift, LogMask.swift, Spoken.swift, HistoryCache.swift, FollowedRuns.swift, FailureHint.swift, NotePlan.swift, NoteRules.swift, DeployTimeline.swift, DeployInsight.swift, AdaptiveLayout.swift, SettingsFile.swift and shared/ with ios/Tests/main.swift ios/Tests/list-tests.swift for macOS
# and runs it. Answers come from made-up JSON (ios/Tests), never the network. Needs swiftc.
set -euo pipefail
cd "$(dirname "$0")/.."
# The iPhone app's error topics are the Mac app's (app/ErrorHelp.swift): same phrases, same anchors, same order.
topics() { grep -E '^ +\("[^"]+", "[^"]+"\),?$' "$1" | tr -d ' ,'; }
if ! diff <(topics app/ErrorHelp.swift) <(topics ios/App/FailureHint.swift) >/dev/null; then
  echo "FAIL ios/App/FailureHint.swift topics differ from app/ErrorHelp.swift"; exit 1
fi
echo "ok   FailureHint topics are ErrorHelp's"
# Apple's required-reason APIs are all in the privacy manifest.
python3 -I ios/Tests/check-privacy.py
# Keys go to the three API hosts only, and no other host slips in.
python3 -I ios/Tests/check-hosts.py
# Face ID before every write, links that start nothing, keys on this device only, no names on the lock screen.
python3 -I ios/Tests/check-security.py
# "Hand the device back" knows every settings key (ideas 74 A62).
python3 -I ios/Tests/check-wipe.py
# Every write to a host asks the role first (ideas 74 B102).
python3 -I ios/Tests/check-role-gates.py
# Every API call and every place data is kept is documented; no third-party code (docs/IPHONE-DATA.md).
python3 -I ios/Tests/check-gates.py
python3 -I ios/Tests/check-deps.py
python3 -I scripts/check-device-data.py
# The managed configuration (MDM): the AppConfig form, the app's keys, docs/MDM.md and the sample profiles agree.
python3 -I ios/Tests/check-managed-config.py
python3 -I scripts/check-privacy-page.py
# Hardening (IDEEN-74 F): pasteboard, logging, keychain sync, keys in headers, Face ID reasons, file protection, links.
python3 -I ios/Tests/check-hardening.py
out="$(mktemp -d)"
# Also the settings files the tests' throwaway UserDefaults suites leave behind (removePersistentDomain keeps them).
trap 'rm -rf "$out"; rm -f "$HOME/Library/Preferences"/ios-tests*.plist "$HOME/Library/Preferences"/ui74-*.plist' EXIT
# The screenshot comparison of ios/smoke.sh, on tiny made-up pictures.
swiftc -o "$out/compare-shots" ios/compare-shots.swift
python3 -I - "$out" <<'PY'
import struct, sys, zlib
def png(name, size, spot=None):
    rows = b"".join(b"\0" + b"".join(b"\xff\0\0" if (x, y) == spot else b"\x80\x80\x80" for x in range(size)) for y in range(size))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    head = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    open(sys.argv[1] + "/" + name, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
png("a.png", 10); png("b.png", 10, (3, 4)); png("c.png", 12)
PY
compared() { local want="$1" rc=0; shift; "$out/compare-shots" "$@" >/dev/null || rc=$?; [ "$rc" = "$want" ] || { echo "FAIL compare-shots: exit $rc, wanted $want ($*)"; exit 1; }; }
compared 0 "$out/a.png" "$out/a.png" "$out/diff.png"
compared 0 "$out/a.png" "$out/b.png" "$out/diff.png" 2
[ ! -e "$out/diff.png" ] || { echo "FAIL compare-shots: a diff picture within the tolerance"; exit 1; }
compared 1 "$out/a.png" "$out/b.png" "$out/diff.png" 0.5
[ -s "$out/diff.png" ] || { echo "FAIL compare-shots: no diff picture"; exit 1; }
compared 1 "$out/a.png" "$out/c.png" "$out/diff.png"
compared 2 "$out/a.png" "$out/missing.png" "$out/diff.png"
echo "ok   compare-shots: tolerance, diff picture, sizes"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -o "$out/ios-tests" \
  ios/App/CrashLog.swift ios/App/ChangeEvents.swift ios/App/WaitingAuthors.swift ios/App/ListAge.swift ios/App/ServerClock.swift ios/App/Budget.swift ios/App/PhoneStoreDeploy.swift ios/App/RemoteLog.swift ios/App/FreezeBreach.swift ios/App/SetupLink.swift ios/App/Project.swift ios/App/Clients.swift ios/App/ClientVercel.swift ios/App/ClientRender.swift ios/App/ClientGitHub.swift ios/App/LogMask.swift ios/App/Spoken.swift ios/App/HistoryCache.swift ios/App/FollowedRuns.swift ios/App/FailureHint.swift ios/App/NotePlan.swift ios/App/NoteRules.swift ios/App/DeployTimeline.swift ios/App/DeployInsight.swift ios/App/EnvNames.swift ios/App/PendingInfo.swift ios/App/AutoDeployWatch.swift ios/App/KeyHealth.swift ios/App/AdaptiveLayout.swift ios/App/LockGrace.swift ios/App/Keychain.swift ios/App/PhoneHealth.swift ios/App/Contrast.swift ios/App/ListTools.swift ios/App/Diagnostics.swift ios/App/ListQuery.swift ios/App/DemoExtras.swift ios/App/SetupPlan.swift ios/App/SettingsFile.swift ios/App/NoteExtras.swift ios/App/Guards.swift ios/App/FeedWords.swift ios/App/InsightsLogic.swift ios/App/StartTimer.swift ios/App/ListMore.swift ios/App/ListPartA.swift ios/App/HistoryInsight.swift ios/App/BuildLogLines.swift ios/App/HistoryRows.swift ios/App/DetailStatus.swift ios/App/DetailCommitsLogic.swift ios/App/DeployCompare.swift ios/App/TeamRules.swift ios/App/ManagedConfig.swift ios/App/DeviceIntegrity.swift ios/App/SessionGuard.swift ios/App/BiometryState.swift ios/App/TextSafety.swift ios/App/SafeLink.swift ios/App/SecurityCheck.swift ios/App/ManagedRows.swift ios/App/Freeze.swift ios/App/PolicyCheck.swift ios/App/SHA256.swift ios/App/AuditLog.swift ios/App/AuditEvents.swift ios/App/AuditExtras.swift ios/App/ChangeClass.swift ios/App/AccessReview.swift ios/App/Holidays.swift ios/App/Approvals.swift ios/App/ApprovalInbox.swift ios/App/ApprovalLock.swift ios/App/DeploySource.swift ios/App/ApprovalGaps.swift ios/App/ApprovalStats.swift ios/App/BranchProtection.swift ios/App/OrgHygiene.swift ios/App/ReleaseTrain.swift ios/App/Incident.swift ios/App/TeamLinks.swift ios/App/WallMode.swift ios/App/ChatFormat.swift ios/App/TicketLinks.swift ios/App/StatusExport.swift ios/App/AuditTrail.swift ios/App/Policy.swift ios/App/ApprovalFetch.swift ios/App/DeployGate.swift ios/App/PolicyPreview.swift ios/App/SidebarGroup.swift ios/App/AdminChecklist.swift ios/App/TeamSync.swift ios/App/DemoEnterprise.swift ios/App/NoteEnterprise.swift ios/App/CardRules.swift ios/App/AppLink.swift ios/App/KeyPolicy.swift ios/App/GitHubSSO.swift ios/App/DeviceFlow.swift ios/App/KeyCalendar.swift ios/App/ChangeWindow.swift ios/App/ChangeNote.swift ios/App/ChangeLog.swift ios/App/WeeklyReport.swift ios/App/ReportExtras.swift ios/App/ReportData.swift ios/App/CostLogic.swift ios/App/ClientDeviceFlow.swift ios/App/Roles.swift ios/App/AccountIdentity.swift ios/App/ProviderAccess.swift ios/App/EnvNamesList.swift ios/App/SettingsLogic.swift ios/App/AppDataLogic.swift ios/App/RecentDeploysRules.swift ios/App/Accounts.swift ios/App/Tenants.swift ios/App/TenantAccounts.swift ios/App/AccountScope.swift ios/App/ProviderRole.swift ios/App/HostRule.swift ios/App/Wipe.swift ios/App/WorkHours.swift ios/App/BreakGlass.swift ios/App/AdminPin.swift ios/App/EnvProtection.swift ios/App/NetGuard.swift ios/App/NetLog.swift ios/App/Retention.swift ios/App/Pseudonym.swift ios/App/DataInventory.swift ios/App/PrivacyMode.swift ios/App/ChangeRecord.swift ios/App/TeamPolicy.swift ios/App/TeamFileText.swift ios/App/SupplyChain.swift ios/App/AdminSummary.swift ios/App/TeamDaily.swift ios/App/ApprovalRules.swift ios/App/AuditRotation.swift ios/App/ProviderAudit.swift ios/App/HostReads.swift ios/App/KeyCheck.swift ios/App/RoleWatch.swift ios/Tests/deploy-run-tests.swift ios/Tests/change-events-tests.swift ios/Tests/approval-rules-tests.swift ios/Tests/audit-rotation-tests.swift ios/Tests/provider-audit-tests.swift ios/Tests/privacy-net-tests.swift ios/Tests/accounts-tests.swift ios/Tests/tenants-tests.swift ios/Tests/tenant-accounts-tests.swift ios/Tests/detail.swift ios/Tests/team-iphone-tests.swift ios/Tests/approvals-tests.swift ios/Tests/approval-inbox-tests.swift ios/Tests/freeze-breach-tests.swift ios/Tests/setup-link-tests.swift ios/Tests/team-tests.swift ios/Tests/managed-tests.swift ios/Tests/managed-more-tests.swift ios/Tests/hardening-tests.swift ios/Tests/audit-tests.swift ios/Tests/change-class-tests.swift ios/Tests/access-review-tests.swift ios/Tests/holidays-tests.swift ios/Tests/team-central-tests.swift ios/Tests/owners-tests.swift ios/Tests/branch-protection-tests.swift ios/Tests/team-time-tests.swift ios/Tests/team-approval-tests.swift ios/Tests/org-hygiene-tests.swift ios/Tests/release-train-tests.swift ios/Tests/policy-tests.swift ios/Tests/deploy-gate-tests.swift ios/Tests/team-policy-tests.swift ios/Tests/enterprise-tests.swift ios/Tests/fuzz-tests.swift ios/Tests/incident-tests.swift ios/Tests/distribution-tests.swift ios/Tests/whatsnew-security-tests.swift ios/Tests/integration-tests.swift ios/Tests/key-policy-tests.swift ios/Tests/change-window-tests.swift ios/Tests/change-log-tests.swift ios/Tests/report-tests.swift ios/Tests/cost-tests.swift ios/Tests/roles-tests.swift shared/*.swift ios/App/Demo.swift ios/Tests/main.swift ios/Tests/list-tests.swift \
  ios/Tests/ui74-list.swift ios/Tests/ui74-list-a.swift ios/Tests/ui74-detail.swift ios/Tests/ui74-detail-b1.swift ios/Tests/ui74-settings.swift ios/Tests/ui74-settings-c1.swift ios/Tests/ui74-connect.swift ios/Tests/ui74-root.swift \
  ios/Tests/ui74-cards.swift ios/Tests/ui74-buildlog.swift ios/Tests/ui74-history.swift ios/Tests/u7-tests.swift ios/Tests/u11-tests.swift
"$out/ios-tests"

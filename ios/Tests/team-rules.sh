#!/bin/bash
# The team rules, the managed configuration, the audit log and the change class of the iPhone app (ios/App/TeamRules.swift, ManagedConfig.swift,
# AuditLog.swift, SHA256.swift) on their own: compiles them with ios/Tests/team-tests.swift, managed-tests.swift, audit-tests.swift and a small entry point, and runs them against ios/Tests/fixtures. Needs only Foundation, so it runs on Linux as well
# (ios/test.sh runs the same checks on a Mac together with the rest; roles-tests.swift only there, it needs the app's project and snapshot types). AUDIT_OUT=<file>: a sample audit log is written there. Without swiftc it says so and passes.
#   ios/Tests/team-rules.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v swiftc >/dev/null 2>&1 || { echo "skip team rules: no swiftc here"; echo "ok   team rules skipped (no swiftc)"; exit 0; }
out="$(mktemp -d)"; trap 'rm -rf "$out"; rm -f "$HOME/Library/Preferences"/ios-tests*.plist "$HOME/Library/Preferences"/ui74-*.plist' EXIT
cat > "$out/main.swift" <<'SWIFT'
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
func L(_ en: String, _ de: String) -> String { en }
let appLocale = Locale(identifier: "en_US_POSIX")
runTeamRuleTests(fixtures: CommandLine.arguments[1])
runManagedConfigTests()
runManagedMoreTests(fixtures: CommandLine.arguments[1])
runManagedPolicyEngineTests()
runHardeningTests()
runAuditLogTests(writeTo: ProcessInfo.processInfo.environment["AUDIT_OUT"])
runAuditPrivacyTests()
runAuditEventTests()
runAuditExtrasTests()
runAuditChainTests(fixtures: CommandLine.arguments[1])
runChangeClassTests(fixtures: CommandLine.arguments[1])
runAccessReviewTests()
runHolidayTests(fixtures: CommandLine.arguments[1])
runTeamCentralTests(fixtures: CommandLine.arguments[1])
runTeamTimeTests(fixtures: CommandLine.arguments[1])
runTeamApprovalTests(fixtures: CommandLine.arguments[1])
runOrgHygieneTests(fixtures: CommandLine.arguments[1])
runOwnersTests(fixtures: CommandLine.arguments[1])
runBranchProtectionTests(fixtures: CommandLine.arguments[1])
runReleaseTrainTests(fixtures: CommandLine.arguments[1])
runSetupLinkTests(fixtures: CommandLine.arguments[1])
runFreezeBreachTests(fixtures: CommandLine.arguments[1])
runTeamIphoneTests(fixtures: CommandLine.arguments[1])
runApprovalsTests()
runApprovalShareTests(fixtures: CommandLine.arguments[1])
runApprovalLockTests()
runDeploySourceTests()
runApprovalGapsTests()
runApprovalStatsTests()
runKeyPolicyTests()
runPolicyTests(fixtures: CommandLine.arguments[1])
runDeployGateTests(fixtures: CommandLine.arguments[1])
runTeamPolicyTests(fixtures: CommandLine.arguments[1])
runSupplyChainTests(fixtures: CommandLine.arguments[1])
runAdminSummaryTests()
runTeamDailyTests()
// runRolesTests: in ios/test.sh only (it needs PhoneProject, ListSearch and the shared snapshot)
runChangeWindowTests()
runChangeLogTests()
runReportTests(fixtures: CommandLine.arguments[1])
runEnterpriseTests(fixtures: CommandLine.arguments[1])
runFuzzTests()
runDemoEnterpriseTests()
runCostTests(fixtures: CommandLine.arguments[1])
runIncidentTests(fixtures: CommandLine.arguments[1])
runTeamLinksTests(fixtures: CommandLine.arguments[1])
runChatFormatTests()
runTicketLinksTests()
runStatusExportTests(fixtures: CommandLine.arguments[1])
runDistributionTests()
runTenantsTests()
runApprovalRulesTests(fixtures: CommandLine.arguments[1])
runAuditRotationTests()
runProviderAuditTests()
print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
SWIFT
swiftc -swift-version 5 -o "$out/team-tests" ios/App/TeamRules.swift ios/App/ManagedConfig.swift ios/App/Freeze.swift ios/App/PolicyCheck.swift ios/App/DeviceIntegrity.swift ios/App/SessionGuard.swift ios/App/BiometryState.swift ios/App/TextSafety.swift ios/App/SafeLink.swift ios/App/SecurityCheck.swift ios/App/ManagedRows.swift shared/CheckWords.swift ios/App/LogMask.swift ios/App/SHA256.swift ios/App/AuditLog.swift ios/App/AuditEvents.swift ios/App/AuditExtras.swift ios/App/ChangeClass.swift ios/App/AccessReview.swift ios/App/Holidays.swift ios/App/OrgHygiene.swift ios/App/ReleaseTrain.swift ios/App/BranchProtection.swift ios/App/SetupLink.swift ios/App/FreezeBreach.swift shared/Owners.swift ios/App/Incident.swift ios/App/TeamLinks.swift ios/App/WallMode.swift ios/App/ChatFormat.swift ios/App/TicketLinks.swift ios/App/StatusExport.swift ios/App/Policy.swift ios/App/ApprovalFetch.swift ios/App/DeployGate.swift ios/App/PolicyPreview.swift ios/App/AdminChecklist.swift ios/App/TeamSync.swift ios/App/DemoEnterprise.swift ios/App/NoteEnterprise.swift shared/DeploySnapshot.swift shared/DeploySnapshotTeam.swift shared/DeploySnapshotToday.swift shared/DeploySnapshotMac.swift shared/Words.swift ios/App/KeyPolicy.swift ios/App/GitHubSSO.swift ios/App/DeviceFlow.swift ios/App/KeyCalendar.swift ios/App/ChangeWindow.swift ios/App/ChangeNote.swift ios/App/ChangeLog.swift ios/App/WeeklyReport.swift ios/App/Tenants.swift ios/App/ReportExtras.swift ios/App/CostLogic.swift ios/App/Plural.swift shared/PhoneFeed.swift ios/App/Roles.swift ios/App/AccountIdentity.swift ios/App/ProviderAccess.swift ios/App/Approvals.swift ios/App/ApprovalLock.swift ios/App/DeploySource.swift ios/App/ApprovalGaps.swift ios/App/ApprovalStats.swift ios/App/ChangeRecord.swift ios/App/TeamPolicy.swift ios/App/TeamFileText.swift ios/App/SupplyChain.swift ios/App/AdminSummary.swift ios/App/TeamDaily.swift ios/App/ApprovalRules.swift ios/App/AuditRotation.swift ios/App/AuditTrail.swift ios/App/ProviderAudit.swift \
  ios/Tests/team-tests.swift ios/Tests/managed-tests.swift ios/Tests/managed-more-tests.swift ios/Tests/hardening-tests.swift ios/Tests/audit-tests.swift ios/Tests/change-class-tests.swift ios/Tests/access-review-tests.swift ios/Tests/holidays-tests.swift ios/Tests/team-central-tests.swift ios/Tests/team-time-tests.swift ios/Tests/team-approval-tests.swift ios/Tests/org-hygiene-tests.swift ios/Tests/release-train-tests.swift ios/Tests/branch-protection-tests.swift ios/Tests/setup-link-tests.swift ios/Tests/freeze-breach-tests.swift ios/Tests/owners-tests.swift ios/Tests/team-iphone-tests.swift ios/Tests/approvals-tests.swift ios/Tests/key-policy-tests.swift ios/Tests/policy-tests.swift ios/Tests/deploy-gate-tests.swift ios/Tests/team-policy-tests.swift ios/Tests/enterprise-tests.swift ios/Tests/fuzz-tests.swift ios/Tests/change-window-tests.swift ios/Tests/change-log-tests.swift ios/Tests/report-tests.swift ios/Tests/cost-tests.swift ios/Tests/incident-tests.swift ios/Tests/integration-tests.swift ios/Tests/distribution-tests.swift ios/Tests/tenants-tests.swift ios/Tests/approval-rules-tests.swift ios/Tests/audit-rotation-tests.swift ios/Tests/provider-audit-tests.swift "$out/main.swift"
"$out/team-tests" ios/Tests/fixtures

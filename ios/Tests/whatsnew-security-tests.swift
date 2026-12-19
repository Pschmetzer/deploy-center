// Deploy Center for iPhone — tests of the security mark in "What's new" (IDEEN-74 Q). In ios/test.sh only: WhatsNew lives
// in InsightsLogic.swift, which needs the app's history types.

import Foundation

/// IDEEN-74 1115: security lines in "What's new" are marked for admins.
func runWhatsNewSecurityTests() {
    check(WhatsNew.isSecurity("Build logs mask keys before you share them") && WhatsNew.isSecurity("Face ID before every rollback")
          && WhatsNew.isSecurity("Schlüssel bleiben im Schlüsselbund") && WhatsNew.isSecurity("Fix for CVE-2026-1234"), "distribution: security lines in what's new are marked")
    check(!WhatsNew.isSecurity("Deploy calendar and yearly review") && !WhatsNew.isSecurity("Neue Widgets für den Sperrbildschirm"),
          "distribution: other lines in what's new are not")
}

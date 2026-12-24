// Deploy Center for iPhone — the report for Shortcuts and Siri (IDEEN-74 N): the week as text for an automation and
// "How was the week?" spoken. From the histories this device has read; nothing is fetched or started. No phrase of
// their own: iOS allows ten App Shortcuts, the actions are found in the Shortcuts app.

import AppIntents
import Foundation

struct WeekReportIntent: AppIntent {
    static let title: LocalizedStringResource = "Deploy report as text"
    static let description = IntentDescription("The report of the last seven days as text, from the histories Deploy Center has read.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let l = Spoken.last() else { throw IntentRejected(text: L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        var o = WeeklyReport.Options()
        o.hideNames = PhoneStore.hideNames
        o.asOf = l.at
        let all = ReportData.all(l.projects, demo: UserDefaults.standard.bool(forKey: "demo"))
        return .result(value: WeeklyReport.text(all, now: Date(), zone: .current, options: o))
    }
}

struct WeekSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "How was the week?"
    static let description = IntentDescription("The deploys and failures of the last seven days in one sentence.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        guard let l = Spoken.last() else { throw IntentRejected(text: L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        let text = ReportData.spokenWeek(ReportData.all(l.projects, demo: UserDefaults.standard.bool(forKey: "demo")))
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

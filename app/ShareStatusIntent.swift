// Deploy Center — The Shortcuts action "Share status": what waits and what failed as text to pass on. It reads only.

import AppIntents

struct ShareStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Share status"
    static let description = IntentDescription("What waits to go live and what failed, as text to pass on. Starts nothing.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try await IntentStore.ready()
        let waiting = s.allItems.filter { s.isWaiting($0) }.sorted { ($0.pendingCommits ?? 0) > ($1.pendingCommits ?? 0) }
        let failed = MenuBarSummary.failed(s.allItems, hidden: { s.isHidden($0) })
        let text = IntentText.waiting(waiting, doubt: s.liveDoubt(dated: false)) + "\n"
            + IntentText.failed(failed, doubt: s.failureDoubt()) + IntentStore.asOf(s)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

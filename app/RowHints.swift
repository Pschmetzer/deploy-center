import Foundation

/// Small rules for the row (Row.swift): when the details button warns, and the "Live since" text.
enum RowHints {
    /// The (i) button is filled orange when the row has a warning to read there: a red risk, or a failed last deploy.
    static func infoWarns(_ i: Item) -> Bool {
        if i.hasNewCommits, i.risk?.isRed == true { return true }
        if case .failed = i.state { return true }
        return false
    }

    /// "Live since 22:31"; plain "Live" without a time or when it is older than a day (the row may show an older deploy).
    static func liveText(since: Date?) -> String {
        guard let d = since, abs(d.timeIntervalSinceNow) < 86_400 else { return L("Live", "Live") }
        return L("Live since \(uiTime(d))", "Live seit \(uiTime(d))")
    }
}

// Deploy Center for iPhone — how long this app keeps what it keeps (IDEEN-74 J724–J726, J761, J789): one place for the
// periods, the pure decision what goes, and the audit entry that says what went. Foundation only: ios/Tests runs it.

import Foundation

enum Retention {
    enum Kind: String, CaseIterable {
        case history = "history"         // the deploy history of each project (offline list)
        case failedLogs = "failedLogs"   // the last failed build logs (masked)
        case notes = "notes"             // the notification history
        case audit = "audit"             // an audit log kept on the phone (by the company's policy)
    }

    /// The choices for the history cache in Settings (J761).
    static let choices = [7, 30, 90]
    /// The person's choice for the history cache, in days.
    static let historyDaysKey = "historyRetentionDays"
    static let defaultDays: [Kind: Int] = [.history: 30, .failedLogs: 30, .notes: 30]

    /// The period of a kind in days: the company's (MDM) wins, then the person's choice, then the default. nil: kept
    /// without an end (the audit log without a policy: the evidence must outlive the phone's own cleaning).
    static func days(_ k: Kind, chosen: Int? = nil, managed: Int? = nil) -> Int? {
        if let m = managed, m > 0 { return m }
        if k != .audit, let c = chosen, choices.contains(c) { return c }
        return defaultDays[k]
    }

    /// What of <items> stays, by their date: those younger than <days> (nil: all).
    static func keep<T>(_ items: [T], date: (T) -> Date?, days: Int?, now: Date) -> (kept: [T], removed: Int) {
        guard let d = days, d > 0 else { return (items, 0) }
        let cut = now.addingTimeInterval(-Double(d) * 86_400)
        let kept = items.filter { (date($0) ?? now) >= cut }
        return (kept, items.count - kept.count)
    }

    /// What a cleaning removed, by kind.
    struct Report: Equatable {
        var removed: [Kind: Int] = [:]
        var total: Int { removed.values.reduce(0, +) }
        /// "history 3, notes 1": the kinds in a fixed order, none with 0.
        var detail: String { Kind.allCases.compactMap { k in (removed[k] ?? 0) > 0 ? "\(k.rawValue) \(removed[k] ?? 0)" : nil }.joined(separator: ", ") }
        /// The audit entry of the cleaning (nil when nothing went): who deleted what, when (J726, J789).
        func entry(at: Date, reason: String = "retention") -> AuditLog.Entry? {
            total > 0 ? AuditLog.Entry(at: at, event: .dataDeleted, platform: "iPhone", name: "", detail: "\(reason): \(detail)") : nil
        }
    }
}

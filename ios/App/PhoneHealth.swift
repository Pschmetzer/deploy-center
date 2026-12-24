// Deploy Center for iPhone — open outages and the health score, from what the list and the cached
// histories already know. Read only; nothing here starts a deploy. The formula is shared/HealthFormula.swift.

import Foundation

enum PhoneHealth {
    struct Outage: Equatable, Identifiable {
        let key: String
        let name: String
        var provider: ProviderKind = .vercel
        /// The failed deploy that has not been followed by a good one; nil when the history does not say.
        let since: Date?
        var id: String { key }
    }

    /// Records, newest first as the hosts answer, as the formula's events. Canceled and other states do not count.
    static func events(_ records: [DeployRecord]) -> [HealthFormula.Event] {
        records.compactMap { r in
            guard let at = r.finishedAt ?? r.at else { return nil }
            if r.failed { return .init(at, .failed) }
            if ["ready", "live", "deactivated"].contains(r.state.lowercased()) { return .init(at, .good) }
            return nil
        }
    }

    static func score(_ records: [DeployRecord], now: Date = Date()) -> HealthFormula.Outcome {
        HealthFormula.score(events(records), now: now)
    }

    /// The projects whose newest deploy failed, the longest-running first.
    static func outages(_ projects: [PhoneProject], history: (String) -> [DeployRecord]?, now: Date = Date()) -> [Outage] {
        projects.filter(\.failed).map { p in
            let o = history(p.key).map { score($0, now: now) }
            return Outage(key: p.key, name: p.shownName, provider: p.provider, since: o?.openSince)
        }.sorted { ($0.since ?? .distantFuture) < ($1.since ?? .distantFuture) }
    }

    /// The host's own status page: is the outage theirs? One per host, in the order the outages name them.
    static func statusPages(_ outages: [Outage]) -> [(ProviderKind, URL)] {
        var seen: [ProviderKind] = []
        for o in outages where !seen.contains(o.provider) { seen.append(o.provider) }
        return seen.map { k in (k, URL(string: k == .vercel ? "https://www.vercel-status.com" : "https://status.render.com")!) }
    }

    /// How long an outage has lasted: "for 20 min", "for 3 h", "for 2 days" ("seit 3 Std.", "seit 2 Tagen").
    static func sinceText(_ since: Date, now: Date = Date()) -> String {
        let s = max(now.timeIntervalSince(since), 0)
        if s < 3600 { let m = max(1, Int(s / 60)); return L("for \(m) min", "seit \(m) Min.") }
        if s < 48 * 3600 { let h = Int(s / 3600); return L("for \(h) h", "seit \(h) Std.") }
        let d = Int(s / 86_400)
        return L("for \(d) days", "seit \(d) Tagen")
    }

    /// How many projects have no cached history yet: what "Read all histories" can fill. One read but without a
    /// score (no finished deploy) does not count, or the button would never be done.
    static func unread(_ projects: [PhoneProject], history: (String) -> [DeployRecord]?) -> Int {
        projects.filter { history($0.key) == nil }.count
    }

    /// The average over the projects whose history is cached and gives a score; nil when none does.
    static func average(_ projects: [PhoneProject], history: (String) -> [DeployRecord]?, now: Date = Date()) -> (score: Int, projects: Int)? {
        let s = projects.compactMap { p in history(p.key).flatMap { score($0, now: now).score } }
        guard !s.isEmpty else { return nil }
        return (Int((Double(s.reduce(0, +)) / Double(s.count)).rounded()), s.count)
    }
}

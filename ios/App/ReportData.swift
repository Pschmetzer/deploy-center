// Deploy Center for iPhone — the histories this device has read, as the lines WeeklyReport counts (IDEEN-74 N).
// Foundation only, so ios/test.sh checks it.

import Foundation

enum ReportData {
    /// Live and failed deploys; running and cancelled ones are neither. The history does not say which were rollbacks.
    static func deploys(project: String, platform: String, records: [DeployRecord]) -> [WeeklyReport.Deploy] {
        records.compactMap { r in
            guard r.failed || r.wasLive, let at = r.finishedAt ?? r.at else { return nil }
            let seconds = r.at.flatMap { a in r.finishedAt.map { $0.timeIntervalSince(a) } }
            return WeeklyReport.Deploy(project: project, at: at, failed: r.failed, seconds: seconds.flatMap { $0 >= 0 ? $0 : nil },
                                       title: r.title, platform: platform)
        }
    }

    /// Every project's cached history (the demo's invented one).
    static func all(_ projects: [PhoneProject], demo: Bool) -> [WeeklyReport.Deploy] {
        projects.flatMap { p in
            deploys(project: p.shownName, platform: p.provider.rawValue, records: demo ? DemoData.history(p) : (HistoryCache.load(p.key) ?? []))
        }
    }

    /// "How was the week?": the last seven days against the seven before.
    static func spokenWeek(_ all: [WeeklyReport.Deploy], now: Date = Date(), zone: TimeZone = .current) -> String {
        let (cur, prev) = WeeklyReport.periods(days: 7, now: now)
        return ReportExtras.spoken(WeeklyReport.numbers(all, in: cur, zone: zone), before: WeeklyReport.numbers(all, in: prev, zone: zone))
    }
}

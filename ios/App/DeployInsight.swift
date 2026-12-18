// Deploy Center for iPhone — Numbers about a project's deploys, read from the history already loaded. Pure logic (no UIKit):
// risk hints for waiting commits, a build against the usual time, filter and CSV of the history, DORA-style statistics.
// It only counts; it starts and changes nothing.

import Foundation

/// Hints about what waits to go live (IDEEN-72 B34), from the commit titles and the count. No file list needed.
enum RiskHint: Equatable {
    case migration, env, bigQueue, revert

    static func hints(titles: [String], pending: Int?) -> [RiskHint] {
        let t = titles.map { $0.lowercased() }
        var out: [RiskHint] = []
        if t.contains(where: { $0.contains("migrat") || $0.contains("schema") || $0.contains("alter table") }) { out.append(.migration) }
        if t.contains(where: { $0.contains("env var") || $0.contains("environment variable") || $0.contains(".env") || $0.contains("secret") }) { out.append(.env) }
        if t.contains(where: { $0.hasPrefix("revert") }) { out.append(.revert) }
        if (pending ?? titles.count) >= 20 { out.append(.bigQueue) }
        return out
    }

    var text: String {
        switch self {
        case .migration: return L("A title mentions a migration: check the database first.", "Ein Titel nennt eine Migration: erst die Datenbank prüfen.")
        case .env: return L("A title mentions environment variables or secrets.", "Ein Titel nennt Umgebungsvariablen oder Secrets.")
        case .bigQueue: return L("20 or more commits go live at once.", "20 oder mehr Commits gehen auf einmal live.")
        case .revert: return L("A title is a revert.", "Ein Titel ist ein Revert.")
        }
    }
}

/// This build against the usual time (B40): how much slower or faster than the median of the finished ones.
enum BuildCompare: Equatable {
    case faster(Int), slower(Int), usual

    /// Percent off the typical time; within 10 % counts as usual.
    static func of(_ record: DeployRecord, typical: TimeInterval?) -> BuildCompare? {
        guard let typical, typical > 0, let a = record.at, let b = record.finishedAt else { return nil }
        let t = b.timeIntervalSince(a)
        guard t >= 5 else { return nil }
        let pct = Int(((t - typical) / typical * 100).rounded())
        return pct >= 10 ? .slower(pct) : pct <= -10 ? .faster(-pct) : .usual
    }

    var text: String {
        switch self {
        case .faster(let p): return L("\(p) % faster than usual", "\(p) % schneller als üblich")
        case .slower(let p): return L("\(p) % slower than usual", "\(p) % langsamer als üblich")
        case .usual: return L("as usual", "wie üblich")
        }
    }
}

/// Filter and export of the history (B50).
enum HistoryFilter: String, CaseIterable, Identifiable {
    case all, failed, live
    var id: String { rawValue }
    var title: String { self == .all ? L("All", "Alle") : self == .failed ? L("Failed", "Fehlgeschlagen") : L("Went live", "Live gegangen") }

    func apply(_ records: [DeployRecord], since: Date? = nil) -> [DeployRecord] {
        records.filter { r in
            if let since, let a = r.at, a < since { return false }
            switch self {
            case .all: return true
            case .failed: return r.failed
            case .live: return ["ready", "live", "deactivated"].contains(r.state.lowercased())
            }
        }
    }

    /// One row per deploy: id, state, start, finish, seconds, commit, title. Commas, quotes and line breaks are quoted;
    /// a cell that starts like a formula gets a leading quote so a spreadsheet does not run it.
    static func csv(_ records: [DeployRecord]) -> String {
        func cell(_ s: String) -> String {
            var v = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            if let f = v.first, "=+-@\t".contains(f) { v = "'" + v }
            return v.contains(",") || v.contains("\"") ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v
        }
        let iso = ISO8601DateFormatter()
        var lines = ["id,state,started,finished,seconds,commit,title"]
        for r in records {
            let secs = (r.at != nil && r.finishedAt != nil) ? String(Int(r.finishedAt!.timeIntervalSince(r.at!))) : ""
            lines.append([r.id, r.state, r.at.map(iso.string) ?? "", r.finishedAt.map(iso.string) ?? "", secs, r.sha ?? "", r.title ?? ""].map(cell).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// DORA-style numbers of one project from its recent deploys (B52). Only what the history holds: no lead time from
/// commit to live (the commit time is not in the history), so the build time stands in for it.
struct DeployStats: Equatable {
    let deploys: Int
    let perWeek: Double?
    let failureRate: Double?
    let medianBuild: TimeInterval?
    let recovery: TimeInterval?

    static func from(_ records: [DeployRecord]) -> DeployStats {
        let done = records.filter { $0.at != nil }.sorted { $0.at! < $1.at! }
        let oks = ["ready", "live", "deactivated"]
        let finished = done.filter { oks.contains($0.state.lowercased()) || $0.failed }
        var perWeek: Double?
        if let first = done.first?.at, let last = done.last?.at, done.count >= 2 {
            let weeks = max(last.timeIntervalSince(first) / 604_800, 1.0 / 7)
            perWeek = Double(done.count - 1) / weeks
        }
        let rate = finished.isEmpty ? nil : Double(finished.filter { $0.failed }.count) / Double(finished.count)
        // Time to recover: from a failed deploy to the next one that went live, averaged over the failures that were fixed.
        var gaps: [TimeInterval] = []
        for (i, r) in finished.enumerated() where r.failed {
            if let fix = finished[(i + 1)...].first(where: { oks.contains($0.state.lowercased()) }), let a = r.at, let b = fix.finishedAt ?? fix.at {
                gaps.append(max(b.timeIntervalSince(a), 0))
            }
        }
        return DeployStats(deploys: done.count, perWeek: perWeek, failureRate: rate,
                           medianBuild: BuildTime.typical(records), recovery: gaps.isEmpty ? nil : gaps.reduce(0, +) / Double(gaps.count))
    }

    static func duration(_ s: TimeInterval) -> String {
        s < 90 ? "\(Int(s.rounded())) s" : s < 5400 ? "\(Int((s / 60).rounded())) min" : String(format: "%.1f h", s / 3600)
    }
}

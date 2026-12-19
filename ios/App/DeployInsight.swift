// Deploy Center for iPhone — Numbers about a project's deploys, read from the history already loaded. Pure logic (no UIKit):
// risk hints for waiting commits, a build against the usual time, filter and CSV of the history, DORA-style statistics.
// It only counts; it starts and changes nothing.

import Foundation

/// Hints about what waits to go live (IDEEN-72 B34), from the commit titles and the count. No file list needed.
enum RiskHint: Equatable {
    case migration, env, bigQueue, revert, bigDiff, dependencies, breaking

    private static func has(_ t: String, _ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
    /// Titles in lowercase. Whole words where a word could hide in a longer one ("secretary-page" is no secret).
    static func isMigration(_ t: String) -> Bool {
        ["migrat", "schema", "alter table", "drop table", "prisma migrate", "db:migrate"].contains { t.contains($0) } || has(t, #"\bknex\b"#)
    }
    static func isEnv(_ t: String) -> Bool {
        has(t, #"\b(env vars?|environment variables?|config vars?|api[ _-]?keys?|secrets?)\b"#) || has(t, #"(^|[^a-z0-9])\.env\b"#)
    }
    static func isRevert(_ t: String) -> Bool { t.hasPrefix("revert") || t.hasPrefix("rollback") || has(t, #"^undo\b"#) }
    /// "Bump next from 14.1 to 14.2", "chore(deps): update …", Renovate's "Update dependency …", Dependabot.
    static func isDependencyUpgrade(_ t: String) -> Bool {
        has(t, #"\b(bumps?|upgrades?|deps|dependabot|renovate)\b"#) || has(t, #"^update dependency\b"#)
    }
    /// "BREAKING CHANGE" or a Conventional Commits type with "!": "feat!: …", "refactor(api)!: …".
    static func isBreaking(_ t: String) -> Bool { t.contains("breaking change") || has(t, #"^[a-z]+(\([^)]*\))?!:"#) }

    static func hints(titles: [String], pending: Int?, info: PendingInfo? = nil) -> [RiskHint] {
        let t = titles.map { $0.lowercased() }
        var out: [RiskHint] = []
        if t.contains(where: isMigration) { out.append(.migration) }
        if t.contains(where: isEnv) { out.append(.env) }
        if t.contains(where: isRevert) { out.append(.revert) }
        if t.contains(where: isDependencyUpgrade) { out.append(.dependencies) }
        if t.contains(where: isBreaking) { out.append(.breaking) }
        if (pending ?? titles.count) >= 20 { out.append(.bigQueue) }
        if info?.big == true { out.append(.bigDiff) }
        return out
    }

    var text: String {
        switch self {
        case .migration: return L("A title mentions a migration: check that the database is migrated first.", "Ein Titel nennt eine Migration: erst prüfen, ob die Datenbank migriert ist.")
        case .env: return L("A title mentions environment variables or secrets.", "Ein Titel nennt Umgebungsvariablen oder Secrets.")
        case .bigQueue: return L("20 or more commits go live at once.", "20 oder mehr Commits gehen auf einmal live.")
        case .revert: return L("A title is a revert.", "Ein Titel ist ein Revert.")
        case .bigDiff: return L("The change is large (50 files or 2000 lines).", "Die Änderung ist groß (50 Dateien oder 2000 Zeilen).")
        case .dependencies: return L("A title upgrades dependencies.", "Ein Titel aktualisiert Abhängigkeiten.")
        case .breaking: return L("A title marks a breaking change.", "Ein Titel kennzeichnet eine inkompatible Änderung.")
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
    case all, failed, live, canceled
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return L("All", "Alle")
        case .failed: return L("Failed", "Fehlgeschlagen")
        case .live: return L("Went live", "Live gegangen")
        case .canceled: return L("Canceled", "Abgebrochen")
        }
    }

    func apply(_ records: [DeployRecord], since: Date? = nil) -> [DeployRecord] {
        records.filter { r in
            if let since, let a = r.at, a < since { return false }
            switch self {
            case .all: return true
            case .failed: return r.failed
            case .live: return ["ready", "live", "deactivated"].contains(r.state.lowercased())
            case .canceled: return ["canceled", "cancelled"].contains(r.state.lowercased())
            }
        }
    }

    /// One row per deploy: id, state, start, finish, seconds, commit, title. Commas, quotes and line breaks are quoted;
    /// a cell that starts like a formula gets a leading quote so a spreadsheet does not run it.
    /// `labeled` adds two columns at the end: the state as the app words it, and the build time in minutes.
    /// One formatter for every row: making one is slow, and an export can have 500 rows.
    private static let iso = ISO8601DateFormatter()

    static func csv(_ records: [DeployRecord], labeled: Bool = false) -> String {
        func cell(_ s: String) -> String {
            var v = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            if let f = v.first, "=+-@\t".contains(f) { v = "'" + v }
            return v.contains(",") || v.contains("\"") ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v
        }
        var lines = ["id,state,started,finished,seconds,commit,title" + (labeled ? ",state_label,minutes" : "")]
        for r in records {
            let t = (r.at != nil && r.finishedAt != nil) ? r.finishedAt!.timeIntervalSince(r.at!) : nil
            var row = [r.id, r.state, r.at.map(iso.string) ?? "", r.finishedAt.map(iso.string) ?? "", t.map { String(Int($0)) } ?? "", r.sha ?? "", r.title ?? ""]
            if labeled { row += [PhoneProject.stateWord(r.state), t.map { String(format: "%.1f", $0 / 60) } ?? ""] }
            lines.append(row.map(cell).joined(separator: ","))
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

    /// "45 s", "1 min 31 s" (under 5 minutes the seconds still matter), "12 min", "5.4 h" ("5,4 h" in German).
    static func duration(_ s: TimeInterval, german: Bool = appIsGerman) -> String {
        if s < 60 { return "\(Int(s.rounded())) s" }
        if s < 300 {
            let n = Int(s.rounded()), sec = n % 60
            return sec == 0 ? "\(n / 60) min" : "\(n / 60) min \(sec) s"
        }
        if s < 5400 { return "\(Int((s / 60).rounded())) min" }
        let h = String(format: "%.1f h", s / 3600)
        return german ? h.replacingOccurrences(of: ".", with: ",") : h
    }
}

extension PhoneProject {
    /// Why the newest commit is not live yet, in one sentence (IDEEN-72 B47); nil when there is nothing to explain.
    /// Reads the state already loaded; it asks nobody.
    /// The reason for a paused service, with the next step.
    static var pausedReason: String { L("The service is paused. Resume it to deploy.", "Der Dienst ist pausiert. Zum Deployen erst fortsetzen.") }

    var whyNotLive: String? {
        guard changed || neverDeployed else { return nil }
        if building { return L("A build is running: the newest commit goes live when it is ready.", "Ein Build läuft: der neueste Commit geht live, sobald er fertig ist.") }
        if failed { return L("The last build failed, so the live version is still the older one. Open the log for the cause, fix it, then deploy again.", "Der letzte Build ist fehlgeschlagen, deshalb ist noch die ältere Version live. Ursache im Log ansehen, beheben, dann neu deployen.") }
        if paused { return Self.pausedReason }
        if let h = otherHost { return L("The repository is on \(h): deploy it there.", "Das Repository liegt auf \(h): dort deployen.") }
        if autoDeploy { return L("Auto-deploy is on, but no build was seen for the newest commit. An ignored build step may have skipped it.", "Auto-Deploy ist an, aber für den neuesten Commit gab es keinen Build. Ein übersprungener Build-Schritt kann der Grund sein.") }
        return L("Auto-deploy is off: nothing goes live until you deploy.", "Auto-Deploy ist aus: nichts geht live, bis du deployst.")
    }
}

enum DeployPlan {
    /// "Usually takes about 2 min" from the history read before; nil without enough finished builds.
    static func usualTime(_ records: [DeployRecord]?) -> String? {
        BuildTime.typical(records ?? []).map { L("Usually takes about \(DeployStats.duration($0)).", "Dauert meist etwa \(DeployStats.duration($0)).") }
    }

    /// "ready around 14:12" for a build that started at `started`, from the usual time; nil without enough finished
    /// builds, or once the usual time has passed (then "taking longer than usual" says more).
    static func eta(records: [DeployRecord]?, started: Date, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let typical = BuildTime.typical(records ?? []) else { return nil }
        let end = started.addingTimeInterval(typical)
        guard end > now else { return nil }
        let c = calendar.dateComponents([.hour, .minute], from: end)
        let hm = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return L("ready around \(hm)", "fertig gegen \(hm)")
    }
}

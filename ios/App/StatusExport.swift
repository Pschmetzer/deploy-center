// Deploy Center for iPhone — The state as JSON for a company's automations (IDEEN-74 P 1089-1092): the Shortcuts
// action "Deploy status as JSON" returns it. The shape is docs/status-export.schema.json, version 1; fields are only
// ever added. Foundation only (tested on Linux against the schema).

import Foundation

enum StatusExport {
    static let version = 1

    /// One project as the export knows it (the app fills it from its list).
    struct Row: Equatable {
        var name: String
        var platform: String
        var state: String
        var failed: Bool
        var waitingCommits: Int
        var waitingPRs: Int
        var liveAt: Date?
        var incidentSince: Date?
    }

    struct Project: Codable, Equatable {
        let name: String
        let platform: String
        let state: String
        let failed: Bool
        let waitingCommits: Int
        let waitingPRs: Int
        let liveAt: String?
        let incidentSince: String?
    }

    struct Counts: Codable, Equatable {
        let projects: Int
        let failed: Int
        let waiting: Int
        let openIncidents: Int
    }

    struct Document: Codable, Equatable {
        let version: Int
        let readAt: String
        let demo: Bool
        let namesHidden: Bool
        let counts: Counts
        let projects: [Project]
    }

    /// At most this many projects; failed first, then waiting, then by name.
    static let limit = 200

    static func make(_ rows: [Row], readAt: Date, demo: Bool, hideNames: Bool, alias: (Int) -> String = { "Project \($0 + 1)" }) -> Document {
        let sorted = rows.enumerated().sorted { a, b in
            let ra = a.element.failed ? 0 : a.element.waitingCommits + a.element.waitingPRs > 0 ? 1 : 2
            let rb = b.element.failed ? 0 : b.element.waitingCommits + b.element.waitingPRs > 0 ? 1 : 2
            return ra != rb ? ra < rb : a.element.name.localizedCaseInsensitiveCompare(b.element.name) == .orderedAscending
        }
        let projects = sorted.prefix(limit).enumerated().map { i, e in
            Project(name: hideNames ? alias(i) : e.element.name, platform: e.element.platform, state: e.element.state, failed: e.element.failed,
                    waitingCommits: max(0, e.element.waitingCommits), waitingPRs: max(0, e.element.waitingPRs),
                    liveAt: e.element.liveAt.map(iso), incidentSince: e.element.incidentSince.map(iso))
        }
        let counts = Counts(projects: rows.count, failed: rows.filter(\.failed).count,
                            waiting: rows.filter { $0.waitingCommits + $0.waitingPRs > 0 }.count,
                            openIncidents: rows.filter { $0.incidentSince != nil }.count)
        return Document(version: version, readAt: iso(readAt), demo: demo, namesHidden: hideNames, counts: counts, projects: projects)
    }

    /// Stable keys (sorted), no slashes escaped: the same state gives the same text.
    static func json(_ d: Document) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(d)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
}

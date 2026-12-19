// Deploy Center for iPhone — The admin overview as tiles (IDEEN-74 Y): numbers and a traffic light each, made from what
// the other logics already know (team rules, exceptions, break-glass, keys, approvals, policy refusals, org hygiene, the
// snapshot's repos, costs, alerts). Pure: the view only draws the tiles. Nothing here changes anything.

import Foundation

enum AdminSummary {
    enum Light: String, Equatable { case green, yellow, red, unknown }

    enum Kind: String, CaseIterable, Equatable {
        case projectsWithoutRules, exceptionsExpiring, breakGlassOpen, keysOverAge, approvalsWaiting, deploysOutsideRules,
             orgHygiene, reposWithoutTeamFile, membersWithout2FA, costOverBudget, criticalAlerts
    }

    struct Tile: Equatable {
        var kind: Kind
        var count: Int?          // nil: not known
        var light: Light
        var title: String
        var detail: String
        /// When the number was read (1324); nil: not known.
        var asOf: Date?
    }

    /// What the tiles are made of. nil: not read (the tile says "not known", grey).
    struct Inputs {
        var projects: [String] = []
        var projectsWithRules: Set<String>?
        var exceptionsExpiring: Int?
        var breakGlassOpen: Int?
        var keysOverAge: Int?
        var approvalsWaitingOverDay: Int?
        var deploysOutsideRules7d: Int?
        var orgHygieneFindings: Int?
        var repos: [String]?
        var reposWithTeamFile: Set<String>?
        var membersWithout2FA: Int?
        var costOverBudget: Int?
        var criticalAlerts: Int?
        var asOf: Date?
    }

    static func title(_ k: Kind) -> String {
        switch k {
        case .projectsWithoutRules: return L("Projects without rules", "Projekte ohne Regeln")
        case .exceptionsExpiring: return L("Exceptions ending", "Ausnahmen laufen ab")
        case .breakGlassOpen: return L("Break-glass open", "Break-Glass offen")
        case .keysOverAge: return L("Keys older than policy", "Schlüssel älter als Policy")
        case .approvalsWaiting: return L("Approvals waiting > 1 day", "Freigaben warten > 1 Tag")
        case .deploysOutsideRules: return L("Deploys outside rules (7 days)", "Deploys außerhalb Regeln (7 Tage)")
        case .orgHygiene: return L("Org hygiene findings", "Org-Hygiene-Punkte")
        case .reposWithoutTeamFile: return L("Repos without team file", "Repos ohne Teamdatei")
        case .membersWithout2FA: return L("Members without 2FA", "Mitglieder ohne 2FA")
        case .costOverBudget: return L("Costs over budget", "Kosten über Budget")
        case .criticalAlerts: return L("Open critical alerts", "Offene kritische Alerts")
        }
    }

    /// Red from this count on; any count above zero is yellow before it.
    static func redFrom(_ k: Kind) -> Int {
        switch k {
        case .breakGlassOpen, .membersWithout2FA, .criticalAlerts, .deploysOutsideRules: return 1
        case .costOverBudget, .keysOverAge: return 1
        case .exceptionsExpiring, .approvalsWaiting: return 3
        case .projectsWithoutRules, .reposWithoutTeamFile, .orgHygiene: return 5
        }
    }

    static func light(_ k: Kind, _ n: Int?) -> Light {
        guard let n = n else { return .unknown }
        return n == 0 ? .green : n >= redFrom(k) ? .red : .yellow
    }

    static func tiles(_ i: Inputs) -> [Tile] {
        let withoutRules = i.projectsWithRules.map { set in i.projects.filter { !set.contains($0) } }
        let withoutFile = i.repos.flatMap { r in i.reposWithTeamFile.map { set in r.filter { !set.contains($0) } } }
        let pairs: [(Kind, Int?, [String])] = [
            (.projectsWithoutRules, withoutRules?.count, withoutRules ?? []),
            (.exceptionsExpiring, i.exceptionsExpiring, []),
            (.breakGlassOpen, i.breakGlassOpen, []),
            (.keysOverAge, i.keysOverAge, []),
            (.approvalsWaiting, i.approvalsWaitingOverDay, []),
            (.deploysOutsideRules, i.deploysOutsideRules7d, []),
            (.orgHygiene, i.orgHygieneFindings, []),
            (.reposWithoutTeamFile, withoutFile?.count, withoutFile ?? []),
            (.membersWithout2FA, i.membersWithout2FA, []),
            (.costOverBudget, i.costOverBudget, []),
            (.criticalAlerts, i.criticalAlerts, []),
        ]
        return pairs.map { k, n, names in
            let detail: String
            if n == nil { detail = L("not known", "nicht bekannt") }
            else if !names.isEmpty { detail = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " …" : "") }
            else { detail = n == 0 ? L("all good", "alles in Ordnung") : "" }
            return Tile(kind: k, count: n, light: light(k, n), title: title(k), detail: detail, asOf: i.asOf)
        }
    }

    /// The worst light of all tiles (unknown counts below green: it says nothing).
    static func overall(_ t: [Tile]) -> Light {
        if t.contains(where: { $0.light == .red }) { return .red }
        if t.contains(where: { $0.light == .yellow }) { return .yellow }
        return t.contains(where: { $0.light == .green }) ? .green : .unknown
    }

    /// The report as text to share (1320): no logins, no keys, only names of projects and counts.
    static func report(_ t: [Tile], now: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]
        var out = [L("Deploy Center admin overview, \(f.string(from: now))", "Deploy-Center-Admin-Überblick, \(f.string(from: now))")]
        for tile in t {
            let n = tile.count.map(String.init) ?? "–"
            let mark = ["green": "●", "yellow": "▲", "red": "■", "unknown": "○"][tile.light.rawValue] ?? "○"
            out.append("\(mark) \(tile.title): \(n)" + (tile.detail.isEmpty ? "" : " (\(tile.detail))"))
        }
        return out.joined(separator: "\n")
    }

    /// Demo tiles for screenshots and the demo mode (1325): made-up numbers, no real names.
    static var demo: Inputs {
        var i = Inputs()
        i.projects = ["shop-web", "team-web", "docs-site", "api"]
        i.projectsWithRules = ["shop-web", "team-web", "api"]
        i.exceptionsExpiring = 1; i.breakGlassOpen = 0; i.keysOverAge = 1; i.approvalsWaitingOverDay = 2
        i.deploysOutsideRules7d = 0; i.orgHygieneFindings = 2
        i.repos = ["acme/shop-web", "acme/team-web", "acme/docs-site"]; i.reposWithTeamFile = ["acme/shop-web", "acme/team-web"]
        i.membersWithout2FA = 0; i.costOverBudget = 0; i.criticalAlerts = 1
        return i
    }
}

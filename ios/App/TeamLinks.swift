// Deploy Center for iPhone — The links of deploy-center.json (runbook, monitoring, dashboard, incident tool, customer contact) and
// the team's words for SEV1–SEV4, read the way `deploys team validate` checks them (lib/team.sh). Pure logic: the file's bytes in,
// safe https links out. A link only opens a page; nothing here signs in, sends a key or starts anything.
//
// Safe: https only, no user or password in the address, at most 500 characters, and when the MDM sets `allowedLinkHosts` only those
// hosts (a team file is written by anyone who may push; a phishing link must not look like the company's runbook).

import Foundation

enum TeamLinks {
    enum Kind: String, CaseIterable {
        case runbook = "runbookUrl", monitoring = "monitoringUrl", dashboard = "dashboardUrl", incident = "incidentUrl", contact = "contactUrl"
        var word: String {
            switch self {
            case .runbook: return L("Runbook", "Runbook")
            case .monitoring: return L("Monitoring", "Monitoring")
            case .dashboard: return L("Dashboard", "Dashboard")
            case .incident: return L("Incident tool", "Vorfall-Werkzeug")
            case .contact: return L("Customer contact", "Kundenkontakt")
            }
        }
        var symbol: String {
            switch self {
            case .runbook: return "book"
            case .monitoring: return "waveform.path.ecg"
            case .dashboard: return "chart.xyaxis.line"
            case .incident: return "light.beacon.max"
            case .contact: return "person.crop.circle"
            }
        }
        /// The word `deploys open <project> <word>` takes.
        var cliWord: String { String(rawValue.dropLast(3)) }
    }
    static let maxLength = 500

    struct Links: Equatable {
        var urls: [Kind: URL] = [:]
        subscript(_ k: Kind) -> URL? { urls[k] }
        /// In a fixed order: what helps first when something is broken comes first.
        var ordered: [(kind: Kind, url: URL)] {
            [Kind.runbook, .incident, .monitoring, .dashboard, .contact].compactMap { k in urls[k].map { (k, $0) } }
        }
    }

    struct File: Equatable {
        var defaults = Links()
        var projects: [String: Links] = [:]
        var severities: [Severity: String] = [:]
        var problems: [String] = []
        /// The file as read, for the rules that other code owns (the escalation chain).
        var data = Data()
        /// `escalation` for the project, read as the policy does: its own entry over the top level.
        func escalation(for project: String) -> [String] { TeamPolicy.read(data, project: project).escalation }
        /// The project's links: its own first, the file's defaults for the rest.
        func links(for project: String) -> Links {
            var l = defaults
            for (k, v) in projects[project]?.urls ?? [:] { l.urls[k] = v }
            return l
        }
    }

    /// example.com, sub.example.com or *.example.com (lower case, letters, digits, dots and hyphens).
    static func isHostPattern(_ s: String) -> Bool {
        let h = s.lowercased().hasPrefix("*.") ? String(s.lowercased().dropFirst(2)) : s.lowercased()
        let labels = h.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && h.count <= 253 && labels.allSatisfy { l in
            !l.isEmpty && l.count <= 63 && !l.hasPrefix("-") && !l.hasSuffix("-") && l.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    static func hostAllowed(_ host: String, _ allowed: [String]?) -> Bool {
        guard let allowed else { return true }
        let h = host.lowercased()
        return allowed.contains { p in p.hasPrefix("*.") ? h.hasSuffix(String(p.dropFirst(1))) : h == p }
    }

    /// The link when it is safe to open; else why not.
    static func check(_ s: String, allowedHosts: [String]? = nil) -> (url: URL?, problem: String?) {
        guard s.count <= maxLength else { return (nil, "longer than \(maxLength) characters") }
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.scheme?.lowercased() == "https" else { return (nil, "must start with https://") }
        guard let host = u.host, isHostPattern(host) else { return (nil, "has no valid host") }
        guard u.user == nil, u.password == nil else { return (nil, "must not carry a user or password") }
        guard hostAllowed(host, allowedHosts) else { return (nil, "\(host) is not one of the hosts your organization allows") }
        return (u, nil)
    }

    static func parse(_ data: Data, allowedHosts: [String]? = nil) -> File {
        var f = File()
        guard data.count <= TeamRules.maxBytes else { f.problems.append("the file is too large"); return f }
        f.data = data
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard let top = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else { f.problems.append("not a JSON object"); return f }
        f.defaults = links(top, at: "", allowedHosts: allowedHosts, problems: &f.problems)
        if let p = top["projects"] as? [String: Any] {
            for (name, value) in p {
                guard let o = value as? [String: Any] else { continue }   // TeamRules names that problem
                let l = links(o, at: "projects.\(name).", allowedHosts: allowedHosts, problems: &f.problems)
                if !l.urls.isEmpty { f.projects[name] = l }
            }
        }
        if let s = top["severities"] {
            if let o = s as? [String: Any] {
                for (k, v) in o {
                    guard let sev = Severity.parse(k), k.lowercased().hasPrefix("sev") else { f.problems.append("severities.\(k): use sev1 to sev4"); continue }
                    guard let t = v as? String, !t.isEmpty, t.count <= 200 else { f.problems.append("severities.\(k): a text of 1 to 200 characters"); continue }
                    f.severities[sev] = t
                }
            } else { f.problems.append("severities: must be an object") }
        }
        f.problems.sort()
        return f
    }

    private static func links(_ o: [String: Any], at: String, allowedHosts: [String]?, problems: inout [String]) -> Links {
        var l = Links()
        for k in Kind.allCases {
            guard let v = o[k.rawValue] else { continue }
            guard let s = v as? String else { problems.append("\(at)\(k.rawValue): must be a text"); continue }
            let r = check(s, allowedHosts: allowedHosts)
            if let u = r.url { l.urls[k] = u } else { problems.append("\(at)\(k.rawValue): \(r.problem ?? "not a link")") }
        }
        return l
    }
}

/// The team files read this app run, by repo and project folder (nil inside: the repo has none). Gone when the app quits.
enum TeamLinkCache {
    nonisolated(unsafe) static var files: [String: TeamLinks.File?] = [:]
}

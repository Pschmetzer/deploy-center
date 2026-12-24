// Deploy Center — who looks after a project and who acts for them today, from the Mac's owners.json
// ({"owners": {"shop": "team-web", "vercel:api": "team-api", "shop-*": "team-shop"}}) and deputies.json ({"deputies":
// {"team-web": {"deputy": "alex", "from": "2026-12-15", "until": "2026-12-31"}}}). The most exact entry wins:
// platform:name, then the name, then the longest prefix with * (of two as long, the first in A–Z order). A stand-in
// holds from its first to its last day, both included; ask the stand-in while one holds, else the owner.
// The same rules as `deploys owners` and `deploys deputies who` (lib/x-owners.sh, lib/x-deputies.sh); both are tested
// against ios/Tests/fixtures/owners/cases.json. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum Owners {
    struct Deputy: Equatable { var deputy: String; var from: String?; var until: String? }

    struct Who: Equatable {
        var owner: String?
        var deputy: String?
        var until: String?
        var ask: String? { deputy ?? owner }
    }

    /// The project → owner list of an owners.json; empty without one (values that are no text are left out).
    static func map(_ data: Data?) -> [String: String] {
        let root = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        return (root?["owners"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
    }

    /// The owner of <platform>:<name> (platform may be empty), or nil.
    static func owner(platform: String, name: String, in map: [String: String]) -> String? {
        let q = platform.lowercased() + ":" + name
        if let o = map[q] ?? map[name] { return o }
        let prefixes = map.keys.filter { $0.hasSuffix("*") }.filter { k in
            let p = String(k.dropLast())
            return name.hasPrefix(p) || q.hasPrefix(p)
        }
        guard let best = prefixes.sorted(by: { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }).first else { return nil }
        return map[best]
    }

    /// "now", "planned" (from a later day) or "ended" (until an earlier one), for the day YYYY-MM-DD.
    static func state(_ d: Deputy, today: String) -> String {
        if let f = d.from, !f.isEmpty, f > today { return "planned" }
        if let u = d.until, !u.isEmpty, u < today { return "ended" }
        return "now"
    }

    /// Who to ask about "<platform>:<name>" or "<name>" today.
    static func who(_ project: String, owners: [String: String], deputies: [String: Deputy], today: String) -> Who {
        let parts = project.split(separator: ":", maxSplits: 1).map(String.init)
        let (platform, name) = parts.count == 2 ? (parts[0], parts[1]) : ("", project)
        let o = owner(platform: platform, name: name, in: owners)
        guard let w = o, let d = deputies[w], state(d, today: today) == "now" else { return Who(owner: o, deputy: nil, until: nil) }
        return Who(owner: o, deputy: d.deputy, until: d.until)
    }

    /// The two files as the Mac writes them; what does not fit is left out (as owners_load and deputies_load do).
    static func read(owners: [String: Any]?, deputies: [String: Any]?) -> ([String: String], [String: Deputy]) {
        let o = (owners?["owners"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        let d = (deputies?["deputies"] as? [String: Any] ?? [:]).compactMapValues { v -> Deputy? in
            guard let e = v as? [String: Any], let who = e["deputy"] as? String else { return nil }
            return Deputy(deputy: who, from: e["from"] as? String, until: e["until"] as? String)
        }
        return (o, d)
    }

    /// One line for the screen.
    static func summary(_ w: Who, project: String) -> String {
        guard let o = w.owner else { return L("\(project) has no owner.", "\(project) hat keinen Besitzer.") }
        if let d = w.deputy {
            return L("\(project): \(o), today \(d) stands in\(w.until.map { " until \($0)" } ?? "")",
                     "\(project): \(o), heute vertritt \(d)\(w.until.map { " bis \($0)" } ?? "")")
        }
        return L("\(project): \(o)", "\(project): \(o)")
    }
}

// Deploy Center for iPhone — How the variables page lists the names: search, sort, groups, the line under a name,
// the comparison with another project and the saved copy for offline (IDEEN-74 B 918-950). Names only: a value is
// never read, kept or shared. No UIKit: ios/test.sh compiles it.

import Foundation

enum EnvList {
    enum Sort: String, CaseIterable { case name, changed }
    enum Grouping: String, CaseIterable { case none, prefix, target }

    static func sortTitle(_ s: Sort) -> String { s == .name ? L("Name", "Name") : L("Last changed", "Zuletzt geändert") }
    static func groupingTitle(_ g: Grouping) -> String {
        switch g { case .none: L("No groups", "Keine Gruppen"); case .prefix: L("By prefix", "Nach Präfix"); case .target: L("By target", "Nach Ziel") }
    }

    /// Names containing the search, in any case; all for an empty search.
    static func search(_ names: [EnvName], _ query: String) -> [EnvName] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return names }
        return names.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    /// By name, or the newest change first (unknown times last, then by name).
    static func sorted(_ names: [EnvName], by s: Sort) -> [EnvName] {
        switch s {
        case .name: return names.sorted { $0.name < $1.name }
        case .changed: return names.sorted { a, b in
            switch (a.changed, b.changed) {
            case let (x?, y?): return x != y ? x > y : a.name < b.name
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name < b.name
            }
        }
        }
    }

    /// Prefixes that belong together although they have two parts.
    static let longPrefixes = ["NEXT_PUBLIC_", "NUXT_PUBLIC_", "REACT_APP_", "EXPO_PUBLIC_", "VITE_PUBLIC_"]

    /// "NEXT_PUBLIC_", "DATABASE_"; nil for a name without an underscore.
    static func prefix(_ name: String) -> String? {
        if let p = longPrefixes.first(where: { name.hasPrefix($0) && name.count > $0.count }) { return p }
        guard let i = name.firstIndex(of: "_"), i != name.startIndex, name.index(after: i) != name.endIndex else { return nil }
        return String(name[...i])
    }

    /// The groups in order. By prefix: a prefix needs two names, the rest is "Other". By target: a name can be in more
    /// than one; one without targets (Render) is in "All deploys".
    static func groups(_ names: [EnvName], by g: Grouping) -> [(title: String, names: [EnvName])] {
        switch g {
        case .none: return [(title: "", names: names)]
        case .prefix:
            var by: [String: [EnvName]] = [:]
            for n in names { by[prefix(n.name) ?? "", default: []].append(n) }
            var other = by[""] ?? []
            var out: [(title: String, names: [EnvName])] = []
            for k in by.keys.sorted() where !k.isEmpty {
                if let list = by[k], list.count >= 2 { out.append((title: k + "…", names: list)) } else { other += by[k] ?? [] }
            }
            if !other.isEmpty { out.append((title: L("Other", "Andere"), names: other)) }
            return out
        case .target:
            var order: [String] = [], by: [String: [EnvName]] = [:]
            for n in names {
                let ts = n.targets.isEmpty ? [L("All deploys", "Alle Deploys")] : n.targets.map(EnvName.targetLabel)
                for t in ts {
                    if by[t] == nil { order.append(t) }
                    by[t, default: []].append(n)
                }
            }
            let rank = { (t: String) -> Int in ["Production", "Preview", "Development"].firstIndex(of: t) ?? 3 }
            return order.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : $0 < $1 }.map { (title: $0, names: by[$0] ?? []) }
        }
    }

    /// What VoiceOver says for a name: words, not "underscore".
    static func spoken(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ")
    }

    /// The targets under a name ("Production, Preview"), or "all deploys" where the host has one set (Render).
    static func targetsText(_ n: EnvName) -> String {
        n.targets.isEmpty ? L("all deploys", "alle Deploys") : n.targets.map(EnvName.targetLabel).joined(separator: ", ")
    }

    /// Changed within the last 7 days: shown in the warning colour.
    static func fresh(_ n: EnvName, now: Date = Date()) -> Bool {
        n.changed.map { now.timeIntervalSince($0) < 7 * 86_400 } ?? false
    }

    /// When the last deploy that went through finished (newest first as the hosts answer); nil without one.
    static func lastGood(_ records: [DeployRecord]) -> Date? {
        records.first { ["ready", "live", "deactivated"].contains($0.state.lowercased()) }.flatMap { $0.finishedAt ?? $0.at }
    }

    /// Names changed after the last good deploy, when the newest deploy failed: a likely cause.
    static func changedAfterLastGood(_ names: [EnvName], records: [DeployRecord]) -> [String] {
        guard records.first?.failed == true, let good = lastGood(records) else { return [] }
        return HistoryInsight.envChangedSince(names, good)
    }

    /// The names and their targets as text, for a checklist: never a value.
    static func shareText(project: String, _ names: [EnvName]) -> String {
        let head = L("Environment variable names of \(project) (no values):", "Namen der Umgebungsvariablen von \(project) (ohne Werte):")
        return ([head] + names.map { "- " + $0.name + ($0.targets.isEmpty ? "" : " (" + targetsText($0) + ")") }).joined(separator: "\n")
    }

    /// Names in one project and not in the other.
    static func compare(_ here: [EnvName], _ there: [EnvName]) -> (onlyHere: [String], onlyThere: [String]) {
        let a = Set(here.map(\.name)), b = Set(there.map(\.name))
        return (a.subtracting(b).sorted(), b.subtracting(a).sorted())
    }

    /// Projects worth comparing with: the same repository, not the same project.
    static func compareCandidates(_ p: PhoneProject, in all: [PhoneProject]) -> [PhoneProject] {
        guard let r = p.repo?.lowercased(), !r.isEmpty else { return [] }
        return all.filter { $0.key != p.key && $0.repo?.lowercased() == r }
    }

    /// Where the values are edited: the host's page for the variables.
    static func editURL(_ p: PhoneProject) -> URL? {
        guard let base = p.dashboardURL else { return nil }
        return base.appendingPathComponent(p.provider == .vercel ? "settings/environment-variables" : "env")
    }
}

/// The last names read per project, for offline: names, targets, change time and kind; never a value.
enum EnvNameCache {
    static let key = "envNameCache.v1"
    static let limit = 30
    private struct Saved: Codable { let name: String; let targets: [String]; let changed: Date?; let kind: String? }
    private struct Entry: Codable { let at: Date; let names: [Saved] }

    static func save(_ names: [EnvName], for project: String, now: Date = Date(), _ d: UserDefaults = .standard) {
        var all = load(d)
        all[project] = Entry(at: now, names: names.map { Saved(name: $0.name, targets: $0.targets, changed: $0.changed, kind: $0.kind) })
        if all.count > limit { for k in all.sorted(by: { $0.value.at < $1.value.at }).prefix(all.count - limit).map(\.key) { all[k] = nil } }
        if let data = try? JSONEncoder().encode(all) { d.set(data, forKey: key) }
    }
    static func get(_ project: String, _ d: UserDefaults = .standard) -> (at: Date, names: [EnvName])? {
        guard let e = load(d)[project] else { return nil }
        return (e.at, e.names.map { EnvName(name: $0.name, targets: $0.targets, changed: $0.changed, kind: $0.kind) })
    }
    private static func load(_ d: UserDefaults) -> [String: Entry] {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }
}

extension DemoData {
    /// Made-up variable names for the demo mode: names and targets only, there are no values.
    static func envNames(_ p: PhoneProject, now: Date = Date()) -> [EnvName] {
        if p.provider == .render {
            return ["DATABASE_URL", "REDIS_URL", "SENTRY_DSN", "WORKER_CONCURRENCY"].map { EnvName(name: $0, targets: [], changed: nil) }
        }
        return [EnvName(name: "DATABASE_URL", targets: ["preview", "production"], changed: now.addingTimeInterval(-2 * 86_400), kind: "encrypted"),
                EnvName(name: "NEXT_PUBLIC_API_BASE", targets: ["development", "preview", "production"], changed: now.addingTimeInterval(-40 * 86_400), kind: "plain"),
                EnvName(name: "NEXT_PUBLIC_ANALYTICS_ID", targets: ["production"], changed: now.addingTimeInterval(-90 * 86_400), kind: "plain"),
                EnvName(name: "PAYMENT_SECRET_KEY", targets: ["production"], changed: now.addingTimeInterval(-20 * 86_400), kind: "sensitive"),
                EnvName(name: "PAYMENT_TEST_KEY", targets: ["preview"], changed: now.addingTimeInterval(-20 * 86_400), kind: "sensitive"),
                EnvName(name: "SENTRY_DSN", targets: ["preview", "production"], changed: nil, kind: "encrypted")]
    }
}

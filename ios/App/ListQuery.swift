// Deploy Center for iPhone — the search syntax of the list (`is:failed platform:render repo:x`), as on the Mac.
// No UI here: ios/Tests compiles this file.

import Foundation

/// A search text split into words and `key:value` terms. Unknown keys stay plain words, so "http:" or a name with a
/// colon is still found.
struct ListSearch: Equatable {
    var words: [String] = []
    var states: [String] = []        // is:failed, is:waiting, is:building, is:live, is:pinned, is:changed
    var platforms: [String] = []     // platform:vercel, platform:render
    var repos: [String] = []         // repo:name (part of the repository)

    static let stateWords = ["failed", "waiting", "building", "live", "changed", "pinned", "risky", "migration", "stale"]
    static let platformWords = ["vercel", "render"]

    init(_ text: String) {
        for raw in text.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let t = String(raw), low = t.lowercased()
            if let v = Self.value(low, "is:"), Self.stateWords.contains(v) { states.append(v) }
            else if let v = Self.value(low, "platform:"), Self.platformWords.contains(v) { platforms.append(v) }
            else if let v = Self.value(t, "repo:"), !v.isEmpty { repos.append(v) }
            else { words.append(t) }
        }
    }
    private static func value(_ s: String, _ prefix: String) -> String? {
        s.lowercased().hasPrefix(prefix) ? String(s.dropFirst(prefix.count)) : nil
    }

    var isEmpty: Bool { words.isEmpty && states.isEmpty && platforms.isEmpty && repos.isEmpty }
    /// The words that remain for the plain text search.
    var text: String { words.joined(separator: " ") }

    func matches(_ p: PhoneProject, pinned: Bool, masked: Bool = NameMask.on) -> Bool {
        for s in states {
            switch s {
            case "failed": if !p.failed { return false }
            case "building": if !p.building { return false }
            case "waiting": if p.group != .waiting { return false }
            case "live": if p.group != .live { return false }
            case "changed": if !p.changed { return false }
            case "pinned": if !pinned { return false }
            case "stale": if PendingAge.level(p.oldestPendingAt) != .stale || !p.changed { return false }
            case "risky": if DeployWarnings.risks(p.pendingTitles ?? []).isEmpty { return false }
            case "migration": if !DeployWarnings.risks(p.pendingTitles ?? []).contains(L("a database migration", "eine Datenbank-Migration")) { return false }
            default: break
            }
        }
        // Several platforms mean "either".
        if !platforms.isEmpty && !platforms.contains(p.provider.rawValue.lowercased()) { return false }
        // "Hide names" keeps repositories hidden too.
        if !repos.isEmpty {
            guard !masked, let r = p.repo else { return false }
            if !repos.allSatisfy({ r.localizedCaseInsensitiveContains($0) }) { return false }
        }
        return words.allSatisfy { p.matches($0, masked: masked) }
    }

    /// Suggestions while typing: the last word, completed to a term.
    static func suggestions(for text: String) -> [String] {
        guard let last = text.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init), !last.isEmpty else { return [] }
        let low = last.lowercased()
        let all = stateWords.map { "is:" + $0 } + platformWords.map { "platform:" + $0 } + ["repo:"]
        return all.filter { $0.hasPrefix(low) && $0 != low }
    }
    /// The text with its last word replaced by a suggestion.
    static func completing(_ text: String, with suggestion: String) -> String {
        var parts = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if parts.isEmpty { return suggestion }
        parts[parts.count - 1] = suggestion
        return parts.joined(separator: " ") + (suggestion.hasSuffix(":") ? "" : " ")
    }
}

/// The line above the list: what needs a look, in one sentence.
enum ListHeadline {
    static func line(_ all: [PhoneProject]) -> String {
        let waiting = all.filter { $0.group == .waiting }.count
        let failed = all.filter(\.failed).count
        let building = all.filter(\.building).count
        var parts: [String] = []
        if waiting > 0 { parts.append(L("\(waiting) waiting", "\(waiting) warten")) }
        if failed > 0 { parts.append(failed == 1 ? L("1 failed", "1 Fehler") : L("\(failed) failed", "\(failed) Fehler")) }
        if building > 0 { parts.append(L("\(building) building", "\(building) bauen")) }
        return parts.isEmpty ? L("Everything is up to date.", "Alles ist aktuell.") : parts.joined(separator: " · ")
    }
}

extension PhoneProject {
    /// A Vercel project without a Git source: this app cannot deploy it (it deploys the newest commit of a branch).
    var noGitSource: Bool { provider == .vercel && (repo == nil || branch == nil) }
}

/// "Same changes as above": waiting projects of one repository that wait for the same commits say so once.
enum SameChanges {
    /// The keys of projects whose waiting commits equal those of an earlier project of the same repository in `rows`.
    static func repeated(_ rows: [PhoneProject]) -> Set<String> {
        var seen: [String: [String]] = [:], out = Set<String>()
        for p in rows {
            guard let repo = p.repo, let titles = p.pendingTitles, !titles.isEmpty, p.changed else { continue }
            if seen[repo] == titles { out.insert(p.key) } else if seen[repo] == nil { seen[repo] = titles }
        }
        return out
    }
}

/// How much the list rows say.
enum RowDensity: String, CaseIterable {
    case comfortable, compact
    static let defaultsKey = "rowDensity"
    var title: String { self == .compact ? L("Compact", "Kompakt") : L("Detailed", "Ausführlich") }
}

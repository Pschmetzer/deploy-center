// Deploy Center — Project names in Spotlight (FEA-125), opt-in in Settings → General. Only the
// name, platform, state and as search words repo, domain and branch, never in demo mode; a hit opens the window with that project found.

import Foundation
import CoreSpotlight
import UniformTypeIdentifiers

@MainActor
enum Spotlight {
    static let key = "spotlightProjects"
    static let domain = "projects"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }
    /// What was handed to Spotlight last, so an unchanged list is not indexed again.
    private static var last: [String]?

    /// The entries Spotlight gets: key, name, platform and further search words (repo, domain, branch) by key;
    /// sorted, so the comparison is stable.
    nonisolated static func entries(_ items: [(key: String, name: String, platform: String)], words: [String: [String]] = [:]) -> [String] {
        // A tab inside a name would shift the fields when `update` splits the line again.
        func flat(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ") }
        return items.map { i in ([i.key, i.name, i.platform] + (words[i.key] ?? [])).map(flat).joined(separator: "\t") }.sorted()
    }

    /// The hit's subtitle: what waits and the last deploy's day (a day, so the index is not rewritten all the time).
    static func state(_ i: Item) -> String {
        var parts: [String] = []
        if let n = i.pendingCommits, n > 0 { parts.append(L("\(n) waiting", "\(n) wartend")) }
        if MenuBarSummary.isFailed(i) { parts.append(L("last deploy failed", "letzter Deploy fehlgeschlagen")) }
        else if let at = i.lastAt { parts.append(L("live \(uiDate(at))", "live \(uiDate(at))")) }
        return parts.isEmpty ? L("no deploy yet", "noch kein Deploy") : parts.joined(separator: ", ")
    }

    static func update(_ items: [Item]) {
        // A bare binary (the tests) has no index of its own.
        guard Bundle.main.bundleIdentifier != nil else { return }
        VideoProject.indexRecent()
        let index = CSSearchableIndex.default()
        guard on, !Demo.on else {
            if last != [] { index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in } }
            last = []
            return
        }
        let words = Dictionary(items.map { (Store.key($0), [$0.repo, $0.domain, $0.ref].compactMap { $0 }) }, uniquingKeysWith: { a, _ in a })
        let list = entries(items.map { (Store.key($0), $0.name, $0.platform.rawValue + " · " + state($0)) }, words: words)
        guard list != last else { return }
        // Only what changed: throwing the whole index away left Spotlight empty for a moment on every count.
        let ids = { (l: [String]) in Set(l.map { String($0.prefix { $0 != "\t" }) }) }
        let gone = ids(last ?? []).subtracting(ids(list)), before = Set(last ?? [])
        let first = last == nil
        last = list
        let found = list.filter { !before.contains($0) }.map { line -> CSSearchableItem in
            let p = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let a = CSSearchableItemAttributeSet(contentType: .content)
            a.title = p[1]; a.contentDescription = p[2] + " · Deploy Center"
            a.keywords = [String(p[2].split(separator: " ").first ?? ""), "deploy", "Deploy Center"] + p.dropFirst(3)
            let item = CSSearchableItem(uniqueIdentifier: p[0], domainIdentifier: domain, attributeSet: a)
            item.expirationDate = .distantFuture   // the default is a month: a project stays findable
            return item
        }
        // The first run of a start clears what an earlier one left.
        if first { index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in index.indexSearchableItems(found) { _ in } } }
        else {
            if !gone.isEmpty { index.deleteSearchableItems(withIdentifiers: Array(gone)) { _ in } }
            if !found.isEmpty { index.indexSearchableItems(found) { _ in } }
        }
    }
}

// Deploy Center — Staging and production of one repo next to each other: the other projects in the details.

import SwiftUI

struct SameRepoLine: View {
    let item: Item
    @ObservedObject var store: Store

    /// The other projects built from the same repo and the same folder of it or another one, by name.
    static func others(_ item: Item, _ all: [Item]) -> [Item] {
        guard let repo = item.repo.map(RepoGroup.key) else { return [] }
        return all.filter { ($0.platform != item.platform || $0.id != item.id) && $0.repo.map(RepoGroup.key) == repo }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        let list = Self.others(item, store.allItems.filter { !store.isHidden($0) })
        if !list.isEmpty {
            HStack(spacing: 6) {
                Text(L("Same repo:", "Gleiches Repo:")).foregroundStyle(.secondary)
                ForEach(Array(list.prefix(4)), id: \.id) { o in
                    Button("\(Demo.mask(o.name)) (\(o.ref ?? "main"), \(Self.state(o)))") { store.pendingShow = .init(name: o.name, key: Store.key(o)) }
                        .buttonStyle(.link)
                }
                if list.count > 4 { Text("+\(list.count - 4)").foregroundStyle(.secondary) }
            }
            .font(.caption).lineLimit(1)
        }
    }

    static func state(_ i: Item) -> String {
        if i.failed { return L("failed", "fehlgeschlagen") }
        if i.hasNewCommits { return L("waiting", "wartet") }
        return i.unknownWhy == nil ?L("up to date", "aktuell") : L("state unknown", "Stand unbekannt")
    }
}

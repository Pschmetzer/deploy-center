// Deploy Center — every project in one table with sortable columns: name, commits and pull requests waiting, last
// deploy, usual build time, build cost. Reads what the main window has loaded; a double click shows the row there.

import SwiftUI

struct ProjectTableRow: Identifiable, Equatable {
    let id: String        // Store.key
    let name: String
    let platform: String
    let commits: Int      // -1: not known
    let prs: Int          // -1: not known
    let last: Date        // .distantPast: never
    let minutes: Int      // -1: not known
    let cost: Double      // -1: not known

    static func make(_ i: Item, key: String, minutes: Int?, cost: Double?) -> ProjectTableRow {
        ProjectTableRow(id: key, name: i.name, platform: i.platform.rawValue, commits: i.pendingCommits ?? -1, prs: i.pendingPRs ?? -1,
                        last: i.lastAt ?? .distantPast, minutes: minutes ?? -1, cost: cost ?? -1)
    }

    static func number(_ n: Int) -> String { n < 0 ? "–" : "\(n)" }
}

struct ProjectTableView: View {
    @ObservedObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @State private var sort = [KeyPathComparator(\ProjectTableRow.commits, order: .reverse)]
    @State private var selection: String?
    @State private var prices: Data?
    @AppStorage(CostMoney.key) private var currency = CostMoney.base

    private var rows: [ProjectTableRow] {
        let costs = Dictionary((store.costs?.projects ?? []).map { ($0.name, $0.build) }, uniquingKeysWith: { a, _ in a })
        return store.allItems.filter { !store.isHidden($0) }.map {
            ProjectTableRow.make($0, key: Store.key($0), minutes: store.usualMinutes($0), cost: $0.platform == .vercel ? costs[$0.name] : nil)
        }.sorted(using: sort)
    }

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            TableColumn(L("Name", "Name"), value: \.name) { Text(Demo.mask($0.name)) }
            TableColumn(L("Platform", "Plattform"), value: \.platform) { Text($0.platform) }.width(min: 60, ideal: 80)
            TableColumn(L("Commits", "Commits"), value: \.commits) { Text(ProjectTableRow.number($0.commits)).monospacedDigit() }.width(min: 60, ideal: 70)
            TableColumn(L("PRs", "PRs"), value: \.prs) { Text(ProjectTableRow.number($0.prs)).monospacedDigit() }.width(min: 40, ideal: 50)
            TableColumn(L("Last deploy", "Letzter Deploy"), value: \.last) { r in
                Text(r.last == .distantPast ? "–" : uiDate(r.last, date: .abbreviated, time: .shortened))
            }.width(min: 110, ideal: 140)
            TableColumn(L("Usual minutes", "Meist Minuten"), value: \.minutes) { Text(ProjectTableRow.number($0.minutes)).monospacedDigit() }.width(min: 60, ideal: 90)
            TableColumn(L("Build cost", "Build-Kosten"), value: \.cost) { r in
                Text(r.cost < 0 ? "–" : CostMoney.format(r.cost, code: currency, prices: prices)).monospacedDigit()
            }.width(min: 70, ideal: 90)
        }
        .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { keys in
            guard let k = keys.first, let i = store.allItems.first(where: { Store.key($0) == k }) else { return }
            store.show(i)
            MainWindowFront.bringUp(openWindow)
        }
        .task { prices = PlatformSwitch.pricesData() }
        .frame(minWidth: 640, minHeight: 320)
    }
}

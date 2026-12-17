// Deploy Center — Entries of a row's menu that only order the queue or mark the project; and what the search
// knows about a row besides the row itself.

import SwiftUI

struct RowOrderMenu: View {
    let store: Store
    let item: Item

    var body: some View {
        if item.state == .queued {
            Button(L("Deploy this one first", "Diesen zuerst deployen")) { store.bringForward(item) }
        }
        if item.repo != nil {
            Toggle(L("Always first of its repo", "Immer als Erstes dieses Repos"),
                   isOn: Binding(get: { QueueFirst.isFirst(item) }, set: { _ in QueueFirst.toggle(item) }))
        }
        ProjectGroupMenu(store: store, item: item)
        Picker(L("Symbol", "Symbol"), selection: Binding(get: { ProjectSymbol.of(item) ?? "" }, set: { ProjectSymbol.set(item, $0); store.objectWillChange.send() })) {
            Text(L("Site logo", "Logo der Seite")).tag("")
            ForEach(ProjectSymbol.choices, id: \.self) { Text($0).tag($0) }
        }
    }
}

extension Store {
    func searchMarks(_ i: Item, _ journal: [JournalEntry]) -> SearchFilter.Marks {
        .init(pinned: isPinned(i), color: projectColor(i), group: ProjectGroups.of(i),
              shipped: journal.isEmpty ? [] : Shipped.entries(i, in: journal, limit: .max).flatMap { ($0.prs ?? []).map(\.n) })
    }
}

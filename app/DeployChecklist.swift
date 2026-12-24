// Deploy Center — the person's own "before you deploy" points (checklists.json, `deploys checklist`) as tick
// boxes in the confirmation sheet. A reminder, never a gate: no tick is asked for and Deploy stays enabled.

import SwiftUI

/// `deploys checklist <project> --json`.
struct ChecklistReport: Decodable, Equatable {
    struct Point: Decodable, Equatable { let scope: String; let text: String }
    let project: String
    let points: [Point]
}

/// Pure: the rows of the sheet. A point for every project is shown once, not once per project.
enum DeployChecklistRows {
    struct Row: Equatable, Identifiable { let id: String; let project: String?; let text: String }

    static func rows(_ reports: [ChecklistReport]) -> [Row] {
        var seen = Set<String>(), shared: [Row] = [], own: [Row] = []
        for r in reports {
            for p in r.points {
                let every = p.scope == "*"
                let id = (every ? "*" : p.scope) + "\n" + p.text
                guard seen.insert(id).inserted else { continue }
                let row = Row(id: id, project: every ? nil : p.scope, text: p.text)
                if every { shared.append(row) } else { own.append(row) }
            }
        }
        return shared + own
    }
}

struct DeployChecklist: View {
    let items: [Item]
    @State private var reports: [String: ChecklistReport] = [:]
    @State private var ticked: Set<String> = []

    /// Names the script would read as an option are left out.
    private var names: [String] { Array(Set(items.map(\.name))).filter { Store.safeArg($0) }.sorted() }

    var body: some View {
        let rows = DeployChecklistRows.rows(names.compactMap { reports[$0] })
        VStack(alignment: .leading, spacing: 4) {
            if !rows.isEmpty {
                Text(L("Your checklist (a reminder; Deploy does not wait for it)", "Deine Checkliste (eine Erinnerung; Deploy wartet nicht darauf)"))
                    .font(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(rows) { r in
                            Toggle(isOn: Binding(get: { ticked.contains(r.id) },
                                                 set: { if $0 { ticked.insert(r.id) } else { ticked.remove(r.id) } })) {
                                Text((r.project.map { $0 + ": " } ?? "") + r.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
        }
        // The points name things freely: nothing of them is shown in demo mode.
        .task(id: names) {
            guard !Demo.on else { return }
            for n in names where reports[n] == nil {
                reports[n] = try? await Tool.json(["checklist", n, "--json"], as: ChecklistReport.self, timeout: 30)
            }
        }
    }
}

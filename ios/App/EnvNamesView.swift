// Deploy Center for iPhone — The list of environment variable names of one project (names only).

import SwiftUI

struct EnvNamesView: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @State private var names: [EnvName]?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem { Text(problem).foregroundStyle(Color.errorText) }
            if let names {
                if names.isEmpty && problem == nil { Text(L("No variables.", "Keine Variablen.")).foregroundStyle(.secondary) }
                let recent = HistoryInsight.recentEnvChanges(names)
                if !recent.isEmpty { Label(L("Changed in the last 7 days: ", "In den letzten 7 Tagen geändert: ") + recent.joined(separator: ", "), systemImage: "clock.badge.exclamationmark").font(.footnote).foregroundStyle(Color.warningText) }
                let d = EnvName.differences(names)
                if !d.productionOnly.isEmpty || !d.previewOnly.isEmpty {
                    Section(L("Differences", "Unterschiede")) {
                        if !d.productionOnly.isEmpty { Text(L("Only in production: ", "Nur in Production: ") + d.productionOnly.joined(separator: ", ")).font(.footnote) }
                        if !d.previewOnly.isEmpty { Text(L("Only in preview: ", "Nur in Preview: ") + d.previewOnly.joined(separator: ", ")).font(.footnote) }
                    }
                }
                Section(L("Names (values are never shown)", "Namen (Werte werden nie gezeigt)")) {
                    ForEach(names) { n in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.name).font(.callout.monospaced())
                            let sub = [n.targets.joined(separator: ", "), n.changed.map { L("changed ", "geändert ") + relative($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            } else if problem == nil { ProgressView() }
        }
        .navigationTitle(L("Variables", "Variablen"))
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if store.demo { names = []; return }
        do {
            switch project.provider {
            case .vercel: names = try await store.vercel().envNames(project)
            case .render: names = try await Render(key: store.token(.render) ?? "").envNames(project)
            }
            problem = nil
        } catch { problem = explain(error) }
    }
}

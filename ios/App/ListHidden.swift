// The list's "Hidden" sheet and the toast with "Undo" (IDEEN-74 ui 61, 101, 126, 335).

import SwiftUI

/// Hidden projects one by one, with the time they come back.
struct HiddenProjectsView: View {
    @ObservedObject var store: PhoneStore
    @State private var hidden = Snooze.active()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rows = store.projects.filter { hidden[$0.key] != nil }
        NavigationStack {
            List {
                ForEach(rows) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.shownName).font(.body.weight(.semibold))
                            if let end = hidden[p.key] {
                                Text(L("Comes back ", "Kommt zurück ") + end.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button(L("Show", "Zeigen")) { Snooze.show(p.key); hidden = Snooze.active() }.buttonStyle(.bordered)
                            .accessibilityLabel(L("Show \(p.shownName)", "\(p.shownName) zeigen"))
                    }
                }
                if rows.isEmpty { Text(L("Nothing is hidden.", "Nichts ist ausgeblendet.")).foregroundStyle(.secondary) }
            }
            .navigationTitle(L("Hidden projects", "Ausgeblendete Projekte"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    Button(L("Show all", "Alle zeigen")) { Snooze.clear(); hidden = [:] }.disabled(rows.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A short message at the bottom of the list with a way back.
struct UndoToast: View {
    let text: String
    let undo: () -> Void
    var body: some View {
        HStack {
            Text(text).font(.subheadline).lineLimit(2)
            Spacer(minLength: 12)
            Button(L("Undo", "Rückgängig"), action: undo).font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal).padding(.bottom, 72)
        .accessibilityElement(children: .combine)
    }
}

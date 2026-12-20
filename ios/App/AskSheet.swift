// Deploy Center for iPhone — A deploy question with more than a dialog can show: every hint and every name in a list
// that scrolls, then one button. The button only hands over: Face ID or the device code still comes before any start.

import SwiftUI

struct AskSheet: View {
    let title: String
    /// The text of the question, one entry per line; lines starting with "Note:" get a warning sign.
    let lines: [String]
    /// The projects, all of them (no "and 7 more").
    let names: [String]
    let confirm: String
    /// false: the question only explains (a lock holds the action back): no button to Face ID.
    let canConfirm: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    init(title: String, lines: [String], names: [String], confirm: String, canConfirm: Bool = true,
         onConfirm: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.title = title; self.lines = lines; self.names = names; self.confirm = confirm; self.canConfirm = canConfirm
        self.onConfirm = onConfirm; self.onCancel = cancel
    }

    var body: some View {
        NavigationStack {
            List {
                if !names.isEmpty {
                    Section(L("Projects (\(names.count))", "Projekte (\(names.count))")) {
                        ForEach(Array(names.enumerated()), id: \.offset) { _, n in Text(n) }
                    }
                }
                Section {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        let note = l.hasPrefix(L("Note: ", "Hinweis: "))
                        Label { Text(l) } icon: {
                            Image(systemName: note ? "exclamationmark.triangle.fill" : "info.circle")
                                .foregroundStyle(note ? Color.warningText : Color.secondary)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen"), action: onCancel) } }
            .safeAreaInset(edge: .bottom) {
                if canConfirm {
                    Button(action: onConfirm) { Text(confirm).frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .padding().background(.bar)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

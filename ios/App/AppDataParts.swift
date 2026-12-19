// Parts of Settings → "Data of this app": the pinned projects page and a label style for the largest text sizes.

import SwiftUI

/// The pinned projects, in their order: swipe to unpin, Edit to reorder (IDEEN-74 ui 1265).
struct PinnedProjectsView: View {
    @ObservedObject var store: PhoneStore
    @State private var keys: [String] = []

    var body: some View {
        List {
            ForEach(keys, id: \.self) { k in
                Text(name(k))
                    .swipeActions {
                        Button(role: .destructive) { unpin(k) } label: { Label(L("Unpin", "Lösen"), systemImage: "pin.slash") }
                    }
            }
            .onMove { from, to in Pins.move(from: from, to: to); changed() }
        }
        .overlay {
            if keys.isEmpty {
                ContentUnavailableView(L("No pinned projects", "Keine angehefteten Projekte"), systemImage: "pin.slash")
            }
        }
        .toolbar { if keys.count > 1 { EditButton() } }
        .navigationTitle(L("Pinned projects", "Angeheftete Projekte"))
        .onAppear { keys = Pins.ordered() }
    }

    /// The name as the list shows it (stand-ins while names are hidden); a project that is gone keeps its key.
    private func name(_ key: String) -> String {
        store.projects.first { $0.key == key }?.shownName ?? (NameMask.on ? NameMask.alias(key) : key)
    }
    private func unpin(_ key: String) {
        Pins.toggle(key)
        changed()
        AccessibilityNotification.Announcement(L("Unpinned", "Gelöst")).post()
    }
    /// The list reads pins again on this note, as after an import.
    private func changed() {
        keys = Pins.ordered()
        NotificationCenter.default.post(name: SettingsFile.imported, object: nil)
    }
}

/// Label and value one under the other at the accessibility sizes, instead of a cut-off number (IDEEN-74 ui 1309).
struct StackedAtLargeSizes: LabeledContentStyle {
    let stacked: Bool
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if stacked {
            VStack(alignment: .leading, spacing: 2) {
                configuration.label
                configuration.content.foregroundStyle(.secondary)
            }
        } else {
            LabeledContent(configuration)
        }
    }
}

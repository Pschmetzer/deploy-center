// Deploy Center for iPhone — "View log" on a failure note: the build log of the newest attempt in a sheet.

import SwiftUI

struct LogFromNote: ViewModifier {
    @ObservedObject var store: PhoneStore

    func body(content: Content) -> some View {
        // Not while the app is locked: a sheet would lie above the cover.
        content.sheet(item: Binding(get: { store.locked ? nil : store.projects.first { $0.key == store.logKey } },
                                    set: { if $0 == nil { store.logKey = nil } })) { p in
            NavigationStack {
                BuildLogView(store: store, project: p, record: nil)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close", "Schließen")) { store.logKey = nil } } }
            }
        }
    }
}

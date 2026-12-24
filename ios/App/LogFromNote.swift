// Deploy Center for iPhone — "View log" on a failure note: the build log of the newest attempt in a sheet.

import SwiftUI

struct LogFromNote: ViewModifier {
    @ObservedObject var store: PhoneStore
    @Environment(\.scenePhase) private var phase
    /// This window, so that with two Stage Manager windows only one opens the log.
    @State private var window = UUID()
    /// The open log survives a restart by the system (state restoration).
    @SceneStorage("logFromNote") private var restoredKey = ""

    private var project: PhoneProject? { store.projects.first { $0.key == store.logKey } }

    func body(content: Content) -> some View {
        // Not while the app is locked: a sheet would lie above the cover. Before the first list a placeholder that loads.
        content.sheet(isPresented: Binding(get: { !store.locked && store.logKey != nil && store.logWindow == window && (project != nil || store.loadedAt == nil) },
                                           set: { if !$0 { close() } })) {
            NavigationStack {
                if let p = project {
                    BuildLogView(store: store, project: p, record: nil)
                        .safeAreaInset(edge: .top) { attempt(p) }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button(L("Close", "Schließen")) { close() } }
                            // From the log straight to the project: rollback or a new deploy are there.
                            ToolbarItem(placement: .primaryAction) {
                                Button(L("Open project", "Projekt öffnen")) { let k = p.key; close(); store.openKey = k }
                            }
                        }
                } else {
                    ProgressView(L("Loading the log …", "Lade Log …"))
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close", "Schließen")) { close() } } }
                }
            }
            // As every sheet: covered while the screen is recorded or mirrored, and in the app switcher.
            .sheetExtras(store)
            .presentationSizing(.page)
            .presentationDetents([.large])
        }
        .onChange(of: store.logKey, initial: true) { _, k in
            guard let k else { return }
            // The window in front takes it; the other one leaves it.
            if store.logWindow == nil && phase == .active { store.logWindow = window }
            if store.logWindow == window { restoredKey = k }
            notFound()
        }
        // Opened from a note while the app was still coming to the front: the window that becomes active takes it.
        .onChange(of: phase) { _, ph in if ph == .active, store.logKey != nil, store.logWindow == nil { store.logWindow = window } }
        // The project of the note is not in the list read: say so instead of showing nothing.
        .onChange(of: store.loadedAt) { _, _ in notFound() }
        .onAppear { if !restoredKey.isEmpty && store.logKey == nil { store.logKey = restoredKey } }
    }

    /// "Newest attempt, 2:05 PM", and a warning when a new build runs: then it is not the failure of the note any more.
    @ViewBuilder private func attempt(_ p: PhoneProject) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(p.shownName).font(.headline)
            if let at = p.latestAt {
                Text(L("Newest attempt, \(at.formatted(.dateTime.hour().minute().locale(appLocale)))", "Neuester Versuch, \(at.formatted(.dateTime.hour().minute().locale(appLocale)))"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if p.building {
                Text(L("A new build runs: this may no longer be the failure from the note.", "Ein neuer Build läuft: das ist womöglich nicht mehr der Fehler aus der Mitteilung."))
                    .font(.footnote).foregroundStyle(Color.warningText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal).padding(.vertical, 6)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }

    private func notFound() {
        guard store.logKey != nil, store.loadedAt != nil, project == nil, store.logWindow == window || store.logWindow == nil else { return }
        close()
        store.say(L("Log not available: project not found.", "Log nicht verfügbar: Projekt nicht gefunden."), error: true)
    }

    private func close() {
        store.logKey = nil; store.logWindow = nil; restoredKey = ""
    }
}

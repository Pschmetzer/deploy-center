// Settings → "Data of this app": what lies on this iPhone, and a way to clear the cached part.

import SwiftUI

struct AppDataView: View {
    @State private var histories = 0
    @State private var projects = 0
    @State private var listAt: Date?
    @State private var pins = 0
    @State private var hidden = 0
    @State private var confirm = false

    var body: some View {
        Form {
            Section {
                LabeledContent(L("Last project list", "Letzte Projektliste"), value: listAt == nil ? L("none", "keine") : "\(projects)")
                if let at = listAt {
                    LabeledContent(L("Read", "Gelesen"), value: at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                }
                LabeledContent(L("Deploy histories", "Deploy-Verläufe"), value: "\(histories)")
            } header: { Text(L("Cache", "Zwischenspeicher")) } footer: {
                Text(L("Names, domains, states and commit titles, so the list reads offline. No log text and no key.",
                       "Namen, Domains, Zustände und Commit-Titel, damit die Liste offline lesbar ist. Kein Log-Text und kein Schlüssel."))
            }
            Section {
                LabeledContent(L("Pinned projects", "Angeheftete Projekte"), value: "\(pins)")
                LabeledContent(L("Hidden until tomorrow", "Bis morgen ausgeblendet"), value: "\(hidden)")
            } header: { Text(L("Your choices", "Deine Auswahl")) } footer: {
                Text(L("Widgets keep a small copy of the state of their own. Keys lie in the keychain: remove them in Settings.",
                       "Widgets haben eine eigene kleine Kopie des Stands. Schlüssel liegen im Schlüsselbund: entfernen in den Einstellungen."))
            }
            Section {
                Button(L("Clear the cache …", "Zwischenspeicher leeren …"), role: .destructive) { confirm = true }
                    .disabled(histories == 0 && listAt == nil)
            }
        }
        .navigationTitle(L("Data of this app", "Daten dieser App"))
        .onAppear(perform: read)
        .confirmationDialog(L("Clear the cache?", "Zwischenspeicher leeren?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("Clear", "Leeren"), role: .destructive) {
                HistoryCache.clear()
                try? FileManager.default.removeItem(at: Background.lastURL)
                read()
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        }
    }

    private func read() {
        let last = Background.loadLast()
        projects = last?.projects.count ?? 0
        listAt = last?.at
        histories = HistoryCache.count
        pins = Pins.all().count
        hidden = Snooze.active().count
    }
}

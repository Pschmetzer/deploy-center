// The note of a project. Pull requests and previews: ListPullsPreviews.swift. The selection sheet: ListSelect.swift. The "Today" card and the build time: ListTodayBuild.swift.

import SwiftUI

/// The person's own note about a project; repeated in the question before a deploy.
struct NoteSection: View {
    let key: String
    @State private var text: String
    init(key: String) { self.key = key; _text = State(initialValue: ProjectNotes.get(key)) }
    var body: some View {
        Section {
            // With "Hide names" on a note could name the project: not shown.
            if NameMask.on {
                Text(L("Hidden while “Hide names” is on.", "Ausgeblendet, solange „Namen ausblenden“ an ist.")).foregroundStyle(.secondary)
            } else {
                TextField(L("e.g. not on Fridays", "z. B. nicht freitags"), text: $text, axis: .vertical)
                    .onChange(of: text) { _, t in ProjectNotes.set(t, for: key) }
            }
        } header: { Text(L("Note", "Notiz")) } footer: {
            Text(L("Stays on this device (and in a settings file you export) and is shown before a deploy.", "Bleibt auf diesem Gerät (und in einer exportierten Einstellungsdatei) und wird vor einem Deploy gezeigt."))
        }
    }
}

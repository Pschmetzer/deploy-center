// The note of a project. Pull requests and previews: ListPullsPreviews.swift. The selection sheet: ListSelect.swift. The "Today" card and the build time: ListTodayBuild.swift.

import SwiftUI

/// The person's own note about a project; repeated in the question before a deploy.
/// Saved half a second after the last key and when the field is left (IDEEN-74 ui 248–260).
/// "Observer" above the list while this iPhone only looks, as the Mac's footer says it.
struct ObserverLine: View {
    @AppStorage(Roles.localKey) private var local = ""
    var body: some View {
        let e = Roles.current(local: Roles.Role(rawValue: local))
        if e.role == .viewer { Label(Roles.header(e), systemImage: "eye").font(.footnote).foregroundStyle(.secondary) }
    }
}

struct NoteSection: View {
    let key: String
    @State private var text: String
    @State private var saved = false
    @State private var editedText: String?
    @FocusState private var focused: Bool
    init(key: String) {
        self.key = key
        _text = State(initialValue: ProjectNotes.get(key))
        _editedText = State(initialValue: ProjectNotes.editedText(key))
    }
    var body: some View {
        // With "Hide names" on a note could name the project: not shown, and only said when there is one.
        if NameMask.on {
            if !ProjectNotes.get(key).isEmpty {
                Section(L("Note", "Notiz")) {
                    Text(L("A note exists; hidden while “Hide names” is on.", "Es gibt eine Notiz; ausgeblendet, solange „Namen ausblenden“ an ist.")).foregroundStyle(.secondary)
                }
            }
        } else {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    TextField(L("e.g. not on Fridays", "z. B. nicht freitags"), text: $text, axis: .vertical)
                        .lineLimit(2...8)
                        .focused($focused)
                        .accessibilityLabel(L("Note", "Notiz"))
                        // iPad keyboard: ⌘Return saves and leaves the field (Return alone is a new line).
                        .onKeyPress(.return, phases: .down) { press in
                            guard press.modifiers.contains(.command) else { return .ignored }
                            save(); focused = false
                            return .handled
                        }
                    if !text.isEmpty {
                        Button { text = ""; save() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L("Delete note", "Notiz löschen"))
                    }
                }
                .toolbar {
                    if focused {
                        ToolbarItemGroup(placement: .keyboard) { Spacer(); Button(L("Done", "Fertig")) { save(); focused = false } }
                    }
                }
            } header: { Text(L("Note", "Notiz")) } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if text.count >= 250 { Text(L("\(min(text.count, ProjectNotes.limit))/300", "\(min(text.count, ProjectNotes.limit))/300")).monospacedDigit() }
                    if saved { Text(L("Saved", "Gespeichert")) } else if let editedText { Text(editedText) }
                    Text(L("e.g. ask Kim first, runs migrations.", "z. B. erst Kim fragen, hat Migrationen."))
                    Text(L("Stays on this device (and in a settings file you export) and is shown before a deploy.", "Bleibt auf diesem Gerät (und in einer exportierten Einstellungsdatei) und wird vor einem Deploy gezeigt."))
                    // Data minimisation (IDEEN-74 J753): the note is for the project, not about people.
                    Text(L("No personal details of others here (customers, health, private matters).", "Hier keine persönlichen Daten anderer eintragen (Kunden, Gesundheit, Privates)."))
                }
            }
            // Written half a second after the last key, not on every one.
            .task(id: text) {
                guard text != ProjectNotes.get(key) else { return }
                saved = false
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                save()
            }
            // The end is seen while typing, not cut off silently at saving.
            .onChange(of: text) { _, t in if t.count > ProjectNotes.limit { text = String(t.prefix(ProjectNotes.limit)) } }
            .onChange(of: focused) { _, now in if !now { save() } }
            .onDisappear { save() }
            // A settings file read while the project is open brings its own notes: shown, not overwritten.
            .onReceive(NotificationCenter.default.publisher(for: SettingsFile.imported)) { _ in
                text = ProjectNotes.get(key); editedText = ProjectNotes.editedText(key); saved = false
            }
        }
    }
    private func save() {
        guard text != ProjectNotes.get(key) else { return }
        ProjectNotes.set(text, for: key)
        editedText = ProjectNotes.editedText(key)
        saved = true
    }
}

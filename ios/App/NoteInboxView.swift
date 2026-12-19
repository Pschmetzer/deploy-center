// Deploy Center for iPhone — The history of what this iPhone reported, with read / unread. Kept on the device only.

import SwiftUI

extension Notification.Name {
    /// The notes' history changed (a new note, read, deleted): open views read it again.
    static let noteInboxChanged = Notification.Name("noteInboxChanged")
}

struct NoteInboxView: View {
    @ObservedObject var store: PhoneStore
    /// Read once, here: no empty list that fills a moment later.
    @State private var box: NoteInbox
    @State private var failuresOnly = false
    @State private var search = ""

    init(store: PhoneStore) {
        self.store = store
        _box = State(initialValue: Self.read(demo: store.demo))
    }

    private static func read(demo: Bool) -> NoteInbox {
        if demo { return DemoData.inbox() }
        var b = NoteInbox.load(); b.prune(); return b
    }

    var body: some View {
        let days = box.byDay(kind: failuresOnly ? "failed" : nil, matching: search)
        List {
            Picker(L("Show", "Anzeigen"), selection: $failuresOnly) {
                Text(L("All", "Alle")).tag(false)
                Text(L("Failures", "Fehler")).tag(true)
            }
            .pickerStyle(.segmented)
            if days.isEmpty { Text(L("Nothing reported yet. Notes are kept for 30 days.", "Noch nichts gemeldet. Mitteilungen bleiben 30 Tage.")).foregroundStyle(.secondary) }
            ForEach(days, id: \.day) { group in
                Section(group.day.formatted(.dateTime.weekday(.wide).day().month().locale(appLocale))) {
                    ForEach(group.entries) { e in
                        Button {
                            box.markRead(e.id); keep()
                            if let k = e.project { store.openKey = k }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    if !e.read { Circle().fill(Color.accentColor).frame(width: 8, height: 8).accessibilityLabel(L("Unread", "Ungelesen")) }
                                    Text(e.text).foregroundStyle(.primary)
                                }
                                Text(e.at.formatted(.dateTime.hour().minute().locale(appLocale))).font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44, alignment: .leading)
                        }
                        .swipeActions { Button(role: .destructive) { box.remove(e.id); keep() } label: { Label(L("Delete", "Löschen"), systemImage: "trash") } }
                        // With a pointer on the iPad: a right click deletes, no swipe needed.
                        .contextMenu { Button(role: .destructive) { box.remove(e.id); keep() } label: { Label(L("Delete", "Löschen"), systemImage: "trash") } }
                    }
                }
            }
            Section {} footer: {
                Text(L("Keeps the last 100 notes for up to 30 days, on this device only.", "Behält die letzten 100 Mitteilungen bis zu 30 Tage, nur auf diesem Gerät."))
            }
        }
        .searchable(text: $search, prompt: L("Search", "Suchen"))
        .navigationTitle(L("Notification history", "Mitteilungsverlauf"))
        .navigationBarTitleDisplayMode(UIDevice.current.userInterfaceIdiom == .phone ? .inline : .automatic)
        .toolbar {
            Menu {
                Button(L("Mark all as read", "Alle als gelesen markieren")) { box.markAllRead(); keep() }.disabled(box.unread == 0)
                // For a review after an incident: what the list shows now, as text.
                ShareLink(item: Self.text(days), preview: SharePreview(L("Notification history", "Mitteilungsverlauf"))) {
                    Label(L("Share as text", "Als Text teilen"), systemImage: "square.and.arrow.up")
                }
                .disabled(days.isEmpty)
                Button(L("Clear history", "Verlauf leeren"), role: .destructive) { box.clear(); keep() }.disabled(box.entries.isEmpty)
            } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel(L("More actions", "Weitere Aktionen"))
                .help(L("More", "Mehr"))
        }
        // ⇧⌘A marks all as read (iPad with a keyboard); a key in a closed menu would not be heard.
        .background {
            Button("") { if box.unread > 0 { box.markAllRead(); keep() } }
                .keyboardShortcut("a", modifiers: [.command, .shift]).opacity(0).accessibilityHidden(true)
        }
        .refreshable { box = Self.read(demo: store.demo) }
        // A note that arrives while the history is open shows at once.
        .onReceive(NotificationCenter.default.publisher(for: .noteInboxChanged)) { _ in box = Self.read(demo: store.demo) }
        .onAppear { if !store.demo { box.save() } }
    }

    /// Saves (not in the demo) and tells the settings' unread number to read again.
    private func keep() {
        guard !store.demo else { return }
        box.save()
        NotificationCenter.default.post(name: .noteInboxChanged, object: nil)
    }

    static func text(_ days: [(day: Date, entries: [NoteInbox.Entry])]) -> String {
        days.map { group in
            group.day.formatted(.dateTime.weekday(.wide).day().month().locale(appLocale)) + "\n"
                + group.entries.map { "\($0.at.formatted(.dateTime.hour().minute().locale(appLocale)))  \($0.text)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

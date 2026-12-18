// Deploy Center for iPhone — The history of what this iPhone reported, with read / unread. Kept on the device only.

import SwiftUI

struct NoteInboxView: View {
    @ObservedObject var store: PhoneStore
    @State private var box = NoteInbox.load()

    var body: some View {
        List {
            if box.entries.isEmpty {
                Text(L("Nothing reported yet.", "Noch nichts gemeldet.")).foregroundStyle(.secondary)
            }
            ForEach(box.entries) { e in
                Button {
                    box.markRead(e.id); box.save()
                    if let k = e.project { store.openKey = k }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            if !e.read { Circle().fill(Color.accentColor).frame(width: 8, height: 8).accessibilityLabel(L("Unread", "Ungelesen")) }
                            Text(e.text).foregroundStyle(.primary)
                        }
                        Text(e.at.formatted(.relative(presentation: .named).locale(appLocale))).font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                .swipeActions { Button(role: .destructive) { box.remove(e.id); box.save() } label: { Label(L("Delete", "Löschen"), systemImage: "trash") } }
            }
        }
        .navigationTitle(L("Notification history", "Mitteilungsverlauf"))
        .toolbar {
            Button(L("Mark all read", "Alle gelesen")) { box.markAllRead(); box.save() }.disabled(box.unread == 0)
        }
        .onAppear { box = NoteInbox.load() }
    }
}

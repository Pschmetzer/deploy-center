// Deploy Center for iPhone — The history of what this iPhone reported, with read / unread. Kept on the device only.

import SwiftUI

struct NoteInboxView: View {
    @ObservedObject var store: PhoneStore
    @State private var box = NoteInbox()
    @State private var failuresOnly = false
    @State private var search = ""

    var body: some View {
        List {
            Picker(L("Show", "Anzeigen"), selection: $failuresOnly) {
                Text(L("All", "Alle")).tag(false)
                Text(L("Failures", "Fehler")).tag(true)
            }
            .pickerStyle(.segmented)
            let days = box.byDay(kind: failuresOnly ? "failed" : nil, matching: search)
            if days.isEmpty { Text(L("Nothing reported yet. Notes are kept for 30 days.", "Noch nichts gemeldet. Mitteilungen bleiben 30 Tage.")).foregroundStyle(.secondary) }
            ForEach(days, id: \.day) { group in
                Section(group.day.formatted(.dateTime.weekday(.wide).day().month().locale(appLocale))) {
                    ForEach(group.entries) { e in
                        Button {
                            box.markRead(e.id); box.save()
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
                        .swipeActions { Button(role: .destructive) { box.remove(e.id); box.save() } label: { Label(L("Delete", "Löschen"), systemImage: "trash") } }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: L("Search", "Suchen"))
        .navigationTitle(L("Notification history", "Mitteilungsverlauf"))
        .toolbar {
            Menu {
                Button(L("Mark all as read", "Alle als gelesen markieren")) { box.markAllRead(); box.save() }.disabled(box.unread == 0)
                Button(L("Clear history", "Verlauf leeren"), role: .destructive) { box.clear(); box.save() }.disabled(box.entries.isEmpty)
            } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel(L("More", "Mehr"))
        }
        .onAppear { if store.demo { box = DemoData.inbox() } else { box = NoteInbox.load(); box.prune(); box.save() } }
    }
}

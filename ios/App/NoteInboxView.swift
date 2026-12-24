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
    @State private var shown = NoteInbox.Shown.all
    @State private var search = ""
    @State private var confirmClear = false
    /// Long notes (a morning summary) show three lines until opened.
    @State private var expanded: Set<String> = []
    /// The last deleted entry and where it stood, for "Undo" for a few seconds.
    @State private var deleted: (entry: NoteInbox.Entry, index: Int)?
    @State private var deletedSerial = 0
    /// A failure note opens the build log right here.
    @State private var logProject: PhoneProject?
    @State private var showLog = false
    @ScaledMetric(relativeTo: .body) private var dot: CGFloat = 8
    @Environment(\.dynamicTypeSize) private var typeSize

    init(store: PhoneStore) {
        self.store = store
        _box = State(initialValue: Self.read(demo: store.demo))
    }

    private static func read(demo: Bool) -> NoteInbox {
        if demo { return DemoData.inbox() }
        var b = NoteInbox.load(); b.prune(); return b
    }

    var body: some View {
        let days = box.byDay(matching: search).compactMap { g -> (day: Date, entries: [NoteInbox.Entry])? in
            let e = g.entries.filter { shown.holds($0.kind) }
            return e.isEmpty ? nil : (g.day, e)
        }
        List {
            ForEach(days, id: \.day) { group in
                Section(header(group.day, count: group.entries.count)) {
                    ForEach(group.entries) { e in row(e) }
                }
            }
            if !days.isEmpty {
                Section {} footer: {
                    Text(L("Keeps the last 100 notes for up to 30 days, on this device only.", "Behält die letzten 100 Mitteilungen bis zu 30 Tage, nur auf diesem Gerät."))
                }
            }
        }
        .overlay {
            if days.isEmpty {
                if !search.isEmpty { ContentUnavailableView.search(text: search) }
                else if shown != .all && !box.entries.isEmpty {
                    ContentUnavailableView(shown == .failures ? L("No failures reported.", "Keine Fehler gemeldet.") : L("No notes of this kind.", "Keine Mitteilungen dieser Art."),
                                           systemImage: "checkmark.circle")
                } else {
                    ContentUnavailableView(L("Nothing reported yet", "Noch nichts gemeldet"), systemImage: "bell",
                                           description: Text(L("Notes this device showed stay here for 30 days.", "Mitteilungen, die dieses Gerät gezeigt hat, bleiben hier 30 Tage.")))
                }
            }
        }
        // The filter stays at the top while the list scrolls.
        .safeAreaInset(edge: .top) {
            filter.padding(.horizontal).padding(.bottom, 6).background(.bar)
        }
        .safeAreaInset(edge: .bottom) {
            if let d = deleted {
                HStack {
                    Text(L("Deleted", "Gelöscht")).font(.callout)
                    Spacer()
                    Button(L("Undo", "Rückgängig")) {
                        box.entries.insert(d.entry, at: min(d.index, box.entries.count)); deleted = nil; keep()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding().background(.bar)
                .task(id: deletedSerial) {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { deleted = nil }
                }
            }
        }
        .navigationDestination(isPresented: $showLog) {
            if let p = logProject { BuildLogView(store: store, project: p, record: nil) }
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
                }.managedShare()
                .disabled(days.isEmpty)
                Button(L("Clear history …", "Verlauf leeren …"), role: .destructive) { confirmClear = true }.disabled(box.entries.isEmpty)
            } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel(L("More actions", "Weitere Aktionen"))
                .help(L("More", "Mehr"))
        }
        .confirmationDialog(L("Clear the whole history?", "Den ganzen Verlauf leeren?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(L("Clear history", "Verlauf leeren"), role: .destructive) { box.clear(); deleted = nil; keep() }
        } message: {
            Text(L("All \(box.entries.count) notes go from this device. Notifications themselves are not affected.",
                   "Alle \(box.entries.count) Mitteilungen werden von diesem Gerät entfernt. Die Mitteilungen selbst bleiben unberührt."))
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

    /// One segment per kind of note with its count; a menu at accessibility sizes, where segments would be cut off.
    @ViewBuilder private var filter: some View {
        let picker = Picker(L("Show", "Anzeigen"), selection: $shown) {
            ForEach(NoteInbox.Shown.allCases, id: \.self) { s in
                Text("\(s.title) (\(box.entries.filter { s.holds($0.kind) }.count))").tag(s)
            }
        }
        if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
    }

    /// "Today · 4", "Yesterday · 2", then "Monday, 14 Dec · 4".
    private func header(_ day: Date, count: Int) -> String {
        let cal = Calendar.current
        let name = cal.isDateInToday(day) ? L("Today", "Heute") : cal.isDateInYesterday(day) ? L("Yesterday", "Gestern")
            : day.formatted(.dateTime.weekday(.wide).day().month().locale(appLocale))
        return "\(name) · \(count)"
    }

    private func symbol(_ kind: String) -> (name: String, color: Color, word: String) {
        switch kind {
        case "failed": ("xmark.circle.fill", .red, L("Failure", "Fehler"))
        case "live", "recovered": ("checkmark.circle.fill", .green, L("Live", "Live"))
        case "waiting", "queued": ("clock", .orange, L("Waiting", "Wartend"))
        default: ("bell", .secondary, L("Note", "Mitteilung"))
        }
    }

    /// Today "12 min ago", older days the time.
    private func time(_ at: Date) -> String {
        Calendar.current.isDateInToday(at) ? at.formatted(Date.RelativeFormatStyle(presentation: .named, unitsStyle: .abbreviated, locale: appLocale))
            : at.formatted(.dateTime.hour().minute().locale(appLocale))
    }

    @ViewBuilder private func row(_ e: NoteInbox.Entry) -> some View {
        let s = symbol(e.kind)
        let long = e.text.count > 160
        VStack(alignment: .leading, spacing: 4) {
            Button { open(e) } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: s.name).foregroundStyle(s.color).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            if !e.read { Circle().fill(Color.accentColor).frame(width: dot, height: dot).accessibilityHidden(true) }
                            // Unread is bold too: seen without the colour and without the small dot.
                            Text(e.text).foregroundStyle(.primary).fontWeight(e.read ? .regular : .semibold)
                                .lineLimit(expanded.contains(e.id) ? nil : 3)
                        }
                        Text(time(e.at)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    // Only a note about a project leads somewhere; the others are marked read.
                    if e.project != nil { Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true) }
                }
                .frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([e.read ? nil : L("Unread", "Ungelesen"), s.word, e.text, time(e.at)].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(e.project == nil ? "" : e.kind == "failed" ? L("Opens the build log", "Öffnet den Build-Log") : L("Opens the project", "Öffnet das Projekt"))
            .accessibilityAddTraits(.isButton)
            if long && !expanded.contains(e.id) {
                Button(L("More", "Mehr")) { expanded.insert(e.id) }.font(.footnote).buttonStyle(.borderless)
            }
        }
        // iPad with a keyboard: ⌫ deletes the row that has the keyboard focus, and never steals from the search field.
        .onKeyPress(.delete) { delete(e); return .handled }
        .swipeActions { Button(role: .destructive) { delete(e) } label: { Label(L("Delete", "Löschen"), systemImage: "trash") } }
        .swipeActions(edge: .leading) {
            Button { toggleRead(e) } label: {
                e.read ? Label(L("Unread", "Ungelesen"), systemImage: "envelope.badge") : Label(L("Read", "Gelesen"), systemImage: "envelope.open")
            }
            .tint(.accentColor)
        }
        .contextMenu {
            Button { toggleRead(e) } label: {
                e.read ? Label(L("Mark as unread", "Als ungelesen markieren"), systemImage: "envelope.badge") : Label(L("Mark as read", "Als gelesen markieren"), systemImage: "envelope.open")
            }
            Button { Clip.copy(e.text, log: true) } label: { Label(L("Copy text", "Text kopieren"), systemImage: "doc.on.doc") }
            if e.project != nil { Button { open(e) } label: { Label(L("Open project", "Projekt öffnen"), systemImage: "arrow.right.circle") } }
            Button(role: .destructive) { delete(e) } label: { Label(L("Delete", "Löschen"), systemImage: "trash") }
        }
        .accessibilityActions {
            Button(e.read ? L("Mark as unread", "Als ungelesen markieren") : L("Mark as read", "Als gelesen markieren")) { toggleRead(e) }
            Button(L("Delete", "Löschen")) { delete(e) }
        }
    }

    /// Marks read; a failure opens its build log here, another note about a project opens the project.
    private func open(_ e: NoteInbox.Entry) {
        box.markRead(e.id); keep()
        guard let k = e.project else { return }
        if e.kind == "failed", let p = store.projects.first(where: { $0.key == k }) { logProject = p; showLog = true }
        else { store.openKey = k }
    }

    private func toggleRead(_ e: NoteInbox.Entry) {
        guard let i = box.entries.firstIndex(where: { $0.id == e.id }) else { return }
        box.entries[i].read.toggle(); keep()
    }

    private func delete(_ e: NoteInbox.Entry) {
        guard let i = box.entries.firstIndex(where: { $0.id == e.id }) else { return }
        deleted = (box.entries[i], i); deletedSerial += 1
        box.remove(e.id); keep()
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

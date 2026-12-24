// Deploy Center — The popover with the latest messages (More > Latest messages).

import SwiftUI
import AppKit

/// The messages as plain text for an incident report: oldest first, one line each with date, time and OK/FAILED.
enum MessagesExport {
    /// "Undo" of "Clear": the cleared lines come back beside what arrived since, newest first.
    static func restored(_ cleared: [Store.Message], into now: [Store.Message]) -> [Store.Message] {
        let here = Set(now.map(\.id))
        return (now + cleared.filter { !here.contains($0.id) }).sorted { $0.date > $1.date }
    }

    /// The list cut into its days, in the order given (newest first).
    static func days(_ messages: [Store.Message], calendar: Calendar = .current) -> [(day: Date, lines: [Store.Message])] {
        var out: [(day: Date, lines: [Store.Message])] = []
        for m in messages {
            let day = calendar.startOfDay(for: m.date)
            if out.last?.day == day { out[out.count - 1].lines.append(m) } else { out.append((day, [m])) }
        }
        return out
    }

    static func text(_ messages: [Store.Message], scrub: (String) -> String = { $0 }, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return messages.sorted { $0.date < $1.date }
            .map { f.string(from: $0.date) + (($0.ok ? "  OK      " : "  FAILED  ")) + scrub($0.text).replacingOccurrences(of: "\n", with: " ") }
            .joined(separator: "\n")
    }
}

struct MessagesPopover: View {
    @ObservedObject var store: Store
    /// The row a message is about, when its build log can be opened.
    let item: (Store.Message) -> Item?
    let openLog: (Item) -> Void
    let close: () -> Void
    /// VoiceOver starts on the heading, the keyboard on the newest message.
    @AccessibilityFocusState private var onHeading: Bool
    @FocusState private var focusedRow: Store.Message.ID?
    /// Only the lines that failed (an incident hunt); the list itself is not touched.
    @State private var onlyFailures = false
    private var shown: [Store.Message] { onlyFailures ? store.messages.filter { !$0.ok } : store.messages }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Latest messages", "Letzte Meldungen")).font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($onHeading)
            Toggle(L("Only failures", "Nur Fehlschläge"), isOn: $onlyFailures).toggleStyle(.checkbox).font(.caption)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if shown.isEmpty { Text(store.messages.isEmpty ? L("No messages yet", "Noch keine Meldungen") : L("No failures among the messages", "Keine Fehlschläge unter den Meldungen")).font(.caption).foregroundStyle(.secondary) }
                    ForEach(MessagesExport.days(shown), id: \.day) { group in
                        Text(Calendar.current.isDateInToday(group.day) ? L("Today", "Heute") : uiDate(group.day))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.lines) { m in
                            row(m).focusable().focused($focusedRow, equals: m.id)
                        }
                    }
                }
            }
            .frame(maxHeight: 360)
            Divider()
            Button(L("Clear", "Leeren")) {
                // No modal: the list comes back with "Undo" while the note shows.
                let old = store.messages, n = old.count
                store.messages.removeAll(); close()
                store.show(Store.Toast(text: L(plural(n, "message", "messages") + " cleared", plural(n, "Meldung", "Meldungen") + " geleert"), ok: true,
                                 undoLabel: L("Undo", "Rückgängig"), undo: { [weak store] in if let store { store.messages = MessagesExport.restored(old, into: store.messages) } }))
            }
            .buttonStyle(.link).font(.caption)
            .disabled(store.messages.isEmpty)
            Button(L("Copy as text", "Als Text kopieren")) {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(MessagesExport.text(store.messages, scrub: { Demo.scrub($0, items: store.allItems) }), forType: .string)
            }
            .buttonStyle(.link).font(.caption)
            .disabled(store.messages.isEmpty)
        }
        .padding(12).frame(width: 460, alignment: .leading)
        .defaultFocus($focusedRow, store.messages.first?.id)
        .onAppear { onHeading = true }
    }

    private func row(_ m: Store.Message) -> some View {
        HStack(alignment: .top, spacing: 6) {
            // Symbol, time and text are one element for VoiceOver; the status as a word, the symbol alone says nothing.
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: m.ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(m.ok ? Color.good : Color.dangerText)
                Text(uiTimeOrDay(m.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(Demo.scrub(m.text, items: store.allItems)).font(.caption).textSelection(.enabled)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((m.ok ? L("Success: ", "Erfolg: ") : L("Error: ", "Fehler: ")) + uiTimeOrDay(m.date) + ", " + Demo.scrub(m.text, items: store.allItems))
            Spacer(minLength: 0)
            // A line about one project opens its build log (failed ones first of all).
            if let i = item(m) {
                Button(L("Log", "Log")) { openLog(i) }
                    .buttonStyle(.link).font(.caption)
                    .accessibilityLabel(L("Open the build log of \(Demo.mask(i.name))", "Build-Log von \(Demo.mask(i.name)) öffnen"))
            } else if let u = m.link.flatMap(URL.init(string:)) {
                Button(L("Open", "Öffnen")) { close(); Notify.follow(u) }.buttonStyle(.link).font(.caption)
            }
        }
    }
}

// Deploy Center — The saved searches as a row of buttons under the header (switched on in the bookmark menu),
// each with its own name, place in the order and a way to remove it.

import SwiftUI
import AppKit

extension SavedSearches {
    static let barKey = "savedSearchBar", namesKey = "savedSearchNames"

    /// One "query<tab>name" per line; a line without a name is dropped.
    static func names(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        for l in raw.split(separator: "\n") {
            let p = l.split(separator: "\t", maxSplits: 1).map(String.init)
            if p.count == 2 { out[p[0]] = p[1] }
        }
        return out
    }
    /// The names with `q` called `name`; an empty name takes it away.
    static func naming(_ q: String, _ name: String, in raw: String) -> String {
        var all = names(raw)
        let n = name.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespaces)
        all[q] = n.isEmpty ? nil : n
        return all.keys.sorted().map { $0 + "\t" + (all[$0] ?? "") }.joined(separator: "\n")
    }
    /// `q` one place earlier (-1) or later (+1); at an end nothing moves.
    static func moving(_ q: String, by step: Int, in raw: String) -> String {
        var list = parse(raw)
        guard let i = list.firstIndex(of: q), list.indices.contains(i + step) else { return raw }
        list.swapAt(i, i + step)
        return list.joined(separator: "\n")
    }
}

struct SavedSearchBar: View {
    @Binding var search: String
    @AppStorage(SavedSearches.barKey) private var shown = false
    @AppStorage("savedSearches") private var raw = ""
    @AppStorage(SavedSearches.namesKey) private var namesRaw = ""

    var body: some View {
        let list = SavedSearches.parse(raw), names = SavedSearches.names(namesRaw)
        if shown && !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(list, id: \.self) { q in
                        Button(names[q] ?? q) { search = search == q ? "" : q }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .tint(search == q ? Color.accentColor : nil)
                            .help(q)
                            .contextMenu {
                                Button(L("Rename …", "Umbenennen …")) { rename(q, names[q] ?? "") }
                                Button(L("Move left", "Nach links")) { raw = SavedSearches.moving(q, by: -1, in: raw) }.disabled(q == list.first)
                                Button(L("Move right", "Nach rechts")) { raw = SavedSearches.moving(q, by: 1, in: raw) }.disabled(q == list.last)
                                Button(L("Remove", "Entfernen"), role: .destructive) { raw = SavedSearches.removing(q, from: raw) }
                            }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
            }
        }
    }

    private func rename(_ q: String, _ old: String) {
        let a = NSAlert()
        a.messageText = L("Name for this search", "Name für diese Suche")
        a.informativeText = q
        let field = NSTextField(string: old)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = field
        a.addButton(withTitle: L("Save", "Speichern"))
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        namesRaw = SavedSearches.naming(q, field.stringValue, in: namesRaw)
    }
}

/// "Still reading … (45 s)" when a list takes longer than usual: a read may run for minutes.
struct SlowReadNote: View {
    @State private var since = Date()
    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { ctx in
            let s = Int(ctx.date.timeIntervalSince(since))
            if s >= 20 { Text(L("Still reading … (\(s) s)", "Liest noch … (\(s) s)")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

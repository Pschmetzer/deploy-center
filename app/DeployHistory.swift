// Deploy Center — The last deploys of one project, from the local journal (`Journal.load`): result, duration, commit.
// Reads only the journal; starts nothing and asks no platform.

import SwiftUI

enum DeployHistory {
    /// The newest entries of one project, newest first. A rollback and a cancelled build are part of the story, so they stay.
    static func entries(_ item: Item, in list: [JournalEntry], limit: Int = 10) -> [JournalEntry] {
        entries(name: item.name, platform: item.platform.cli, in: list, limit: limit)
    }

    static func entries(name: String, platform: String, in list: [JournalEntry], limit: Int = 10) -> [JournalEntry] {
        Array(list.reversed().filter { $0.name == name && $0.platform.lowercased() == platform.lowercased() }.prefix(limit))
    }

    /// The words for how an entry ended; an unknown result (older apps) is shown as written.
    static func resultText(_ result: String) -> String {
        switch result {
        case "live": return L("live", "live")
        case "preview": return L("preview", "Vorschau")
        case "rollback": return L("rollback", "Rollback")
        case "forced": return L("forced", "erzwungen")
        case "failed": return L("failed", "fehlgeschlagen")
        case "skipped": return L("skipped", "übersprungen")
        case "cancelled": return L("cancelled", "abgebrochen")
        default: return result
        }
    }

    /// "live · 2:05 · a1b2c3d": the parts that are known, in this order.
    static func line(_ e: JournalEntry) -> String {
        var parts = [resultText(e.result)]
        if let s = e.seconds, s.isFinite, s >= 0 { parts.append(Journal.duration(s)) }
        if let sha = e.sha, !sha.isEmpty { parts.append(String(sha.prefix(7))) }
        return parts.joined(separator: " · ")
    }
}

/// "Last deploys" in the project details: the last ten, folded away until opened.
struct DeployHistorySection: View {
    let item: Item
    @State private var entries: [JournalEntry] = []
    @State private var open = false

    var body: some View {
        Group {
            if !entries.isEmpty {
                DisclosureGroup(isExpanded: $open) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(entries, id: \.id) { e in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(uiTimeOrDay(e.at)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(DeployHistory.line(e)).font(.caption).textSelection(.enabled)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text(L("Last deploys", "Letzte Deploys")).font(.callout.weight(.medium))
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .alwaysThere()
        .task(id: item.id) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in Task { await load() } }
    }

    private func load() async {
        let it = item
        let list = await Task.detached(priority: .utility) { DeployHistory.entries(it, in: Journal.load(limit: 500)) }.value
        entries = list
    }
}

// Deploy Center — "What is new compared with the last good build": the warning and error lines of this build log
// that the log of the last live deploy does not have. The old deploy's id comes from this Mac's history;
// its log from `deploys logs <p> --id <d>`. Read only.

import SwiftUI

enum LogDiff {
    /// A line without its numbers (times, durations, hashes), so the same message counts as the same.
    static func shape(_ line: String) -> String {
        line.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[0-9a-f]{7,40}|[0-9]+([.:,][0-9]+)*", with: "#", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// New lines that warn or fail, each message once, in the order of the new log.
    static func newWarnings(_ now: [String], since old: [String]) -> [String] {
        var seen = Set(old.map(shape))
        return now.filter { line in
            line.range(of: "warn|error|fail|deprecat", options: [.regularExpression, .caseInsensitive]) != nil && seen.insert(shape(line)).inserted
        }
    }

    /// The deploy id of the newest earlier build of this project that went live.
    static func lastGood(_ item: Item, _ entries: [JournalEntry]) -> String? {
        entries.last { e in
            e.name == item.name && e.platform.lowercased() == item.platform.cli.lowercased() && ["live", "forced"].contains(e.result)
                && !(e.deployId ?? "").isEmpty && e.deployId != item.latestId
        }?.deployId
    }
}

struct LogDiffButton: View {
    let item: Item
    let lines: [String]
    @State private var old: String?
    @State private var result: [String]?
    @State private var failed: String?
    @State private var busy = false
    @State private var open = false

    var body: some View {
        Group {
            if let old {
                Button(L("New since last good", "Neu seit letztem Erfolg")) { compare(old) }
                    .disabled(busy || lines.isEmpty)
                    .help(L("Warnings and errors that the last live build did not have", "Warnungen und Fehler, die der letzte Live-Build nicht hatte"))
                    .popover(isPresented: $open) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                if let failed { Text(failed).font(.caption) }
                                else if let result, result.isEmpty { Text(L("No new warnings or errors.", "Keine neuen Warnungen oder Fehler.")).font(.callout) }
                                else {
                                    ForEach(Array((result ?? []).prefix(100).enumerated()), id: \.offset) { _, l in
                                        Text(LogTools.maskSecrets(Demo.on ? Demo.scrub(l, items: [item]) : l)).font(.caption.monospaced()).textSelection(.enabled)
                                    }
                                }
                            }
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(width: 520, height: 320)
                    }
            }
        }
        .alwaysThere()
        .task(id: item.latestId) {
            // The archives are read off the main thread: a long history would stall the window while the log opens.
            let entries = await Task.detached(priority: .userInitiated) { Journal.load(limit: 3000) }.value
            guard !Task.isCancelled else { return }
            old = LogDiff.lastGood(item, entries)
        }
    }

    private func compare(_ id: String) {
        busy = true; failed = nil
        Task {
            defer { busy = false; open = true }
            do {
                let data = try await Tool.run(["logs", "\(item.platform.cli):\(item.name)", "2000", "--id", id], timeout: 90)
                result = LogDiff.newWarnings(lines, since: String(decoding: data, as: UTF8.self).components(separatedBy: "\n"))
            } catch { failed = Tool.shorten(error.localizedDescription); result = nil }
        }
    }
}

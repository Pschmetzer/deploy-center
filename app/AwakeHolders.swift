// Deploy Center — "Who keeps the Mac awake?": the processes holding a sleep assertion (`pmset -g assertions`), with
// reason and how long. Reads only; nothing is ended.

import SwiftUI

struct AwakeHolder: Equatable, Identifiable {
    let pid: Int
    let name: String
    /// "00:12:34" as pmset writes it.
    let since: String
    let reason: String
    let id: Int

    /// The assertions that keep the Mac or its display from sleeping; "a key was pressed" and the like are left out. Pure.
    static func parse(_ text: String) -> [AwakeHolder] {
        let line = #/pid (\d+)\((.*)\): \[0x[0-9a-fA-F]+\] (\d+:\d\d:\d\d) (PreventUserIdleSystemSleep|PreventSystemSleep|NoIdleSleepAssertion|PreventUserIdleDisplaySleep|NoDisplaySleepAssertion) named: "(.*)"/#
        return text.split(separator: "\n").enumerated().compactMap { n, l in
            guard let m = String(l).firstMatch(of: line), let pid = Int(m.1) else { return nil }
            return AwakeHolder(pid: pid, name: String(m.2), since: String(m.3), reason: String(m.5), id: n)
        }
    }
}

struct AwakeHoldersView: View {
    @State private var holders: [AwakeHolder]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("Who keeps the Mac awake?", "Wer hält den Mac wach?")).font(.callout.weight(.semibold))
            if failed {
                Text(L("Could not read it (pmset).", "Ließ sich nicht lesen (pmset).")).font(.caption).foregroundStyle(.secondary)
            } else if let holders {
                if holders.isEmpty { Text(L("Nothing.", "Nichts.")).font(.caption).foregroundStyle(.secondary) }
                ForEach(holders.prefix(8)) { h in
                    // The reason is the other program's own text (it can name files): not in demo mode.
                    Text(verbatim: "\(h.name) · \(h.since)" + (Demo.on ? "" : " · \(h.reason)")).font(.caption).lineLimit(1).help(Demo.on ? h.name : h.reason)
                }
            } else {
                ProgressView().controlSize(.mini).accessibilityLabel(L("Loading", "Lädt"))
            }
        }
        .task {
            let r = await ClaudeRun.run("/usr/bin/pmset", ["-g", "assertions"], timeout: 15)
            failed = !r.ok
            holders = AwakeHolder.parse(r.out)
        }
    }
}

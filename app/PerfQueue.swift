// Deploy Center — The heavy commands that wait at the gate: their place in the line, since when, why, and about how
// long it still takes. From perf/queue (one file per waiting command, lib/perf.sh) and the history. Read-only: a
// waiting command looks only at its own readings, so nothing here can let one through.

import SwiftUI

struct PerfWaiting: Equatable, Identifiable {
    let place: Int          // 1 = next
    let pid: Int32
    let since: Int
    /// "npm run verify", or nil when the wait itself does not know (the Claude Code hook).
    var command: String? = nil
    var id: Int32 { pid }
    /// Demo mode shows only the program: a script can be named after a project.
    var shownCommand: String {
        guard let c = command else { return L("heavy command", "schwerer Befehl") }
        return Demo.on ? String(c.split(separator: " ").first ?? "") : c
    }
}

enum PerfQueue {
    static var dir: URL { PerfMonitor.fileDir.appendingPathComponent("queue") }
    /// At least this far apart two waiting commands start (perf.json "stagger", 20 s unless set).
    static let stagger = 20

    /// The tickets "<epoch>.<pid>", oldest first. `started`: when the process with this pid started (seconds), nil when
    /// it is gone. One that started after the ticket was drawn is another program that got the pid.
    static func line(_ names: [String], started: (Int32) -> Int?) -> [PerfWaiting] {
        let live = names.sorted().compactMap { n -> (Int, Int32)? in
            let p = n.split(separator: ".")
            guard p.count == 2, let at = Int(p[0]), let pid = Int32(p[1]), let s = started(pid), s <= at + 1 else { return nil }
            return (at, pid)
        }
        return live.enumerated().map { PerfWaiting(place: $0.offset + 1, pid: $0.element.1, since: $0.element.0) }
    }

    /// The command behind `--` in the gate's own command line, at most three words, and none from the first option,
    /// assignment or path on: those can hold a key or a folder name.
    static func command(_ args: String) -> String? {
        guard let r = args.range(of: " -- ") else { return nil }
        let words = args[r.upperBound...].split(separator: " ").prefix { w in !w.hasPrefix("-") && !w.contains("=") && !w.contains("/") }.prefix(3)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// `ps -o pid=,args=` → the command per pid.
    static func commands(_ ps: String) -> [Int32: String] {
        Dictionary(ps.split(separator: "\n").compactMap { l in
            let w = l.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard w.count == 2, let pid = Int32(w[0]), let c = command(String(w[1])) else { return nil }
            return (pid, c)
        }, uniquingKeysWith: { a, _ in a })
    }

    /// About how many seconds until this place may start: how much longer the gate stayed closed on the last day,
    /// of the times it was closed at least as long as now (the median), and the distance between two starts. Nil when
    /// the history has no such time.
    static func estimate(place: Int, _ points: [PerfHistoryPoint], open: Bool) -> Int? {
        let line = (place - 1) * stagger
        if open { return line }
        var past = PerfStats.closed(points)
        guard let last = points.last, let now = past.last, now.to > last.date else { return nil }
        past.removeLast()
        let left = past.map { $0.minutes - now.minutes }.filter { $0 > 0 }.sorted()
        return left.isEmpty ? nil : Int(left[left.count / 2] * 60) + line
    }

    static func wait(_ seconds: Int?) -> String {
        guard let s = seconds else { return L("no estimate: the gate was not closed this long in the last 24 h", "keine Schätzung: So lange war die Bremse in den letzten 24 Std nicht zu") }
        return s < 60 ? L("about a minute or less", "etwa eine Minute oder weniger") : L("about \(s / 60) min", "etwa \(s / 60) min")
    }

    /// How many wait now, without asking what they are.
    static func count() -> Int {
        line((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []) { pid in Tool.startTime(pid).map { Int($0 / 1_000_000) } }.count
    }

    static func read() async -> [PerfWaiting] {
        let dir = Self.dir
        let line = await Task.detached {
            Self.line((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []) { pid in Tool.startTime(pid).map { Int($0 / 1_000_000) } }
        }.value
        guard !line.isEmpty else { return [] }
        let r = await Tool.exec("/bin/ps", ["-o", "pid=,args=", "-p", line.map { String($0.pid) }.joined(separator: ",")], env: ["LC_ALL": "C"], timeout: 8)
        let names = commands(String(decoding: r.out, as: UTF8.self))
        return line.map { var w = $0; w.command = names[w.pid]; return w }
    }
}

/// The agent writes one line a minute; a fresh one without `adm` comes from a script older than this app.
enum PerfAgent {
    static func older(_ points: [PerfHistoryPoint], now: Date = Date()) -> Bool {
        guard let p = points.last, now.timeIntervalSince(p.date) < 300 else { return false }
        return p.adm == nil
    }
    static var warning: String {
        L("The agent that measures is older than this app: gate, sessions and causes are missing from the charts. Update the deploys command, then run deploys perf install --yes.",
          "Der messende Agent ist älter als diese App: Bremse, Sitzungen und Ursachen fehlen in den Diagrammen. Den Befehl deploys aktualisieren, dann deploys perf install --yes ausführen.")
    }
}

/// In the panel and the window: nothing while nobody waits.
struct PerfWaitingList: View {
    @ObservedObject var perf = PerfMonitor.shared
    @State private var line: [PerfWaiting] = []
    @State private var day: [PerfHistoryPoint] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if PerfAgent.older(perf.recent) {
                Label(PerfAgent.warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
            }
            if !line.isEmpty, let s = perf.status {
                Text(L("Waiting checks", "Wartende Checks")).font(.subheadline.weight(.semibold))
                if !s.hold.isEmpty { Text(L("Why: ", "Warum: ") + s.hold.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                ForEach(line) { w in
                    TimelineView(.periodic(from: .now, by: 20)) { t in
                        let waited = PerfPillText.age(minutes: max(0, Int(t.date.timeIntervalSince1970) - w.since) / 60)
                        let left = PerfQueue.wait(PerfQueue.estimate(place: w.place, day, open: s.admit))
                        HStack {
                            Text("\(w.place). \(w.shownCommand)").font(.callout).lineLimit(1)
                            Spacer()
                            Text(L("waiting for \(waited) · \(left)", "wartet seit \(waited) · \(left)"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Text(L("They start in this order. The time is what the last 24 hours suggest, not a promise.",
                       "Sie starten in dieser Reihenfolge. Die Zeit ist aus den letzten 24 Stunden geschätzt, kein Versprechen."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .task(id: perf.status?.time) {
            let l = await PerfQueue.read(), file = PerfHistory.file
            let d = l.isEmpty ? [] : await Task.detached { PerfHistory.read(file, minutes: 1440) }.value
            guard !Task.isCancelled else { return }
            line = l; day = d
        }
    }
}

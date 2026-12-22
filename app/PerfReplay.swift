// Deploy Center — Replay: a history file (perf/history.jsonl, also one from another Mac) shown as if its time were now,
// in the pill, the menu, the panel and the performance window. Only what is shown changes: the app quitter, "Relieve the
// Mac", the polling pace and the notifications keep reading the real figures, and the buttons that stop something are
// hidden meanwhile. Names of processes that are not common tools get demo mode's stand-ins, always.

import AppKit
import SwiftUI

/// What the views draw during a replay.
struct PerfReplayFrame: Equatable {
    let now: Date
    let status: PerfStatus
    /// Every line up to `now`.
    let points: [PerfHistoryPoint]
}

struct PerfReplayFile: Equatable {
    let points: [PerfHistoryPoint]
    /// The most a file may weigh: a day is about 1 MB.
    static let maxBytes = 64 * 1024 * 1024

    /// Nil when it is not a history: fewer than two lines with a time and a level. Lines this app cannot read are
    /// left out, of two with the same time the last one counts.
    init?(_ data: Data) {
        let dec = JSONDecoder()
        let read = data.split(separator: UInt8(ascii: "\n")).compactMap { try? dec.decode(PerfHistoryPoint.self, from: Data($0)) }.filter { $0.lvl != nil }
        let by = Dictionary(read.map { ($0.t, $0) }, uniquingKeysWith: { $1 })
        guard by.count >= 2 else { return nil }
        points = PerfNames.masked(by.values.sorted { $0.t < $1.t }, demo: true)
    }

    /// The figures at line `i`. What the history does not hold (reasons, free disk limits, the cap) stays empty or
    /// comes from `limits` and `cap`, this Mac's own.
    func frame(_ i: Int, limits: PerfStatus.Limits?, cap: Int) -> PerfReplayFrame {
        let p = points[min(max(0, i), points.count - 1)]
        let per = p.lpc ?? 0, one = p.l1 ?? per
        let groups = (p.g ?? []).map { PerfStatus.Group(key: $0.key, label: PerfStats.groupLabel($0.key), count: 0, mb: $0.mb) }
        var s = PerfStatus(time: p.t, level: p.lvl ?? "unknown", reasons: [], admit: p.adm != 0,
                           load: .init(one: one, cores: per > 0 ? max(1, Int((one / per).rounded())) : 1, perCore: per),
                           swap: .init(usedMB: p.swap ?? 0, freeMB: nil, swapoutMBPerMin: p.so),
                           checks: .init(running: p.checks ?? 0, cap: cap), claudeSessions: p.ses ?? 0, groups: groups)
        s.top = (p.top ?? []).map { PerfStatus.Proc(name: $0.name, mb: $0.mb, group: $0.group) }
        s.memory = p.free.map { PerfStatus.Memory(freePct: $0) }
        s.pressure = p.pr.map { PerfStatus.Pressure(level: $0) }
        s.disk = p.disk.map { PerfStatus.Disk(freeGB: $0) }
        s.memoryTight = (p.pr ?? 1) >= 2 || (p.so ?? 0) >= 1
        s.limits = limits
        return PerfReplayFrame(now: p.date, status: s, points: Array(points[0...min(max(0, i), points.count - 1)]))
    }
}

@MainActor
final class PerfReplay: ObservableObject {
    static let shared = PerfReplay()
    @Published private(set) var file: PerfReplayFile?
    @Published private(set) var playing = false
    @Published private(set) var error: String?
    @Published var index = 0 { didSet { if index != oldValue { show() } } }
    private var task: Task<Void, Never>?

    /// Asks for the file and starts at its end, where the most history is behind it.
    func choose() async {
        let p = NSOpenPanel()
        p.canChooseDirectories = false
        p.showsHiddenFiles = true
        p.directoryURL = PerfMonitor.fileDir
        p.message = L("Choose a history file (perf/history.jsonl)", "Eine Verlaufsdatei wählen (perf/history.jsonl)")
        guard p.runModal() == .OK, let url = p.url else { return }
        let loaded = await Task.detached { () -> PerfReplayFile? in
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= PerfReplayFile.maxBytes, let d = try? Data(contentsOf: url) else { return nil }
            return PerfReplayFile(d)
        }.value
        guard let loaded else {
            error = L("Not a performance history: no two lines with a time and a level.", "Kein Leistungsverlauf: keine zwei Zeilen mit Zeit und Stufe.")
            return
        }
        pause(); error = nil; file = loaded
        index = loaded.points.count - 1
        show()
    }

    func end() { pause(); file = nil; index = 0; error = nil; PerfMonitor.shared.show(nil) }

    /// A minute of the file every half second; it stops at the end.
    func play() {
        guard let file, !playing else { return }
        if index >= file.points.count - 1 { index = 0 }
        playing = true
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, let n = self.file?.points.count else { return }
                guard self.index < n - 1 else { self.pause(); return }
                self.index += 1
            }
        }
    }
    func pause() { task?.cancel(); task = nil; playing = false }

    private func show() {
        guard let file else { return }
        let real = PerfMonitor.shared.status
        PerfMonitor.shared.show(file.frame(index, limits: real?.limits, cap: real?.checks.cap ?? 0))
    }
}

/// Over the panel and the window while a replay runs: which time is shown, the slider, and the way out.
struct PerfReplayBar: View {
    @ObservedObject private var replay = PerfReplay.shared
    var body: some View {
        if let f = replay.file {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label(L("Replay, not now: ", "Wiedergabe, nicht jetzt: ") + uiDate(f.points[min(replay.index, f.points.count - 1)].date, time: .shortened), systemImage: "clock.arrow.circlepath")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Button { if replay.playing { replay.pause() } else { replay.play() } } label: { Image(systemName: replay.playing ? "pause.fill" : "play.fill") }
                        .accessibilityLabel(replay.playing ? L("Pause the replay", "Wiedergabe anhalten") : L("Play", "Abspielen"))
                    Button(L("End replay", "Wiedergabe beenden")) { replay.end() }
                }
                .controlSize(.small)
                Slider(value: Binding(get: { Double(replay.index) }, set: { replay.index = Int($0.rounded()) }), in: 0...Double(max(1, f.points.count - 1)))
                    .controlSize(.small)
                    .accessibilityLabel(L("Time in the file", "Zeit in der Datei"))
                    .accessibilityValue(uiTime(f.points[min(replay.index, f.points.count - 1)].date))
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.purple.opacity(0.15)))
        } else if let e = replay.error {
            Text(e).font(.caption).foregroundStyle(Color.warningText)
        }
    }
}

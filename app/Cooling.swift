// Deploy Center — "Does the cooling pad help?": the app logs CPU temperature, fan speed, macOS's thermal state and
// load per core once a minute to perf/thermal.jsonl, together with the switch "Cooling pad on" the person sets by
// hand (a USB pad that only draws power cannot be seen by the Mac). The comparison puts minutes with and without
// the pad side by side at similar load. Read-only; nothing here changes the Mac.

import SwiftUI

/// One minute of perf/thermal.jsonl.
struct CoolingSample: Codable, Equatable {
    let t: Int          // epoch seconds
    let c: Double?      // hottest CPU die sensor, °C
    let fan: Double?    // average fan speed, RPM
    let st: Int         // ProcessInfo.ThermalState raw value: 0 nominal … 3 critical
    let lpc: Double?    // load per core from a fresh perf status
    let pad: Bool       // "Cooling pad on" at that minute
}

enum CoolingLog {
    static let padKey = "coolingPadOn"
    static var padOn: Bool { UserDefaults.standard.bool(forKey: padKey) }

    @MainActor static var file: URL { PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("thermal.jsonl") }

    /// Appends one line; past 12 000 lines (a bit over a week) keeps the last 7 days.
    @MainActor static func append(_ s: CoolingSample, file: URL? = nil) {
        let f = file ?? Self.file
        guard let line = try? JSONEncoder().encode(s) else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: f) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line + Data("\n".utf8))
        } else {
            try? (line + Data("\n".utf8)).write(to: f)
        }
        // The line count is remembered, so a minute's append does not read the whole file (12 000 lines) every time.
        let n = countedLines(f, added: line.count + 1)
        if n > 12_000, let text = try? String(contentsOf: f, encoding: .utf8) {
            let cut = s.t - 7 * 86_400
            let keep = load(text: text).filter { $0.t >= cut }
            let out = keep.compactMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n") + "\n"
            try? out.write(to: f, atomically: true, encoding: .utf8)
            counts[f.path] = (keep.count, fileSize(f))
        }
    }

    private static func fileSize(_ f: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// path -> (lines, file size) after our last append: when the size is not what we left, someone else changed the
    /// file (trimmed, deleted) and the lines are counted again, once.
    @MainActor private static var counts: [String: (lines: Int, size: Int)] = [:]

    /// The lines in the file now, `added` bytes (one line) having just been appended.
    @MainActor static func countedLines(_ f: URL, added: Int) -> Int {
        let size = fileSize(f)
        if let c = counts[f.path], c.size + added == size {
            counts[f.path] = (c.lines + 1, size)
            return c.lines + 1
        }
        let n: Int = (try? Data(contentsOf: f))?.reduce(0) { $1 == 10 ? $0 + 1 : $0 } ?? 0
        counts[f.path] = (n, size)
        return n
    }

    static func load(text: String) -> [CoolingSample] {
        let dec = JSONDecoder()
        return text.split(separator: "\n").compactMap { try? dec.decode(CoolingSample.self, from: Data($0.utf8)) }
    }

    @MainActor static func load() -> [CoolingSample] {
        (try? String(contentsOf: file, encoding: .utf8)).map(load(text:)) ?? []
    }
}

/// The comparison: per load band, the median temperature and fan speed and the share of warm minutes, with and
/// without the pad. Minutes in the first 10 after switching are left out (the case needs time to heat or cool).
enum CoolingCompare {
    struct Side: Equatable { let n: Int; let celsius: Double?; let fan: Double?; let warmShare: Double }
    struct Band: Equatable { let label: String; let with: Side; let without: Side
        var enough: Bool { with.n >= CoolingCompare.minSamples && without.n >= CoolingCompare.minSamples } }

    static let minSamples = 15
    static let settle = 600

    static func bands() -> [(String, ClosedRange<Double>)] {
        [(L("idle (load < 0.5/core)", "ruhig (Last < 0,5/Kern)"), 0...0.5),
         (L("medium (0.5–1.5)", "mittel (0,5–1,5)"), 0.5...1.5),
         (L("heavy (> 1.5)", "voll (> 1,5)"), 1.5...1_000)]
    }

    static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }

    /// The samples that count: with a load figure, and at least `settle` seconds after the last switch.
    static func settled(_ samples: [CoolingSample]) -> [CoolingSample] {
        var out: [CoolingSample] = []
        var lastPad: Bool?, switchedAt: Int?
        for s in samples.sorted(by: { $0.t < $1.t }) {
            if let p = lastPad, p != s.pad { switchedAt = s.t }
            lastPad = s.pad
            if s.lpc != nil, switchedAt.map({ s.t - $0 >= settle }) ?? true { out.append(s) }
        }
        return out
    }

    static func compare(_ samples: [CoolingSample]) -> [Band] {
        let ok = settled(samples)
        return bands().map { label, range in
            let inBand = ok.filter { s in
                guard let l = s.lpc else { return false }
                return range.upperBound >= 1_000 ? l > range.lowerBound : (l >= range.lowerBound && l < range.upperBound)
            }
            func side(_ pad: Bool) -> Side {
                let x = inBand.filter { $0.pad == pad }
                return Side(n: x.count, celsius: median(x.compactMap(\.c)), fan: median(x.compactMap(\.fan)),
                            warmShare: x.isEmpty ? 0 : Double(x.filter { $0.st >= 1 }.count) / Double(x.count))
            }
            return Band(label: label, with: side(true), without: side(false))
        }
    }

    /// One line for a band: the difference, or what is still missing.
    static func summary(_ b: Band) -> String {
        guard b.enough, let cw = b.with.celsius, let co = b.without.celsius else {
            return L("not enough data yet (\(b.with.n) with, \(b.without.n) without, \(minSamples) each needed)",
                     "noch zu wenig Daten (\(b.with.n) mit, \(b.without.n) ohne, je \(minSamples) nötig)")
        }
        var parts = [String(format: "%.0f °C → %.0f °C (%+.1f)", co, cw, cw - co)]
        if let fw = b.with.fan, let fo = b.without.fan {
            parts.append(L("fans", "Lüfter") + String(format: " %.0f → %.0f ", fo, fw) + L("RPM", "U/min"))
        }
        parts.append(L("warm", "warm") + String(format: " %.0f %% → %.0f %%", b.without.warmShare * 100, b.with.warmShare * 100))
        return parts.joined(separator: " · ")
    }
}

/// The card in the performance panel: the switch and the comparison.
struct CoolingCard: View {
    @AppStorage(CoolingLog.padKey) private var padOn = false
    @ObservedObject private var perf = PerfMonitor.shared
    @State private var bands: [CoolingCompare.Band] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Cooling pad", "Kühlpad")).font(.subheadline.weight(.semibold))
                Spacer()
                Toggle(L("Cooling pad on", "Kühlpad an"), isOn: $padOn).toggleStyle(.switch).controlSize(.small)
            }
            if let f = perf.fanRPM {
                Text(L("Fans now: ", "Lüfter jetzt: ") + String(format: "%.0f ", f) + L("RPM", "U/min") + " · " + ThermalSensor.stateText(perf.thermalState))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(bands, id: \.label) { b in
                HStack(alignment: .firstTextBaseline) {
                    Text(b.label).font(.caption.weight(.medium)).frame(width: 150, alignment: .leading)
                    Text(CoolingCompare.summary(b)).font(.caption.monospacedDigit()).foregroundStyle(b.enough ? .primary : .secondary)
                }
            }
            CoolingChartRow()
            Text(L("Without → with pad, medians at similar load. Set the switch whenever you put the Mac on or off the pad; the first 10 minutes after switching are left out. A rough comparison: room temperature, charging and the lid change it too.",
                   "Ohne → mit Pad, Mediane bei ähnlicher Last. Stell den Schalter um, wann immer du den Mac aufs Pad stellst oder runternimmst; die ersten 10 Minuten danach zählen nicht. Ein grober Vergleich: Raumtemperatur, Laden und Deckel ändern ihn auch."))
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // Up to 12 000 lines: read off the main thread, every few minutes, not on every temperature change.
        .task(id: padOn) {
            let file = CoolingLog.file
            while !Task.isCancelled {
                bands = await Task.detached(priority: .utility) {
                    CoolingCompare.compare((try? String(contentsOf: file, encoding: .utf8)).map(CoolingLog.load(text:)) ?? [])
                }.value
                try? await Task.sleep(nanoseconds: 180_000_000_000)
            }
        }
    }
}

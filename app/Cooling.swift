// Deploy Center — "Does the cooling pad help?": the app logs CPU temperature, fan speed, macOS's thermal state and
// load per core once a minute to perf/thermal.jsonl, together with the switch "Cooling pad on" the person sets by
// hand (a USB pad that only draws power cannot be seen by the Mac). The comparison puts minutes with and without
// the pad side by side at similar load. Read-only; nothing here changes the Mac.

import SwiftUI

/// One minute of perf/thermal.jsonl.
struct CoolingSample: Codable, Equatable, Sendable {
    let t: Int          // epoch seconds
    let c: Double?      // hottest CPU die sensor, °C
    let fan: Double?    // average fan speed, RPM
    let st: Int         // ProcessInfo.ThermalState raw value: 0 nominal … 3 critical
    let lpc: Double?    // load per core from a fresh perf status
    let pad: Bool       // "Cooling pad on" at that minute
    /// Marks set by hand (CoolingMarks.swift); nil when not set and in older lines.
    var room: Double? = nil     // room temperature, °C
    var place: String? = nil    // CoolingPlace
}

/// Reads thermal.jsonl once, then only the lines added since: the file has up to 12 000 lines and is looked at every 3 minutes.
final class CoolingReader: @unchecked Sendable {
    private var samples: [CoolingSample] = []
    private var offset: UInt64 = 0
    private var skippedLines = 0
    private let lock = NSLock()

    /// How many lines of the log could not be read, counted while the samples are read (no second pass over the file).
    var skipped: Int { lock.lock(); defer { lock.unlock() }; return skippedLines }

    func read(_ file: URL) -> [CoolingSample] {
        lock.lock(); defer { lock.unlock() }
        guard let h = try? FileHandle(forReadingFrom: file) else { samples = []; offset = 0; skippedLines = 0; return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        // Smaller than before: the file was trimmed or replaced, so it is read from the start.
        if size < offset { samples = []; offset = 0; skippedLines = 0 }
        guard size > offset, (try? h.seek(toOffset: offset)) != nil, let data = try? h.readToEnd(), !data.isEmpty,
              let nl = data.lastIndex(of: 0x0A) else { return samples }
        // Whole lines only: one that is still being written waits for the next look.
        let whole = data[data.startIndex...nl]
        let parsed = CoolingLog.parse(text: String(decoding: whole, as: UTF8.self))
        samples += parsed.samples; skippedLines += parsed.skipped
        offset += UInt64(whole.count)
        return samples
    }
}

enum CoolingLog {
    static let padKey = "coolingPadOn"
    static var padOn: Bool { UserDefaults.standard.bool(forKey: padKey) }

    @MainActor static var file: URL { PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("thermal.jsonl") }

    /// Appends one line; past 12 000 lines (a bit over a week) keeps the last 7 days.
    @MainActor static func append(_ s: CoolingSample, file: URL? = nil) {
        let f = file ?? Self.file
        // The room and the place go into the real log only; a test's file gets the line as it is.
        let s = file == nil ? CoolingMarks.marked(s) : s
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
            // Lines are cut by their time stamp without decoding 12 000 samples.
            let keep = text.split(separator: "\n").filter { lineTime($0).map { $0 >= cut } ?? false }
            let out = keep.joined(separator: "\n") + "\n"
            try? out.write(to: f, atomically: true, encoding: .utf8)
            counts[f.path] = (keep.count, fileSize(f))
        }
    }

    /// The `t` of a line, wherever it stands (JSONEncoder promises no order of the keys), or nil for anything else.
    static func lineTime(_ line: Substring) -> Int? {
        guard line.hasPrefix("{"), let key = line.range(of: "\"t\":") else { return nil }
        return Int(line[key.upperBound...].prefix { $0.isNumber })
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

    /// How many non-empty lines cannot be read (a cut-off line, a newer format): shown as a count, not dropped without a word.
    static func skipped(text: String) -> Int {
        let dec = JSONDecoder()
        return text.split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) && (try? dec.decode(CoolingSample.self, from: Data($0.utf8))) == nil }.count
    }

    /// Samples and the number of unreadable lines in one pass (the card reads a log of up to 24 000 lines once).
    static func parse(text: String) -> (samples: [CoolingSample], skipped: Int) {
        let dec = JSONDecoder()
        var out: [CoolingSample] = [], bad = 0
        for line in text.split(separator: "\n") where !line.allSatisfy(\.isWhitespace) {
            if let s = try? dec.decode(CoolingSample.self, from: Data(line.utf8)) { out.append(s) } else { bad += 1 }
        }
        return (out, bad)
    }

    static func load(text: String) -> [CoolingSample] {
        let dec = JSONDecoder()
        return text.split(separator: "\n").compactMap { try? dec.decode(CoolingSample.self, from: Data($0.utf8)) }
    }

    @MainActor static func skipped() -> Int {
        (try? String(contentsOf: file, encoding: .utf8)).map(skipped(text:)) ?? 0
    }

    @MainActor static func load() -> [CoolingSample] {
        (try? String(contentsOf: file, encoding: .utf8)).map(load(text:)) ?? []
    }
}

/// The comparison: per load band, the median temperature and fan speed and the share of warm minutes, with and
/// without the pad. Minutes in the first 10 after switching are left out (the case needs time to heat or cool).
enum CoolingCompare {
    /// `n` counts the minutes with a temperature: a missing sensor is no minute. `low` and `high` are the quartiles;
    /// `aboveRoom` is known only with enough minutes that have a room temperature.
    struct Side: Equatable { let n: Int; let celsius: Double?; let fan: Double?; let warmShare: Double
        var low: Double? = nil; var high: Double? = nil; var aboveRoom: Double? = nil }
    struct Band: Equatable { let label: String; let with: Side; let without: Side
        var enough: Bool { with.n >= CoolingCompare.minSamples && without.n >= CoolingCompare.minSamples } }

    static let minSamplesKey = "coolingMinSamples"
    static let settleKey = "coolingSettleMinutes"
    /// Minutes needed on each side of a band before it is compared (15 unless chosen in the card).
    static var minSamples: Int {
        let n = UserDefaults.standard.integer(forKey: minSamplesKey)
        return n > 0 ? n : 15
    }
    /// Seconds left out after switching the pad (10 minutes unless chosen in the card).
    static var settle: Int {
        let n = UserDefaults.standard.integer(forKey: settleKey)
        return (n > 0 ? n : 10) * 60
    }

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

    /// The value a share `q` of the way through the sorted values (0.25: a quarter lies below).
    static func quantile(_ v: [Double], _ q: Double) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), at = Double(s.count - 1) * min(1, max(0, q)), i = Int(at)
        return i + 1 < s.count ? s[i] + (s[i + 1] - s[i]) * (at - Double(i)) : s[i]
    }

    /// The samples that count: with a load figure, and at least `settle` seconds after the pad was switched or the Mac
    /// was put somewhere else.
    static func settled(_ samples: [CoolingSample]) -> [CoolingSample] {
        var out: [CoolingSample] = []
        var lastPad: Bool?, lastPlace: String?, switchedAt: Int?
        for s in samples.sorted(by: { $0.t < $1.t }) {
            if let p = lastPad, p != s.pad { switchedAt = s.t }
            lastPad = s.pad
            // The first mark ever only names where the Mac already stood.
            if let old = lastPlace, let new = s.place, old != new { switchedAt = s.t }
            if s.place != nil { lastPlace = s.place }
            if s.lpc != nil, switchedAt.map({ s.t - $0 >= settle }) ?? true { out.append(s) }
        }
        return out
    }

    /// `place`: only the minutes marked with it; nil compares all.
    static func compare(_ samples: [CoolingSample], place: String? = nil) -> [Band] {
        let need = minSamples
        let ok = settled(samples).filter { place == nil || $0.place == place }
        return bands().map { label, range in
            let inBand = ok.filter { s in
                guard let l = s.lpc else { return false }
                return range.upperBound >= 1_000 ? l > range.lowerBound : (l >= range.lowerBound && l < range.upperBound)
            }
            func side(_ pad: Bool) -> Side {
                let x = inBand.filter { $0.pad == pad && $0.c != nil }
                let temps = x.compactMap(\.c)
                let above = x.compactMap { s -> Double? in s.c.flatMap { c in s.room.map { c - $0 } } }
                return Side(n: x.count, celsius: median(temps), fan: median(x.compactMap(\.fan)),
                            warmShare: x.isEmpty ? 0 : Double(x.filter { $0.st >= 1 }.count) / Double(x.count),
                            low: quantile(temps, 0.25), high: quantile(temps, 0.75), aboveRoom: above.count >= need ? median(above) : nil)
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

    /// The minutes behind each side and their spread (the middle half): "with pad 42 min, 61–66 °C · without 80 min,
    /// 70–78 °C". Two spreads that overlap say little, whatever the medians say.
    static func detail(_ b: Band) -> String {
        func side(_ s: Side) -> String {
            guard s.n > 0, let lo = s.low, let hi = s.high else { return "0 min" }
            return "\(s.n) min, " + String(format: "%.0f–%.0f °C", lo, hi)
        }
        var out = L("with pad ", "mit Pad ") + side(b.with) + " · " + L("without ", "ohne ") + side(b.without)
        if b.enough, let w = b.with.aboveRoom, let o = b.without.aboveRoom {
            out += " · " + L("above the room ", "über Raumtemperatur ") + String(format: "%.0f → %.0f °C", o, w)
        }
        return out
    }
}

/// The card in the performance panel: the switch and the comparison.
struct CoolingCard: View {
    @AppStorage(CoolingLog.padKey) private var padOn = false
    @ObservedObject private var perf = PerfMonitor.shared
    @State private var reader = CoolingReader()
    @State private var bands: [CoolingCompare.Band] = []
    @AppStorage(CoolingCompare.minSamplesKey) private var minSamples = 15
    @AppStorage(CoolingCompare.settleKey) private var settleMinutes = 10
    /// When the switch was changed last (epoch seconds; 0 = not known).
    @AppStorage("coolingPadSwitched") private var switched = 0
    /// "The switch is right": no question for a while (epoch seconds).
    @AppStorage("coolingPadConfirmed") private var confirmed = 0
    @AppStorage(CoolingMarks.placeKey) private var place = ""
    @AppStorage("coolingComparePlace") private var onlyPlace = false
    @State private var hint: CoolingPadHint?
    @State private var days: [CoolingDay] = []
    @State private var scatter: [CoolingSample] = []
    @State private var samples: [CoolingSample] = []
    @State private var skipped = 0
    @State private var loaded = false

    /// What one look at the log gives, worked out off the main thread.
    private struct Look: Sendable { let bands: [CoolingCompare.Band]; let hint: CoolingPadHint?; let days: [CoolingDay]; let scatter: [CoolingSample]; let samples: [CoolingSample]; let skipped: Int }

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
            if let h = hint {
                Text(h.text).font(.caption).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(h.looksOn ? L("Switch to \"pad on\"", "Auf „Pad an“ stellen") : L("Switch to \"pad off\"", "Auf „Pad aus“ stellen")) { padOn = h.looksOn }
                    Button(L("The switch is right", "Der Schalter stimmt")) { confirmed = Int(Date().timeIntervalSince1970); hint = nil }
                }
                .controlSize(.small)
            }
            ForEach(bands, id: \.label) { b in
                HStack(alignment: .firstTextBaseline) {
                    Text(b.label).font(.caption.weight(.medium)).frame(width: 150, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(CoolingCompare.summary(b)).font(.caption.monospacedDigit()).foregroundStyle(b.enough ? .primary : .secondary)
                        Text(CoolingCompare.detail(b)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            CoolingMarksRow()
            if !place.isEmpty {
                Toggle(L("Compare only minutes with the Mac standing like this", "Nur Minuten vergleichen, in denen der Mac so steht"), isOn: $onlyPlace)
                    .toggleStyle(.checkbox).font(.caption)
            }
            CoolingChartRow(samples: samples, skipped: skipped)
            if loaded {
                CoolingScatter(points: scatter)
                CoolingHeatView(days: days)
            }
            HStack {
                Picker(L("Leave out after switching", "Nach dem Umschalten auslassen"), selection: $settleMinutes) {
                    ForEach([5, 10, 15, 30], id: \.self) { m in Text(L("\(m) min", "\(m) Min")).tag(m) }
                }
                Picker(L("Minutes needed per side", "Nötige Minuten je Seite"), selection: $minSamples) {
                    ForEach([5, 15, 30, 60], id: \.self) { n in Text("\(n)").tag(n) }
                }
            }
            .controlSize(.small).font(.caption)
            Text(L("Without → with pad, medians at similar load. Set the switch whenever you put the Mac on or off the pad; the first \(settleMinutes) minutes after switching are left out. The range is the middle half of the minutes. A rough comparison: charging changes it too, and so do the room and the place unless you mark them.",
                   "Ohne → mit Pad, Mediane bei ähnlicher Last. Stell den Schalter um, wann immer du den Mac aufs Pad stellst oder runternimmst; die ersten \(settleMinutes) Minuten danach zählen nicht. Der Bereich ist die mittlere Hälfte der Minuten. Ein grober Vergleich: Laden ändert ihn auch, ebenso Raum und Standort, wenn du sie nicht markierst."))
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: padOn) { _, _ in
            switched = Int(Date().timeIntervalSince1970)
            hint = nil
        }
        // Up to 12 000 lines: read off the main thread, every few minutes, not on every temperature change.
        .task(id: "\(padOn) \(settleMinutes) \(minSamples) \(onlyPlace) \(place) \(confirmed)") {
            let file = CoolingLog.file
            while !Task.isCancelled {
                let since = max(switched, confirmed), now = Date(), pad = padOn
                let only = onlyPlace && !place.isEmpty ? place : nil
                let reader = self.reader
                let look = await Task.detached(priority: .utility) { () -> Look in
                    // Only what was appended since the last look (the reader keeps the samples and its place in the file).
                    let samples = reader.read(file)
                    return Look(bands: CoolingCompare.compare(samples, place: only),
                                hint: CoolingPadHint.find(samples, padOn: pad, quietSince: since, now: Int(now.timeIntervalSince1970)),
                                days: CoolingHeat.perDay(samples, now: now), scatter: CoolingExport.scatter(samples),
                                samples: samples, skipped: reader.skipped)
                }.value
                guard !Task.isCancelled else { return }
                bands = look.bands; hint = look.hint; days = look.days; scatter = look.scatter; samples = look.samples; skipped = look.skipped
                loaded = true
                try? await Task.sleep(nanoseconds: 180_000_000_000)
            }
        }
    }
}

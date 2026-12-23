// Deploy Center — the cooling log as a chart and as a CSV (the data is perf/thermal.jsonl, see Cooling.swift).
// Read only: it never changes the log.

import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

enum CoolingExport {
    /// One line per minute: time (ISO 8601, UTC), CPU °C, fan RPM, thermal state 0-3, load per core, pad on 1/0,
    /// room °C (typed in by hand) and the position marks.
    nonisolated static func csv(_ samples: [CoolingSample]) -> String {
        func n(_ v: Double?, _ f: String) -> String { v.map { String(format: f, locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }
        let f = ISO8601DateFormatter()
        let rows = samples.sorted { $0.t < $1.t }.map { s in
            [f.string(from: Date(timeIntervalSince1970: TimeInterval(s.t))), n(s.c, "%.1f"), n(s.fan, "%.0f"), String(s.st), n(s.lpc, "%.2f"), s.pad ? "1" : "0",
             n(s.room, "%.1f"), s.pos ?? ""].joined(separator: ",")
        }
        return (["time,cpu_celsius,fan_rpm,thermal_state,load_per_core,pad_on,room_celsius,position"] + rows).joined(separator: "\n") + "\n"
    }

    /// The samples of the last `hours`, thinned to at most `maxPoints` (every n-th) so a week does not draw 10 000 marks.
    nonisolated static func chartPoints(_ samples: [CoolingSample], hours: Int, now: Date = Date(), maxPoints: Int = 400) -> [CoolingSample] {
        let from = Int(now.timeIntervalSince1970) - hours * 3600
        let recent = samples.filter { $0.t >= from && $0.c != nil }.sorted { $0.t < $1.t }
        guard recent.count > maxPoints else { return recent }
        let step = Int((Double(recent.count) / Double(maxPoints)).rounded(.up))
        return recent.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }
}

/// The line in pieces: it ends where minutes are missing or the pad was switched, so a hole is not drawn over.
struct CoolingPiece: Equatable, Identifiable {
    let piece: Int
    let sample: CoolingSample
    var id: Int { sample.t }

    static func pieces(_ points: [CoolingSample]) -> [CoolingPiece] {
        let runs = PerfStats.runs(points.map { PerfHistoryPoint(t: $0.t, lvl: nil, lpc: $0.c, swap: nil, free: nil, checks: nil, disk: nil) }) { $0.lpc }
        let starts = Set(runs.compactMap { $0.samples.first.map { Int($0.date.timeIntervalSince1970) } })
        var out: [CoolingPiece] = []
        for s in points where s.c != nil {
            let last = out.last
            let new = starts.contains(s.t) || last?.sample.pad != s.pad
            out.append(CoolingPiece(piece: (last?.piece ?? 0) + (new ? 1 : 0), sample: s))
        }
        return out
    }
}

/// What VoiceOver's chart reader (Audio Graphs) gets: the temperature, without and with the pad.
struct CoolingChartDescriptor: AXChartDescriptorRepresentable {
    let points: [CoolingSample]
    func makeChartDescriptor() -> AXChartDescriptor {
        // The index keeps the labels unique: two samples can share a clock time.
        let labels = points.enumerated().map { "\($0.offset + 1). " + uiTime(Date(timeIntervalSince1970: TimeInterval($0.element.t))) }
        let x = AXCategoricalDataAxisDescriptor(title: L("Time", "Zeit"), categoryOrder: labels)
        let temps = points.compactMap(\.c)
        let low = temps.min() ?? 0, high = max(temps.max() ?? 1, low + 1)
        let y = AXNumericDataAxisDescriptor(title: "°C", range: low...high, gridlinePositions: []) { String(format: "%.0f °C", $0) }
        let series = [false, true].map { pad -> AXDataSeriesDescriptor in
            let data = zip(labels, points).filter { $0.1.pad == pad }.map { AXDataPoint(x: $0.0, y: $0.1.c ?? 0) }
            return AXDataSeriesDescriptor(name: pad ? L("with pad", "mit Pad") : L("without pad", "ohne Pad"), isContinuous: false, dataPoints: data)
        }
        return AXChartDescriptor(title: L("CPU temperature, last 24 hours", "CPU-Temperatur, letzte 24 Stunden"),
                                 summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: series)
    }
}

/// Temperature over time, the minutes with the pad drawn in a second colour.
struct CoolingChart: View {
    let samples: [CoolingSample]
    var body: some View {
        let pts = CoolingExport.chartPoints(samples, hours: 24)
        if pts.count >= 2 {
            Chart(CoolingPiece.pieces(pts)) { p in
                let s = p.sample
                LineMark(x: .value(L("Time", "Zeit"), Date(timeIntervalSince1970: TimeInterval(s.t))), y: .value(L("Temperature °C", "Temperatur °C"), s.c ?? 0), series: .value(L("Stretch", "Abschnitt"), p.piece))
                    .foregroundStyle(by: .value(L("Cooling pad", "Kühlpad"), s.pad ? L("with pad", "mit Pad") : L("without pad", "ohne Pad")))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 90)
            .accessibilityLabel(L("CPU temperature, last 24 hours", "CPU-Temperatur, letzte 24 Stunden"))
            .accessibilityValue(pts.last?.c.map { String(format: "%.0f °C", $0) } ?? "")
            .accessibilityChartDescriptor(CoolingChartDescriptor(points: pts))
        }
    }
}

/// The chart and the export button, for the cooling card.
struct CoolingChartRow: View {
    @State private var samples: [CoolingSample] = []
    @State private var error: String?
    @State private var skipped = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoolingChart(samples: samples)
            if skipped > 0 {
                Text(L("\(skipped) line(s) of the log could not be read and are left out.", "\(skipped) Zeile(n) des Logs ließen sich nicht lesen und fehlen hier."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(L("Export CSV …", "CSV exportieren …")) { save() }.buttonStyle(.link).font(.caption).disabled(samples.isEmpty)
                if let error { Text(error).font(.caption).foregroundStyle(Color.warningText) }
            }
        }
        .task { samples = CoolingLog.load(); skipped = CoolingLog.skipped() }
    }
    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "cooling-log.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(CoolingExport.csv(samples).utf8).write(to: url, options: .atomic); error = nil }
        catch { self.error = L("Could not save: \(error.localizedDescription)", "Konnte nicht speichern: \(error.localizedDescription)") }
    }
}

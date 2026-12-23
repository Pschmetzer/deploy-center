// Deploy Center — the cooling log as a chart and as a CSV (the data is perf/thermal.jsonl, see Cooling.swift).
// Read only: it never changes the log.

import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

enum CoolingExport {
    /// One line per minute: time (ISO 8601, UTC), CPU °C, fan RPM, thermal state 0-3, load per core, pad on 1/0, room °C, place. Not measured is empty.
    nonisolated static func csv(_ samples: [CoolingSample]) -> String {
        func n(_ v: Double?, _ f: String) -> String { v.map { String(format: f, locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }
        let f = ISO8601DateFormatter()
        let rows = samples.sorted { $0.t < $1.t }.map { s in
            [f.string(from: Date(timeIntervalSince1970: TimeInterval(s.t))), n(s.c, "%.1f"), n(s.fan, "%.0f"), String(s.st), n(s.lpc, "%.2f"), s.pad ? "1" : "0", n(s.room, "%.1f"), s.place ?? ""].joined(separator: ",")
        }
        return (["time,cpu_celsius,fan_rpm,thermal_state,load_per_core,pad_on,room_celsius,place"] + rows).joined(separator: "\n") + "\n"
    }

    /// The samples of the last `hours`, thinned to at most `maxPoints` (every n-th) so a week does not draw 10 000 marks.
    nonisolated static func chartPoints(_ samples: [CoolingSample], hours: Int, now: Date = Date(), maxPoints: Int = 400) -> [CoolingSample] {
        let from = Int(now.timeIntervalSince1970) - hours * 3600
        let recent = samples.filter { $0.t >= from && $0.c != nil }.sorted { $0.t < $1.t }
        guard recent.count > maxPoints else { return recent }
        let step = Int((Double(recent.count) / Double(maxPoints)).rounded(.up))
        return recent.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }

    /// One stretch of the line: the same pad state, and no hole in between.
    struct Stretch: Equatable, Identifiable { let id: Int; let pad: Bool; let points: [CoolingSample] }
    /// The chart's points as stretches: a line across a sleeping Mac or a missing sensor would show a temperature nobody
    /// measured. A hole is two and a half times the usual distance, five minutes at least.
    nonisolated static func stretches(_ points: [CoolingSample]) -> [Stretch] {
        let gaps = zip(points.dropFirst(), points).map { $0.t - $1.t }.sorted()
        let hole = max(CoolingHeat.hole, gaps.isEmpty ? 0 : gaps[gaps.count / 2] * 5 / 2)
        var out: [[CoolingSample]] = []
        for p in points where p.c != nil {
            if let last = out.last?.last, last.pad == p.pad, p.t - last.t <= hole { out[out.count - 1].append(p) } else { out.append([p]) }
        }
        return out.enumerated().map { Stretch(id: $0.offset, pad: $0.element[0].pad, points: $0.element) }
    }

    /// Minutes with both a temperature and a fan speed, evenly thinned. Fans that stand still are 0 RPM and count; a
    /// missing sensor does not.
    nonisolated static func scatter(_ samples: [CoolingSample], maxPoints: Int = 400) -> [CoolingSample] {
        let both = samples.filter { $0.c != nil && $0.fan != nil }
        guard both.count > maxPoints else { return both }
        let step = Int((Double(both.count) / Double(maxPoints)).rounded(.up))
        return both.enumerated().filter { $0.offset % step == 0 }.map(\.element)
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
            let data = zip(labels, points).filter { $0.1.pad == pad }.compactMap { l, p in p.c.map { AXDataPoint(x: l, y: $0) } }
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
            Chart(CoolingExport.stretches(pts)) { run in
                ForEach(run.points, id: \.t) { s in
                    if let c = s.c {
                        LineMark(x: .value(L("Time", "Zeit"), Date(timeIntervalSince1970: TimeInterval(s.t))), y: .value(L("Temperature °C", "Temperatur °C"), c), series: .value(L("Stretch", "Abschnitt"), run.id))
                            .foregroundStyle(by: .value(L("Cooling pad", "Kühlpad"), run.pad ? L("with pad", "mit Pad") : L("without pad", "ohne Pad")))
                    }
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 90)
            .accessibilityLabel(L("CPU temperature, last 24 hours", "CPU-Temperatur, letzte 24 Stunden"))
            .accessibilityValue(pts.last?.c.map { String(format: "%.0f °C", $0) } ?? "")
            .accessibilityChartDescriptor(CoolingChartDescriptor(points: pts))
        }
    }
}

/// Temperature against fan speed, one dot a minute, with and without the pad: how fast the fans must turn for a
/// temperature. The two sides differ in shape as well as in colour.
struct CoolingScatter: View {
    let points: [CoolingSample]
    var body: some View {
        if points.count >= 2 {
            Text(L("Temperature against fan speed", "Temperatur gegen Lüfterdrehzahl")).font(.caption.weight(.semibold))
            Chart(points, id: \.t) { s in
                if let c = s.c, let fan = s.fan {
                    PointMark(x: .value(L("Fans RPM", "Lüfter U/min"), fan), y: .value(L("Temperature °C", "Temperatur °C"), c))
                        .foregroundStyle(by: .value(L("Cooling pad", "Kühlpad"), Self.side(s.pad)))
                        .symbol(by: .value(L("Cooling pad", "Kühlpad"), Self.side(s.pad)))
                        .symbolSize(14)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(L("Fans, RPM", "Lüfter, U/min")).chartYAxisLabel("°C")
            .frame(height: 130)
            .accessibilityLabel(L("Temperature against fan speed", "Temperatur gegen Lüfterdrehzahl"))
            .accessibilityValue(Self.spoken(points))
        } else {
            Text(L("Temperature against fan speed: no minutes with both sensors yet (a Mac without fans has none).",
                   "Temperatur gegen Lüfterdrehzahl: noch keine Minuten mit beiden Sensoren (ein Mac ohne Lüfter hat keine)."))
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func side(_ pad: Bool) -> String { pad ? L("with pad", "mit Pad") : L("without pad", "ohne Pad") }
    /// The medians of both sides, for VoiceOver.
    static func spoken(_ points: [CoolingSample]) -> String {
        [false, true].compactMap { pad -> String? in
            let p = points.filter { $0.pad == pad }
            guard let c = CoolingCompare.median(p.compactMap(\.c)), let f = CoolingCompare.median(p.compactMap(\.fan)) else { return nil }
            return side(pad) + String(format: ": %.0f °C, %.0f ", c, f) + L("RPM", "U/min")
        }.joined(separator: "; ")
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

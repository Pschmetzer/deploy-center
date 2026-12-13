// Deploy Center — the cooling log as a chart and as a CSV (the data is perf/thermal.jsonl, see Cooling.swift).
// Read only: it never changes the log.

import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

enum CoolingExport {
    /// One line per minute: time (ISO 8601, UTC), CPU °C, fan RPM, thermal state 0-3, load per core, pad on 1/0.
    nonisolated static func csv(_ samples: [CoolingSample]) -> String {
        func n(_ v: Double?, _ f: String) -> String { v.map { String(format: f, locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }
        let f = ISO8601DateFormatter()
        let rows = samples.sorted { $0.t < $1.t }.map { s in
            [f.string(from: Date(timeIntervalSince1970: TimeInterval(s.t))), n(s.c, "%.1f"), n(s.fan, "%.0f"), String(s.st), n(s.lpc, "%.2f"), s.pad ? "1" : "0"].joined(separator: ",")
        }
        return (["time,cpu_celsius,fan_rpm,thermal_state,load_per_core,pad_on"] + rows).joined(separator: "\n") + "\n"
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

/// Temperature over time, the minutes with the pad drawn in a second colour.
struct CoolingChart: View {
    let samples: [CoolingSample]
    var body: some View {
        let pts = CoolingExport.chartPoints(samples, hours: 24)
        if pts.count >= 2 {
            Chart(pts, id: \.t) { s in
                LineMark(x: .value(L("Time", "Zeit"), Date(timeIntervalSince1970: TimeInterval(s.t))), y: .value(L("Temperature °C", "Temperatur °C"), s.c ?? 0), series: .value(L("Cooling pad", "Kühlpad"), s.pad ? L("with pad", "mit Pad") : L("without pad", "ohne Pad")))
                    .foregroundStyle(by: .value(L("Cooling pad", "Kühlpad"), s.pad ? L("with pad", "mit Pad") : L("without pad", "ohne Pad")))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 90)
            .accessibilityLabel(L("CPU temperature, last 24 hours", "CPU-Temperatur, letzte 24 Stunden"))
            .accessibilityValue(pts.last?.c.map { String(format: "%.0f °C", $0) } ?? "")
        }
    }
}

/// The chart and the export button, for the cooling card.
struct CoolingChartRow: View {
    @State private var samples: [CoolingSample] = []
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoolingChart(samples: samples)
            HStack {
                Button(L("Export CSV …", "CSV exportieren …")) { save() }.buttonStyle(.link).font(.caption).disabled(samples.isEmpty)
                if let error { Text(error).font(.caption).foregroundStyle(Color.warningText) }
            }
        }
        .task { samples = CoolingLog.load() }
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

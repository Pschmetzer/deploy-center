// Deploy Center — the parts of the cooling card that CoolingMore.swift works out: the suggestion about the switch, room
// temperature and position, hot minutes per day and the temperature against the fans.

import SwiftUI
import Charts

/// "Is the Mac on the pad now?": a suggestion with two buttons, nothing switches by itself.
struct CoolingHintRow: View {
    let hint: CoolingMore.Hint
    @Binding var padOn: Bool
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(hint == .turnOn
                 ? L("The Mac runs cooler or its fans slower than an hour ago, at the same load. Is it on the pad now?",
                     "Der Mac läuft bei gleicher Last kühler oder mit langsameren Lüftern als vor einer Stunde. Steht er jetzt auf dem Pad?")
                 : L("The Mac runs warmer or its fans faster than an hour ago, at the same load. Is it off the pad now?",
                     "Der Mac läuft bei gleicher Last wärmer oder mit schnelleren Lüftern als vor einer Stunde. Steht er nicht mehr auf dem Pad?"))
                .font(.caption).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(hint == .turnOn ? L("Yes, switch it on", "Ja, einschalten") : L("Yes, switch it off", "Ja, ausschalten")) { padOn = hint == .turnOn }
                Button(L("No", "Nein"), action: dismiss)
            }
            .controlSize(.small)
        }
    }
}

/// Room temperature and position: written into every minute from now on.
struct CoolingMarksRow: View {
    @AppStorage(CoolingRoom.key) private var room = 0.0
    @AppStorage(CoolingRoom.atKey) private var roomAt = 0.0
    @AppStorage(CoolingPosition.key) private var position = ""
    @AppStorage(CoolingPosition.onlyKey) private var onlyPosition = false
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Room temperature", "Raumtemperatur"))
                TextField("°C", text: $text)
                    .textFieldStyle(.roundedBorder).frame(width: 60).onSubmit(save)
                    .accessibilityLabel(L("Room temperature in °C", "Raumtemperatur in °C"))
                Button(L("Set", "Übernehmen"), action: save).disabled(CoolingRoom.parse(text) == nil)
                Text(state).foregroundStyle(.secondary)
            }
            HStack {
                Text(L("Position", "Position"))
                ForEach(CoolingPosition.allCases) { p in
                    Toggle(p.label, isOn: Binding(get: { CoolingPosition.marks(position).contains(p) }, set: { _ in position = CoolingPosition.toggled(position, p) }))
                        .toggleStyle(.checkbox)
                }
            }
            Toggle(L("Compare only minutes in this position (\(CoolingPosition.label(position)))", "Nur Minuten in dieser Position vergleichen (\(CoolingPosition.label(position)))"), isOn: $onlyPosition)
                .toggleStyle(.checkbox)
        }
        .font(.caption).controlSize(.small)
    }

    private var state: String {
        if let v = CoolingRoom.current(room, at: roomAt, now: Date()) {
            let end = uiTime(Date(timeIntervalSince1970: roomAt + CoolingRoom.lasts))
            return L("\(decimal(v)) °C, counts until \(end)", "\(decimal(v)) °C, gilt bis \(end)")
        }
        return roomAt > 0 ? L("older than 12 hours, not logged", "älter als 12 Stunden, wird nicht notiert") : L("not set", "nicht angegeben")
    }

    private func save() {
        guard let v = CoolingRoom.parse(text) else { return }
        room = v
        roomAt = Date().timeIntervalSince1970
        text = ""
    }
}

/// Minutes in "serious" and "critical" per day, as far back as the log goes (about a week).
struct CoolingDaysChart: View {
    let days: [CoolingMore.Day]
    private static var serious: String { L("serious", "ernst") }
    private static var critical: String { L("critical", "kritisch") }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Throttled minutes per day", "Gedrosselte Minuten pro Tag")).font(.caption.weight(.semibold))
            if let last = days.last {
                Text(uiDate(last.day) + ": " + CoolingMore.dayLine(last)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if days.count >= 2 {
                    Chart(days) { d in
                        BarMark(x: .value(L("Day", "Tag"), d.day, unit: .day), y: .value(L("Minutes", "Minuten"), d.serious))
                            .foregroundStyle(by: .value(L("State", "Zustand"), Self.serious))
                        BarMark(x: .value(L("Day", "Tag"), d.day, unit: .day), y: .value(L("Minutes", "Minuten"), d.critical))
                            .foregroundStyle(by: .value(L("State", "Zustand"), Self.critical))
                            .annotation(position: .top) { Text(String(format: "%.0f %%", d.share * 100)).font(.caption2).foregroundStyle(.secondary) }
                    }
                    .chartForegroundStyleScale(domain: [Self.serious, Self.critical], range: [Color.orange, Color.red])
                    .frame(height: 90)
                    .accessibilityLabel(L("Throttled minutes per day", "Gedrosselte Minuten pro Tag"))
                    .accessibilityValue(days.map { uiDate($0.day) + ": " + CoolingMore.dayLine($0) }.joined(separator: ". "))
                    Text(L("The figure above a bar is the share of the measured minutes. A day without a bar and figure was not measured.",
                           "Die Zahl über dem Balken ist der Anteil an den gemessenen Minuten. Ein Tag ohne Balken und Zahl wurde nicht gemessen."))
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(L("not enough data yet", "noch zu wenig Daten")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One dot per minute: how warm the Mac was at which fan speed, with and without the pad.
struct CoolingScatter: View {
    let points: [CoolingSample]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Temperature against fan speed", "Temperatur gegen Lüfterdrehzahl")).font(.caption.weight(.semibold))
            if points.count >= CoolingMore.scatterNeeds {
                Chart(points, id: \.t) { s in
                    if let c = s.c, let fan = s.fan {
                        PointMark(x: .value(L("Fans (RPM)", "Lüfter (U/min)"), fan), y: .value(L("Temperature °C", "Temperatur °C"), c))
                            .foregroundStyle(by: .value(L("Cooling pad", "Kühlpad"), Self.side(s.pad)))
                            .symbol(by: .value(L("Cooling pad", "Kühlpad"), Self.side(s.pad)))
                            .symbolSize(14)
                    }
                }
                .chartXScale(domain: .automatic(includesZero: false))
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxisLabel(L("Fans (RPM)", "Lüfter (U/min)"))
                .chartYAxisLabel("°C")
                .frame(height: 150)
                .accessibilityLabel(L("Temperature against fan speed", "Temperatur gegen Lüfterdrehzahl"))
                .accessibilityValue(spoken)
            } else {
                Text(L("not enough data yet: it needs \(CoolingMore.scatterNeeds) minutes with a temperature and a fan speed, there are \(points.count)",
                       "noch zu wenig Daten: nötig sind \(CoolingMore.scatterNeeds) Minuten mit Temperatur und Lüfterdrehzahl, da sind \(points.count)"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func side(_ pad: Bool) -> String { pad ? L("with pad", "mit Pad") : L("without pad", "ohne Pad") }

    /// The two clouds in words: their middle.
    private var spoken: String {
        [false, true].compactMap { pad -> String? in
            let x = points.filter { $0.pad == pad }
            guard let c = CoolingCompare.median(x.compactMap(\.c)), let f = CoolingCompare.median(x.compactMap(\.fan)) else { return nil }
            return Self.side(pad) + String(format: ": %.0f °C, %.0f ", c, f) + L("RPM", "U/min")
        }.joined(separator: ". ")
    }
}

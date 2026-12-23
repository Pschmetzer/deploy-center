// Deploy Center — What the person tells the cooling log by hand: where the Mac stands and how warm the room is. And the
// question the log asks back: "is the pad switch still right?", from a jump in temperature or fan speed at the same load.
// Marks go into perf/thermal.jsonl with each minute; nothing here changes the Mac or flips the switch on its own.

import SwiftUI

/// Where the Mac stands: a closed lid or a stand changes the temperature as much as a pad does.
enum CoolingPlace: String, CaseIterable, Identifiable {
    case desk, stand, lidClosed, externalDisplay
    var id: String { rawValue }
    var label: String {
        switch self {
        case .desk: return L("On the desk, lid open", "Auf dem Tisch, Deckel offen")
        case .stand: return L("On a stand", "Auf einem Ständer")
        case .lidClosed: return L("Lid closed", "Deckel zu")
        case .externalDisplay: return L("Lid open, external display", "Deckel offen, externer Bildschirm")
        }
    }
}

enum CoolingMarks {
    static let placeKey = "coolingPlace"
    static let roomKey = "coolingRoomCelsius"
    static let roomAtKey = "coolingRoomAt"
    /// A room temperature typed in this morning says little tonight: it counts for 12 hours.
    static let roomHours = 12

    /// "21,5" or "21.5" (also with °C) as a number; nil for anything that is no room.
    static func parseRoom(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: "°C", with: "").replacingOccurrences(of: "°", with: "")
            .replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(t), v >= 5, v <= 45 else { return nil }
        return (v * 10).rounded() / 10
    }

    /// The typed room temperature while it still counts, else nil.
    static func room(_ d: UserDefaults = .standard, now: Int) -> Double? {
        let v = d.double(forKey: roomKey), at = d.integer(forKey: roomAtKey)
        return v > 0 && at > 0 && now - at < roomHours * 3600 ? v : nil
    }

    /// The minute with the marks that hold now.
    static func marked(_ s: CoolingSample, _ d: UserDefaults = .standard) -> CoolingSample {
        var m = s
        m.room = room(d, now: s.t)
        m.place = d.string(forKey: placeKey).flatMap(CoolingPlace.init(rawValue:))?.rawValue
        return m
    }
}

/// The pad switch looks wrong: temperature or fans jumped at the same load, in the direction the pad would explain.
struct CoolingPadHint: Equatable {
    let looksOn: Bool       // the pad seems to be on while the switch is off, or the other way round
    let celsius: Double     // the change of the median temperature
    let fan: Double?        // the change of the median fan speed, RPM

    var text: String {
        let c = String(format: "%+.0f °C", celsius) + (fan.map { String(format: ", %+.0f ", $0) + L("RPM", "U/min") } ?? "")
        return looksOn
            ? L("Much cooler at the same load (\(c)). Is the Mac on the pad now, and the switch forgotten?",
                "Viel kühler bei gleicher Last (\(c)). Steht der Mac jetzt auf dem Pad, und der Schalter ist vergessen?")
            : L("Much warmer at the same load (\(c)). Is the Mac off the pad now, and the switch forgotten?",
                "Viel wärmer bei gleicher Last (\(c)). Steht der Mac nicht mehr auf dem Pad, und der Schalter ist vergessen?")
    }

    static let degrees = 8.0
    static let rpm = 500.0

    /// The last 15 minutes against the hour before. Nothing in the first 75 minutes after `quietSince` (the last switch or
    /// a "the switch is right"): then the older hour would still be the other state.
    static func find(_ samples: [CoolingSample], padOn: Bool, quietSince: Int, now: Int) -> CoolingPadHint? {
        guard now - quietSince >= 75 * 60 else { return nil }
        let new = samples.filter { $0.t > now - 900 && $0.t <= now }
        let old = samples.filter { $0.t > now - 4500 && $0.t <= now - 900 }
        // The place says enough about a jump: a lid that closed is no pad.
        guard Set((new + old).map(\.place)).count == 1 else { return nil }
        let nc = new.compactMap(\.c), oc = old.compactMap(\.c)
        guard nc.count >= 6, oc.count >= 20, let n = CoolingCompare.median(nc), let o = CoolingCompare.median(oc),
              let nl = CoolingCompare.median(new.compactMap(\.lpc)), let ol = CoolingCompare.median(old.compactMap(\.lpc)),
              abs(nl - ol) <= max(0.2, ol * 0.25) else { return nil }
        let d = n - o
        var f: Double?
        if let nf = CoolingCompare.median(new.compactMap(\.fan)), let of = CoolingCompare.median(old.compactMap(\.fan)) { f = nf - of }
        // Fans hide a change of temperature: a big step of the fans counts too, unless the temperature says the opposite.
        let cooler = d <= -degrees || ((f ?? 0) <= -rpm && d <= 2)
        let warmer = d >= degrees || ((f ?? 0) >= rpm && d >= -2)
        if !padOn, cooler, !warmer { return CoolingPadHint(looksOn: true, celsius: d, fan: f) }
        if padOn, warmer, !cooler { return CoolingPadHint(looksOn: false, celsius: d, fan: f) }
        return nil
    }
}

/// The place and the room temperature, in the cooling card.
struct CoolingMarksRow: View {
    @AppStorage(CoolingMarks.placeKey) private var place = ""
    @AppStorage(CoolingMarks.roomKey) private var room = 0.0
    @AppStorage(CoolingMarks.roomAtKey) private var roomAt = 0
    @State private var typed = ""
    @State private var wrong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Picker(L("The Mac stands", "Der Mac steht"), selection: $place) {
                    Text(L("not marked", "nicht markiert")).tag("")
                    ForEach(CoolingPlace.allCases) { p in Text(p.label).tag(p.rawValue) }
                }
                TextField(L("Room °C", "Raum °C"), text: $typed).textFieldStyle(.roundedBorder).frame(width: 80)
                    .accessibilityLabel(L("Room temperature in °C", "Raumtemperatur in °C"))
                    .onSubmit { save() }
                Button(L("Set", "Setzen")) { save() }.disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.small).font(.caption)
            if wrong {
                ErrorText(L("A room has between 5 and 45 °C.", "Ein Raum hat zwischen 5 und 45 °C."))
            } else {
                Text(roomText).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var roomText: String {
        guard room > 0, roomAt > 0 else { return L("Room temperature not entered.", "Raumtemperatur nicht eingetragen.") }
        let at = uiTimeOrDay(Date(timeIntervalSince1970: TimeInterval(roomAt)))
        return Int(Date().timeIntervalSince1970) - roomAt < CoolingMarks.roomHours * 3600
            ? L("Room \(decimal(room)) °C, entered \(at); counts for \(CoolingMarks.roomHours) hours.", "Raum \(decimal(room)) °C, eingetragen \(at); gilt \(CoolingMarks.roomHours) Stunden.")
            : L("Room \(decimal(room)) °C is from \(at) and no longer counts. Enter it again.", "Raum \(decimal(room)) °C ist von \(at) und zählt nicht mehr. Trage sie neu ein.")
    }

    private func save() {
        guard let v = CoolingMarks.parseRoom(typed) else { wrong = true; return }
        room = v; roomAt = Int(Date().timeIntervalSince1970); typed = ""; wrong = false
    }
}

// Deploy Center — more from the cooling log (perf/thermal.jsonl, see Cooling.swift): minutes and spread per side, a
// forgotten switch, the room temperature typed in by hand, hot minutes per day and where the Mac stands. Pure
// functions; the views are in CoolingMoreViews.swift. A value that was not measured is a gap, never 0.

import Foundation

/// Where the Mac stands, as the person marks it. The marks combine; the Mac cannot tell a stand from a desk.
enum CoolingPosition: String, CaseIterable, Identifiable {
    case lid, display, stand
    var id: String { rawValue }

    static let key = "coolingPosition"
    static let onlyKey = "coolingOnlyPosition"

    var label: String {
        switch self {
        case .lid: return L("lid closed", "Deckel zu")
        case .display: return L("external display", "externer Monitor")
        case .stand: return L("on a stand", "auf Ständer")
        }
    }

    /// The marks in "lid+stand"; a word from a newer version is ignored.
    static func marks(_ text: String) -> Set<CoolingPosition> { Set(text.split(separator: "+").compactMap { CoolingPosition(rawValue: String($0)) }) }
    /// Always in the same order, so the same marks are the same text.
    static func text(_ marks: Set<CoolingPosition>) -> String { allCases.filter { marks.contains($0) }.map(\.rawValue).joined(separator: "+") }
    static func toggled(_ text: String, _ p: CoolingPosition) -> String { Self.text(marks(text).symmetricDifference([p])) }
    static func label(_ text: String) -> String {
        let on = allCases.filter { marks(text).contains($0) }
        return on.isEmpty ? L("no mark", "ohne Angabe") : on.map(\.label).joined(separator: ", ")
    }
}

/// The room temperature typed into the card. It counts for twelve hours: nobody's room stays the same for days.
enum CoolingRoom {
    static let key = "coolingRoom"
    static let atKey = "coolingRoomAt"
    static let lasts: TimeInterval = 12 * 3600

    /// "21", "21,5" or "21.5 °C"; nil for anything that is no room temperature.
    static func parse(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "°C", with: "").trimmingCharacters(in: .whitespaces)
        guard let v = Double(t), v >= 5, v <= 45 else { return nil }
        return (v * 10).rounded() / 10
    }

    /// The value while it counts; `at` is 0 when none was typed in yet.
    static func current(_ value: Double, at: Double, now: Date) -> Double? {
        let age = now.timeIntervalSince1970 - at
        return at > 0 && age >= 0 && age < lasts && value >= 5 && value <= 45 ? value : nil
    }
}

enum CoolingMore {
    /// What the card knows and the Mac cannot measure, added to a minute before it is logged.
    static func marked(_ s: CoolingSample, room: Double?, position: String) -> CoolingSample {
        var out = s
        out.room = room
        out.pos = position.isEmpty ? nil : position
        return out
    }

    static func marked(_ s: CoolingSample, defaults d: UserDefaults = .standard, now: Date = Date()) -> CoolingSample {
        marked(s, room: CoolingRoom.current(d.double(forKey: CoolingRoom.key), at: d.double(forKey: CoolingRoom.atKey), now: now),
               position: CoolingPosition.text(CoolingPosition.marks(d.string(forKey: CoolingPosition.key) ?? "")))
    }

    // MARK: Minutes and spread

    /// The middle half of the values (first to third quartile); nil below four values.
    static func spread(_ values: [Double]) -> ClosedRange<Double>? {
        guard values.count >= 4 else { return nil }
        let s = values.sorted()
        func at(_ q: Double) -> Double {
            let x = q * Double(s.count - 1), i = Int(x), rest = x - Double(i)
            return i + 1 < s.count ? s[i] + (s[i + 1] - s[i]) * rest : s[i]
        }
        return at(0.25)...at(0.75)
    }

    /// Both medians lie in the middle half of the other side: the difference may be chance.
    static func withinSpread(_ b: CoolingCompare.Band) -> Bool {
        guard let cw = b.with.celsius, let co = b.without.celsius, let sw = b.with.spread, let so = b.without.spread else { return false }
        return so.contains(cw) && sw.contains(co)
    }

    /// The second line of a band: minutes and spread of each side, and the difference above the room when both sides know it.
    static func detail(_ b: CoolingCompare.Band) -> String {
        func side(_ s: CoolingCompare.Side) -> String {
            L("\(s.n) min", "\(s.n) Min.") + (s.spread.map { String(format: " (%.0f–%.0f °C)", $0.lowerBound, $0.upperBound) } ?? "")
        }
        var parts = [L("without ", "ohne ") + side(b.without), L("with ", "mit ") + side(b.with)]
        guard b.enough else { return parts.joined(separator: " · ") }
        if withinSpread(b) { parts.append(L("the difference is within the spread", "der Unterschied liegt in der Streuung")) }
        if let rw = b.with.aboveRoom, let ro = b.without.aboveRoom {
            parts.append(L("above the room", "über Raumtemperatur") + String(format: " %.0f → %.0f °C", ro, rw))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: A forgotten switch

    enum Hint: Equatable { case turnOn, turnOff }

    /// The Mac got clearly cooler (or its fans slower) at the same load while the switch says "off", or the other way
    /// round: the last ten minutes against the hour before. Only a suggestion, and none when the switch or the position
    /// changed in that time, or when temperature and fans contradict each other (fast fans explain a cooler Mac).
    static func hint(_ samples: [CoolingSample], switched: Int, dismissed: Int, now: Int) -> Hint? {
        let from = now - 4200
        guard switched <= from, now - dismissed > 8 * 3600 else { return nil }
        let window = samples.filter { $0.t > from && $0.t <= now }
        guard let last = window.last, window.allSatisfy({ $0.pad == last.pad && $0.pos == last.pos }) else { return nil }
        let recent = window.filter { $0.t > now - 600 }, before = window.filter { $0.t <= now - 600 }
        func pair(_ v: (CoolingSample) -> Double?) -> (new: Double, old: Double)? {
            let a = recent.compactMap(v), b = before.compactMap(v)
            guard a.count >= 5, b.count >= 20, let new = CoolingCompare.median(a), let old = CoolingCompare.median(b) else { return nil }
            return (new, old)
        }
        guard let load = pair(\.lpc), abs(load.new - load.old) <= 0.3 else { return nil }
        /// -1 cooler or slower, 1 warmer or faster, 0 about the same or not known.
        let heat = pair(\.c).map { p in abs(p.new - p.old) >= 6 ? (p.new < p.old ? -1 : 1) : 0 } ?? 0
        let fans = pair(\.fan).map { p in abs(p.new - p.old) >= max(300, p.old * 0.2) ? (p.new < p.old ? -1 : 1) : 0 } ?? 0
        guard heat * fans >= 0 else { return nil }
        switch heat + fans {
        case ..<0: return last.pad ? nil : .turnOn
        case 1...: return last.pad ? .turnOff : nil
        default: return nil
        }
    }

    // MARK: Hot minutes per day

    /// One day of the log: `measured` minutes, and how many of them macOS called serious or critical.
    struct Day: Equatable, Identifiable {
        let day: Date
        let measured: Int
        let serious: Int
        let critical: Int
        var id: Date { day }
        var share: Double { measured > 0 ? Double(serious + critical) / Double(measured) : 0 }
    }

    /// Oldest first. A day without a line is missing here: not measured is not "0 minutes".
    static func days(_ samples: [CoolingSample], calendar: Calendar = .current) -> [Day] {
        Dictionary(grouping: samples) { calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.t))) }
            .map { day, list in Day(day: day, measured: list.count, serious: list.filter { $0.st == 2 }.count, critical: list.filter { $0.st >= 3 }.count) }
            .sorted { $0.day < $1.day }
    }

    static func dayLine(_ d: Day) -> String {
        let share = String(format: "%.0f %%", d.share * 100)
        return L("\(d.serious) min serious, \(d.critical) min critical: throttled in \(share) of \(d.measured) measured minutes",
                 "\(d.serious) Min. ernst, \(d.critical) Min. kritisch: gedrosselt in \(share) von \(d.measured) gemessenen Minuten")
    }

    // MARK: Temperature against fan speed

    /// Minutes with both sensors, evenly thinned to `most`. A minute without one of them is not a point.
    static func scatter(_ samples: [CoolingSample], most: Int = 400) -> [CoolingSample] {
        let both = samples.filter { $0.c != nil && $0.fan != nil }
        guard both.count > most else { return both }
        let step = Int((Double(both.count) / Double(most)).rounded(.up))
        return both.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }
    /// Fewer points than this say nothing.
    static let scatterNeeds = 20
}

// Deploy Center — "How busy is my Mac?": the answer the Shortcuts action (AppIntents.swift) reads out. Only what the
// guard measured; without a fresh reading there is no answer. The logic is pure and tested (tests/app/mac-busy.swift).

import Foundation

enum MacBusyText {
    static func level(_ l: PerfLevel) -> String {
        switch l {
        case .green: return L("Your Mac has room to spare.", "Dein Mac hat genug Luft.")
        case .yellow: return L("Your Mac is busy.", "Dein Mac ist ausgelastet.")
        case .red: return L("Your Mac is overloaded.", "Dein Mac ist überlastet.")
        }
    }

    /// Short sentences to be heard: the level, the load and where it is heading, what weighs most, swap, the heavy
    /// checks, the heat. A part that is not known or says nothing is left out.
    static func spoken(_ l: PerfLevel, _ s: PerfStatus, recent: [PerfHistoryPoint] = [], waiting: Int = 0, throttled: Bool = false,
                       now: Date = Date(), demo: Bool = Demo.on) -> String {
        var out = [level(l)]
        let load = decimal(s.load.perCore), trend = PerfTrend.of(recent, now: now, least: 0.15) { $0.lpc }
        out.append(L("Load \(load) per core", "Last \(load) pro Kern") + (trend.map { ", " + $0.text } ?? "") + ".")
        if let c = PerfPillText.cause(s, l, demo: demo) { out.append(L("\(c) weighs most.", "Am schwersten wiegt \(c).")) }
        if s.swap.usedMB >= 1024 {
            let gb = PerfText.gb(s.swap.usedMB)
            out.append(L("\(gb) of swap in use.", "\(gb) Swap belegt."))
        }
        var checks: [String] = []
        if s.checks.running > 0 { checks.append(plural(s.checks.running, L("heavy check runs", "schwerer Check läuft"), L("heavy checks run", "schwere Checks laufen"))) }
        if waiting > 0 { checks.append(plural(waiting, L("heavy check waits", "schwerer Check wartet"), L("heavy checks wait", "schwere Checks warten"))) }
        if !checks.isEmpty { out.append(checks.joined(separator: ", ") + ".") }
        if throttled { out.append(L("It runs hot and has slowed down.", "Er ist heiß und drosselt.")) }
        return out.joined(separator: " ")
    }

    /// Why there is no answer, for a Shortcut that stops there.
    static func unknown(_ h: PerfHealth) -> String { h.text + "." + (h.reason.map { " " + $0 } ?? "") }
}

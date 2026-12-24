// Deploy Center — "How busy is my Mac?" as a few sentences to read aloud: the level, what fills it, load, swap,
// temperature and the checks that wait. Only what was measured is said; an old reading is called old. Logic only.

import Foundation

enum MacBusyText {
    /// The answer. `waiting` nil: the line of waiting checks was not read.
    static func spoken(_ s: PerfStatus?, celsius: Double?, waiting: Int?, now: Date = Date(), demo: Bool = Demo.on) -> String {
        let health = PerfHealth.of(s, now: now)
        guard let level = health.known, let s else {
            switch health {
            case .outdated(let m):
                return L("I do not know: the last reading of the Mac's load is \(PerfPillText.age(minutes: m)) old.",
                         "Das weiß ich nicht: Die letzte Messung der Mac-Last ist von vor \(PerfPillText.age(minutes: m)).")
            default: return L("I do not know: there is no reading of the Mac's load yet.", "Das weiß ich nicht: Es gibt noch keine Messung der Mac-Last.")
            }
        }
        var out = [opening(level, cause: PerfPillText.cause(s, level, demo: demo))]
        var figures: [String] = []
        // 0 is the stand-in of a reading without this part, not a measured load.
        if s.load.perCore > 0 { figures.append(L("Load per core \(decimal(s.load.perCore))", "Last pro Kern \(decimal(s.load.perCore))")) }
        if s.swap.usedMB >= 1024 { figures.append(L("\(decimal(Double(s.swap.usedMB) / 1024)) gigabytes of swap", "\(decimal(Double(s.swap.usedMB) / 1024)) Gigabyte Swap")) }
        if let c = celsius { figures.append(L("\(Int(c.rounded())) degrees", "\(Int(c.rounded())) Grad")) }
        if !figures.isEmpty { out.append(figures.joined(separator: ", ") + ".") }
        if s.checks.running > 0 {
            out.append(s.checks.running == 1 ? L("1 heavy check is running.", "1 schwerer Check läuft.")
                                             : L("\(s.checks.running) heavy checks are running.", "\(s.checks.running) schwere Checks laufen."))
        }
        if let n = waiting, n > 0 { out.append(n == 1 ? L("1 check is waiting.", "1 Check wartet.") : L("\(n) checks are waiting.", "\(n) Checks warten.")) }
        // On a green Mac the gate is open anyway: said only when it matters.
        if level != .green || !s.admit { out.append(PerfText.admit(s) + ".") }
        return out.joined(separator: " ")
    }

    private static func opening(_ l: PerfLevel, cause: String?) -> String {
        let why = cause.map { L(", mostly \($0)", ", vor allem \($0)") } ?? ""
        switch l {
        case .green: return L("Your Mac has room to spare.", "Dein Mac hat genug Luft.")
        case .yellow: return L("Your Mac is busy", "Dein Mac ist ausgelastet") + why + "."
        case .red: return L("Your Mac is overloaded", "Dein Mac ist überlastet") + why + "."
        }
    }
}

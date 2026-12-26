// Deploy Center for iPhone — production deploys that went live inside a freeze of deploy-center.json without a break
// glass: "live" and "rollback" entries (previews are free in a freeze) whose time falls inside a freeze (both ends
// included, in the freeze's own zone, default UTC). A top-level freeze holds for every project of the file (every
// project when the file lists none), one under projects.<name> for that project. A "forced" entry of the same project in
// the 6 hours before (or 5 minutes after) is the break glass: listed apart; the deploy it covers is not a breach.
// The same rules as `deploys freeze-breaches` (lib/x-freeze-breaches.sh); both are tested against
// ios/Tests/fixtures/freeze-breaches/cases.json. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum FreezeBreach {
    struct Entry: Equatable {
        var at: String          // ISO 8601, as the journal writes it
        var platform: String?
        var name: String
        var result: String
    }

    struct Hit: Equatable {
        var entry: Entry
        var freeze: String      // "freeze" or "freeze: <reason>"
    }

    struct Report: Equatable {
        var breaches: [Hit]
        var breakGlass: [Hit]
    }

    struct Freeze { var project: String?; var start: Date; var stop: Date; var reason: String }

    enum Problem: Error, Equatable { case unknownZone(String), badFreeze }

    static func freezes(_ file: [String: Any], now: Date = Date(), yearsBack: Int = 1) -> Result<[Freeze], Problem> {
        var out: [Freeze] = []
        func add(_ project: String?, _ raw: Any?) -> Problem? {
            let list: [Any] = (raw as? [Any]) ?? (raw.map { [$0] } ?? [])
            // A holiday entry takes only these keys, the reason as text.
            if list.contains(where: { let f = $0 as? [String: Any] ?? [:]
                return f["holidays"] != nil && (!Set(f.keys).isSubset(of: ["holidays", "reason", "tz"]) || !(f["reason"] == nil || f["reason"] is String)) }) { return .badFreeze }
            // A holiday entry is one span a day, as TeamRules reads it.
            if list.contains(where: { let f = $0 as? [String: Any]; return f?["tz"] != nil && !(f?["tz"] is String) }) { return .badFreeze }
            let spans: [[String: Any]] = list.compactMap { $0 as? [String: Any] }.flatMap { f -> [[String: Any]] in
                guard let spec = f["holidays"] as? String, let days = Holidays.freezeDays(spec, now: now, yearsBack: yearsBack) else { return [f] }
                return days.map { d in ["from": d.date, "to": d.date, "reason": f["reason"] ?? d.name, "tz": f["tz"] ?? "UTC"] }
            }
            for f in spans {
                let tz = f["tz"] as? String ?? "UTC"
                guard let zone = TimeZone(identifier: tz) else { return .unknownZone(tz) }
                guard let s = edge(f["from"] as? String ?? "", end: false, zone: zone),
                      let u = edge(f["to"] as? String ?? "", end: true, zone: zone) else { return .badFreeze }
                let reason = f["reason"].map { String(String(describing: $0).map { $0.isASCII && $0.asciiValue! < 0x20 ? " " : $0 }.prefix(80)) } ?? ""
                out.append(Freeze(project: project, start: s, stop: u, reason: reason))
            }
            return nil
        }
        if let p = add(nil, file["freeze"]) { return .failure(p) }
        for (name, v) in (file["projects"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            if let p = add(name, (v as? [String: Any])?["freeze"]) { return .failure(p) }
        }
        return .success(out)
    }

    static func report(file: [String: Any], entries: [Entry], now: Date, days: Int) -> Result<Report, Problem> {
        let fz: [Freeze]
        switch freezes(file, now: now, yearsBack: days / 365 + 2) { case .success(let x): fz = x; case .failure(let p): return .failure(p) }
        let names = Set((file["projects"] as? [String: Any] ?? [:]).keys)
        let since = now.addingTimeInterval(-Double(days) * 86400)
        let timed = entries.compactMap { e in date(e.at).map { (e, $0) } }.filter { $0.1 >= since && $0.1 <= now }
        var r = Report(breaches: [], breakGlass: [])
        for (e, t) in timed where ["live", "rollback", "forced"].contains(e.result) {
            guard let f = fz.first(where: { ($0.project == e.name || ($0.project == nil && (names.isEmpty || names.contains(e.name))))
                                            && $0.start <= t && t < $0.stop }) else { continue }
            let hit = Hit(entry: e, freeze: f.reason.isEmpty ? "freeze" : "freeze: \(f.reason)")
            if e.result == "forced" { r.breakGlass.append(hit); continue }
            let covered = timed.contains { $0.0.result == "forced" && $0.0.name == e.name
                && $0.1 >= t.addingTimeInterval(-21600) && $0.1 <= t.addingTimeInterval(300) }
            if !covered { r.breaches.append(hit) }
        }
        return .success(r)
    }

    /// One line for the screen.
    static func summary(_ r: Report, days: Int) -> String {
        r.breaches.isEmpty
            ? L("No deploy inside a freeze in the last \(days) days.", "Kein Deploy in einem Freeze in den letzten \(days) Tagen.")
            : L("\(r.breaches.count) deploys inside a freeze in the last \(days) days, without --force.",
                "\(r.breaches.count) Deploys in einem Freeze in den letzten \(days) Tagen, ohne --force.")
    }

    /// "2026-12-22T10:00:00Z", also with fractions of a second (cut, as on the Mac).
    static func date(_ s: String) -> Date? {
        var v = s
        if let dot = v.firstIndex(of: "."), let z = v[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) { v.removeSubrange(dot..<z) }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: v)
    }

    /// The start (end: false) or the first moment after the end (end: true) of a freeze bound: a date alone is its whole
    /// day, a date with HH:MM that whole minute.
    static func edge(_ s: String, end: Bool, zone: TimeZone) -> Date? {
        let v = String(s.replacingOccurrences(of: "T", with: " ").prefix(16))
        let d = v.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard d.count == 3, v.count == 10 || v.count == 16 else { return nil }
        var h = 0, m = 0
        if v.count == 16 {
            let p = v.suffix(5).split(separator: ":").compactMap { Int($0) }
            guard p.count == 2, (0...23).contains(p[0]), (0...59).contains(p[1]) else { return nil }
            h = p[0]; m = p[1]
        }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        guard let base = cal.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: h, minute: m)) else { return nil }
        if !end { return base }
        return v.count == 10 ? cal.date(byAdding: .day, value: 1, to: base) : base.addingTimeInterval(60)
    }
}

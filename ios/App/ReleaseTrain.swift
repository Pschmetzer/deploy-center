// Deploy Center for iPhone — the release train of a team: "releaseTrain" in deploy-center.json (docs/TEAM.md) names
// fixed days and one time in one time zone, and the projects that ride along. This says when the next trains leave;
// a departure inside a top-level freeze of the same file (both ends included, in the freeze's own zone, default UTC)
// is skipped, with the reason. It only shows: a train leaves when someone deploys its projects, never on its own.
// The same rules as `deploys release-train` (lib/x-release-train.sh); both are tested against
// ios/Tests/fixtures/release-train/cases.json. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum ReleaseTrain {
    static let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]   // Calendar weekday 1 … 7

    struct Train: Equatable {
        var days: [String]
        var at: String
        var tz: String
        var projects: [String]
    }

    struct Departure: Equatable {
        var date: String        // YYYY-MM-DD in the train's zone
        var day: String         // mon … sun
        var epoch: Int
        var skipped: String?    // "freeze" or "freeze: <reason>"
    }

    enum Problem: Error, Equatable { case noTrain, badTrain, unknownZone(String), badFreeze }

    /// The train of a parsed deploy-center.json, or why there is none.
    static func train(_ file: [String: Any]) -> Result<Train, Problem> {
        guard let t = file["releaseTrain"] as? [String: Any] else { return .failure(.noTrain) }
        guard let days = t["days"] as? [String], !days.isEmpty, days.allSatisfy({ dayNames.contains($0) }),
              let at = t["at"] as? String, minutes(at) != nil else { return .failure(.badTrain) }
        let tz = t["tz"] as? String ?? "UTC"
        guard TimeZone(identifier: tz) != nil else { return .failure(.unknownZone(tz)) }
        let projects: [String]
        if let p = t["projects"] as? [String] { projects = p.sorted() } else {
            let ignored = Set(file["ignored"] as? [String] ?? [])
            let all = file["projects"] as? [String: Any] ?? [:]
            projects = all.filter { ($0.value as? [String: Any])?["ignored"] as? Bool != true && !ignored.contains($0.key) }.keys.sorted()
        }
        return .success(Train(days: days, at: at, tz: tz, projects: projects))
    }

    /// The next `count` departures after `now` (at most 92 days ahead), each marked when a freeze closes it.
    static func departures(_ file: [String: Any], now: Date, count: Int) -> Result<[Departure], Problem> {
        let t: Train
        switch train(file) { case .success(let x): t = x; case .failure(let p): return .failure(p) }
        guard let zone = TimeZone(identifier: t.tz), let m = minutes(t.at) else { return .failure(.badTrain) }
        var freezes: [(start: Date, stop: Date, reason: String)] = []
        let raw: [Any] = (file["freeze"] as? [Any]) ?? (file["freeze"].map { [$0] } ?? [])
        for case let f as [String: Any] in raw {
            let ftz = f["tz"] as? String ?? "UTC"
            guard let fz = TimeZone(identifier: ftz) else { return .failure(.unknownZone(ftz)) }
            guard let s = edge(f["from"] as? String ?? "1970-01-02", end: false, zone: fz),
                  let u = edge(f["to"] as? String ?? "9999-12-30", end: true, zone: fz) else { return .failure(.badFreeze) }
            let reason = String(String(describing: f["reason"] ?? "").map { $0.isASCII && $0.asciiValue! < 0x20 ? " " : $0 }.prefix(80))
            freezes.append((s, u, f["reason"] == nil ? "" : reason))
        }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let today = cal.dateComponents([.year, .month, .day], from: now)
        guard let start = cal.date(from: DateComponents(year: today.year, month: today.month, day: today.day, hour: 12)) else { return .failure(.badTrain) }
        var out: [Departure] = []
        var i = 0
        while out.count < count && i <= 92 {
            defer { i += 1 }
            guard let noon = cal.date(byAdding: .day, value: i, to: start) else { continue }
            let c = cal.dateComponents([.year, .month, .day, .weekday], from: noon)
            let day = dayNames[(c.weekday ?? 1) - 1]
            guard t.days.contains(day),
                  let when = cal.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: m / 60, minute: m % 60)) else { continue }
            // A time the clock skips (the hour the clocks go forward) does not exist: no departure, as on the Mac.
            let back = cal.dateComponents([.hour, .minute], from: when)
            guard (back.hour ?? -1) * 60 + (back.minute ?? -1) == m, when > now else { continue }
            let hit = freezes.first { $0.start <= when && when < $0.stop }
            let date = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            out.append(Departure(date: date, day: day, epoch: Int(when.timeIntervalSince1970),
                                 skipped: hit.map { $0.reason.isEmpty ? "freeze" : "freeze: \($0.reason)" }))
        }
        return .success(out)
    }

    /// One line for the screen: "Next release train: wed 2026-12-23 14:00 Europe/Berlin, 3 projects".
    static func summary(_ t: Train, _ next: Departure?) -> String {
        guard let n = next else { return L("No release train in the next 92 days.", "Kein Release-Zug in den nächsten 92 Tagen.") }
        return L("Next release train: \(n.day) \(n.date) \(t.at) \(t.tz), \(t.projects.count) projects",
                 "Nächster Release-Zug: \(n.day) \(n.date) \(t.at) \(t.tz), \(t.projects.count) Projekte")
    }

    static func minutes(_ hm: String) -> Int? {
        let p = hm.split(separator: ":")
        guard hm.count == 5, p.count == 2, let h = Int(p[0]), let mi = Int(p[1]), (0...23).contains(h), (0...59).contains(mi) else { return nil }
        return h * 60 + mi
    }

    /// The start (end: false) or the first moment after the end (end: true) of a freeze bound: a date alone is its whole
    /// day, a date with HH:MM that whole minute.
    static func edge(_ s: String, end: Bool, zone: TimeZone) -> Date? {
        let v = String(s.replacingOccurrences(of: "T", with: " ").prefix(16))
        let d = v.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard d.count == 3 else { return nil }
        var hm = 0
        if v.count == 16 { guard let x = minutes(String(v.suffix(5))) else { return nil }; hm = x } else if v.count != 10 { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        guard let base = cal.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: hm / 60, minute: hm % 60)) else { return nil }
        if !end { return base }
        return v.count == 10 ? cal.date(byAdding: .day, value: 1, to: base) : base.addingTimeInterval(60)
    }
}

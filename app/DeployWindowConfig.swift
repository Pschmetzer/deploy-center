// Deploy Center — The deploy window rules (~/.config/deploys/window.json), edited in the app.

import Foundation

/// ~/.config/deploys/window.json, the rules `deploys window` reads (docs/SAFE-DEPLOY.md), for
/// editing in the app. Keys the app does not know stay as they are when it is saved.
struct DeployWindowConfig: Equatable {
    struct Rule: Equatable, Identifiable {
        var id = UUID()
        /// "mon" … "sun"; empty is every day.
        var days: [String] = []
        /// "2026-12-24"; empty is any date.
        var dates: [String] = []
        /// "15:00"; nil is 00:00 (from) or 24:00 (to). A "from" after "to" runs over midnight.
        var from: String? = nil
        var to: String? = nil
        var reason: String? = nil
        /// Keys of the rule this app does not know (projects, tz …), written back unchanged (IDEEN-11 177).
        var extra: [String: Any] = [:]
        /// The same time block, whatever the reason text says.
        func sameBlock(_ o: Rule) -> Bool {
            days == o.days && dates == o.dates && from == o.from && to == o.to && NSDictionary(dictionary: extra).isEqual(to: o.extra)
        }
        static func == (a: Rule, b: Rule) -> Bool {
            a.days == b.days && a.dates == b.dates && a.from == b.from && a.to == b.to && a.reason == b.reason
                && NSDictionary(dictionary: a.extra).isEqual(to: b.extra)
        }
    }
    var deny: [Rule] = []
    /// The file's "tz" for all rules, as `deploys window` reads it; nil is this Mac's zone. Settings writes it on its own
    /// (`DeployWindowSettings.zoned`) and saving the rules keeps it, so it is no part of comparing two sets of rules.
    var zone: String? = nil

    static func == (a: DeployWindowConfig, b: DeployWindowConfig) -> Bool { a.deny == b.deny }

    static var url: URL {
        QuitApps.configDir.appendingPathComponent("window.json")
    }
    /// The file exists but is not a JSON object (a typo by hand): the app does not write over it.
    static func unreadable(_ data: Data?) -> Bool {
        guard let data, !data.isEmpty else { return false }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) == nil
    }
    static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    private static let dayNames: [String: String] = [
        "montag": "mon", "dienstag": "tue", "mittwoch": "wed", "donnerstag": "thu", "freitag": "fri", "samstag": "sat", "sonntag": "sun",
        "monday": "mon", "tuesday": "tue", "wednesday": "wed", "thursday": "thu", "friday": "fri", "saturday": "sat", "sunday": "sun"]
    /// "Dienstag", "Tuesday" and "tue" are all "tue"; anything else is cut to three letters so the check can report it.
    static func dayCode(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        return dayNames[t] ?? String(t.prefix(3))
    }

    /// "9:00" becomes "09:00"; anything else stays as typed.
    static func padded(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.count == 4 && t.dropFirst().first == ":" ? "0" + t : t
    }
    /// The times as they are written into the file.
    var normalized: DeployWindowConfig {
        var c = self
        for i in c.deny.indices { c.deny[i].from = c.deny[i].from.map(Self.padded); c.deny[i].to = c.deny[i].to.map(Self.padded) }
        return c
    }

    /// "9:5" is not a time; "9:05", "09:05" and "24:00" are.
    static func validTime(_ s: String) -> Bool {
        let p = padded(s).split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, p[0].count == 2, p[1].count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return false }
        return (0...23).contains(h) && (0...59).contains(m) || (h == 24 && m == 0)
    }
    /// "2026-12-24": four digits, two, two, and a day that exists (not 2026-02-30).
    static func validDate(_ s: String) -> Bool {
        let p = s.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return false }
        var c = DateComponents(); c.year = y; c.month = m; c.day = d
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        guard let date = cal.date(from: c) else { return false }
        let back = cal.dateComponents([.year, .month, .day], from: date)
        return back.year == y && back.month == m && back.day == d
    }
    /// Why the rules cannot be saved, or nil.
    var problem: String? {
        for r in deny {
            for t in [r.from, r.to].compactMap({ $0 }) where !Self.validTime(t) {
                return L("\"\(t)\" is not a time like 15:00", "\"\(t)\" ist keine Uhrzeit wie 15:00")
            }
            // As `deploys freeze add` says: such a rule would never close anything.
            if let from = r.from, Self.padded(from) == "24:00" || r.to.map(Self.padded) == Self.padded(from) {
                return L("From \(from) to \(r.to ?? "24:00") closes nothing. Leave \"to\" empty to close until midnight.",
                         "Von \(from) bis \(r.to ?? "24:00") sperrt nichts. Lass „bis“ leer, um bis Mitternacht zu sperren.")
            }
            if let d = r.days.first(where: { !Self.weekdays.contains($0) }) { return L("Unknown day \"\(d)\"", "Unbekannter Tag \"\(d)\"") }
            if let d = r.dates.first(where: { !Self.validDate($0) }) {
                return L("\"\(d)\" is not a date like 2026-12-24", "\"\(d)\" ist kein Datum wie 2026-12-24")
            }
        }
        return nil
    }

    static func parse(_ data: Data?) -> DeployWindowConfig {
        guard let data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rules = root["deny"] as? [[String: Any]] else { return DeployWindowConfig() }
        return DeployWindowConfig(deny: rules.map { r in
            // A hand-written number stays (as text), so saving reports it instead of dropping it.
            func texts(_ v: Any?) -> [String] { (v as? [Any] ?? []).map { $0 as? String ?? "\($0)" } }
            func text(_ v: Any?) -> String? { v.map { $0 as? String ?? "\($0)" } }
            return Rule(days: texts(r["days"]).map(Self.dayCode), dates: texts(r["dates"]),
                 from: text(r["from"]), to: text(r["to"]), reason: text(r["reason"]),
                 extra: r.filter { !["days", "dates", "from", "to", "reason"].contains($0.key) })
        }, zone: root["tz"] as? String)
    }

    /// The file's text with `deny` replaced; other keys of `old` are kept.
    func encoded(over old: Data?) throws -> Data {
        var root = old.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        root["deny"] = deny.map { r -> [String: Any] in
            var o: [String: Any] = r.extra
            if !r.days.isEmpty { o["days"] = r.days }
            if !r.dates.isEmpty { o["dates"] = r.dates }
            if let f = r.from, !f.isEmpty { o["from"] = f }
            if let t = r.to, !t.isEmpty { o["to"] = t }
            if let w = r.reason, !w.isEmpty { o["reason"] = w }
            return o
        }
        var d = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        d.append(0x0A)
        return d
    }

    /// True when saving `new` over `old` removes or changes a block (a freeze is a safety rule like the guard,
    /// so loosening it asks for the owner check; adding a block does not).
    /// Only the explanation text of a rule changed: when it blocks stays the same, so this does not loosen.
    static func loosens(from old: DeployWindowConfig, to new: DeployWindowConfig) -> Bool {
        old.deny.contains { r in !new.deny.contains { $0.sameBlock(r) } }
    }

    static func load() -> DeployWindowConfig { parse(try? Data(contentsOf: url)) }

    /// Whether a rule for every project (no "projects" key) closes deploys at <at>, in the rule's "tz", else the file's, else this Mac's zone.
    func closed(at: Date, local: TimeZone = .current) -> Bool {
        deny.contains { r in
            guard r.extra["projects"] == nil else { return false }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = (r.extra["tz"] as? String ?? zone).flatMap(TimeZone.init(identifier:)) ?? local
            func mins(_ s: String?, _ d: Int) -> Int {
                guard let s else { return d }
                let p = s.split(separator: ":").compactMap { Int($0) }
                return p.count == 2 ? p[0] * 60 + p[1] : d
            }
            func on(_ d: Date) -> Bool {
                let c = cal.dateComponents([.year, .month, .day, .weekday], from: d)
                let day = Self.weekdays[(c.weekday! + 5) % 7]
                let date = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
                return (r.days.isEmpty || r.days.contains(day)) && (r.dates.isEmpty || r.dates.contains(date))
            }
            let c = cal.dateComponents([.hour, .minute], from: at)
            let t = c.hour! * 60 + c.minute!, f = mins(r.from, 0), u = mins(r.to, 1440)
            if f <= u { return on(at) && t >= f && t < u }
            return (on(at) && t >= f) || (on(cal.date(byAdding: .day, value: -1, to: at) ?? at.addingTimeInterval(-86400)) && t < u)
        }
    }

    /// The end of the freeze that holds at <now> (the first open minute, at most 14 days ahead), or nil when open.
    /// The snapshot hands it to the iPhone (freezeUntil), so a freeze set with `deploys freeze` holds there too.
    func closedUntil(now: Date = Date(), local: TimeZone = .current) -> Date? {
        guard closed(at: now, local: local) else { return nil }
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        for m in 1...(14 * 1440) {
            let t = start.addingTimeInterval(Double(m) * 60)
            if !closed(at: t, local: local) { return t }
        }
        return start.addingTimeInterval(14 * 86400)   // closed for two weeks and more: say so much
    }
    /// The file no longer says what was loaded from it (`deploys freeze`, an editor): saving would drop that.
    static func changedOutside(_ data: Data?, since loaded: DeployWindowConfig) -> Bool {
        parse(data).normalized != loaded.normalized
    }
    /// Writes the rules (none: `"deny": []`, other keys stay). An error text when it failed.
    func save(over loaded: DeployWindowConfig) -> String? {
        if let p = problem { return p }
        let u = Self.url
        let old = try? Data(contentsOf: u)
        if Self.unreadable(old) {
            return L("window.json is not valid JSON; nothing was changed. Fix it by hand first.",
                     "window.json ist kein gültiges JSON; es wurde nichts geändert. Erst von Hand korrigieren.")
        }
        if Self.changedOutside(old, since: loaded) {
            return L("window.json was changed in the meantime; nothing was saved. Revert loads it, then make your change again.",
                     "window.json wurde inzwischen geändert; nichts wurde gespeichert. Zurücksetzen lädt sie, danach bitte erneut ändern.")
        }
        // No file and no rules: nothing to write.
        if deny.isEmpty && old == nil { return nil }
        do {
            try PrivateFile.write(try normalized.encoded(over: old), to: u)
            return nil
        } catch { return error.localizedDescription }
    }
}

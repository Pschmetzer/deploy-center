// Deploy Center for iPhone — Freezes from every source as one timeline: the fixed freezes of the MDM (freezeCalendar
// in the managed configuration), the freeze of the Mac (`deploys freeze`, handed over in the snapshot as freezeUntil)
// and the freezes of deploy-center.json. A date is the whole day, "HH:MM" that whole minute (as TeamRules reads them),
// in the span's own zone (UTC without). Overlapping and touching spans become one, so the banner names the real end.
// A production deploy inside a freeze is refused; only a break glass (a stated emergency, logged) passes. Previews
// and rollbacks are free. Foundation only, so ios/Tests checks it on any machine; nothing here starts a deploy.

import Foundation

enum Freeze {
    enum Source: String, Equatable { case mdm, mac, team }

    struct Span: Equatable {
        var start: Date
        /// The first moment after the freeze.
        var end: Date
        var sources: [Source]
        var reason: String?
    }

    /// The absolute span of a freeze of deploy-center.json or the MDM, or nil when it cannot be read (a time zone this
    /// phone does not know, a stamp that is no date). The caller refuses on nil, as TeamRules does (fail closed).
    static func span(_ f: TeamRules.Freeze, source: Source) -> Span? {
        guard let zone = TimeZone(identifier: f.tz ?? "UTC"), let a = date(f.from, zone, end: false), let b = date(f.to, zone, end: true), a < b else { return nil }
        return Span(start: a, end: b, sources: [source], reason: f.reason)
    }

    /// "2026-12-24" (start: 00:00, end: the next day's 00:00) or "2026-12-24T18:00" / "2026-12-24 18:00" (end: one minute later).
    static func date(_ s: String, _ zone: TimeZone, end: Bool) -> Date? {
        guard TeamRules.isStamp(s) else { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let n = s.split(whereSeparator: { "-T :".contains($0) }).compactMap { Int($0) }
        var c = DateComponents(year: n[0], month: n[1], day: n[2])
        if n.count == 5 { c.hour = n[3]; c.minute = n[4] }
        guard let d = cal.date(from: c), cal.component(.day, from: d) == n[2] else { return nil }   // no 2026-02-30
        if !end { return d }
        return n.count == 5 ? d.addingTimeInterval(60) : cal.date(byAdding: .day, value: 1, to: d)
    }

    /// Every span from the three sources, merged. <unreadable> counts the spans that could not be read.
    static func timeline(mdm: [TeamRules.Freeze], team: [TeamRules.Freeze], macUntil: Date?, now: Date) -> (spans: [Span], unreadable: Int) {
        var all: [Span] = [], bad = 0
        for (list, src) in [(mdm, Source.mdm), (team, Source.team)] {
            for f in list { if let s = span(f, source: src) { all.append(s) } else { bad += 1 } }
        }
        if let u = macUntil, u > now { all.append(Span(start: now, end: u, sources: [.mac], reason: nil)) }
        return (merged(all), bad)
    }

    /// Sorted, with overlapping and touching spans joined (their sources and the first reason kept).
    static func merged(_ spans: [Span]) -> [Span] {
        var out: [Span] = []
        for s in spans.sorted(by: { $0.start < $1.start || $0.start == $1.start && $0.end > $1.end }) {
            if var last = out.last, s.start <= last.end {
                last.end = max(last.end, s.end)
                for src in s.sources where !last.sources.contains(src) { last.sources.append(src) }
                last.reason = last.reason ?? s.reason
                out[out.count - 1] = last
            } else { out.append(s) }
        }
        return out
    }

    /// The span that holds <now> (start included, end not).
    static func active(_ spans: [Span], now: Date) -> Span? { spans.first { $0.start <= now && now < $0.end } }
    /// The next span that has not begun, for "Freeze from Dec 20".
    static func next(_ spans: [Span], now: Date) -> Span? { spans.filter { $0.start > now }.min { $0.start < $1.start } }

    enum Verdict: Equatable { case open, breakGlass, refused(String) }

    /// Whether a deploy to <target> may start at <now>. Previews pass, production waits for the end; a break glass passes
    /// with its reason (at least 10 characters, so "x" is not one) and is logged by the caller.
    static func check(target: String, spans: [Span], unreadable: Int, now: Date, breakGlassReason: String? = nil, zone: TimeZone = .current) -> Verdict {
        guard target.lowercased() == "production" else { return .open }
        let reason = breakGlassReason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let glass = reason.count >= 10
        if unreadable > 0 {
            if glass { return .breakGlass }
            return .refused(L("A freeze could not be read, so production deploys wait.", "Ein Freeze ist nicht lesbar, daher warten Produktions-Deploys."))
        }
        guard let s = active(spans, now: now) else { return .open }
        if glass { return .breakGlass }
        return .refused(banner(s, now: now, zone: zone))
    }

    /// "Freeze until Fri, Jan 2, 08:00 (from your organization)". Over a year away: "until further notice".
    static func banner(_ s: Span, now: Date, zone: TimeZone = .current) -> String {
        let by = s.sources.map(sourceName).joined(separator: ", ")
        if s.end.timeIntervalSince(now) > 366 * 86400 {
            return L("Freeze until further notice (\(by)).", "Freeze bis auf Weiteres (\(by)).")
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: L("en_US", "de_DE")); f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("EEE d MMM HH:mm")
        let why = s.reason.map { ": " + $0 } ?? ""
        return L("Freeze until \(f.string(from: s.end)) (\(by))\(why).", "Freeze bis \(f.string(from: s.end)) (\(by))\(why).")
    }

    static func sourceName(_ s: Source) -> String {
        switch s {
        case .mdm: return L("your organization", "deine Organisation")
        case .mac: return L("the Mac", "der Mac")
        case .team: return "deploy-center.json"
        }
    }
}

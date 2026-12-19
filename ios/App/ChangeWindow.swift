// Deploy Center for iPhone — when the team may deploy next, from the window and the freezes of deploy-center.json as
// TeamRules reads them (IDEEN-74 L 886, 887, 889, 891, 919, 920, 938): the next open time, a freeze that starts soon or
// has just ended (for a note), where a freeze comes from, the team's time next to this phone's, a note for a deploy
// inside a freeze (FreezeBreach) and the windows and freezes as a calendar file to share. It only says; nothing here
// starts, holds or changes a deploy. Foundation only, so ios/Tests/team-rules.sh checks it on any machine.

import Foundation

enum ChangeWindow {
    /// Where a freeze comes from: the team file of the repo, the Mac (its phone feed) or the company's MDM.
    enum Source: String, Equatable { case team, mac, mdm }

    static func says(_ s: Source) -> String {
        switch s {
        case .team: return L("team file (deploy-center.json)", "Teamdatei (deploy-center.json)")
        case .mac: return L("your Mac", "dein Mac")
        case .mdm: return L("your company (MDM)", "deine Firma (MDM)")
        }
    }

    // MARK: The next open time

    /// The first moment at or after <now> (to the minute) when a window is open (no windows: any time) and no freeze
    /// holds; nil when there is none within <days>. Only the moments where that can change are tried: now, the start of
    /// each window on each day and the end of each freeze.
    static func nextOpen(windows: [TeamRules.Window]?, freezes: [TeamRules.Freeze], now: Date, local: TimeZone = .current,
                         days: Int = 8) -> Date? {
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        let limit = start.addingTimeInterval(Double(days) * 86_400)
        var moments: [Date] = [start]
        for w in windows ?? [] {
            guard let z = TeamRules.zone(w.tz, local: local), let from = TeamRules.minutes(w.from ?? "00:00") else { continue }
            var cal = Calendar(identifier: .gregorian); cal.timeZone = z
            let first = cal.startOfDay(for: start)
            for d in -1...days {
                guard let day = cal.date(byAdding: .day, value: d, to: first),
                      let t = cal.date(bySettingHour: from / 60 % 24, minute: from % 60, second: 0, of: day) else { continue }
                moments.append(from == 1440 ? t.addingTimeInterval(86_400) : t)
            }
        }
        for f in freezes {
            if let z = TimeZone(identifier: f.tz ?? "UTC"), let end = FreezeBreach.edge(f.to, end: true, zone: z) { moments.append(end) }
        }
        for m in Set(moments).sorted() where m >= start && m <= limit {
            let open = (windows?.isEmpty ?? true) || TeamRules.windowOpen(windows!, now: m, local: local)
            if open && TeamRules.activeFreeze(freezes, now: m) == nil { return m }
        }
        return nil
    }

    /// "now", or "next window Thu 10:00" in <zone> (this phone's), "nothing in the next 8 days" when there is none.
    static func saysNext(_ next: Date?, now: Date, zone: TimeZone = .current, days: Int = 8) -> String {
        guard let next else { return L("no deploy window in the next \(days) days", "kein Deploy-Fenster in den nächsten \(days) Tagen") }
        if next.timeIntervalSince(now) < 60 { return L("deploys are open now", "Deploys sind jetzt offen") }
        let when = L(dayTime(next, zone: zone, german: false), dayTime(next, zone: zone, german: true))
        return L("next window \(when)", "nächstes Fenster \(when)")
    }

    static func dayTime(_ d: Date, zone: TimeZone, german: Bool) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let c = cal.dateComponents([.weekday, .hour, .minute], from: d)
        let en = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], de = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]
        let w = (c.weekday ?? 1) - 1
        return String(format: "%@ %02d:%02d", (german ? de : en)[w], c.hour ?? 0, c.minute ?? 0)
    }

    // MARK: Freezes for notes

    static func startOf(_ f: TeamRules.Freeze) -> Date? { TimeZone(identifier: f.tz ?? "UTC").flatMap { FreezeBreach.edge(f.from, end: false, zone: $0) } }
    static func endOf(_ f: TeamRules.Freeze) -> Date? { TimeZone(identifier: f.tz ?? "UTC").flatMap { FreezeBreach.edge(f.to, end: true, zone: $0) } }

    /// The freeze that starts after <now> and within <within> seconds (default an hour), soonest first; not one that
    /// holds already.
    static func startingSoon(_ freezes: [TeamRules.Freeze], now: Date, within: TimeInterval = 3600) -> TeamRules.Freeze? {
        guard TeamRules.activeFreeze(freezes, now: now) == nil else { return nil }
        return freezes.compactMap { f in startOf(f).map { (f, $0) } }
            .filter { $0.1 > now && $0.1 <= now.addingTimeInterval(within) }.min { $0.1 < $1.1 }?.0
    }

    /// The freeze that ended after <since> and at or before <now> (since the last look), unless another holds now.
    static func endedSince(_ freezes: [TeamRules.Freeze], since: Date, now: Date) -> TeamRules.Freeze? {
        guard TeamRules.activeFreeze(freezes, now: now) == nil else { return nil }
        return freezes.compactMap { f in endOf(f).map { (f, $0) } }.filter { $0.1 > since && $0.1 <= now }.max { $0.1 < $1.1 }?.0
    }

    struct Note: Equatable { var title: String; var body: String }

    static func reasonPart(_ f: TeamRules.Freeze) -> String {
        guard let r = f.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty else { return "" }
        return " (\(String(r.prefix(80))))"
    }

    static func noteStarting(_ f: TeamRules.Freeze, now: Date, zone: TimeZone = .current) -> Note {
        let mins = max(1, Int(((startOf(f) ?? now).timeIntervalSince(now) / 60).rounded()))
        let when = L(dayTime(startOf(f) ?? now, zone: zone, german: false), dayTime(startOf(f) ?? now, zone: zone, german: true))
        return Note(title: L("Deploy freeze in \(mins) min\(reasonPart(f))", "Deploy-Freeze in \(mins) Min.\(reasonPart(f))"),
                    body: L("Deploys close at \(when) until \(f.to). What has to go live should go now.",
                            "Deploys schließen \(when) bis \(f.to). Was live muss, jetzt deployen."))
    }

    static func noteEnded(_ f: TeamRules.Freeze, waiting: Int) -> Note {
        let body: String
        if waiting > 0 {
            body = L("\(waiting) project\(waiting == 1 ? "" : "s") wait\(waiting == 1 ? "s" : "") to go live. Nothing deploys on its own.",
                     "\(waiting) Projekt\(waiting == 1 ? "" : "e") \(waiting == 1 ? "wartet" : "warten") auf den Livegang. Nichts deployt von selbst.")
        } else {
            body = L("Nothing waits to go live.", "Nichts wartet auf den Livegang.")
        }
        return Note(title: L("Deploy freeze over\(reasonPart(f))", "Deploy-Freeze vorbei\(reasonPart(f))"), body: body)
    }

    /// A production deploy inside a freeze without a break glass (FreezeBreach), as a note.
    static func noteBreach(_ hit: FreezeBreach.Hit) -> Note {
        let reason = hit.freeze.hasPrefix("freeze: ") ? " (\(String(hit.freeze.dropFirst(8).prefix(80))))" : ""
        return Note(title: L("Deploy inside a freeze: \(hit.entry.name)", "Deploy im Freeze: \(hit.entry.name)"),
                    body: L("Went live at \(hit.entry.at) inside the freeze\(reason), without --force. From a dashboard, a push or a Mac that did not read the team file?",
                            "Ging \(hit.entry.at) im Freeze\(reason) live, ohne --force. Aus einem Dashboard, per Push oder von einem Mac, der die Teamdatei nicht las?"))
    }

    // MARK: Team time and this phone's time

    /// A hint when the team's zone differs from this phone's at <at>: "times are Europe/Berlin (team); here it is 3 h
    /// earlier". nil for the same offset or a zone this phone does not know.
    static func zoneHint(team: String?, device: TimeZone, at: Date) -> String? {
        guard let id = team, let z = TimeZone(identifier: id) else { return nil }
        let diff = z.secondsFromGMT(for: at) - device.secondsFromGMT(for: at)
        guard diff != 0 else { return nil }
        let h = Double(abs(diff)) / 3600
        let n = h == h.rounded() ? String(Int(h)) : String(format: "%.1f", h)
        return diff > 0
            ? L("Times are \(id) (team time); here it is \(n) h earlier.", "Zeiten in \(id) (Teamzeit); hier ist es \(n) Std. früher.")
            : L("Times are \(id) (team time); here it is \(n) h later.", "Zeiten in \(id) (Teamzeit); hier ist es \(n) Std. später.")
    }

    /// The end of a freeze in this phone's time, with the team's time beside it when the two differ.
    static func endText(_ f: TeamRules.Freeze, device: TimeZone, german: Bool) -> String {
        guard let end = endOf(f) else { return f.to }
        let last = end.addingTimeInterval(-60)   // the end bound is included: the minute before the first open one
        let here = dayTime(last, zone: device, german: german)
        guard let z = TimeZone(identifier: f.tz ?? "UTC"), z.secondsFromGMT(for: last) != device.secondsFromGMT(for: last) else { return here }
        return "\(here) (\(dayTime(last, zone: z, german: german)) \(z.identifier))"
    }

    // MARK: Calendar file

    /// The freezes and the open windows of the next <days> days as an .ics file (RFC 5545, times in UTC so any calendar
    /// reads them; summer time on the way is counted): one event per freeze, one per open window and day.
    static func ics(windows: [TeamRules.Window]?, freezes: [TeamRules.Freeze], now: Date, local: TimeZone = .current, days: Int = 30) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Deploy Center//Deploy window//EN", "CALSCALE:GREGORIAN"]
        func utc(_ d: Date) -> String { KeyCalendar.stamp(d) }
        func event(_ uid: String, _ from: Date, _ to: Date, _ title: String, _ what: String) {
            lines += ["BEGIN:VEVENT", "UID:\(String(SHA256.hex(uid).prefix(24)))@deploy-center", "DTSTAMP:\(utc(now))",
                      "DTSTART:\(utc(from))", "DTEND:\(utc(to))", "SUMMARY:\(KeyCalendar.escape(title))",
                      "DESCRIPTION:\(KeyCalendar.escape(what))", "END:VEVENT"]
        }
        let horizon = now.addingTimeInterval(Double(days) * 86_400)
        for f in freezes {
            guard let a = startOf(f), let b = endOf(f), b > now, a < horizon else { continue }
            event("freeze|\(f.from)|\(f.to)|\(f.tz ?? "UTC")", a, b, L("Deploy freeze", "Deploy-Freeze") + reasonPart(f),
                  L("No production deploys (deploy-center.json). Break glass: --force with a reason.",
                    "Keine Produktions-Deploys (deploy-center.json). Notfall: --force mit Grund."))
        }
        for w in windows ?? [] {
            guard let z = TeamRules.zone(w.tz, local: local), let from = TeamRules.minutes(w.from ?? "00:00"),
                  let to = TeamRules.minutes(w.to ?? "24:00") else { continue }
            var cal = Calendar(identifier: .gregorian); cal.timeZone = z
            let first = cal.startOfDay(for: now)
            for d in 0..<days {
                guard let day = cal.date(byAdding: .day, value: d, to: first) else { continue }
                let p = TeamRules.parts(day.addingTimeInterval(3600 * 12), z)   // the day's name and date, away from a switch at midnight
                if let ds = w.days, !ds.map({ String($0.lowercased().prefix(3)) }).contains(p.day) { continue }
                if let dates = w.dates, !dates.contains(p.date) { continue }
                guard let a = cal.date(bySettingHour: from / 60 % 24, minute: from % 60, second: 0, of: day) else { continue }
                let span = to > from ? to - from : 1440 - from + to
                let b = cal.date(byAdding: .minute, value: span, to: a) ?? a
                guard b > now, TeamRules.activeFreeze(freezes, now: a) == nil else { continue }   // closed by a freeze
                event("window|\(p.date)|\(TeamRules.says(w))", a, b, L("Deploy window", "Deploy-Fenster"), TeamRules.says(w))
            }
        }
        lines.append("END:VCALENDAR")
        return lines.map(KeyCalendar.fold).joined(separator: "\r\n") + "\r\n"
    }
}

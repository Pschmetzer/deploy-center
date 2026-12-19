// Deploy Center for iPhone — the end dates of the keys as a calendar file (IDEEN-74 G 546, 547): one all-day event per
// key that ends, with an alarm a week before, to share into a company calendar. RFC 5545: CRLF line ends, lines folded
// at 75 octets, text escaped (\\ ; , and new lines). Names the host and the kind, never a value or a fingerprint.

import Foundation

enum KeyCalendar {
    struct Item: Equatable { var host: String; var kind: String; var ends: Date }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\n")
    }

    /// Folds a content line at 75 octets, never inside a UTF-8 character; a continuation starts with a space.
    static func fold(_ line: String) -> String {
        var out: [String] = [], cur = "", size = 0
        for ch in line {
            let n = String(ch).utf8.count
            let limit = out.isEmpty ? 75 : 74   // the leading space counts on continuation lines
            if size + n > limit { out.append(cur); cur = ""; size = 0 }
            cur.append(ch); size += n
        }
        out.append(cur)
        return out.joined(separator: "\r\n ")
    }

    static func day(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? cal.timeZone
        let c = cal.dateComponents([.year, .month, .day], from: d)
        func two(_ n: Int) -> String { (n < 10 ? "0" : "") + "\(n)" }
        return "\(c.year ?? 0)" + two(c.month ?? 0) + two(c.day ?? 0)
    }

    static func stamp(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? cal.timeZone
        let c = cal.dateComponents([.hour, .minute, .second], from: d)
        func two(_ n: Int) -> String { (n < 10 ? "0" : "") + "\(n)" }
        return day(d) + "T" + two(c.hour ?? 0) + two(c.minute ?? 0) + two(c.second ?? 0) + "Z"
    }

    static func ics(_ items: [Item], now: Date) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Deploy Center//Key expiry//EN", "CALSCALE:GREGORIAN"]
        for i in items.sorted(by: { $0.ends < $1.ends }) {
            let next = i.ends.addingTimeInterval(86_400)
            let title = L("\(i.host) key ends (\(i.kind))", "\(i.host)-Schlüssel läuft ab (\(i.kind))")
            let uid: String = String(SHA256.hex("\(i.host)|\(i.kind)|\(day(i.ends))").prefix(24))
            let what: String = escape(L("Create a new key, test it in Deploy Center, then revoke the old one.",
                                        "Neuen Schlüssel erstellen, in Deploy Center testen, dann den alten widerrufen."))
            lines.append("BEGIN:VEVENT")
            lines.append("UID:\(uid)@deploy-center")
            lines.append("DTSTAMP:\(stamp(now))")
            lines.append("DTSTART;VALUE=DATE:\(day(i.ends))")
            lines.append("DTEND;VALUE=DATE:\(day(next))")
            lines.append("SUMMARY:\(escape(title))")
            lines.append("DESCRIPTION:\(what)")
            lines.append(contentsOf: ["BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:-P7D", "DESCRIPTION:\(escape(title))", "END:VALARM", "END:VEVENT"])
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }
}

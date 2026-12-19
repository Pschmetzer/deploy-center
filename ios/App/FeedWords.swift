// Deploy Center for iPhone — The lines the Mac's phone feed becomes on the list and in Insights. Pure logic (no UIKit), so
// ios/Tests can check it. Names (on call, domains) are left out when the person hides names; a part the Mac did not
// send gives no line (unknown is never shown as 0).

import Foundation

enum FeedWords {
    struct Line: Equatable { enum Tone { case info, warning, alert }; let tone: Tone; let symbol: String; let text: String }

    /// "Mon 14 Dec" for the day the next person takes over (YYYY-MM-DD); nil for anything else.
    static func onCallUntil(_ day: String, locale: Locale) -> String? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        guard day.count == 10, p.count == 3, let d = cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) else { return nil }
        let f = DateFormatter(); f.locale = locale; f.timeZone = .current; f.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return f.string(from: d)
    }

    static func lines(_ f: PhoneFeed, hideNames: Bool, now: Date = Date(), locale: Locale = .current) -> [Line] {
        guard f.fresh(now: now) else { return [] }
        var out: [Line] = []
        if f.freeze?.closedNow == true {
            let reason = f.freeze?.reason.flatMap { $0.isEmpty ? nil : $0 }
            out.append(.init(tone: .alert, symbol: "lock.fill",
                             text: L("Closed for deploys", "Für Deploys gesperrt") + (reason.map { ": " + $0 } ?? "")))
        }
        if let t = f.today, t.total > 0 || t.failed > 0 {
            out.append(.init(tone: t.failed > 0 ? .warning : .info, symbol: "chart.bar",
                             text: (t.total == 1 ? L("1 deploy today", "1 Deploy heute") : L("\(t.total) deploys today", "\(t.total) Deploys heute"))
                                  + (t.failed > 0 ? L(", \(t.failed) failed", ", \(t.failed) fehlgeschlagen") : "")))
        }
        if let name = f.oncall?.name, !name.isEmpty, !hideNames {
            let until = f.oncall?.until.flatMap { onCallUntil($0, locale: locale) }
            out.append(.init(tone: .info, symbol: "person.fill", text: L("On call: \(name)", "Bereitschaft: \(name)")
                             + (until.map { L(" until \($0)", " bis \($0)") } ?? "")))
        }
        if let a = f.health?.average {
            let open = f.health?.openOutages ?? 0
            out.append(.init(tone: a < 50 || open > 0 ? .warning : .info, symbol: "heart.text.square",
                             text: L("Health on the Mac: \(a) of 100", "Gesundheit am Mac: \(a) von 100")
                                  + (open == 0 ? "" : open == 1 ? L(", 1 failure still open", ", 1 Fehler noch offen") : L(", \(open) failures still open", ", \(open) Fehler noch offen"))))
        }
        if f.budget?.over == true {
            out.append(.init(tone: .alert, symbol: "dollarsign.circle", text: L("Over the monthly budget", "Über dem Monatsbudget")))
        } else if let p = f.budget?.percent, p >= 80 {
            out.append(.init(tone: .warning, symbol: "dollarsign.circle", text: L("\(Int(p.rounded())) % of the monthly budget", "\(Int(p.rounded())) % des Monatsbudgets")))
        }
        if let d = f.expiring(within: 14).first, let left = d.daysLeft {
            let what = d.kind == "tls" ? L("Certificate", "Zertifikat") : L("Domain", "Domain")
            let who = hideNames ? "" : " " + (d.host ?? "")
            out.append(.init(tone: left <= 3 ? .alert : .warning, symbol: "exclamationmark.shield",
                             text: L("\(what)\(who) runs out in \(left) days", "\(what)\(who) läuft in \(left) Tagen ab")))
        }
        if let s = f.secrets?.found, s > 0 {
            out.append(.init(tone: .alert, symbol: "key.fill", text: s == 1 ? L("1 possible secret in waiting changes", "1 mögliches Geheimnis in wartenden Änderungen") : L("\(s) possible secrets in waiting changes", "\(s) mögliche Geheimnisse in wartenden Änderungen")))
        }
        if let c = f.claude?.waiting, c > 0 {
            out.append(.init(tone: .info, symbol: "bubble.left", text: c == 1 ? L("1 Claude session waits for you", "1 Claude-Sitzung wartet auf dich") : L("\(c) Claude sessions wait for you", "\(c) Claude-Sitzungen warten auf dich")))
        }
        if let u = f.savings?.usd, u >= 1, f.savings?.complete == true {
            out.append(.init(tone: .info, symbol: "leaf", text: L("Saved about $\(Int(u.rounded())) since auto-deploy went off", "Etwa \(Int(u.rounded())) $ gespart, seit Auto-Deploy aus ist")))
        }
        return out
    }

    /// Bars for a sparkline, 0...1, oldest first; nil when there is nothing to draw.
    static func bars(_ perDay: [Int]?) -> [Double]? {
        guard let v = perDay, v.count >= 2, let m = v.max(), m > 0 else { return nil }
        return v.map { Double($0) / Double(m) }
    }
}

/// Notes from the Mac's phone feed: a certificate or domain that runs out (14, 7 and 1 days before), the monthly budget gone over.
/// `items` only says what is due; `take` marks one as told, once per id (a domain and a limit, a month and the budget).
enum FeedNotes {
    static let notedKey = "feedNoted", thresholds = [14, 7, 1]
    struct Item: Equatable { let id: String; let text: String }

    static func items(_ f: PhoneFeed, hideNames: Bool, now: Date = Date(), calendar: Calendar = .current) -> [Item] {
        guard f.fresh(now: now) else { return [] }
        var out: [Item] = []
        for d in f.domains?.list ?? [] {
            guard let host = d.host, let left = d.daysLeft, let t = thresholds.filter({ left <= $0 }).min() else { continue }
            let what = d.kind == "tls" ? L("Certificate", "Zertifikat") : L("Domain", "Domain")
            let who = hideNames ? "" : " " + host
            let when = left <= 0 ? L("has run out", "ist abgelaufen") : left == 1 ? L("runs out tomorrow", "läuft morgen ab") : L("runs out in \(left) days", "läuft in \(left) Tagen ab")
            out.append(Item(id: "cert:\(host):\(t)", text: "\(what)\(who) \(when)"))
        }
        if f.budget?.over == true {
            let c = calendar.dateComponents([.year, .month], from: now)
            out.append(Item(id: "budget:\(c.year ?? 0)-\(c.month ?? 0)", text: L("Over the monthly budget", "Über dem Monatsbudget")))
        }
        return out
    }
    /// True the first time for this id.
    static func take(_ id: String, _ d: UserDefaults = .standard) -> Bool {
        var seen = d.stringArray(forKey: notedKey) ?? []
        if seen.contains(id) { return false }
        seen.append(id)
        d.set(Array(seen.suffix(100)), forKey: notedKey)
        return true
    }
}

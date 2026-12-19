// Deploy Center for iPhone — The lines the Mac's phone feed becomes on the list and in Insights. Pure logic (no UIKit), so
// ios/Tests can check it. Names (on call, domains) are left out when the person hides names; a part the Mac did not
// send gives no line (unknown is never shown as 0).

import Foundation

enum FeedWords {
    struct Line: Equatable { enum Tone { case info, warning, alert }; let tone: Tone; let symbol: String; let text: String }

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
                             text: t.failed > 0 ? L("\(t.total) deploys today, \(t.failed) failed", "\(t.total) Deploys heute, \(t.failed) fehlgeschlagen")
                                                : L("\(t.total) deploys today", "\(t.total) Deploys heute")))
        }
        if let name = f.oncall?.name, !name.isEmpty, !hideNames {
            out.append(.init(tone: .info, symbol: "person.fill", text: L("On call: \(name)", "Bereitschaft: \(name)")))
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
            out.append(.init(tone: .alert, symbol: "key.fill", text: L("\(s) possible secrets in waiting changes", "\(s) mögliche Geheimnisse in wartenden Änderungen")))
        }
        if let c = f.claude?.waiting, c > 0 {
            out.append(.init(tone: .info, symbol: "bubble.left", text: L("\(c) Claude sessions wait for you", "\(c) Claude-Sitzungen warten auf dich")))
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

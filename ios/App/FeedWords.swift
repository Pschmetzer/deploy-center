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

    /// <showCosts>: false hides every cost, budget and saving line (MDM `showCosts`, IDEEN-74 M 959).
    static func lines(_ f: PhoneFeed, hideNames: Bool, now: Date = Date(), locale: Locale = .current, showCosts: Bool = true, timeZone: TimeZone = .current) -> [Line] {
        guard f.fresh(now: now) else { return [] }
        var out: [Line] = []
        if f.closed(at: now) == true {
            let reason = f.freeze?.reason.flatMap { $0.isEmpty ? nil : $0 }
            out.append(.init(tone: .alert, symbol: "lock.fill",
                             text: L("Closed for deploys", "Für Deploys gesperrt") + (reason.map { ": " + $0 } ?? "")))
        }
        // The Mac is in observer mode (`deploys readonly`, DEPLOYS_READONLY or the team's observer list): say so here too.
        if f.readonly?.on == true {
            out.append(.init(tone: .warning, symbol: "eye", text: L("Observer mode on the Mac: do not deploy from this iPhone either",
                                                                    "Beobachter-Modus am Mac: auch vom iPhone aus nicht deployen")))
        }
        if let t = f.today(at: now, timeZone: timeZone), t.total > 0 || t.failed > 0 {
            let alarm = PhoneFeed.deploysAlarm(total: t.total, failed: t.failed)
            out.append(.init(tone: alarm ? .alert : t.failed > 0 ? .warning : .info, symbol: alarm ? "exclamationmark.triangle.fill" : "chart.bar",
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
        if let l = sloLine(f.slo, hideNames: hideNames) { out.append(l) }
        if !showCosts {
        } else if f.budget?.over == true {
            out.append(.init(tone: .alert, symbol: "dollarsign.circle", text: L("Over the monthly budget", "Über dem Monatsbudget")))
        } else if let p = f.budget?.percent, p >= 80 {
            out.append(.init(tone: .warning, symbol: "dollarsign.circle", text: L("\(Int(p.rounded())) % of the monthly budget", "\(Int(p.rounded())) % des Monatsbudgets")))
        }
        if let d = f.expiring(within: 14).first, let left = d.daysLeft {
            let who = hideNames ? "" : " " + (d.host ?? "")
            out.append(.init(tone: left <= 3 ? .alert : .warning, symbol: "exclamationmark.shield", text: "\(expiryWhat(d.kind))\(who) \(expiryWhen(left))"))
        }
        if let s = f.secrets?.found, s > 0 {
            out.append(.init(tone: .alert, symbol: "key.fill", text: s == 1 ? L("1 possible secret in waiting changes", "1 mögliches Geheimnis in wartenden Änderungen") : L("\(s) possible secrets in waiting changes", "\(s) mögliche Geheimnisse in wartenden Änderungen")))
        }
        // GitHub Actions of the Mac's daily audit: workflows that may write everything, and actions not pinned to a commit.
        if let w = f.actions?.writeAll, w > 0 {
            out.append(.init(tone: .warning, symbol: "exclamationmark.shield",
                             text: w == 1 ? L("1 workflow with write-all permissions", "1 Workflow mit write-all-Rechten") : L("\(w) workflows with write-all permissions", "\(w) Workflows mit write-all-Rechten")))
        }
        if let u = f.actions?.unpinned, u > 0 {
            out.append(.init(tone: .info, symbol: "pin.slash",
                             text: u == 1 ? L("1 action not pinned to a commit", "1 Action nicht an einen Commit gebunden") : L("\(u) actions not pinned to a commit", "\(u) Actions nicht an einen Commit gebunden")))
        }
        if let c = f.claude?.waiting, c > 0 {
            out.append(.init(tone: .info, symbol: "bubble.left", text: c == 1 ? L("1 Claude session waits for you", "1 Claude-Sitzung wartet auf dich") : L("\(c) Claude sessions wait for you", "\(c) Claude-Sitzungen warten auf dich")))
        }
        // The finished ones, as the Mac's "Claude: 38 done" pill (read only, from the Mac's feed).
        if let d = f.claude?.done, d > 0 {
            out.append(.init(tone: .info, symbol: "checkmark.bubble", text: d == 1 ? L("1 Claude session done", "1 Claude-Sitzung fertig") : L("\(d) Claude sessions done", "\(d) Claude-Sitzungen fertig")))
        }
        if let n = f.claude?.cloudOpen, n > 0 {
            out.append(.init(tone: .info, symbol: "cloud", text: n == 1 ? L("1 cloud session open", "1 Cloud-Sitzung offen") : L("\(n) cloud sessions open", "\(n) Cloud-Sitzungen offen")))
        }
        if showCosts { out += costLines(f, hideNames: hideNames, locale: locale) }
        if showCosts, let u = f.savings?.usd, u >= 1, f.savings?.complete == true {
            out.append(.init(tone: .info, symbol: "leaf", text: L("Saved about $\(Int(u.rounded())) since auto-deploy went off", "Etwa \(Int(u.rounded())) $ gespart, seit Auto-Deploy aus ist")))
        }
        return out
    }

    /// How much of the error budget the failed deploys used: a goal of 99.9 % allows 0.1 % of them to fail, so 1 failure in
    /// 2,500 is 40 %. Nil for a goal of 100 % (no budget), bad numbers or nothing deployed.
    static func budgetUsed(goal: Double?, deploys: Int?, failures: Int?) -> Int? {
        guard let g = goal, g > 0, g < 100, let d = deploys, let f = failures, d >= 0, f >= 0, d + f > 0 else { return nil }
        let used = Double(f) / Double(d + f) / ((100 - g) / 100) * 100
        return used.isFinite ? Int(used.rounded()) : nil
    }

    /// The project that used most of its error budget, and how many more are over theirs.
    static func sloLine(_ s: PhoneFeed.SLO?, hideNames: Bool) -> Line? {
        guard let goal = s?.goalPercent else { return nil }
        let used = (s?.rows ?? []).compactMap { r in budgetUsed(goal: goal, deploys: r.deploys, failures: r.failures).map { (name: r.project, percent: $0) } }
        guard let worst = used.max(by: { $0.percent < $1.percent }) else { return nil }
        let g = String(format: "%g", goal), p = worst.percent
        let who = hideNames ? "" : worst.name.map { ", " + $0 } ?? ""
        let more = used.filter { $0.percent > 100 }.count - 1
        if p > 100 {
            let rest = more <= 0 ? "" : more == 1 ? L(", 1 more project over", ", 1 weiteres Projekt darüber") : L(", \(more) more projects over", ", \(more) weitere Projekte darüber")
            return Line(tone: .alert, symbol: "gauge.with.dots.needle.100percent",
                        text: L("SLO \(g) %: error budget used up (\(p) %\(who))", "SLO \(g) %: Fehlerbudget aufgebraucht (\(p) %\(who))") + rest)
        }
        return Line(tone: p >= 80 ? .warning : .info, symbol: "gauge.with.dots.needle.33percent",
                    text: L("SLO \(g) %: \(p) % of the error budget used\(who)", "SLO \(g) %: \(p) % des Fehlerbudgets verbraucht\(who)"))
    }

    /// The week's build cost with its trend, a day far above the usual, the dearest failure and the project lines over
    /// their budget (IDEEN-74 M 942, 944, 955, 975, 984). Nothing for what the Mac did not price.
    static func costLines(_ f: PhoneFeed, hideNames: Bool, locale: Locale = .current) -> [Line] {
        var out: [Line] = []
        let cur = f.costs?.currency
        if let usd = CostLogic.clean(f.costs?.usd), usd > 0, f.costs?.complete == true {
            let m = CostLogic.money(usd, currency: cur, locale: locale)
            let t = CostLogic.week(f.costs?.perDayUsd).flatMap { CostLogic.trend(now: $0.now, before: $0.before) }.map { " (" + CostLogic.says($0) + ")" } ?? ""
            out.append(.init(tone: .info, symbol: "dollarsign.circle", text: L("Builds, 7 days: \(m)\(t)", "Builds, 7 Tage: \(m)\(t)")))
        }
        if let r = CostLogic.spike(f.costs?.perDayUsd) {
            out.append(.init(tone: .warning, symbol: "chart.line.uptrend.xyaxis", text: CostLogic.spikeNote(r)))
        }
        if let d = CostLogic.dearestFailure(f.costs?.top), let u = d.failedUsd {
            let m = CostLogic.money(u, currency: cur, locale: locale), who = hideNames ? "" : " " + (d.name ?? "")
            out.append(.init(tone: .warning, symbol: "xmark.octagon", text: L("Dearest failure this week:\(who) \(m)", "Teuerster Fehler diese Woche:\(who) \(m)")))
        }
        let over = (f.budget?.lines ?? []).filter { CostLogic.light(percent: $0.percent) == .red }
        if !over.isEmpty {
            let n = over.count, names = hideNames ? "" : ": " + over.compactMap(\.name).joined(separator: ", ")
            out.append(.init(tone: .alert, symbol: "dollarsign.circle",
                             text: n == 1 ? L("1 budget line over\(names)", "1 Budgetlinie überschritten\(names)") : L("\(n) budget lines over\(names)", "\(n) Budgetlinien überschritten\(names)")))
        }
        return out
    }

    static func expiryWhat(_ kind: String?) -> String { kind == "tls" ? L("Certificate", "Zertifikat") : L("Domain", "Domain") }
    static func expiryWhen(_ left: Int) -> String {
        left <= 0 ? L("has run out", "ist abgelaufen") : left == 1 ? L("runs out tomorrow", "läuft morgen ab") : L("runs out in \(left) days", "läuft in \(left) Tagen ab")
    }

    /// The warning before a deploy: the Mac's scan found something that looks like a secret in this project's waiting
    /// changes. Nil without a fresh feed or a find. File names only, and none while names are hidden.
    static func secretNote(_ f: PhoneFeed, platform: String, name: String, hideNames: Bool, now: Date = Date()) -> String? {
        guard f.fresh(now: now), let p = f.secrets?.projects?.first(where: { $0.name == name && $0.platform?.lowercased() == platform.lowercased() }),
              let n = p.found, n > 0 else { return nil }
        let files = hideNames ? [] : p.files ?? []
        return (n == 1 ? L("The Mac found 1 possible secret in the waiting changes", "Der Mac hat 1 mögliches Geheimnis in den wartenden Änderungen gefunden")
                       : L("The Mac found \(n) possible secrets in the waiting changes", "Der Mac hat \(n) mögliche Geheimnisse in den wartenden Änderungen gefunden"))
            + (files.isEmpty ? "." : ": " + files.joined(separator: ", "))
    }

    /// When the certificate or the registration behind one of the project's domains runs out, soonest first. The Mac
    /// sends only the ten that run out next, so nil is "unknown", not "fine".
    static func domainNote(_ f: PhoneFeed, domains: [String], now: Date = Date()) -> String? {
        guard f.fresh(now: now) else { return nil }
        let names = domains.map(bareHost)
        let match = (f.domains?.list ?? []).filter { e in
            guard let h = e.host?.lowercased(), !h.isEmpty, e.daysLeft != nil else { return false }
            // A registration covers its subdomains; a certificate is for its own host.
            return names.contains { $0 == h || (e.kind == "registration" && $0.hasSuffix("." + h)) }
        }.min { ($0.daysLeft ?? 0) < ($1.daysLeft ?? 0) }
        guard let m = match, let left = m.daysLeft else { return nil }
        return "\(expiryWhat(m.kind)) \(expiryWhen(left))"
    }

    /// "https://shop.example.com:443/a" → "shop.example.com".
    private static func bareHost(_ d: String) -> String {
        String((d.components(separatedBy: "://").last ?? d).prefix { $0 != "/" && $0 != ":" }).lowercased()
    }

    /// The DNS problem of one of the project's domains, as the Mac's `deploys dns-check` found it. Nil is "no problem
    /// known", not "fine".
    static func dnsNote(_ f: PhoneFeed, domains: [String], now: Date = Date()) -> String? {
        guard f.fresh(now: now) else { return nil }
        let names = domains.map(bareHost)
        guard let d = f.dns?.list?.first(where: { names.contains($0.host?.lowercased() ?? "") }), let host = d.host else { return nil }
        switch d.state {
        case "none": return L("DNS: \(host) has no record", "DNS: \(host) hat keinen Eintrag")
        case "elsewhere":
            guard let to = d.pointsTo, !to.isEmpty else { return nil }
            let at = to.joined(separator: "/")
            return L("DNS: \(host) points at \(at), not at its host", "DNS: \(host) zeigt auf \(at), nicht auf seinen Anbieter")
        default: return nil
        }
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

    /// <showCosts>: false leaves out the budget, a day far above the usual and the month-end reminder (MDM `showCosts`).
    /// <admin>: the month-end reminder to check the bills is only for admins (MDM role admin, or no role set).
    static func items(_ f: PhoneFeed, hideNames: Bool, now: Date = Date(), calendar: Calendar = .current, showCosts: Bool = true, admin: Bool = false) -> [Item] {
        guard f.fresh(now: now) else { return [] }
        var out: [Item] = []
        // A session that has waited half an hour for an answer: told once a day.
        if let n = f.claude?.waiting30, n > 0 {
            let day = calendar.dateComponents([.year, .month, .day], from: now)
            out.append(Item(id: "claudewait:\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)",
                            text: n == 1 ? L("A Claude session has waited 30 minutes for you", "Eine Claude-Sitzung wartet seit 30 Minuten auf dich")
                                         : L("\(n) Claude sessions have waited 30 minutes for you", "\(n) Claude-Sitzungen warten seit 30 Minuten auf dich")))
        }
        for d in f.domains?.list ?? [] {
            guard let host = d.host, let left = d.daysLeft, let t = thresholds.filter({ left <= $0 }).min() else { continue }
            let who = hideNames ? "" : " " + host
            // The month it runs out is part of the id, so the host's next certificate or renewal is told again.
            let end = calendar.dateComponents([.year, .month], from: (f.atDate ?? now).addingTimeInterval(Double(left) * 86400))
            out.append(Item(id: "cert:\(host):\(t):\(end.year ?? 0)-\(end.month ?? 0)", text: "\(FeedWords.expiryWhat(d.kind))\(who) \(FeedWords.expiryWhen(left))"))
        }
        guard showCosts else { return out }
        let c = calendar.dateComponents([.year, .month], from: now)
        if f.budget?.over == true {
            // The 100 % step's id: "used up" and "over" are one step, told once a month.
            out.append(Item(id: String(format: "budget:%04d-%02d:100", c.year ?? 0, c.month ?? 0), text: L("Over the monthly budget", "Über dem Monatsbudget")))
        } else if let id = CostLogic.budgetNoteId(percent: f.budget?.percent, now: now, calendar: calendar), let t = CostLogic.budgetNote(percent: f.budget?.percent) {
            out.append(Item(id: id, text: t))   // 50 and 80 %, each once a month (IDEEN-74 M 950)
        }
        if let r = CostLogic.spike(f.costs?.perDayUsd), let day = f.deploys?.day {
            out.append(Item(id: "cost-spike:\(day)", text: CostLogic.spikeNote(r)))
        }
        if admin, CostLogic.monthEnd(now, calendar: calendar) {
            out.append(Item(id: String(format: "month-end:%04d-%02d", c.year ?? 0, c.month ?? 0), text: CostLogic.monthEndNote))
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

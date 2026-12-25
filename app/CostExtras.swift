// Deploy Center — why a project costs what it does, what bundling saved, and the month's line to its end.

import Foundation

enum CostExtras {
    /// "12 builds, about 4 min each"; without a known build time only the count. Nil without a build.
    static func why(builds: Int?, minutes: Int?) -> String? {
        guard let n = builds, n > 0 else { return nil }
        let count = n == 1 ? L("1 build", "1 Build") : L("\(n) builds", "\(n) Builds")
        guard let m = minutes, m > 0 else { return count }
        return count + L(", about \(m) min each", ", je etwa \(m) Min.")
    }

    /// The last `days` days: pull requests that went live and the builds that took them. With auto-deploy each
    /// merge would have built once, so the difference is about what bundling saved. Nil without a saving.
    static func bundled(_ entries: [JournalEntry], days: Int = 7, now: Date = Date()) -> (prs: Int, builds: Int)? {
        let from = now.addingTimeInterval(-Double(days) * 86_400)
        let took = entries.filter { $0.at >= from && ($0.kind == .live || $0.kind == .forced) && !($0.prs ?? []).isEmpty }
        let prs = WeekCardData.prsLive(took, days: days, now: now)
        return prs > took.count ? (prs, took.count) : nil
    }

    static func bundledText(prs: Int, builds: Int) -> String {
        L("Delivered bundled in 7 days: \(prs) PRs in " + plural(builds, "build", "builds") + ", about " + plural(prs - builds, "build", "builds") + " saved",
          "Gebündelt geliefert in 7 Tagen: \(prs) PRs in " + plural(builds, "Build", "Builds") + ", etwa " + plural(prs - builds, "Build", "Builds") + " gespart")
    }

    /// The deploys speed mode started in the last `days` days: its journal's "deploy" lines "platform/name started …".
    static func speedStarted(_ entries: [SpeedJournalEntry], days: Int = 7, now: Date = Date()) -> [(platform: String, name: String)] {
        guard let re = try? NSRegularExpression(pattern: #"^([^/\s]+)/(\S+) started(?=$|:| ->)"#) else { return [] }
        let from = now.timeIntervalSince1970 - Double(days) * 86_400
        return entries.compactMap { e in
            guard e.kind == "deploy", e.at >= from, let t = e.text,
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let p = Range(m.range(at: 1), in: t), let n = Range(m.range(at: 2), in: t) else { return nil }
            return (String(t[p]), String(t[n]))
        }
    }

    /// "Speed mode started 4 deploys in 7 days, about $1.20"; nil when it started none. Only Vercel builds have a price.
    static func speedText(_ started: [(platform: String, name: String)], perBuild: (String) -> Double?, money: (Double) -> String) -> String? {
        guard !started.isEmpty else { return nil }
        let prices = started.compactMap { $0.platform.lowercased() == "vercel" ? perBuild($0.name) : nil }
        let n = started.count
        var out = n == 1 ? L("Speed mode started 1 deploy in 7 days", "Der Speed-Modus hat in 7 Tagen 1 Deploy ausgelöst")
            : L("Speed mode started \(n) deploys in 7 days", "Der Speed-Modus hat in 7 Tagen \(n) Deploys ausgelöst")
        if !prices.isEmpty {
            out += L(", about ", ", etwa ") + money(prices.reduce(0, +))
            if prices.count < started.count {
                out += L(" (\(prices.count) of them with a known price)", " (\(prices.count) davon mit bekanntem Preis)")
            }
        }
        return out
    }

    /// The average build cost of the last seven whole days; nil without one, or nothing spent.
    static func pace(_ days: [Costs.Day], today: String) -> Double? {
        let whole = days.filter { $0.day < today }.suffix(7)
        guard !whole.isEmpty else { return nil }
        let p = whole.map(\.build).reduce(0, +) / Double(whole.count)
        return p > 0 ? p : nil
    }

    /// The days after today to the end of the month, at today's forecast pace (`dailyAverage` of the last week).
    static func rest(today: String, daysInMonth: Int) -> [String] {
        guard today.count == 10, let d = Int(today.suffix(2)), d < daysInMonth else { return [] }
        return ((d + 1)...daysInMonth).map { today.prefix(8) + String(format: "%02d", $0) }.map(String.init)
    }

    /// Did the last week cost more than the one before? The same line as the ↑ beside the sum (above +5 %). Pure.
    static func costsRose(_ trend: Double?) -> Bool { trend.map { CostInsights.arrow($0) == "↑" } ?? false }

    static func whyPrompt(_ projects: [(name: String, build: Double, builds: Int?)], rose: Bool) -> String {
        let lines = projects.map { "- \($0.name): $\(String(format: "%.2f", $0.build))" + ($0.builds.map { ", \($0) builds" } ?? "") }.joined(separator: "\n")
        guard rose else {
            return L("Where does the money of my Vercel builds go? The most expensive projects of the last days:\n\(lines)\nLook at their recent commits (git log in the local checkouts or gh) and tell me what they cost this much for and what to change.",
                     "Wofür geht das Geld meiner Vercel-Builds drauf? Die teuersten Projekte der letzten Tage:\n\(lines)\nSieh dir ihre letzten Commits an (git log in den lokalen Checkouts oder gh) und sag mir, wofür sie so viel kosten und was zu ändern ist.")
        }
        return L("My Vercel build costs went up. The most expensive projects of the last days:\n\(lines)\nLook at their recent commits (git log in the local checkouts or gh) and tell me why they cost more and what to change.",
                 "Meine Vercel-Build-Kosten sind gestiegen. Die teuersten Projekte der letzten Tage:\n\(lines)\nSieh dir ihre letzten Commits an (git log in den lokalen Checkouts oder gh) und sag mir, warum sie teurer sind und was zu ändern ist.")
    }
}

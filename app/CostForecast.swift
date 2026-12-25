// Deploy Center — per-project month forecast with a limit warning, and "what would this project
// cost on another host" from the build minutes the savings report already has. Pure rules first
// (tested in tests/app/insights.swift), the views after. Nothing here starts a build.

import SwiftUI

enum CostForecast {
    struct Line: Equatable {
        let name: String
        /// The 7 days scaled to the days of this month.
        let month: Double
        let budget: Double?
        /// The month's forecast over the budget; nil without a budget or below it.
        var over: Double? { budget.flatMap { month > $0 ? month - $0 : nil } }
        /// 0…1.5: how much of the budget the forecast uses.
        var share: Double? { budget.flatMap { $0 > 0 ? min(month / $0, 1.5) : nil } }
    }

    /// The month's build costs, one rule for every place that shows it: what the month already cost
    /// (when the data reaches back to the 1st) plus the pace of the last 7 whole days times the days
    /// the data does not hold (the billing answer ends yesterday, and a day it could not read is
    /// missing, not free). Without the 1st in the data: the pace times the real days of the month.
    /// Days are UTC like the billing data. Nil without a whole day to take a pace from.
    nonisolated static func monthEstimate(_ days: [Costs.Day], today: String) -> Double? {
        // The last 7 whole days by date, whatever order the data came in.
        let whole = days.filter { $0.day < today }.sorted { $0.day < $1.day }.suffix(7)
        guard !whole.isEmpty else { return nil }
        let pace = whole.map(\.build).reduce(0, +) / Double(whole.count)
        let dim = daysIn(today)
        let month = String(today.prefix(7))
        guard days.contains(where: { $0.day == month + "-01" }) else { return pace * Double(dim) }
        let known = days.filter { $0.day.hasPrefix(month) && $0.day <= today }
        return known.map(\.build).reduce(0, +) + pace * Double(max(0, dim - known.count))
    }

    /// Days in the month of a "yyyy-MM-dd" day (UTC); 30 when unreadable.
    nonisolated static func daysIn(_ day: String) -> Int {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count >= 2 else { return 30 }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let d = cal.date(from: DateComponents(year: p[0], month: p[1], day: 1)), let r = cal.range(of: .day, in: .month, for: d) else { return 30 }
        return r.count
    }

    /// The forecast per project, the dearest first. Budgets are monthly, by `BudgetKey`.
    static func lines(_ c: Costs, budgets: [String: Double], daysInMonth: Int, today: String? = nil) -> [Line] {
        c.projects.filter { $0.build > 0 && $0.build.isFinite }
            .map { Line(name: $0.name, month: month(of: $0.build, costs: c, daysInMonth: daysInMonth, today: today),
                        budget: budgets[BudgetKey.key(platform: "vercel", name: $0.name)]) }
            .sorted { $0.month > $1.month }
    }

    /// One project's month: its share of the week's builds, of the month the sheet's header shows
    /// (`monthEstimate`), so the lines add up to it. Without daily data: the week's pace.
    static func month(of week: Double, costs c: Costs, daysInMonth: Int, today: String? = nil) -> Double {
        let all = c.projects.map(\.build).filter { $0 > 0 && $0.isFinite }.reduce(0, +)
        if all > 0, let total = monthEstimate(c.days, today: today ?? CostsSheet.today()) { return week / all * total }
        return week / 7 * Double(daysInMonth)
    }

    /// The lines the card shows: every one over its budget first, then the dearest, `limit` in all
    /// (more only when more are over).
    static func shown(_ lines: [Line], limit: Int = 6) -> [Line] {
        let over = lines.filter { $0.over != nil }
        return over + lines.filter { $0.over == nil }.prefix(max(0, limit - over.count))
    }

    /// The warning for a line over its budget, e.g. "≈ $12.00 over the budget of $30.00".
    static func warning(_ l: Line, money: (Double) -> String = { uiMoney($0) }) -> String? {
        guard let over = l.over, let b = l.budget else { return nil }
        return L("≈ \(money(over)) over the budget of \(money(b))", "≈ \(money(over)) über dem Budget von \(money(b))")
    }
}

enum PlatformSwitch {
    struct Option: Equatable {
        let name: String
        let from: String
        let to: String
        /// Build minutes a month at the current pace.
        let minutes: Double
        let costNow: Double
        let costThere: Double
        var difference: Double { costThere - costNow }
        var id: String { from + "/" + name }
    }

    /// The price of a build minute per host (`vercel`, `render`), from ~/.config/deploys/prices.json.
    static func rates(_ data: Data?) -> [String: Double] {
        guard let data, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: Double] = [:]
        for h in ["vercel", "render"] { if let v = o[h + "UsdPerMinute"] as? Double, v > 0, v.isFinite { out[h] = v } }
        return out
    }

    /// prices.json read once; the card used to read the file at every redraw.
    private static let pricesLock = NSLock()
    nonisolated(unsafe) private static var cachedPrices: (stamp: Date?, data: Data?)?
    static func pricesData() -> Data? {
        pricesLock.lock(); defer { pricesLock.unlock() }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: pricesURL.path))?[.modificationDate] as? Date
        if let c = cachedPrices, c.stamp == stamp { return c.data }
        let d = try? Data(contentsOf: pricesURL)
        cachedPrices = (stamp, d)
        return d
    }

    /// In the config folder every other setting uses: `DEPLOYS_CONFIG` when set, else `~/.config/deploys`.
    static var pricesURL: URL {
        let dir = ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys")
        return dir.appendingPathComponent("prices.json")
    }

    /// Per project with minutes and a price for both hosts. A project without them is left out: no guessing.
    static func options(_ r: SimulateReport, rates: [String: Double]) -> [Option] {
        guard r.days > 0 else { return [] }
        return r.projects.compactMap { row in
            guard row.problem == nil, let avg = row.avgBuildMinutes, avg > 0, row.pushes > 0,
                  let now = rates[row.platform],
                  let other = (row.platform == "vercel" ? "render" : (row.platform == "render" ? "vercel" : nil)),
                  let there = rates[other] else { return nil }
            let minutes = row.pushes / r.days * 30 * avg
            return Option(name: row.name, from: row.platform, to: other, minutes: minutes, costNow: minutes * now, costThere: minutes * there)
        }.sorted { abs($0.difference) > abs($1.difference) }
    }
}

/// The currency the forecast card shows. The prices stay in USD; another currency is converted at
/// `eurPerUsd` (`gbpPerUsd`, `chfPerUsd`, `jpyPerUsd`) from prices.json, or a rough built-in rate
/// without it. Chosen in the card, kept in the user defaults.
enum CostMoney {
    static let key = "costCurrency"
    /// The currency every price, budget and goal is kept in.
    static let base = "USD"
    static let codes = [base, "EUR", "GBP", "CHF", "JPY"]
    private static let fallback = ["EUR": 0.92, "GBP": 0.79, "CHF": 0.88, "JPY": 150.0]
    /// The chosen code when the app knows it, else USD.
    static func code(_ chosen: String) -> String { codes.contains(chosen) ? chosen : base }
    static func rate(_ code: String, prices: Data?) -> Double {
        guard let base = fallback[code] else { return 1 }
        return fromPrices(code, prices) ?? base
    }
    private static func fromPrices(_ code: String, _ prices: Data?) -> Double? {
        guard let prices, let o = try? JSONSerialization.jsonObject(with: prices) as? [String: Any],
              let v = o[code.lowercased() + "PerUsd"] as? Double, v > 0, v.isFinite else { return nil }
        return v
    }
    /// True when the rate of a foreign currency is the built-in rough one: prices.json has no `<code>PerUsd` for it.
    static func isEstimated(_ code: String, prices: Data?) -> Bool { fallback[code] != nil && fromPrices(code, prices) == nil }
    static func format(_ usd: Double, code: String, prices: Data?) -> String {
        uiMoney(usd * rate(code, prices: prices), code: code)
    }
}

extension CostForecast {
    /// The monthly cost of the projects on Render, from the simulation's build minutes and the
    /// price per minute. Left out without a price or minutes: no guessing.
    static func renderLines(_ r: SimulateReport, rates: [String: Double]) -> [(name: String, month: Double)] {
        guard r.days > 0, let rate = rates["render"] else { return [] }
        return r.projects.compactMap { row in
            guard row.platform == "render", row.problem == nil, let avg = row.avgBuildMinutes, avg > 0, row.pushes > 0 else { return nil }
            return (row.name, row.pushes / r.days * 30 * avg * rate)
        }.sorted { $0.month > $1.month }
    }
}

/// In the costs sheet: the month forecast per project and what a move would cost.
struct CostForecastCard: View {
    let costs: Costs
    /// Read by the sheet, which also edits them.
    let budgets: [String: Double]
    @ObservedObject private var savings = SavingsModel.shared
    @AppStorage(CostMoney.key) private var currency = CostMoney.base
    /// The history is read once, off the main thread, not on every redraw.
    @State private var bundled: (prs: Int, builds: Int)?
    @State private var speedStarted: [(platform: String, name: String)] = []
    @State private var history: [JournalEntry] = []

    var body: some View {
        let days = CostsSheet.daysInMonth(CostsSheet.today())
        let lines = CostForecast.shown(CostForecast.lines(costs, budgets: budgets, daysInMonth: days))
        let prices = PlatformSwitch.pricesData()
        let rates = PlatformSwitch.rates(prices)
        let money: (Double) -> String = { CostMoney.format($0, code: currency, prices: prices) }
        let moves = savings.simulation.map { PlatformSwitch.options($0, rates: rates) }?.prefix(3) ?? []
        let renders = savings.simulation.map { CostForecast.renderLines($0, rates: rates) }?.prefix(4) ?? []
        if !lines.isEmpty || !renders.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Forecast for the month", "Prognose für den Monat")).font(.caption).foregroundStyle(.secondary)
                ForEach(lines, id: \.name) { l in
                    HStack {
                        if l.over != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText).accessibilityHidden(true) }
                        Text(Demo.mask(l.name)).lineLimit(1)
                        Spacer()
                        if let w = CostForecast.warning(l, money: money) { Text(w).font(.caption).foregroundStyle(Color.warningText) }
                        Text("≈ " + money(l.month)).monospacedDigit()
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                    if let why = CostInsights.cause(l.name, costs: costs, journal: history, money: money) {
                        Text(why).font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(renders), id: \.name) { r in
                    HStack {
                        Text(Demo.mask(r.name)).lineLimit(1)
                        Text("Render").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("≈ " + money(r.month)).monospacedDigit()
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
                if let b = bundled {
                    Text(CostExtras.bundledText(prs: b.prs, builds: b.builds)).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                }
                if let t = CostExtras.speedText(speedStarted, perBuild: { costs.perBuild($0) }, money: money) {
                    Text(t).font(.caption).foregroundStyle(.secondary)
                }
                if !moves.isEmpty {
                    Text(L("On the other host (estimate, your prices per build minute)", "Beim anderen Host (Schätzung, deine Preise je Build-Minute)")).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                    ForEach(Array(moves), id: \.id) { m in
                        HStack {
                            Text(Demo.mask(m.name)).lineLimit(1)
                            Spacer()
                            Text(m.to.capitalized + " ≈ " + money(m.costThere) + " (" + (m.difference >= 0 ? "+" : "−") + money(abs(m.difference)) + ")").monospacedDigit()
                        }
                        .font(.callout).accessibilityElement(children: .combine)
                    }
                }
            }
            .task {
                let list = await Task.detached { Journal.load(limit: 500) }.value
                history = list
                bundled = CostExtras.bundled(list)
                let speed = await Task.detached { SpeedStats.entries(from: Date().addingTimeInterval(-7 * 86_400)) }.value
                speedStarted = CostExtras.speedStarted(speed)
            }
        }
    }
}

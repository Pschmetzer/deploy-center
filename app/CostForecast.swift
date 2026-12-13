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
    /// still to come. Without the 1st in the data: the pace times the real days of the month.
    /// Days are UTC like the billing data. Nil without a whole day to take a pace from.
    nonisolated static func monthEstimate(_ days: [Costs.Day], today: String) -> Double? {
        let whole = days.filter { $0.day < today }.suffix(7)
        guard !whole.isEmpty else { return nil }
        let pace = whole.map(\.build).reduce(0, +) / Double(whole.count)
        let dim = daysIn(today)
        let month = String(today.prefix(7))
        guard days.contains(where: { $0.day == month + "-01" }), let dom = Int(today.suffix(2)) else { return pace * Double(dim) }
        let spent = days.filter { $0.day.hasPrefix(month) && $0.day <= today }.map(\.build).reduce(0, +)
        return spent + pace * Double(max(0, dim - dom))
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
    static func lines(_ c: Costs, budgets: [String: Double], daysInMonth: Int) -> [Line] {
        c.projects.filter { $0.build > 0 && $0.build.isFinite }
            .map { Line(name: $0.name, month: $0.build / 7 * Double(daysInMonth), budget: budgets[BudgetKey.key(platform: "vercel", name: $0.name)]) }
            .sorted { $0.month > $1.month }
    }

    /// The warning for a line over its budget, e.g. "≈ $12.00 over the budget of $30.00".
    static func warning(_ l: Line) -> String? {
        guard let over = l.over, let b = l.budget else { return nil }
        let usd = FloatingPointFormatStyle<Double>.Currency(code: "USD").locale(uiLocale)
        return L("≈ \(over.formatted(usd)) over the budget of \(b.formatted(usd))", "≈ \(over.formatted(usd)) über dem Budget von \(b.formatted(usd))")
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
    nonisolated(unsafe) private static var cachedPrices: (stamp: Date?, data: Data?)?
    static func pricesData() -> Data? {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: pricesURL.path))?[.modificationDate] as? Date
        if let c = cachedPrices, c.stamp == stamp { return c.data }
        let d = try? Data(contentsOf: pricesURL)
        cachedPrices = (stamp, d)
        return d
    }

    static var pricesURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys/prices.json") }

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

/// The currency the forecast card shows. The prices stay in USD; EUR is converted at `eurPerUsd`
/// from prices.json (0.92 without it). Chosen in the card, kept in the user defaults.
enum CostMoney {
    static let key = "costCurrency"
    static func rate(_ code: String, prices: Data?) -> Double {
        guard code == "EUR" else { return 1 }
        if let prices, let o = try? JSONSerialization.jsonObject(with: prices) as? [String: Any],
           let v = o["eurPerUsd"] as? Double, v > 0, v.isFinite { return v }
        return 0.92
    }
    static func format(_ usd: Double, code: String, prices: Data?) -> String {
        (usd * rate(code, prices: prices)).formatted(FloatingPointFormatStyle<Double>.Currency(code: code).locale(uiLocale))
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
    @State private var budgets = ProjectBudgets.all()
    @ObservedObject private var savings = SavingsModel.shared
    @AppStorage(CostMoney.key) private var currency = "USD"
    /// The history is read once, off the main thread, not on every redraw.
    @State private var bundled: (prs: Int, builds: Int)?

    var body: some View {
        let days = CostsSheet.daysInMonth(CostsSheet.today())
        let lines = CostForecast.lines(costs, budgets: budgets, daysInMonth: days).prefix(6)
        let prices = PlatformSwitch.pricesData()
        let rates = PlatformSwitch.rates(prices)
        let money: (Double) -> String = { CostMoney.format($0, code: currency, prices: prices) }
        let moves = savings.simulation.map { PlatformSwitch.options($0, rates: rates) }?.prefix(3) ?? []
        let renders = savings.simulation.map { CostForecast.renderLines($0, rates: rates) }?.prefix(4) ?? []
        if !lines.isEmpty || !renders.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(L("Forecast for the month", "Prognose für den Monat")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker(L("Currency", "Währung"), selection: $currency) { Text("USD").tag("USD"); Text("EUR").tag("EUR") }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 100)
                }
                ForEach(Array(lines), id: \.name) { l in
                    HStack {
                        if l.over != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText).accessibilityHidden(true) }
                        Text(Demo.mask(l.name)).lineLimit(1)
                        Spacer()
                        if let w = CostForecast.warning(l) { Text(w).font(.caption).foregroundStyle(Color.warningText) }
                        Text("≈ " + money(l.month)).monospacedDigit()
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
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
                bundled = CostExtras.bundled(list)
            }
        }
    }
}

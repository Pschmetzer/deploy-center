// Deploy Center — small cost helpers for the costs sheet: a 7-day sparkline, a budget per project
// with a traffic light, the "what if one deploy a day" estimate and a Markdown report. Pure rules
// first (tested in tests/app-tests.swift), the views after.

import SwiftUI

enum CostInsights {
    enum Light: String { case green, yellow, red }

    /// A project's pace for a month: its 7 days scaled to 30.
    static func monthly(week: Double) -> Double { week / 7 * 30 }

    /// Green up to 80 % of the budget, yellow up to the budget, red above. Nil without a budget.
    static func light(week: Double, budget: Double) -> Light? { light(month: monthly(week: week), budget: budget) }

    /// The same for a month already estimated (the forecast's), so the dot and the warning agree.
    static func light(month: Double, budget: Double) -> Light? {
        guard budget > 0, month.isFinite else { return nil }
        let r = month / budget
        return r <= 0.8 ? .green : (r <= 1 ? .yellow : .red)
    }

    /// What the builds of the week would have cost with at most one build per project and day.
    /// Only for projects whose builds were all counted (`perBuild`), so it never guesses.
    static func onceADaySaving(_ c: Costs) -> Double {
        c.projects.reduce(0) { sum, p in
            guard let n = p.builds, n > 7, let per = c.perBuild(p.name) else { return sum }
            return sum + Double(n - 7) * per
        }
    }

    /// The month's usage (all services, not only builds) against the usage credit the plan includes, which the
    /// billing data does not subtract (Vercel Pro: $20). An estimate at the pace of the last 7 whole days; nil
    /// without a credit set or a whole day to go by.
    static func creditLine(credit: Double, days: [Costs.Day], today: String,
                           money: (Double) -> String = { uiMoney($0) }) -> (text: String, over: Bool)? {
        let usage = days.map { Costs.Day(day: $0.day, total: $0.total, build: $0.total) }
        guard credit > 0, credit.isFinite, let month = CostForecast.monthEstimate(usage, today: today), month.isFinite else { return nil }
        if month > credit {
            return (L("After the included credit: ≈ \(money(month - credit)) over it this month (usage ≈ \(money(month)), credit \(money(credit)))",
                      "Nach Guthaben: ≈ \(money(month - credit)) über dem Inklusivbetrag in diesem Monat (Nutzung ≈ \(money(month)), Guthaben \(money(credit)))"), true)
        }
        return (L("Within the included credit: usage ≈ \(money(month)) of \(money(credit)) this month",
                  "Im Inklusivbetrag: Nutzung ≈ \(money(month)) von \(money(credit)) in diesem Monat"), false)
    }

    /// What this Mac's history knows about a project on the day its cost jumped (`day` in UTC, "2026-11-01").
    static func spikeWhy(_ list: [JournalEntry], project: String?, day: String) -> String? {
        guard let project else { return nil }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withFullDate]
        let outcomes = JournalStats.outcomes(list).filter { $0.platform.lowercased() == "vercel" && $0.name == project && iso.string(from: $0.at) == day }
        if outcomes.isEmpty { return L("No deploy of it from this Mac that day: look for pushes or starts in the dashboard.",
                                       "An dem Tag kein Deploy davon von diesem Mac: nach Pushes oder Starts im Dashboard sehen.") }
        let failed = outcomes.filter { $0.result == "failed" }.count
        return L("This Mac's history that day: \(plural(outcomes.count, "deploy", "deploys")) of it, \(failed) failed.",
                 "Im Verlauf dieses Macs an dem Tag: \(plural(outcomes.count, "Deploy", "Deploys")) davon, \(failed) fehlgeschlagen.")
    }

    /// What the failed Vercel builds since `since` cost (failed × an average build), for the costs sheet.
    /// Only projects whose price per build is known are counted; nil when nothing failed or nothing is priced.
    static func failedBuildCost(_ list: [JournalEntry], since: Date, perBuild: (String) -> Double?) -> (count: Int, usd: Double)? {
        let f = JournalStats.costlyFailures(list.filter { $0.at >= since }, perBuild: perBuild)
        let usd = f.map(\.usd).reduce(0, +), n = f.map(\.failed).reduce(0, +)
        return n > 0 && usd.isFinite && usd > 0 ? (n, usd) : nil
    }

    /// Why a project costs what it costs: its builds of the week, what one costs, and how many failed
    /// in this Mac's history. Nil without a counted build.
    static func cause(_ name: String, costs c: Costs, journal: [JournalEntry], now: Date = Date(), money: (Double) -> String) -> String? {
        guard let p = c.projects.first(where: { $0.name == name }), let n = p.builds, n > 0 else { return nil }
        var parts = [plural(n, L("build", "Build"), L("builds", "Builds")) + L(" in 7 days", " in 7 Tagen")]
        if let each = c.perBuild(name) { parts.append(L("\(money(each)) each", "je \(money(each))")) }
        let from = now.addingTimeInterval(-7 * 86_400)
        let failed = JournalStats.outcomes(journal.filter { $0.at >= from }).filter { $0.kind == .failed && $0.name == name && $0.platform.lowercased() == "vercel" }.count
        if failed > 0 { parts.append(L("\(failed) failed", "\(failed) fehlgeschlagen")) }
        return parts.joined(separator: " · ")
    }

    /// The last 7 days against the 7 before: the change in percent, nil with fewer than 14 days or a
    /// previous week without cost (a percentage of nothing says nothing).
    /// With `today`, the unfinished current day is left out (it would always look like a drop).
    static func trend(_ days: [Costs.Day], today: String? = nil) -> Double? {
        var days = days
        if let t = today, days.last?.day == t { days.removeLast() }
        guard days.count >= 14 else { return nil }
        let recent = days.suffix(7).map(\.build).reduce(0, +)
        let before = days.suffix(14).prefix(7).map(\.build).reduce(0, +)
        guard before > 0, recent.isFinite, before.isFinite else { return nil }
        return (recent - before) / before * 100
    }
    /// ↑ above +5 %, ↓ below −5 %, else →.
    static func arrow(_ pct: Double) -> String { pct > 5 ? "↑" : (pct < -5 ? "↓" : "→") }

    /// The last `n` days' build costs, oldest first, for the sparkline.
    static func series(_ days: [Costs.Day], _ n: Int = 7) -> [Double] { days.suffix(n).map(\.build) }

    /// A name inside a Markdown table cell: `|` would split the cell, a line break would end the row.
    static func mdCell(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }

    /// A Markdown report of the costs; project names are included only when `names` is true.
    static func report(_ c: Costs, budget: Double, today: String, names: Bool = true) -> String {
        let usd = FloatingPointFormatStyle<Double>.Currency(code: CostMoney.base).locale(uiLocale)
        var out = ["# " + L("Build costs", "Build-Kosten") + " — " + today, ""]
        out.append(L("Last 7 days: ", "Letzte 7 Tage: ") + c.week.formatted(usd))
        out.append(L("≈ per month at this pace: ", "≈ pro Monat bei diesem Tempo: ") + (CostForecast.monthEstimate(c.days, today: today) ?? monthly(week: c.week)).formatted(usd))
        if budget > 0 { out.append(L("Monthly budget: ", "Monatsbudget: ") + budget.formatted(usd)) }
        out += ["", "| " + L("Project", "Projekt") + " | " + L("Builds", "Builds") + " | USD |", "| --- | ---: | ---: |"]
        for (i, p) in c.projects.filter({ $0.build > 0 }).sorted(by: { $0.build > $1.build }).enumerated() {
            out.append("| " + (names ? mdCell(p.name) : "#\(i + 1)") + " | " + (p.builds.map(String.init) ?? "–") + " | " + p.build.formatted(usd) + " |")
        }
        return out.joined(separator: "\n") + "\n"
    }
}

extension Costs {
    /// The build costs of the 7 days, as the sheet's total shows.
    var weekTotal: Double { days.suffix(7).map(\.build).reduce(0, +) }
}

extension Store {
    /// The budget light of a Vercel project, worked out as the costs sheet does; nil without a budget or costs.
    func budgetLight(_ i: Item) -> (light: CostInsights.Light, budget: Double)? {
        guard i.platform == .vercel, let b = projectBudget(i), let c = costs,
              let p = c.projects.first(where: { $0.name == i.name }) else { return nil }
        let month = CostForecast.month(of: p.build, costs: c, daysInMonth: CostsSheet.daysInMonth(CostsSheet.today()))
        return CostInsights.light(month: month, budget: b).map { ($0, b) }
    }
}

/// The traffic-light mark of a project budget: a shape of its own per state, not only a colour.
struct BudgetLightMark: View {
    let light: CostInsights.Light
    let budget: Double
    var body: some View {
        Image(systemName: light == .green ? "checkmark.circle.fill" : (light == .yellow ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill"))
            .foregroundStyle(light == .green ? Color.good : (light == .yellow ? Color.orange : Color.red)).imageScale(.small)
            .help(L("Budget \(uiMoney(budget)) a month", "Budget \(uiMoney(budget)) im Monat"))
            .accessibilityLabel(light == .green ? L("within budget", "im Budget") : (light == .yellow ? L("near the budget", "nahe am Budget") : L("over budget", "über dem Budget")))
    }
}

struct Sparkline: View {
    let values: [Double]
    var code = CostMoney.base
    var body: some View {
        GeometryReader { g in
            let top = max(values.max() ?? 0, 0.0001)
            Path { p in
                for (i, v) in values.enumerated() {
                    let pt = CGPoint(x: values.count > 1 ? g.size.width * CGFloat(i) / CGFloat(values.count - 1) : 0,
                                     y: g.size.height * (1 - CGFloat(v / top)))
                    i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                }
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 70, height: 18)
        .accessibilityLabel(L("Build costs, last 7 days", "Build-Kosten, letzte 7 Tage"))
        .accessibilityValue(values.map { uiMoney($0, code: CostMoney.code(code)) }.joined(separator: ", "))
    }
}

/// The one way a project budget is keyed: "<platform>/<name>". Older versions wrote a bare name (costs sheet)
/// or "<platform>/<id>" (project menu); `migrate` and `Store.projectBudget` still read those.
enum BudgetKey {
    nonisolated static func key(platform: String, name: String) -> String { "\(platform)/\(name)" }
    /// Bare names (no "/") were Vercel projects from the costs sheet.
    nonisolated static func migrate(_ d: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (k, v) in d { out[k.contains("/") ? k : key(platform: "vercel", name: k)] = v }
        return out
    }
}

/// One dot per project that has a budget: green, yellow, red. The budgets live in the app's defaults.
enum ProjectBudgets {
    static let key = "projectBudgets"
    static func all() -> [String: Double] {
        let raw = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
        let m = BudgetKey.migrate(raw)
        if m != raw { UserDefaults.standard.set(m, forKey: key) }
        return m
    }
    static func write(_ d: [String: Double]) { UserDefaults.standard.set(d, forKey: key) }
    /// A Vercel project's budget by name (the costs sheet only knows names).
    static func set(_ name: String, _ value: Double) {
        var d = all(); let k = BudgetKey.key(platform: "vercel", name: name)
        if value > 0, value.isFinite { d[k] = value } else { d.removeValue(forKey: k) }
        write(d)
    }
    static func value(name: String) -> Double? { all()[BudgetKey.key(platform: "vercel", name: name)] }
}

struct ProjectBudgetEditor: View {
    let name: String
    var onSave: () -> Void = {}
    // The text is bound as a String and parsed on save: a number-format field only commits on Return or focus loss,
    // and a click on "Save" does not take the focus away on the Mac, so the old value would be stored.
    @State private var text = ""
    @State private var unreadable = false
    /// What the person typed, read like the budget alert of the main window (`ContentView.parseBudget`), with a currency sign or
    /// ",-" around it: "50 $", "50,- ", "1.000 €". Empty = 0 (no budget); nil = not an amount, the old budget stays. Pure.
    static func parseBudget(_ text: String) -> Double? {
        let sign = #"(US\$|\$|€|£|USD|EUR)"#
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return 0 }
        for pattern in ["^\(sign)\\s*|\\s*\(sign)$", "[.,][-–—]$"] {
            t = t.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ContentView.parseBudget(t)
    }
    private func save() {
        guard let v = Self.parseBudget(text) else { unreadable = true; return }
        ProjectBudgets.set(name, v); onSave()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Monthly budget for this project (0 = none)", "Monatsbudget für dieses Projekt (0 = keins)")).font(.caption)
            TextField("0", text: $text).frame(width: 140).onSubmit { save() }.onChange(of: text) { unreadable = false }
            if unreadable {
                Text(L("That is no amount – the budget is unchanged", "Das ist kein Betrag – das Budget bleibt, wie es war"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            Button(L("Save", "Sichern")) { save() }
        }
        .padding(12).onAppear {
            let v = ProjectBudgets.value(name: name) ?? 0
            let f = NumberFormatter(); f.locale = uiLocale; f.numberStyle = .decimal; f.maximumFractionDigits = 2
            text = v > 0 ? (f.string(from: NSNumber(value: v)) ?? "") : ""
        }
    }
}

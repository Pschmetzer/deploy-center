// Deploy Center — The costs sheet and the saving picture that can be shared from it.

import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers

/// What VoiceOver's chart reader (Audio Graphs) gets: one value per day.
struct CostChartDescriptor: AXChartDescriptorRepresentable {
    let days: [Costs.Day]
    var money: (Double) -> String = { uiMoney($0) }
    func makeChartDescriptor() -> AXChartDescriptor {
        let x = AXCategoricalDataAxisDescriptor(title: L("Day", "Tag"), categoryOrder: days.map(\.day))
        let top = max(1, days.map(\.build).max() ?? 1)
        let y = AXNumericDataAxisDescriptor(title: "USD", range: 0...top, gridlinePositions: []) { money($0) }
        let series = AXDataSeriesDescriptor(name: L("Build costs", "Build-Kosten"), isContinuous: false,
                                            dataPoints: days.map { .init(x: $0.day, y: $0.build) })
        return AXChartDescriptor(title: L("Vercel build costs per day", "Vercel-Build-Kosten pro Tag"),
                                 summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
    }
}

extension Costs.Project {
    /// The list id: platform and name (the costs are Vercel's today, so a name alone would clash the day another host brings the same one).
    var rowID: String { "vercel/" + name }
}

struct CostsSheet: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let costs: Costs
    @Environment(\.dismiss) private var dismiss
    @State private var hovered: String?
    @State private var sharing = false
    @State private var reportCopied = false
    @State private var saveError: String?
    /// 7 or 14 days for the chart (the billing data holds 14).
    @AppStorage("costsSpan") private var span = 14
    @State private var editing: String?
    @State private var budgets = ProjectBudgets.all()
    @State private var machines: [String: BuildMachine] = [:]
    /// What the week's failed builds cost; the history is read off the main thread, not in the body.
    @State private var failedCost: (count: Int, usd: Double)?
    /// The history, read once for the sheet; nil until it is there (no "no deploy that day" before it is read).
    @State private var history: [JournalEntry]?
    /// The display currency, for everything on the sheet. Budgets are entered in USD.
    @AppStorage(CostMoney.key) private var currency = CostMoney.base
    private var rate: Double { CostMoney.rate(currency, prices: PlatformSwitch.pricesData()) }
    private func money(_ usd: Double) -> String { uiMoney(usd * rate, code: CostMoney.code(currency)) }
    /// Settings → Costs; 0 = no budget, then neither the line nor the sentence.
    @AppStorage("monthlyBudget") private var budget = 0.0
    @AppStorage("includedCredit") private var includedCredit = 0.0
    /// Today as the billing data names days (UTC).
    static func today() -> String { UTCDay.formatter.string(from: Date()) }
    private var last7: [Costs.Day] { Array(costs.days.suffix(7)) }

    /// "2026-11-01" → "Nov 1" on a month's first day (and for the first bar), else "2".
    static func axisLabel(_ day: String, first: Bool) -> String {
        guard let d = UTCDay.formatter.date(from: day) else { return String(day.suffix(2)) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let n = cal.component(.day, from: d)
        guard first || n == 1 else { return "\(n)" }
        var style = Date.FormatStyle(date: .omitted, time: .omitted).month(.abbreviated).day()
        style.timeZone = cal.timeZone
        style.locale = Locale(identifier: isGerman ? "de_DE" : "en_US")
        return d.formatted(style)
    }
    private var average: Double { Self.dailyPace(costs.days, today: Self.today()) }

    /// Build costs per day at the current pace: the last 7 whole days. Today is not over yet and
    /// would pull the average down.
    static func dailyPace(_ days: [Costs.Day], today: String) -> Double {
        let whole = Array(days.filter { $0.day != today }.suffix(7))
        return whole.isEmpty ? 0 : whole.map(\.build).reduce(0, +) / Double(whole.count)
    }

    /// Days in the month of `today` ("yyyy-MM-dd", UTC like the billing data); 30 when unreadable.
    static func daysInMonth(_ today: String) -> Int {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let d = UTCDay.formatter.date(from: today), let r = cal.range(of: .day, in: .month, for: d) else { return 30 }
        return r.count
    }

    /// The sentence under the costs when a monthly budget is set. With the 1st of the month in the
    /// data (the sheet reads 14 days): what is left until the month ends. Otherwise the pace of the
    /// last 7 whole days against the budget. Nil without a budget or without data.
    static func budgetLine(budget: Double, days: [Costs.Day], today: String,
                           money: (Double) -> String = { uiMoney($0) }) -> (text: String, over: Bool)? {
        guard budget > 0 else { return nil }
        let b = money(budget), month = String(today.prefix(7))
        if days.contains(where: { $0.day == month + "-01" }) {
            let spent = days.filter { $0.day.hasPrefix(month) && $0.day <= today }.map(\.build).reduce(0, +)
            let left = budget - spent
            if left >= 0 {
                return (L("Budget \(b): \(money(left)) left until the end of the month (\(money(spent)) so far)",
                          "Budget \(b): noch \(money(left)) bis Monatsende (bisher \(money(spent)))"), false)
            }
            return (L("Budget \(b): \(money(-left)) over this month", "Budget \(b): diesen Monat \(money(-left)) darüber"), true)
        }
        guard let pace = Store.monthPace(days, today: today) else { return nil }
        let diff = money(abs(budget - pace))
        return pace <= budget
            ? (L("Budget \(b) a month: ≈ \(diff) to spare at this pace", "Budget \(b) im Monat: bei diesem Tempo ≈ \(diff) Luft"), false)
            : (L("Budget \(b) a month: ≈ \(diff) over at this pace", "Budget \(b) im Monat: bei diesem Tempo ≈ \(diff) darüber"), true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
          ScrollView {
            VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("Costs", "Kosten")).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if CostMoney.code(currency) != CostMoney.base {
                    Text(CostMoney.isEstimated(currency, prices: PlatformSwitch.pricesData())
                         ? L("1 USD ≈ \(decimal(rate, 2)) \(currency) (rough built-in rate; set \(currency.lowercased())PerUsd in prices.json)", "1 USD ≈ \(decimal(rate, 2)) \(currency) (grober eingebauter Kurs; \(currency.lowercased())PerUsd in prices.json setzen)")
                         : L("1 USD = \(decimal(rate, 2)) \(currency) (\(currency.lowercased())PerUsd in prices.json)", "1 USD = \(decimal(rate, 2)) \(currency) (\(currency.lowercased())PerUsd aus prices.json)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker(L("Currency", "Währung"), selection: $currency) { ForEach(CostMoney.codes, id: \.self) { c in Text(c).tag(c) } }
                    .pickerStyle(.menu).labelsHidden().frame(width: 90)
            }
            summary
            chart
            ranking
            CostForecastCard(costs: costs, budgets: budgets)
            CostPerPRCard()
            PRSizeCard()
            CIMinutesCard()
            Text(L("From Vercel's billing data. Total incl. other usage, 7 days: ", "Aus Vercels Abrechnung. Gesamt inkl. sonstiger Nutzung, 7 Tage: ")
                 + money(last7.map(\.total).reduce(0, +)))
                .font(.caption).foregroundStyle(.secondary)
            }
          }
            HStack {
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .task {
            let list = await Task.detached { Journal.load(limit: Journal.maxEntries) }.value
            history = list
            failedCost = CostInsights.failedBuildCost(list, since: Date().addingTimeInterval(-7 * 86_400), perBuild: costs.perBuild)
        }
        // Scrolls on a small screen; "Done" stays at the bottom.
        .frame(width: 520, height: max(420, min(820, (NSScreen.main?.visibleFrame.height ?? 900) - 120)))
    }

    /// Where the money goes: the dearest projects of the 7 days.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("Vercel builds, last 7 days", "Vercel-Builds, letzte 7 Tage")).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Text(money(costs.week)).font(.title3.weight(.semibold).monospacedDigit())
                Sparkline(values: CostInsights.series(costs.days).map { $0 * rate }, code: currency)
                if let t = CostInsights.trend(costs.days, today: Self.today()) {
                    Text(CostInsights.arrow(t) + " " + String(format: "%+.0f %%", t)).font(.caption.monospacedDigit())
                        .foregroundStyle(t > 5 ? Color.orange : .secondary)
                        .help(L("Against the 7 days before", "Gegenüber den 7 Tagen davor"))
                }
            }
            Text(L("≈ ", "≈ ") + money(CostForecast.monthEstimate(costs.days, today: Self.today()) ?? average * Double(Self.daysInMonth(Self.today()))) + L(" this month at this pace", " diesen Monat bei diesem Tempo"))
                .font(.caption).foregroundStyle(.secondary)
                .help(L("From the last 7 whole days; today is not over yet", "Aus den letzten 7 ganzen Tagen; heute ist noch nicht vorbei"))
            if let s = costs.saving(today: Self.today()) {
                Text(L("per day: ", "pro Tag: ") + money(s.before) + L(" before, ", " vorher, ")
                     + money(s.after) + L(" since", " seitdem"))
                    .font(.caption.weight(.medium)).foregroundStyle(s.after < s.before ? Color.successText : .orange)
                if s.after < s.before {
                    Button(L("Share the saving …", "Ersparnis teilen …")) { sharing = true }
                        .buttonStyle(.link).font(.caption)
                        .popover(isPresented: $sharing) { SavingShare(before: s.before, after: s.after) }
                        .help(L("Copies a picture and a sentence with your saving, without project names",
                                "Kopiert ein Bild und einen Satz mit deiner Ersparnis, ohne Projektnamen"))
                }
            } else if let off = costs.offDay {
                Text(L("Auto-deploy off since \(off); the saving shows after a full day", "Auto-Deploy aus seit \(off); die Ersparnis zeigt sich nach einem ganzen Tag"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let n = costs.missingDays, n > 0 {
                Text(L("\(plural(n, "day", "days")) could not be read and \(n == 1 ? "is" : "are") missing from these figures",
                       "\(plural(n, "Tag", "Tage")) ließen sich nicht lesen und fehlen in diesen Zahlen"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            if let line = Self.budgetLine(budget: budget, days: costs.days, today: Self.today(), money: money) {
                Text(line.text).font(.caption.weight(.medium)).foregroundStyle(line.over ? Color.warningText : .secondary)
            }
            if let line = CostInsights.creditLine(credit: includedCredit, days: costs.days, today: Self.today(), money: money) {
                Text(line.text).font(.caption.weight(.medium)).foregroundStyle(line.over ? Color.warningText : .secondary)
            }
            if let top = costs.projects.max(by: { $0.build < $1.build }), top.build > 0 {
                Text(L("Dearest project: ", "Teuerstes Projekt: ") + Demo.mask(top.name) + " · " + money(top.build))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(costs.spikes ?? []) { s in
                let what = s.service + (s.project.map { " · " + Demo.mask($0) } ?? "")
                Text(L("Far above usual on \(s.day): \(what) \(money(s.cost)), usually \(money(s.usual))",
                       "Deutlich über dem Üblichen am \(s.day): \(what) \(money(s.cost)), sonst \(money(s.usual))"))
                    .font(.caption.weight(.medium)).foregroundStyle(Color.warningText)
                if !Demo.on, let list = history, let why = CostInsights.spikeWhy(list, project: s.project, day: s.day) {
                    Text(why).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let f = failedCost {
                Text(L("of which \(money(f.usd)) for \(plural(f.count, "build", "builds")) that failed (estimate)",
                       "davon \(money(f.usd)) für \(plural(f.count, "Build", "Builds")), die fehlschlugen (geschätzt)"))
                    .font(.caption).foregroundStyle(.secondary)
                    .help(L("Failed builds × an average build of that project; the history's \"Costliest failures\" lists them",
                            "Fehlgeschlagene Builds × ein durchschnittlicher Build des Projekts; der Verlauf nennt sie unter „Teuerste Fehlschläge“"))
            }
            let once = CostInsights.onceADaySaving(costs)
            if once >= 0.01 {
                Text(L("What if: one build a day per project would have saved ≈ \(money(once)) this week",
                       "Was wäre wenn: ein Build pro Tag und Projekt hätte diese Woche ≈ \(money(once)) gespart"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button(reportCopied ? L("Copied ✓", "Kopiert ✓") : L("Copy report (Markdown)", "Bericht kopieren (Markdown)")) {
                let md = CostInsights.report(costs, budget: budget, today: Self.today(), names: !Demo.on)
                Pasteboard.copy(md)
                reportCopied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { reportCopied = false }
            }
            .buttonStyle(.link).font(.caption)
            Button(L("Save report as file …", "Bericht als Datei sichern …")) {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "build-costs-\(Self.today()).md"
                // The Markdown type, so the panel does not put ".txt" after ".md".
                panel.allowedContentTypes = [UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                let md = CostInsights.report(costs, budget: budget, today: Self.today(), names: !Demo.on)
                do { try md.write(to: url, atomically: true, encoding: .utf8) } catch {
                    Log.write("costs: report not saved (\(error.localizedDescription))")
                    saveError = error.localizedDescription
                }
            }
            .buttonStyle(.link).font(.caption)
            if let e = saveError {
                Text(L("Not saved: ", "Nicht gespeichert: ") + e).font(.caption).foregroundStyle(Color.warningText)
            }
        }
    }

    /// The projects that cost the most this week.
    @ViewBuilder private var ranking: some View {
        let top = costs.projects.filter { $0.build > 0 }.sorted { $0.build > $1.build }.prefix(8)
        if !top.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(L("By project, 7 days", "Nach Projekt, 7 Tage")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    let rose = CostExtras.costsRose(CostInsights.trend(costs.days, today: Self.today()))
                    Button(rose ? L("Why more expensive?", "Warum teurer?") : L("Where does the money go?", "Wofür geht das Geld drauf?")) {
                        ClaudeOpen.open(prompt: CostExtras.whyPrompt(top.prefix(3).map { (name: Demo.mask($0.name), build: $0.build, builds: $0.builds) }, rose: rose))
                    }
                    .buttonStyle(.link).font(.caption)
                    .help(L("Opens Claude with the three dearest projects; you send it there.", "Öffnet Claude mit den drei teuersten Projekten; du schickst es dort ab."))
                }
                ForEach(Array(top), id: \.rowID) { p in
                    HStack {
                        HStack {
                            if let b = budgets[BudgetKey.key(platform: "vercel", name: p.name)],
                               let l = CostInsights.light(month: CostForecast.month(of: p.build, costs: costs, daysInMonth: Self.daysInMonth(Self.today())), budget: b) {
                                BudgetLightMark(light: l, budget: b)
                            }
                            Text(Demo.mask(p.name)).lineLimit(1)
                            Spacer()
                            if let why = CostExtras.why(builds: p.builds, minutes: Self.usualMinutes(p.name)) { Text(why).foregroundStyle(.secondary) }
                            Text(money(p.build)).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        if let m = machines[p.name] { BuildMachineMark(machine: m) }
                        Button { editing = p.name } label: { Image(systemName: "target") }
                            .buttonStyle(.borderless).help(L("Set a budget …", "Budget festlegen …"))
                            .accessibilityLabel(L("Set a budget for \(Demo.mask(p.name))", "Budget für \(Demo.mask(p.name)) festlegen"))
                    }
                    .font(.callout)
                    .contextMenu { Button(L("Set a budget …", "Budget festlegen …")) { editing = p.name } }
                    .popover(isPresented: Binding(get: { editing == p.name }, set: { if !$0 { editing = nil; budgets = ProjectBudgets.all() } })) {
                        ProjectBudgetEditor(name: p.name) { editing = nil; budgets = ProjectBudgets.all() }
                    }
                }
            }
            .task { machines = await BuildMachine.costlyByName() }
        }
    }

    /// The usual build time of the Vercel project of that name, from the builds this Mac has seen.
    private static func usualMinutes(_ name: String) -> Int? {
        guard let s = Store.current, let i = s.allItems.first(where: { $0.platform == .vercel && $0.name == name }) else { return nil }
        return s.usualMinutes(i)
    }

    private var shown: [Costs.Day] { Array(costs.days.suffix(span == 7 ? 7 : 14)) }

    /// The month to its end at the pace of the last week, dashed.
    @ChartContentBuilder private func forecastLine(today: String) -> some ChartContent {
        if let pace = CostExtras.pace(costs.days, today: today) {
            ForEach(CostExtras.rest(today: today, daysInMonth: Self.daysInMonth(today)), id: \.self) { (day: String) in
                LineMark(x: .value(L("Day", "Tag"), day), y: .value(L("Forecast", "Prognose") + " (\(currency))", pace * rate))
                    .foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
        }
    }

    private var chart: some View {
        let today = Self.today()
        // The budget as a day's share of it, so it sits on the same scale as the bars.
        let daily = budget > 0 ? budget / Double(Self.daysInMonth(today)) : 0
        return VStack(alignment: .leading, spacing: 4) {
            Chart {
                ForEach(shown) { d in
                    // A day over twice the average stands out; today is lighter: it is not over yet.
                    BarMark(x: .value(L("Day", "Tag"), d.day), y: .value(L("Build cost", "Build-Kosten") + " (\(currency))", d.build * rate))
                        .foregroundStyle(d.build > 2 * average && average > 0 ? Color.orange.gradient : Color.accentColor.gradient)
                        // The dearest day carries its value, without hovering.
                        .annotation(position: .top) {
                            if d.day == shown.max(by: { $0.build < $1.build })?.day, d.build > 0 {
                                Text(uiMoney(d.build * rate, code: CostMoney.code(currency), digits: 0)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .opacity(d.day == today ? 0.45 : 1)
                    if let off = costs.offDay, d.day == off {
                        RuleMark(x: .value(L("Day", "Tag"), d.day)).foregroundStyle(Color.good).lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
                    }
                }
                forecastLine(today: today)
                if daily > 0 {
                    RuleMark(y: .value(L("Daily budget", "Tagesbudget") + " (\(currency))", daily * rate)).foregroundStyle(.red.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartYAxis { AxisMarks(position: .leading) { _ in AxisValueLabel() } }
            // "Nov 1" on the first day of a month and the first bar, else the day: the month change is seen.
            .chartXAxis {
                AxisMarks { v in
                    AxisValueLabel { Text(v.as(String.self).map { Self.axisLabel($0, first: $0 == shown.first?.day) } ?? "") }
                }
            }
            .chartXSelection(value: $hovered)
            .overlay(alignment: .topTrailing) {
                // The value of the day under the pointer, with its full date.
                if let h = hovered, let d = shown.first(where: { $0.day == h }) {
                    Text(Self.axisLabel(d.day, first: true) + ": " + money(d.build) + (d.day == today ? L(" (so far)", " (bisher)") : ""))
                        .font(.caption2.monospacedDigit()).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial)))
                }
            }
            .frame(height: 140)
            .accessibilityChartDescriptor(CostChartDescriptor(days: shown, money: money))
            // What the chart spans (14 days, the total above is 7), and what its colours mean.
            Picker("", selection: $span) { Text(L("7 days", "7 Tage")).tag(7); Text(L("14 days", "14 Tage")).tag(14) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 140)
                .accessibilityLabel(L("Period of the chart", "Zeitraum des Diagramms"))
            HStack(spacing: 10) {
                Text(L("last \(shown.count) days", "letzte \(shown.count) Tage"))
                HStack(spacing: 3) { RoundedRectangle(cornerRadius: 1).fill(Color.orange).frame(width: 7, height: 7); Text(L("over 2× the average", "über 2× Schnitt")) }
                if shown.contains(where: { $0.day == today }) {
                    HStack(spacing: 3) { RoundedRectangle(cornerRadius: 1).fill(Color.accentColor.opacity(0.45)).frame(width: 7, height: 7); Text(L("today, so far", "heute, bisher")) }
                }
                if costs.offDay != nil {
                    HStack(spacing: 3) { Rectangle().fill(Color.green).frame(width: 7, height: 1.5); Text(L("auto-deploy off", "Auto-Deploy aus")) }
                }
                if daily > 0 {
                    HStack(spacing: 3) { Rectangle().fill(Color.red.opacity(0.7)).frame(width: 7, height: 1.5); Text(L("budget per day", "Budget pro Tag")) }
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// The picture before it goes anywhere: copy it, save it as PNG, or hand it to the share menu.
struct SavingShare: View {
    let before: Double, after: Double
    @State private var copied = false
    /// Rendered once when the popover opens (and again for a new look), not on every redraw ("Copied ✓").
    @State private var image: NSImage?
    @State private var saveError: String?
    @AppStorage("savingCardTheme") private var theme = 0
    /// No dollar amounts in the picture or the sentence, only percent.
    @AppStorage("savingCardPercent") private var percentOnly = false
    @State private var textCopied = false

    private func render() -> NSImage? { SavingCard.render(before: before, after: after, theme: theme, percentOnly: percentOnly) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SavingCard(before: before, after: after, theme: theme, percentOnly: percentOnly).scaleEffect(0.7).frame(width: 364, height: 200)
            Picker(L("Look", "Aussehen"), selection: $theme) {
                ForEach(SavingCard.themes.indices, id: \.self) { Text(SavingCard.themes[$0].name).tag($0) }
            }
            .pickerStyle(.segmented).frame(width: 364)
            // A new look is a new picture for the share menu and the file.
            .onChange(of: theme) { _, _ in image = render() }
            Toggle(L("Hide amounts (percent only)", "Zahlen verbergen (nur Prozent)"), isOn: $percentOnly)
                .onChange(of: percentOnly) { _, _ in image = render() }
            Text(SavingCard.text(before: before, after: after, percentOnly: percentOnly)).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).frame(width: 364, alignment: .leading)
            HStack {
                Button(copied ? L("Copied ✓", "Kopiert ✓") : L("Copy picture and text", "Bild und Text kopieren")) {
                    SavingCard.copy(before: before, after: after, theme: theme, percentOnly: percentOnly, image: image); copied = true
                    // Back to its words after a moment, like the other copy buttons.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                // For Slack or a mail, where a picture is in the way.
                Button(textCopied ? L("Copied ✓", "Kopiert ✓") : L("Copy text only", "Nur Text kopieren")) {
                    Pasteboard.copy(SavingCard.text(before: before, after: after, percentOnly: percentOnly)); textCopied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { textCopied = false }
                }
                Button(L("Save as PNG …", "Als PNG sichern …")) { save() }
                if let img = image {
                    ShareLink(item: Image(nsImage: img), subject: Text("Deploy Center"),
                              message: Text(SavingCard.text(before: before, after: after, percentOnly: percentOnly)),
                              preview: SharePreview(L("Build cost saving", "Build-Ersparnis"), image: Image(nsImage: img)))
                }
            }
            if let saveError { ErrorText(saveError) }
        }
        .padding(16)
        .task { if image == nil { image = render() } }
    }


    private func save() {
        saveError = nil
        guard let img = image ?? render(), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            saveError = L("The picture could not be made.", "Das Bild ließ sich nicht erzeugen."); return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = L("deploy-center-saving.png", "deploy-center-ersparnis.png")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Not silent: no rights in the folder, a full disk.
        do { try png.write(to: url) } catch {
            saveError = L("Not saved: ", "Nicht gesichert: ") + error.localizedDescription
        }
    }
}

/// A picture of the saving to post somewhere: two numbers and the app's name, nothing about the projects.
struct SavingCard: View {
    let before: Double, after: Double
    var theme = 0
    var percentOnly = false
    /// What is left of the old cost, in whole percent; 100 without a cost to compare with.
    nonisolated static func remaining(before: Double, after: Double) -> Int {
        guard before > 0, before.isFinite, after.isFinite else { return 100 }
        return Int((min(max(after / before, 0), 1) * 100).rounded())
    }
    private var rest: Int { Self.remaining(before: before, after: after) }
    /// The card's looks (FEA-105): white text on the dark ones, dark text on "Daylight".
    static let themes: [(name: String, colors: [Color])] = [
        (L("Night", "Nacht"), [Color(red: 0.07, green: 0.09, blue: 0.16), Color(red: 0.18, green: 0.11, blue: 0.32)]),
        (L("Ocean", "Ozean"), [Color(red: 0.02, green: 0.16, blue: 0.27), Color(red: 0.0, green: 0.33, blue: 0.42)]),
        (L("Forest", "Wald"), [Color(red: 0.05, green: 0.16, blue: 0.10), Color(red: 0.12, green: 0.30, blue: 0.20)]),
        (L("Graphite", "Graphit"), [Color(red: 0.12, green: 0.12, blue: 0.13), Color(red: 0.26, green: 0.26, blue: 0.28)]),
        (L("Daylight", "Hell"), [Color(red: 0.99, green: 0.99, blue: 1.0), Color(red: 0.90, green: 0.93, blue: 0.98)]),
    ]
    private var colors: [Color] { Self.themes[Self.themes.indices.contains(theme) ? theme : 0].colors }
    private var ink: Color { theme == Self.themes.count - 1 ? .black : .white }
    private var month: Double { max(0, before - after) * 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "paperplane.fill").foregroundStyle(.white)
                    .padding(7).background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor))
                Text("Deploy Center").font(.headline).foregroundStyle(ink)
            }
            Text(L("My build bill since I turned off auto-deploy", "Meine Build-Kosten, seit Auto-Deploy aus ist"))
                .font(.title3.weight(.semibold)).foregroundStyle(ink)
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                VStack(alignment: .leading) {
                    Text(L("before", "vorher")).font(.caption).foregroundStyle(ink.opacity(0.6))
                    Text(percentOnly ? "100 %" : uiMoney(before)).font(.title.weight(.bold).monospacedDigit()).foregroundStyle(.red.opacity(0.9))
                    Text(L("a day", "pro Tag")).font(.caption).foregroundStyle(ink.opacity(0.6))
                }
                Image(systemName: "arrow.right").foregroundStyle(ink.opacity(0.5))
                VStack(alignment: .leading) {
                    Text(L("now", "jetzt")).font(.caption).foregroundStyle(ink.opacity(0.6))
                    Text(percentOnly ? "\(rest) %" : uiMoney(after)).font(.title.weight(.bold).monospacedDigit()).foregroundStyle(Color.good)
                    Text(L("a day", "pro Tag")).font(.caption).foregroundStyle(ink.opacity(0.6))
                }
            }
            Text(percentOnly ? L("≈ \(100 - rest) % saved", "≈ \(100 - rest) % gespart")
                             : L("≈ ", "≈ ") + uiMoney(month, digits: 0) + L(" a month saved", " im Monat gespart"))
                .font(.title2.weight(.bold)).foregroundStyle(ink)
            Text("github.com/\(Updater.repo)").font(.caption).foregroundStyle(ink.opacity(0.6))
        }
        .padding(28).frame(width: 520, alignment: .leading)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// The sentence that goes with the picture.
    nonisolated static func text(before: Double, after: Double, percentOnly: Bool = false) -> String {
        if percentOnly {
            let less = 100 - remaining(before: before, after: after)
            return L("I turned off auto-deploy and now deploy by hand: builds cost about \(less) % less. https://github.com/\(Updater.repo)",
                     "Ich habe Auto-Deploy ausgeschaltet und deploye jetzt von Hand: Builds kosten etwa \(less) % weniger. https://github.com/\(Updater.repo)")
        }
        let m = uiMoney(max(0, before - after) * 30, digits: 0)
        return L("I turned off auto-deploy and now deploy by hand: builds went from \(uiMoney(before)) to \(uiMoney(after)) a day, about \(m) a month saved. https://github.com/\(Updater.repo)",
                 "Ich habe Auto-Deploy ausgeschaltet und deploye jetzt von Hand: Builds von \(uiMoney(before)) auf \(uiMoney(after)) am Tag, etwa \(m) im Monat gespart. https://github.com/\(Updater.repo)")
    }

    /// Picture and sentence on the clipboard at once; a chat or post takes whichever it can.
    @MainActor static func render(before: Double, after: Double, theme: Int = 0, percentOnly: Bool = false) -> NSImage? {
        let r = ImageRenderer(content: SavingCard(before: before, after: after, theme: theme, percentOnly: percentOnly)); r.scale = 2
        return r.nsImage
    }

    @MainActor static func copy(before: Double, after: Double, theme: Int = 0, percentOnly: Bool = false, image: NSImage? = nil) {
        let pb = NSPasteboard.general; pb.clearContents()
        var items: [NSPasteboardWriting] = [text(before: before, after: after, percentOnly: percentOnly) as NSString]
        if let img = image ?? render(before: before, after: after, theme: theme, percentOnly: percentOnly) { items.insert(img, at: 0) }
        pb.writeObjects(items)
    }
}

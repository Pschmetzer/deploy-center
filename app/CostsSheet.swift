// Deploy Center — The costs sheet and the saving picture that can be shared from it.

import SwiftUI
import AppKit
import Charts

/// What VoiceOver's chart reader (Audio Graphs) gets: one value per day.
struct CostChartDescriptor: AXChartDescriptorRepresentable {
    let days: [Costs.Day]
    func makeChartDescriptor() -> AXChartDescriptor {
        let x = AXCategoricalDataAxisDescriptor(title: L("Day", "Tag"), categoryOrder: days.map(\.day))
        let top = max(1, days.map(\.build).max() ?? 1)
        let y = AXNumericDataAxisDescriptor(title: "USD", range: 0...top, gridlinePositions: []) { $0.formatted(.currency(code: "USD")) }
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
    /// Settings → Costs; 0 = no budget, then neither the line nor the sentence.
    @AppStorage("monthlyBudget") private var budget = 0.0
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f
    }()
    /// Today as the billing data names days (UTC).
    static func today() -> String { dayFormat.string(from: Date()) }
    private var last7: [Costs.Day] { Array(costs.days.suffix(7)) }

    /// "2026-11-01" → "Nov 1" on a month's first day (and for the first bar), else "2".
    static func axisLabel(_ day: String, first: Bool) -> String {
        guard let d = dayFormat.date(from: day) else { return String(day.suffix(2)) }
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
        guard let d = dayFormat.date(from: today), let r = cal.range(of: .day, in: .month, for: d) else { return 30 }
        return r.count
    }

    /// The sentence under the costs when a monthly budget is set. With the 1st of the month in the
    /// data (the sheet reads 14 days): what is left until the month ends. Otherwise the pace of the
    /// last 7 whole days against the budget. Nil without a budget or without data.
    static func budgetLine(budget: Double, days: [Costs.Day], today: String) -> (text: String, over: Bool)? {
        guard budget > 0 else { return nil }
        let usd = FloatingPointFormatStyle<Double>.Currency(code: "USD")
        let b = budget.formatted(usd), month = String(today.prefix(7))
        if days.contains(where: { $0.day == month + "-01" }) {
            let spent = days.filter { $0.day.hasPrefix(month) && $0.day <= today }.map(\.build).reduce(0, +)
            let left = budget - spent
            if left >= 0 {
                return (L("Budget \(b): \(left.formatted(usd)) left until the end of the month (\(spent.formatted(usd)) so far)",
                          "Budget \(b): noch \(left.formatted(usd)) bis Monatsende (bisher \(spent.formatted(usd)))"), false)
            }
            return (L("Budget \(b): \((-left).formatted(usd)) over this month", "Budget \(b): diesen Monat \((-left).formatted(usd)) darüber"), true)
        }
        guard let pace = Store.monthPace(days, today: today) else { return nil }
        let diff = abs(budget - pace).formatted(usd)
        return pace <= budget
            ? (L("Budget \(b) a month: ≈ \(diff) to spare at this pace", "Budget \(b) im Monat: bei diesem Tempo ≈ \(diff) Luft"), false)
            : (L("Budget \(b) a month: ≈ \(diff) over at this pace", "Budget \(b) im Monat: bei diesem Tempo ≈ \(diff) darüber"), true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Costs", "Kosten")).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            summary
            chart
            ranking
            CostForecastCard(costs: costs)
            Text(L("From Vercel's billing data. Total incl. other usage, 7 days: ", "Aus Vercels Abrechnung. Gesamt inkl. sonstiger Nutzung, 7 Tage: ")
                 + last7.map(\.total).reduce(0, +).formatted(.currency(code: "USD")))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    /// Where the money goes: the dearest projects of the 7 days.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("Vercel builds, last 7 days", "Vercel-Builds, letzte 7 Tage")).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Text(costs.week, format: .currency(code: "USD")).font(.title3.weight(.semibold).monospacedDigit())
                Sparkline(values: CostInsights.series(costs.days))
                if let t = CostInsights.trend(costs.days, today: Self.today()) {
                    Text(CostInsights.arrow(t) + " " + String(format: "%+.0f %%", t)).font(.caption.monospacedDigit())
                        .foregroundStyle(t > 5 ? Color.orange : .secondary)
                        .help(L("Against the 7 days before", "Gegenüber den 7 Tagen davor"))
                }
            }
            Text(L("≈ ", "≈ ") + (CostForecast.monthEstimate(costs.days, today: Self.today()) ?? average * Double(Self.daysInMonth(Self.today()))).formatted(.currency(code: "USD")) + L(" this month at this pace", " diesen Monat bei diesem Tempo"))
                .font(.caption).foregroundStyle(.secondary)
                .help(L("From the last 7 whole days; today is not over yet", "Aus den letzten 7 ganzen Tagen; heute ist noch nicht vorbei"))
            if let s = costs.saving(today: Self.today()) {
                Text(L("per day: ", "pro Tag: ") + s.before.formatted(.currency(code: "USD")) + L(" before, ", " vorher, ")
                     + s.after.formatted(.currency(code: "USD")) + L(" since", " seitdem"))
                    .font(.caption.weight(.medium)).foregroundStyle(s.after < s.before ? Color.good : .orange)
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
            if let line = Self.budgetLine(budget: budget, days: costs.days, today: Self.today()) {
                Text(line.text).font(.caption.weight(.medium)).foregroundStyle(line.over ? Color.warningText : .secondary)
            }
            if let top = costs.projects.max(by: { $0.build < $1.build }), top.build > 0 {
                Text(L("Dearest project: ", "Teuerstes Projekt: ") + Demo.mask(top.name) + " · " + top.build.formatted(.currency(code: "USD")))
                    .font(.caption).foregroundStyle(.secondary)
            }
            let once = CostInsights.onceADaySaving(costs)
            if once >= 0.01 {
                Text(L("What if: one build a day per project would have saved ≈ \(once.formatted(.currency(code: "USD"))) this week",
                       "Was wäre wenn: ein Build pro Tag und Projekt hätte diese Woche ≈ \(once.formatted(.currency(code: "USD"))) gespart"))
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
                panel.allowedContentTypes = [.plainText]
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
                    Button(L("Why more expensive?", "Warum teurer?")) {
                        ClaudeLink.open(prompt: CostExtras.whyPrompt(top.prefix(3).map { (name: Demo.mask($0.name), build: $0.build, builds: $0.builds) }))
                    }
                    .buttonStyle(.link).font(.caption)
                    .help(L("Opens Claude with the three dearest projects; you send it there.", "Öffnet Claude mit den drei teuersten Projekten; du schickst es dort ab."))
                }
                ForEach(Array(top), id: \.rowID) { p in
                    HStack {
                        if let b = budgets[BudgetKey.key(platform: "vercel", name: p.name)], let l = CostInsights.light(week: p.build, budget: b) {
                            Circle().fill(l == .green ? Color.good : (l == .yellow ? Color.orange : Color.red)).frame(width: 8, height: 8)
                                .help(L("Budget \(b.formatted(.currency(code: "USD"))) a month", "Budget \(b.formatted(.currency(code: "USD"))) im Monat"))
                        }
                        Text(Demo.mask(p.name)).lineLimit(1)
                        Spacer()
                        if let why = CostExtras.why(builds: p.builds, minutes: Self.usualMinutes(p.name)) { Text(why).foregroundStyle(.secondary) }
                        Text(p.build, format: .currency(code: "USD")).monospacedDigit()
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                    .contextMenu { Button(L("Set a budget …", "Budget festlegen …")) { editing = p.name } }
                    .popover(isPresented: Binding(get: { editing == p.name }, set: { if !$0 { editing = nil; budgets = ProjectBudgets.all() } })) {
                        ProjectBudgetEditor(name: p.name)
                    }
                }
            }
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
                LineMark(x: .value(L("Day", "Tag"), day), y: .value(L("Forecast (USD)", "Prognose (USD)"), pace))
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
                    BarMark(x: .value(L("Day", "Tag"), d.day), y: .value(L("Build cost (USD)", "Build-Kosten (USD)"), d.build))
                        .foregroundStyle(d.build > 2 * average && average > 0 ? Color.orange.gradient : Color.accentColor.gradient)
                        // The dearest day carries its value, without hovering.
                        .annotation(position: .top) {
                            if d.day == shown.max(by: { $0.build < $1.build })?.day, d.build > 0 {
                                Text(usd0(d.build)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .opacity(d.day == today ? 0.45 : 1)
                    if let off = costs.offDay, d.day == off {
                        RuleMark(x: .value(L("Day", "Tag"), d.day)).foregroundStyle(Color.good).lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
                    }
                }
                forecastLine(today: today)
                if daily > 0 {
                    RuleMark(y: .value(L("Daily budget (USD)", "Tagesbudget (USD)"), daily)).foregroundStyle(.red.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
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
                    Text(Self.axisLabel(d.day, first: true) + ": " + d.build.formatted(.currency(code: "USD")) + (d.day == today ? L(" (so far)", " (bisher)") : ""))
                        .font(.caption2.monospacedDigit()).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial)))
                }
            }
            .frame(height: 140)
            .accessibilityChartDescriptor(CostChartDescriptor(days: shown))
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

    private func render() -> NSImage? { SavingCard.render(before: before, after: after, theme: theme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SavingCard(before: before, after: after, theme: theme).scaleEffect(0.7).frame(width: 364, height: 200)
            Picker(L("Look", "Aussehen"), selection: $theme) {
                ForEach(SavingCard.themes.indices, id: \.self) { Text(SavingCard.themes[$0].name).tag($0) }
            }
            .pickerStyle(.segmented).frame(width: 364)
            // A new look is a new picture for the share menu and the file.
            .onChange(of: theme) { _, _ in image = render() }
            Text(SavingCard.text(before: before, after: after)).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).frame(width: 364, alignment: .leading)
            HStack {
                Button(copied ? L("Copied ✓", "Kopiert ✓") : L("Copy picture and text", "Bild und Text kopieren")) {
                    SavingCard.copy(before: before, after: after, theme: theme, image: image); copied = true
                    // Back to its words after a moment, like the other copy buttons.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                Button(L("Save as PNG …", "Als PNG sichern …")) { save() }
                if let img = image {
                    ShareLink(item: Image(nsImage: img), subject: Text("Deploy Center"),
                              message: Text(SavingCard.text(before: before, after: after)),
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
    /// The card's looks (FEA-105): the text stays white on each.
    static let themes: [(name: String, colors: [Color])] = [
        (L("Night", "Nacht"), [Color(red: 0.07, green: 0.09, blue: 0.16), Color(red: 0.18, green: 0.11, blue: 0.32)]),
        (L("Ocean", "Ozean"), [Color(red: 0.02, green: 0.16, blue: 0.27), Color(red: 0.0, green: 0.33, blue: 0.42)]),
        (L("Forest", "Wald"), [Color(red: 0.05, green: 0.16, blue: 0.10), Color(red: 0.12, green: 0.30, blue: 0.20)]),
        (L("Graphite", "Graphit"), [Color(red: 0.12, green: 0.12, blue: 0.13), Color(red: 0.26, green: 0.26, blue: 0.28)]),
    ]
    private var colors: [Color] { Self.themes[Self.themes.indices.contains(theme) ? theme : 0].colors }
    private var month: Double { max(0, before - after) * 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "paperplane.fill").foregroundStyle(.white)
                    .padding(7).background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor))
                Text("Deploy Center").font(.headline).foregroundStyle(.white)
            }
            Text(L("My build bill since I turned off auto-deploy", "Meine Build-Kosten, seit Auto-Deploy aus ist"))
                .font(.title3.weight(.semibold)).foregroundStyle(.white)
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                VStack(alignment: .leading) {
                    Text(L("before", "vorher")).font(.caption).foregroundStyle(.white.opacity(0.6))
                    Text(before, format: .currency(code: "USD")).font(.title.weight(.bold).monospacedDigit()).foregroundStyle(.red.opacity(0.9))
                    Text(L("a day", "pro Tag")).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Image(systemName: "arrow.right").foregroundStyle(.white.opacity(0.5))
                VStack(alignment: .leading) {
                    Text(L("now", "jetzt")).font(.caption).foregroundStyle(.white.opacity(0.6))
                    Text(after, format: .currency(code: "USD")).font(.title.weight(.bold).monospacedDigit()).foregroundStyle(Color.good)
                    Text(L("a day", "pro Tag")).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
            Text(L("≈ ", "≈ ") + month.formatted(.currency(code: "USD").precision(.fractionLength(0))) + L(" a month saved", " im Monat gespart"))
                .font(.title2.weight(.bold)).foregroundStyle(.white)
            Text("github.com/\(Updater.repo)").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(28).frame(width: 520, alignment: .leading)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// The sentence that goes with the picture.
    static func text(before: Double, after: Double) -> String {
        let m = (max(0, before - after) * 30).formatted(.currency(code: "USD").precision(.fractionLength(0)))
        return L("I turned off auto-deploy and now deploy by hand: builds went from \(before.formatted(.currency(code: "USD"))) to \(after.formatted(.currency(code: "USD"))) a day, about \(m) a month saved. https://github.com/\(Updater.repo)",
                 "Ich habe Auto-Deploy ausgeschaltet und deploye jetzt von Hand: Builds von \(before.formatted(.currency(code: "USD"))) auf \(after.formatted(.currency(code: "USD"))) am Tag, etwa \(m) im Monat gespart. https://github.com/\(Updater.repo)")
    }

    /// Picture and sentence on the clipboard at once; a chat or post takes whichever it can.
    @MainActor static func render(before: Double, after: Double, theme: Int = 0) -> NSImage? {
        let r = ImageRenderer(content: SavingCard(before: before, after: after, theme: theme)); r.scale = 2
        return r.nsImage
    }

    @MainActor static func copy(before: Double, after: Double, theme: Int = 0, image: NSImage? = nil) {
        let pb = NSPasteboard.general; pb.clearContents()
        var items: [NSPasteboardWriting] = [text(before: before, after: after) as NSString]
        if let img = image ?? render(before: before, after: after, theme: theme) { items.insert(img, at: 0) }
        pb.writeObjects(items)
    }
}

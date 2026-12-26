// Deploy Center — The performance window (⌥⌘P): the panel's charts in large, tiles and a timeline of today, the groups
// over time, the week as a heat map, and a table of every line with a filter and an export as CSV or JSON. Everything
// comes from the files the performance guard writes; read-only, except the button of the one-sentence answer on top
// (PerfWhy.swift), which ends a session's calls after a question.

import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

struct PerfWindowView: View {
    @ObservedObject private var perf = PerfMonitor.shared
    @ObservedObject private var relief = ReliefCenter.shared
    @AppStorage("perfRange") private var rangeRaw = PerfRange.hour.rawValue
    @AppStorage("perfCompare") private var compare = PerfCompare.off
    @State private var data = PerfLoaded()
    @State private var today = PerfLoaded()
    @State private var picked: PerfHistoryPoint?
    @State private var pinned: PerfHistoryPoint?
    @State private var error: String?
    /// The range whose history has been read; until it is this one, "nothing there" would be a guess.
    @State private var loadedRange: Int?
    private var range: PerfRange { PerfRange.stored(rangeRaw, hours: PerfLoad.hasHours) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let s = perf.shown, today.raw.count >= 2 || data.raw.count >= 2 { content(s) }
                    else if loadedRange != range.rawValue || !perf.tried { ProgressView(L("Reading the history …", "Lese den Verlauf …")) }
                    else { empty }
                }
                .padding(14)
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .task { perf.start() }
        .task(id: "\(perf.shown?.time ?? 0)-\(perf.replay != nil)-\(range.rawValue)-\(Demo.on)") {
            let now = perf.now
            let d = await PerfLoad.load(range, now: now)
            let t = await PerfLoad.today(now: now)
            guard !Task.isCancelled else { return }
            data = d; today = t; picked = nil; loadedRange = range.rawValue
            if let p = pinned, !d.raw.contains(p) { pinned = nil }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            PerfHeadline(perf: perf)
            if perf.replay == nil { PerfWhyLine(tick: perf.shown?.time ?? 0) }
            PerfReplayBar()
            HStack {
                PerfRangePicker(rangeRaw: $rangeRaw)
                Picker(L("Compare with", "Vergleichen mit"), selection: $compare) {
                    ForEach(PerfCompare.allCases.filter { $0.fits(minutes: range.rawValue) }) { Text($0.label).tag($0) }
                }
                .fixedSize().disabled(range == .month)
                Spacer()
                Button(L("Replay a file …", "Datei abspielen …")) { Task { await PerfReplay.shared.choose() } }
                    .help(L("Shows a history file as if its time were now. Unknown process names are replaced.",
                            "Zeigt eine Verlaufsdatei, als wäre ihre Zeit jetzt. Unbekannte Prozessnamen werden ersetzt."))
                Menu(L("Export", "Exportieren")) {
                    Button(L("CSV …", "CSV …")) { save(.commaSeparatedText, "csv") { Data(PerfStats.csv(data.raw).utf8) } }
                    Button(L("JSON …", "JSON …")) { save(.json, "json") { PerfStats.json(data.raw) } }
                }
                .fixedSize().disabled(data.raw.isEmpty)
                .help(L("Every line of the chosen range", "Jede Zeile des gewählten Zeitraums"))
            }
            if let error { Text(error).font(.caption).foregroundStyle(Color.warningText) }
        }
    }

    private var empty: some View {
        Text(L("The history fills in once the agent runs (deploys perf install --yes).",
               "Der Verlauf füllt sich, sobald der Agent läuft (deploys perf install --yes)."))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private func content(_ s: PerfStatus) -> some View {
        PerfTiles(today: today, relief: perf.replay == nil ? relief.records : nil)
        PerfTodayLine(today: today)
        if perf.replay == nil { PerfWaitingList() }
        section(range.title) {
            PerfLevelBand(points: data.raw, domain: data.domain)
            // Always one line high, so the charts do not jump under the pointer.
            Text(picked.map { PerfHistoryCharts.pickedText($0, day: range.hourly) } ?? L("Move over a chart to see what ran; a click on a spike shows all of it.", "Über ein Diagramm fahren zeigt, was lief; ein Klick auf eine Spitze zeigt alles."))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            PerfMarkLegend(data: data)
            PerfChartGrid(s: s, data: data, compare: compare, minutes: range.rawValue, large: true, picked: $picked, pinned: $pinned)
            if let p = pinned { PerfMomentView(point: p, marks: data.marks, hourly: range.hourly) { pinned = nil } }
        }
        section(L("Memory by group", "Speicher nach Gruppen")) { PerfGroupArea(data: data) }
        section(L("The week by hour", "Die Woche nach Stunden")) { PerfHeatMap(hours: data.hours) }
        section(L("All figures", "Alle Werte")) { PerfTable(points: data.raw, day: range != .hour && range != .sixHours) }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private func save(_ type: UTType, _ ext: String, _ make: () -> Data) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "mac-performance." + ext
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try make().write(to: url, options: .atomic); error = nil }
        catch { self.error = L("Could not save: \(error.localizedDescription)", "Konnte nicht speichern: \(error.localizedDescription)") }
    }
}

extension PerfLoad {
    /// Today from midnight to midnight, by the minute.
    static func today(now: Date = Date(), calendar: Calendar = .current) async -> PerfLoaded {
        var d = await load(.day, now: now)
        let start = calendar.startOfDay(for: now)
        d.from = start; d.to = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        d.raw = PerfStats.since(d.raw, start); d.points = PerfRange.thin(d.raw)
        d.marks = d.marks.filter { $0.date >= start }
        return d
    }
}

/// Today in five figures. A figure nobody measured says so instead of 0.
struct PerfTiles: View {
    let today: PerfLoaded
    /// Nil in a replay: the file does not say.
    let relief: [ReliefRecord]?

    private var tiles: [(title: String, value: String)] {
        let none = L("no data", "keine Daten"), pts = today.raw
        let min = { (n: Int) in "\(uiInt(n)) min" }
        let start = today.from.timeIntervalSince1970
        let relieved = relief.map { r in uiInt(r.filter { $0.at >= start }.count) + "×" }
        return [
            (L("Yellow today", "Heute gelb"), pts.isEmpty ? none : min(PerfStats.minutes(pts, level: "yellow"))),
            (L("Red today", "Heute rot"), pts.isEmpty ? none : min(PerfStats.minutes(pts, level: "red"))),
            (L("Peak load per core", "Höchste Last pro Kern"), pts.compactMap(\.peakLoad).max().map { decimal($0) } ?? none),
            (L("Peak swap", "Höchster Swap"), pts.compactMap(\.peakSwapGB).max().map { decimal($0) + " GB" } ?? none),
            (L("Gate closed, longest", "Bremse zu, am längsten"), PerfStats.longestClosed(pts).map(min) ?? none),
            (L("Relieved by you", "Von dir entlastet"), relieved ?? none),
        ]
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(tiles, id: \.title) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(t.value).font(.title3.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Today in one line: the level as a strip, with what happened above it.
struct PerfTodayLine: View {
    let today: PerfLoaded
    private var marks: [PerfMark] { today.marks.filter { $0.kind != .speedRound } }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Today", "Heute")).font(.headline)
            Chart {
                ForEach(PerfStats.stretches(today.raw)) { s in
                    RectangleMark(xStart: .value("", s.from), xEnd: .value("", s.to), yStart: .value("", 0), yEnd: .value("", 1))
                        .foregroundStyle(PerfHistoryCharts.bandColor(s.level))
                }
                ForEach(marks) { m in
                    PointMark(x: .value(L("Time", "Zeit"), m.date), y: .value("", 1.8))
                        .symbol { Image(systemName: m.kind.symbol).font(.system(size: 9)).foregroundStyle(m.kind.color) }
                        .accessibilityLabel(uiTime(m.date) + " " + m.kind.text(1))
                        .accessibilityValue(m.detail)
                }
            }
            .chartXScale(domain: today.domain).chartYScale(domain: 0...2.4).chartYAxis(.hidden)
            .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 3)) { _ in AxisTick(); AxisValueLabel(format: .dateTime.hour().locale(uiLocale)) } }
            .frame(height: 52)
            .accessibilityLabel(L("Today: level and events", "Heute: Stufe und Ereignisse"))
            HStack(spacing: 12) {
                PerfMarkLegend(data: PerfLoaded(from: today.from, to: today.to, marks: marks))
                Text(PerfHistoryCharts.bandSummary(today.raw)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// The memory of the biggest groups, stacked. Each group keeps its colour whatever its size.
struct PerfGroupArea: View {
    let data: PerfLoaded

    static func color(_ key: String) -> Color {
        // Light and dark steps of one palette, checked for colour blindness in this order (PerfStats.groupOrder).
        let c: (UInt32, UInt32)
        switch key {
        case "claude": c = (0x257de0, 0x338ced)
        case "checks": c = (0xf47230, 0xe76624)
        case "dev": c = (0x00b894, 0x00a888)
        case "claudeapp": c = (0xf2a600, 0xd28e05)
        case "mcp": c = (0xee7fac, 0xe24d8b)
        case "docker": c = (0x008a17, 0x0aac23)
        case "chrome": c = (0x6a4ce2, 0x9887ef)
        case "xcode": c = (0xec4647, 0xeb6263)
        default: return .gray
        }
        return Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c.1 : c.0
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
        })
    }

    var body: some View {
        let samples = PerfStats.groups(data.points)
        let keys = PerfStats.groupOrder.filter { k in samples.contains { $0.key == k } }
        if samples.isEmpty {
            Text(L("The lines of this range do not name the groups.", "Die Zeilen dieses Zeitraums nennen keine Gruppen.")).font(.caption).foregroundStyle(.secondary)
        } else {
            Chart(samples) { g in
                AreaMark(x: .value(L("Time", "Zeit"), g.date), y: .value("GB", g.gb), series: .value(L("Group", "Gruppe"), "\(g.key)\(g.run)"), stacking: .standard)
                    .foregroundStyle(by: .value(L("Group", "Gruppe"), PerfStats.groupLabel(g.key)))
            }
            .chartForegroundStyleScale(domain: keys.map(PerfStats.groupLabel), range: keys.map(Self.color))
            .chartXScale(domain: data.domain)
            .chartYAxisLabel("GB")
            .frame(height: 200)
            .accessibilityLabel(L("Memory by group", "Speicher nach Gruppen"))
            .accessibilityChartDescriptor(PerfGroupDescriptor(samples: samples, day: data.to.timeIntervalSince(data.from) > 90_000))
            Text(L("Every minute keeps its four biggest groups; a smaller one is missing from the stack.",
                   "Jede Minute merkt sich ihre vier größten Gruppen; eine kleinere fehlt im Stapel."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Weekday by hour: how many minutes of the hour the Mac was busy, on average.
struct PerfHeatMap: View {
    let hours: [PerfHour]
    @State private var onlyRed = false

    static func text(_ c: PerfHeatCell, calendar: Calendar = .current) -> String {
        let when = calendar.standaloneWeekdaySymbols[c.weekday - 1] + " " + uiHour(c.hour)
        guard c.hours > 0 else { return when + ": " + L("not measured", "nicht gemessen") }
        return when + ": " + L("yellow \(decimal(c.yellow, 0)) min, red \(decimal(c.red, 0)) min (\(plural(c.hours, "hour", "hours")) measured)",
                               "gelb \(decimal(c.yellow, 0)) Min., rot \(decimal(c.red, 0)) Min. (\(plural(c.hours, "Stunde", "Stunden")) gemessen)")
    }

    var body: some View {
        var cal = Calendar.current; cal.locale = uiLocale
        let cells = Dictionary(PerfStats.heat(hours, calendar: cal).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: $onlyRed) {
                Text(L("Yellow and red", "Gelb und rot")).tag(false)
                Text(L("Only red", "Nur rot")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel(L("Level", "Stufe"))
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow {
                    Text("")
                    ForEach(0..<24, id: \.self) { h in Text(h % 3 == 0 ? "\(h)" : "").font(.caption2).foregroundStyle(.secondary) }
                }
                ForEach(PerfStats.weekdays(cal), id: \.self) { d in
                    GridRow {
                        Text(cal.shortStandaloneWeekdaySymbols[d - 1]).font(.caption2).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        ForEach(0..<24, id: \.self) { h in
                            if let c = cells[d * 100 + h] { cell(c, cal) }
                        }
                    }
                }
            }
            Text(L("Darker: more minutes of the hour. Dashed: not measured. All days known count.",
                   "Dunkler: mehr Minuten der Stunde. Gestrichelt: nicht gemessen. Alle bekannten Tage zählen."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func cell(_ c: PerfHeatCell, _ cal: Calendar) -> some View {
        let share = min(1, (onlyRed ? c.red : c.yellow + c.red) / 60), box = RoundedRectangle(cornerRadius: 2)
        Group {
            if c.hours == 0 { box.strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [2, 2])) }
            // One hue, light to dark; a measured hour without a busy minute stays a faint grey.
            else if share == 0 { box.fill(.quaternary.opacity(0.6)) }
            else { box.fill((onlyRed ? Color.red : Color.orange).opacity(0.2 + 0.8 * share)) }
        }
        .frame(maxWidth: .infinity).frame(height: 18)
        .help(Self.text(c, calendar: cal))
        .accessibilityElement().accessibilityLabel(Self.text(c, calendar: cal))
    }
}

/// Every line of the range, newest first, with a filter for the level and for what ran.
struct PerfTable: View {
    let points: [PerfHistoryPoint]
    let day: Bool
    @State private var level = PerfStats.LevelFilter.all
    @State private var text = ""

    var body: some View {
        let rows = Array(PerfStats.filter(points, level: level, text: text).reversed())
        HStack {
            Picker("", selection: $level) { ForEach(PerfStats.LevelFilter.allCases) { Text($0.label).tag($0) } }
                .labelsHidden().fixedSize().accessibilityLabel(L("Level", "Stufe"))
            TextField(L("Filter by process or group", "Nach Prozess oder Gruppe filtern"), text: $text).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            Text(L("\(uiInt(rows.count)) of \(uiInt(points.count))", "\(uiInt(rows.count)) von \(uiInt(points.count))")).font(.caption).foregroundStyle(.secondary)
        }
        Table(rows) {
            TableColumn(L("Time", "Zeit")) { p in Text(day ? uiDate(p.date, date: .numeric, time: .shortened) : uiTime(p.date)) }.width(min: 70, ideal: 120)
            TableColumn(L("Level", "Stufe")) { p in Text(PerfStats.levelName(p.lvl)) }.width(min: 50, ideal: 60)
            TableColumn(L("Load/core", "Last/Kern")) { p in number(p.peakLoad, 1) }.width(min: 50, ideal: 70)
            TableColumn(L("Swap GB", "Swap GB")) { p in number(p.peakSwapGB, 1) }.width(min: 50, ideal: 70)
            TableColumn(L("Free %", "Frei %")) { p in number(p.free, 0) }.width(min: 40, ideal: 60)
            TableColumn(L("Checks", "Checks")) { p in number(p.checks.map(Double.init), 0) }.width(min: 40, ideal: 60)
            TableColumn(L("Sessions", "Sitzungen")) { p in number(p.ses.map(Double.init), 0) }.width(min: 40, ideal: 70)
            TableColumn(L("Biggest processes", "Größte Prozesse")) { p in Text(p.cause ?? "–").lineLimit(1).truncationMode(.tail) }
        }
        .frame(height: 300)
    }

    /// A dash where the sensor gave nothing.
    private func number(_ v: Double?, _ digits: Int) -> some View { Text(v.map { decimal($0, digits) } ?? "–").monospacedDigit() }
}

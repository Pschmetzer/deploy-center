// Deploy Center — the weekly and monthly report as a window (View → Report …): deploys, failures, build minutes,
// the money auto-deploy off saved in the period, the slowest builds and the projects, against the period before.
// The same figures as `deploys report --week|--month` (lib/x-report.sh), read here from this Mac's journal and the
// savings ledger already on disk. Exports as CSV (one line per project) and PDF. Reads only; nothing is sent.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct PeriodReport {
    struct Project: Identifiable, Equatable {
        let platform: String, name: String
        var deploys = 0, failed = 0
        var seconds: Double = 0
        var id: String { platform + "/" + name }
        var buildMinutes: Double { seconds / 60 }
    }
    struct Build: Identifiable, Equatable {
        let at: Date, platform: String, name: String, seconds: Double
        var id: String { "\(at.timeIntervalSince1970)|\(platform)|\(name)" }
    }

    var days = 7
    var since = Date(), until = Date()
    var deploys = 0, failed = 0, rollbacks = 0
    var buildSeconds: Double = 0
    var previousDeploys = 0, previousFailed = 0
    var previousBuildSeconds: Double = 0
    var slowest: [Build] = []
    var projects: [Project] = []
    /// Builds auto-deploy off skipped in the period (pushes that did not build), and their price when known.
    var skippedBuilds = 0
    var savedUsd: Double?
    /// An older script lists only the newest 20 skipped pushes of a project: the count is then a floor.
    var skippedAtLeast = false
    /// Failures of the period that were put right (their typical time, the median) and those still open.
    var recovered = 0, openFailures = 0
    var recoverySeconds: Double?

    var buildMinutes: Double { buildSeconds / 60 }
    var previousBuildMinutes: Double { previousBuildSeconds / 60 }
    var failRate: Double? { deploys > 0 ? Double(failed) / Double(deploys) : nil }
    var isEmpty: Bool { deploys == 0 && skippedBuilds == 0 }

    /// Builds that ran on the platform: their seconds are build minutes.
    nonisolated static func built(_ e: JournalEntry) -> Bool { [.live, .forced, .failed].contains(e.kind) }

    nonisolated static func make(_ list: [JournalEntry], days: Int, now: Date = Date(), ledger: LedgerReport? = nil) -> PeriodReport {
        let p = JournalStats.periods(list, days: days, now: now)
        let recent = JournalStats.outcomes(p.recent), before = JournalStats.outcomes(p.before)
        func secs(_ l: [JournalEntry]) -> Double { l.filter(built).reduce(0) { $0 + max(0, $1.seconds ?? 0) } }
        var r = PeriodReport(days: days, since: now.addingTimeInterval(-Double(days) * 86400), until: now)
        r.deploys = recent.count
        r.failed = recent.filter { $0.kind == .failed }.count
        r.rollbacks = recent.filter { $0.kind == .rollback }.count
        r.buildSeconds = secs(recent)
        let restores = JournalStats.restores(recent.sorted { $0.at < $1.at })
        r.recovered = restores.seconds.count
        r.openFailures = restores.open
        r.recoverySeconds = JournalStats.median(restores.seconds)
        r.previousDeploys = before.count
        r.previousFailed = before.filter { $0.kind == .failed }.count
        r.previousBuildSeconds = secs(before)
        // In steps, with typed values: one long chain of closures can be too much for the type checker.
        let timed = recent.filter { ($0.kind == .live || $0.kind == .forced) && ($0.seconds ?? 0) > 0 }
        let slowFirst = timed.sorted { a, b in
            let x: Double = a.seconds ?? 0, y: Double = b.seconds ?? 0
            return x != y ? x > y : a.name < b.name
        }
        r.slowest = slowFirst.prefix(5).map { Build(at: $0.at, platform: $0.platform, name: $0.name, seconds: $0.seconds ?? 0) }
        var by: [String: Project] = [:]
        for e in recent {
            let k = e.platform + "/" + e.name
            var pr = by[k] ?? Project(platform: e.platform, name: e.name)
            pr.deploys += 1
            if e.kind == .failed { pr.failed += 1 }
            if built(e) { pr.seconds += max(0, e.seconds ?? 0) }
            by[k] = pr
        }
        r.projects = by.values.sorted { $0.deploys != $1.deploys ? $0.deploys > $1.deploys : ($0.failed != $1.failed ? $0.failed > $1.failed : $0.name < $1.name) }
        if let ledger {
            (r.skippedBuilds, r.savedUsd) = saved(ledger, from: r.since, to: now.addingTimeInterval(-1))
            r.skippedAtLeast = floor(ledger, from: r.since)
        }
        return r
    }

    /// Whether pushes of the period may be missing: only a capped list, and all of it inside the period.
    nonisolated static func floor(_ ledger: LedgerReport, from: Date) -> Bool {
        let a = day(from)
        return ledger.projects.contains { r in
            r.skippedDays.isEmpty && r.skipped > Double(r.skippedPushes.count) && r.skippedPushes.allSatisfy { $0.day >= a }
        }
    }

    nonisolated static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    /// The pushes the ledger counts as skipped on a day inside [from, to], priced by each project's price per build
    /// (nil when a project with skipped pushes has no price: a partial sum would look like the whole).
    nonisolated static func saved(_ ledger: LedgerReport, from: Date, to: Date) -> (Int, Double?) {
        let a = day(from), b = day(to)
        var n = 0, usd: Double? = 0
        for row in ledger.projects {
            let k = row.skippedDays.isEmpty ? row.skippedPushes.filter { $0.day >= a && $0.day <= b }.count
                : row.skippedDays.filter { $0.day >= a && $0.day <= b }.reduce(0) { $0 + $1.n }
            guard k > 0 else { continue }
            n += k
            if let p = row.usdPerBuild, let u = usd { usd = u + p * Double(k) } else { usd = nil }
        }
        return (n, n == 0 ? nil : usd)
    }

    /// One line per project, a header first; cells quoted, a leading = + - @ defused for spreadsheets.
    func csv(mask: (String) -> String = { $0 }) -> String {
        func cell(_ s: String) -> String {
            let t = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s
            return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let rows = projects.map { "\(cell(mask($0.name))),\(cell($0.platform)),\($0.deploys),\($0.failed),\(Self.one($0.buildMinutes))" }
        return (["project,platform,deploys,failures,build_minutes"] + rows).joined(separator: "\n") + "\n"
    }

    /// The report as JSON for other tools: figures first, then one object per project. Names go through `mask`.
    func json(mask: (String) -> String = { $0 }) -> Data {
        let iso = ISO8601DateFormatter()
        let obj: [String: Any] = [
            "days": days, "since": iso.string(from: since), "until": iso.string(from: until),
            "deploys": deploys, "failed": failed, "rollbacks": rollbacks,
            "buildMinutes": Double(Self.one(buildMinutes)) ?? 0,
            "recovery": ["recovered": recovered, "open": openFailures, "medianSeconds": recoverySeconds.map { Int($0.rounded()) as Any } ?? NSNull()],
            "previous": ["deploys": previousDeploys, "failed": previousFailed, "buildMinutes": Double(Self.one(previousBuildMinutes)) ?? 0],
            "skippedBuilds": skippedBuilds, "savedUsd": savedUsd.map { $0 as Any } ?? NSNull(),
            "projects": projects.map { ["name": mask($0.name), "platform": $0.platform, "deploys": $0.deploys, "failed": $0.failed,
                                       "buildMinutes": Double(Self.one($0.buildMinutes)) ?? 0] as [String: Any] },
            "slowest": slowest.map { ["name": mask($0.name), "platform": $0.platform, "seconds": Int($0.seconds.rounded()), "at": iso.string(from: $0.at)] as [String: Any] },
        ]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }

    /// "week", "month", "quarter" or "<n>-days", for file names.
    nonisolated static func stem(days: Int) -> String { days == 7 ? "week" : (days == 30 ? "month" : (days == 90 ? "quarter" : "\(days)-days")) }

    /// Minutes with one decimal, the same in every language (for CSV).
    nonisolated static func one(_ v: Double) -> String { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v) }
}

// MARK: - The window

struct ReportView: View {
    @ObservedObject private var savings = SavingsModel.shared
    /// 7, 30, 90, or 0 for the free span (`customDays`).
    @AppStorage("reportDays") private var choice = 7
    @AppStorage("reportCustomDays") private var customDays = 14
    private var days: Int { choice == 0 ? max(1, min(customDays, 366)) : choice }
    @AppStorage("demoMode") private var demoMode = false
    @State private var entries: [JournalEntry] = []
    @State private var error: String?

    /// "" = everyone.
    @State private var owner = ""
    /// Made once per change, in the background: it reads the whole history.
    @State private var report: PeriodReport?
    private var inputs: String { "\(days)|\(owner)|\(entries.count)|\(entries.last?.id ?? "")|\(savings.ledgerAt?.timeIntervalSince1970 ?? 0)|\(savings.ledger != nil)|\(loaded)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Picker(L("Period", "Zeitraum"), selection: $choice) {
                    Text(L("Week", "Woche")).tag(7)
                    Text(L("Month", "Monat")).tag(30)
                    Text(L("Quarter", "Quartal")).tag(90)
                    Text(L("Span", "Spanne")).tag(0)
                }.pickerStyle(.segmented).frame(width: 320).labelsHidden()
                if choice == 0 {
                    Stepper(value: $customDays, in: 1...366) { Text(customDays == 1 ? L("1 day", "1 Tag") : L("\(customDays) days", "\(customDays) Tage")).monospacedDigit() }
                }
                if ReportOwners.all(entries).count > 1 {
                    Picker(L("Owner", "Besitzer"), selection: $owner) {
                        Text(L("Everyone", "Alle")).tag("")
                        ForEach(ReportOwners.all(entries), id: \.self) { o in Text(Demo.mask(o)).tag(o) }
                    }.fixedSize()
                }
                Spacer()
                Button(L("Export CSV …", "CSV exportieren …")) { exportCSV() }.disabled(report?.projects.isEmpty ?? true)
                Button(L("Export JSON …", "JSON exportieren …")) { if let r = report { save(r.json(mask: Demo.mask), type: .json, ext: "json") } }.disabled(report == nil)
                Button(L("Export PDF …", "PDF exportieren …")) { exportPDF() }.disabled(report == nil)
            }.padding(12)
            Divider()
            ScrollView {
                if let report { ReportBody(report: report).padding(16) }
                else { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")).padding(24).frame(maxWidth: .infinity) }
            }
            if let error { ErrorText(error).padding(.horizontal, 16).padding(.bottom, 10) }
            ReportAutoBar().padding(.horizontal, 16).padding(.bottom, 10)
        }
        .frame(minWidth: 560, minHeight: 480)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in reload() }
        .task { if savings.ledger == nil { await savings.loadLedger() } }
        .task(id: inputs) {
            // The savings are not split by owner: left out while one is picked.
            let list = ReportOwners.filter(entries, owner: owner), n = days, ledger = owner.isEmpty ? savings.ledger : nil
            let made = await Task.detached(priority: .userInitiated) { PeriodReport.make(list, days: n, ledger: ledger) }.value
            if !Task.isCancelled, loaded { report = made }
        }
    }

    @State private var loaded = false
    private func reload() {
        Task {
            entries = await Task.detached(priority: .userInitiated) { Journal.load(limit: .max) }.value
            loaded = true
        }
    }

    private var fileStem: String {
        // Gregorian, whatever calendar the Mac uses (localDay).
        "deploy-report-\(PeriodReport.stem(days: days))-\(localDay())"
    }

    private func save(_ data: Data, type: UTType, ext: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = fileStem + "." + ext
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic); error = nil }
        catch { self.error = L("Could not save: \(error.localizedDescription)", "Konnte nicht speichern: \(error.localizedDescription)") }
    }

    private func exportCSV() { if let r = report { save(Data(r.csv(mask: Demo.mask).utf8), type: .commaSeparatedText, ext: "csv") } }

    @MainActor private func exportPDF() {
        guard let r = report, let data = ReportPDF.make(r) else { error = L("The PDF could not be made.", "Das PDF ließ sich nicht erstellen."); return }
        save(data, type: .pdf, ext: "pdf")
    }
}

/// The report as a PDF on A4 pages: the view of the window, as wide as a page, cut into page-high
/// slices, so a long project list runs over onto more pages. Used by the window and by Shortcuts.
enum ReportPDF {
    @MainActor static func make(_ report: PeriodReport) -> Data? {
        let r = ImageRenderer(content: ReportBody(report: report, printed: true).padding(32).frame(width: PDFPaging.pageWidth).background(Color.white).environment(\.colorScheme, .light))
        let data = NSMutableData()
        let blank = blankRows(r.cgImage)
        r.render { size, draw in
            guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return }
            var box = CGRect(x: 0, y: 0, width: PDFPaging.pageWidth, height: PDFPaging.pageHeight)
            guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            let margin = PDFPaging.margin, total = Int(size.height.rounded(.up))
            let starts = PDFPaging.starts(height: total, page: Int(PDFPaging.pageHeight - 2 * margin), blank: blank)
            for (page, start) in starts.enumerated() {
                let end = page + 1 < starts.count ? starts[page + 1] : total
                ctx.beginPDFPage(nil)
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: PDFPaging.pageHeight - margin - CGFloat(end - start), width: PDFPaging.pageWidth, height: CGFloat(end - start)))
                // The page's top margin shows the content's row `start`.
                ctx.translateBy(x: 0, y: PDFPaging.pageHeight - margin - size.height + CGFloat(start))
                draw(ctx)
                ctx.restoreGState()
                ctx.endPDFPage()
            }
            ctx.closePDF()
        }
        return data.length > 0 ? data as Data : nil
    }

    /// The rows of the picture (top first, one per point at scale 1) that are plain white: a page may end there.
    static func blankRows(_ image: CGImage?) -> [Bool] {
        guard let image else { return [] }
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h)
        let drawn = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return [] }
        return (0..<h).map { y in px[(y * w)..<((y + 1) * w)].allSatisfy { $0 > 250 } }
    }
}

/// A4 in points, and how a tall content is cut into pages.
enum PDFPaging {
    static let pageWidth: CGFloat = 595, pageHeight: CGFloat = 842
    static let margin: CGFloat = 32
    /// Where each page starts in the content: at the last blank row that fits on the page before it
    /// (looked for in its lower half), else after a full page.
    static func starts(height: Int, page: Int, blank: [Bool]) -> [Int] {
        var out = [0]
        while page > 1, let s = out.last, height - s > page {
            var y = s + page
            while y > s + page / 2, !(y < blank.count && blank[y]) { y -= 1 }
            out.append(y > s + page / 2 ? y : s + page)
        }
        return out
    }
    static func pageCount(contentHeight: CGFloat) -> Int { max(1, Int((contentHeight / pageHeight).rounded(.up))) }
    /// The upward shift of the content's drawing space for `page` (0 = first): page 0 shows the content's
    /// top, so the content's bottom edge lies below the page and later pages pull the content up.
    static func shift(page: Int, contentHeight: CGFloat) -> CGFloat { CGFloat(page + 1) * pageHeight - contentHeight }
}

/// The figures and lists, shared by the window and the PDF.
struct ReportBody: View {
    let report: PeriodReport
    var printed = false

    private var title: String {
        switch report.days {
        case 7: return L("Weekly report", "Wochenbericht")
        case 30: return L("Monthly report", "Monatsbericht")
        case 90: return L("Quarterly report", "Quartalsbericht")
        default: return L("Report, \(report.days) days", "Bericht, \(report.days) Tage")
        }
    }
    private var span: String {
        let f = DateFormatter(); f.locale = uiLocale; f.dateStyle = .medium; f.timeStyle = .none
        return "\(f.string(from: report.since)) – \(f.string(from: report.until))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(span).foregroundStyle(.secondary)
            }
            if report.isEmpty {
                Text(L("Nothing in the journal for this time. Deploys from the app and from `deploys` are counted here once they ran.",
                       "Nichts im Journal für diese Zeit. Deploys aus der App und von `deploys` zählen hier, sobald sie liefen."))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 10) {
                tile(L("Deploys", "Deploys"), "\(report.deploys)", delta(report.deploys, report.previousDeploys))
                tile(L("Failures", "Fehler"), "\(report.failed)",
                     Self.failureDetail(report.failRate, before: report.previousFailed, any: report.previousDeploys > 0))
                tile(L("Build minutes", "Build-Minuten"), Self.mins(report.buildMinutes),
                     report.previousBuildMinutes > 0 ? L("\(Self.mins(report.previousBuildMinutes)) before", "\(Self.mins(report.previousBuildMinutes)) davor") : nil)
                tile(L("Saved", "Gespart"), savedText,
                     report.skippedBuilds > 0 ? (report.skippedAtLeast ? "≥ " : "") + L("\(plural(report.skippedBuilds, "build", "builds")) skipped", "\(plural(report.skippedBuilds, "Build", "Builds")) übersprungen") : nil)
                if report.recovered + report.openFailures > 0 {
                    tile(L("Recovery", "Erholungszeit"), report.recoverySeconds.map(Self.timeText) ?? "–",
                         Self.recoveryDetail(typical: report.recoverySeconds != nil, open: report.openFailures))
                }
            }
            if !report.slowest.isEmpty {
                section(L("Slowest builds", "Langsamste Builds"))
                ForEach(report.slowest) { b in
                    HStack {
                        Text(Self.duration(b.seconds)).monospacedDigit().frame(width: 64, alignment: .trailing)
                        Text(Demo.mask(b.name)).fontWeight(.medium)
                        Text(b.platform).foregroundStyle(.secondary)
                        Spacer()
                        Text(b.at.formatted(Date.FormatStyle.dateTime.day().month().hour().minute().locale(uiLocale))).foregroundStyle(.secondary)
                    }
                }
            }
            if !report.projects.isEmpty {
                section(L("Projects", "Projekte"))
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow {
                        Text(L("Project", "Projekt"))
                        Text(L("Deploys", "Deploys"))
                        Text(L("Failed", "Fehlgeschlagen"))
                        Text(L("Build min.", "Build-Min."))
                    }.font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(report.projects) { p in
                        GridRow {
                            Text("\(Demo.mask(p.name)) · \(p.platform)").lineLimit(1)
                            Text("\(p.deploys)").monospacedDigit()
                            Text("\(p.failed)").monospacedDigit().foregroundStyle(p.failed > 0 ? Color.red : Color.primary)
                            Text(Self.mins(p.buildMinutes)).monospacedDigit()
                        }
                    }
                }
            }
            if printed {
                Text(L("Deploy Center · from this Mac's journal; savings are an estimate", "Deploy Center · aus dem Journal dieses Macs; die Ersparnis ist eine Schätzung"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var savedText: String {
        if let u = report.savedUsd { return SavingsFormat.usdShort(u) }
        return report.skippedBuilds > 0 ? (report.skippedAtLeast ? "≥ " : "") + L(plural(report.skippedBuilds, "build", "builds"), plural(report.skippedBuilds, "Build", "Builds")) : "–"
    }

    private func delta(_ now: Int, _ before: Int) -> String? {
        guard before > 0 || now > 0 else { return nil }
        let d = now - before
        return L("\(d >= 0 ? "+" : "")\(d) against before", "\(d >= 0 ? "+" : "")\(d) gegenüber davor")
    }

    private func section(_ t: String) -> some View {
        Text(t).font(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader)
    }

    private func tile(_ label: String, _ value: String, _ sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit()
            if let sub { Text(sub).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }

    /// "45 s", "12 m", "1 h 20 m", "2 d 4 h", as `deploys recovery` writes a time.
    nonisolated static func timeText(_ seconds: Double) -> String {
        let s = max(0, Journal.safeInt(seconds))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) m" }
        if s < 86_400 { return "\(s / 3600) h \(s % 3600 / 60) m" }
        return "\(s / 86_400) d \(s % 86_400 / 3600) h"
    }

    /// Under the time: "typical · 1 open".
    nonisolated static func recoveryDetail(typical: Bool, open: Int) -> String? {
        let parts = [typical ? L("typical", "typisch") : nil, open > 0 ? L("\(open) open", "\(open) offen") : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Measured build minutes: whole minutes, one decimal below ten.
    nonisolated static func mins(_ v: Double) -> String {
        v < 10 ? uiNumber(v, digits: 0...1) : uiInt(Int(v.rounded()))
    }

    /// "20 % of deploys · 3 before": the share now and the count in the span before, when there was one.
    nonisolated static func failureDetail(_ rate: Double?, before: Int, any: Bool) -> String? {
        let parts = [rate.map { L("\(Int(($0 * 100).rounded())) % of deploys", "\(Int(($0 * 100).rounded())) % der Deploys") },
                     any ? L("\(before) before", "\(before) davor") : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    nonisolated static func duration(_ s: Double) -> String {
        let t = Int(s.rounded())
        return t >= 60 ? "\(t / 60)m \(t % 60)s" : "\(t)s"
    }
}

struct ReportCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(L("Report …", "Bericht …")) { openWindow(id: "report"); NSApp.activate(ignoringOtherApps: true) }
                .keyboardShortcut("b", modifiers: [.command, .control])
        }
    }
}

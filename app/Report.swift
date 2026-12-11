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
        if let ledger { (r.skippedBuilds, r.savedUsd) = saved(ledger, from: r.since, to: now) }
        return r
    }

    /// The pushes the ledger lists as skipped on a day inside [from, to], priced by each project's price per build
    /// (nil when a project with skipped pushes has no price: a partial sum would look like the whole).
    nonisolated static func saved(_ ledger: LedgerReport, from: Date, to: Date) -> (Int, Double?) {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        let a = f.string(from: from), b = f.string(from: to)
        var n = 0, usd: Double? = 0
        for row in ledger.projects {
            let k = row.skippedPushes.filter { $0.day >= a && $0.day <= b }.count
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

    /// Minutes with one decimal, the same in every language (for CSV).
    nonisolated static func one(_ v: Double) -> String { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v) }
}

// MARK: - The window

struct ReportView: View {
    @ObservedObject private var savings = SavingsModel.shared
    @AppStorage("reportDays") private var days = 7
    @AppStorage("demoMode") private var demoMode = false
    @State private var entries: [JournalEntry] = []
    @State private var error: String?

    private var report: PeriodReport { PeriodReport.make(entries, days: days, ledger: savings.ledger) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Picker(L("Period", "Zeitraum"), selection: $days) {
                    Text(L("Week", "Woche")).tag(7)
                    Text(L("Month", "Monat")).tag(30)
                }.pickerStyle(.segmented).frame(width: 200).labelsHidden()
                Spacer()
                Button(L("Export CSV …", "CSV exportieren …")) { exportCSV() }.disabled(report.projects.isEmpty)
                Button(L("Export PDF …", "PDF exportieren …")) { exportPDF() }
            }.padding(12)
            Divider()
            ScrollView { ReportBody(report: report).padding(16) }
            if let error { ErrorText(error).padding(.horizontal, 16).padding(.bottom, 10) }
        }
        .frame(minWidth: 560, minHeight: 480)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in reload() }
        .task { if savings.ledger == nil { await savings.loadLedger() } }
    }

    private func reload() { entries = Journal.load(limit: .max) }

    private var fileStem: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return "deploy-report-\(days == 7 ? "week" : "month")-\(f.string(from: Date()))"
    }

    private func save(_ data: Data, type: UTType, ext: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = fileStem + "." + ext
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic); error = nil }
        catch { self.error = L("Could not save: \(error.localizedDescription)", "Konnte nicht speichern: \(error.localizedDescription)") }
    }

    private func exportCSV() { save(Data(report.csv(mask: Demo.mask).utf8), type: .commaSeparatedText, ext: "csv") }

    /// The same view as in the window, on one A4-wide PDF page as tall as it needs.
    @MainActor private func exportPDF() {
        let r = ImageRenderer(content: ReportBody(report: report, printed: true).padding(32).frame(width: 595).background(Color.white).environment(\.colorScheme, .light))
        let data = NSMutableData()
        r.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil); draw(ctx); ctx.endPDFPage(); ctx.closePDF()
        }
        guard data.length > 0 else { error = L("The PDF could not be made.", "Das PDF ließ sich nicht erstellen."); return }
        save(data as Data, type: .pdf, ext: "pdf")
    }
}

/// The figures and lists, shared by the window and the PDF.
struct ReportBody: View {
    let report: PeriodReport
    var printed = false

    private var title: String { report.days == 7 ? L("Weekly report", "Wochenbericht") : L("Monthly report", "Monatsbericht") }
    private var span: String {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none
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
                     report.failRate.map { L("\(Int(($0 * 100).rounded())) % of deploys", "\(Int(($0 * 100).rounded())) % der Deploys") })
                tile(L("Build minutes", "Build-Minuten"), Self.mins(report.buildMinutes),
                     report.previousBuildMinutes > 0 ? L("\(Self.mins(report.previousBuildMinutes)) before", "\(Self.mins(report.previousBuildMinutes)) davor") : nil)
                tile(L("Saved", "Gespart"), savedText,
                     report.skippedBuilds > 0 ? L("\(report.skippedBuilds) \(report.skippedBuilds == 1 ? "build" : "builds") skipped", "\(report.skippedBuilds) \(report.skippedBuilds == 1 ? "Build" : "Builds") übersprungen") : nil)
            }
            if !report.slowest.isEmpty {
                section(L("Slowest builds", "Langsamste Builds"))
                ForEach(report.slowest) { b in
                    HStack {
                        Text(Self.duration(b.seconds)).monospacedDigit().frame(width: 64, alignment: .trailing)
                        Text(Demo.mask(b.name)).fontWeight(.medium)
                        Text(b.platform).foregroundStyle(.secondary)
                        Spacer()
                        Text(b.at, format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary)
                    }
                }
            }
            if !report.projects.isEmpty {
                section(L("Projects", "Projekte"))
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow {
                        Text(L("Project", "Projekt"))
                        Text(L("Deploys", "Deploys"))
                        Text(L("Failed", "Fehler"))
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
        return report.skippedBuilds > 0 ? "\(report.skippedBuilds)" : "–"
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

    /// Measured build minutes: whole minutes, one decimal below ten.
    nonisolated static func mins(_ v: Double) -> String {
        v < 10 ? v.formatted(.number.precision(.fractionLength(0...1))) : Int(v.rounded()).formatted()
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
                .keyboardShortcut("r", modifiers: [.command, .option])
        }
    }
}

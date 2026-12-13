// Deploy Center — the report by GitHub owner, and saving it by itself: every Monday the week, on the first of a
// month the month, as PDF files in a folder the person chose. Only while the app is open; off until switched on.

import SwiftUI
import AppKit

enum ReportOwners {
    /// "owner" of "owner/name" (or "host/group/name"); nil without a repo.
    static func owner(_ e: JournalEntry) -> String? {
        let parts = (e.repo ?? "").split(separator: "/")
        guard parts.count >= 2 else { return nil }
        return String(parts[parts.count - 2])
    }
    static func all(_ entries: [JournalEntry]) -> [String] { Set(entries.compactMap(owner)).sorted() }
    /// Everything for an empty owner.
    static func filter(_ entries: [JournalEntry], owner want: String) -> [JournalEntry] {
        want.isEmpty ? entries : entries.filter { owner($0) == want }
    }
}

enum ReportAuto {
    static let folderKey = "reportAutoFolder", weeklyKey = "reportAutoWeekly", monthlyKey = "reportAutoMonthly"

    struct Due: Equatable { let days: Int; let name: String; let key: String; let stamp: String }

    /// What is due now: once per ISO week (from Monday) and once per month.
    static func due(weekly: Bool, monthly: Bool, done: (String) -> String?, now: Date = Date(), calendar: Calendar = .current) -> [Due] {
        var iso = Calendar(identifier: .iso8601); iso.timeZone = calendar.timeZone
        var out: [Due] = []
        let w = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        let week = String(format: "%04d-W%02d", w.yearForWeekOfYear ?? 0, w.weekOfYear ?? 0)
        let m = calendar.dateComponents([.year, .month], from: now)
        let month = String(format: "%04d-%02d", m.year ?? 0, m.month ?? 0)
        if weekly, done("reportAutoLastWeek") != week { out.append(Due(days: 7, name: "deploy-report-week-\(week).pdf", key: "reportAutoLastWeek", stamp: week)) }
        // The file is named after the month its 30 days mostly cover: the one before.
        let before = calendar.dateComponents([.year, .month], from: calendar.date(byAdding: .month, value: -1, to: now) ?? now)
        let covered = String(format: "%04d-%02d", before.year ?? 0, before.month ?? 0)
        if monthly, done("reportAutoLastMonth") != month { out.append(Due(days: 30, name: "deploy-report-month-\(covered).pdf", key: "reportAutoLastMonth", stamp: month)) }
        return out
    }

    /// Started with the app (also with only the menu bar): once an hour.
    @MainActor private static var loop: Task<Void, Never>?
    @MainActor static func start() {
        guard loop == nil else { return }
        loop = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                run()
                try? await Task.sleep(nanoseconds: 3_540_000_000_000)
            }
        }
    }

    @MainActor static func run() {
        let d = UserDefaults.standard
        guard !Demo.on, let folder = d.string(forKey: folderKey), !folder.isEmpty else { return }
        let todo = due(weekly: d.bool(forKey: weeklyKey), monthly: d.bool(forKey: monthlyKey), done: { d.string(forKey: $0) })
        guard !todo.isEmpty else { return }
        let entries = Journal.load(limit: .max)
        for t in todo {
            let report = PeriodReport.make(entries, days: t.days, ledger: SavingsModel.shared.ledger)
            guard let pdf = ReportPDF.make(report) else { continue }
            do {
                try pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent(t.name), options: .atomic)
                d.set(t.stamp, forKey: t.key)
            } catch { Log.write("report: could not save \(t.name) (\(error.localizedDescription))") }
        }
    }
}

/// At the bottom of the report window.
struct ReportAutoBar: View {
    @AppStorage(ReportAuto.folderKey) private var folder = ""
    @AppStorage(ReportAuto.weeklyKey) private var weekly = false
    @AppStorage(ReportAuto.monthlyKey) private var monthly = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle(L("Save each week", "Jede Woche ablegen"), isOn: $weekly).disabled(folder.isEmpty)
            Toggle(L("Save each month", "Jeden Monat ablegen"), isOn: $monthly).disabled(folder.isEmpty)
            Button(folder.isEmpty ? L("Choose a folder …", "Ordner wählen …") : (folder as NSString).lastPathComponent) { choose() }
                .help(L("Where the PDF files go. Saved while Deploy Center runs.", "Wohin die PDF-Dateien gehen. Abgelegt, während Deploy Center läuft."))
        }
        .toggleStyle(.checkbox).font(.caption)
        .onChange(of: weekly) { _, on in if on { ReportAuto.run() } }
        .onChange(of: monthly) { _, on in if on { ReportAuto.run() } }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { folder = u.path }
    }
}

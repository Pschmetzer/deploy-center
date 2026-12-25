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
    static let savedKey = "reportAutoSavedAt", errorKey = "reportAutoError"

    struct Due: Equatable { let days: Int; let end: Date; let name: String; let key: String; let stamp: String }

    /// What is due now: once per ISO week (from Monday) and once per month.
    static func due(weekly: Bool, monthly: Bool, done: (String) -> String?, now: Date = Date(), calendar: Calendar = .current) -> [Due] {
        var iso = Calendar(identifier: .iso8601); iso.timeZone = calendar.timeZone
        var out: [Due] = []
        // The files cover the whole period before: last week Monday to Monday, last month 1st to 1st.
        let weekStart = iso.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let lastWeek = iso.date(byAdding: .day, value: -7, to: weekStart) ?? weekStart
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        func week(_ d: Date) -> String {
            let w = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
            return String(format: "%04d-W%02d", w.yearForWeekOfYear ?? 0, w.weekOfYear ?? 0)
        }
        func month(_ d: Date) -> String {
            let m = calendar.dateComponents([.year, .month], from: d)
            return String(format: "%04d-%02d", m.year ?? 0, m.month ?? 0)
        }
        if weekly, done("reportAutoLastWeek") != week(now) {
            out.append(Due(days: 7, end: weekStart, name: "deploy-report-week-\(week(lastWeek)).pdf", key: "reportAutoLastWeek", stamp: week(now)))
        }
        if monthly, done("reportAutoLastMonth") != month(now) {
            let days = calendar.dateComponents([.day], from: lastMonth, to: monthStart).day ?? 30
            out.append(Due(days: days, end: monthStart, name: "deploy-report-month-\(month(lastMonth)).pdf", key: "reportAutoLastMonth", stamp: month(now)))
        }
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
        // Every deploy ever, archives included: read off the main thread.
        Task { @MainActor in
            write(todo, await Task.detached(priority: .utility) { Journal.load(limit: .max) }.value, to: folder)
        }
    }

    @MainActor private static func write(_ todo: [Due], _ entries: [JournalEntry], to folder: String) {
        let d = UserDefaults.standard
        for t in todo {
            let report = PeriodReport.make(entries, days: t.days, now: t.end, ledger: SavingsModel.shared.ledger)
            guard let pdf = ReportPDF.make(report) else { continue }
            do {
                try pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent(t.name), options: .atomic)
                d.set(t.stamp, forKey: t.key)
                d.set(Date().timeIntervalSince1970, forKey: savedKey)
                d.removeObject(forKey: errorKey)
            } catch {
                Log.write("report: could not save \(t.name) (\(error.localizedDescription))")
                // Told once; the line under the boxes stays until a report is saved again.
                if (d.string(forKey: errorKey) ?? "").isEmpty {
                    Notify.post(L("Report not saved", "Bericht nicht abgelegt"), t.name + ": " + error.localizedDescription, failed: true)
                }
                d.set(error.localizedDescription, forKey: errorKey)
            }
        }
    }
}

/// At the bottom of the report window.
struct ReportAutoBar: View {
    @AppStorage(ReportAuto.folderKey) private var folder = ""
    @AppStorage(ReportAuto.weeklyKey) private var weekly = false
    @AppStorage(ReportAuto.monthlyKey) private var monthly = false
    @AppStorage(ReportAuto.savedKey) private var savedAt = 0.0
    @AppStorage(ReportAuto.errorKey) private var saveError = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            boxes
            if (weekly || monthly) && !saveError.isEmpty {
                Text(L("Not saved: ", "Nicht abgelegt: ") + saveError).font(.caption).foregroundStyle(Color.dangerText)
            } else if (weekly || monthly) && savedAt > 0 {
                Text(L("Last saved: ", "Zuletzt abgelegt: ") + Date(timeIntervalSince1970: savedAt).formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var boxes: some View {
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

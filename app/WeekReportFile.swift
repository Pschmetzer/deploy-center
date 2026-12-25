// Deploy Center — the week report as a Markdown file, written by itself from Monday 9:00 when the switch is on:
// the costs sheet's report and the month report of the history. It only writes a file; nothing is sent or started.

import Foundation

enum WeekReportFile {
    static let enabledKey = "weeklyReportFile"
    static let lastKey = "lastWeekReportFile"
    /// Held while one is written, so a second tick does not write it again.
    @MainActor static var running = false

    /// The Monday (as `localDay`) a report is due for; nil when none is. From Monday 9:00, and on a later day
    /// when the Mac was off on Monday (only after a first report: switching it on mid-week waits for Monday).
    nonisolated static func due(last: String?, now: Date, calendar: Calendar = .current) -> String? {
        guard let monday = WeekGoals.mondayStart(now, calendar: calendar), calendar.component(.hour, from: now) >= 9 else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: monday)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        if let last { return last < day ? day : nil }
        return calendar.isDate(monday, inSameDayAs: now) ? day : nil
    }

    /// The report's text. The month is the one the last week ended in, so a Monday on the 1st does not report an
    /// empty month. `demo` leaves project names out of both parts.
    static func markdown(costs: Costs?, budget: Double, entries: [JournalEntry], today: String, now: Date,
                         calendar: Calendar = .current, demo: Bool) -> String {
        let monday = WeekGoals.mondayStart(now, calendar: calendar) ?? now
        let lastDay = calendar.date(byAdding: .day, value: -1, to: monday) ?? now
        var parts: [String] = []
        if let costs { parts.append(CostInsights.report(costs, budget: budget, today: today, names: !demo)) }
        parts.append(JournalStats.monthReport(entries, month: lastDay, calendar: calendar, mask: { demo ? Demo.mask($0) : $0 }) + "\n")
        return parts.joined(separator: "\n")
    }

    static var folder: URL { QuitApps.configDir.appendingPathComponent("reports") }
    static func url(monday: String, in folder: URL) -> URL { folder.appendingPathComponent("week-\(monday).md") }
}

extension Store {
    /// Called with the other reminders. The costs are read first when Vercel is connected and none are there yet.
    func weekReportFileIfDue(now: Date = Date()) {
        let d = UserDefaults.standard
        guard d.bool(forKey: WeekReportFile.enabledKey), !WeekReportFile.running, doctor != nil,
              let monday = WeekReportFile.due(last: d.string(forKey: WeekReportFile.lastKey), now: now) else { return }
        WeekReportFile.running = true
        Task {
            defer { WeekReportFile.running = false }
            if costs == nil, doctor?.vercelLoggedIn == true { await loadExtras() }
            let entries = await Task.detached { Journal.load(limit: Journal.maxEntries) }.value
            let text = WeekReportFile.markdown(costs: costs, budget: d.double(forKey: "monthlyBudget"), entries: entries,
                                               today: CostsSheet.today(), now: now, demo: Demo.on)
            do {
                try PrivateFile.write(Data(text.utf8), to: WeekReportFile.url(monday: monday, in: WeekReportFile.folder))
            } catch {
                Log.write("week report: not saved (\(error.localizedDescription))")
                return
            }
            d.set(monday, forKey: WeekReportFile.lastKey)
            Notify.remind(L("Week report saved", "Wochenbericht gespeichert"),
                          L("week-\(monday).md, open it from Settings.", "week-\(monday).md, über die Einstellungen öffnen."),
                          id: "week-report-file")
        }
    }
}

// Deploy Center for iPhone — The audit log on screen: what was done on this phone, a section per day (as the history).
// Read only: it starts nothing, changes nothing and sends nothing. The words and the grouping are in AuditExtras.swift.

import SwiftUI

struct AuditLogView: View {
    @ObservedObject var store: PhoneStore
    /// nil while reading.
    @State private var rows: [AuditLog.Row]?
    /// There are log files, but nothing could be read from them: that is not "no entries".
    @State private var unreadable = false
    /// Opens on today; "All" shows the older days.
    @State private var todayOnly = true

    var body: some View {
        List {
            if let rows {
                let shown = todayOnly ? AuditLog.today(rows, now: Date(), calendar: .current) : rows
                if unreadable {
                    Label(L("The audit log could not be read.", "Das Audit-Log konnte nicht gelesen werden."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningText)
                    Button(L("Try again", "Erneut versuchen")) { Task { await load() } }
                } else if rows.isEmpty {
                    ContentUnavailableView(L("No entries yet", "Noch keine Einträge"), systemImage: "list.bullet.rectangle",
                                           description: Text(L("What you do on this iPhone, such as a deploy or a new key, is listed here.",
                                                               "Was du auf diesem iPhone tust, etwa ein Deploy oder ein neuer Schlüssel, steht hier.")))
                } else if shown.isEmpty {
                    ContentUnavailableView {
                        Label(L("Nothing today", "Heute nichts"), systemImage: "calendar")
                    } actions: {
                        Button(L("Show all entries", "Alle Einträge zeigen")) { todayOnly = false }
                    }
                }
                ForEach(AuditLog.days(shown, calendar: .current), id: \.day) { d in
                    Section(header(d.day)) {
                        ForEach(Array(d.rows.enumerated()), id: \.offset) { _, r in row(r) }
                    }
                }
            } else {
                ProgressView(L("Reading the log", "Log wird gelesen"))
            }
        }
        .navigationTitle(L("Audit log", "Audit-Log"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top) {
            Picker(L("Show", "Zeigen"), selection: $todayOnly) {
                Text(L("Today", "Heute")).tag(true)
                Text(L("All", "Alle")).tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        // The demo shows invented entries, never this phone's own log.
        if store.demo { rows = AuditLog.rows(AuditLog.demo(now: Date())); return }
        // Up to several monthly files: read off the main thread.
        let read = await Task.detached { () -> (text: String, files: Int) in
            (AuditTrail.read(), AuditTrail.files(in: AuditTrail.dir).count)
        }.value
        let found = AuditLog.rows(read.text)
        unreadable = read.files > 0 && found.isEmpty
        rows = found
    }

    private func header(_ day: Date?) -> String {
        guard let day else { return L("Without a time", "Ohne Zeit") }
        let date = day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(appLocale))
        if Calendar.current.isDateInToday(day) { return L("Today, \(date)", "Heute, \(date)") }
        if Calendar.current.isDateInYesterday(day) { return L("Yesterday, \(date)", "Gestern, \(date)") }
        return date
    }

    private func row(_ r: AuditLog.Row) -> some View {
        // With names hidden only what happened and on which host: project, login and detail can all name someone.
        let hidden = PhoneStore.hideNames
        let time = ISO8601DateFormatter().date(from: r.at)?.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)) ?? ""
        let place = [hidden ? "" : r.name, r.platform].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(AuditLog.title(r.event))
                Spacer()
                Text(time).font(.caption).foregroundStyle(.secondary)
            }
            if !place.isEmpty { Text(place).font(.subheadline).foregroundStyle(.secondary) }
            if !hidden, !r.detail.isEmpty { Text(r.detail).font(.caption).foregroundStyle(.secondary) }
            if !hidden, !r.by.isEmpty { Text(L("By \(r.by)", "Von \(r.by)")).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

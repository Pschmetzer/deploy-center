// Deploy Center for iPhone — The month calendar of the Insights page: which days had deploys, and how they ended.
// Reads the histories the app holds; starts nothing.

import SwiftUI

/// A record with the project it belongs to, for the list of one day.
struct DayDeploy: Identifiable {
    let project: PhoneProject
    let record: DeployRecord
    var id: String { project.key + "/" + record.id }
}

struct InsightsCalendar: View {
    @ObservedObject var store: PhoneStore
    /// Every project's history, read once by the page.
    let histories: [String: [DeployRecord]]
    @Binding var month: Date
    @State private var pickedDay: Int?
    @ScaledMetric(relativeTo: .caption2) private var cellHeight: CGFloat = 30
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var days

    private var cal: Calendar { var c = Calendar.current; c.locale = appLocale; return c }
    private var records: [DeployRecord] { histories.values.flatMap { $0 } }
    private var isCurrentMonth: Bool { cal.isDate(month, equalTo: Date(), toGranularity: .month) }
    /// The oldest month the histories reach into: no paging back into nothing.
    private var hasEarlier: Bool {
        guard let oldest = records.compactMap({ $0.finishedAt ?? $0.at }).min(),
              let start = cal.date(from: cal.dateComponents([.year, .month], from: month)) else { return false }
        return oldest < start
    }

    var body: some View {
        let m = DeployCalendar.month(of: month, records: records)
        let title = month.formatted(.dateTime.month(.wide).year().locale(appLocale))
        Section {
            HStack {
                Button { page(-1) } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                    .disabled(!hasEarlier)
                Spacer()
                VStack(spacing: 2) {
                    Text(m.countText).font(.footnote).foregroundStyle(.secondary)
                    if !isCurrentMonth { Button(L("Today", "Heute")) { month = Date() }.font(.footnote) }
                }
                Spacer()
                Button { page(1) } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44) }
                    .disabled(isCurrentMonth)
            }
            .buttonStyle(.borderless)
            // VoiceOver: one element, swipe up or down to change the month.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + ", " + summary(m))
            .accessibilityAdjustableAction { d in
                switch d {
                case .increment: if !isCurrentMonth { page(1) }
                case .decrement: if hasEarlier { page(-1) }
                @unknown default: break
                }
            }
            // ← and → on a hardware keyboard change the month (on this one row, so the keys exist once).
            .background {
                Group {
                    Button("") { if hasEarlier { page(-1) } }.keyboardShortcut(.leftArrow, modifiers: [])
                    Button("") { if !isCurrentMonth { page(1) } }.keyboardShortcut(.rightArrow, modifiers: [])
                }
                .opacity(0).accessibilityHidden(true)
            }
            .sheet(item: Binding(get: { pickedDay.map { DayPick(day: $0) } }, set: { pickedDay = $0?.day })) { pick in
                NavigationStack { dayList(pick.day) }
                    .presentationDetents([.medium, .large])
            }
            if typeSize.isAccessibilitySize {
                // Seven columns do not fit two-digit days at the largest sizes: the days with deploys as a list.
                let busy = m.cells.filter { $0.good + $0.failed > 0 }
                if busy.isEmpty { Text(L("No deploys this month.", "Keine Deploys in diesem Monat.")).foregroundStyle(.secondary) }
                ForEach(busy, id: \.day) { c in
                    Button { pickedDay = c.day } label: { Text(label(c)) }
                }
            } else {
                grid(m)
            }
        } header: {
            Text(title).textCase(nil)
        }
    }

    private func grid(_ m: DeployCalendar.Month) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let today = isCurrentMonth ? cal.component(.day, from: Date()) : nil
        return LazyVGrid(columns: cols, spacing: 4) {
            // The weekday row, from the calendar's first weekday, in the app's language.
            ForEach(Array(weekdays.enumerated()), id: \.offset) { _, w in
                Text(w).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity).accessibilityHidden(true)
            }
            ForEach(0..<m.leading, id: \.self) { _ in Color.clear.frame(height: cellHeight).accessibilityHidden(true) }
            ForEach(m.cells, id: \.day) { c in
                VStack(spacing: 0) {
                    Text("\(c.day)").font(.caption2.weight(c.day == today ? .bold : .regular))
                    // Not only red and green: a failure day also gets a mark.
                    if c.failed > 0 { Image(systemName: "exclamationmark").font(.system(size: 7, weight: .bold)).accessibilityHidden(true) }
                }
                .frame(maxWidth: .infinity, minHeight: cellHeight)
                .background(fill(c), in: RoundedRectangle(cornerRadius: 6))
                .overlay { if c.day == today { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                .contentShape(Rectangle())
                .onTapGesture { if c.good + c.failed > 0 { pickedDay = c.day } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(c))
                .accessibilityAddTraits(c.good + c.failed > 0 ? .isButton : [])
                .accessibilityAction { if c.good + c.failed > 0 { pickedDay = c.day } }
                .accessibilityRotorEntry(id: c.day, in: days)
            }
        }
        // Swipe left or right to change the month.
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) else { return }
            if v.translation.width < -40, !isCurrentMonth { page(1) } else if v.translation.width > 40, hasEarlier { page(-1) }
        })
        // VoiceOver: the days with deploys in the rotor, no 31 swipes.
        .accessibilityRotor(L("Deploy days", "Deploy-Tage")) {
            ForEach(m.cells.filter { $0.good + $0.failed > 0 }, id: \.day) { c in
                AccessibilityRotorEntry(Text(label(c)), id: c.day, in: days)
            }
        }
    }

    private var weekdays: [String] {
        // The symbols in the app's language, the order of the calendar the grid uses (DeployCalendar.month).
        let s = cal.veryShortStandaloneWeekdaySymbols, first = Calendar.current.firstWeekday
        return (0..<7).map { s[(first - 1 + $0) % 7] }
    }

    /// Checked colours (`successText`, `errorText`) as a fill; a day with both is split, so a recovered day shows.
    private func fill(_ c: DeployCalendar.Cell) -> AnyShapeStyle {
        let o = contrast == .increased ? 0.6 : 0.35
        if c.failed > 0 && c.good > 0 {
            return AnyShapeStyle(LinearGradient(stops: [.init(color: Color.errorText.opacity(o), location: 0.5), .init(color: Color.successText.opacity(o), location: 0.5)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        return c.failed > 0 ? AnyShapeStyle(Color.errorText.opacity(o)) : c.good > 0 ? AnyShapeStyle(Color.successText.opacity(o)) : AnyShapeStyle(Color.clear)
    }

    private func date(_ day: Int) -> Date? {
        var dc = cal.dateComponents([.year, .month], from: month); dc.day = day
        return cal.date(from: dc)
    }

    /// "5 December, no deploys" / "5 December: 2 live, 1 failed".
    private func label(_ c: DeployCalendar.Cell) -> String {
        let d = date(c.day)?.formatted(.dateTime.day().month(.wide).locale(appLocale)) ?? "\(c.day)"
        if c.good + c.failed == 0 { return L("\(d), no deploys", "\(d), keine Deploys") }
        return c.failed == 0 ? L("\(d): \(c.good) live", "\(d): \(c.good) live") : L("\(d): \(c.good) live, \(c.failed) failed", "\(d): \(c.good) live, \(c.failed) fehlgeschlagen")
    }

    /// "December: 12 deploys on 7 days, 2 failed", said before the days.
    private func summary(_ m: DeployCalendar.Month) -> String {
        let busy = m.cells.filter { $0.good + $0.failed > 0 }.count
        let n = plural(m.total, ("deploy", "Deploy"), ("deploys", "Deploys")), on = plural(busy, ("day", "Tag"), ("days", "Tagen"))
        return m.failed == 0 ? L("\(n) on \(on)", "\(n) an \(on)") : L("\(n) on \(on), \(m.failed) failed", "\(n) an \(on), \(m.failed) fehlgeschlagen")
    }

    private func page(_ by: Int) { month = cal.date(byAdding: .month, value: by, to: month) ?? month }

    /// The deploys of one day: project, time and result. A tap opens the project.
    private func dayList(_ day: Int) -> some View {
        let items: [DayDeploy] = store.projects.flatMap { p in
            (histories[p.key] ?? []).filter { r in
                guard let at = r.finishedAt ?? r.at, let d = date(day) else { return false }
                return cal.isDate(at, inSameDayAs: d) && (r.failed || r.reusable || r.current)
            }.map { DayDeploy(project: p, record: $0) }
        }.sorted { ($0.record.finishedAt ?? $0.record.at ?? .distantPast) > ($1.record.finishedAt ?? $1.record.at ?? .distantPast) }
        return List(items) { i in
            Button { pickedDay = nil; store.openKey = i.project.key } label: {
                HStack {
                    Image(systemName: i.record.failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(i.record.failed ? Color.errorText : Color.successText).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PhoneStore.hideNames ? L("A project", "Ein Projekt") : i.project.shownName).foregroundStyle(.primary)
                        if let t = i.record.title, !PhoneStore.hideNames { Text(t).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    Spacer()
                    Text((i.record.finishedAt ?? i.record.at)?.formatted(.dateTime.hour().minute().locale(appLocale)) ?? "").font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(i.record.failed ? L("Failed", "Fehlgeschlagen") : L("Live", "Live"))
            }
        }
        .navigationTitle(date(day)?.formatted(.dateTime.weekday(.wide).day().month().locale(appLocale)) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Close", "Schließen")) { pickedDay = nil } } }
    }
}

private struct DayPick: Identifiable {
    let day: Int
    var id: Int { day }
}

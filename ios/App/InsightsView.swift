// Deploy Center for iPhone — The Insights page: can I deploy today, health grade, calendar, review, hand-over note, tip.
// Reads what the app already holds; starts nothing.

import SwiftUI

struct InsightsView: View {
    @ObservedObject var store: PhoneStore
    @State private var month = Date()

    private func history(_ p: PhoneProject) -> [DeployRecord] { store.demo ? DemoData.history(p) : (HistoryCache.load(p.key) ?? []) }
    private var records: [DeployRecord] { store.projects.flatMap(history) }
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private static let tips: [(String, String)] = [
        ("Swipe a row to pin it or to deploy.", "Wische eine Zeile, um sie anzuheften oder zu deployen."),
        ("The widget can show only failed or waiting projects, one platform, or names you choose.", "Das Widget kann nur fehlgeschlagene oder wartende Projekte, eine Plattform oder bestimmte Namen zeigen."),
        ("Ask Siri “Failed deploys in Deploy Center” for the likely cause.", "Frag Siri „Fehlgeschlagene Deploys in Deploy Center“ für die wahrscheinliche Ursache."),
        ("Quiet hours report only failed builds (Settings › Notifications).", "In den Ruhezeiten werden nur fehlgeschlagene Builds gemeldet (Einstellungen › Mitteilungen)."),
        ("A deploy always needs your confirmation (Face ID, Touch ID or code): a tap on a note alone starts nothing.", "Ein Deploy braucht immer deine Bestätigung (Face ID, Touch ID oder Code): ein Tipp auf eine Mitteilung allein startet nichts."),
        ("Pull down on the list to reload, or press ⌘R.", "Zieh die Liste nach unten zum Neuladen, oder drück ⌘R."),
        ("Type is:failed in the search to see only failed builds.", "Tippe is:failed in die Suche, um nur fehlgeschlagene Builds zu sehen."),
        ("“Select projects …” in the list's menu deploys several at once, with one confirmation.", "„Projekte auswählen …“ im Menü der Liste deployt mehrere auf einmal, mit einer Bestätigung."),
        ("On an iPad with a keyboard, hold ⌘ to see the shortcuts.", "Auf dem iPad mit Tastatur halte ⌘ gedrückt, um die Kurzbefehle zu sehen."),
    ]

    var body: some View {
        let failed = store.projects.filter(\.failed), building = store.projects.filter(\.building)
        let waiting = store.projects.filter { $0.group == .waiting }
        let verdict = DayLight.verdict(failed: failed.count, building: building.count)
        let cal = Calendar.current
        let m = DeployCalendar.month(of: month, records: records)
        let review = Review.stats(records, year: cal.component(.year, from: Date()))
        List {
            Section(L("Can I deploy today?", "Kann ich heute deployen?")) {
                Label(verdict.light == .green ? L("Yes, it looks quiet.", "Ja, es sieht ruhig aus.")
                      : verdict.light == .yellow ? L("Yes, but with care.", "Ja, aber mit Vorsicht.") : L("Better not: something failed.", "Besser nicht: etwas ist fehlgeschlagen."),
                      systemImage: verdict.light == .green ? "checkmark.circle.fill" : verdict.light == .yellow ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(verdict.light == .green ? Color.successText : verdict.light == .yellow ? Color.warningText : Color.errorText)
                ForEach(Array(verdict.reasons.enumerated()), id: \.offset) { _, r in
                    Text(reason(r)).font(.footnote).foregroundStyle(.secondary)
                }
                if let avg = PhoneHealth.average(store.projects, history: { k in store.projects.first { $0.key == k }.map(history) }) {
                    Text(L("Health grade ", "Zustandsnote ") + HealthGrade.letter(avg.score) + " (\(avg.score)/100)")
                }
            }
            if let f = store.demo ? DemoData.feed() : (store.ignoreLink ? nil : store.feed) {
                let lines = FeedWords.lines(f, hideNames: PhoneStore.hideNames)
                if !lines.isEmpty {
                    Section {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Label(l.text, systemImage: l.symbol) }
                        if let c = f.costs, let usd = c.usd {
                            Label(L("Builds of the last \(c.days ?? 7) days: about $\(Int(usd.rounded()))", "Builds der letzten \(c.days ?? 7) Tage: etwa \(Int(usd.rounded())) $"), systemImage: "creditcard")
                        }
                    } header: { Text(L("From your Mac", "Von deinem Mac")) }
                }
            }
            Section(month.formatted(.dateTime.month(.wide).year().locale(appLocale))) {
                HStack {
                    Button { month = cal.date(byAdding: .month, value: -1, to: month) ?? month } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel(L("Previous month", "Voriger Monat"))
                    Spacer()
                    Text(m.total == 1 ? L("1 deploy", "1 Deploy") : L("\(m.total) deploys", "\(m.total) Deploys")).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button { month = cal.date(byAdding: .month, value: 1, to: month) ?? month } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel(L("Next month", "Nächster Monat"))
                }
                .buttonStyle(.borderless)
                .accessibilityElement(children: .contain)
                let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
                LazyVGrid(columns: cols, spacing: 4) {
                    ForEach(0..<m.leading, id: \.self) { _ in Color.clear.frame(height: 30) }
                    ForEach(m.cells, id: \.day) { c in
                        Text("\(c.day)").font(.caption2).frame(maxWidth: .infinity, minHeight: 30)
                            .background(c.failed > 0 ? Color.red.opacity(0.35) : c.good > 0 ? Color.green.opacity(0.35) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel(L("Day \(c.day): \(c.good) live, \(c.failed) failed", "Tag \(c.day): \(c.good) live, \(c.failed) fehlgeschlagen"))
                    }
                }
            }
            Section {
                Text(L("Live: \(review.deploys), failed: \(review.failures)", "Live: \(review.deploys), fehlgeschlagen: \(review.failures)"))
                Text(L("Longest run of deploy days without a failure: \(review.cleanStreak)", "Längste Folge von Deploy-Tagen ohne Fehler: \(review.cleanStreak)"))
                if let w = review.busiestWeekday { Text(L("Busiest weekday: ", "Häufigster Wochentag: ") + cal.weekdaySymbols[w - 1]) }
                if let r = Recovery.typical(store.projects.map(history)) {
                    Text(L("Until the next good deploy, a failure usually takes ", "Bis zum nächsten guten Deploy dauert ein Fehler meist ") + Recovery.words(r))
                }
                ForEach(Recovery.rates(Dictionary(grouping: store.projects, by: { $0.provider.rawValue }).mapValues { $0.flatMap(history) }), id: \.host) { h in
                    Text(h.host + ": " + L("\(Int((h.rate * 100).rounded()))% failed", "\(Int((h.rate * 100).rounded())) % fehlgeschlagen"))
                }
                if let b = review.busiest { Text(L("Busiest day: ", "Stärkster Tag: ") + b.formatted(.dateTime.day().month(.wide).locale(appLocale))) }
            } header: { Text(L("This year", "Dieses Jahr")) } footer: {
                Text(L("From the histories this device has read; providers keep only the latest deploys, so these are at least the numbers.",
                       "Aus den Verläufen, die dieses Gerät gelesen hat; die Anbieter behalten nur die letzten Deploys, die Zahlen gelten also mindestens."))
            }
            Section {
                ShareLink(item: review.text(year: cal.component(.year, from: Date()), recovery: Recovery.typical(store.projects.map(history)))) {
                    Label(L("Share this year's review", "Jahresrückblick teilen"), systemImage: "square.and.arrow.up")
                }
            }
            Section(L("Hand-over", "Übergabe")) {
                let asOf = (store.loadedAt ?? Date()).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
                ShareLink(item: HandoverNote.text(failed: failed.map(\.shownName), waiting: waiting.map(\.shownName), building: building.map(\.shownName), asOf: asOf,
                                                         cause: PhoneStore.hideNames ? nil : failed.first.flatMap { CauseMemo.get($0.key) })) {
                    Label(L("Share a hand-over note", "Übergabe-Notiz teilen"), systemImage: "square.and.arrow.up")
                }
            }
            Section(L("Tip of the day", "Tipp des Tages")) {
                let t = Self.tips[TipOfDay.index(count: Self.tips.count)]
                Text(L(t.0, t.1))
            }
            Section(L("What's new", "Was ist neu")) {
                Text(L("Notification history, evening summary, a note when a project waits over a day, name filter in the widget, this page.",
                       "Mitteilungsverlauf, Abendbericht, Hinweis wenn ein Projekt über einen Tag wartet, Namensfilter im Widget, diese Seite."))
            }
        }
        .navigationTitle(L("Insights", "Einblicke"))
        .onAppear { WhatsNew.markSeen(version) }
    }

    private func reason(_ r: DayLight.Reason) -> String {
        switch r {
        case .failed(let n): return L("\(n) failed", "\(n) fehlgeschlagen")
        case .building(let n): return L("\(n) building", "\(n) bauen")
        case .lateWeek: return L("Friday afternoon: little time to fix things.", "Freitagnachmittag: wenig Zeit zum Beheben.")
        case .weekend: return L("Weekend: help may be slow.", "Wochenende: Hilfe kommt vielleicht spät.")
        case .night: return L("Late hours: fewer people around to fix things.", "Spät am Abend oder nachts: weniger Leute da, die etwas beheben könnten.")
        }
    }
}

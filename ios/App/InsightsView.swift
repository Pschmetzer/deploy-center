// Deploy Center for iPhone — The Insights page: can I deploy today, health grade, calendar, review, hand-over note, tip.
// Reads what the app already holds; starts nothing.

import SwiftUI

struct InsightsView: View {
    @ObservedObject var store: PhoneStore
    @State private var month = Date()
    /// The year of "This year": the current one, or an earlier one the histories reach into.
    @State private var year = Calendar.current.component(.year, from: Date())
    /// "Next tip" moves on from the tip of the day.
    @State private var tipOffset = 0
    @AppStorage("insightsTipHidden") private var tipHidden = false
    /// News not seen yet go to the top; read once when the page opens, so they stay there until it closes.
    @State private var newsFirst: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    init(store: PhoneStore) {
        self.store = store
        _newsFirst = State(initialValue: WhatsNew.unseen(current: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
    }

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
        let review = Review.stats(records, year: year)
        let yearRecords = Review.inYear(records, year: year)
        let thisYear = year == cal.component(.year, from: Date())
        let news = WhatsNew.items(for: version)
        List {
            if newsFirst && !news.isEmpty { whatsNew(news) }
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
                            // Stronger with "Increase Contrast": failure days stay visible.
                            .background(c.failed > 0 ? Color.red.opacity(fill) : c.good > 0 ? Color.green.opacity(fill) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel(L("Day \(c.day): \(c.good) live, \(c.failed) failed", "Tag \(c.day): \(c.good) live, \(c.failed) fehlgeschlagen"))
                    }
                }
            }
            Section {
                let total = review.deploys + review.failures
                Text(L("Live: \(review.deploys), failed: \(review.failures)", "Live: \(review.deploys), fehlgeschlagen: \(review.failures)")
                     + (total > 0 ? " (\(Int((review.failureRate * 100).rounded())) %)" : ""))
                if total > 0 && review.failures == 0 {
                    Label(thisYear ? L("No failure this year", "Kein Fehler dieses Jahr") : L("No failure in \(String(year))", "Kein Fehler in \(String(year))"),
                          systemImage: "checkmark.seal").foregroundStyle(Color.successText)
                }
                if review.cleanStreak > 0 {
                    Text(L("Longest run of deploy days without a failure: ", "Längste Folge von Deploy-Tagen ohne Fehler: ")
                         + plural(review.cleanStreak, ("day", "Tag"), ("days", "Tage")))
                }
                if let w = review.busiestWeekday { Text(L("Busiest weekday: ", "Häufigster Wochentag: ") + Self.weekday(w)) }
                if let r = Recovery.typical(store.projects.map { Review.inYear(history($0), year: year) }) {
                    Text(L("Until the next good deploy, a failure usually takes ", "Bis zum nächsten guten Deploy dauert ein Fehler meist ") + Recovery.words(r))
                }
                // Per host only with two hosts: with one it repeats the line above.
                let byHost = Dictionary(grouping: store.projects, by: { $0.provider.rawValue }).mapValues { $0.flatMap { Review.inYear(history($0), year: year) } }
                if byHost.count > 1 {
                    ForEach(Recovery.rates(byHost), id: \.host) { h in
                        let c = Recovery.counts(byHost[h.host] ?? [])
                        Text(h.host + ": " + L("\(Int((h.rate * 100).rounded()))% failed (\(c.failed) of \(c.all))",
                                               "\(Int((h.rate * 100).rounded())) % fehlgeschlagen (\(c.failed) von \(c.all))"))
                    }
                }
                if let b = review.busiest {
                    Text(L("Busiest day: ", "Stärkster Tag: ") + b.formatted(.dateTime.day().month(.wide).locale(appLocale)) + ", "
                         + plural(review.busiestCount, ("deploy", "Deploy"), ("deploys", "Deploys")))
                }
            } header: {
                let years = Recovery.years(records, current: cal.component(.year, from: Date()))
                HStack {
                    Text(thisYear ? L("This year (\(String(year)))", "Dieses Jahr (\(String(year)))") : String(year))
                    Spacer()
                    // An earlier year too, so the review still says something in early January.
                    if years.count > 1 {
                        Picker(L("Year", "Jahr"), selection: $year) { ForEach(years, id: \.self) { Text(String($0)).tag($0) } }
                            .pickerStyle(.menu).textCase(nil)
                    }
                }
            } footer: {
                Text(L("From the histories this device has read; providers keep only the latest deploys, so these are at least the numbers.",
                       "Aus den Verläufen, die dieses Gerät gelesen hat; die Anbieter behalten nur die letzten Deploys, die Zahlen gelten also mindestens."))
            }
            // Nothing to share while the year has no deploy.
            if review.deploys + review.failures > 0 {
                Section {
                    let title = L("Deploy review \(String(year))", "Deploy-Rückblick \(String(year))")
                    ShareLink(item: review.text(year: year, recovery: Recovery.typical(store.projects.map { Review.inYear(history($0), year: year) })),
                              preview: SharePreview(title)) {
                        Label(L("Share the review as text", "Rückblick als Text teilen"), systemImage: "square.and.arrow.up")
                    }
                    if let image = reviewImage(review, title: title) {
                        ShareLink(item: image, preview: SharePreview(title, image: image)) {
                            Label(L("Share the review as a picture", "Rückblick als Bild teilen"), systemImage: "photo")
                        }
                    }
                }
            }
            handover(failed: failed, waiting: waiting, building: building)
            if !tipHidden {
                Section {
                    let t = Self.tips[(TipOfDay.index(count: Self.tips.count) + tipOffset) % Self.tips.count]
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "lightbulb.fill").foregroundStyle(.yellow).accessibilityHidden(true)
                        Text(L(t.0, t.1))
                        Spacer(minLength: 0)
                        Button { tipHidden = true } label: { Image(systemName: "xmark").font(.footnote).frame(minWidth: 44, minHeight: 44) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .accessibilityLabel(L("Hide tips", "Tipps ausblenden"))
                    }
                    Button(L("Next tip", "Nächster Tipp")) { tipOffset += 1 }
                } header: { Text(L("Tip of the day", "Tipp des Tages")) }
            }
            if !newsFirst && !news.isEmpty { whatsNew(news) }
        }
        .navigationTitle(L("Insights", "Einblicke"))
        .toolbar {
            if tipHidden {
                Menu {
                    Button(L("Show the tip of the day", "Tipp des Tages zeigen")) { tipHidden = false }
                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel(L("More actions", "Weitere Aktionen"))
            }
        }
    }

    private var fill: Double { contrast == .increased ? 0.6 : 0.35 }

    /// The weekday in the app's language, not the system's (1 = Sunday, as Calendar counts).
    static func weekday(_ w: Int) -> String {
        var c = Calendar.current; c.locale = appLocale
        return c.weekdaySymbols[(w - 1 + 7) % 7]
    }

    /// "What's new": marked seen once the section itself was on screen, not when the page opened.
    private func whatsNew(_ items: [String]) -> some View {
        Section(L("What's new", "Was ist neu")) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in Text(t) }
        }
        .onAppear { WhatsNew.markSeen(version) }
    }

    @ViewBuilder private func handover(failed: [PhoneProject], waiting: [PhoneProject], building: [PhoneProject]) -> some View {
        let at = store.loadedAt ?? Date()
        // With the date when the list is not from today: "as of 9:05" the next morning would mislead.
        let asOf = at.formatted(Calendar.current.isDateInToday(at) ? Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)
                                                                    : Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale))
        let note = HandoverNote.text(failed: failed.map(\.shownName), waiting: waiting.map(\.shownName), building: building.map(\.shownName), asOf: asOf,
                                     cause: PhoneStore.hideNames ? nil : failed.first.flatMap { CauseMemo.get($0.key) })
        let age = Date().timeIntervalSince(at)
        Section {
            if store.loadedAt != nil && age > 3600 {
                HStack {
                    Label(L("The list is \(Recovery.words(age)) old.", "Die Liste ist \(Recovery.words(age)) alt."), systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(Color.warningText)
                    Spacer()
                    Button(L("Reload first", "Erst neu laden")) { Task { await store.reload() } }.buttonStyle(.borderless)
                }
            }
            ShareLink(item: note, preview: SharePreview(L("Hand-over note", "Übergabe-Notiz"))) {
                Label(L("Share a hand-over note", "Übergabe-Notiz teilen"), systemImage: "square.and.arrow.up")
            }
            DisclosureGroup(L("Preview", "Vorschau")) { Text(note).font(.footnote).textSelection(.enabled) }
        } header: { Text(L("Hand-over", "Übergabe")) } footer: {
            Text(L("A short text for whoever takes over: what failed, waits and runs. ", "Ein kurzer Text für die Übernahme: was fehlschlug, wartet und läuft. ")
                 + (PhoneStore.hideNames ? L("Project names are hidden.", "Projektnamen sind verborgen.") : L("Contains project names.", "Enthält Projektnamen.")))
        }
    }

    /// The year's numbers as a picture for a team chat: counts only, no names.
    @MainActor private func reviewImage(_ r: Review.Stats, title: String) -> Image? {
        let card = VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(L("\(r.deploys) live · \(r.failures) failed", "\(r.deploys) live · \(r.failures) fehlgeschlagen")).font(.title2.weight(.semibold))
            if r.cleanStreak > 0 {
                Text(L("Longest run without a failure: ", "Längste Folge ohne Fehler: ") + plural(r.cleanStreak, ("day", "Tag"), ("days", "Tage")))
                    .font(.subheadline)
            }
            Text("Deploy Center").font(.caption).foregroundStyle(.secondary)
        }
        .padding(20).frame(width: 320, alignment: .leading)
        .background(Color(.systemBackground))
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) }
    }

    private func reason(_ r: DayLight.Reason) -> String {
        switch r {
        case .failed(let n): return n == 1 ? L("1 project failed", "1 Projekt fehlgeschlagen") : L("\(n) projects failed", "\(n) Projekte fehlgeschlagen")
        case .building(let n): return n == 1 ? L("1 build running", "1 Build läuft") : L("\(n) builds running", "\(n) Builds laufen")
        case .lateWeek: return L("Friday afternoon: little time to fix things.", "Freitagnachmittag: wenig Zeit zum Beheben.")
        case .weekend: return L("Weekend: help may be slow.", "Wochenende: Hilfe kommt vielleicht spät.")
        case .night: return L("Late hours: fewer people around to fix things.", "Spät am Abend oder nachts: weniger Leute da, die etwas beheben könnten.")
        }
    }
}

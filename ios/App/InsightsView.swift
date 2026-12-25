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
    @Environment(\.dismiss) private var dismiss
    /// Every project's history, read from the disk once (and on pull to refresh), not on every redraw.
    @State private var histories: [String: [DeployRecord]] = [:]
    @State private var gradeInfo = false
    @State private var reportPage = false
    /// The year's numbers as a picture, rendered once per change.
    @State private var picture: Image?

    init(store: PhoneStore) {
        self.store = store
        _newsFirst = State(initialValue: WhatsNew.unseen(current: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
    }

    private func history(_ p: PhoneProject) -> [DeployRecord] { histories[p.key] ?? [] }
    private var records: [DeployRecord] { histories.values.flatMap { $0 } }
    private func readHistories() {
        histories = Dictionary(store.projects.map { p in (p.key, store.demo ? DemoData.history(p) : (HistoryCache.load(p.key) ?? [])) }, uniquingKeysWith: { a, _ in a })
    }
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private static var tips: [String] { [
        L("Swipe a row to pin it or to deploy.", "Wische eine Zeile, um sie anzuheften oder zu deployen."),
        L("The widget can show only failed or waiting projects, one platform, or names you choose.", "Das Widget kann nur fehlgeschlagene oder wartende Projekte, eine Plattform oder bestimmte Namen zeigen."),
        L("Ask Siri “Failed deploys in Deploy Center” for the likely cause.", "Frag Siri „Fehlgeschlagene Deploys in Deploy Center“ für die wahrscheinliche Ursache."),
        L("Quiet hours report only failed builds (Settings › Notifications).", "In den Ruhezeiten werden nur fehlgeschlagene Builds gemeldet (Einstellungen › Mitteilungen)."),
        L("A deploy always needs your confirmation (Face ID, Touch ID or code): a tap on a note alone starts nothing.", "Ein Deploy braucht immer deine Bestätigung (Face ID, Touch ID oder Code): ein Tipp auf eine Mitteilung allein startet nichts."),
        L("Pull down on the list to reload, or press ⌘R.", "Zieh die Liste nach unten zum Neuladen, oder drück ⌘R."),
        L("Type is:failed in the search to see only failed builds.", "Tippe is:failed in die Suche, um nur fehlgeschlagene Builds zu sehen."),
        L("“Select projects …” in the list's menu deploys several at once, with one confirmation.", "„Projekte auswählen …“ im Menü der Liste deployt mehrere auf einmal, mit einer Bestätigung."),
        L("On an iPad with a keyboard, hold ⌘ to see the shortcuts.", "Auf dem iPad mit Tastatur halte ⌘ gedrückt, um die Kurzbefehle zu sehen."),
    ] }

    var body: some View {
        let failed = store.projects.filter(\.failed), building = store.projects.filter(\.building)
        let waiting = store.projects.filter { $0.group == .waiting }
        let feed = store.demo ? DemoData.feed() : (store.ignoreLink ? nil : store.feed)
        // The freezes that hold every project: the Mac's (`deploys freeze`) and the organization's.
        let mdm = Freeze.timeline(mdm: ManagedConfig.current.freezeCalendar ?? [], team: [], macUntil: nil, now: Date()).spans
        let frozen = feed?.closed(at: Date()) == true || Freeze.active(mdm, now: Date()) != nil
        let bigQueued = store.projects.filter { DeployWarnings.migrationInBigQueue($0) }
        let verdict = DayLight.verdict(failed: failed.count, building: building.count, bigQueue: bigQueued.count, frozen: frozen, loaded: !store.projects.isEmpty)
        let cal = Calendar.current
        let review = Review.stats(records, year: year)
        let thisYear = year == cal.component(.year, from: Date())
        let news = WhatsNew.items(for: version)
        List {
            if newsFirst && !news.isEmpty { whatsNew(news) }
            Section {
                // The verdict and its reasons are one answer: one element for VoiceOver.
                VStack(alignment: .leading, spacing: 4) {
                    Label(verdict.light == .green ? L("Yes, it looks quiet.", "Ja, es sieht ruhig aus.")
                          : verdict.light == .yellow ? L("Yes, but with care.", "Ja, aber mit Vorsicht.")
                          : verdict.light == .unknown ? L("Not known yet.", "Noch unklar.")
                          : frozen ? L("No: deploys are closed.", "Nein: Deploys sind gesperrt.") : L("Better not: something failed.", "Besser nicht: etwas ist fehlgeschlagen."),
                          systemImage: verdict.light == .green ? "checkmark.circle.fill" : verdict.light == .yellow ? "exclamationmark.triangle.fill"
                          : verdict.light == .unknown ? "questionmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(verdict.light == .green ? Color.successText : verdict.light == .yellow ? Color.warningText
                                         : verdict.light == .unknown ? Color.secondary : Color.errorText)
                    ForEach(Array(verdict.reasons.filter { !Self.counted($0) }.enumerated()), id: \.offset) { _, r in
                        Text(reason(r)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                // Failed and running projects fold open; a tap opens the project.
                ForEach(Array(verdict.reasons.enumerated()), id: \.offset) { _, r in
                    switch r {
                    case .failed: projects(reason(r), failed)
                    case .building: projects(reason(r), building)
                    case .bigQueue: projects(reason(r), bigQueued)
                    default: EmptyView()
                    }
                }
                if let avg = PhoneHealth.average(store.projects, history: { k in histories[k] }) {
                    HStack {
                        Text(L("Health grade ", "Gesundheitsnote ") + HealthGrade.letter(avg.score) + " (\(avg.score)/100)")
                            .accessibilityLabel(L("Health grade \(HealthGrade.letter(avg.score)), \(avg.score) of 100", "Gesundheitsnote \(HealthGrade.letter(avg.score)), \(avg.score) von 100"))
                        Spacer()
                        Button { gradeInfo.toggle() } label: { Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L("How the grade is made", "Wie die Note entsteht"))
                    }
                    if gradeInfo {
                        Text(L("Each project's grade comes from its share of failed deploys, how long builds take and how long a failure stays open, from the histories this device has read. ",
                               "Die Note jedes Projekts entsteht aus dem Anteil fehlgeschlagener Deploys, der Build-Dauer und wie lange ein Fehler offen bleibt, aus den Verläufen, die dieses Gerät gelesen hat. ")
                             + HealthGrade.scale).font(.footnote).foregroundStyle(.secondary)
                    }
                    // The average alone does not say where to start: the weakest project, with a link.
                    if !NameMask.on, let w = weakest, w.score < avg.score {
                        Button { open(w.project.key) } label: {
                            Text(L("Weakest: \(w.project.shownName), \(HealthGrade.letter(w.score))", "Am schwächsten: \(w.project.shownName), \(HealthGrade.letter(w.score))"))
                        }
                    }
                }
            } header: { Text(L("Can I deploy today?", "Kann ich heute deployen?")) } footer: {
                if let at = store.loadedAt {
                    Text(L("As of \(at.formatted(.dateTime.hour().minute().locale(appLocale)))", "Stand \(at.formatted(.dateTime.hour().minute().locale(appLocale)))")
                         + (store.offline ? L(", offline", ", offline") : ""))
                        .foregroundStyle(store.offline ? Color.warningText : Color.secondary)
                }
            }
            if let f = feed {
                let lines = FeedWords.lines(f, hideNames: NameMask.on, showCosts: ManagedConfig.current.costs(user: true))
                if !lines.isEmpty {
                    Section {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Label(l.text, systemImage: l.symbol) }
                    } header: { Text(L("From your Mac", "Von deinem Mac")) }
                }
            }
            if let s = feed?.slo { SLOSection(slo: s, hideNames: NameMask.on) }
            if let c = feed?.costs, ManagedConfig.current.costs(user: true) { CostSection(costs: c, hideNames: NameMask.on) }
            if records.isEmpty {
                // Nothing read yet: say how the page fills instead of zeros and an empty calendar.
                Section {
                    ContentUnavailableView(L("No history yet", "Noch kein Verlauf"), systemImage: "calendar",
                                           description: Text(L("Open a project's history to fill this page.", "Öffne den Verlauf eines Projekts, um diese Seite zu füllen.")))
                }
            } else {
                InsightsCalendar(store: store, histories: histories, month: $month)
                Section {
                    Button { reportPage = true } label: { Label(L("Deploy report …", "Deploy-Bericht …"), systemImage: "doc.text") }
                        .sheet(isPresented: $reportPage) { ReportView(store: store) }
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
                        }.managedShare()
                        // Rendering is work on the main thread: only when the numbers or the year change.
                        .task(id: "\(title) \(review.deploys) \(review.failures) \(review.cleanStreak) \(appLanguage)") {
                            picture = reviewImage(review, title: title)
                        }
                        if let image = picture {
                            ShareLink(item: image, preview: SharePreview(title, image: image)) {
                                Label(L("Share the review as a picture", "Rückblick als Bild teilen"), systemImage: "photo")
                            }.managedShare()
                        }
                    }
                }
            }
            incidentStats
            handover(failed: failed, waiting: waiting, building: building)
            if !tipHidden {
                Section {
                    let t = Self.tips[(TipOfDay.index(count: Self.tips.count) + tipOffset) % Self.tips.count]
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "lightbulb.fill").foregroundStyle(.yellow).accessibilityHidden(true)
                        Text(t)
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
        .onAppear { if histories.isEmpty { readHistories() } }
        // The list and the histories this device holds, read again.
        .refreshable { await store.reload(); readHistories() }
        .toolbar {
            if tipHidden {
                Menu {
                    Button(L("Show the tip of the day", "Tipp des Tages zeigen")) { tipHidden = false }
                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel(L("More actions", "Weitere Aktionen"))
            }
        }
    }

    /// The project with the lowest grade, from the histories read.
    private var weakest: (project: PhoneProject, score: Int)? {
        store.projects.compactMap { p in histories[p.key].flatMap { PhoneHealth.score($0).score }.map { (project: p, score: $0) } }.min { $0.score < $1.score }
    }

    /// Failed and running projects are counted reasons: they fold open to the projects instead of a plain line.
    private static func counted(_ r: DayLight.Reason) -> Bool {
        switch r {
        case .failed, .building, .bigQueue: true
        default: false
        }
    }

    /// Opens a project in the list and closes this page.
    private func open(_ key: String) { store.openKey = key; dismiss() }

    /// "2 projects failed", folding open to the projects, each a tap away.
    private func projects(_ title: String, _ list: [PhoneProject]) -> some View {
        DisclosureGroup(title) {
            ForEach(list) { p in
                Button(NameMask.on ? L("A project", "Ein Projekt") : p.shownName) { open(p.key) }
            }
        }
        .font(.footnote)
    }

    /// The weekday in the app's language, not the system's (1 = Sunday, as Calendar counts).
    static func weekday(_ w: Int) -> String {
        var c = Calendar.current; c.locale = appLocale
        return c.weekdaySymbols[(w - 1 + 7) % 7]
    }

    /// "What's new": marked seen once the section itself was on screen, not when the page opened.
    private func whatsNew(_ items: [String]) -> some View {
        Section(L("What's new", "Was ist neu")) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                if WhatsNew.isSecurity(t) {
                    Label(t, systemImage: "lock.shield")
                        .accessibilityLabel(L("Security: ", "Sicherheit: ") + t)
                } else {
                    Text(t)
                }
            }
        }
        .onAppear { WhatsNew.markSeen(version) }
    }

    /// MTTA and MTTR of this iPhone's incidents, last 30 days (IDEEN-74 1073); nothing without any.
    @ViewBuilder private var incidentStats: some View {
        if let line = IncidentStats.line(IncidentStats.of(IncidentStore.all(), since: Date().addingTimeInterval(-30 * 86_400))) {
            Section {
                Text(line)
            } header: { Text(L("Incidents, last 30 days", "Vorfälle, letzte 30 Tage")) } footer: {
                Text(L("MTTA: from the failure note to \"incident started\". MTTR: from the failure to the end. Medians, this iPhone only.",
                       "MTTA: von der Fehler-Mitteilung bis „Vorfall gestartet“. MTTR: vom Fehler bis zum Ende. Mediane, nur dieses iPhone."))
            }
        }
    }

    @ViewBuilder private func handover(failed: [PhoneProject], waiting: [PhoneProject], building: [PhoneProject]) -> some View {
        let at = store.loadedAt ?? Date()
        // With the date when the list is not from today: "as of 9:05" the next morning would mislead.
        let asOf = at.formatted(Calendar.current.isDateInToday(at) ? Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)
                                                                    : Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale))
        let note = HandoverNote.text(failed: failed.map(\.shownName), waiting: waiting.map(\.shownName), building: building.map(\.shownName), asOf: asOf,
                                     cause: PhoneStore.hideNames ? nil : failed.first.flatMap { CauseMemo.get($0.key) },
                                     incidents: HandoverNote.incidentLines(IncidentStore.open(), hideNames: PhoneStore.hideNames))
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
            }.managedShare()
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
        case .frozen: return L("A freeze is on (from the Mac or your organization).", "Es gilt ein Freeze (vom Mac oder von deiner Organisation).")
        case .notLoaded: return L("No projects loaded.", "Keine Projekte geladen.")
        case .failed(let n): return n == 1 ? L("1 project failed", "1 Projekt fehlgeschlagen") : L("\(n) projects failed", "\(n) Projekte fehlgeschlagen")
        case .building(let n): return n == 1 ? L("1 build running", "1 Build läuft") : L("\(n) builds running", "\(n) Builds laufen")
        case .bigQueue(let n): return n == 1 ? L("A migration waits in a big queue (1 project)", "Eine Migration wartet in einer großen Warteschlange (1 Projekt)")
                                          : L("Migrations wait in big queues (\(n) projects)", "Migrationen warten in großen Warteschlangen (\(n) Projekte)")
        case .lateWeek: return L("Friday afternoon: little time to fix things.", "Freitagnachmittag: wenig Zeit zum Beheben.")
        case .weekend: return L("Weekend: help may be slow.", "Wochenende: Hilfe kommt vielleicht spät.")
        case .night: return L("Late hours: fewer people around to fix things.", "Spät am Abend oder nachts: weniger Leute da, die etwas beheben könnten.")
        }
    }
}

// The "Today" card (numbers to share) and this month's build time on Vercel (IDEEN-74 ui 337–374).

import SwiftUI

/// Today's numbers as a picture and as text, to share. Numbers only, no project names.
struct TodayCardView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @AppStorage("todayCardDark") private var dark = false
    @State private var image: Image?
    @State private var copied = 0

    var body: some View {
        let s = TodaySummary(store.projects)
        let asOf = store.loadedAt ?? Date()
        let text = s.text(asOf: asOf, demo: store.demo)
        NavigationStack {
            ScrollView {
                card(s, asOf: asOf).frame(maxWidth: 420).padding()
                VStack(spacing: 12) {
                    if let image {
                        ShareLink(item: image, preview: SharePreview(L("Deploy Center today", "Deploy Center heute"), image: image)) {
                            Label(L("Share as picture", "Als Bild teilen"), systemImage: "photo")
                        }.managedShare()
                        // iPad: the picture can be dragged into another app.
                        .draggable(image)
                    } else {
                        // The same place while the picture is drawn, so the buttons do not jump.
                        Button {} label: { Label { Text(L("Share as picture", "Als Bild teilen")) } icon: { ProgressView() } }.disabled(true)
                    }
                    ShareLink(item: text) { Label(L("Share as text", "Als Text teilen"), systemImage: "text.alignleft") }.managedShare()
                    Button {
                        Clip.copy(text, log: true)
                        copied += 1
                    } label: { Label(L("Copy text", "Text kopieren"), systemImage: "doc.on.doc") }
                    .sensoryFeedback(.success, trigger: copied)
                    Toggle(L("Dark picture", "Dunkles Bild"), isOn: $dark).frame(maxWidth: 420).padding(.horizontal)
                    Text(L("Numbers only, no project names.", "Nur Zahlen, keine Projektnamen.")).font(.footnote).foregroundStyle(.secondary)
                }
                .buttonStyle(.bordered)
            }
            .navigationTitle(L("Today card", "Heute-Karte"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.cancelAction) }
            }
            // Drawn again when the numbers, the time, the colours or the screen's scale change.
            .task(id: "\(text)|\(dark)|\(displayScale)") {
                image = nil
                let r = ImageRenderer(content: card(s, asOf: asOf).frame(width: 340)
                    .environment(\.colorScheme, dark ? .dark : .light)
                    // The same card for everyone: the picture does not grow with the reader's text size.
                    .dynamicTypeSize(.large))
                r.scale = displayScale
                image = r.uiImage.map(Image.init(uiImage:))
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func card(_ s: TodaySummary, asOf: Date) -> some View {
        let rows = s.rows
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Deploy Center today", "Deploy Center heute")).font(.headline)
                Spacer()
                Image(systemName: "paperplane.circle.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            }
            Text(Date().formatted(Date.FormatStyle(date: .long, time: .omitted).locale(appLocale))
                 + " · " + L("As of ", "Stand ") + asOf.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                // The last row is "failing now": red when not 0; a 0 elsewhere is quiet.
                let failing = i == rows.count - 1
                HStack {
                    Text(row.0)
                    Spacer()
                    Text("\(row.1)").monospacedDigit().bold()
                        .foregroundStyle(failing && row.1 > 0 ? Color.errorText : row.1 == 0 ? Color.secondary : Color.primary)
                }
                .accessibilityElement(children: .combine)
            }
            if store.demo { Text(L("Demo data", "Demodaten")).font(.caption).foregroundStyle(.secondary) }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// The last build-time read, kept for 10 minutes: opening the sheet again does not read a month of deploys again.
private enum BuildTimeCache {
    /// `who`: demo or the token's fingerprint, so another account's figures are never shown.
    static var value: (at: Date, month: Date, who: Int, usage: BuildUsage, last: BuildUsage?)?
}

/// This month's build time on Vercel, worked out from the deploys, and the Mac's figure for the saving.
struct BuildTimeView: View {
    @ObservedObject var store: PhoneStore
    /// Opens a project in the list (the sheet closes).
    var open: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var usage: BuildUsage?
    @State private var lastMonth: BuildUsage?
    @State private var problem: String?
    @State private var loading = false
    @State private var showAll = false

    private static let top = 10

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.errorText)
                        Button {
                            Task { await read(force: true) }
                        } label: {
                            HStack { Text(L("Try again", "Erneut versuchen")); if loading { Spacer(); ProgressView() } }
                        }
                        .disabled(loading)
                    } else if let u = usage {
                        let minutes = BuildMinutes.text(seconds: u.seconds.values.reduce(0, +))
                        LabeledContent(L("Build time", "Build-Zeit"), value: "≈ \(minutes)" + (u.partial ? "+" : ""))
                            .accessibilityValue(L("about \(minutes)", "etwa \(minutes)") + (u.partial ? L(", or more", ", oder mehr") : ""))
                        LabeledContent(L("Builds", "Builds"), value: "\(u.builds)" + (u.partial ? "+" : ""))
                        if u.failed > 0 {
                            LabeledContent(L("of which failed", "davon fehlgeschlagen"), value: "\(u.failed)")
                        }
                        if let l = lastMonth {
                            let lm = BuildMinutes.text(seconds: l.seconds.values.reduce(0, +))
                            LabeledContent(L("Last month", "Letzter Monat"), value: "≈ \(lm)" + (l.partial ? "+" : ""))
                                .accessibilityValue(L("about \(lm)", "etwa \(lm)"))
                        }
                    } else {
                        HStack { Spacer(); ProgressView(L("Reading deploys …", "Lese Deploys …")); Spacer() }
                    }
                } header: {
                    let month = Date().formatted(Date.FormatStyle().month(.wide).locale(appLocale))
                    Text(L("Vercel, \(month)", "Vercel, \(month)"))
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("An estimate from the deploys (start of the build to ready), not your bill. Month in your time zone.",
                               "Eine Schätzung aus den Deploys (Build-Start bis fertig), nicht deine Rechnung. Monat in deiner Zeitzone."))
                        if usage?.partial == true {
                            Text(L("More deploys exist than were read; the real number is higher.", "Es gibt mehr Deploys als gelesen; die echte Zahl ist höher."))
                        }
                    }
                }
                if let u = usage, !u.seconds.isEmpty {
                    let all = u.seconds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                    let total = max(u.seconds.values.reduce(0, +), 1)
                    Section(L("By project", "Nach Projekt")) {
                        ForEach(showAll ? all : Array(all.prefix(Self.top)), id: \.key) { name, seconds in
                            projectRow(name, seconds: seconds, share: seconds / total)
                        }
                        if !showAll && all.count > Self.top {
                            Button(L("Show all \(all.count)", "Alle \(all.count) zeigen")) { showAll = true }
                        }
                    }
                }
                Section {
                    if !store.demo, !store.ignoreLink, let m = store.linked?.savingPerMonth, m > 0 {
                        LabeledContent(L("Saved by auto-deploy off", "Gespart durch Auto-Deploy aus"),
                                       value: m.formatted(.currency(code: "USD").locale(appLocale)) + L(" a month", " im Monat"))
                        // A year at the same rate, and what the Mac's ledger counted in all.
                        LabeledContent(L("At this rate", "In diesem Tempo"),
                                       value: (m * 12).formatted(.currency(code: "USD").locale(appLocale)) + L(" a year", " im Jahr"))
                        if let s = store.feed?.savings, s.complete == true, let usd = s.usd, usd >= 1, let since = s.since {
                            LabeledContent(L("Since \(String(since.prefix(10)))", "Seit \(String(since.prefix(10)))"),
                                           value: usd.formatted(.currency(code: "USD").locale(appLocale)))
                        }
                    } else if !store.demo, store.linked == nil || store.ignoreLink {
                        Text(L("Connect your Mac to see the saving.", "Verbinde deinen Mac, um die Ersparnis zu sehen.")).foregroundStyle(.secondary)
                    }
                    if let url = PhoneProject.vercelCosts(store.projects) {
                        Link(L("Real costs in the Vercel dashboard", "Echte Kosten im Vercel-Dashboard"), destination: url)
                    }
                }
            }
            .navigationTitle(L("Build time", "Build-Zeit"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.cancelAction) }
                if let u = usage {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: shareText(u)) { Image(systemName: "square.and.arrow.up") }.managedShare()
                            .accessibilityLabel(L("Share", "Teilen"))
                    }
                }
            }
            .task { await read(force: false) }
            .refreshable { await read(force: true) }
        }
    }

    private func projectRow(_ name: String, seconds: Double, share: Double) -> some View {
        let key = store.projects.first(where: { $0.provider == .vercel && $0.name == name })?.key
        let percent = Int((share * 100).rounded())
        let content = VStack(alignment: .leading, spacing: 4) {
            LabeledContent(shown(name), value: "≈ " + BuildMinutes.text(seconds: seconds) + " · \(percent) %")
            ProgressView(value: min(max(share, 0), 1)).accessibilityHidden(true)
        }
        return Group {
            if let key {
                Button { open(key); dismiss() } label: { content.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint(L("Opens the project", "Öffnet das Projekt"))
            } else { content }
        }
    }

    /// "Vercel build time this month: ≈ 2 h 3 min, 45 builds"; names only while "Hide names" is off.
    private func shareText(_ u: BuildUsage) -> String {
        var lines = [L("Vercel build time this month: ≈ \(BuildMinutes.text(seconds: u.seconds.values.reduce(0, +))), \(u.builds) builds",
                       "Vercel-Build-Zeit diesen Monat: ≈ \(BuildMinutes.text(seconds: u.seconds.values.reduce(0, +))), \(u.builds) Builds")]
        if !NameMask.on {
            lines += u.seconds.sorted { $0.value > $1.value }.prefix(Self.top).map { "\($0.key): ≈ " + BuildMinutes.text(seconds: $0.value) }
        }
        return lines.joined(separator: "\n")
    }

    /// The project's name, or its stand-in while "Hide names" is on.
    private func shown(_ name: String) -> String {
        if let p = store.projects.first(where: { $0.provider == .vercel && $0.name == name }) { return p.shownName }
        return NameMask.on ? NameMask.alias("Vercel/" + name) : name
    }

    private func read(force: Bool) async {
        guard !loading else { return }
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: Date())?.start ?? Date()
        let who = "\(store.demo) \(store.token(.vercel) ?? "")".hashValue
        if !force, let c = BuildTimeCache.value, c.month == month, c.who == who,Date().timeIntervalSince(c.at) < 600 {
            usage = c.usage; lastMonth = c.last; problem = nil; return
        }
        loading = true
        defer { loading = false }
        problem = nil
        do {
            let u = try await store.buildTime(since: month)
            usage = u
            // Last month for the comparison; without it the sheet still answers.
            let start = calendar.date(byAdding: .month, value: -1, to: month) ?? month
            lastMonth = try? await store.buildTime(since: start, before: month)
            BuildTimeCache.value = (Date(), month, who, u, lastMonth)
        } catch {
            if !isCancellation(error) { problem = explain(error) }
        }
    }
}

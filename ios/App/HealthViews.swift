// Deploy Center for iPhone — the card under the summary: open outages and the health score.
// Read only: a tap opens a project, "Read all histories" only reads. Rules in CardRules.swift (IDEEN-74 B 981-1009).

import SwiftUI

/// The card's numbers, read from the cached histories once per change of the list (and at most once a minute
/// otherwise), not on every redraw: each read is a file.
@MainActor enum HealthMemo {
    struct Value { var outages: [PhoneHealth.Outage] = []; var avg: (score: Int, projects: Int)?; var unread = 0; var trend: Int? }
    private static var projects: [PhoneProject]?
    private static var minute = -1
    private static var value = Value()

    static func get(_ ps: [PhoneProject], now: Date = Date()) -> Value {
        let m = Int(now.timeIntervalSince1970 / 60)
        if ps == projects, m == minute { return value }
        let loaded = Dictionary(ps.map { ($0.key, HistoryCache.load($0.key)) }, uniquingKeysWith: { a, _ in a })
        let history: (String) -> [DeployRecord]? = { loaded[$0] ?? nil }
        var v = Value(outages: PhoneHealth.outages(ps, history: history, now: now), avg: PhoneHealth.average(ps, history: history, now: now),
                      unread: PhoneHealth.unread(ps, history: history, now: now))
        if let avg = v.avg {
            let before = HealthTrend.load()
            let after = HealthTrend.record(avg.score, now: now, into: before)
            // Saved after this update: a write during the view update would wake the defaults' observers mid-draw.
            if after != before { DispatchQueue.main.async { HealthTrend.save(after) } }
            v.trend = HealthTrend.delta(avg.score, points: after, now: now)
        }
        projects = ps; minute = m; value = v
        return v
    }
    /// After new histories were read.
    static func invalidate() { projects = nil }
}

struct PhoneHealthCard: View {
    @ObservedObject var store: PhoneStore
    /// "+17 more": the list filtered to failures.
    var showFailed: () -> Void = {}
    /// "Hide for 1 hour" from an outage's menu, by project key.
    var hide: (String) -> Void = { _ in }
    @AppStorage("showHealthCard") private var showCard = true
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.openURL) private var openURL
    @State private var fresh: Set<String> = []
    @State private var reading = false

    var body: some View {
        let v = HealthMemo.get(store.projects)
        if showCard, !v.outages.isEmpty || v.avg != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let avg = v.avg { header(avg, v: v) }
                let shown = HealthCardRules.visible(v.outages)
                ForEach(shown.items) { o in outageRow(o) }
                if shown.more > 0 {
                    Button(action: showFailed) {
                        Label(L("+\(shown.more) more", "+\(shown.more) weitere"), systemImage: "line.3.horizontal.decrease.circle").font(.footnote)
                            .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint(L("Shows the failed projects", "Zeigt die fehlgeschlagenen Projekte"))
                }
                // Is it the host? Its status page, once per host with an outage.
                ForEach(PhoneHealth.statusPages(v.outages), id: \.0) { kind, url in
                    Link(destination: url) {
                        Label(L("Is \(kind.rawValue) down? Status page", "Ist \(kind.rawValue) gestört? Statusseite"), systemImage: "antenna.radiowaves.left.and.right")
                            .font(.footnote).frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
                if let unread = HealthCardRules.unreadText(v.unread), !store.demo {
                    HStack {
                        Text(unread).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button { Task { await readAll() } } label: {
                            if reading { ProgressView().controlSize(.small) } else { Text(L("Read all histories", "Alle Verläufe lesen")).font(.caption) }
                        }
                        .buttonStyle(.borderless).disabled(reading || store.offline)
                        .accessibilityHint(L("Reads the deploy histories; starts nothing", "Liest die Deploy-Verläufe; startet nichts"))
                    }
                }
            }
            .padding(.vertical, 2)
            .contextMenu { Button(L("Hide this card", "Diese Karte ausblenden"), systemImage: "eye.slash") { showCard = false } }
            .onAppear { fresh = HealthCardRules.fresh(v.outages.map(\.key), seen: UserDefaults.standard.stringArray(forKey: HealthCardRules.seenKey)) }
            .onDisappear { UserDefaults.standard.set(HealthMemo.get(store.projects).outages.map(\.key), forKey: HealthCardRules.seenKey) }
        }
    }

    @ViewBuilder private func header(_ avg: (score: Int, projects: Int), v: HealthMemo.Value) -> some View {
        let letter = HealthGrade.letter(avg.score)
        let tint = avg.score >= 80 ? Color.successText : (avg.score >= 50 ? Color.warningText : Color.errorText)
        let read = avg.projects == 1 ? L("1 project read", "1 Projekt gelesen") : L("\(avg.projects) projects read", "\(avg.projects) Projekte gelesen")
        let saved = store.offline ? L("(saved)", "(gespeichert)") : nil
        HStack(spacing: 10) {
            // The letter in a circle: the hearts alone look too much alike.
            Text(letter).font(.headline.bold()).foregroundStyle(tint)
                .frame(width: 32, height: 32).overlay(Circle().strokeBorder(tint, lineWidth: 2))
            if HealthCardRules.allGood(score: avg.score, outages: v.outages.count) {
                Text(L("All good", "Alles gut") + (saved.map { " " + $0 } ?? "")).font(.subheadline.weight(.semibold))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Label(L("Health \(avg.score) of 100", "Zustand \(avg.score) von 100") + " (" + HealthCardRules.word(avg.score) + ")",
                          systemImage: avg.score >= 80 ? "heart.fill" : (avg.score >= 50 ? "heart" : "heart.slash"))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                    Text([read, HealthTrend.text(v.trend), saved].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func outageRow(_ o: PhoneHealth.Outage) -> some View {
        let isNew = fresh.contains(o.key)
        return Button { store.openKey = o.key } label: {
            HStack {
                Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(Color.errorText).accessibilityHidden(true)
                Image(systemName: DetailStatus.platformSymbol(o.provider)).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(o.name).lineLimit(AdaptiveLayout.titleLines(AdaptiveLayout.TextScale(size)))
                if isNew { Text(L("new", "neu")).font(.caption2.weight(.semibold)).foregroundStyle(Color.errorText) }
                Spacer()
                if let s = o.since { Text(L("began ", "begann ") + relative(s)).font(.footnote).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
            // A new outage since the last look stands out; a still tint, no animation.
            .padding(.horizontal, isNew ? 4 : 0)
            .background(isNew ? Color.errorText.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel((isNew ? L("New outage: ", "Neuer Ausfall: ") : L("Outage: ", "Ausfall: ")) + o.name + ", " + o.provider.rawValue
                            + (o.since.map { L(", began ", ", begann ") + relative($0) } ?? ""))
        .accessibilityHint(L("Opens the project", "Öffnet das Projekt"))
        .contextMenu {
            Button(L("Open project", "Projekt öffnen"), systemImage: "arrow.right.circle") { store.openKey = o.key }
            if let url = store.projects.first(where: { $0.key == o.key })?.dashboardURL {
                Button(L("Open log on \(o.provider.rawValue)", "Log auf \(o.provider.rawValue) öffnen"), systemImage: "doc.text.magnifyingglass") { openURL(url) }
            }
            Button(L("Hide for 1 hour", "1 Stunde ausblenden"), systemImage: "moon.zzz") { hide(o.key) }
        }
    }

    /// Reads the histories the average still lacks, one after the other with a pause: only reads, never starts anything.
    private func readAll() async {
        reading = true
        defer { reading = false }
        let missing = store.projects.filter { HistoryCache.load($0.key) == nil }.prefix(20)
        for p in missing {
            _ = await store.history(p, quiet: true)
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        HealthMemo.invalidate()
    }
}

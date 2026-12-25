// Deploy Center — Widgets: the "Today" widget (Mac only).

import SwiftUI
import WidgetKit

#if os(macOS)
/// The day at a glance (Mac only): Claude Code sessions, today's deploys, pull requests and the Mac's load.
/// A tap opens the app; the large size lists what needs a look. Only reads the snapshot.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DeploySnapshot.todayKind, provider: TodayProvider()) { TodayWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Today", "Heute"))
            .description(galleryWords("Sessions, deploys, pull requests and the Mac's load today.",
                                      "Sessions, Deploys, Pull Requests und die Mac-Last von heute."))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// As Provider, plus an entry at midnight: yesterday's numbers then show as unknown until the app writes new ones.
/// And one past "valid until": without the app the numbers of then are not the numbers of now.
struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snap: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let r = DeploySnapshot.readOutcome()
        completion(Entry(date: Date(), snap: r.snapshot?.today == nil && context.isPreview ? .sample : r.snapshot, problem: r.problem))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let r = DeploySnapshot.readOutcome(), now = Date()
        let midnight = WidgetRefresh.nextMidnight(after: now)
        var entries = [Entry(date: now, snap: r.snapshot, problem: r.problem)]
        if let s = r.snapshot {
            entries += ([midnight] + WidgetRefresh.turningPoints(nextRun: nil, validUntil: s.validUntil, now: now)).sorted().map { Entry(date: $0, snap: s) }
        }
        let next = WidgetRefresh.nextReload(snapshotAt: r.snapshot?.at, building: r.snapshot?.building ?? 0, now: now)
        completion(Timeline(entries: entries, policy: .after(min(next, midnight.addingTimeInterval(60)))))
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snap, s.connected != false {
                let stale = s.isStale(at: entry.date)
                TodayContent(snap: s, today: stale ? nil : s.today?.current(at: entry.date), stale: stale, family: family)
            } else {
                NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem)
            }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://"))
    }
}

/// "–" for a number nobody knows (a source switched off, not answered, or yesterday's).
private func num(_ n: Int?) -> String { n.map(String.init) ?? "–" }

struct TodayContent: View {
    let snap: DeploySnapshot
    let today: DeploySnapshot.Today?
    /// The app has not run for a while: nothing of the snapshot is shown as current.
    let stale: Bool
    let family: WidgetFamily
    @Environment(\.words) private var w
    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 8) {
            HStack(spacing: 4) {
                Image(systemName: "calendar").accessibilityHidden(true)
                Text(stale ? w("Out of date: open the app", "Veraltet: App öffnen") : w("Today", "Heute")).warnText(stale)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if snap.demo { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
                Spacer(minLength: 2)
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 4) { lines }
                Spacer(minLength: 0)
            } else {
                Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow { sessionsTile; deploysTile }
                    GridRow { prsTile; macTile }
                }
                if family == .systemLarge { attention }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: small: one line per area

    @ViewBuilder private var lines: some View {
        let s = today?.sessions, d = today?.deploys, p = today?.prs
        let waiting = s?.allWaiting ?? 0
        let building = stale ? 0 : snap.building
        TodayLine(icon: "terminal.fill", tint: .purple, value: num(s?.running), label: runningWord(s?.running),
                  extra: waiting > 1 ? w("\(waiting) wait", "\(waiting) warten") : waiting == 1 ? w("1 waits", "1 wartet") : nil, warn: true)
        TodayLine(icon: "paperplane.fill", tint: .green, value: num(d?.live), label: w("live", "live"),
                  extra: (d?.failed ?? 0) > 0 ? w("\(d!.failed) failed", "\(d!.failed) Fehler") : building > 1 ? w("\(building) building", "\(building) bauen") : building == 1 ? w("1 building", "1 baut") : nil,
                  bad: (d?.failed ?? 0) > 0)
        TodayLine(icon: "arrow.triangle.merge", tint: .blue, value: num(p?.mergedToday) + (p?.partial == true ? "+" : ""), label: w("merged", "gemergt"),
                  extra: (p?.conflicts ?? 0) > 1 ? w("\(p!.conflicts) conflicts", "\(p!.conflicts) Konflikte") : p?.conflicts == 1 ? w("1 conflict", "1 Konflikt") : nil, warn: true)
        TodayLine(icon: "circle.fill", tint: levelColor, value: today?.mac?.freeGB.map { "\($0)" } ?? "–", label: w("GB free", "GB frei"),
                  extra: nil)
            .accessibilityLabel(macSpoken)
    }

    // MARK: medium and large: four tiles

    /// Medium has room for one line under each number; large shows the whole breakdown.
    private var full: Bool { family == .systemLarge }

    private var sessionsTile: some View {
        let s = today?.sessions
        var parts: [(String, Color?)] = []
        if let s {
            if let n = s.allWaiting { parts.append((n == 1 ? w("1 waits on you", "1 wartet auf dich") : w("\(n) wait on you", "\(n) warten auf dich"), n > 0 ? .orange : nil)) }
            if full, let n = s.done { parts.append((w("\(n) done, open", "\(n) fertig, offen"), nil)) }
            if full, let n = s.stopped, n > 0 { parts.append((w("\(n) stopped", n == 1 ? "1 ist stehen geblieben" : "\(n) stehen geblieben"), .red)) }
            if full || s.waiting == nil, let c = s.cloudOpen, c > 0 {
                let stuck = s.cloudStuck ?? 0
                parts.append((w("\(c) in the cloud", "\(c) in der Cloud") + (stuck > 1 ? w(", \(stuck) stuck", ", \(stuck) hängen") : stuck == 1 ? w(", 1 stuck", ", 1 hängt") : ""), stuck > 0 ? .orange : nil))
            }
        }
        return TodayTile(title: w("Sessions", "Sessions"), icon: "terminal.fill", tint: .purple,
                         value: num(s?.running), unit: runningWord(s?.running), parts: parts)
    }

    private func runningWord(_ n: Int?) -> String { w("running", n == 1 ? "läuft" : "laufen") }

    /// Where a "Needs you" line leads. A link only shows, it starts nothing.
    private func link(_ i: DeploySnapshot.Today.Item) -> URL {
        var c = URLComponents()
        c.scheme = "deploycenter"
        switch i.kind {
        case .failed: c.host = "log"; c.queryItems = [URLQueryItem(name: "project", value: i.title)]
        case .conflict: c.host = "prs"
        case .waiting, .stopped, .stuck: c.host = "sessions"
        case .mac: c.host = "disk"
        }
        return c.url ?? URL(string: "deploycenter://")!
    }

    private var deploysTile: some View {
        let d = today?.deploys
        var parts: [(String, Color?)] = []
        if let d, full || d.failed > 0 { parts.append((w("\(d.failed) failed", "\(d.failed) fehlgeschlagen"), d.failed > 0 ? .red : nil)) }
        if !stale, full || parts.isEmpty { parts.append((snap.building == 1 ? w("1 building now", "1 baut gerade") : w("\(snap.building) building now", "\(snap.building) bauen gerade"), snap.building > 0 ? .blue : nil)) }
        return TodayTile(title: w("Deploys", "Deploys"), icon: "paperplane.fill", tint: .green,
                         value: num(d?.live), unit: w("live", "live"), parts: parts)
    }

    private var prsTile: some View {
        let p = today?.prs
        var parts: [(String, Color?)] = p.map { [(w("\($0.conflicts) with conflict", "\($0.conflicts) mit Konflikt"), $0.conflicts > 0 ? .orange : nil)] } ?? []
        if p?.partial == true { parts.append((w("incomplete", "unvollständig"), .orange)) }
        return TodayTile(title: "Pull Requests", icon: "arrow.triangle.merge", tint: .blue,
                         value: num(p?.mergedToday), unit: w("merged", "gemergt"), parts: parts)
    }

    private var macTile: some View {
        let m = today?.mac
        let parts: [(String, Color?)] = m.map { [(levelText($0.level), levelColor)] } ?? []
        return TodayTile(title: "Mac", icon: "memorychip", tint: levelColor,
                         value: m?.freeGB.map { "\($0)" } ?? "–", unit: w("GB free", "GB frei"), parts: parts)
            .accessibilityLabel(macSpoken)
    }

    // MARK: large: what needs a look

    @ViewBuilder private var attention: some View {
        let items = today?.attention ?? []
        Divider()
        Text(w("Needs you", "Braucht dich")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        if today == nil {
            Text(w("Open Deploy Center to read today's numbers.", "Öffne Deploy Center, um die Zahlen von heute zu lesen."))
                .font(.caption).foregroundStyle(.secondary)
        } else if items.isEmpty {
            Label(w("Nothing waits on you", "Nichts wartet auf dich"), systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium)).goodText().widgetAccentable()
        } else {
            ForEach(items.prefix(5)) { i in
                Link(destination: link(i)) {
                    HStack(spacing: 6) {
                        Image(systemName: icon(i.kind)).foregroundStyle(tint(i.kind)).font(.caption).frame(width: 14).accessibilityHidden(true)
                        Text(i.title).font(.caption.weight(.semibold)).lineLimit(1).privacySensitive()
                        Text(i.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                        Spacer(minLength: 0)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            let more = max(today?.attentionTotal ?? 0, items.count) - min(5, items.count)
            if more > 0 { Text(w("+\(more) more", "+\(more) weitere")).font(.caption2).foregroundStyle(.secondary) }
        }
    }

    private func icon(_ k: DeploySnapshot.Today.Item.Kind) -> String {
        switch k {
        case .failed: "xmark.octagon.fill"; case .mac: "exclamationmark.triangle.fill"; case .conflict: "arrow.triangle.branch"
        case .waiting: "hand.raised.fill"; case .stopped: "pause.circle.fill"; case .stuck: "clock.badge.exclamationmark"
        }
    }
    private func tint(_ k: DeploySnapshot.Today.Item.Kind) -> Color {
        switch k { case .failed, .mac: .red; case .conflict, .waiting, .stuck: .orange; case .stopped: .secondary }
    }

    private var levelColor: Color {
        switch today?.mac?.level { case "green"?: .green; case "yellow"?: .yellow; case "red"?: .red; default: .secondary }
    }
    private func levelText(_ l: String) -> String {
        switch l { case "green": w("load green", "Last grün"); case "yellow": w("load yellow", "Last gelb"); default: w("load red", "Last rot") }
    }
    private var macSpoken: String {
        guard let m = today?.mac else { return w("Mac load unknown", "Mac-Last unbekannt") }
        return "Mac: " + levelText(m.level) + (m.freeGB.map { w(", \($0) GB free", ", \($0) GB frei") } ?? "")
    }
}
#endif

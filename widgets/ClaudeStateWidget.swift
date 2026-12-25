// Deploy Center — The "Claude state" widget: each Claude account's weekly use and when it resets, plus the Claude Code
// sessions that wait on you and that run. Mac only. It reads `today.claude` and `today.sessions` of the snapshot
// the app writes; it makes no request of its own and starts nothing. A tap opens the sessions window.

#if os(macOS)
import SwiftUI
import WidgetKit

struct ClaudeStateWidget: Widget {
    static let kind = DeploySnapshot.claudeKind
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: Provider()) { ClaudeStateWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Claude state", "Claude-Zustand"))
            .description(galleryWords("Limit and reset per account, sessions waiting and running.",
                                      "Limit und Reset je Konto, wartende und laufende Sitzungen."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ClaudeStateWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snap {
                let stale = s.isStale(at: entry.date)
                ClaudeStateContent(snap: s, today: stale ? nil : s.today?.current(at: entry.date), stale: stale, family: family)
            } else { NoSnapshotView(problem: entry.problem) }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://sessions"))
    }
}

struct ClaudeStateContent: View {
    let snap: DeploySnapshot
    let today: DeploySnapshot.Today?
    let stale: Bool
    let family: WidgetFamily
    @Environment(\.words) private var w

    private func reset(_ d: Date?) -> String? {
        guard let d, d > Date() else { return nil }
        let f = d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(w.locale))
        return w("resets \(f)", "neu ab \(f)")
    }
    private func line(_ a: DeploySnapshot.Today.ClaudeAccount) -> String {
        var parts = [(a.active ? "● " : "") + a.name]
        if let p = a.weekPercent { parts.append("\(p) %") }
        if !a.ready { parts.append(w("full or signed out", "voll oder abgemeldet")) }
        if let r = reset(a.resetsAt) { parts.append(r) }
        return parts.joined(separator: " · ")
    }
    private var sessionsLine: String {
        let s = today?.sessions
        let waiting = s?.allWaiting.map(String.init) ?? "–"
        let running = s?.running.map(String.init) ?? "–"
        return w("\(waiting) waiting", s?.allWaiting == 1 ? "\(waiting) wartet" : "\(waiting) warten") + " · "
            + w("\(running) running", s?.running == 1 ? "\(running) läuft" : "\(running) laufen")
    }

    var body: some View {
        let all = today?.claude ?? []
        // The account in use first: with several it must not be the one cut off.
        let accounts = all.filter(\.active) + all.filter { !$0.active }
        let shown = family == .systemSmall ? 2 : 4
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles").accessibilityHidden(true)
                Text("Claude").lineLimit(1)
                if snap.demo { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
                Spacer(minLength: 2)
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            if accounts.isEmpty {
                Text(stale ? w("Out of date: open the app", "Veraltet: App öffnen") : w("No account reading yet. Open Deploy Center.", "Noch keine Kontowerte. Öffne Deploy Center."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(accounts.prefix(shown).enumerated()), id: \.offset) { _, a in
                    Text(line(a)).font(.caption2).lineLimit(family == .systemSmall ? 2 : 1).minimumScaleFactor(0.7)
                        .foregroundStyle(a.ready ? Color.primary : Color.red)
                }
                if accounts.count > shown { Text(w("+\(accounts.count - shown) more", "+\(accounts.count - shown) weitere")).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            Label(sessionsLine, systemImage: "terminal").font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Claude. " + (stale ? w("Out of date: open the app", "Veraltet: App öffnen") : accounts.isEmpty ? w("No account reading yet", "Noch keine Kontowerte") : accounts.map(line).joined(separator: ". ")) + ". " + sessionsLine + ".")
    }
}
#endif

// Deploy Center — The "Codex" widget: open bug findings and how many are high. Mac only. It reads `today.codex` of the
// snapshot the app writes; it makes no request of its own. A tap opens the Info Center.

#if os(macOS)
import SwiftUI
import WidgetKit

struct CodexWidget: Widget {
    static let kind = DeploySnapshot.codexKind
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: Provider()) { CodexWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Codex findings", "Codex-Funde"))
            .description(galleryWords("Open bugs in your repos and how many are high.", "Offene Fehler in deinen Repos und wie viele davon hoch sind."))
            .supportedFamilies([.systemSmall])
    }
}

struct CodexWidgetView: View {
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snap { content(s, Words(s)) } else { NoSnapshotView(problem: entry.problem) }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://info"))
    }
    private func content(_ s: DeploySnapshot, _ w: Words) -> some View {
        let stale = s.isStale(at: entry.date)
        let c = stale ? nil : s.today?.current(at: entry.date)?.codex
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Label(w("Codex bugs", "Codex-Fehler"), systemImage: "ladybug").lineLimit(1)
                if s.demo { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(c.map { "\($0.open)" } ?? "–").font(.largeTitle.weight(.bold).monospacedDigit())
            Text(stale ? w("Out of date: open the app", "Veraltet: App öffnen") : c == nil ? w("No reading yet: open Deploy Center", "Noch kein Stand: Deploy Center öffnen") : c?.open == 1 ? w("open finding", "offener Fund") : w("open findings", "offene Funde")).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let c { Text(w("\(c.high) high", "\(c.high) hoch")).font(.caption.weight(.semibold)).foregroundStyle(c.high > 0 ? Color.red : Color.secondary) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}
#endif

// Deploy Center — The "Approvals" widget (iPhone, small): how many pull requests wait for my review. It shows the number
// the app read (shared/ApprovalCount.swift), no names; a tap opens the list. It approves and starts nothing.

#if os(iOS)
import SwiftUI
import WidgetKit

struct ApprovalsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ApprovalCount.widgetKind, provider: ApprovalsProvider()) { ApprovalsWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Approvals", "Freigaben"))
            .description(galleryWords("How many pull requests wait for your approval.", "Wie viele Pull Requests auf deine Freigabe warten."))
            .supportedFamilies([.systemSmall])
    }
}

struct ApprovalsEntry: TimelineEntry {
    var date: Date
    var value: ApprovalCount?
}

struct ApprovalsProvider: TimelineProvider {
    private static let sample = ApprovalCount(count: 2, at: Date(), demo: true)
    func placeholder(in context: Context) -> ApprovalsEntry { ApprovalsEntry(date: Date(), value: Self.sample) }
    func getSnapshot(in context: Context, completion: @escaping (ApprovalsEntry) -> Void) {
        completion(ApprovalsEntry(date: Date(), value: ApprovalCount.read() ?? (context.isPreview ? Self.sample : nil)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ApprovalsEntry>) -> Void) {
        let value = ApprovalCount.read(), now = Date()
        var entries = [ApprovalsEntry(date: now, value: value)]
        // One more once the number is old, so it says so without the app.
        if let v = value, !v.isStale(at: now) { entries.append(ApprovalsEntry(date: v.at.addingTimeInterval(ApprovalCount.staleAfter + 1), value: v)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

struct ApprovalsWidgetView: View {
    let entry: ApprovalsEntry
    private let w = Words(DeploySnapshot.read())
    @ScaledMetric(relativeTo: .largeTitle) private var bigSize: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.seal").accessibilityHidden(true)
                Text(w("Approvals", "Freigaben")).lineLimit(1)
                if entry.value?.demo == true { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let v = entry.value {
                Text("\(v.count)").font(.system(size: bigSize, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).widgetAccentable()
                Text(v.partial ? w("at least, waiting for you", "mindestens warten auf dich")
                               : v.count == 1 ? w("waits for you", "wartet auf dich") : w("wait for you", "warten auf dich"))
                    .font(.caption.weight(.medium)).lineLimit(2).minimumScaleFactor(0.7)
                Text(asOf(v)).font(.caption2).warnText(v.isStale(at: entry.date)).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text(w("Open Deploy Center with a GitHub token to count.", "Öffne Deploy Center mit GitHub-Token, um zu zählen."))
                    .font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://approvals"))
    }

    private func asOf(_ v: ApprovalCount) -> String {
        let today = Calendar.current.isDate(v.at, inSameDayAs: entry.date)
        let t = v.at.formatted(Date.FormatStyle(date: today ? .omitted : .abbreviated, time: .shortened).locale(w.locale))
        return w("as of \(t)", "Stand \(t)")
    }

    private var spoken: String {
        guard let v = entry.value else { return w("Approvals unknown. Open Deploy Center.", "Freigaben unbekannt. Öffne Deploy Center.") }
        let what = v.count == 1 ? w("1 pull request waits for your approval", "1 Pull Request wartet auf deine Freigabe")
                                : w("\(v.count) pull requests wait for your approval", "\(v.count) Pull Requests warten auf deine Freigabe")
        return what + (v.partial ? w(", or more: not everything could be read", ", oder mehr: nicht alles war lesbar") : "") + ", " + asOf(v) + (v.demo ? w(", demo data", ", Demodaten") : "") + "."
    }
}
#endif

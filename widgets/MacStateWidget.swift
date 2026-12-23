// Deploy Center — The iPhone's "Mac" widget: is the paired Mac busy, and how many checks wait there. It reads the
// `macState` of the snapshot the iPhone app writes; the values come over the iPhone link (iCloud Keychain). Shows only.

#if os(iOS)
import SwiftUI
import WidgetKit

struct MacStateWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DeploySnapshot.macStateKind, provider: MacStateProvider()) { MacStateWidgetView(entry: $0) }
            .configurationDisplayName("Mac")
            .description(galleryWords("Is your Mac busy, and how many checks wait there. Needs the iPhone link with the Mac.",
                                      "Ist dein Mac ausgelastet, und wie viele Checks warten dort. Braucht die Verbindung mit dem Mac."))
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct MacStateProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snap: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let r = DeploySnapshot.readOutcome()
        completion(Entry(date: Date(), snap: r.snapshot?.macState == nil && context.isPreview ? .sample : r.snapshot, problem: r.problem))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let r = DeploySnapshot.readOutcome(), now = Date()
        var entries = [Entry(date: now, snap: r.snapshot, problem: r.problem)]
        // The age is a text of its own, so it moves on without the app; the last entry says that the Mac went quiet.
        if let s = r.snapshot, let m = s.macState, let ends = m.ends, ends > now {
            var t = now.addingTimeInterval(15 * 60)
            while t < ends { entries.append(Entry(date: t, snap: s)); t = t.addingTimeInterval(15 * 60) }
            entries.append(Entry(date: ends.addingTimeInterval(1), snap: s))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(WidgetRefresh.idle))))
    }
}

struct MacStateWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    private var w: Words { Words(entry.snap) }
    private var mac: DeploySnapshot.MacState? { entry.snap?.macState }

    var body: some View {
        Group {
            if entry.snap == nil { NoSnapshotView(problem: entry.problem) }
            else if let m = mac { known(m) }
            else { missing }
        }
        .environment(\.words, w)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://"))
    }

    private func tint(_ m: DeploySnapshot.MacState) -> Color {
        switch m.levelNow(entry.date) { case "green"?: .green; case "yellow"?: .yellow; case "red"?: .red; default: .secondary }
    }
    private func spoken(_ m: DeploySnapshot.MacState) -> String {
        m.line(w, now: entry.date) + (m.age(w, now: entry.date).map { ", " + $0 } ?? "") + (entry.snap?.demo == true ? w(", demo data", ", Demodaten") : "")
    }

    @ViewBuilder private func known(_ m: DeploySnapshot.MacState) -> some View {
        switch family {
        case .accessoryInline:
            Label(m.line(w, now: entry.date), systemImage: m.symbol(entry.date))
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: m.symbol(entry.date)).font(.title3).widgetAccentable()
                    // The number of waiting checks, else the word: a shape alone would have to be learned.
                    Text(m.waiting(w, now: entry.date) != nil ? "\(m.waitingChecks ?? 0)" : "Mac").font(.caption2.weight(.semibold)).monospacedDigit()
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken(m))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(m.levelText(w, now: entry.date), systemImage: m.symbol(entry.date)).font(.headline).widgetAccentable()
                if let t = m.waiting(w, now: entry.date) { Text(t) }
                if let a = m.age(w, now: entry.date) { Text(a).foregroundStyle(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken(m))
        default:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "desktopcomputer").accessibilityHidden(true)
                    Text("Mac")
                    if entry.snap?.demo == true { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
                    Spacer(minLength: 0)
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: m.symbol(entry.date)).font(.largeTitle).foregroundStyle(tint(m)).widgetAccentable()
                Text(m.levelText(w, now: entry.date)).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                if let t = m.waiting(w, now: entry.date) { Text(t).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7) }
                if let a = m.age(w, now: entry.date) { Text(a).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken(m))
        }
    }

    /// No state yet: the link is off, or the Mac app is older.
    @ViewBuilder private var missing: some View {
        let text = w("No state from your Mac yet. Connect it in the Mac app: Settings, iPhone.", "Noch kein Stand von deinem Mac. Verbinde ihn in der Mac-App: Einstellungen, iPhone.")
        switch family {
        case .accessoryInline: Label(w("Mac: no state yet", "Mac: noch kein Stand"), systemImage: "circle").accessibilityLabel(text)
        case .accessoryCircular:
            ZStack { AccessoryWidgetBackground(); Image(systemName: "desktopcomputer") }
                .accessibilityElement(children: .ignore).accessibilityLabel(text)
        case .accessoryRectangular: Text(text).font(.caption2).minimumScaleFactor(0.7).accessibilityLabel(text)
        default:
            VStack(alignment: .leading, spacing: 4) {
                Label("Mac", systemImage: "desktopcomputer").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(text).font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
#endif

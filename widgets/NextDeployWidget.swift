// Deploy Center — Widgets: the next deploy a schedule starts.

import SwiftUI
import WidgetKit

/// The next deploy a schedule will start: the name and a live countdown. Only reads the snapshot.
struct NextDeployWidget: Widget {
    static let kind = "DeployCenterNext"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: Provider()) { NextDeployView(entry: $0) }
            .configurationDisplayName(galleryWords("Next scheduled deploy", "Nächster geplanter Deploy"))
            .description(galleryWords("Which project a schedule deploys next, and when.",
                                      "Welches Projekt ein Zeitplan als Nächstes deployt, und wann."))
            .supportedFamilies(Self.families)
    }
    static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .accessoryInline]
        #else
        [.systemSmall, .systemMedium]
        #endif
    }
}

struct NextDeployView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snap, s.connected != false { NextDeployContent(snap: s, date: entry.date, family: family) }
            else { NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem) }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://"))
    }
}

struct NextDeployContent: View {
    let snap: DeploySnapshot
    let date: Date
    let family: WidgetFamily
    @Environment(\.words) private var w
    /// A policy that hides details: no name on the lock screen.
    private var numbersOnly: Bool {
        #if os(iOS)
        family == .accessoryRectangular && snap.widgetPolicy?.redacted == true
        #else
        false
        #endif
    }
    var body: some View {
        // An old snapshot cannot say that nothing is planned, and a time in the past is not "next".
        let run = snap.upcomingRun(at: date)
        let stale = snap.isStale(at: date)
        switch family {
        #if os(iOS)
        case .accessoryInline:
            if let r = run { Label { Text(verbatim: "Deploy ") + Text(r.at, style: .relative) } icon: { Image(systemName: "clock") } }
            else { Label(stale ? w("Out of date", "Veraltet") : w("No deploy planned", "Kein Deploy geplant"), systemImage: "clock") }
        #endif
        default:
            VStack(alignment: .leading, spacing: 4) {
                Label(w("Next deploy", "Nächster Deploy"), systemImage: "clock.fill").font(.caption.weight(.semibold)).foregroundStyle(.secondary).widgetAccentable()
                if let r = run {
                    if !numbersOnly { Text(r.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7).privacySensitive().nightPrivate() }
                    Text(r.at, style: .relative).font(.title3.weight(.bold).monospacedDigit()).minimumScaleFactor(0.6)
                    // The plan may have changed on the Mac since: say that it is old.
                    if stale { Text(w("Old data: open the app", "Alter Stand: App öffnen")).font(.caption2).warnText(true).lineLimit(1).minimumScaleFactor(0.7) }
                    Text((r.platform.isEmpty ? "" : r.platform + " · ") + r.at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(w.locale))).font(.caption2).foregroundStyle(.secondary)
                } else {
                    Spacer(minLength: 0)
                    Text(stale ? w("Out of date: open the app", "Veraltet: App öffnen") : w("No deploy planned", "Kein Deploy geplant"))
                        .font(.callout.weight(.medium)).warnText(stale)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .combine)
        }
    }
}

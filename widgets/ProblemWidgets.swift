// Deploy Center — Widgets: failed deploys and open outages.

import SwiftUI
import WidgetKit

/// Only what failed or builds, with a tap to open it. Mac and iPhone.
struct ProblemsWidget: Widget {
    static let kind = "DeployCenterProblems"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: Provider()) { ProblemsWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Failed deploys", "Fehlgeschlagene Deploys"))
            .description(galleryWords("Only the projects whose deploy failed or still builds.",
                                      "Nur die Projekte, deren Deploy fehlschlug oder noch baut."))
            .supportedFamilies(Self.families)
    }
    static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular]   // the lock screen: the number of failures
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }
}

/// Open outages: the projects whose newest deploy failed and has not been followed by a good one, with how long.
/// It reads the snapshot (`since` of a failed row is when that deploy started) and starts nothing.
struct OutagesWidget: Widget {
    static let kind = "DeployCenterOutages"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: Provider()) { OutagesWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Open outages", "Offene Ausfälle"))
            .description(galleryWords("Projects whose newest deploy failed, and since when.",
                                      "Projekte, deren neuester Deploy fehlschlug, und seit wann."))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct OutagesWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snap, s.connected != false {
                OutagesView(snap: s, date: entry.date, rows: family == .systemLarge ? 6 : family == .systemMedium ? 3 : 2)
            } else {
                NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem)
            }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(entry.snap?.projects.first(where: { $0.status == .failed }).map(link) ?? URL(string: "deploycenter://"))
    }
}

struct OutagesView: View {
    let snap: DeploySnapshot
    let date: Date
    let rows: Int
    @Environment(\.words) private var w
    var body: some View {
        let bad = snap.projects.filter { $0.status == .failed }
        VStack(alignment: .leading, spacing: 6) {
            Header(snap: snap, date: date, compact: true)
            if bad.isEmpty && snap.failures(stale: snap.isStale(at: date)) == .unknown {
                Spacer(minLength: 0)
                Label(snap.failureLine(stale: snap.isStale(at: date)), systemImage: "clock.badge.exclamationmark")
                    .font(.callout.weight(.medium)).warnText()
                Spacer(minLength: 0)
            } else if bad.isEmpty && snap.failed > 0 {
                // The snapshot may list fewer rows than there are: the failures are counted even when none of them is listed.
                Spacer(minLength: 0)
                Label(w.n(snap.failed, ("failed deploy", "fehlgeschlagener Deploy"), ("failed deploys", "fehlgeschlagene Deploys")), systemImage: "xmark.octagon.fill")
                    .font(.callout.weight(.medium)).badText().widgetAccentable()
                Spacer(minLength: 0)
            } else if bad.isEmpty {
                Spacer(minLength: 0)
                Label(w("No open outages", "Keine offenen Ausfälle"), systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).goodText().widgetAccentable()
                Spacer(minLength: 0)
            } else {
                ForEach(bad.prefix(rows)) { p in
                    Link(destination: link(p)) {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).font(.caption).widgetAccentable().accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(p.name).font(.caption.weight(.semibold)).lineLimit(1).privacySensitive().nightPrivate()
                                if let since = p.since {
                                    Text("\(w("since", "seit")) \(since, style: .relative)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                } else {
                                    Text(p.platform).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                if let i = p.incidentSince {
                                    Label("\(w("Incident", "Vorfall")) \(i, style: .relative)", systemImage: "light.beacon.max")
                                        .font(.caption2).foregroundStyle(.red).lineLimit(1)
                                }
                                if p.autofix == true {
                                    Label(w("Autofix is on it", "Autofix ist dran"), systemImage: "wrench.and.screwdriver").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                if let o = p.owner { Label(o, systemImage: "person").font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive() }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                let more = snap.failed - min(rows, bad.count)
                if more > 0 { Text(w("+\(more) more", "+\(more) weitere")).font(.caption2).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // "since 5 min" in the widget's language, not the system's.
        .environment(\.locale, w.locale)
    }
}

#if os(iOS)
/// Lock screen: only the number of failed deploys (and the first one's name), nothing else.
struct ProblemsAccessoryView: View {
    let snap: DeploySnapshot
    let date: Date
    @Environment(\.widgetFamily) var family
    @Environment(\.words) private var w
    var body: some View {
        let n = snap.failed
        // An old snapshot with no failure says since when it knows that, not a tick.
        let old = snap.failures(stale: snap.isStale(at: date)) == .unknown
        // An older state names its day, or "State of 09:14" reads as this morning.
        let since = Calendar.current.isDate(snap.at, inSameDayAs: date)
            ? snap.at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(w.locale))
            : snap.at.formatted(Date.FormatStyle().day().month().hour().minute().locale(w.locale))
        let icon = old ? "clock.badge.exclamationmark" : n == 0 ? "checkmark.circle" : "xmark.octagon.fill"
        let spoken = old ? w("State of \(since)", "Stand von \(since)")
                         : n == 0 ? w("No failed deploys", "Keine fehlgeschlagenen Deploys")
                                  : w.n(n, ("failed deploy", "fehlgeschlagener Deploy"), ("failed deploys", "fehlgeschlagene Deploys"))
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(spoken, systemImage: icon).font(.headline).widgetAccentable()
                if snap.widgetPolicy?.redacted != true, let p = snap.projects.first(where: { $0.status == .failed }) { Text(p.name).font(.caption).lineLimit(1).privacySensitive() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: icon).font(.caption2)
                    Text(old ? "?" : "\(n)").font(.title3.weight(.bold).monospacedDigit()).minimumScaleFactor(0.6)
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
        }
    }
}
#endif

struct ProblemsWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            #if os(iOS)
            if family == .accessoryCircular || family == .accessoryRectangular {
                if let s = entry.snap, s.connected != false { ProblemsAccessoryView(snap: s, date: entry.date) }
                else { NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem) }
            } else if let s = entry.snap, s.connected != false { ProblemsView(snap: s, date: entry.date, rows: family == .systemLarge ? 8 : family == .systemMedium ? 3 : 2) }
            else { NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem) }
            #else
            if let s = entry.snap, s.connected != false { ProblemsView(snap: s, date: entry.date, rows: family == .systemLarge ? 8 : family == .systemMedium ? 3 : 2) }
            else { NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem) }
            #endif
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        // A small widget has no Link: the one tap opens the first project that needs a look (the app otherwise).
        .widgetURL(family == .systemSmall ? entry.snap.flatMap { ProblemsView.bad($0).first }.map(link)
                   ?? URL(string: "deploycenter://") : URL(string: "deploycenter://"))
    }
}

struct ProblemsView: View {
    let snap: DeploySnapshot
    let date: Date
    let rows: Int
    @Environment(\.words) private var w
    /// Failed ones first, then the running builds: two builds must not push the error out of a small widget.
    static func bad(_ snap: DeploySnapshot) -> [DeploySnapshot.Project] {
        snap.projects.filter { $0.status == .failed } + snap.projects.filter { $0.status != .failed && $0.status != .waiting }
    }
    var body: some View {
        let bad = Self.bad(snap)
        VStack(alignment: .leading, spacing: 6) {
            Header(snap: snap, date: date, compact: true)
            if bad.isEmpty && snap.failures(stale: snap.isStale(at: date)) == .unknown {
                // An old snapshot cannot say that nothing failed.
                Spacer(minLength: 0)
                Label(snap.failureLine(stale: snap.isStale(at: date)), systemImage: "clock.badge.exclamationmark")
                    .font(.callout.weight(.medium)).warnText()
                Spacer(minLength: 0)
            } else if bad.isEmpty && snap.failed > 0 {
                // A cut list can lack every failed row while the failures are still counted.
                Spacer(minLength: 0)
                Label(w.n(snap.failed, ("failed deploy", "fehlgeschlagener Deploy"), ("failed deploys", "fehlgeschlagene Deploys")), systemImage: "xmark.octagon.fill")
                    .font(.callout.weight(.medium)).badText().widgetAccentable()
                Spacer(minLength: 0)
            } else if bad.isEmpty {
                Spacer(minLength: 0)
                Label(w("Nothing failed", "Nichts fehlgeschlagen"), systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).goodText().widgetAccentable()
                Spacer(minLength: 0)
            } else {
                StatusLine(snap: snap)
                ForEach(bad.prefix(rows)) { p in Link(destination: link(p)) { ProjectRow(p: p) } }
                let more = snap.failed + snap.building - min(rows, bad.count)
                if more > 0 { Text(w("+\(more) more", "+\(more) weitere")).font(.caption2).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// Deploy Center — Widgets: the small, medium, large and lock screen views of the main widget.

import SwiftUI
import WidgetKit
#if os(iOS)
import AppIntents
#endif

struct SmallView: View {
    let snap: DeploySnapshot
    let date: Date
    @Environment(\.words) private var w
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Header(snap: snap, date: date, compact: true)
            Spacer(minLength: 0)
            if snap.onlyFailed == true {
                FailedSummary(snap: snap, date: date, size: 44)
            } else {
                BigNumber(snap: snap, date: date, size: 44)
                Text(snap.waitingPRs == 1 ? w("PR waiting", "PR wartet") : w("PRs waiting", "PRs warten")).font(.caption.weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(snap.waitingUnknown ? w("not all read", "nicht alles gelesen") : w.n(snap.waitingProjects, ("project", "Projekt"), ("projects", "Projekte"))).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if snap.notListed {
                    Text(w.notListed).font(.caption2).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.7)
                } else if let end = snap.freezeUntil, end > date {
                    FreezeLine(end: end)
                } else { StatusLine(snap: snap) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snap.spoken(w, at: date))
    }
}

/// Medium (three rows), large (six) and extra large (ten, iPad only: the Mac has no extra-large widget).
struct ListView: View {
    let snap: DeploySnapshot
    let date: Date
    let rows: Int
    @Environment(\.words) private var w
    /// "12 projects up to date · last live 2 hours ago" (the iPhone writes both); nil when neither is known.
    private var upToDateLine: String? {
        var parts: [String] = []
        if let n = snap.upToDate, n > 0 { parts.append(w.n(n, ("project up to date", "Projekt aktuell"), ("projects up to date", "Projekte aktuell"))) }
        if let at = snap.liveAt, at < date {
            parts.append(w("last live ", "zuletzt live ") + at.formatted(Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .abbreviated, locale: w.locale)))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    @ScaledMetric(relativeTo: .caption) private var columnWidth = 104.0
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Header(snap: snap, date: date, compact: true)
                Spacer(minLength: 0)
                if snap.onlyFailed == true {
                    FailedSummary(snap: snap, date: date, size: 36)
                } else {
                    BigNumber(snap: snap, date: date, size: 36)
                    Text(snap.waitingPRs == 1 ? w("PR waiting", "PR wartet") : w("PRs waiting", "PRs warten")).font(.caption.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(snap.waitingUnknown ? w("not all read", "nicht alles gelesen") : w.n(snap.waitingProjects, ("project", "Projekt"), ("projects", "Projekte"))).font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                if let end = snap.freezeUntil, end > date { FreezeLine(end: end) }
                if let usd = snap.weekUsd, rows <= 3 {
                    Text(w("Builds 7 days: \(money(usd, w))", "Builds 7 Tage: \(money(usd, w))")).font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                if let s = snap.saving, s.after < s.before {
                    Text(w("≈ \(money(s.month, w))/mo saved", "≈ \(money(s.month, w))/Monat gespart"))
                        .font(.caption2.weight(.semibold)).goodText()
                        .lineLimit(2).minimumScaleFactor(0.7)
                }
            }
            // Grows with the text size.
            .frame(minWidth: 0, idealWidth: columnWidth, maxWidth: columnWidth, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(snap.spoken(w, at: date))
            VStack(alignment: .leading, spacing: 7) {
                if snap.projects.isEmpty {
                    Spacer()
                    // Only failed: a cut list can lack every failed row while the failures are still counted.
                    Text(snap.onlyFailed != true ? (snap.notListed ? w.notListed : snap.unknownCount > 0 ? w.unknownState(snap.unknownCount) : !snap.allRead ? w("Not everything was read: open the app", "Nicht alles gelesen: App öffnen") : w("Nothing waits.", "Nichts wartet."))
                         : snap.failed > 0 ? w.n(snap.failed, ("failed deploy", "fehlgeschlagener Deploy"), ("failed deploys", "fehlgeschlagene Deploys"))
                         : snap.failureLine(stale: snap.isStale(at: date)))
                        .font(.callout).foregroundStyle(.secondary)
                    // All done: how many are up to date and when something last went live, as far as known.
                    if snap.onlyFailed != true, !snap.notListed, snap.unknownCount == 0, snap.allRead, !snap.isStale(at: date), let good = upToDateLine {
                        Text(good).font(.caption2).foregroundStyle(.secondary)
                    }
                    // Old data (iPhone only, see isStale): the app reads the list again, in the background where its keys
                    // may be read there, else in front.
                    #if os(iOS)
                    if snap.isStale(at: date) {
                        let check = Label(w("Check now", "Jetzt prüfen"), systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
                        if snap.readsInBackground == true {
                            Button(intent: ReloadListIntent()) { check }
                        } else if let url = URL(string: "deploycenter://reload") {
                            Link(destination: url) { check }
                        }
                    }
                    #endif
                    Spacer()
                } else {
                    ForEach(snap.projects.prefix(rows)) { p in
                        HStack(spacing: 4) {
                            Link(destination: link(p)) { ProjectRow(p: p) }
                            #if os(iOS)
                            Spacer(minLength: 0)
                            // Only opens the app's question for this project; a tap there and Face ID start it.
                            if p.status == .waiting, let url = deployLink(p) {
                                if snap.widgetMayDeploy {
                                    Link(destination: url) { Image(systemName: "paperplane.circle.fill").font(.title3) }
                                        .accessibilityLabel(w("Deploy \(p.name) …", "\(p.name) deployen …"))
                                } else {
                                    Image(systemName: "lock.circle").font(.title3).foregroundStyle(.secondary)
                                        .accessibilityLabel(w("Your role does not deploy", "Deine Rolle darf nicht deployen"))
                                }
                            }
                            #endif
                        }
                    }
                    // The list may hold fewer rows than there are: the rest is counted from the totals.
                    let more = snap.rowTotal - min(rows, snap.projects.count)
                    if more > 0 {
                        Text(w("+\(more) more", "+\(more) weitere")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// In place of the waiting numbers when the widget shows only failed deploys: the failures, or why there is no number.
struct FailedSummary: View {
    let snap: DeploySnapshot
    let date: Date
    let size: CGFloat
    var body: some View {
        let stale = snap.isStale(at: date)
        if snap.failed > 0 {
            BigNumber(snap: snap, date: date, size: size)
        }
        Text(snap.failureLine(stale: stale)).font(.caption.weight(.medium))
            .lineLimit(2).minimumScaleFactor(0.7)
    }
}

struct ProjectRow: View {
    let p: DeploySnapshot.Project
    @Environment(\.words) private var w
    /// The icon column grows with Dynamic Type, so a larger icon does not push into the name.
    @ScaledMetric(relativeTo: .caption) private var iconWidth: CGFloat = 14
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(tint).font(.caption).frame(width: iconWidth).widgetAccentable().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                // Names and commit lines are hidden on a locked device's lock screen; the counts are not.
                Text(p.name).font(.caption.weight(.semibold)).lineLimit(1).privacySensitive().nightPrivate()
                detailText.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
    /// A running build shows how long it has run; the timer counts by itself, without a reload of the widget.
    /// Not for a start older than six hours: that is a stuck or stale entry, not a build.
    private var detailText: Text {
        if p.status == .building, let s = p.since, s <= Date(), Date().timeIntervalSince(s) < 6 * 3600 {
            return Text(detail + " · ") + Text(s, style: .timer)
        }
        // How long the oldest commit has waited, first so that a narrow row does not cut it off.
        if p.status == .waiting, let s = p.since, s <= Date() {
            return Text(w("for ", "seit ")) + Text(s, style: .relative) + Text(" · " + detail)
        }
        return Text(detail)
    }
    private var icon: String {
        switch p.status { case .building: "hammer.fill"; case .failed: "xmark.octagon.fill"; case .waiting: "arrow.up.circle.fill" }
    }
    private var tint: Color {
        switch p.status { case .building: .blue; case .failed: .red; case .waiting: .accentColor }
    }
    private var detail: String {
        switch p.status {
        case .building: return w("building · \(p.platform)", "baut · \(p.platform)")
        case .failed: return w("failed · \(p.platform)", "fehlgeschlagen · \(p.platform)") + (p.autofix == true ? w(" · autofix is on it", " · Autofix ist dran") : "") + (p.owner.map { " · " + $0 } ?? "")
        case .waiting:
            let prs = p.prs > 0 ? w.n(p.prs, ("PR", "PR"), ("PRs", "PRs")) + " · " : ""
            // A waiting row with 0 commits means the count is unknown (e.g. rewritten history).
            if p.commits == 0 { return prs + w("count unknown · \(p.platform)", "Anzahl unbekannt · \(p.platform)") }
            return prs + w.n(p.commits, ("commit", "Commit"), ("commits", "Commits")) + " · \(p.platform)"
        }
    }
}

#if os(iOS)
/// Lock screen and StandBy: the number, the worst state, one line.
struct AccessoryView: View {
    let snap: DeploySnapshot?
    let date: Date
    @Environment(\.widgetFamily) var family
    @Environment(\.words) private var w
    var body: some View {
        if let s = snap, s.connected != false {
            // Old data is marked: a clock instead of the state, "old" in the texts.
            let stale = s.isStale(at: date)
            let age = stale ? w(" · old", " · alt") : ""
            let spoken = s.spoken(w, at: date)
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: stale ? "clock.badge.exclamationmark" : worst(s)).font(.caption2).widgetAccentable()
                        Text(s.waitingUnknown ? "–" : "\(s.waitingPRs)").font(.title3.weight(.bold).monospacedDigit()).minimumScaleFactor(0.6)
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
            case .accessoryInline:
                Label((s.waitingUnknown ? w("PRs unknown", "PRs unbekannt") : w("\(w.n(s.waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) waiting", "\(w.n(s.waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) \(s.waitingPRs == 1 ? "wartet" : "warten")"))
                      + (s.failed > 0 ? w(" · \(s.failed) failed", " · \(s.failed) fehlgeschlagen") : "") + age,
                      systemImage: stale ? "clock.badge.exclamationmark" : worst(s))
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Label((s.waitingUnknown ? w("PRs unknown", "PRs unbekannt") : w("\(s.waitingPRs) waiting", "\(s.waitingPRs) wartend")) + age,
                          systemImage: stale ? "clock.badge.exclamationmark" : "paperplane.fill").font(.headline).widgetAccentable()
                    Text((s.waitingUnknown ? w("not all read", "nicht alles gelesen") : w.n(s.waitingProjects, ("project", "Projekt"), ("projects", "Projekte")))
                         + (s.building > 0 ? w(" · \(s.building) building", " · \(s.building) im Bau") : "")
                         + (s.failed > 0 ? w(" · \(s.failed) failed", " · \(s.failed) fehlgeschlagen") : ""))
                        .font(.caption)
                    // With a failure: the one that has been red longest, and since when. The name stays private on a locked device.
                    // A policy that hides details leaves only the numbers above.
                    if s.widgetPolicy?.redacted == true {
                        EmptyView()
                    } else if !stale, let f = s.projects.filter({ $0.status == .failed }).min(by: { ($0.since ?? .distantFuture) < ($1.since ?? .distantFuture) }) {
                        Group {
                            if let since = f.since { Text("\(f.name) · \(w("since", "seit")) ") + Text(since, style: .relative) } else { Text(f.name) }
                        }
                        .font(.caption2).lineLimit(1).privacySensitive()
                    } else if let p = s.projects.first { Text(p.name).font(.caption2).lineLimit(1).privacySensitive() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
            }
        } else {
            Image(systemName: "paperplane").accessibilityLabel(w.appName)
        }
    }
    private func worst(_ s: DeploySnapshot) -> String {
        s.failed > 0 ? "xmark.octagon.fill" : s.building > 0 ? "hammer.fill" : s.waitingPRs > 0 ? "arrow.up.circle.fill" : s.unknownCount > 0 || s.waitingUnknown ? "questionmark.circle.fill" : "checkmark.circle.fill"
    }
}
#endif

// Deploy Center — Widgets: the Live Activity of a deploy the iPhone app follows.

#if os(iOS)
import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

/// The Live Activity of a deploy the iPhone app follows (ios/Common/DeployActivity.swift).
struct DeployActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DeployActivity.self) { ctx in
            DeployActivityView(ctx: ctx).padding()
                .activityBackgroundTint(nil)
                .widgetURL(activityLink(ctx.attributes))
        } dynamicIsland: { ctx in
            let w = Words(german: ctx.attributes.german)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { phaseIcon(ctx.state.phase, w, rollback: ctx.attributes.rollback).font(.title2) }
                DynamicIslandExpandedRegion(.trailing) { elapsed(ctx).font(.title3.monospacedDigit()) }
                DynamicIslandExpandedRegion(.center) { Text(ctx.attributes.project).font(.headline).lineLimit(1).privacySensitive() }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line(ctx, w)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        // The same bar over the usual build time as on the lock screen.
                        if ctx.state.phase == .running, !ctx.isStale, let t = ctx.state.expected, t >= 10 {
                            ProgressView(timerInterval: ctx.attributes.started...ctx.attributes.started.addingTimeInterval(t), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                                .accessibilityHidden(true)
                        }
                    }
                }
            } compactLeading: {
                stepIcon(ctx, w)
            } compactTrailing: {
                // 1:00:00 and longer scale down instead of being cut off.
                elapsed(ctx).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 56)
            } minimal: {
                stepIcon(ctx, w)
            }
            .widgetURL(activityLink(ctx.attributes))
            // A rollback is orange all round, not the accent colour of a build.
            .keylineTint(ctx.attributes.rollback ? .orange : nil)
        }
        // The Apple Watch Smart Stack (and CarPlay) show the small form of the same activity.
        .supplementalActivityFamilies([.small])
    }
}

private func activityLink(_ a: DeployActivity) -> URL {
    // The "Deploy all" activity names no project: it opens the app.
    if a.platform.isEmpty { return URL(string: "deploycenter://")! }
    var c = URLComponents(); c.scheme = "deploycenter"; c.host = "select"
    c.queryItems = [URLQueryItem(name: "project", value: a.project), URLQueryItem(name: "platform", value: a.platform)]
    if let k = a.key { c.queryItems?.append(URLQueryItem(name: "key", value: k)) }
    return c.url ?? URL(string: "deploycenter://")!
}

private func phaseIcon(_ p: DeployActivity.ContentState.Phase, _ w: Words, rollback: Bool = false) -> some View {
    let (name, color, label): (String, Color, String) = switch p {
    // Running and done differ by shape too, not only by colour.
    case .running where rollback: ("arrow.uturn.backward", .orange, w("Rolling back", "Wird zurückgerollt"))
    case .running: ("hammer.fill", .orange, w("Building", "Wird gebaut"))
    case .live where rollback: ("arrow.uturn.backward.circle.fill", .green, w("Rolled back", "Zurückgerollt"))
    case .live: ("checkmark.circle.fill", .green, w("Live", "Live"))
    case .failed: ("xmark.octagon.fill", .red, w("Failed", "Fehlgeschlagen"))
    case .unknown: ("questionmark.circle.fill", .secondary, w("Unknown", "Unbekannt"))
    }
    // VoiceOver reads the state ("Building"), not the symbol's name ("hammer fill").
    return Image(systemName: name).foregroundStyle(color).accessibilityLabel(label)
}

/// The compact views: a ring that fills with queue, build and going live around a small symbol. Without a known
/// step, once the deploy ended or the app stopped updating, the plain symbol.
@ViewBuilder private func stepIcon(_ ctx: ActivityViewContext<DeployActivity>, _ w: Words) -> some View {
    if ctx.state.phase == .running, !ctx.isStale, let step = ctx.state.step, (1...3).contains(step) {
        let name = [w("Queued", "In der Warteschlange"), w("Building", "Wird gebaut"), w("Going live", "Geht live")][step - 1]
        ProgressView(value: Double(step), total: 3) { EmptyView() } currentValueLabel: {
            Image(systemName: ["hourglass", "hammer.fill", "arrow.up"][step - 1]).font(.system(size: 9, weight: .bold))
        }
        .progressViewStyle(.circular)
        .tint(.orange)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(w("\(name), step \(step) of 3", "\(name), Schritt \(step) von 3"))
    } else {
        phaseIcon(ctx.state.phase, w, rollback: ctx.attributes.rollback)
    }
}

/// Running: a clock from the start. Ended: the time it took.
@ViewBuilder private func elapsed(_ ctx: ActivityViewContext<DeployActivity>) -> some View {
    let w = Words(german: ctx.attributes.german)
    if ctx.state.phase == .running && !ctx.isStale {
        // VoiceOver says what the number is: "Running for", then the clock.
        Text(timerInterval: ctx.attributes.started...Date.distantFuture, countsDown: false)
            .accessibilityLabel(w("Running for", "Läuft seit"))
            .accessibilityValue(Text(timerInterval: ctx.attributes.started...Date.distantFuture, countsDown: false))
    } else if ctx.state.phase == .running {
        // Stale while running: the last update is no end, so no "took".
        Text("–").accessibilityLabel(w("Duration unknown", "Dauer unbekannt"))
    } else {
        let t = Duration.seconds(max(0, ctx.state.updated.timeIntervalSince(ctx.attributes.started))).formatted(.time(pattern: .minuteSecond))
        Text(t).accessibilityLabel(w("Took \(t)", "Dauerte \(t)"))
    }
}

/// "Building · Vercel", or, when the app stopped updating, how old the state is.
private func line(_ ctx: ActivityViewContext<DeployActivity>, _ w: Words) -> String {
    var what = ctx.state.words + " · " + ctx.attributes.platform
    // How long it takes as a rule (the bar below runs over the same time).
    if ctx.state.phase == .running, let t = ctx.state.expected, t >= 10 {
        let usual = Duration.seconds(t).formatted(.time(pattern: .minuteSecond))
        what += w(" · usually \(usual)", " · meist \(usual)")
    }
    if let n = ctx.attributes.commits, n > 0 {
        what += n == 1 ? w(" · 1 commit", " · 1 Commit") : w(" · \(n) commits", " · \(n) Commits")
    }
    guard ctx.isStale && ctx.state.phase == .running else { return what }
    // Nobody updates it any more: the build may be long over, so it does not claim to be running.
    what = w("Status unknown", "Stand unbekannt") + " · " + ctx.attributes.platform
    let t = ctx.state.updated.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(w.locale))
    // Plain: the time of the last update, not an instruction (IDEEN-12 C27).
    return what + w(" · as of \(t)", " · Stand \(t)")
}

struct DeployActivityView: View {
    let ctx: ActivityViewContext<DeployActivity>
    @ScaledMetric(relativeTo: .title3) private var timeWidth = 80.0
    @Environment(\.activityFamily) private var activityFamily
    var body: some View {
        if activityFamily == .small { small } else { full }
    }
    private var small: some View {
        let w = Words(german: ctx.attributes.german)
        return HStack(spacing: 6) {
            phaseIcon(ctx.state.phase, w, rollback: ctx.attributes.rollback)
            Text(ctx.attributes.project).font(.headline).lineLimit(1).privacySensitive()
            Spacer(minLength: 0)
            elapsed(ctx).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 56, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private var full: some View {
        let w = Words(german: ctx.attributes.german)
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 12) {
            phaseIcon(ctx.state.phase, w, rollback: ctx.attributes.rollback).font(.title)
            VStack(alignment: .leading, spacing: 2) {
                Text((ctx.attributes.rollback ? w("Rollback: ", "Zurückrollen: ") : "") + ctx.attributes.project).font(.headline).lineLimit(1).privacySensitive()
                Text(line(ctx, w)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            // The width grows with Dynamic Type, and 1:05:00 scales down instead of being cut off.
            elapsed(ctx).font(.title3.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6).multilineTextAlignment(.trailing)
                .frame(maxWidth: timeWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        // A bar over the usual build time (it runs on its own clock, no updates needed), and the domain once it is live.
        VStack(alignment: .leading, spacing: 6) {
            if ctx.state.phase == .running, !ctx.isStale, let t = ctx.state.expected, t >= 10 {
                ProgressView(timerInterval: ctx.attributes.started...ctx.attributes.started.addingTimeInterval(t), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .accessibilityHidden(true)
                // What is left of the usual time, counting down on its own; gone once the build takes longer.
                if Date() < ctx.attributes.started.addingTimeInterval(t) {
                    HStack(spacing: 4) {
                        Text(w("Time left, about", "Noch etwa"))
                        Text(timerInterval: ctx.attributes.started...ctx.attributes.started.addingTimeInterval(t), countsDown: true).monospacedDigit()
                    }
                    .font(.caption).foregroundStyle(.secondary).accessibilityElement(children: .combine)
                }
            }
            // A failed build: its log, in the app.
            if ctx.state.phase == .failed, let key = ctx.attributes.key {
                HStack(spacing: 16) {
                    Button(intent: OpenLogIntent(key: key)) { Label(w("Log", "Log"), systemImage: "doc.text.magnifyingglass") }
                    // It may stay until the project is green: closing it changes nothing but the lock screen.
                    Button(intent: DismissActivityIntent(activityID: ctx.activityID)) { Label(w("Close", "Schließen"), systemImage: "xmark.circle") }
                }.font(.subheadline)
            }
            // Opens the app, which asks for Face ID before it cancels.
            if ctx.state.phase == .running, ctx.isStale {
                // The app is not updating it (suspended or closed): closing needs no Face ID and touches no build.
                Button(intent: DismissActivityIntent(activityID: ctx.activityID)) { Label(w("Close", "Schließen"), systemImage: "xmark.circle") }
                    .font(.subheadline)
            } else if ctx.state.phase == .running, !ctx.attributes.rollback, let key = ctx.attributes.key {
                Button(intent: CancelBuildIntent(key: key)) { Label(w("Cancel the build …", "Build abbrechen …"), systemImage: "xmark.circle") }
                    .font(.subheadline)
            }
            if ctx.state.phase == .live, !ctx.attributes.rollback, let d = ctx.attributes.domain, let u = URL(string: "https://" + d) {
                Link(w("Open \(d)", "\(d) öffnen"), destination: u).font(.subheadline)
            }
        }
        .tint(ctx.attributes.rollback ? Color.orange : nil)
        }
    }
}

#endif

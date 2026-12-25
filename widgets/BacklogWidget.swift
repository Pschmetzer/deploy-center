// Deploy Center — Widgets (Mac): the "Backlog" widget and the "Speed mode" control. Both only read the
// autopilot part of the snapshot; a tap opens the app, where the switch is.

#if os(macOS)
import SwiftUI
import WidgetKit
import AppIntents

struct BacklogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DeploySnapshot.backlogKind, provider: Provider()) { BacklogWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Backlog", "Rückstau"))
            .description(galleryWords("Open pull requests, merged today and the speed mode.",
                                      "Offene Pull Requests, heute gemergt und der Speed-Modus."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct BacklogWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snap {
                BacklogContent(snap: s, date: entry.date, family: family)
            } else {
                NoSnapshotView(problem: entry.problem)
            }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://speed"))
    }
}

struct BacklogContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let snap: DeploySnapshot
    let date: Date
    let family: WidgetFamily
    @Environment(\.words) private var w
    var body: some View {
        let stale = snap.isStale(at: date)
        let a = stale ? nil : snap.autopilot
        VStack(alignment: .leading, spacing: 4) {
            Header(snap: snap, date: date, compact: true)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(a?.openPRs.map(String.init) ?? "–").font(.largeTitle.weight(.bold).monospacedDigit()).contentTransition(reduceMotion ? .identity : .numericText())
                Text(a?.openPRs == 1 ? w("open PR", "offener PR") : w("open PRs", "offene PRs")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(stale ? w("Out of date: open the app", "Veraltet: App öffnen") : line(a)).font(.caption2).foregroundStyle(.secondary).lineLimit(family == .systemSmall ? 2 : 1).minimumScaleFactor(0.7)
            if family == .systemMedium, let t = a?.trend { TrendLine(values: t).frame(height: 28).accessibilityHidden(true) }
            Spacer(minLength: 0)
            if a?.claudeLimited == true {
                Label(limited(a?.claudeResetsAt), systemImage: "hourglass").font(.caption2.weight(.semibold)).warnText().lineLimit(1).minimumScaleFactor(0.7)
            } else if let on = a?.speedOn {
                Label(on ? w("Speed mode on", "Speed-Modus an") : w("Speed mode off", "Speed-Modus aus"),
                      systemImage: on ? "bolt.fill" : "bolt.slash").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
    /// "Claude at its limit until 18:00", with the day when that is not today.
    private func limited(_ until: Date?) -> String {
        guard let d = until, d > date else { return w("Claude at its limit", "Claude am Limit") }
        let style = Date.FormatStyle(date: Calendar.current.isDate(d, inSameDayAs: date) ? .omitted : .abbreviated, time: .shortened)
        let t = d.formatted(style.locale(w.locale))
        return w("Claude at its limit until \(t)", "Claude am Limit bis \(t)")
    }
    private func line(_ a: DeploySnapshot.Autopilot?) -> String {
        guard let a else { return w("Open Deploy Center to read the pull requests.", "Öffne Deploy Center, um die Pull Requests zu lesen.") }
        var parts = [w("\(a.mergedToday(at: date).map(String.init) ?? "–") merged today", "\(a.mergedToday(at: date).map(String.init) ?? "–") heute gemergt")]
        if let c = a.conflicts, c > 0 { parts.append(w.n(c, ("conflict", "Konflikt"), ("conflicts", "Konflikte"))) }
        return parts.joined(separator: " · ")
    }
}

/// The backlog of the last hours as a line; the lowest value is zero, so a falling line means less to do.
struct TrendLine: View {
    let values: [Int]
    var body: some View {
        GeometryReader { g in
            let top = CGFloat(max(values.max() ?? 1, 1)), step = g.size.width / CGFloat(max(values.count - 1, 1))
            Path { p in
                for (i, v) in values.enumerated() {
                    let point = CGPoint(x: CGFloat(i) * step, y: g.size.height * (1 - CGFloat(v) / top))
                    if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                }
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Control Center (macOS 26): whether speed mode is on. A tap only opens the app; the switch there asks first.
@available(macOS 26.0, *)
struct SpeedControl: ControlWidget {
    struct Value: ControlValueProvider {
        /// nil: not known, or the app has not run for a while.
        var previewValue: Bool? { true }
        func currentValue() async throws -> Bool? {
            guard let s = DeploySnapshot.read(), !s.isStale(at: Date()) else { return nil }
            return s.autopilot?.speedOn
        }
    }
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
        return StaticControlConfiguration(kind: DeploySnapshot.speedControlKind, provider: Value()) { on in
            ControlWidgetButton(action: OpenURLIntent(URL(string: "deploycenter://speed")!)) {
                Label(on == true ? w("Speed mode on", "Speed-Modus an") : on == false ? w("Speed mode off", "Speed-Modus aus") : w("Speed mode", "Speed-Modus"),
                      systemImage: on == true ? "bolt.fill" : "bolt.slash")
            }
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Speed mode", "Speed-Modus"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("Shows whether speed mode is on; opens Deploy Center.", "Zeigt, ob der Speed-Modus an ist; öffnet Deploy Center."))))
    }
}
#endif

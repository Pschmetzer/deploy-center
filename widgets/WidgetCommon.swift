// Deploy Center — Widgets: what the widgets share (words, header, number, the states without data).

import SwiftUI
import WidgetKit

/// The words of the widget gallery (names and descriptions), from one read of the snapshot: the configurations
/// ask for them many times. A changed language shows there once the extension starts again.
let galleryWords = Words(DeploySnapshot.read())

private struct WordsKey: EnvironmentKey { static let defaultValue = Words(nil) }
extension EnvironmentValues {
    var words: Words { get { self[WordsKey.self] } set { self[WordsKey.self] = newValue } }
}

func money(_ v: Double, _ w: Words) -> String { v.formatted(.currency(code: "USD").precision(.fractionLength(0)).locale(w.locale)) }

/// Orange for small text: the system orange is about 2.3:1 on white; this one reaches 4.5:1 in light mode
/// (the app's `warningText`), and is the system orange in dark mode. `warn` false gives `other`.
struct WarnText<S: ShapeStyle>: ViewModifier {
    let warn: Bool
    let other: S
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        if warn { content.foregroundStyle(scheme == .dark ? Color.orange : Color(red: 0.62, green: 0.30, blue: 0)) }
        else { content.foregroundStyle(other) }
    }
}
extension View {
    func warnText<S: ShapeStyle>(_ warn: Bool = true, otherwise other: S = Color.secondary) -> some View { modifier(WarnText(warn: warn, other: other)) }
}

/// Green for small text: the system green is about 2.2:1 on white; this one reaches 4.5:1 in light mode.
struct GoodText: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.foregroundStyle(scheme == .dark ? Color.green : Color(red: 0.07, green: 0.45, blue: 0.20)) }
}
extension View {
    func goodText() -> some View { modifier(GoodText()) }
}
/// Red and blue for small text and labels: darker in light mode (the system colors are under 4.5:1 on white),
/// the system colors in dark mode.
struct BadText: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.foregroundStyle(scheme == .dark ? Color.red : Color(red: 0.72, green: 0.07, blue: 0.05)) }
}
struct BusyText: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.foregroundStyle(scheme == .dark ? Color.blue : Color(red: 0.0, green: 0.34, blue: 0.74)) }
}
extension View {
    func badText() -> some View { modifier(BadText()) }
    func busyText() -> some View { modifier(BusyText()) }
}
extension Color {
    /// The system yellow is unreadable as text on a light background: a dark amber there.
    static func readableYellow(_ scheme: ColorScheme) -> Color { scheme == .dark ? .yellow : Color(red: 0.52, green: 0.38, blue: 0) }
}

/// A link that shows one project in the app: deploycenter://select?project=…&platform=… (Mac and iPhone).
/// On the Mac a failed row opens its build log instead: deploycenter://log?project=platform:name (read only; with
/// no single match the app shows the project).
func link(_ p: DeploySnapshot.Project) -> URL {
    var c = URLComponents(); c.scheme = "deploycenter"; c.host = "select"
    c.queryItems = [URLQueryItem(name: "project", value: p.name), URLQueryItem(name: "platform", value: p.platform)]
    // The provider's own id when the snapshot has it: two projects of one name (two teams) stay apart.
    if let k = p.key { c.queryItems?.append(URLQueryItem(name: "key", value: k)) }
    #if os(macOS)
    if p.status == .failed {
        c.host = "log"
        c.queryItems = [URLQueryItem(name: "project", value: p.platform.lowercased() + ":" + p.name)]
    }
    #endif
    return c.url ?? URL(string: "deploycenter://")!
}

/// deploycenter://deploy?key=… opens the confirmation in the iPhone app; nil for a row without the provider's id.
func deployLink(_ p: DeploySnapshot.Project) -> URL? {
    guard let k = p.key else { return nil }
    var c = URLComponents(); c.scheme = "deploycenter"; c.host = "deploy"
    c.queryItems = [URLQueryItem(name: "key", value: k)]
    return c.url
}

extension DeploySnapshot {
    /// Only on iOS: there the app is often not running for hours. The Mac app writes the snapshot only
    /// when its content changes, so its time is the last change, not the last look: old there means nothing.
    func isStale(at date: Date) -> Bool {
        #if os(iOS)
        date.timeIntervalSince(at) > Words.staleLimit(building: building)
        #else
        validUntil.map { date > $0 } ?? false
        #endif
    }
    /// One sentence for VoiceOver: "5 PRs waiting in 3 projects, 1 building, 1 failed."
    func spoken(_ w: Words, at date: Date) -> String {
        var s: String
        if onlyFailed == true {
            // VoiceOver reads only this sentence: the same as the layout says, no "0 PRs waiting".
            s = failed > 0 ? w.n(failed, ("failed deploy", "fehlgeschlagener Deploy"), ("failed deploys", "fehlgeschlagene Deploys"))
                           : failureLine(stale: isStale(at: date))
        } else {
            if notListed && waitingPRs == 0 { return w.notListed + spokenAge(stale: isStale(at: date)) }
            s = waitingUnknown ? w("Not everything was read", "Nicht alles gelesen") : w("\(w.n(waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) waiting in \(w.n(waitingProjects, ("project", "Projekt"), ("projects", "Projekten")))",
                  "\(w.n(waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) \(waitingPRs == 1 ? "wartet" : "warten") in \(w.n(waitingProjects, ("project", "Projekt"), ("projects", "Projekten")))")
            if building > 0 { s += w(", \(building) building", ", \(building) im Bau") }
            if failed > 0 { s += w(", \(failed) failed", ", \(failed) fehlgeschlagen") }
            if unknownCount > 0 { s += ", " + w.unknownState(unknownCount) }
        }
        // The saving line is drawn in the layout, so VoiceOver (which reads only this sentence) must say it too.
        if let sv = saving, sv.after < sv.before { s += w(", about \(money(sv.month, w)) a month saved", ", etwa \(money(sv.month, w)) im Monat gespart") }
        // The "Demo" mark is hidden from VoiceOver with the rest of the header: say it here.
        if demo { s += w(", demo data", ", Demodaten") }
        return s + spokenAge(stale: isStale(at: date)) + "."
    }
}

/// "Deploy Center", "Demo", and the time of the snapshot (orange once it is old).
/// StandBy at night (a phone on a team-room desk) draws small widgets vibrant and without their background: project
/// names are hidden then, the numbers stay.
struct NightPrivate: ViewModifier {
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var background
    @Environment(\.widgetFamily) private var family
    func body(content: Content) -> some View {
        #if os(iOS)
        if family == .systemSmall && mode == .vibrant && !background { content.hidden() } else { content }
        #else
        content
        #endif
    }
}
extension View {
    func nightPrivate() -> some View { modifier(NightPrivate()) }
}

struct Header: View {
    let snap: DeploySnapshot
    let date: Date
    var compact = false
    @Environment(\.words) private var w
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "paperplane.fill").accessibilityLabel(w.appName)
            if !compact { Text(w.appName).lineLimit(1) }
            if snap.demo { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
            if snap.widgetPolicy?.managed == true {
                Image(systemName: "building.2").foregroundStyle(.tertiary).accessibilityLabel(w("Managed by your company", "Vom Unternehmen verwaltet"))
            }
            Spacer(minLength: 2)
            // The time of the data, only on iOS (see isStale): with the day when it is not today. The Mac's time
            // is only the last change, so there just the mark once the app stopped confirming the numbers.
            #if os(macOS)
            if snap.isStale(at: date) { Text(w("out of date", "veraltet")).warnText(true).lineLimit(1) }
            #else
            let when = Calendar.current.isDate(snap.at, inSameDayAs: date) ? snap.at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(w.locale))
                                                                           : snap.at.formatted(Date.FormatStyle().day().month().hour().minute().locale(w.locale))
            // From half an hour on the age is said, greyed; "old" in orange stays for the really old.
            if !snap.isStale(at: date) && WidgetRefresh.isOld(.list, readAt: snap.at, now: date) {
                (Text(w("Age: ", "Stand vor ")) + Text(snap.at, style: .relative)).foregroundStyle(.tertiary).lineLimit(1)
            } else {
                Text(snap.isStale(at: date) ? w("old: ", "alt: ") + when : when)
                    .warnText(snap.isStale(at: date))
                    .lineLimit(1)
            }
            #endif
        }
        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
    }
}

struct BigNumber: View {
    let snap: DeploySnapshot
    let date: Date
    /// Grows with Dynamic Type.
    @ScaledMetric private var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(snap: DeploySnapshot, date: Date, size: CGFloat) {
        self.snap = snap; self.date = date
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }
    var body: some View {
        // The "only failed" widget counts failures, in red even when old: a failure stays one.
        let failures = snap.onlyFailed == true
        // No row found in a cut list: unknown, not 0.
        Text(failures ? "\(snap.failed)" : snap.waitingUnknown ? "–" : "\(snap.waitingPRs)")
            .font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .foregroundStyle(failures ? Color.red : snap.waitingPRs > 0 && !snap.isStale(at: date) ? Color.accentColor : .secondary)
            .widgetAccentable()
    }
}

struct StatusLine: View {
    let snap: DeploySnapshot
    @Environment(\.words) private var w
    var body: some View {
        HStack(spacing: 8) {
            // VoiceOver gets words, not a bare number next to a symbol.
            if snap.building > 0 {
                Label("\(snap.building)", systemImage: "hammer.fill").busyText()
                    .accessibilityLabel(w.n(snap.building, ("build running", "Build läuft"), ("builds running", "Builds laufen")))
            }
            if snap.failed > 0 {
                Label("\(snap.failed)", systemImage: "xmark.octagon.fill").badText()
                    .accessibilityLabel(w.n(snap.failed, ("failed deploy", "fehlgeschlagener Deploy"), ("failed deploys", "fehlgeschlagene Deploys")))
            }
            if snap.unknownCount > 0 {
                Label("\(snap.unknownCount)", systemImage: "questionmark.circle.fill").foregroundStyle(.secondary)
                    .accessibilityLabel(w.unknownState(snap.unknownCount))
            }
        }
        .font(.caption2.weight(.semibold)).labelStyle(.titleAndIcon)
        .widgetAccentable()
    }
}

struct NoSnapshotView: View {
    var notConnected = false
    var problem: DeploySnapshot.ReadProblem? = nil
    @Environment(\.words) private var w
    @Environment(\.widgetFamily) private var family
    var body: some View {
        #if os(iOS)
        // The round and inline lock screen widgets hold no sentence: the symbol, with the sentence for VoiceOver.
        if family == .accessoryCircular {
            ZStack { AccessoryWidgetBackground(); VStack(spacing: 0) { Image(systemName: "paperplane"); if let p = problem { Text(p.word(w)).font(.caption2).minimumScaleFactor(0.5) } } }
                .accessibilityElement(children: .ignore).accessibilityLabel(text)
        } else if family == .accessoryInline {
            Label(problem.map { w.appName + ": " + $0.word(w) } ?? w.appName, systemImage: "paperplane").accessibilityLabel(text)
        } else {
            full
        }
        #else
        full
        #endif
    }
    private var full: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(w.appName, systemImage: "paperplane.fill").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            Text(text)
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    private var text: String {
        notConnected ? w("Connect Deploy Center to your accounts to fill this widget.", "Verbinde Deploy Center mit deinen Konten, um dieses Widget zu füllen.")
                 : problem == .appNewer ? w("Update Deploy Center: the app is newer than this widget.", "Aktualisiere Deploy Center: Die App ist neuer als dieses Widget.")
                 : problem == .noContainer ? w("No App Group in this build, so no data. Build it with a signing identity.", "Diesem Build fehlt die App-Gruppe, daher keine Daten. Mit Signatur bauen.")
                 : problem == .unreadable ? w("The widget could not read its data. Open Deploy Center to write it again.", "Das Widget konnte seine Daten nicht lesen. Öffne Deploy Center, um sie neu zu schreiben.")
                              : w("Open Deploy Center once to fill this widget.", "Öffne Deploy Center einmal, um dieses Widget zu füllen.")
    }
}

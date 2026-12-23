// Deploy Center — The "Mac load" widget: the load guard's level (shape, colour and word), load per core with its last half
// hour, free memory, swap and disk, how warm the Mac runs, the heavy checks and whether the load brake is paused. Mac only: the iPhone has no load guard. It reads the
// `today.mac` part of the snapshot the app writes; it never stops, starts or pauses anything. A tap opens the app.

#if os(macOS)
import SwiftUI
import WidgetKit

struct MacLoadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DeploySnapshot.macKind, provider: MacLoadProvider()) { MacLoadWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Mac state", "Mac-Zustand"))
            .description(galleryWords("Load with its last half hour, memory, swap, disk, heat, heavy checks, stuck sessions and the load brake.",
                                      "Last mit ihrer letzten halben Stunde, Speicher, Swap, Platte, Wärme, schwere Checks, hängende Läufe und die Lastbremse."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct MacLoadProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snap: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let r = DeploySnapshot.readOutcome()
        completion(Entry(date: Date(), snap: r.snapshot?.today?.mac == nil && context.isPreview ? .sample : r.snapshot, problem: r.problem))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let r = DeploySnapshot.readOutcome(), now = Date()
        var entries = [Entry(date: now, snap: r.snapshot, problem: r.problem)]
        // The pause ends on its own: one more entry then, so "paused" does not stay without the app.
        // Another one when the app no longer vouches for the figures: a level from hours ago is no level.
        if let s = r.snapshot {
            let ends = [s.today?.mac?.brakeUntil].compactMap { $0 }.filter { $0 > now } + WidgetRefresh.turningPoints(nextRun: nil, validUntil: s.validUntil, now: now)
            entries += ends.sorted().map { Entry(date: $0, snap: s) }
        }
        // The app reloads this widget after each reading; a reading is only good for a few minutes without it.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

struct MacLoadWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            if let s = entry.snap {
                MacLoadContent(snap: s, mac: s.isStale(at: entry.date) ? nil : s.today?.current(at: entry.date)?.mac,
                               control: s.today?.current(at: entry.date)?.control, fullInDays: s.autopilot?.diskFullInDays,
                               date: entry.date, family: family)
            } else {
                NoSnapshotView(problem: entry.problem)
            }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://disk"))
    }
}

/// Words and colours of the Mac's state, shared by the sizes and VoiceOver.
struct MacLoadText {
    let w: Words
    func fullIn(_ days: Int) -> String { w("full in ", "voll in ") + w.n(days, ("day", "Tag"), ("days", "Tagen")) }
    func level(_ l: String) -> String {
        switch l { case "green": w("Load green", "Last grün"); case "yellow": w("Load yellow", "Last gelb"); default: w("Load red", "Last rot") }
    }
    func number(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1)).locale(w.locale)) }
    /// "21 GB free · 3 GB swap", what is known of it.
    func memory(_ m: DeploySnapshot.Today.Mac?) -> String? {
        // Without the load the free memory is the big number already.
        let parts = [m?.perCore == nil ? nil : m?.freeGB.map { w("\($0) GB free", "\($0) GB frei") }, m?.swapUsedGB.map { w("\($0) GB swap", "\($0) GB Swap") }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    func disk(_ m: DeploySnapshot.Today.Mac?, _ fullInDays: Int?) -> String? {
        m?.diskFreeGB.map { w("\($0) GB disk free", "\($0) GB Platte frei") + (fullInDays.map { " · " + fullIn($0) } ?? "") }
    }
    /// "71 °C · runs hot": the degrees when there is a sensor, the system's word when it is not normal.
    func heat(_ m: DeploySnapshot.Today.Mac?) -> String? {
        let parts = [m?.celsius.map { "\($0) °C" }, m?.thermal.flatMap { t in t == "nominal" ? nil : w("runs \(thermal(t))", "läuft \(thermal(t))") }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    func levelColor(_ l: String?) -> Color {
        switch l { case "green"?: .green; case "yellow"?: .yellow; case "red"?: .red; default: .secondary }
    }
    /// The same for text: a yellow that can be read on a light background.
    func textColor(_ c: Color, _ scheme: ColorScheme) -> Color { c == .yellow ? .readableYellow(scheme) : c }
    func thermal(_ t: String) -> String {
        switch t { case "fair": w("warm", "warm"); case "serious": w("hot", "heiß"); case "critical": w("very hot", "sehr heiß"); default: w("normal", "normal") }
    }
    func thermalColor(_ t: String?) -> Color? {
        switch t { case "fair"?: .yellow; case "serious"?: .orange; case "critical"?: .red; default: nil }
    }
    func brake(_ until: Date?, at date: Date) -> String? {
        guard let until, until > date else { return nil }
        let t = until.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(w.locale))
        return w("Load brake paused until \(t)", "Lastbremse pausiert bis \(t)")
    }
    /// "1 session hangs · 2 ask · 3 wait"; nil when none needs a look or the numbers are unknown.
    func sessions(_ c: DeploySnapshot.Today.Control?) -> String? {
        guard let c else { return nil }
        var parts: [String] = []
        if c.stuck > 0 { parts.append(c.stuck == 1 ? w("1 stuck", "1 hängt") : w("\(c.stuck) stuck", "\(c.stuck) hängen")) }
        if c.asking > 0 { parts.append(w("\(c.asking) asking", "\(c.asking) mit Frage")) }
        if c.waiting > 0 { parts.append(c.waiting == 1 ? w("1 waiting", "1 wartet") : w("\(c.waiting) waiting", "\(c.waiting) warten")) }
        return parts.isEmpty ? nil : w("Sessions: ", "Sitzungen: ") + parts.joined(separator: " · ")
    }
    func spoken(_ m: DeploySnapshot.Today.Mac?, at date: Date) -> String {
        guard let m else { return w("Mac load unknown", "Mac-Last unbekannt") }
        var s = "Mac: " + level(m.level)
        if let l = m.perCore { s += w(", \(number(l)) per core", ", \(number(l)) pro Kern") }
        if let top = m.trend?.compactMap({ $0 }).max() { s += w(", highest in half an hour \(number(top))", ", höchste in einer halben Stunde \(number(top))") }
        if let g = m.freeGB { s += w(", \(g) GB memory free", ", \(g) GB Speicher frei") }
        if let d = m.diskFreeGB { s += w(", \(d) GB disk free", ", \(d) GB Platte frei") }
        if let c = m.celsius { s += w(", \(c) degrees", ", \(c) Grad") }
        if let t = m.thermal, t != "nominal" { s += w(", runs \(thermal(t))", ", läuft \(thermal(t))") }
        if let sw = m.swapUsedGB { s += w(", \(sw) GB swap used", ", \(sw) GB Swap belegt") }
        if let c = m.checks, let cap = m.checksCap { s += w(", \(c) of \(cap) heavy checks", ", \(c) von \(cap) schweren Checks") }
        if let b = brake(m.brakeUntil, at: date) { s += ", " + b }
        return s + "."
    }
}

struct MacLoadContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let snap: DeploySnapshot
    let mac: DeploySnapshot.Today.Mac?
    var control: DeploySnapshot.Today.Control? = nil
    var fullInDays: Int? = nil
    let date: Date
    let family: WidgetFamily
    @Environment(\.words) private var w
    @Environment(\.colorScheme) private var scheme
    /// The big number of the small size grows with Dynamic Type, like the one of the other widgets.
    @ScaledMetric(relativeTo: .largeTitle) private var bigSize: CGFloat = 30
    private var t: MacLoadText { MacLoadText(w: w) }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 3 : 6) {
            HStack(spacing: 4) {
                Image(systemName: "memorychip").accessibilityHidden(true)
                Text("Mac").lineLimit(1)
                if snap.demo { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
                Spacer(minLength: 2)
                // The level as shape, colour and word: none of them alone carries it.
                Image(systemName: MacTrend.symbol(mac?.level)).imageScale(.small).foregroundStyle(t.levelColor(mac?.level)).widgetAccentable()
                Text(mac.map { t.level($0.level) } ?? w("Load unknown", "Last unbekannt"))
                    .foregroundStyle(t.textColor(t.levelColor(mac?.level), scheme)).lineLimit(1).minimumScaleFactor(0.8).widgetAccentable()
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            if mac == nil {
                Spacer(minLength: 0)
                Text(w("Open Deploy Center to read the Mac's load.", "Öffne Deploy Center, um die Last des Macs zu lesen."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else if family == .systemSmall {
                small
            } else {
                medium
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t.spoken(mac, at: date) + (fullInDays.map { " " + t.fullIn($0) + "." } ?? "") + (t.sessions(control).map { " " + $0 + "." } ?? "") + (snap.demo ? w(" Demo data.", " Demodaten.") : ""))
    }

    private func num(_ n: Int?) -> String { n.map(String.init) ?? "–" }

    @ViewBuilder private var small: some View {
        let m = mac
        Spacer(minLength: 0)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            // An app from before the load was handed over: the free memory, as it was.
            Text(m?.perCore.map(t.number) ?? num(m?.freeGB)).font(.system(size: bigSize, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(t.textColor(t.levelColor(m?.level), scheme)).contentTransition(reduceMotion ? .identity : .numericText()).lineLimit(1).minimumScaleFactor(0.6)
            Text(m?.perCore == nil ? w("GB free", "GB frei") : w("load per core", "Last pro Kern")).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        if let v = m?.trend { MacLoadTrend(values: v, color: t.levelColor(m?.level)).frame(height: 14) }
        if let line = t.memory(m) { Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
        if let heat = t.heat(m) {
            // Yellow and orange text in the darker orange of warnText, for contrast; red as it is.
            let c = t.thermalColor(m?.thermal)
            Label(heat, systemImage: "thermometer.medium").font(.caption2.weight(c == nil ? .regular : .semibold))
                .warnText(c == .yellow || c == .orange, otherwise: c ?? .secondary).lineLimit(1)
        }
        if let b = t.brake(m?.brakeUntil, at: date) {
            Label(b, systemImage: "pause.circle.fill").font(.caption2).warnText().lineLimit(2).minimumScaleFactor(0.7)
        } else if let line = (fullInDays ?? 99) < 7 ? t.disk(m, fullInDays) : t.sessions(control) ?? t.disk(m, fullInDays) {
            Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder private var medium: some View {
        let m = mac, heat = t.thermalColor(m?.thermal)
        let hot: [(String, Color?)] = heat == nil ? [] : [(w("Runs ", "Läuft ") + t.thermal(m?.thermal ?? ""), heat)]
        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                TodayTile(title: w("Load", "Last"), icon: "gauge.with.dots.needle.67percent", tint: t.levelColor(m?.level),
                          value: m?.perCore.map(t.number) ?? "–", unit: w("per core", "pro Kern"), parts: [])
                TodayTile(title: w("Memory", "Speicher"), icon: "memorychip", tint: .gray, value: num(m?.freeGB), unit: w("GB free", "GB frei"), parts: [])
                TodayTile(title: w("Swap", "Swap"), icon: "arrow.left.arrow.right", tint: (m?.swapUsedGB ?? 0) >= 3 ? .orange : .gray,
                          value: num(m?.swapUsedGB), unit: w("GB used", "GB belegt"), parts: [])
            }
            GridRow {
                TodayTile(title: w("Heat", "Wärme"), icon: "thermometer.medium", tint: heat ?? .gray, value: num(m?.celsius), unit: "°C", parts: hot)
                TodayTile(title: w("Disk", "Platte"), icon: "internaldrive", tint: .gray,
                          value: num(m?.diskFreeGB), unit: w("GB free", "GB frei"), parts: fullInDays.map { [(t.fullIn($0), $0 < 7 ? Color.orange : nil)] } ?? [])
                TodayTile(title: w("Checks", "Checks"), icon: "hammer", tint: .blue,
                          value: num(m?.checks), unit: m?.checksCap.map { w("of \($0)", "von \($0)") } ?? "", parts: [])
            }
        }
        Spacer(minLength: 0)
        HStack(spacing: 8) {
            if let b = t.brake(m?.brakeUntil, at: date) {
                Label(b, systemImage: "pause.circle.fill").font(.caption2.weight(.semibold)).warnText().lineLimit(1).minimumScaleFactor(0.7)
            } else if let line = t.sessions(control) {
                Label(line, systemImage: "terminal").font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Label(w("Load brake on", "Lastbremse an"), systemImage: "hand.raised.fill").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let v = m?.trend {
                Text(w("30 min", "30 Min.")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                MacLoadTrend(values: v, color: t.levelColor(m?.level)).frame(width: 84, height: 14)
            }
        }
    }
}
#endif

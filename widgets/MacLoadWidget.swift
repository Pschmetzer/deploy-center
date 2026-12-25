// Deploy Center — The "Mac load" widget: the load guard's level (colour, shape and word), load, swap, temperature, free
// memory and disk, the last three hours, the heavy checks and whether the load brake is paused. Mac only. It reads the
// `today.mac` part of the snapshot the app writes; it never stops, starts or pauses anything. A tap opens the app.

#if os(macOS)
import SwiftUI
import WidgetKit

struct MacLoadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DeploySnapshot.macKind, provider: MacLoadProvider()) { MacLoadWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Mac state", "Mac-Zustand"))
            .description(galleryWords("Load, free memory, disk, swap, temperature, the last 3 hours, heavy checks, stuck sessions and the load brake.",
                                      "Last, freier Speicher, Platz, Swap, Temperatur, die letzten 3 Stunden, schwere Checks, hängende Läufe und die Lastbremse."))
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
        if let s = r.snapshot, let end = s.today?.mac?.brakeUntil, end > now { entries.append(Entry(date: end, snap: s)) }
        // Past "valid until" the app has not run: the level of then is not the level of now.
        if let s = r.snapshot, let until = s.validUntil?.addingTimeInterval(1), until > now { entries.append(Entry(date: until, snap: s)) }
        entries.sort { $0.date < $1.date }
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
                let stale = s.isStale(at: entry.date)    // old: nothing of it is said, to VoiceOver either
                let today = stale ? nil : s.today?.current(at: entry.date)
                MacLoadContent(snap: s, mac: today?.mac, control: today?.control, fullInDays: stale ? nil : s.autopilot?.diskFullInDays,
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
    func levelColor(_ l: String?) -> Color {
        switch l { case "green"?: .green; case "yellow"?: .yellow; case "red"?: .red; default: .secondary }
    }
    /// The level as a shape, the same as in the menu bar: circle, triangle, square; a ring when there is none.
    func levelSymbol(_ l: String?) -> String {
        switch l { case "green"?: "circle.fill"; case "yellow"?: "triangle.fill"; case "red"?: "square.fill"; default: "circle" }
    }
    func load(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1)).locale(w.locale)) }
    /// "Load 0.7 · 58 °C · Swap 3 GB"; "–" for what is not known, never 0.
    func figures(_ m: DeploySnapshot.Today.Mac, swap: Bool) -> String {
        var parts = [w("Load ", "Last ") + (m.loadPerCore.map(load) ?? "–"), (m.celsius.map { "\($0)" } ?? "–") + " °C"]
        if swap { parts.append("Swap " + (m.swapUsedGB.map { "\($0) GB" } ?? "–")) }
        return parts.joined(separator: " · ")
    }
    /// "highest load per core in the last 3 hours 1.9"; nil without a history.
    func peak(_ m: DeploySnapshot.Today.Mac) -> String? {
        (m.history ?? []).compactMap(\.load).max().map { w("highest load per core in the last 3 hours ", "höchste Last pro Kern in den letzten 3 Stunden ") + load($0) }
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
        if let l = m.loadPerCore { s += w(", load per core \(load(l))", ", Last pro Kern \(load(l))") }
        if let c = m.celsius { s += w(", CPU \(c) degrees", ", CPU \(c) Grad") }
        if let g = m.freeGB { s += w(", \(g) GB memory free", ", \(g) GB Arbeitsspeicher frei") }
        if let d = m.diskFreeGB { s += w(", \(d) GB disk free", ", \(d) GB Platte frei") }
        if let t = m.thermal, t != "nominal" { s += w(", runs \(thermal(t))", ", läuft \(thermal(t))") }
        if let sw = m.swapUsedGB { s += w(", \(sw) GB swap used", ", \(sw) GB Swap belegt") }
        if let c = m.checks, let cap = m.checksCap { s += w(", \(c) of \(cap) heavy checks", ", \(c) von \(cap) schweren Checks") }
        if let b = brake(m.brakeUntil, at: date) { s += ", " + b }
        if let p = peak(m) { s += ", " + p }
        return s + "."
    }
}

/// Three hours as bars: the height is the highest load of ten minutes, the colour its worst level. Ten minutes without a
/// reading are a gap; a level without a load is a small mark.
struct MacLoadBars: View {
    let steps: [DeploySnapshot.Today.Mac.Step]
    let color: (String?) -> Color
    var body: some View {
        // One load per core is half the height at least, so a quiet Mac draws low bars.
        let top = max(2, steps.compactMap(\.load).max() ?? 0)
        GeometryReader { g in
            HStack(alignment: .bottom, spacing: 1) {
                ForEach(steps.indices, id: \.self) { i in
                    let s = steps[i]
                    RoundedRectangle(cornerRadius: 1)
                        .fill(s.level == nil && s.load == nil ? Color.clear : color(s.level))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(2, g.size.height * CGFloat((s.load ?? 0) / top)))
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
        .accessibilityHidden(true)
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
    @ScaledMetric(relativeTo: .largeTitle) private var bigSize: CGFloat = 36
    private var t: MacLoadText { MacLoadText(w: w) }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 4 : 8) {
            HStack(spacing: 4) {
                Image(systemName: "memorychip").accessibilityHidden(true)
                Text("Mac").lineLimit(1)
                if let m = mac, family != .systemSmall { Text(t.figures(m, swap: false)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
                if snap.demo { Text(w.demoMark).padding(.horizontal, 4).background(.quaternary, in: Capsule()) }
                Spacer(minLength: 2)
                if let m = mac {
                    Image(systemName: t.levelSymbol(m.level)).foregroundStyle(t.levelColor(m.level)).widgetAccentable().accessibilityHidden(true)
                    Text(t.level(m.level)).foregroundStyle(t.textColor(t.levelColor(m.level), scheme)).lineLimit(1).widgetAccentable()
                }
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
            Text(num(m?.freeGB)).font(.system(size: bigSize, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(t.textColor(t.levelColor(m?.level), scheme)).contentTransition(reduceMotion ? .identity : .numericText()).lineLimit(1).minimumScaleFactor(0.6)
            Text(w("GB free", "GB frei")).font(.caption.weight(.medium)).lineLimit(1)
        }
        if let m { Text(t.figures(m, swap: true)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6) }
        if let h = m?.history { MacLoadBars(steps: h, color: t.levelColor).frame(height: 14) }
        // The disk line goes when the Mac is hot and the brake is paused: the small size has no room for all three.
        if let d = m?.diskFreeGB, t.thermalColor(m?.thermal) == nil || t.brake(m?.brakeUntil, at: date) == nil {
            Text(w("\(d) GB disk free", "\(d) GB Platte frei") + (fullInDays.map { " · " + t.fullIn($0) } ?? "")).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        if let th = m?.thermal, let c = t.thermalColor(th) {
            // Yellow and orange text in the darker orange of warnText, for contrast; red as it is.
            Label(w("Runs \(t.thermal(th))", "Läuft \(t.thermal(th))"), systemImage: "thermometer.medium")
                .font(.caption2.weight(.semibold)).warnText(c != .red, otherwise: c).lineLimit(1)
        }
        if let b = t.brake(m?.brakeUntil, at: date) {
            Label(b, systemImage: "pause.circle.fill").font(.caption2).warnText().lineLimit(2).minimumScaleFactor(0.7)
        } else if let line = t.sessions(control) {
            Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder private var medium: some View {
        let m = mac
        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                TodayTile(title: "RAM", icon: "memorychip", tint: t.levelColor(m?.level),
                          value: num(m?.freeGB), unit: w("GB free", "GB frei"), parts: [])
                TodayTile(title: w("Disk", "Platte"), icon: "internaldrive", tint: .gray,
                          value: num(m?.diskFreeGB), unit: w("GB free", "GB frei"), parts: fullInDays.map { [(t.fullIn($0), $0 < 7 ? Color.orange : nil)] } ?? [])
            }
            GridRow {
                TodayTile(title: w("Swap", "Swap"), icon: "arrow.left.arrow.right", tint: (m?.swapUsedGB ?? 0) >= 3 ? .orange : .gray,
                          value: num(m?.swapUsedGB), unit: w("GB used", "GB belegt"),
                          parts: m?.thermal.flatMap { th in t.thermalColor(th).map { [(w("Runs ", "Läuft ") + t.thermal(th), $0)] } } ?? [])
                TodayTile(title: w("Heavy checks", "Schwere Checks"), icon: "gauge.with.dots.needle.67percent", tint: .blue,
                          value: num(m?.checks), unit: m?.checksCap.map { w("of \($0)", "von \($0)") } ?? "", parts: [])
            }
        }
        Spacer(minLength: 0)
        if let line = t.sessions(control) {
            Label(line, systemImage: "terminal").font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        HStack(alignment: .bottom, spacing: 8) {
            if let b = t.brake(m?.brakeUntil, at: date) {
                Label(b, systemImage: "pause.circle.fill").font(.caption2.weight(.semibold)).warnText().lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Label(w("Load brake on", "Lastbremse an"), systemImage: "hand.raised.fill").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let h = m?.history { MacLoadBars(steps: h, color: t.levelColor).frame(width: 110, height: 14) }
        }
    }
}
#endif

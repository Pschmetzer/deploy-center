// Deploy Center — The control room at the top of the main window: four tiles for the loop See, Steer, Collect,
// Ship, and below them what waits on you. It shows the same "Today" summary the widget reads (Today.swift), so
// nothing new is polled or started here. Read-only; a tile only opens a window. Concept: docs/KONZEPT-LEITSTAND.md.

import SwiftUI

struct ControlRoom: View {
    @ObservedObject var store: Store
    let changedProjects: Int
    /// Opens the build log of a failed row (the sheet belongs to the main window).
    var openLog: ((Item) -> Void)? = nil
    /// Narrows the main window's list to the failed builds.
    var showFailed: (() -> Void)? = nil
    @ObservedObject private var desktop = DesktopSessionsMonitor.shared
    @ObservedObject private var cloud = SessionsWatch.shared
    @ObservedObject private var prs = PRsWatch.shared
    @ObservedObject private var perf = PerfMonitor.shared
    @AppStorage("controlRoomOpen") private var open = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let today = store.makeToday(failed: MenuBarSummary.failed(store.allItems, hidden: { store.isHidden($0) }).map(ControlRoomText.project))
        VStack(alignment: .leading, spacing: 8) {
            Button { withCalmAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2.fill").foregroundStyle(.tint).accessibilityHidden(true)
                    Text(L("Control room", "Leitstand")).font(.callout.weight(.semibold))
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(L("Shows or hides the control room", "Zeigt oder verbirgt den Leitstand"))
            .accessibilityValue(open ? L("shown", "eingeblendet") : L("hidden", "ausgeblendet"))
            breakdown(today.counts)
            if open {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 8) { tiles(today) }
                    // Two by two, not four full-width rows: the project list below keeps its room.
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) { tiles(today) }
                }
                if !today.attention.isEmpty { inbox(today) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// What needs a look, one button per kind, each leading to where those are.
    @ViewBuilder private func breakdown(_ counts: DeploySnapshot.Today.Counts?) -> some View {
        let parts = counts.map(ControlRoomText.parts) ?? []
        if !parts.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 2) {
                ForEach(parts) { p in
                    Button {
                        if let window = ControlRoomText.window(p.kind) { openWindow(id: window) } else { showFailed?() }
                    } label: { Text(p.text).font(.callout).lineLimit(1) }
                        .buttonStyle(.link).foregroundStyle(Color.warningText)
                }
            }
        }
    }

    @ViewBuilder private func tiles(_ t: DeploySnapshot.Today) -> some View {
        let s = ControlRoomText.see(t), c = ControlRoomText.collect(t)
        let st = ControlRoomText.steer(t, cause: perf.status.flatMap { PerfPillText.cause($0, perf.level) ?? $0.reasons.first })
        let sh = ControlRoomText.ship(changed: changedProjects, deploys: t.deploys)
        tile(L("See", "Sehen"), "eye", s, opens: L("Open the Claude Code sessions", "Claude-Code-Sitzungen öffnen")) { openWindow(id: "control") }
        tile(L("Steer", "Steuern"), "slider.horizontal.3", st, opens: L("Open the performance of this Mac", "Leistung dieses Macs öffnen")) { openWindow(id: "performance") }
        tile(L("Collect", "Einsammeln"), "arrow.triangle.merge", c, opens: L("Open Speed Mode Live", "Speed-Modus live öffnen")) { openWindow(id: "speed") }
        tile(L("Ship", "Ausliefern"), "paperplane", sh)
    }

    private func tile(_ title: String, _ symbol: String, _ t: ControlRoomText.Tile,
                      opens: String = "", action: (() -> Void)? = nil) -> some View {
        let body = VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            alertable(t.value, t.alert == .value, .primary).font(.title3.weight(.semibold))
            alertable(t.detail, t.alert == .detail, .secondary).font(.caption).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        .accessibilityElement(children: .combine)
        return Group {
            if let action {
                Button(action: action) { body }.buttonStyle(.plain).help(opens).accessibilityHint(opens)
            } else {
                body
            }
        }
    }

    /// A line that needs a look carries a sign too, not only the color.
    private func alertable(_ s: String, _ alert: Bool, _ style: HierarchicalShapeStyle) -> some View {
        (alert ? Text(Image(systemName: "exclamationmark.triangle.fill")).accessibilityLabel(L("Needs a look:", "Braucht einen Blick:")) + Text(" " + s) : Text(s))
            .foregroundStyle(alert ? AnyShapeStyle(Color.warningText) : AnyShapeStyle(style))
    }

    private func inbox(_ t: DeploySnapshot.Today) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("Needs a look", "Braucht einen Blick")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            let shown = t.attention.prefix(ControlRoomText.rows)
            // Every row is a way to what it names; nothing is started by it.
            ForEach(shown) { i in
                if let run = opener(i.ref) {
                    entry(i, help: L("Open the session", "Sitzung öffnen"), action: run)
                } else if i.kind == .failed, let p = ControlRoomText.failedItem(i, in: store.allItems) {
                    entry(i, help: L("Open the build log", "Build-Log öffnen")) { if let openLog { openLog(p) } else { store.pendingLog = Store.key(p) } }
                } else if let window = ControlRoomText.window(i.kind) {
                    entry(i, help: L("Show more about it", "Mehr dazu zeigen")) { openWindow(id: window) }
                } else {
                    row(i)
                }
            }
            if let more = ControlRoomText.more(t) {
                Button(more) { openWindow(id: "control") }.buttonStyle(.link).font(.caption)
            }
        }
    }

    /// A row that leads somewhere: a button with a sign that says so.
    private func entry(_ i: DeploySnapshot.Today.Item, help: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                row(i)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityHint(help)
    }

    private func row(_ i: DeploySnapshot.Today.Item) -> some View {
        HStack(spacing: 6) {
            Image(systemName: ControlRoomText.symbol(i.kind)).foregroundStyle(ControlRoomText.urgent(i.kind) ? .red : .orange)
                .frame(width: 16).accessibilityHidden(true)
            Text(i.title).font(.callout).lineLimit(1)
            Text(i.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// How to open the session behind a row; nil for a row that is no session.
    private func opener(_ ref: String?) -> (@MainActor () -> Void)? {
        guard let ref else { return nil }
        for a in desktop.snapshot?.accounts ?? [] {
            if let s = a.sessions.first(where: { $0.id == ref }) { return { DesktopSessionsText.open(s, in: a) } }
        }
        guard let r = cloud.report?.sessions.first(where: { $0.id == ref }),
              let u = (r.session ?? r.url).flatMap(URL.init(string:)) else { return nil }
        return { SafeLink.open(u) }
    }
}

/// The tiles' figures, apart from the view so tests can check them.
enum ControlRoomText {
    /// `alert`: the line that needs a look; only that one is orange, so "117 merged" is not when one pull request conflicts.
    struct Tile: Equatable { let value: String; let detail: String; let alert: Line? }
    enum Line { case value, detail }
    /// Rows of the list in the main window; the rest is in the control window.
    static let rows = 3

    static func project(_ i: Item) -> DeploySnapshot.Project {
        DeploySnapshot.Project(name: Demo.mask(i.name), platform: i.platform.rawValue, status: .failed,
                               commits: i.pendingCommits ?? 0, prs: i.pendingPRs ?? 0, since: i.lastAt, message: nil)
    }

    /// One number of the heading; `kind` says where it leads (`window`).
    struct Part: Equatable, Identifiable {
        let id: String
        let kind: DeploySnapshot.Today.Item.Kind
        let text: String
    }

    /// The heading's numbers, only those above zero.
    static func parts(_ c: DeploySnapshot.Today.Counts) -> [Part] {
        var out: [Part] = []
        func add(_ id: String, _ kind: DeploySnapshot.Today.Item.Kind, _ n: Int, _ one: String, _ many: String) {
            if n > 0 { out.append(Part(id: id, kind: kind, text: n == 1 ? one : many)) }
        }
        add("failed", .failed, c.failed, L("1 build failed", "1 Build rot"), L("\(c.failed) builds failed", "\(c.failed) Builds rot"))
        add("mac", .mac, c.mac, L("Mac is overloaded", "Mac ist überlastet"), L("Mac is overloaded", "Mac ist überlastet"))
        add("conflicts", .conflict, c.conflicts, L("1 conflict", "1 Konflikt"), L("\(c.conflicts) conflicts", "\(c.conflicts) Konflikte"))
        add("waiting", .waiting, c.waiting, L("1 session waits on you", "1 Sitzung wartet auf dich"), L("\(c.waiting) sessions wait on you", "\(c.waiting) Sitzungen warten auf dich"))
        add("stopped", .stopped, c.stopped, L("1 session stopped", "1 Sitzung steht"), L("\(c.stopped) sessions stopped", "\(c.stopped) Sitzungen stehen"))
        add("old", .stopped, c.old, L("1 stopped over 7 days", "1 steht seit über 7 Tagen"), L("\(c.old) stopped over 7 days", "\(c.old) stehen seit über 7 Tagen"))
        return out
    }

    /// Under the list: what is not shown, and how many of the stopped sessions are among it. nil when all is shown.
    static func more(_ t: DeploySnapshot.Today) -> String? {
        let shown = t.attention.prefix(rows)
        let rest = t.attentionTotal - shown.count
        guard rest > 0 else { return nil }
        let stopped = (t.sessions?.stopped ?? 0) - shown.filter { $0.kind == .stopped }.count
        return L("and \(rest) more", "und \(rest) weitere") + (stopped > 0 ? L(" · +\(stopped) stopped", " · +\(stopped) stehen geblieben") : "")
    }

    static func see(_ t: DeploySnapshot.Today) -> Tile {
        // Without `running` only the cloud part is known: "0 sessions running" would be a guess.
        guard let s = t.sessions, s.running != nil || (s.cloudWaiting ?? 0) + (s.cloudOpen ?? 0) > 0 else { return Tile(value: "–", detail: L("No sessions read yet", "Noch keine Sitzungen gelesen"), alert: nil) }
        let waiting = (s.waiting ?? 0) + (s.cloudWaiting ?? 0)
        // Only sessions that run count; open cloud PRs are young pull requests and pushed branches, named in the detail.
        let running = s.running ?? 0
        let prs = s.cloudOpen ?? 0
        var detail = waiting > 0 ? L("\(waiting) waiting on you", waiting == 1 ? "1 wartet auf dich" : "\(waiting) warten auf dich") : L("none waiting on you", "keine wartet auf dich")
        if prs > 0 { detail += " · " + (prs == 1 ? L("1 cloud PR open", "1 Cloud-PR offen") : L("\(prs) cloud PRs open", "\(prs) Cloud-PRs offen")) }
        return Tile(value: s.running == nil ? "–" : running == 1 ? L("1 session running", "1 Sitzung läuft") : L("\(running) sessions running", "\(running) Sitzungen laufen"),
                    detail: detail, alert: waiting > 0 ? .detail : nil)
    }

    /// `cause`: what weighs most on a busy Mac (PerfPillText.cause), else the guard's own reason; both say more than the free memory.
    static func steer(_ t: DeploySnapshot.Today, cause: String? = nil) -> Tile {
        guard let m = t.mac else { return Tile(value: "–", detail: L("Mac load not known", "Mac-Last unbekannt"), alert: nil) }
        let value: String
        switch m.level {
        case "red": value = L("Mac full", "Mac voll")
        case "yellow": value = L("Mac busy", "Mac ausgelastet")
        default: value = L("Mac has room", "Mac hat Platz")
        }
        let free = m.freeGB.map { L("\($0) GB memory free", "\($0) GB Speicher frei") } ?? ""
        return Tile(value: value, detail: (m.level == "green" ? nil : cause) ?? free, alert: m.level != "green" ? .value : nil)
    }

    static func collect(_ t: DeploySnapshot.Today) -> Tile {
        guard let p = t.prs else { return Tile(value: "–", detail: L("PR upkeep is off", "PR-Pflege ist aus"), alert: nil) }
        return Tile(value: L("\(p.mergedToday) merged today", "\(p.mergedToday) heute gemergt"),
                    // Every repo the PR upkeep merges, cloud sessions too: more than the pull requests "Done today" names.
                    detail: L("in all repos", "in allen Repos") + " · "
                        + (p.conflicts > 0 ? L("\(p.conflicts) with a conflict", "\(p.conflicts) mit Konflikt") : L("no conflicts", "keine Konflikte")),
                    alert: p.conflicts > 0 ? .detail : nil)
    }

    static func ship(changed: Int, deploys: DeploySnapshot.Today.Deploys?) -> Tile {
        let live = deploys?.live ?? 0, failed = deploys?.failed ?? 0
        // The tab below may show one host only; this counts them all.
        let today = failed > 0 ? L("\(failed) failed today", "\(failed) heute fehlgeschlagen") : L("\(live) live today", "\(live) heute live")
        return Tile(value: L("\(changed) waiting", changed == 1 ? "1 wartet" : "\(changed) warten"), detail: L("on all hosts", "auf allen Hostern") + " · " + today, alert: failed > 0 ? .detail : nil)
    }

    static func symbol(_ k: DeploySnapshot.Today.Item.Kind) -> String {
        switch k {
        case .failed: return "xmark.octagon.fill"
        case .conflict: return "arrow.triangle.merge"
        case .waiting: return "hand.raised.fill"
        case .stopped: return "pause.circle.fill"
        case .stuck: return "hourglass"
        case .mac: return "gauge.with.dots.needle.100percent"
        }
    }

    /// The window for a row without a session of its own to open (demo mode, a session gone since); nil for a failed
    /// build, which opens its log.
    static func window(_ k: DeploySnapshot.Today.Item.Kind) -> String? {
        switch k {
        case .conflict: return "speed"
        case .mac: return "performance"
        case .waiting, .stopped, .stuck: return "hub"
        case .failed: return nil
        }
    }

    /// The project behind a failed-build row: the same shown name on the same host.
    static func failedItem(_ row: DeploySnapshot.Today.Item, in items: [Item]) -> Item? {
        items.first { Demo.mask($0.name) == row.title && $0.platform.rawValue == row.detail }
    }

    static func urgent(_ k: DeploySnapshot.Today.Item.Kind) -> Bool { k == .failed || k == .mac }
}

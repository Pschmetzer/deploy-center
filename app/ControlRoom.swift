// Deploy Center — The control room at the top of the main window: four tiles for the loop See, Steer, Collect,
// Ship, and below them what waits on you. It shows the same "Today" summary the widget reads (Today.swift), so
// nothing new is polled or started here. Read-only; a tile only opens a window. Concept: docs/KONZEPT-LEITSTAND.md.

import SwiftUI

struct ControlRoom: View {
    @ObservedObject var store: Store
    let changedProjects: Int
    @ObservedObject private var desktop = DesktopSessionsMonitor.shared
    @ObservedObject private var cloud = SessionsWatch.shared
    @ObservedObject private var prs = PRsWatch.shared
    @ObservedObject private var perf = PerfMonitor.shared
    @AppStorage("controlRoomOpen") private var open = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let today = store.makeToday(failed: store.allItems.filter { $0.deployable && $0.failed && !$0.building }.map(ControlRoomText.project))
        VStack(alignment: .leading, spacing: 8) {
            Button { withCalmAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2.fill").foregroundStyle(.tint).accessibilityHidden(true)
                    Text(L("Control room", "Leitstand")).font(.callout.weight(.semibold))
                    if today.attentionTotal > 0 {
                        Text("· " + ControlRoomText.waiting(today.attentionTotal)).font(.callout).foregroundStyle(.orange)
                    }
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(L("Shows or hides the control room", "Zeigt oder verbirgt den Leitstand"))
            if open {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 8) { tiles(today) }
                    VStack(spacing: 8) { tiles(today) }
                }
                if !today.attention.isEmpty { inbox(today) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private func tiles(_ t: DeploySnapshot.Today) -> some View {
        let s = ControlRoomText.see(t), st = ControlRoomText.steer(t), c = ControlRoomText.collect(t)
        let sh = ControlRoomText.ship(changed: changedProjects, deploys: t.deploys)
        tile(L("See", "Sehen"), "eye", s.value, s.detail, s.alert) { openWindow(id: "control") }
        tile(L("Steer", "Steuern"), "slider.horizontal.3", st.value, st.detail, st.alert, action: nil)
        tile(L("Collect", "Einsammeln"), "arrow.triangle.merge", c.value, c.detail, c.alert) { openWindow(id: "speed") }
        tile(L("Ship", "Ausliefern"), "paperplane", sh.value, sh.detail, sh.alert, action: nil)
    }

    private func tile(_ title: String, _ symbol: String, _ value: String, _ detail: String, _ alert: Bool,
                      action: (() -> Void)?) -> some View {
        let body = VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).foregroundStyle(alert ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        .accessibilityElement(children: .combine)
        return Group {
            if let action {
                Button(action: action) { body }.buttonStyle(.plain).help(L("Open", "Öffnen"))
            } else {
                body
            }
        }
    }

    private func inbox(_ t: DeploySnapshot.Today) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("Waiting on you", "Wartet auf dich")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(t.attention) { i in
                HStack(spacing: 6) {
                    Image(systemName: ControlRoomText.symbol(i.kind)).foregroundStyle(ControlRoomText.urgent(i.kind) ? .red : .orange)
                        .frame(width: 16).accessibilityHidden(true)
                    Text(i.title).font(.callout).lineLimit(1)
                    Text(i.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                }
                .accessibilityElement(children: .combine)
            }
            if t.attentionTotal > t.attention.count {
                Text(L("and \(t.attentionTotal - t.attention.count) more", "und \(t.attentionTotal - t.attention.count) weitere"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The tiles' figures, apart from the view so tests can check them.
enum ControlRoomText {
    struct Tile: Equatable { let value: String; let detail: String; let alert: Bool }

    static func project(_ i: Item) -> DeploySnapshot.Project {
        DeploySnapshot.Project(name: Demo.mask(i.name), platform: i.platform.rawValue, status: .failed,
                               commits: i.pendingCommits ?? 0, prs: i.pendingPRs ?? 0, since: i.lastAt, message: nil)
    }

    static func waiting(_ n: Int) -> String { L("\(n) waiting on you", "\(n) warten auf dich") }

    static func see(_ t: DeploySnapshot.Today) -> Tile {
        guard let s = t.sessions else { return Tile(value: "–", detail: L("No sessions read yet", "Noch keine Sitzungen gelesen"), alert: false) }
        let waiting = (s.waiting ?? 0) + (s.cloudWaiting ?? 0)
        // Only sessions that run count; open cloud PRs are young pull requests and pushed branches, named in the detail.
        let running = s.running ?? 0
        let prs = s.cloudOpen ?? 0
        var detail = waiting > 0 ? L("\(waiting) waiting on you", "\(waiting) warten auf dich") : L("none waiting on you", "keine wartet auf dich")
        if prs > 0 { detail += " · " + (prs == 1 ? L("1 cloud PR open", "1 Cloud-PR offen") : L("\(prs) cloud PRs open", "\(prs) Cloud-PRs offen")) }
        return Tile(value: running == 1 ? L("1 session running", "1 Sitzung läuft") : L("\(running) sessions running", "\(running) Sitzungen laufen"),
                    detail: detail, alert: waiting > 0)
    }

    static func steer(_ t: DeploySnapshot.Today) -> Tile {
        guard let m = t.mac else { return Tile(value: "–", detail: L("Mac load not known", "Mac-Last unbekannt"), alert: false) }
        let value: String
        switch m.level {
        case "red": value = L("Mac full", "Mac voll")
        case "yellow": value = L("Mac busy", "Mac ausgelastet")
        default: value = L("Mac has room", "Mac hat Platz")
        }
        return Tile(value: value, detail: m.freeGB.map { L("\($0) GB memory free", "\($0) GB Speicher frei") } ?? "", alert: m.level != "green")
    }

    static func collect(_ t: DeploySnapshot.Today) -> Tile {
        guard let p = t.prs else { return Tile(value: "–", detail: L("PR upkeep is off", "PR-Pflege ist aus"), alert: false) }
        return Tile(value: L("\(p.mergedToday) merged today", "\(p.mergedToday) heute gemergt"),
                    detail: p.conflicts > 0 ? L("\(p.conflicts) with a conflict", "\(p.conflicts) mit Konflikt") : L("no conflicts", "keine Konflikte"),
                    alert: p.conflicts > 0)
    }

    static func ship(changed: Int, deploys: DeploySnapshot.Today.Deploys?) -> Tile {
        let live = deploys?.live ?? 0, failed = deploys?.failed ?? 0
        let detail = failed > 0 ? L("\(failed) failed today", "\(failed) heute fehlgeschlagen") : L("\(live) live today", "\(live) heute live")
        return Tile(value: L("\(changed) waiting", "\(changed) warten"), detail: detail, alert: failed > 0)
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

    static func urgent(_ k: DeploySnapshot.Today.Item.Kind) -> Bool { k == .failed || k == .mac }
}

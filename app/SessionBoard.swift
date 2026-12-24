// Deploy Center — the sessions window as a board: needs you, working, ready to review, done today. A second view of
// what the list and `deploys desktop-sessions` already read; a card does nothing the list or Claude do not do.

import SwiftUI

enum BoardColumn: Int, CaseIterable { case needsYou, working, review, done }

/// How a source of the board stands: only `ok` allows a count.
enum BoardSource { case ok, loading, off, unreadable }

struct BoardCard: Identifiable, Equatable {
    /// `list`: the session's row in the list; `claude`: "Open in Claude"; `nothing`: an ended one, as in the list.
    enum Click: Equatable { case list(String), claude(String), nothing }
    let id: String
    let title: String
    let project: String
    /// The pull requests with their state, else the branch.
    let code: String
    let note: String
    let ageS: Int?
    let click: Click
}

enum SessionBoard {
    /// Each session once, in the first column that fits. A desktop session and the CLI session behind it are one card.
    /// `other` counts the sessions that fit no column.
    static func sort(control: [ControlSession], desktop: [DesktopSessionsSnapshot.Session], facts: [String: SessionFacts] = [:],
                     labels: [String: String] = [:], now: Date, calendar: Calendar = .current) -> (columns: [BoardColumn: [BoardCard]], other: Int) {
        var columns: [BoardColumn: [BoardCard]] = [:], other = 0
        var left: [String: ControlSession] = [:]
        for s in control where s.state != "gone" { left[s.session] = s }
        func today(_ at: Double?) -> Bool { at.map { calendar.isDate(Date(timeIntervalSince1970: $0), inSameDayAs: now) } ?? false }
        func add(_ d: DesktopSessionsSnapshot.Session?, _ c: ControlSession?) {
            let live = c.map(\.live) ?? false
            let asking = c.flatMap(SessionControlText.askingHint)
            let needs = live && (c?.stuck == true || c?.state == "waiting" || asking != nil)
            let column: BoardColumn
            if needs || ["waiting", "stopped", "blocked"].contains(d?.state ?? "") { column = .needsYou }
            else if live || d?.state == "running" { column = .working }
            else if d?.prs.contains(where: { $0.state == "OPEN" }) == true { column = .review }
            else if d.map({ $0.state == "done" && today($0.lastActivity) }) ?? (c?.state == "ended" && today(c?.lastAt)) { column = .done }
            else { other += 1; return }

            let label = c.flatMap { SessionControlText.label($0, labels: labels, demo: Demo.on) }
            let title = d.map(DesktopSessionsText.name) ?? label ?? Demo.mask(c?.folder ?? "")
            let folder = c?.cwd ?? d?.cwd ?? d?.folder ?? ""
            var code = d.map { $0.prs.map { "#\($0.number.map(String.init) ?? "?") \(prState($0.state))" }.joined(separator: ", ") } ?? ""
            if code.isEmpty, let b = c.flatMap({ facts[$0.session]?.branch }) ?? d?.branch, !b.isEmpty {
                code = Demo.on ? Demo.mask(b) : SessionGit.branchText(b)
            }
            // The text of the source that put it in this column.
            let note: String
            if let c, live, needs || column == .working {
                note = asking ?? (c.stuck ? c.reason.map(SessionControlText.reasonText) : nil) ?? SessionControlText.state(c)
            } else {
                switch d?.state {
                case "stopped"?: note = L("stopped: ", "stehen geblieben: ") + (d.map(DesktopSessionsText.reason) ?? "")
                case "waiting"?: note = L("waiting on you", "wartet auf dich")
                case "blocked"?: note = L("blocked", "blockiert")
                case "running"?: note = L("working", "arbeitet")
                case "done"?: note = L("done", "fertig")
                case nil: note = L("ended", "beendet")
                default: note = column == .review ? L("pull request open", "Pull Request offen") : ""
                }
            }
            let at = c?.lastAt ?? d?.lastActivity
            let age = at.map { max(0, Int(now.timeIntervalSince1970 - $0)) } ?? d?.idleHours.map { $0 * 3600 }
            let click: BoardCard.Click = live ? .list(c!.session) : d.map { BoardCard.Click.claude($0.id) } ?? .nothing
            columns[column, default: []].append(BoardCard(id: d?.id ?? c?.session ?? "", title: title, project: Demo.mask(DesktopSessionsText.project(folder)),
                                                          code: code, note: note, ageS: age, click: click))
        }
        for d in desktop {
            let mine = (d.cli ?? []).compactMap { left.removeValue(forKey: $0) }
            add(d, mine.first(where: \.live) ?? mine.first)
        }
        for s in control where left[s.session] != nil { add(nil, s) }
        for k in columns.keys {
            columns[k]?.sort { ($0.ageS ?? .max, $0.title, $0.id) < ($1.ageS ?? .max, $1.title, $1.id) }
        }
        return (columns, other)
    }

    static func prState(_ s: String) -> String {
        switch s {
        case "OPEN": return L("open", "offen")
        case "MERGED": return L("merged", "gemergt")
        case "CLOSED": return L("closed", "geschlossen")
        default: return s.lowercased()
        }
    }

    /// The sources a column is filled from: only the desktop sessions know pull requests.
    static func state(_ column: BoardColumn, control: BoardSource, desktop: BoardSource) -> BoardSource {
        let used = column == .review ? [desktop] : [control, desktop]
        return used.contains(.unreadable) ? .unreadable : used.contains(.off) ? .off : used.contains(.loading) ? .loading : .ok
    }

    /// The number in a column's head; never "0" while a source of it is not read.
    static func count(_ n: Int, _ state: BoardSource) -> String {
        if state == .ok { return String(n) }
        return n > 0 ? "\(n)+" : (state == .loading ? "…" : "?")
    }

    static func emptyText(_ column: BoardColumn, _ state: BoardSource) -> String {
        switch state {
        case .loading: return L("Reading …", "Wird gelesen …")
        case .off, .unreadable: return L("Not known.", "Nicht bekannt.")
        case .ok: break
        }
        switch column {
        case .needsYou: return L("Nothing needs you.", "Nichts braucht dich.")
        case .working: return L("No session works.", "Keine Sitzung arbeitet.")
        case .review: return L("Nothing to review.", "Nichts zu prüfen.")
        case .done: return L("Nothing done today.", "Heute nichts fertig.")
        }
    }

    static func title(_ column: BoardColumn) -> String {
        switch column {
        case .needsYou: return L("Needs you", "Braucht dich")
        case .working: return L("Working", "Arbeitet")
        case .review: return L("Ready to review", "Bereit zur Prüfung")
        case .done: return L("Done today", "Heute fertig")
        }
    }
}

struct SessionViewSwitch: View {
    @Binding var mode: String
    var body: some View {
        Picker(L("View", "Ansicht"), selection: $mode) {
            Text(L("List", "Liste")).tag("list")
            Text(L("Board", "Tafel")).tag("board")
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityLabel(L("View", "Ansicht"))
    }
}

struct SessionBoardView: View {
    @ObservedObject var store: SessionControlStore
    @ObservedObject private var desktop = DesktopSessionsMonitor.shared
    /// Switches to the list, where the marked row is scrolled to.
    let showList: () -> Void

    private var controlSource: BoardSource { store.failed != nil ? .unreadable : store.loaded ? .ok : .loading }
    private var desktopSource: BoardSource {
        if !(UserDefaults.standard.object(forKey: LocalSessionsMonitor.key) as? Bool ?? true) { return .off }
        if desktop.snapshot != nil { return .ok }
        return desktop.lastFailed || desktop.lostSince != nil ? .unreadable : .loading
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let board = SessionBoard.sort(control: store.failed == nil ? store.sessions : [],
                                          desktop: desktopSource == .off ? [] : desktop.snapshot?.accounts.flatMap(\.sessions) ?? [],
                                          facts: store.facts, labels: store.labels, now: ctx.date)
            VStack(alignment: .leading, spacing: 8) {
                if let e = store.failed {
                    warning(L("The sessions on this Mac could not be read: ", "Die Sitzungen dieses Macs ließen sich nicht lesen: ") + Demo.mask(e))
                }
                if desktopSource == .unreadable {
                    warning(L("The sessions of the Claude app could not be read.", "Die Sitzungen der Claude-App ließen sich nicht lesen."))
                }
                if desktopSource == .off {
                    warning(L("The Claude app's sessions are not read: the Claude Code line is switched off.",
                              "Die Sitzungen der Claude-App werden nicht gelesen: Die Claude-Code-Zeile ist ausgeschaltet."))
                }
                GeometryReader { geo in
                    let width = max(220, (geo.size.width - 24) / 4)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(BoardColumn.allCases, id: \.self) { c in
                                column(c, board.columns[c] ?? []).frame(width: width, height: geo.size.height, alignment: .top)
                            }
                        }
                    }
                }
                if board.other > 0 {
                    Text(board.other == 1 ? L("1 more session fits no column.", "1 weitere Sitzung passt in keine Spalte.")
                         : L("\(board.other) more sessions fit no column.", "\(board.other) weitere Sitzungen passen in keine Spalte."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task { await desktop.refresh() }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).lineLimit(3).textSelection(.enabled)
    }

    private func column(_ c: BoardColumn, _ cards: [BoardCard]) -> some View {
        let state = SessionBoard.state(c, control: controlSource, desktop: desktopSource)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(SessionBoard.title(c)).font(.headline)
                Spacer()
                Text(SessionBoard.count(cards.count, state)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 6) {
                    if cards.isEmpty {
                        Text(SessionBoard.emptyText(c, state)).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(cards) { card($0) }
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SessionBoard.title(c))
    }

    @ViewBuilder private func card(_ card: BoardCard) -> some View {
        let face = VStack(alignment: .leading, spacing: 2) {
            Text(card.title).font(.callout.weight(.medium)).lineLimit(2)
            Text(card.project).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if !card.code.isEmpty { Label(card.code, systemImage: "arrow.triangle.branch").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Text([card.note, card.ageS.map(SessionControlText.span) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
        .contentShape(Rectangle())
        if card.click == .nothing {
            face.accessibilityElement(children: .combine)
        } else {
            Button { open(card.click) } label: { face }.buttonStyle(.plain)
        }
    }

    private func open(_ click: BoardCard.Click) {
        switch click {
        case .list(let id): store.marked = id; showList()
        case .claude(let id):
            for a in desktop.snapshot?.accounts ?? [] {
                if let s = a.sessions.first(where: { $0.id == id }) { DesktopSessionsText.open(s, in: a); return }
            }
        case .nothing: break
        }
    }
}

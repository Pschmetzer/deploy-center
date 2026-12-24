// Deploy Center — "Done today": a bar at the top of the main window with the Claude desktop sessions that finished today
// (since local midnight, archived ones included) and what each did: time, title, project, the Claude app's own one-line
// summary and the pull requests. From `deploys desktop-sessions today --json` (lib/desktopsessions.sh). Read-only.
// Cloud sessions keep no file on this Mac; their work shows as merged pull requests (Shipped.swift).

import AppKit
import SwiftUI

struct DoneTodaySnapshot: Decodable, Equatable {
    struct PR: Decodable, Equatable, Hashable { let state: String; let number: Int?; let repo: String?; let url: String? }
    struct Session: Decodable, Equatable, Identifiable {
        let id: String
        let time: Int
        let title: String
        let folder: String
        let summary: String
        let archived: Bool
        let prs: [PR]
        let openUrl: String
        /// The id of the Claude account the session belongs to.
        let account: String?
    }
    let since: Int
    let count: Int
    let sessions: [Session]
    /// Each merged pull request once: two sessions can name the same one.
    var merged: Int {
        Set(sessions.flatMap(\.prs).filter { $0.state == "MERGED" }.map { $0.url ?? "\($0.repo ?? "")#\($0.number ?? 0)" }).count
    }
}

@MainActor final class DoneTodayMonitor: ObservableObject {
    static let shared = DoneTodayMonitor()
    @Published private(set) var snapshot: DoneTodaySnapshot?
    private var task: Task<Void, Never>?

    /// Every five minutes (longer per PollPace), and right after the Mac wakes.
    func start() {
        guard task == nil else { return }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let f = await MainActor.run { PollPace.now }
                try? await Task.sleep(nanoseconds: 300_000_000_000 * UInt64(f))
            }
        }
    }

    func refresh() async {
        guard UserDefaults.standard.object(forKey: LocalSessionsMonitor.key) as? Bool ?? true else { return }
        if let s = try? await Tool.json(["desktop-sessions", "today", "--json"], as: DoneTodaySnapshot.self, timeout: 60), s != snapshot {
            snapshot = s
        }
    }
}

enum DoneTodayText {
    static func header(_ n: Int) -> String {
        L("Done today: \(n) Claude \(n == 1 ? "session" : "sessions")", "Heute erledigt: \(n) Claude-\(n == 1 ? "Sitzung" : "Sitzungen")")
    }
    /// After midnight the list of yesterday is not "today", also when reading a new one fails.
    static func isToday(_ s: DoneTodaySnapshot, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        calendar.isDate(Date(timeIntervalSince1970: TimeInterval(s.since)), inSameDayAs: now)
    }
    static func merged(_ n: Int) -> String { L("\(n) \(n == 1 ? "PR" : "PRs") merged", "\(n) \(n == 1 ? "PR" : "PRs") gemergt") }
    /// The pull requests of the listed sessions, not all that were merged today.
    static func fromThese(_ n: Int) -> String { L("\(merged(n)) from them", "\(merged(n)) daraus") }
    static func time(_ t: Int) -> String { uiTime(Date(timeIntervalSince1970: TimeInterval(t))) }
    static func prs(_ p: [DoneTodaySnapshot.PR]) -> String { p.compactMap { $0.number.map { "#\($0)" } }.joined(separator: " ") }
}

/// The bar under the window's header: shown while something finished today, open by default, the newest three rows
/// with "Show all" for the rest.
struct DoneTodayBar: View {
    @ObservedObject var mon = DoneTodayMonitor.shared
    @AppStorage(LocalSessionsMonitor.key) private var on = true
    @AppStorage("doneTodayOpen") private var open = true
    @State private var all = false
    private let short = 3

    var body: some View {
        Group { bar }.alwaysThere().task { mon.start() }
    }

    @ViewBuilder private var bar: some View {
        if on, let s = mon.snapshot, s.count > 0, DoneTodayText.isToday(s) {
            VStack(alignment: .leading, spacing: 4) {
                Button { withCalmAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.good).accessibilityHidden(true)
                        Text(DoneTodayText.header(s.count)).font(.callout.weight(.semibold))
                        if s.merged > 0 { Text("· " + DoneTodayText.fromThese(s.merged)).font(.callout).foregroundStyle(.secondary) }
                        Spacer()
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(L("Shows or hides the list", "Zeigt oder verbirgt die Liste"))
                .accessibilityValue(open ? L("shown", "eingeblendet") : L("hidden", "ausgeblendet"))
                if open {
                    if all {
                        ScrollView { rows(s.sessions) }.frame(maxHeight: 260)
                    } else {
                        rows(Array(s.sessions.prefix(short)))
                    }
                    if s.sessions.count > short {
                        Button(all ? L("Show fewer", "Weniger zeigen") : L("Show all \(s.sessions.count)", "Alle \(s.sessions.count) zeigen")) { all.toggle() }
                            .buttonStyle(.link).font(.caption)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color.good.opacity(0.08))
        }
    }

    private func rows(_ list: [DoneTodaySnapshot.Session]) -> some View {
        VStack(alignment: .leading, spacing: 3) { ForEach(list) { row($0) } }
    }

    /// Claude drops a link to another account's session without a word: then say which account to switch to.
    @MainActor private func openInClaude(_ x: DoneTodaySnapshot.Session, _ u: URL) async {
        let cached = DesktopSessionsMonitor.shared.snapshot?.claudeAccounts
        var other = DesktopSessionsText.accountToSwitchTo(x.account, in: cached ?? [])
        // The cached list is minutes old (none with the sessions indicator off): read it again before saying no.
        if cached == nil || other != nil,
           let now = try? await Tool.json(["desktop-sessions", "--json"], as: DesktopSessionsSnapshot.self, timeout: 60) {
            other = DesktopSessionsText.accountToSwitchTo(x.account, in: now.claudeAccounts ?? [])
        }
        if let other { DesktopSessionsText.otherAccount(Demo.mask(x.title.isEmpty ? x.folder : x.title), other) }
        else { NSWorkspace.shared.open(u) }
    }

    private func row(_ x: DoneTodaySnapshot.Session) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(DoneTodayText.time(x.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(x.title.isEmpty ? L("(untitled)", "(ohne Titel)") : Demo.mask(x.title)).font(.callout).lineLimit(1)
                    if !x.folder.isEmpty { Text(Demo.mask(x.folder)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    if !x.prs.isEmpty { Text(DoneTodayText.prs(x.prs)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1) }
                }
                if !x.summary.isEmpty { Text(Demo.mask(x.summary)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if let u = URL(string: x.openUrl), u.scheme == "claude" || SafeLink.ok(u) {
                Button { Task { await openInClaude(x, u) } } label: { Image(systemName: "arrow.up.forward.app") }
                    .buttonStyle(.borderless).help(L("Open in Claude", "In Claude öffnen"))
                    .accessibilityLabel(L("Open in Claude", "In Claude öffnen") + ": " + Demo.mask(x.title.isEmpty ? x.folder : x.title))
            }
        }
    }
}

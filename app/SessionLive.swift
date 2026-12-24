// Deploy Center — on a session's row: which project its folder belongs to, and for a session that has finished
// its step, whether the folder's last commit is live. Reads git only; says nothing when it cannot tell.

import SwiftUI

enum SessionLive: Equatable {
    case live, waiting

    /// `head`: the folder's commit; `inside(a, b)`: is a contained in b (nil: git cannot say).
    /// Only a commit newer than the session's start counts: a fresh session sits on the live commit anyway.
    /// A squash merge leaves the folder's commit in neither, so nothing is said about it.
    nonisolated static func judge(head: String, committedAt: Double, startedAt: Double?, lastSha: String?, headSha: String?,
                                  inside: @Sendable (String, String) async -> Bool?) async -> SessionLive? {
        guard let startedAt, startedAt > 0, committedAt >= startedAt else { return nil }
        if let l = lastSha, !l.isEmpty {
            if Item.sameCommit(head, l) { return .live }
            if await inside(head, l) == true { return .live }
        }
        guard let h = headSha, !h.isEmpty else { return nil }
        if Item.sameCommit(head, h) { return .waiting }
        return await inside(head, h) == true ? .waiting : nil
    }

    var text: String {
        switch self {
        case .live: return L("the folder's last commit is live", "der letzte Commit des Ordners ist live")
        case .waiting: return L("the folder's last commit is on the branch, not live yet", "der letzte Commit des Ordners ist auf dem Branch, noch nicht live")
        }
    }

    private static func git(_ dir: String, _ args: [String]) async -> (status: Int32?, out: Data) {
        await Tool.exec("/usr/bin/env", ["git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-C", dir] + args)
    }

    static func read(cwd: String, startedAt: Double?, lastSha: String?, headSha: String?) async -> SessionLive? {
        let r = await git(cwd, ["log", "-1", "--format=%H %ct"])
        let p = String(decoding: r.out, as: UTF8.self).split(whereSeparator: \.isWhitespace).map(String.init)
        guard r.status == 0, p.count == 2, let at = Double(p[1]) else { return nil }
        return await judge(head: p[0], committedAt: at, startedAt: startedAt, lastSha: lastSha, headSha: headSha) { a, b in
            switch await git(cwd, ["merge-base", "--is-ancestor", a, b]).status {
            case 0: return true
            case 1: return false
            default: return nil
            }
        }
    }
}

/// "Project: shop · the folder's last commit is live", one line per project of the session's repo (at most three).
struct SessionProjectLine: View {
    let session: ControlSession
    @State private var states: [String: SessionLive] = [:]

    private var projects: [Item] {
        Array((Store.current?.allItems ?? []).filter { !SessionLinks.here([session], repo: $0.repo, name: $0.name).isEmpty }.prefix(3))
    }

    var body: some View {
        let mine = projects
        VStack(alignment: .leading, spacing: 2) {
            ForEach(mine, id: \.id) { i in
                Text(L("Project: ", "Projekt: ") + Demo.mask(i.name) + (states[i.id].map { " · " + $0.text } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .task(id: session.state + mine.map { "\($0.id)\($0.lastSha ?? "")\($0.headSha ?? "")" }.joined()) {
            var out: [String: SessionLive] = [:]
            if session.state == "waiting" {
                for i in mine { out[i.id] = await SessionLive.read(cwd: session.cwd, startedAt: session.startedAt, lastSha: i.lastSha, headSha: i.headSha) }
            }
            states = out
        }
    }
}

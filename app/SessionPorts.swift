// Deploy Center — which dev server of which session listens where (`deploys ports --json`, lib/x-ports.sh), as a small
// ":3000" on the session's row. A click opens localhost. A conflict is orange and names a free port. Nothing is stopped.

import AppKit
import SwiftUI

struct PortsReport: Decodable, Equatable {
    struct Listening: Decodable, Equatable { let port: Int; let folder: String }
    struct Conflict: Decodable, Equatable { let port: Int; let wantedBy: [String]; let heldBy: [String]; let free: Int? }
    let listening: [Listening]
    let conflicts: [Conflict]

    /// One port on a session's row. `listens`: the session's own server answers there, so it can be opened.
    struct Chip: Equatable, Identifiable {
        let port: Int
        let listens: Bool
        let conflict: Bool
        let free: Int?
        var id: Int { port }
    }

    /// The chips of the session in `cwd`, by port. A server belongs to the deepest session folder it runs in (a
    /// worktree inside the checkout is its own session). A wanted port someone else holds comes without a link: it
    /// would open the other one's page. Pure.
    func chips(cwd: String, all: [String]) -> [Chip] {
        func inside(_ f: String, _ root: String) -> Bool { f == root || f.hasPrefix(root + "/") }
        let own = Set(listening.filter { l in all.filter { inside(l.folder, $0) }.max { $0.count < $1.count } == cwd }.map(\.port))
        var chips = own.map { p -> Chip in
            let c = conflicts.first { $0.port == p }
            return Chip(port: p, listens: true, conflict: c != nil, free: c?.free)
        }
        chips += conflicts.filter { $0.wantedBy.contains(cwd) && !own.contains($0.port) }
            .map { Chip(port: $0.port, listens: false, conflict: true, free: $0.free) }
        return chips.sorted { $0.port < $1.port }
    }

    static func url(_ port: Int) -> URL? { URL(string: "http://localhost:\(port)") }

    /// The words beside a conflicting port; nil without a conflict. Pure.
    static func note(_ c: Chip) -> String? {
        guard c.conflict else { return nil }
        let what = c.listens ? L("conflict", "Konflikt") : L("taken", "belegt")
        return c.free.map { what + L(", \($0) is free", ", \($0) ist frei") } ?? what
    }
}

struct SessionPortChips: View {
    let chips: [PortsReport.Chip]

    var body: some View {
        ForEach(chips) { c in
            HStack(spacing: 4) {
                if c.listens {
                    Button(":\(String(c.port))") { if let u = PortsReport.url(c.port) { NSWorkspace.shared.open(u) } }
                        .buttonStyle(.bordered).controlSize(.mini).tint(c.conflict ? .orange : nil)
                        .help(L("Open localhost:\(String(c.port))", "localhost:\(String(c.port)) öffnen"))
                        .accessibilityLabel(L("Open localhost port \(String(c.port))", "Localhost-Port \(String(c.port)) öffnen"))
                } else {
                    Text(":\(String(c.port))").font(.caption.monospacedDigit()).foregroundStyle(Color.warningText)
                        .help(L("This folder's .claude/launch.json asks for this port, another one has it or wants it too. Nothing is stopped.",
                                "Die .claude/launch.json dieses Ordners will diesen Port, ein anderer hat ihn oder will ihn auch. Nichts wird beendet."))
                }
                if let n = PortsReport.note(c) { Text(n).font(.caption).foregroundStyle(Color.warningText) }
            }
            .fixedSize()
        }
    }
}

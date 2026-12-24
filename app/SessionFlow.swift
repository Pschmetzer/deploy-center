// Deploy Center — session automation in the menu: "Start day" (sign-ins, failed builds, fix pull requests), the Claude
// account with the most room, and the waiting sessions (archive the done ones, nudge the others). Each item runs a
// command of the CLI (`deploys start-day`, `best-account`, `waiting-sessions`). Reading is free; archiving and nudging
// ask first (in a small window that lists the sessions it touches) and run with --yes only after the click. Nothing
// here deploys, builds or merges.

import AppKit
import SwiftUI

/// One waiting session as `deploys waiting-sessions --json` lists it.
struct WaitingRow: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let folder: String?
    let account: String?
    let idleMin: Double?
    let prs: [String]?
    let suggest: String
}

/// Pure rules for the session-automation window.
enum SessionFlowRules {
    /// The rows `waiting-sessions --json` returns; empty for anything that is not that JSON.
    static func rows(_ data: Data) -> [WaitingRow] {
        struct Reply: Decodable { let sessions: [WaitingRow] }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.sessions ?? []
    }

    /// The sessions an action touches: the ones the CLI suggests it for ("--archive" -> archive, "--nudge" -> nudge).
    static func affected(_ rows: [WaitingRow], action args: [String]) -> [WaitingRow] {
        let want = args.contains("--archive") ? "archive" : args.contains("--nudge") ? "nudge" : ""
        return rows.filter { $0.suggest == want }
    }

    static func line(_ r: WaitingRow) -> String {
        var t = r.title.isEmpty ? (r.folder ?? r.id) : r.title
        if let f = r.folder, !f.isEmpty, f != t { t += " — " + (f as NSString).lastPathComponent }
        if let p = r.prs, !p.isEmpty { t += " (" + p.joined(separator: ", ") + ")" }
        return t
    }
}

@MainActor
final class SessionFlowModel: ObservableObject {
    enum Phase: Equatable { case loading, list([WaitingRow]), running, text(String) }
    let title: String
    let detail: String?
    let action: [String]?
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var failed = false

    init(title: String, detail: String?, action: [String]?) { self.title = title; self.detail = detail; self.action = action }

    /// A read command: its text in the window. An action: first the list of sessions it would touch.
    func start(read args: [String]) async {
        if let action {
            do {
                let data = try await Tool.run(["waiting-sessions", "--json"], timeout: 90)
                phase = .list(SessionFlowRules.affected(SessionFlowRules.rows(data), action: action))
            } catch { fail(error) }
        } else {
            await run(args)
        }
    }

    /// Only after the click on "Do it".
    func confirm() async {
        guard let action else { return }
        phase = .running
        await run(action + ["--yes"])
    }

    private func run(_ args: [String]) async {
        phase = .running
        do {
            let text = String(decoding: try await Tool.run(args, timeout: 90), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            phase = .text(Demo.mask(text.isEmpty ? L("Nothing to report.", "Nichts zu melden.") : text))
        } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        failed = true
        phase = .text(Demo.mask((error as? ToolError)?.message ?? error.localizedDescription))
    }
}

struct SessionFlowView: View {
    @ObservedObject var model: SessionFlowModel
    let close: () -> Void
    let read: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.title).font(.title3.bold())
            if let d = model.detail, case .list = model.phase { Text(d).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            content
            HStack {
                if case .text(let t) = model.phase { Button(L("Copy", "Kopieren")) { Pasteboard.copy(t) } }
                Spacer()
                switch model.phase {
                case .list(let rows):
                    Button(L("Cancel", "Abbrechen"), action: close).keyboardShortcut(.cancelAction)
                    Button(L("Do it", "Ausführen")) { Task { await model.confirm() } }.disabled(rows.isEmpty)
                case .text: Button(L("Close", "Schließen"), action: close).keyboardShortcut(.defaultAction)
                default: Button(L("Cancel", "Abbrechen"), action: close).keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(16)
        .task { await model.start(read: read) }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading, .running:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(model.phase == .loading ? L("Reading …", "Lese …") : L("Running … (up to 90 s)", "Läuft … (bis zu 90 s)")).foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        case .list(let rows):
            if rows.isEmpty {
                Text(L("No session is affected.", "Keine Sitzung ist betroffen.")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(L("\(rows.count) sessions:", "\(rows.count) Sitzungen:")).font(.callout.bold())
                List(rows) { Text(Demo.mask(SessionFlowRules.line($0))).textSelection(.enabled) }
            }
        case .text(let t):
            ScrollView { Text(t).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}

@MainActor
enum SessionFlow {
    private static var windows: [NSWindow] = []

    /// Runs a read command and shows its text in a window, with a progress indicator while it runs.
    static func show(_ title: String, _ args: [String]) async {
        open(SessionFlowModel(title: title, detail: nil, action: nil), read: args)
    }

    /// Lists the sessions the action would touch, and runs it with --yes only after the click on "Do it".
    static func confirmAndRun(_ question: String, detail: String, _ args: [String]) async {
        open(SessionFlowModel(title: question, detail: detail, action: args), read: args)
    }

    private static func open(_ model: SessionFlowModel, read: [String]) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420), styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: false)
        w.title = model.title
        w.isReleasedWhenClosed = false
        let close: () -> Void = { [weak w] in w?.close() }
        w.setFixedHosting(NSHostingView(rootView: SessionFlowView(model: model, close: close, read: read)), min: NSSize(width: 420, height: 260))
        w.center()
        windows.append(w)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak w] _ in
            MainActor.assumeIsolated { windows.removeAll { $0 === w } }
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

struct SessionFlowMenuSection: View {
    var body: some View {
        Menu(L("Session automation", "Sitzungs-Automatik")) {
            Button(L("Start day: sign-ins and failed builds …", "Tag starten: Anmeldungen und fehlgeschlagene Builds …")) {
                Task { await SessionFlow.show(L("Start day", "Tag starten"), ["start-day"]) }
            }
            Button(L("Claude account with the most room …", "Claude-Konto mit den meisten Reserven …")) {
                Task { await SessionFlow.show(L("Account with the most room", "Konto mit den meisten Reserven"), ["best-account"]) }
            }
            Divider()
            Button(L("Sessions waiting for you …", "Sitzungen, die auf dich warten …")) {
                Task { await SessionFlow.show(L("Waiting sessions", "Wartende Sitzungen"), ["waiting-sessions"]) }
            }
            Button(L("Archive waiting sessions whose PR is done …", "Wartende Sitzungen mit erledigtem PR archivieren …")) {
                Task {
                    await SessionFlow.confirmAndRun(L("Queue them for archiving?", "Zum Archivieren vormerken?"),
                        detail: L("Only sessions whose pull requests are all merged or closed. No branch or pull request is touched; the Claude app archives them.",
                                  "Nur Sitzungen, deren Pull Requests alle gemergt oder geschlossen sind. Kein Branch und kein PR wird angefasst; die Claude-App archiviert."),
                        ["waiting-sessions", "--archive"])
                }
            }
            Button(L("Queue “continue” for the other waiting sessions …", "„weiter“ für die übrigen wartenden Sitzungen vormerken …")) {
                Task {
                    await SessionFlow.confirmAndRun(L("Send “continue”?", "„weiter“ schicken?"),
                        detail: L("Only a session that still takes a step gets one (at most once per 6 hours). One that ended its turn reads nothing until you type there, so it gets none. Permission questions are never answered.",
                                  "Nur eine Sitzung, die noch einen Schritt macht, bekommt eine (höchstens alle 6 Stunden). Wessen Zug endete, liest erst, wenn du dort tippst, und bekommt keine. Rückfragen zu Berechtigungen werden nie beantwortet."),
                        ["waiting-sessions", "--nudge"])
                }
            }
        }
    }
}

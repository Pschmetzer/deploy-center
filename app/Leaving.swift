// Deploy Center — "I'm leaving": before you walk away, one look at what will stand still without you (open questions,
// approvals, stuck sessions, work nobody pushed), then keep the Mac awake and copy it as a note. Only reads what is
// there already: `deploys questions`, `deploys approvals`, `deploys control list` and the left-behind work.

import AppKit
import SwiftUI

enum Leaving {
    struct Question: Decodable, Equatable { let title: String; let waitingMin: Int? }
    struct Questions: Decodable { let questions: [Question] }
    struct Waiting: Decodable, Equatable { let folder: String; let kind: String; let waitingMin: Int }
    struct Approvals: Decodable { let waiting: [Waiting] }

    /// At most this many lines per part, so the question stays on the screen.
    static let shown = 6

    /// nil: that part could not be read, which the note says instead of claiming that nothing waits.
    static func note(questions: [Question]?, waiting: [Waiting]?, stuck: [String]?, left: [String]?) -> String {
        func part(_ title: String, _ lines: [String]?) -> String {
            guard let lines else { return title + ": " + L("could not be read", "nicht lesbar") }
            if lines.isEmpty { return title + ": " + L("none", "keine") }
            var out = ["\(title): \(lines.count)"] + lines.prefix(shown).map { "- " + $0 }
            if lines.count > shown { out.append(L("- and \(lines.count - shown) more", "- und \(lines.count - shown) weitere")) }
            return out.joined(separator: "\n")
        }
        func min(_ m: Int?) -> String { m.map { " (\($0) min)" } ?? "" }
        func place(_ w: Waiting) -> String { (w.folder.isEmpty ? L("a session", "eine Sitzung") : (w.folder as NSString).lastPathComponent) + min(w.waitingMin) }
        return [
            part(L("Open questions", "Offene Fragen"), questions.map { $0.map { $0.title + min($0.waitingMin) } }),
            part(L("Waiting for your approval", "Warten auf deine Freigabe"), waiting.map { $0.filter { $0.kind == "permission" }.map(place) }),
            part(L("Waiting for your next message", "Warten auf deine nächste Nachricht"), waiting.map { $0.filter { $0.kind != "permission" }.map(place) }),
            part(L("Stuck sessions", "Hängende Sitzungen"), stuck),
            part(L("Work nobody pushed (last hourly look, idle folders)", "Nicht gepushte Arbeit (letzter stündlicher Blick, ruhende Ordner)"), left),
        ].joined(separator: "\n\n")
    }

    @MainActor static func show() async {
        async let q = try? Tool.json(["questions", "--json"], as: Questions.self, timeout: 60)
        async let a = try? Tool.json(["approvals", "--min", "0", "--json"], as: Approvals.self, timeout: 60)
        async let c = try? Tool.json(["control", "list", "--json"], as: [ControlSession].self, timeout: 30)
        async let s = try? Tool.json(["repos", "stranded", "--cached", "--json"], as: StrandedReport.self, timeout: 30)
        let (questions, approvals, sessions, stranded) = await (q, a, c, s)
        let stuck = sessions.map { SessionControlText.live($0).filter(\.stuck).map { ($0.cwd as NSString).lastPathComponent } }
        let left = stranded.map { r in r.items.filter { $0.rescued == nil || $0.rescued?.newSince == true }.map { "\($0.name): \(StrandedText.what($0))" } }
        let text = Demo.mask(note(questions: questions?.questions, waiting: approvals?.waiting, stuck: stuck, left: left))

        let alert = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        alert.messageText = L("Before you go", "Bevor du gehst")
        alert.informativeText = text
        let awake = KeepAwake.shared.on
        alert.addButton(withTitle: L("Close", "Schließen"))
        alert.addButton(withTitle: L("Copy note", "Notiz kopieren"))
        if !awake { alert.addButton(withTitle: L("Keep awake and copy note", "Wach halten und Notiz kopieren")) }
        let answer = alert.runModal()
        guard answer != .alertFirstButtonReturn else { return }
        if answer == .alertThirdButtonReturn { KeepAwake.shared.setOn(true) }
        Pasteboard.copy(text)
    }
}

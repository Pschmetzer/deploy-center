// Deploy Center — In the main window's top bar: how many Claude desktop sessions are done and can be archived.
// A click opens the list per account (same texts and helpers as the menu: DesktopSessionsMenuSection), with "Open in
// Claude" per session, the button that ends the finished sessions' processes after the same confirmation, and the buttons
// that queue sessions for archiving. Deploy Center never touches the Claude app's files: it writes a queue
// (`deploys desktop-sessions archive`) and opens a new Claude session with the prompt that archives them through the app's
// own tool, which the app confirms. Undo: Claude's Archived list → Restore.

import SwiftUI
import AppKit

/// "Claude: 4 done, ready to archive", next to "Mac: room to spare". Hidden at 0.
struct DesktopSessionsPill: View {
    @ObservedObject var mon = DesktopSessionsMonitor.shared
    @AppStorage(LocalSessionsMonitor.key) private var on = true   // the same switch as the monitor and the menu
    @State private var open = false

    var body: some View {
        // Group, so the monitor starts even before there is a first figure (it does nothing when already running).
        Group { pill }.task { mon.start() }
    }

    @ViewBuilder private var pill: some View {
        if on, let s = mon.snapshot, s.totals.done > 0 {
            Button { open.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                    Text(DesktopSessionsBadgeText.label(s.totals.done))
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout)
            .help(DesktopSessionsText.summary(s))
            .accessibilityLabel(DesktopSessionsBadgeText.label(s.totals.done))
            .popover(isPresented: $open, arrowEdge: .bottom) { DesktopSessionsPanel().frame(width: 460) }
            .padding(.trailing, 8)
        }
    }
}

enum DesktopSessionsBadgeText {
    static func label(_ n: Int) -> String {
        L("Claude: \(n) done, ready to archive", "Claude: \(n) fertig zum Archivieren")
    }
    static let archiveHint = L("Or archive by hand: right-click the session in the Claude sidebar → Archive.",
                               "Oder von Hand: Rechtsklick in der Claude-Seitenleiste → Archivieren.")
}

/// Queues sessions for archiving after a yes, then opens a Claude draft with the prompt (the person sends it there).
@MainActor enum DesktopArchive {
    /// `ids` nil = every finished session.
    static func queue(_ ids: [String]?, count: Int) async {
        let a = NSAlert()
        a.messageText = L("Archive \(count) finished \(count == 1 ? "session" : "sessions")?", "\(count) fertige \(count == 1 ? "Sitzung" : "Sitzungen") archivieren?")
        a.informativeText = L("Deploy Center only writes a queue and opens a new Claude session with a prompt. You send it there; Claude shows the whole list and asks you once before it archives them all. Only sessions of the account that is signed in can be archived now; the others stay queued. Undo: Claude's Archived list → Restore.",
                              "Deploy Center schreibt nur eine Warteschlange und öffnet eine neue Claude-Sitzung mit einem Prompt. Du sendest ihn dort ab; Claude zeigt dir die ganze Liste und fragt einmal, bevor es alle archiviert. Nur Sitzungen des angemeldeten Kontos lassen sich jetzt archivieren; die anderen bleiben in der Warteschlange. Rückgängig: Archiv-Liste in Claude → Wiederherstellen.")
        a.addButton(withTitle: L("Not now", "Jetzt nicht"))
        a.addButton(withTitle: L("Queue and open Claude", "Vormerken und Claude öffnen"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        _ = try? await Tool.run(["desktop-sessions", "archive"] + (ids ?? ["--finished"]), timeout: 60)
        guard let d = try? await Tool.run(["desktop-sessions", "archive", "--prompt"], timeout: 60),
              let prompt = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty,
              let q = prompt.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))),
              let url = URL(string: "claude://code/new?q=" + q) else {
            let n = NSAlert()
            n.messageText = L("Queued", "Vorgemerkt")
            n.informativeText = L("None of them belongs to the account signed in to Claude now. They stay queued until that account is signed in; then use the button again.",
                                  "Keine gehört zum Konto, das in Claude gerade angemeldet ist. Sie bleiben vorgemerkt, bis dieses Konto angemeldet ist; dann den Knopf noch einmal drücken.")
            n.runModal(); return
        }
        NSWorkspace.shared.open(url)
    }
}

/// The done sessions per account, each with "Open in Claude", the archive hint and the end button.
struct DesktopSessionsPanel: View {
    @ObservedObject var mon = DesktopSessionsMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = mon.snapshot {
                Text(DesktopSessionsText.summary(s)).font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(s.accounts.filter { $0.done > 0 }) { a in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(DesktopSessionsText.account(a)).font(.subheadline.weight(.semibold))
                                if !a.active {
                                    Text(L("Not signed in to Claude now: switch accounts there to open or archive these.",
                                           "In Claude gerade nicht angemeldet: zum Öffnen oder Archivieren dort das Konto wechseln."))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(a.sessions.filter { $0.state == "done" }) { x in
                                    HStack(spacing: 6) {
                                        Text(DesktopSessionsText.name(x)).lineLimit(1).truncationMode(.middle)
                                        let p = DesktopSessionsText.prs(x)
                                        if !p.isEmpty { Text(p).foregroundStyle(.secondary).monospacedDigit() }
                                        Spacer(minLength: 8)
                                        Button(L("Open in Claude", "In Claude öffnen")) { DesktopSessionsText.open(x, in: a) }
                                            .buttonStyle(.link).font(.caption)
                                        Button(L("Archive …", "Archivieren …")) { Task { await DesktopArchive.queue([x.id], count: 1) } }
                                            .buttonStyle(.link).font(.caption)
                                    }
                                }
                            }
                        }
                    }
                }.frame(maxHeight: 320)
                Text(DesktopSessionsBadgeText.archiveHint).font(.caption).foregroundStyle(.secondary)
                Button(L("Archive all finished (\(s.totals.done)) …", "Alle fertigen archivieren (\(s.totals.done)) …")) {
                    Task { await DesktopArchive.queue(nil, count: s.totals.done) }
                }
                let n = DesktopSessionsText.closable(s).count
                Button(L("End finished sessions (\(n)) …", "Fertige Sitzungen beenden (\(n)) …")) {
                    Task { await mon.closeFinished() }
                }.disabled(n == 0)
                Text(L("“End” stops only the sessions' processes (frees memory), after you confirm; “Archive” goes through the Claude app.",
                       "„Beenden“ stoppt nur die Prozesse der Sitzungen (spart Speicher), nach deiner Bestätigung; „Archivieren“ läuft über die Claude-App."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }
}

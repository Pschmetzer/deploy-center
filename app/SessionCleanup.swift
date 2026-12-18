// Deploy Center — Tidy-up suggestion: Claude sessions whose pull requests are all merged or closed, as a list with one
// "Archive all" click. The click only queues them (`deploys desktop-sessions archive --finished`); the archiving itself
// happens in the Claude app, which confirms it. No pull request is closed and no branch deleted from here.

import SwiftUI

enum SessionCleanup {
    /// The finished sessions across all accounts, with the account's label. Pure.
    static func finished(_ s: DesktopSessionsSnapshot?) -> [(account: String, session: DesktopSessionsSnapshot.Session)] {
        (s?.accounts ?? []).flatMap { a in a.sessions.filter { $0.state == "done" }.map { (a.label, $0) } }
    }

    /// The headline. Pure.
    static func summary(_ n: Int) -> String {
        switch n {
        case 0: return L("No finished session to tidy up.", "Keine fertige Sitzung zum Aufräumen.")
        case 1: return L("1 session has all its pull requests merged.", "1 Sitzung hat alle Pull Requests gemergt.")
        default: return L("\(n) sessions have all their pull requests merged.", "\(n) Sitzungen haben alle Pull Requests gemergt.")
        }
    }
}

struct SessionCleanupCard: View {
    @ObservedObject var mon = DesktopSessionsMonitor.shared
    @State private var queued = false
    @State private var failed = false

    var body: some View {
        let list = SessionCleanup.finished(mon.snapshot)
        Section(L("Sessions to tidy up", "Sitzungen zum Aufräumen")) {
            HStack {
                Text(SessionCleanup.summary(list.count)).font(.callout)
                Spacer()
                Button(L("Archive all (\(list.count))", "Alle archivieren (\(list.count))")) { Task { await queue() } }
                    .disabled(list.isEmpty)
            }
            ForEach(list, id: \.session.id) { x in
                Text("\(Demo.mask(DesktopSessionsText.name(x.session))) · \(DesktopSessionsText.prs(x.session))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if queued {
                Text(L("Queued. The Claude app archives them and asks you first.", "Eingereiht. Die Claude-App archiviert sie und fragt vorher nach."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if failed {
                Text(L("Could not queue them. In the terminal: deploys desktop-sessions archive --finished", "Das Einreihen ging nicht. Im Terminal: deploys desktop-sessions archive --finished"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            Text(L("Pull requests are never closed and branches never deleted from here.", "Von hier aus werden nie Pull Requests geschlossen oder Branches gelöscht."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func queue() async {
        queued = false; failed = false
        do { _ = try await Tool.run(["desktop-sessions", "archive", "--finished"], timeout: 60); queued = true } catch { failed = true }
    }
}

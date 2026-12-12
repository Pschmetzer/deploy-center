// Deploy Center — In the main window's top bar: how many Claude desktop sessions are done and can be archived.
// A click opens the list per account (same texts and helpers as the menu: DesktopSessionsMenuSection), with "Open in
// Claude" per session and the button that ends the finished sessions' processes after the same confirmation.
// Nothing is archived here: archiving stays with the Claude app.

import SwiftUI
import AppKit

/// "Claude: 4 done, ready to archive", next to "Mac: room to spare". Hidden at 0.
struct DesktopSessionsPill: View {
    @ObservedObject var mon = DesktopSessionsMonitor.shared
    @State private var open = false

    var body: some View {
        // Group, so the monitor starts even before there is a first figure (it does nothing when already running).
        Group { pill }.task { mon.start() }
    }

    @ViewBuilder private var pill: some View {
        if let s = mon.snapshot, s.totals.done > 0 {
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
    static let archiveHint = L("Archive: right-click the session in the Claude sidebar → Archive.",
                               "Archivieren: Rechtsklick in der Claude-Seitenleiste → Archivieren.")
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
                                ForEach(a.sessions.filter { $0.state == "done" }) { x in
                                    HStack(spacing: 6) {
                                        Text(DesktopSessionsText.name(x)).lineLimit(1).truncationMode(.middle)
                                        let p = DesktopSessionsText.prs(x)
                                        if !p.isEmpty { Text(p).foregroundStyle(.secondary).monospacedDigit() }
                                        Spacer(minLength: 8)
                                        Button(L("Open in Claude", "In Claude öffnen")) { DesktopSessionsText.open(x) }
                                            .buttonStyle(.link).font(.caption)
                                    }
                                }
                            }
                        }
                    }
                }.frame(maxHeight: 320)
                Text(DesktopSessionsBadgeText.archiveHint).font(.caption).foregroundStyle(.secondary)
                let n = DesktopSessionsText.closable(s).count
                Button(L("End finished sessions (\(n)) …", "Fertige Sitzungen beenden (\(n)) …")) {
                    Task { await mon.closeFinished() }
                }.disabled(n == 0)
                Text(L("Only the sessions' processes end, after you confirm; nothing is archived.",
                       "Es werden nur die Prozesse der Sitzungen beendet, nach deiner Bestätigung; archiviert wird nichts."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }
}

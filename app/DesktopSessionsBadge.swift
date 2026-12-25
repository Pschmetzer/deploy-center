// Deploy Center — In the main window's top bar: how many Claude desktop sessions are done and can be archived.
// A click opens the list per account (same texts and helpers as the menu: DesktopSessionsMenuSection), with "Open in
// Claude" per session, the button that ends the finished sessions' processes after the same confirmation, and the buttons
// that queue sessions for archiving. Deploy Center never touches the Claude app's files: it writes a queue
// (`deploys desktop-sessions archive`) and opens a new Claude session with the prompt that archives them through the app's
// own tool, which the app confirms. Undo: Claude's Archived list → Restore.

import SwiftUI
import AppKit

/// "Claude: 4 done", next to "Mac: room to spare". Hidden at 0.
struct DesktopSessionsPill: View {
    @ObservedObject var mon = DesktopSessionsMonitor.shared
    @AppStorage(LocalSessionsMonitor.key) private var on = true   // the same switch as the monitor and the menu
    @ObservedObject var cleaner = CloudCleaner.shared
    @State private var open = false

    var body: some View {
        // Group, so the monitor starts even before there is a first figure (it does nothing when already running).
        Group { pill }.task { mon.start() }
    }

    @ViewBuilder private var pill: some View {
        if on, let s = mon.snapshot, s.totals.done > 0 || s.totals.stopped > 0 || cleaner.archivedLastWeek > 0 || (!(s.claudeAccounts ?? []).isEmpty && !(s.claudeAccounts ?? []).contains(where: { cleaner.signedIn($0.id) })) {
            Button { open.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                    Text(DesktopSessionsBadgeText.pill(done: s.totals.done, archived: cleaner.archivedLastWeek, stopped: s.totals.stopped)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout)
            .help(DesktopSessionsText.summary(s))
            .accessibilityLabel(DesktopSessionsBadgeText.pill(done: s.totals.done, archived: cleaner.archivedLastWeek, stopped: s.totals.stopped))
            .popover(isPresented: $open, arrowEdge: .bottom) { DesktopSessionsPanel().frame(width: 460) }
            .padding(.trailing, 8)
            // One click to the confirmation that archives them all (the list is shown there first). The number is the
            // signed-in account's: only those can be archived now; the other accounts' finished sessions are queued too.
            let mine = (s.accounts.first { $0.active }?.sessions ?? []).filter { $0.state == "done" }.map(\.id)
            if mine.count > 0 && s.totals.done > 1 {
                Button(L("Archive all \(mine.count)", "Alle \(mine.count) archivieren")) {
                    Task { await DesktopArchive.queue(nil, count: mine.count, later: max(0, s.totals.done - mine.count)) }
                }
                .controlSize(.small).font(.callout).padding(.trailing, 8)
                .help(L("Asks first and shows the list. Finished sessions of the other accounts are queued too and can be archived once that account is signed in.",
                        "Fragt zuerst und zeigt die Liste. Fertige Sitzungen der anderen Konten werden mit vorgemerkt und lassen sich archivieren, sobald dieses Konto angemeldet ist."))
            }
        }
    }
}

enum DesktopSessionsBadgeText {
    static func label(_ n: Int) -> String {
        L("Claude: \(n) done", "Claude: \(n) fertig")
    }
    /// What the pill shows, and what VoiceOver says for it.
    static func pill(done: Int, archived: Int, stopped: Int = 0) -> String {
        if done > 0 { return label(done) }
        if stopped > 0 { return L("Claude: \(stopped) stopped", "Claude: \(stopped) stehen geblieben") }
        if archived > 0 {
            return L("Claude: \(plural(archived, "cloud session", "cloud sessions")) archived", "Claude: \(plural(archived, "Cloud-Sitzung", "Cloud-Sitzungen")) archiviert")
        }
        return L("Claude: sign in to clean up cloud sessions", "Claude: für Cloud-Aufräumen anmelden")
    }
    /// The first `limit` names as a list, the rest counted; nil without a name.
    static func preview(_ names: [String], limit: Int = 10) -> String? {
        guard !names.isEmpty else { return nil }
        var out = names.prefix(limit).map { "• " + $0 }.joined(separator: "\n")
        if names.count > limit { out += "\n" + L("+\(names.count - limit) more", "+\(names.count - limit) weitere") }
        return out
    }
    static let archiveHint = L("Or archive by hand: right-click the session in the Claude sidebar → Archive.",
                               "Oder von Hand: Rechtsklick in der Claude-Seitenleiste → Archivieren.")
}

/// Queues sessions for archiving after a yes, then opens a Claude draft with the prompt (the person sends it there).
@MainActor enum DesktopArchive {
    /// `ids` nil = every finished session.
    static func queue(_ ids: [String]?, count: Int, later: Int = 0) async {
        let a = NSAlert()
        a.messageText = L("Archive \(count) finished \(count == 1 ? "session" : "sessions")?", "\(count) fertige \(count == 1 ? "Sitzung" : "Sitzungen") archivieren?")
        a.informativeText = L("Deploy Center only writes a queue and opens a new Claude session with a prompt. You send it there; Claude shows the whole list and asks you once before it archives them all. \(later > 0 ? "\(count) can be archived now (signed-in account); \(later) of other accounts stay queued until that account is signed in. " : "")Undo: Claude's Archived list → Restore.",
                              "Deploy Center schreibt nur eine Warteschlange und öffnet eine neue Claude-Sitzung mit einem Prompt. Du sendest ihn dort ab; Claude zeigt dir die ganze Liste und fragt einmal, bevor es alle archiviert. \(later > 0 ? "\(count) lassen sich jetzt archivieren (angemeldetes Konto); \(later) anderer Konten bleiben vorgemerkt, bis dieses Konto angemeldet ist. " : "")Rückgängig: Archiv-Liste in Claude → Wiederherstellen.")
        // Which ones it is about, before the yes.
        let done = (DesktopSessionsMonitor.shared.snapshot?.accounts ?? []).flatMap(\.sessions).filter { $0.state == "done" }
        let picked = done.filter { ids?.contains($0.id) ?? true }
        let names = picked.map { DesktopSessionsText.name($0) }
        if let preview = DesktopSessionsBadgeText.preview(names) { a.informativeText = preview + "\n\n" + a.informativeText }
        // A reminder before the folders can be tidied away: work nobody pushed.
        let left = StrandedText.left(StrandedMonitor.shared.report?.items ?? [], titles: Set(picked.map(\.title)))
        if let warning = StrandedText.beforeArchive(left) { a.informativeText = warning + "\n\n" + a.informativeText }
        a.addButton(withTitle: L("Not now", "Jetzt nicht"))
        a.addButton(withTitle: L("Queue and open Claude", "Vormerken und Claude öffnen"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        let d: Data
        do {
            _ = try await Tool.run(["desktop-sessions", "archive"] + (ids ?? ["--finished"]), timeout: 60)
        } catch {
            return failed(L("Could not queue the sessions", "Die Sitzungen ließen sich nicht vormerken"), error)
        }
        do { d = try await Tool.run(["desktop-sessions", "archive", "--prompt"], timeout: 60) }
        catch {
            // The one expected failure: nothing queued belongs to the signed-in account.
            guard ((error as? ToolError)?.message ?? "").contains("Nothing queued for the signed-in account") else {
                return failed(L("Queued, but Claude could not be opened", "Vorgemerkt, aber Claude ließ sich nicht öffnen"), error)
            }
            return noneForAccount()
        }
        guard let prompt = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty,
              let q = prompt.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))),
              let url = URL(string: "claude://code/new?q=" + q) else { return noneForAccount() }
        // A link that long is cut or refused: the prompt goes to the clipboard and Claude opens an empty session.
        if url.absoluteString.count > 12_000, let empty = URL(string: "claude://code/new") {
            Pasteboard.copy(prompt)
            NSWorkspace.shared.open(empty)
            let n = NSAlert()
            n.messageText = L("Prompt copied", "Prompt kopiert")
            n.informativeText = L("It is too long for a link. Paste it into the new Claude session (⌘V) and send it.",
                                  "Für einen Link ist er zu lang. Füge ihn in der neuen Claude-Sitzung ein (⌘V) und sende ihn.")
            n.runModal()
            return
        }
        NSWorkspace.shared.open(url)
    }

    private static func noneForAccount() {
        let n = NSAlert()
        n.messageText = L("Queued", "Vorgemerkt")
        n.informativeText = L("None of them belongs to the account signed in to Claude now. They stay queued until that account is signed in; then use the button again.",
                              "Keine gehört zum Konto, das in Claude gerade angemeldet ist. Sie bleiben vorgemerkt, bis dieses Konto angemeldet ist; dann den Knopf noch einmal drücken.")
        n.runModal()
    }

    private static func failed(_ title: String, _ error: Error) {
        let n = NSAlert()
        n.alertStyle = .warning
        n.messageText = title
        n.informativeText = Demo.mask((error as? ToolError)?.message ?? error.localizedDescription)
        n.runModal()
    }
}

/// The done sessions per account, each with "Open in Claude", the archive hint and the end button.
struct DesktopSessionsPanel: View {
    @ObservedObject var mon = DesktopSessionsMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = mon.snapshot {
                let me = s.accounts.first { $0.active }
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.fill").foregroundStyle(me == nil ? Color.secondary : Color.good)
                    Text(me.map { L("Signed in to Claude now: ", "In Claude angemeldet: ") + Demo.mask($0.label) }
                         ?? L("Signed in to Claude now: unknown", "In Claude angemeldet: unbekannt")).font(.headline)
                }
                if let accts = s.claudeAccounts, !accts.isEmpty {
                    Text(L("Claude accounts: settings", "Claude-Konten: Einstellungen")).font(.headline)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(accts) { a in
                            HStack(spacing: 6) {
                                Image(systemName: a.autoArchive == nil ? "questionmark.circle"
                                      : (a.autoArchive!.onPrClose ? "checkmark.circle.fill" : "xmark.circle.fill"))
                                    .foregroundStyle(a.autoArchive == nil ? Color.secondary : (a.autoArchive!.onPrClose ? Color.successText : Color.dangerText))
                                Text(Demo.mask(a.label) + (a.active ? L("  (signed in now)", "  (jetzt angemeldet)") : "")).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(DesktopSessionsBadgeText.autoArchive(a)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                    Text(L("The Claude app keeps this setting per account; Deploy Center learns it each time an account is signed in. Change it in Claude → Settings → Claude Code.",
                           "Die Claude-App speichert die Einstellung je Konto; Deploy Center liest sie, sobald ein Konto angemeldet ist. Ändern: Claude → Einstellungen → Claude Code."))
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    CloudCleanerSection()
                    Divider()
                }
                Text(DesktopSessionsText.summary(s)).font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(s.accounts.filter { $0.done > 0 || $0.stopped > 0 }) { a in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(DesktopSessionsText.account(a)).font(.subheadline.weight(.semibold))
                                if !a.active {
                                    Text(L("Not signed in to Claude now: switch accounts there to open or archive these.",
                                           "In Claude gerade nicht angemeldet: zum Öffnen oder Archivieren dort das Konto wechseln."))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(a.sessions.filter { $0.state == "stopped" }) { x in
                                    HStack(spacing: 6) {
                                        Text(DesktopSessionsText.name(x) + " – " + DesktopSessionsText.reason(x)).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 8)
                                        Button(L("Open in Claude", "In Claude öffnen")) { DesktopSessionsText.open(x, in: a) }
                                            .buttonStyle(.link).font(.caption)
                                    }
                                }
                                ForEach(DesktopSessionsText.byProject(a.sessions.filter { $0.state == "done" }), id: \.project) { group in
                                  if group.sessions.count > 1 {
                                    HStack {
                                        Text(Demo.mask(group.project) + " (\(group.sessions.count))").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        Spacer(minLength: 8)
                                        if a.active {
                                            Button(L("Archive this group …", "Diese Gruppe archivieren …")) {
                                                Task { await DesktopArchive.queue(group.sessions.map(\.id), count: group.sessions.count) }
                                            }.buttonStyle(.link).font(.caption)
                                        }
                                    }.padding(.top, 2)
                                  }
                                  ForEach(group.sessions) { x in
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
                    }
                }.frame(maxHeight: 320)
                Text(DesktopSessionsBadgeText.archiveHint).font(.caption).foregroundStyle(.secondary)
                let mine = (s.accounts.first { $0.active }?.sessions ?? []).filter { $0.state == "done" }.map(\.id)
                Button(L("Archive finished local sessions of this account (\(mine.count)) …", "Fertige lokale Sitzungen dieses Kontos archivieren (\(mine.count)) …")) {
                    Task { await DesktopArchive.queue(mine, count: mine.count) }
                }.disabled(mine.isEmpty)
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

extension DesktopSessionsBadgeText {
    static func autoArchive(_ a: DesktopSessionsSnapshot.ClaudeAccount) -> String {
        guard let x = a.autoArchive else { return L("unknown: sign in once", "unbekannt: einmal anmelden") }
        let pr = x.onPrClose ? L("after PR merge: on", "nach PR-Merge: an") : L("after PR merge: off", "nach PR-Merge: aus")
        let idle = x.inactiveDays > 0 ? L("inactive: \(x.inactiveDays) d", "inaktiv: \(x.inactiveDays) T") : L("inactive: never", "inaktiv: nie")
        var parts = [pr, idle]
        if let s = a.settings {
            parts.append("Remote Control: " + (s.remoteControl ? L("on", "an") : L("off", "aus")))
            parts.append(L("keep awake: ", "wach halten: ") + (s.keepAwake ? L("on", "an") : L("off", "aus")))
            parts.append(L("scheduled tasks: ", "geplante Aufgaben: ") + (s.scheduledTasks ? L("on", "an") : L("off", "aus")))
        }
        if let b = a.bypassAllowed { parts.append(L("bypass mode: ", "Bypass-Modus: ") + (b ? L("allowed", "erlaubt") : L("off", "aus"))) }
        return parts.joined(separator: " · ")
    }
}

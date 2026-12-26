// Deploy Center for iPhone — Settings → "Mac remote": pairing, what the Mac allows, the commands and their answers (docs/REMOTE.md).
import SwiftUI
import UIKit

struct RemoteView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    @State private var answer: String?
    @State private var woke = false
    private let reads: [(String, String, String)] = [
        ("status", "Status", "Status"), ("changed", "Waiting to go live", "Wartet auf Live"), ("prs", "Pull requests", "Pull Requests"),
        ("jobs", "Background jobs", "Hintergrund-Jobs"), ("freeze.status", "Deploy window", "Deploy-Fenster"), ("speed.status", "Speed mode", "Speed-Modus"),
    ]

    var body: some View {
        List {
            Section {
                if let t = box.macSeen {
                    LabeledContent(L("Mac last seen", "Mac zuletzt gesehen")) { Text(t, style: .relative) }
                    if box.wakeTarget != nil {
                        Button(L("Wake the Mac (same network)", "Mac aufwecken (gleiches Netz)")) { woke = box.wake() }
                        if woke { Text(L("Sent", "Gesendet")).font(.caption).foregroundStyle(.secondary) }
                    }
                    ForEach(RemoteClass.allCases, id: \.self) { c in
                        LabeledContent(RemoteCommandsView.header(c)) { Text((box.macClasses[c.rawValue] ?? false) ? L("on", "an") : L("off", "aus")).foregroundStyle(.secondary) }
                    }
                } else {
                    Text(L("The Mac has not been seen yet. Pair this iPhone, with Deploy Center open on the Mac and the iPhone link switched on.",
                           "Der Mac wurde noch nicht gesehen. Koppele dieses iPhone, mit offenem Deploy Center am Mac und eingeschalteter iPhone-Verbindung.")).font(.callout)
                }
            } header: { Text(L("Your Mac", "Dein Mac")) }
            Section {
                Button(L("Pair with the Mac", "Mit dem Mac koppeln")) { box.requestPairing(name: UIDevice.current.name) }
                if let fp = box.pairingFingerprint {
                    Text(fp).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    Text(L("Open Settings → iPhone on the Mac and compare this fingerprint. Pair there only if both are the same.",
                           "Öffne am Mac Einstellungen → iPhone und vergleiche diesen Fingerabdruck. Dort nur koppeln, wenn beide gleich sind.")).font(.caption).foregroundStyle(.secondary)
                }
                Button(L("Test the connection", "Verbindung testen")) { Task { answer = await box.send("status", title: L("Test", "Test")) } }
            } header: { Text(L("Pairing", "Kopplung")) }
            Section { NavigationLink { TalkView() } label: { Label(L("Talk", "Sprechen"), systemImage: "headphones") } }
            Section(L("Look", "Ansehen")) {
                ForEach(reads, id: \.0) { r in Button(L(r.1, r.2)) { Task { answer = await box.send(r.0, title: L(r.1, r.2)) } } }
            }
            Section(L("Claude sessions", "Claude-Sessions")) {
                NavigationLink(L("Sessions on the Mac", "Sessions auf dem Mac")) { RemoteSessionsView() }
            }
            Section(L("Troubleshooting and more", "Fehlersuche und mehr")) {
                Button { Task { answer = await box.send("diagnose", title: L("Diagnostic bundle", "Diagnose-Paket")) } } label: {
                    Label(L("Diagnostic bundle (emergency)", "Diagnose-Paket (Notfall)"), systemImage: "stethoscope")
                }
                NavigationLink(L("All commands", "Alle Befehle")) { RemoteCommandsView() }
                NavigationLink(L("Terminal", "Terminal")) { RemoteTerminalView() }
                NavigationLink(L("Mac screen", "Mac-Bildschirm")) { RemoteScreenView() }
                NavigationLink(L("Videos", "Videos")) { RemoteVideosView() }
            }
            if let e = box.problem { Section { Text(e).foregroundStyle(Color.errorText) } }
            Section(L("Sent", "Gesendet")) {
                if box.log.entries.isEmpty { Text(L("Nothing sent yet.", "Noch nichts gesendet.")).foregroundStyle(.secondary) }
                ForEach(box.log.entries) { e in NavigationLink { RemoteResultView(entryID: e.id) } label: { RemoteRow(entry: e) } }
                if !box.log.entries.isEmpty { Button(L("Delete history", "Verlauf löschen"), role: .destructive) { box.clearLog() } }
            }
        }
        .navigationTitle(L("Mac remote", "Mac fernsteuern"))
        .task { box.refresh(); box.watch() }
        .refreshable { box.refresh() }
        .remoteAnswer($answer)
    }
}

struct RemoteRow: View {
    let entry: RemoteEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.title)
            Text(RemoteRow.label(entry, silent: RemoteLog(entries: [entry]).silent(entry))).font(.caption).foregroundStyle(entry.stateName == "rejected" || entry.stateName == "failed" ? .red : .secondary)
        }
    }
    static func label(_ e: RemoteEntry, silent: Bool) -> String {
        switch e.state {
        case .sent: return silent ? L("sent, no answer yet (is the Mac on?)", "gesendet, noch keine Antwort (ist der Mac an?)") : L("sent", "gesendet")
        case .accepted: return L("accepted", "angenommen")
        case .done: return L("done", "erledigt")
        case .failed(let r): return L("failed", "fehlgeschlagen") + (r.isEmpty ? "" : ": " + r)
        case .rejected(let r): return L("rejected", "abgelehnt") + (r.isEmpty ? "" : ": " + r)
        }
    }
}

extension View {
    /// Opens the answer of the command just sent (the id `send` returned; nil: nothing was sent).
    func remoteAnswer(_ id: Binding<String?>) -> some View {
        navigationDestination(isPresented: Binding(get: { id.wrappedValue != nil }, set: { if !$0 { id.wrappedValue = nil } })) {
            if let i = id.wrappedValue { RemoteResultView(entryID: i) }
        }
    }
}

/// The answer of one command: searchable, copyable and shareable (masked).
struct RemoteResultView: View {
    let entryID: String
    @ObservedObject private var box = RemoteOutbox.shared
    @State private var query = ""
    var body: some View {
        let e = box.log.entries.first { $0.id == entryID }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let e { Text(RemoteRow.label(e, silent: box.log.silent(e))).font(.headline)
                    if !e.state.finished { ProgressView() }
                    Text(RemoteLog.shown(e.output, query: query)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .searchable(text: $query)
        // The answer may have come since the watching ended: asked again on opening and on pulling down.
        .task { box.refresh(); box.watch() }
        .refreshable { box.refresh() }
        .navigationTitle(e?.title ?? "")
        .toolbar { if let o = e?.output { ShareLink(item: o).managedShare() } }
    }
}

struct RemoteSessionsView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    @State private var listID: String?
    @State private var target: RemoteRows.Row?
    @State private var text = ""
    @State private var confirmStop: RemoteRows.Row?
    @State private var answer: String?
    /// The answer to "snippets.list": the person's own replies, offered under the message field.
    @State private var snippetsID: String?
    private var snippets: [String] {
        let out = box.log.entries.first { $0.id == snippetsID }?.output
        return ReplySnippets.parse(out.map { Data($0.utf8) })
    }
    var body: some View {
        let list = box.log.entries.first { $0.id == listID }
        let rows = RemoteRows.parse(list?.output)
        List {
            Section {
                Button(L("Load the list", "Liste laden")) { Task { listID = await box.send("session.list", title: L("Sessions", "Sessions")) } }
                if let list, list.stateName != "done" { RemoteRow(entry: list) }
                Button(L("Load your reply snippets", "Antwort-Bausteine laden")) { Task { snippetsID = await box.send("snippets.list", title: L("Reply snippets", "Antwort-Bausteine")) } }
            }
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { r in
                        VStack(alignment: .leading) { Text(r.title); if !r.detail.isEmpty { Text(r.detail).font(.caption).foregroundStyle(.secondary) } }
                            .swipeActions { Button(L("Stop", "Stoppen"), role: .destructive) { confirmStop = r }
                                            Button(L("Message", "Nachricht")) { target = r }.tint(.blue) }
                            .contextMenu { Button(L("Show", "Anzeigen")) { Task { answer = await box.send("session.show", ["session": r.id], title: r.title) } } }
                    }
                } footer: { Text(L("Swipe a row: message or stop. Hold: show. Face ID is asked before each.", "Zeile wischen: Nachricht oder Stopp. Halten: anzeigen. Vor jedem wird Face ID gefragt.")) }
            }
            if let e = box.problem { Section { Text(e).foregroundStyle(Color.errorText) } }
        }
        .navigationTitle(L("Sessions", "Sessions"))
        .remoteAnswer($answer)
        .alert(L("Message to the session", "Nachricht an die Session"), isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } })) {
            TextField(L("Text", "Text"), text: $text)
            // One tap sends the snippet as it is; Face ID is asked as for any message.
            ForEach(snippets.prefix(5), id: \.self) { s in
                Button(s) {
                    if let t = target { Task { if let id = await box.send("session.send", ["session": t.id, "text": s], title: t.title) { answer = id } } }
                    target = nil
                }
            }
            Button(L("Send", "Senden")) {
                if let t = target, !text.isEmpty {
                    let m = text
                    Task {
                        if let id = await box.send("session.send", ["session": t.id, "text": m], title: t.title) { answer = id; text = "" }
                        // Face ID canceled or refused: the message is offered again, not lost.
                        else { target = t }
                    }
                }
                target = nil
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { text = ""; target = nil }
        }
        .confirmationDialog(L("Ask this session to stop?", "Diese Session bitten zu stoppen?"), isPresented: Binding(get: { confirmStop != nil }, set: { if !$0 { confirmStop = nil } }), titleVisibility: .visible) {
            Button(L("Stop", "Stoppen"), role: .destructive) { if let t = confirmStop { Task { answer = await box.send("session.stop", ["session": t.id], title: t.title) } }; confirmStop = nil }
        }
    }
}

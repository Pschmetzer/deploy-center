// Deploy Center for iPhone — Settings → "Mac remote": pairing, what the Mac allows, the commands and their answers (docs/REMOTE.md).
import SwiftUI
import UIKit

struct RemoteView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    private let reads: [(String, String, String)] = [
        ("status", "Status", "Status"), ("changed", "Waiting to go live", "Wartet auf Live"), ("prs", "Pull requests", "Pull Requests"),
        ("jobs", "Background jobs", "Hintergrund-Jobs"), ("freeze.status", "Deploy window", "Deploy-Fenster"), ("speed.status", "Speed mode", "Speed-Modus"),
    ]

    var body: some View {
        List {
            Section {
                if let t = box.macSeen {
                    LabeledContent(L("Mac last seen", "Mac zuletzt gesehen")) { Text(t, style: .relative) }
                    ForEach(["read", "session", "start", "ops", "dev", "build", "live", "shell"], id: \.self) { c in
                        LabeledContent(c) { Text((box.macClasses[c] ?? false) ? L("on", "an") : L("off", "aus")).foregroundStyle(.secondary) }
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
                Button(L("Test the connection", "Verbindung testen")) { Task { await box.send("status", title: L("Test", "Test")) } }
            } header: { Text(L("Pairing", "Kopplung")) }
            Section(L("Look", "Ansehen")) {
                ForEach(reads, id: \.0) { r in Button(L(r.1, r.2)) { Task { await box.send(r.0, title: L(r.1, r.2)) } } }
            }
            Section(L("Claude sessions", "Claude-Sessions")) {
                NavigationLink(L("Sessions on the Mac", "Sessions auf dem Mac")) { RemoteSessionsView() }
                NavigationLink(L("Start a new session", "Neue Session starten")) { RemoteNewSessionView() }
            }
            Section(L("Troubleshooting and more", "Fehlersuche und mehr")) {
                Button { Task { await box.send("diagnose", title: L("Diagnostic bundle", "Diagnose-Paket")) } } label: {
                    Label(L("Diagnostic bundle (emergency)", "Diagnose-Paket (Notfall)"), systemImage: "stethoscope")
                }
                NavigationLink(L("All commands", "Alle Befehle")) { RemoteCommandsView() }
                NavigationLink(L("Terminal", "Terminal")) { RemoteTerminalView() }
                NavigationLink(L("Mac screen", "Mac-Bildschirm")) { RemoteScreenView() }
            }
            if let e = box.problem { Section { Text(e).foregroundStyle(.red) } }
            Section(L("Sent", "Gesendet")) {
                if box.log.entries.isEmpty { Text(L("Nothing sent yet.", "Noch nichts gesendet.")).foregroundStyle(.secondary) }
                ForEach(box.log.entries) { e in NavigationLink { RemoteResultView(entryID: e.id) } label: { RemoteRow(entry: e) } }
            }
        }
        .navigationTitle(L("Mac remote", "Mac fernsteuern"))
        .task { box.refresh(); box.watch() }
        .refreshable { box.refresh() }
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

/// The answer of one command: searchable, copyable and shareable (masked).
struct RemoteResultView: View {
    let entryID: String
    @ObservedObject private var box = RemoteOutbox.shared
    @State private var query = ""
    var body: some View {
        let e = box.log.entries.first { $0.id == entryID }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let e { Text(RemoteRow.label(e, silent: false)).font(.headline)
                    Text(RemoteLog.shown(e.output, query: query)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .searchable(text: $query)
        .navigationTitle(e?.title ?? "")
        .toolbar { if let o = e?.output { ShareLink(item: o) } }
    }
}

struct RemoteSessionsView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    @State private var listID: String?
    @State private var target: RemoteRows.Row?
    @State private var text = ""
    @State private var confirmStop: RemoteRows.Row?
    var body: some View {
        let rows = RemoteRows.parse(box.log.entries.first { $0.id == listID }?.output)
        List {
            Section { Button(L("Load the list", "Liste laden")) { Task { listID = await box.send("session.list", title: L("Sessions", "Sessions")) } } }
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { r in
                        VStack(alignment: .leading) { Text(r.title); if !r.detail.isEmpty { Text(r.detail).font(.caption).foregroundStyle(.secondary) } }
                            .swipeActions { Button(L("Stop", "Stoppen"), role: .destructive) { confirmStop = r }
                                            Button(L("Message", "Nachricht")) { target = r }.tint(.blue) }
                            .contextMenu { Button(L("Show", "Anzeigen")) { Task { await box.send("session.show", ["session": r.id], title: r.title) } } }
                    }
                } footer: { Text(L("Swipe a row: message or stop. Hold: show. Face ID is asked before each.", "Zeile wischen: Nachricht oder Stopp. Halten: anzeigen. Vor jedem wird Face ID gefragt.")) }
            }
            if let e = box.problem { Section { Text(e).foregroundStyle(.red) } }
        }
        .navigationTitle(L("Sessions", "Sessions"))
        .alert(L("Message to the session", "Nachricht an die Session"), isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } })) {
            TextField(L("Text", "Text"), text: $text)
            Button(L("Send", "Senden")) { if let t = target, !text.isEmpty { let m = text; Task { await box.send("session.send", ["session": t.id, "text": m], title: t.title) } }; text = ""; target = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { text = ""; target = nil }
        }
        .confirmationDialog(L("Ask this session to stop?", "Diese Session bitten zu stoppen?"), isPresented: Binding(get: { confirmStop != nil }, set: { if !$0 { confirmStop = nil } }), titleVisibility: .visible) {
            Button(L("Stop", "Stoppen"), role: .destructive) { if let t = confirmStop { Task { await box.send("session.stop", ["session": t.id], title: t.title) } }; confirmStop = nil }
        }
    }
}

/// Package 9: a new Claude session on the Mac or in the cloud with a dictated order (the keyboard's microphone fills the field).
/// The repo is a folder name of `deploys repos`; the class `start` is off on the Mac until the person switches it on.
struct RemoteNewSessionView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    @State private var repo = ""
    @State private var place = "cloud"
    @State private var model = "sonnet"
    @State private var text = ""
    @State private var confirm = false
    private var ready: Bool { RemoteCommand.shapeOK("repo", repo) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.unicodeScalars.count <= 2000 }
    var body: some View {
        Form {
            Section(L("Repo", "Repo")) {
                TextField(L("Folder name of the repo", "Ordnername des Repos"), text: $repo).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section(L("Where and how", "Wo und womit")) {
                Picker(L("Where", "Wo"), selection: $place) { Text(L("Cloud", "Cloud")).tag("cloud"); Text(L("This Mac", "Dieser Mac")).tag("local") }.pickerStyle(.segmented)
                Picker(L("Model", "Modell"), selection: $model) { Text("Haiku").tag("haiku"); Text("Sonnet").tag("sonnet"); Text("Opus").tag("opus") }.pickerStyle(.segmented)
            }
            Section {
                TextField(L("The order (tap the microphone on the keyboard to dictate)", "Der Auftrag (zum Diktieren das Mikrofon der Tastatur tippen)"), text: $text, axis: .vertical).lineLimit(4...12)
            } footer: { Text(L("It opens a branch and a pull request; nothing is merged or deployed. A session on the Mac starts only while the load is green.",
                               "Es entsteht ein Branch und ein Pull Request; nichts wird gemergt oder deployt. Eine Session am Mac startet nur bei grüner Last.")) }
            Section { Button(L("Start", "Starten")) { confirm = true }.disabled(!ready) }
            if let e = box.problem { Section { Text(e).foregroundStyle(.red) } }
        }
        .navigationTitle(L("New session", "Neue Session"))
        .confirmationDialog(L("Start this session?", "Diese Session starten?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("Start", "Starten")) {
                let args = ["repo": repo, "place": place, "model": model, "text": text]
                Task { if await box.send("session.new", args, title: L("New session: ", "Neue Session: ") + repo) != nil { text = "" } }
            }
        }
    }
}

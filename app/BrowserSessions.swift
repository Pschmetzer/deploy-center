// Deploy Center — the browser's session panel: Claude's cloud sessions of the signed-in account (open in a tab, archive)
// and the Claude Code sessions on this Mac (send a message, ask to stop). It only calls what already exists:
// CloudCleaner (the claude.ai list and its "Archive") and SessionControlStore (`deploys control`). Nothing happens
// without a click; a cloud session is written to and stopped in its own tab on claude.ai.

import SwiftUI

struct BrowserSessionsPanel: View {
    @ObservedObject var browser = AppBrowser.shared
    @ObservedObject var cleaner = CloudCleaner.shared
    @ObservedObject var local = SessionControlStore.shared
    @State private var rows: [CloudCleanerRow] = []
    @State private var loading = false
    @State private var loadToken = 0
    @State private var cloudNote: String?
    @State private var drafts: [String: String] = [:]

    private var account: String? {
        browser.account ?? cleaner.accounts.first(where: { cleaner.signedIn($0.id) })?.id
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("Cloud sessions", "Cloud-Sitzungen")).font(.headline)
                    Spacer()
                    if loading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                    Button(L("Load", "Laden")) { Task { await load() } }.disabled(loading)
                }
                if let cloudNote { Text(cloudNote).font(.caption).foregroundStyle(.secondary) }
                ForEach(rows, id: \.id) { cloudRow($0) }
                Divider()
                HStack {
                    Text(L("On this Mac", "Auf diesem Mac")).font(.headline)
                    Spacer()
                    Button(L("Reload", "Neu laden")) { Task { await local.refresh() } }
                }
                if local.live.isEmpty { Text(L("No running session.", "Keine laufende Sitzung.")).font(.caption).foregroundStyle(.secondary) }
                ForEach(local.live) { localRow($0) }
                if let m = local.message { Text(m).font(.caption).foregroundStyle(.secondary) }
            }
            .controlSize(.small)
            .padding(10)
        }
        .task { await local.refresh() }
        // Another account is another list: nothing of the old one stays, and a scan still running for it is dropped.
        .onChange(of: account) { _, _ in loadToken += 1; rows = []; cloudNote = nil; loading = false }
    }

    private func cloudRow(_ r: CloudCleanerRow) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(Demo.mask(r.title)).lineLimit(1)
                Text(Demo.mask(r.lines.dropFirst().joined(separator: " · "))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(L("Open", "Öffnen")) {
                if let u = URL(string: "https://claude.ai/code/" + r.id) { browser.show(u) }
            }
            Button { Task { await archive(r) } } label: { Image(systemName: "archivebox") }
                .disabled(loading)
                .help(L("Archive", "Archivieren")).accessibilityLabel(L("Archive", "Archivieren"))
        }
    }

    private func localRow(_ s: ControlSession) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(Demo.mask(s.folder)).lineLimit(1)
                Text(s.state).font(.caption).foregroundStyle(s.stuck ? Color.orange : Color.secondary)
                Spacer()
                Button(L("Stop", "Stoppen")) { Task { await local.stop(s) } }
            }
            HStack {
                TextField(L("Message", "Nachricht"), text: Binding(get: { drafts[s.session] ?? "" }, set: { drafts[s.session] = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await send(s) } }
                Button(L("Send", "Senden")) { Task { await send(s) } }
                    .disabled((drafts[s.session] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func send(_ s: ControlSession) async {
        let text = (drafts[s.session] ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if await local.send(s, text: text) { drafts[s.session] = "" }
    }

    private func load() async {
        cloudNote = nil
        guard let account else {
            cloudNote = L("Sign in once: open “Claude Code” above.", "Einmal anmelden: oben „Claude Code“ öffnen."); return
        }
        loadToken += 1; let token = loadToken
        rows = []
        loading = true
        let scan = await cleaner.scanOnly(account)
        guard token == loadToken else { return }   // another account or a newer load took over
        loading = false
        guard let scan else {
            cloudNote = cleaner.state.accounts[account]?.lastError ?? L("The list could not be read.", "Die Liste ließ sich nicht lesen."); return
        }
        rows = scan.rows
        if rows.isEmpty { cloudNote = L("No cloud sessions found.", "Keine Cloud-Sitzungen gefunden.") }
    }

    private func archive(_ r: CloudCleanerRow) async {
        guard let account else { return }
        loading = true
        let result = await cleaner.archiveOne(account, session: r.id)
        loading = false
        if result == "archived" { rows.removeAll { $0.id == r.id }; cloudNote = L("Archived.", "Archiviert.") }
        else { cloudNote = L("Not archived: ", "Nicht archiviert: ") + result }
    }
}

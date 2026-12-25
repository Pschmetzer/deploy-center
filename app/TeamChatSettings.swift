// Deploy Center — Settings > Team: deploys posted to Slack, Teams or Discord (`deploys team-chat`). Off until switched
// on. The webhook address goes to the script on standard input, is kept in a file (chmod 600) and is never shown.

import SwiftUI

/// `deploys team-chat status --json`.
struct TeamChatStatus: Decodable {
    let set: Bool
    let kind: String?
    let on: Bool

    var savedText: String {
        guard set else { return L("No address saved yet.", "Noch keine Adresse gespeichert.") }
        let name: String
        switch kind {
        case "slack": name = "Slack"
        case "teams": name = "Teams"
        case "discord": name = "Discord"
        default: name = L("other service", "anderer Dienst")
        }
        return L("An address is saved (\(name)). It is not shown again.", "Eine Adresse ist gespeichert (\(name)). Sie wird nicht mehr angezeigt.")
    }
}

struct TeamChatSettings: View {
    @State private var status: TeamChatStatus?
    @State private var address = ""
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false

    private var lang: String { L("en", "de") }

    var body: some View {
        Section {
            Toggle(L("Post live, failed and rolled back deploys", "Live gegangene, fehlgeschlagene und zurückgerollte Deploys melden"),
                   isOn: Binding(get: { status?.on ?? false }, set: { v in
                       Task { await run(v ? ["team-chat", "on", "--lang", lang] : ["team-chat", "off"]) }
                   }))
                .disabled(busy || status == nil || status?.set != true && status?.on != true)
            SecureField(L("Webhook address", "Webhook-Adresse"), text: $address, prompt: Text(verbatim: "https://…"))
                .onSubmit { save() }
            HStack {
                Button(L("Save address", "Adresse speichern")) { save() }.disabled(busy || address.isEmpty)
                Button(L("Send test", "Test senden")) { Task { await run(["team-chat", "test", "--lang", lang]) } }
                    .disabled(busy || status?.set != true)
                Button(L("Remove address", "Adresse entfernen"), role: .destructive) { Task { await run(["team-chat", "url", "--clear"]) } }
                    .disabled(busy || status?.set != true)
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            if let status { Text(status.savedText).font(.caption).foregroundStyle(.secondary) }
            if let message { Text(message).font(.caption).foregroundStyle(failed ? Color.warningText : Color.secondary).textSelection(.enabled) }
            Text(L("Create an incoming webhook in Slack, Teams or Discord and paste its address here. Every 5 minutes, while this Mac is awake, new deploys from the history are posted. Nothing is deployed.",
                   "Erstelle in Slack, Teams oder Discord einen Incoming Webhook und füge seine Adresse hier ein. Alle 5 Minuten, solange der Mac wach ist, werden neue Deploys aus dem Verlauf gemeldet. Es wird nichts deployt."))
                .font(.caption).foregroundStyle(.secondary)
        } header: {
            Text(L("Team chat", "Team-Chat"))
        }
        .task { await reload() }
    }

    private func reload() async {
        status = try? await Tool.json(["team-chat", "status", "--json"], as: TeamChatStatus.self, timeout: 30)
    }

    private func save() {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !busy else { return }
        Task { if await run(["team-chat", "url"], stdin: value + "\n") { address = "" } }
    }

    @discardableResult
    private func run(_ args: [String], stdin: String? = nil) async -> Bool {
        busy = true; defer { busy = false }
        var ok = true
        do {
            let out = try await Tool.run(args, stdin: stdin, timeout: 90)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init); failed = false
        } catch { message = (error as? ToolError)?.message ?? error.localizedDescription; failed = true; ok = false }
        await reload()
        return ok
    }
}

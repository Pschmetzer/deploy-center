// Deploy Center — What starts with the Mac (`deploys login-items`, lib/x-login-items.sh): launch agents, daemons and
// app login items with their memory, and a switch for the ones of this user. A card in Settings → General. Daemons and
// app login items are switched in System Settings; nothing here asks for an administrator.

import AppKit
import SwiftUI

struct StartupItemsReport: Decodable, Equatable {
    struct Item: Decodable, Equatable {
        let label: String
        let name: String
        let app: String
        let type: String
        let enabled: Bool
        let running: Bool
        let mb: Int?
        let cpu: Double?
        let switchable: Bool
        var id: String { type + ":" + label }
    }
    let items: [Item]
    let notes: [String]

    /// What `deploys login-items --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> StartupItemsReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(StartupItemsReport.self, from: data)
    }

    /// The kind of an entry, in words. Pure.
    static func kind(_ i: Item) -> String {
        switch i.type {
        case "user-agent": return L("your agent", "eigener Agent")
        case "global-agent": return L("agent for all users", "Agent für alle Benutzer")
        case "daemon": return L("system daemon", "System-Daemon")
        case "app-agent": return L("agent inside an app", "Agent in einer App")
        case "login-item": return L("login item", "Anmeldeobjekt")
        default: return L("background item", "Hintergrundobjekt")
        }
    }

    /// "system daemon · 120 MB · 0.5 % CPU". Pure.
    static func line(_ i: Item) -> String {
        var parts = [kind(i)]
        if i.running {
            if let m = i.mb { parts.append("\(m) MB") }
            if let c = i.cpu { parts.append(String(format: "%.1f %% CPU", c)) }
            if i.mb == nil { parts.append(L("running", "läuft")) }
        }
        return parts.joined(separator: " · ")
    }
}

struct StartupItemsCard: View {
    @State private var report: StartupItemsReport?
    @State private var busy = false
    @State private var message: String?
    @State private var failed: String?

    var body: some View {
        Section(L("Starts with the Mac", "Startet mit dem Mac")) {
            HStack {
                Text(L("Login items, agents and daemons, with what they use. Switching one off can be undone here.",
                       "Anmeldeobjekte, Agenten und Daemons mit ihrem Verbrauch. Ausschalten lässt sich hier rückgängig machen."))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Show", "Anzeigen")) { Task { await load() } }.disabled(busy)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the list. In the terminal: deploys login-items", "Die Liste ließ sich nicht lesen. Im Terminal: deploys login-items"), why: why) { await load() }
            }
            if let message { Text(message).font(.caption).foregroundStyle(Color.warningText) }
            ForEach(report?.items ?? [], id: \.id) { i in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Demo.mask(i.name)).font(.callout)
                        Text(Demo.mask(i.label) + " · " + StartupItemsReport.line(i)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    if i.switchable {
                        Toggle("", isOn: Binding(get: { i.enabled }, set: { on in Task { await set(i.label, on) } }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(busy)
                            .accessibilityLabel(i.name)
                    } else {
                        Button(L("System Settings", "Systemeinstellungen")) { openSettings() }.font(.caption)
                    }
                }
            }
            ForEach(report?.notes ?? [], id: \.self) { n in Text(n).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(u) }
    }

    private func load() async {
        busy = true; defer { busy = false }
        let a = await Tool.answer(["login-items", "--json"], timeout: 60)
        let r = StartupItemsReport.parse(a.data)
        report = r; message = nil
        failed = r == nil ? a.why : nil
    }

    private func set(_ label: String, _ on: Bool) async {
        busy = true
        let ok = (try? await Tool.run(["login-items", on ? "on" : "off", label, "--yes"], timeout: 60)) != nil
        await load()
        if !ok { message = L("Switching did not work: \(label)", "Umschalten hat nicht geklappt: \(label)") }
    }
}

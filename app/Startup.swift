// Deploy Center — Window "Startup Items": the launch agents and daemons macOS starts by itself, from
// `deploys startup --json` (lib/x-startup.sh). Read on opening and on "Check again" only. Switching needs a click
// and a confirmation; daemons need root, so only their command is shown to copy.

import AppKit
import SwiftUI

struct StartupItem: Decodable, Identifiable, Equatable {
    let label: String
    let kind: String
    let plist: String
    let program: String
    let app: String
    let disabled: Bool
    let running: Bool?
    let protected: Bool
    let security: Bool
    var advice: String? = nil
    var id: String { kind + "/" + label }
}

struct StartupList: Decodable { let items: [StartupItem] }
private struct StartupAnswer: Decodable { let changed: Bool; let command: String? }

struct StartupItemsView: View {
    @State private var items: [StartupItem] = []
    @State private var busy = false
    @State private var error: String?
    @State private var note: String?
    @State private var asking: StartupItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("What macOS starts by itself. Switching off keeps the file; you can switch it on again. Login items of apps: System Settings, General, Login Items.",
                   "Was macOS von selbst startet. Abschalten behält die Datei; du kannst es wieder einschalten. Anmeldeobjekte von Apps: Systemeinstellungen, Allgemein, Anmeldeobjekte."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = error { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            if let n = note { Text(n).font(.callout.monospaced()).textSelection(.enabled) }
            List(items.filter { !$0.protected }.sorted { !($0.disabled || ($0.advice ?? "").isEmpty) && ($1.disabled || ($1.advice ?? "").isEmpty) }) { i in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(i.label)).lineLimit(1).truncationMode(.middle)
                        Text(detail(i)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(i.disabled ? L("Switch on", "Einschalten") : L("Switch off", "Abschalten")) { asking = i }
                        .disabled(busy)
                }
            }
            HStack {
                Button(L("Check again", "Neu prüfen")) { Task { await load() } }.disabled(busy)
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 480)
        .task { await load() }
        .alert(L("Change this startup item?", "Diesen Startdienst ändern?"), isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { i in
            Button(i.disabled ? L("Switch on", "Einschalten") : L("Switch off", "Abschalten"), role: i.security && !i.disabled ? .destructive : nil) { Task { await change(i) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { i in
            Text(i.security && !i.disabled
                 ? L("\(i.label) looks like a security, VPN or management tool. Switching it off can weaken protection.",
                     "\(i.label) sieht nach einem Sicherheits-, VPN- oder Verwaltungswerkzeug aus. Abschalten kann den Schutz schwächen.").replacingOccurrences(of: i.label, with: Demo.mask(i.label))
                 : Demo.mask(i.label))
        }
    }

    private func detail(_ i: StartupItem) -> String {
        var parts = [i.kind == "daemon" ? L("system service (needs admin)", "Systemdienst (braucht Admin)") : L("for this login", "für diese Anmeldung")]
        if !i.app.isEmpty { parts.append(Demo.mask(i.app)) }
        parts.append(i.disabled ? L("off", "aus") : i.running == true ? L("running", "läuft") : L("on", "an"))
        if !i.disabled, i.advice == "leftover" { parts.append(L("recommended off: its program is gone", "Empfehlung aus: das Programm fehlt")) }
        if !i.disabled, i.advice == "updater" { parts.append(L("recommended off: update checker", "Empfehlung aus: Update-Prüfer")) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        busy = true; defer { busy = false }
        do { items = try await Tool.json(["startup", "--json"], as: StartupList.self, timeout: 120).items; error = nil }
        catch { self.error = "\(error.localizedDescription)" }
    }

    private func change(_ i: StartupItem) async {
        busy = true; note = nil
        var failed: String?
        do {
            var args = ["startup", i.disabled ? "on" : "off", i.label, "--yes", "--json"]
            if i.security && !i.disabled { args.append("--force") }
            let a = try await Tool.json(args, as: StartupAnswer.self, timeout: 60)
            note = a.command
        } catch { failed = "\(error.localizedDescription)" }
        busy = false
        await load()
        // After the reload, which clears the error line: the failed switch has to stay said.
        if let failed { error = failed }
    }
}

/// Deploy menu → "Startup Items …".
struct StartupItemsCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(L("Startup Items …", "Startdienste …")) { openWindow(id: "startup"); NSApp.activate(ignoringOtherApps: true) }
        }
    }
}

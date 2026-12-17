import AppKit
import SwiftUI

/// `deploys apple --json`: the App Store Connect data iPhone app uploads need (lib/x-apple.sh), saved once.
struct AppleSetupState: Decodable, Equatable {
    let teamId: String
    let keyId: String
    let issuerId: String
    let keyPath: String
    let keyFound: Bool
    let ready: Bool
}

/// The menu lines for it: what is saved, what is missing, and a button for each missing piece. The key file is copied
/// by the CLI to ~/.appstoreconnect/private_keys (mode 600); nothing here reads or shows its content.
struct AppleSetupMenuSection: View {
    @State private var state: AppleSetupState?

    var body: some View {
        Menu(title) {
            if let s = state {
                Text(L("Team: ", "Team: ") + (s.teamId.isEmpty ? "—" : s.teamId))
                Text(L("API key: ", "API-Schlüssel: ") + (s.keyFound ? s.keyId : "—"))
                Text(L("Issuer ID: ", "Issuer-ID: ") + (s.issuerId.isEmpty ? "—" : s.issuerId))
                Divider()
            }
            Button(L("Choose API key (AuthKey_….p8) …", "API-Schlüssel wählen (AuthKey_….p8) …")) { chooseKey() }
            Button(L("Enter issuer ID …", "Issuer-ID eingeben …")) { ask(field: "issuer", L("Issuer ID", "Issuer-ID"),
                L("App Store Connect → Users and Access → Integrations → App Store Connect API, above the key list.",
                  "App Store Connect → Benutzer und Zugriff → Integrationen → App Store Connect API, über der Schlüsselliste.")) }
            Button(L("Enter team ID …", "Team-ID eingeben …")) { ask(field: "team", L("Team ID", "Team-ID"),
                L("10 characters, App Store Connect → Membership.", "10 Zeichen, App Store Connect → Mitgliedschaft.")) }
            Divider()
            Button(L("Open App Store Connect keys", "App-Store-Connect-Schlüssel öffnen")) {
                if let u = URL(string: "https://appstoreconnect.apple.com/access/integrations/api") { NSWorkspace.shared.open(u) }
            }
            Text(L("Then: ios/build.sh --archive && ios/build.sh --upload. Guide: docs/APP-STORE.md",
                   "Dann: ios/build.sh --archive && ios/build.sh --upload. Anleitung: docs/APP-STORE.md")).font(.caption)
        }
        .task { await refresh() }
    }

    private var title: String {
        guard let s = state else { return L("iPhone apps: Apple data", "iPhone-Apps: Apple-Daten") }
        return s.ready ? L("iPhone apps: Apple data ✓", "iPhone-Apps: Apple-Daten ✓")
                       : L("iPhone apps: Apple data incomplete", "iPhone-Apps: Apple-Daten unvollständig")
    }

    private func refresh() async {
        state = try? await Tool.json(["apple", "status", "--json"], as: AppleSetupState.self, timeout: 15)
    }

    private func run(_ args: [String]) {
        Task {
            do { _ = try await Tool.run(["apple"] + args, timeout: 20) } catch { NSSound.beep() }
            await refresh()
        }
    }

    private func chooseKey() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        p.message = L("The .p8 file App Store Connect gave you. It is copied, not moved.",
                      "Die .p8-Datei aus App Store Connect. Sie wird kopiert, nicht verschoben.")
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { run(["import-key", u.path]) }
    }

    private func ask(field: String, _ label: String, _ hint: String) {
        let a = NSAlert()
        a.messageText = label
        a.informativeText = hint
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        a.accessoryView = f
        a.addButton(withTitle: L("Save", "Speichern"))
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn {
            let v = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { run(["set", field, v]) }
        }
    }
}

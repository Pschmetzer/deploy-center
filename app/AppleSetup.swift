import AppKit
import SwiftUI

/// The App Store Connect data iPhone app uploads need (lib/x-apple.sh), saved once in apple.json.
struct AppleSetupState: Equatable {
    var teamId = "", keyId = "", issuerId = "", keyPath = ""
    var keyFound = false
    var ready: Bool { !teamId.isEmpty && !keyId.isEmpty && !issuerId.isEmpty && keyFound }

    static var file: URL {
        let dir = ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys")
        return dir.appendingPathComponent("apple.json")
    }

    /// What is saved; nil while nothing is. Read directly and at once, so the menu knows without a script call
    /// whether to show its entry. The CLI alone writes the file.
    static func saved(_ file: URL = file) -> AppleSetupState? {
        guard let data = try? Data(contentsOf: file),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let text = { (k: String) in o[k] as? String ?? "" }
        var s = AppleSetupState(teamId: text("teamId"), keyId: text("keyId"), issuerId: text("issuerId"), keyPath: text("keyPath"))
        guard !(s.teamId + s.keyId + s.issuerId + s.keyPath).isEmpty else { return nil }
        s.keyFound = !s.keyPath.isEmpty && FileManager.default.fileExists(atPath: s.keyPath)
        return s
    }

    var lines: [(label: String, value: String)] {
        [(L("Team ID", "Team-ID"), teamId.isEmpty ? "—" : Demo.mask(teamId)),
         (L("API key", "API-Schlüssel"), keyFound ? Demo.mask(keyId) : "—"),
         (L("Issuer ID", "Issuer-ID"), issuerId.isEmpty ? "—" : Demo.mask(issuerId))]
    }
}

/// The menu entry, only for a Mac that has Apple data saved: what is there, and the way to Settings.
struct AppleSetupMenuSection: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if let s = AppleSetupState.saved() {
            Menu(s.ready ? L("iPhone apps: Apple data ✓", "iPhone-Apps: Apple-Daten ✓")
                         : L("iPhone apps: Apple data incomplete", "iPhone-Apps: Apple-Daten unvollständig")) {
                ForEach(s.lines, id: \.label) { Text($0.label + ": " + $0.value) }
                Divider()
                Button(L("Set up in Settings …", "In den Einstellungen einrichten …")) {
                    SettingsNav.prepare(.iphone, anchor: "apple")
                    NSApp.activate(ignoringOtherApps: true); openSettings()
                }
            }
        }
    }
}

/// Settings → iPhone: saves each piece through `deploys apple` and shows what the script says when it refuses.
/// The key file is copied by the CLI to ~/.appstoreconnect/private_keys (mode 600); nothing here reads or shows its content.
struct AppleSetupSettings: View {
    @State private var state: AppleSetupState?
    @State private var failure: String?
    @State private var saving = false

    var body: some View {
        Section {
            if let s = state {
                ForEach(s.lines, id: \.label) { line in
                    LabeledContent(line.label) { Text(line.value).textSelection(.enabled) }
                }
                Text(s.ready ? L("Complete.", "Vollständig.") : L("Incomplete: add the missing values below.", "Unvollständig: Ergänze unten die fehlenden Werte."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L("Nothing saved yet. Only needed if you upload iPhone apps to App Store Connect.",
                       "Noch nichts gespeichert. Nur nötig, wenn du iPhone-Apps zu App Store Connect hochlädst."))
                    .foregroundStyle(.secondary)
            }
            Button(L("Choose API key (AuthKey_….p8) …", "API-Schlüssel wählen (AuthKey_….p8) …")) { chooseKey() }.disabled(saving)
            Button(L("Enter issuer ID …", "Issuer-ID eingeben …")) { ask(field: "issuer", L("Issuer ID", "Issuer-ID"),
                L("App Store Connect → Users and Access → Integrations → App Store Connect API, above the key list.",
                  "App Store Connect → Benutzer und Zugriff → Integrationen → App Store Connect API, über der Schlüsselliste.")) }.disabled(saving)
            Button(L("Enter team ID …", "Team-ID eingeben …")) { ask(field: "team", L("Team ID", "Team-ID"),
                L("10 characters, App Store Connect → Membership.", "10 Zeichen, App Store Connect → Mitgliedschaft.")) }.disabled(saving)
            Button(L("Open App Store Connect keys", "App-Store-Connect-Schlüssel öffnen")) {
                if let u = URL(string: "https://appstoreconnect.apple.com/access/integrations/api") { NSWorkspace.shared.open(u) }
            }
            if saving { ProgressView().controlSize(.small).accessibilityLabel(L("Saving", "Speichert")) }
            if let failure { ErrorText(failure) }
        } header: {
            Text(L("iPhone app uploads (Apple data)", "iPhone-Apps hochladen (Apple-Daten)"))
        } footer: {
            Text(L("Saved once on this Mac. A build script gets the upload flags from “deploys apple flags”.",
                   "Einmal auf diesem Mac gespeichert. Ein Build-Skript holt sich die Upload-Optionen mit „deploys apple flags“."))
        }
        .onAppear { state = AppleSetupState.saved() }
    }

    private func run(_ args: [String]) {
        saving = true; failure = nil
        Task {
            failure = await Self.save(args)
            state = AppleSetupState.saved()
            saving = false
        }
    }

    /// `deploys apple …`; nil when it saved, else what the script said.
    static func save(_ args: [String]) async -> String? {
        do { _ = try await Tool.run(["apple"] + args, timeout: 20); return nil } catch { return error.localizedDescription }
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
        f.setAccessibilityLabel(label)
        a.accessoryView = f
        a.addButton(withTitle: L("Save", "Speichern"))
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.window.initialFirstResponder = f
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn {
            let v = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { run(["set", field, v]) }
        }
    }
}

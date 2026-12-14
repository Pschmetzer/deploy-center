// Deploy Center — Settings > General: this Mac's settings as one file, without keys, to set up a second Mac
// or a new installation. The script writes its own files (`deploys settings export`); the app adds its options.

import SwiftUI
import AppKit

enum SettingsTransfer {
    static let prefsKey = "appPreferences"

    /// The options that travel: what the tabs can reset. Never the safety and privacy switches, never held notes.
    static var keys: [String] {
        let skip = Set(SettingsTab.protectedKeys + ["quietHeld"])
        return SettingsTab.allCases.flatMap(\.defaultsKeys).filter { !skip.contains($0) }
    }
    private static func plain(_ v: Any) -> Bool { v is NSNumber || v is String }

    static func preferences(_ d: UserDefaults = .standard) -> [String: Any] {
        var out: [String: Any] = [:]
        for k in keys { if let v = d.object(forKey: k), plain(v) { out[k] = v } }
        return out
    }
    /// The script's export with the app's options added; nil when it is not a settings document.
    static func merged(_ export: Data, preferences: [String: Any]) -> Data? {
        guard var doc = document(export) else { return nil }
        doc[prefsKey] = preferences
        return try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
    }
    static func document(_ data: Data) -> [String: Any]? {
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (doc["deployCenterSettings"] as? Int) == 1 else { return nil }
        return doc
    }
    /// Takes over the known options of a file, only with a fitting type; the number of options set.
    @discardableResult static func apply(_ data: Data, to d: UserDefaults = .standard) -> Int {
        guard let prefs = document(data)?[prefsKey] as? [String: Any] else { return 0 }
        var n = 0
        for k in keys {
            guard let v = prefs[k], plain(v) else { continue }
            if let now = d.object(forKey: k), (now is String) != (v is String) { continue }
            d.set(v, forKey: k); n += 1
        }
        SettingsChoice.snapAll(d)
        return n
    }
}

struct SettingsTransferSection: View {
    @ObservedObject var store: Store
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false
    @State private var pending: Pending?
    struct Pending { let url: URL; let data: Data; let preview: String }

    var body: some View {
        Section(L("Move to another Mac", "Auf einen anderen Mac umziehen")) {
            HStack {
                Button(L("Export settings …", "Einstellungen exportieren …")) { export() }.disabled(busy)
                if !store.observer {
                    Button(L("Import settings …", "Einstellungen importieren …")) { choose() }.disabled(busy)
                }
                if busy { ProgressView().controlSize(.small) }
            }
            Text(L("One file with rules, deploy window, budget and the options of this window. No keys or tokens.",
                   "Eine Datei mit Regeln, Deploy-Fenster, Budget und den Optionen dieses Fensters. Keine Schlüssel oder Tokens."))
                .font(.caption).foregroundStyle(.secondary)
            if let m = message {
                if failed { ErrorText(m) } else { Text(m).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .confirmationDialog(L("Import these settings?", "Diese Einstellungen importieren?"),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { p in
            Button(L("Import", "Importieren")) { apply(p) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { p in
            Text(p.preview)
        }
    }

    private func fail(_ s: String) { message = LogTools.maskSecrets(s); failed = true }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "deploy-center-settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let out = try await Tool.run(["settings", "export"], timeout: 60)
                guard let data = SettingsTransfer.merged(out, preferences: SettingsTransfer.preferences()) else {
                    fail(L("The script's export could not be read.", "Der Export des Skripts ist nicht lesbar.")); return
                }
                try data.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                message = L("Exported.", "Exportiert."); failed = false
            } catch { fail(error.localizedDescription) }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), SettingsTransfer.document(data) != nil else {
            fail(L("This is not a Deploy Center settings file.", "Das ist keine Einstellungsdatei von Deploy Center.")); return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                // Without --yes the script only says what would change.
                let out = String(decoding: try await Tool.run(["settings", "import", url.path], timeout: 60), as: UTF8.self)
                pending = Pending(url: url, data: data, preview: Demo.scrub(LogTools.maskSecrets(out), items: store.allItems))
            } catch { fail(error.localizedDescription) }
        }
    }

    private func apply(_ p: Pending) {
        busy = true
        Task {
            defer { busy = false }
            // Rules and the deploy window may change: the same check as before other risky steps.
            guard await OwnerCheck.confirm(L("import settings", "Einstellungen importieren")) else { return }
            do {
                _ = try await Tool.run(["settings", "import", p.url.path, "--yes"], timeout: 60)
                let n = SettingsTransfer.apply(p.data)
                message = L("Imported (\(n) app options).", "Importiert (\(n) App-Optionen)."); failed = false
            } catch { fail(error.localizedDescription) }
        }
    }
}

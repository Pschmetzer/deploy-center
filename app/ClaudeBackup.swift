// Deploy Center — Put back the last backup of Claude Desktop's configuration (ClaudeConfig.write
// keeps the last ones as `<file>.bak-<time>`). The current file is backed up like at every write.

import SwiftUI

extension ClaudeConfig {
    /// The newest backup among the file names of its folder; the stamp sorts by time. Pure.
    static func newestBackup(of file: String, in names: [String]) -> String? {
        names.filter { $0.hasPrefix(file + ".bak-") }.sorted().last
    }

    static func latestBackup(of path: String) -> String? {
        let real = (path as NSString).resolvingSymlinksInPath as NSString
        let dir = real.deletingLastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return newestBackup(of: real.lastPathComponent, in: names).map { (dir as NSString).appendingPathComponent($0) }
    }

    /// Nothing is written when the backup is not a JSON object: Claude Desktop could not start with it.
    static func restore(_ backup: String, to path: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: backup))
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        try ClaudeFiles.write(data, to: path)
    }
}

struct ClaudeBackupButton: View {
    /// Called after a restore: the settings read the configuration again.
    let restored: @MainActor () async -> Void
    @State private var backup: String?
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        Group {
            if backup != nil {
                Button(L("Restore the last backup of Claude's configuration …", "Letzte Sicherung der Claude-Konfiguration wiederherstellen …")) { restore() }
                    .buttonStyle(.link).font(.caption)
            }
            if let message {
                if failed { ErrorText(message) } else { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .alwaysThere()
        .task { backup = ClaudeConfig.latestBackup(of: ClaudeEnv.desktopConfig) }
    }

    private func restore() {
        guard let backup else { return }
        guard SafeAlert.confirm(L("Restore the backup?", "Sicherung wiederherstellen?"),
                              L("Claude Desktop's configuration goes back to before the last change, including other servers and the deploy switch of that time. The current file is kept as a backup.",
                                "Die Konfiguration von Claude Desktop geht auf den Stand vor der letzten Änderung zurück, samt anderen Servern und dem Deploy-Schalter von damals. Die jetzige Datei bleibt als Sicherung."),
                              action: L("Restore", "Wiederherstellen"), cancel: L("Cancel", "Abbrechen")) else { return }
        Task {
            guard await OwnerCheck.confirm(L("restore Claude's configuration", "die Claude-Konfiguration wiederherstellen")) else { return }
            do {
                try ClaudeConfig.restore(backup, to: ClaudeEnv.desktopConfig)
                failed = false
                message = L("Restored. Restart Claude Desktop to apply it.", "Wiederhergestellt. Starte Claude Desktop neu, damit es wirkt.")
                self.backup = ClaudeConfig.latestBackup(of: ClaudeEnv.desktopConfig)
                await restored()
            } catch let failure {
                failed = true
                message = L("Could not restore: \(failure.localizedDescription)", "Konnte nicht wiederherstellen: \(failure.localizedDescription)")
            }
        }
    }
}

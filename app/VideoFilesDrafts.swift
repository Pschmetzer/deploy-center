// Deploy Center — unsaved changes of the video editor (VideoEditor.swift) survive a crash: written aside shortly after
// a change (in Application Support, never into the cut), offered at the next opening, removed on save or discard.

import AppKit
import CryptoKit

extension VideoProject {
    /// A bare binary (the tests) keeps its drafts in the temporary folder.
    nonisolated static var draftFolder: URL {
        let base = Bundle.main.bundleIdentifier == nil ? FileManager.default.temporaryDirectory
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("app.deploycenter.mac", isDirectory: true)
        return base.appendingPathComponent("video-drafts", isDirectory: true)
    }
    var draftFile: URL {
        Self.draftFolder.appendingPathComponent(SHA256.hash(data: Data(url.path.utf8)).map { String(format: "%02x", $0) }.joined() + ".json")
    }
    private static var drafting: [URL: Task<Void, Never>] = [:]

    /// After each change: the draft follows a second later, and goes when nothing is unsaved.
    func keepDraft() {
        guard dirty else { dropDraft(); return }
        let file = draftFile
        Self.drafting[file]?.cancel()
        Self.drafting[file] = Task {   // holds the cut until then: a recording may end after its window closed
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, dirty else { return }
            try? FileManager.default.createDirectory(at: Self.draftFolder, withIntermediateDirectories: true)
            try? Self.write(whole, to: file)
        }
    }
    func dropDraft() {
        Self.drafting.removeValue(forKey: draftFile)?.cancel()
        try? FileManager.default.removeItem(at: draftFile)
    }

    /// What a crash left unsaved, when it is not what the file already says.
    var draft: [String: Any]? {
        guard readable, let o = Self.read(draftFile), !NSDictionary(dictionary: o).isEqual(to: whole) else { return nil }
        return o
    }
    func offerDraft() {
        guard let o = draft else { if readable { dropDraft() }; return }
        let a = NSAlert()
        a.messageText = L("Bring back unsaved changes?", "Ungesicherte Änderungen zurückholen?")
        a.informativeText = L("The editor ended before this cut was saved. The file itself is unchanged until you save.", "Der Editor wurde beendet, bevor dieser Schnitt gesichert war. Die Datei selbst bleibt bis zum Sichern unverändert.")
        a.addButton(withTitle: L("Bring back", "Zurückholen")); a.addButton(withTitle: L("Discard", "Verwerfen"))
        if a.runModal() == .alertFirstButtonReturn { adopt(o) } else { dropDraft() }
    }
}

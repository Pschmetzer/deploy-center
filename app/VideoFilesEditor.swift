// Deploy Center — what the editor window of the video editor (VideoEditor.swift) offers around the cut's files.

import SwiftUI

extension VideoProject {
    func findMissing() {
        guard let folder = Self.pickFolder(L("Choose a folder that has the missing files", "Einen Ordner mit den fehlenden Dateien wählen")) else { return }
        Task {
            let found = await Task.detached { VideoProject.files(below: folder) }.value
            let n = relink(to: found)
            note = n == 0 ? L("Nothing with the same name is in that folder.", "In dem Ordner liegt nichts mit gleichem Namen.") : L("Linked again: \(n)", "Neu verknüpft: \(n)")
        }
    }
}

/// "Files" in the editor's toolbar.
struct VideoFilesMenu: View {
    @ObservedObject var p: VideoProject

    var body: some View {
        Menu(L("Files", "Dateien")) {
            Button(L("Find missing files …", "Fehlende Dateien suchen …")) { p.findMissing() }.disabled(p.missing.isEmpty)
        }
    }
}

// Deploy Center — the video editor when its file changes on disk (Claude, OpenMontage, another program): what is
// different, taken over only by a click. VideoClaudeBar.swift shows it, VideoClaudeDiff.swift compares.

import SwiftUI

extension VideoProject {
    /// The cut on screen as Save would write it.
    var claudeDoc: [String: Any] {
        var d = snapshot.doc
        d["cuts"] = cuts.map(\.raw)
        guard var m = music, musicVolume != (m["volume"] as? NSNumber)?.doubleValue ?? 1 else { return d }
        m["volume"] = musicVolume
        if d["music"] != nil, (d["audio"] as? [String: Any])?["music"] == nil { d["music"] = m; return d }
        var audio = d["audio"] as? [String: Any] ?? [:]
        audio["music"] = m
        d["audio"] = audio
        return d
    }

    /// Takes the file as it is now, as one step to undo.
    func acceptFromDisk() { keepingMine { reload() } }

    /// Takes over a variant, as one step to undo.
    func takeOver(_ variant: [String: Any]) { keepingMine { take(variant) } }

    /// A cut with unsaved changes is first also kept in a file of its own, so closing the window does not lose it.
    /// When that cannot be written, nothing is replaced.
    private func keepingMine(_ replace: () -> Void) {
        var aside: String?
        if dirty {
            let folder = url.deletingLastPathComponent()
            let name = CutFiles.free(url.lastPathComponent, "mine", taken: (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            do { try Self.write(claudeDoc, to: folder.appendingPathComponent(name)) }
            catch { note = error.localizedDescription; return }
            aside = name
        }
        replace()
        if let aside { note = L("Your unsaved cut is also in \(aside).", "Dein ungesicherter Schnitt liegt auch in \(aside).") }
    }
}

/// The differences, one a line.
struct CutChangeList: View {
    let changes: [CutChange]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(changes.enumerated()), id: \.offset) { _, c in
                    Text(c.line).font(.callout).lineLimit(1).truncationMode(.middle).help(c.line)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(120, Double(changes.count) * 19))
    }
}

// Deploy Center — the video editor when its file changes on disk (Claude, OpenMontage, another program): what is
// different, taken over only by a click. VideoClaudeBar.swift shows it, VideoClaudeDiff.swift compares.

import SwiftUI

extension VideoProject {
    /// What the file on disk has that the screen does not; nil when there is nothing to ask. Read by content and not
    /// by a file handle: that survives a file that is replaced as a whole.
    func diskChange() -> (data: Data, changes: [CutChange])? {
        guard let data = try? Data(contentsOf: url), data != onDisk,
              let doc = CutDiff.parse(data) else { return nil }   // half written: the next look has it whole
        let changes = CutDiff.changes(whole, doc)
        // Only written anew: nothing to ask, and Save need not either. A change too small for the list to name
        // (a trim under 0.005) is still a change: the documents themselves must be equal.
        if changes.isEmpty {
            if NSDictionary(dictionary: whole).isEqual(to: doc) { diskSeen(data); return nil }
            return (data, [CutChange(kind: .changed, name: L("small timing changes", "kleine Zeitänderungen"))])
        }
        return (data, changes)
    }

    /// "Keep mine": the file's state is known now, the cut on screen is what is unsaved against it.
    func diskSeen(_ data: Data) {
        guard let doc = CutDiff.parse(data) else { return }
        onDisk = data; saved = doc
        dirty = !NSDictionary(dictionary: whole).isEqual(to: doc)
        keepDraft()
    }

    /// A cut with unsaved changes is also kept in a file of its own before another takes its place, so closing the
    /// window does not lose it. False when that did not work; `name` is nil when there was nothing to keep.
    private func keepAside() -> (ok: Bool, name: String?) {
        guard dirty else { return (true, nil) }
        let name = CutFiles.free(url.lastPathComponent, "mine", taken: claudeFolderNames())
        do { try Self.write(whole, to: url.deletingLastPathComponent().appendingPathComponent(name)) }
        catch { note = error.localizedDescription; return (false, nil) }
        return (true, name)
    }

    func claudeFolderNames() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
    }

    /// Takes the file as it is now, as one step to undo.
    func acceptFromDisk() {
        let mine = keepAside()
        guard mine.ok else { return }
        reload()
        if let name = mine.name { note = L("Your unsaved cut is also in \(name).", "Dein ungesicherter Schnitt liegt auch in \(name).") }
    }

    /// Takes over a variant beside the cut, as one step to undo; the open file changes with Save.
    func takeOver(_ o: [String: Any]) {
        let mine = keepAside()
        guard mine.ok else { return }
        let before = snapshot
        doc = o
        cuts = LookStore.unpack(&doc)
        musicVolume = (music?["volume"] as? NSNumber)?.doubleValue ?? 1
        committed(from: before)
        note = mine.name.map { L("Taken over. Your unsaved cut is also in \($0).", "Übernommen. Dein ungesicherter Schnitt liegt auch in \($0).") }
            ?? L("Taken over. Save keeps it, ⌘Z undoes it.", "Übernommen. „Sichern“ behält es, ⌘Z macht es rückgängig.")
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

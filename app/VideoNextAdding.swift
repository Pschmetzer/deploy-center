// Deploy Center — adding many files to a cut of the video editor: how far it is, and a way to stop. The window stays
// usable meanwhile; stopped means nothing is added.

import SwiftUI

@MainActor final class AddJob: ObservableObject {
    /// Files read and files to read; nil while nothing is being added.
    @Published private(set) var progress: (done: Int, total: Int)?
    private var tasks: [UUID: Task<[VideoCut], Never>] = [:]

    /// The new cuts of these files; nil when it was stopped.
    func load(_ files: [URL], taken: Set<String>) async -> [VideoCut]? {
        let id = UUID()
        progress = (progress?.done ?? 0, (progress?.total ?? 0) + files.count)
        let task = Task { await VideoProject.newCuts(files, taken: taken) { self.progress?.done += 1 } }
        tasks[id] = task
        let new = await task.value
        tasks[id] = nil
        if tasks.isEmpty { progress = nil }
        guard !task.isCancelled else { return nil }
        // Unreadable files are left out: say which. All of them is said by the caller.
        if !new.isEmpty, let note = Self.skippedNote(files, read: new) { Notify.post(L("Not all files were added", "Nicht alle Dateien hinzugefügt"), note) }
        return new
    }
    static func skippedNote(_ files: [URL], read: [VideoCut]) -> String? {
        let done = Set(read.map(\.source))
        let names = files.filter { !done.contains($0.path) }.map { Demo.mask($0.lastPathComponent) }
        guard !names.isEmpty else { return nil }
        return L("\(plural(names.count, "file", "files")) not readable: ", "\(plural(names.count, "Datei", "Dateien")) nicht lesbar: ") + names.joined(separator: ", ")
    }
    func cancel() { tasks.values.forEach { $0.cancel() } }
}

struct NothingReadable: LocalizedError {
    var errorDescription: String? { L("None of these files can be read.", "Keine dieser Dateien ist lesbar.") }
}

extension VideoProject {
    /// A new cut of `files` in `u`; false when it was stopped, and nothing is written then.
    static func writeNew(_ files: [URL], _ template: VideoTemplate?, to u: URL, job: AddJob) async throws -> Bool {
        guard let cuts = await job.load(files, taken: []) else { return false }
        guard !cuts.isEmpty else { throw NothingReadable() }
        try write(template?.doc(cuts) ?? ["version": "1.0", "render_runtime": "ffmpeg", "cuts": cuts.map(\.raw)], to: u)
        return true
    }
}

/// The bar over the bottom of the editor while more than a few files are read.
struct AddProgress: ViewModifier {
    @ObservedObject var job: AddJob
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let p = job.progress, p.total > 3 {
                HStack {
                    ProgressView(value: Double(p.done), total: Double(p.total)) { Text(L("Adding file \(min(p.done + 1, p.total)) of \(p.total)", "Datei \(min(p.done + 1, p.total)) von \(p.total) wird hinzugefügt")) }
                    Button(L("Cancel", "Abbrechen")) { job.cancel() }
                }
                .frame(width: 320).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(12)
            }
        }
    }
}

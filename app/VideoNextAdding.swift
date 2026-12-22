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
        return task.isCancelled ? nil : new
    }
    func cancel() { tasks.values.forEach { $0.cancel() } }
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

// Deploy Center — the queue of the video editor's exports: one runs at a time, over all editor windows, and none starts
// while the Mac is very busy (PerfMonitor, PerfGuard.swift). Each can be cancelled. A job works on a frozen copy of its
// cut, so the editor can go on editing or be closed.

import SwiftUI

@MainActor final class VideoExportJob: Identifiable {
    let id = UUID()
    /// What it writes.
    let files: [URL]
    /// The cut as it was when the export was asked for; its `progress` is the job's.
    let copy: VideoProject
    /// The editor that asked, told how it ended; gone when its window was closed.
    weak var origin: VideoProject?
    /// "Start now": it does not wait for the Mac to calm down.
    var forced = false
    let work: @MainActor (VideoProject) async -> ExportEnd
    var names: String { files.map(\.lastPathComponent).joined(separator: ", ") }

    init(files: [URL], origin: VideoProject, work: @escaping @MainActor (VideoProject) async -> ExportEnd) {
        self.files = files; self.origin = origin; copy = origin.frozen(); self.work = work
    }
}

@MainActor final class VideoExportQueue: ObservableObject {
    static let shared = VideoExportQueue()
    @Published private(set) var jobs: [VideoExportJob] = []
    @Published private(set) var running: UUID?
    /// The waiting ones are held back because the Mac is very busy.
    @Published private(set) var held = false
    private var loop: Task<Void, Never>?
    private var current: Task<ExportEnd, Never>?

    /// True when a job already writes one of `files`.
    func writes(_ files: [URL]) -> Bool {
        let taken = Set(jobs.flatMap(\.files).map { $0.resolvingSymlinksInPath().path })
        return files.contains { taken.contains($0.resolvingSymlinksInPath().path) }
    }

    /// Asks while exports run or wait; true when the app may quit.
    func confirmQuit() -> Bool {
        guard !jobs.isEmpty else { return true }
        let a = NSAlert()
        a.messageText = ExportQuit.question(jobs.count)
        a.informativeText = L("Quitting stops them. A file that was there before stays as it was.",
                              "Beenden bricht sie ab. Eine Datei, die es vorher gab, bleibt wie sie war.")
        a.addButton(withTitle: L("Go on exporting", "Weiter exportieren")); a.addButton(withTitle: L("Quit", "Beenden"))
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn
    }

    func add(_ job: VideoExportJob) {
        jobs.append(job)
        guard loop == nil else { return }
        loop = Task {
            while !jobs.isEmpty { await step() }
            held = false; loop = nil
        }
    }

    private func step() async {
        await PerfMonitor.shared.refresh()
        // Only a fresh reading holds anything back.
        let s = PerfMonitor.shared.status
        let busy = s?.level == "red" && !PerfMonitor.outdated(s)
        guard let i = ExportQueueRules.next(forced: jobs.map(\.forced), busy: busy) else {
            if !jobs.isEmpty { held = true; try? await Task.sleep(for: .seconds(2)) }
            return
        }
        held = false
        let job = jobs[i]
        running = job.id
        let task = Task { await job.work(job.copy) }
        current = task
        let end = await task.value
        current = nil; running = nil
        jobs.removeAll { $0.id == job.id }
        VideoProject.report(end, job.files, to: job.origin)
    }

    func startNow(_ job: VideoExportJob) { objectWillChange.send(); job.forced = true }

    func cancel(_ job: VideoExportJob) {
        if running == job.id { current?.cancel(); return }
        guard jobs.contains(where: { $0.id == job.id }) else { return }
        jobs.removeAll { $0.id == job.id }
        VideoProject.report(.cancelled, job.files, to: job.origin)
    }
}

/// The running and the waiting exports, each with its cancel.
struct ExportQueueView: View {
    @ObservedObject private var queue = VideoExportQueue.shared

    var body: some View {
        if !queue.jobs.isEmpty {
            VStack(spacing: 4) {
                ForEach(queue.jobs) { job in
                    HStack {
                        Text(job.names).lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .leading)
                        if queue.running == job.id {
                            ExportProgress(p: job.copy)
                        } else {
                            Text(queue.held ? L("Waits: the Mac is very busy", "Wartet: der Mac ist sehr ausgelastet") : L("Waiting", "Wartet"))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if queue.held { Button(L("Start now", "Jetzt starten")) { queue.startNow(job) } }
                        }
                        Button(L("Cancel export", "Export abbrechen")) { queue.cancel(job) }
                    }
                }
            }
            .font(.callout).padding(8)
        }
    }
}

private struct ExportProgress: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        let f = min(1, max(0, p.progress ?? 0))
        ProgressView(value: f).accessibilityLabel(L("Export", "Export"))
        Text([f.formatted(.percent.precision(.fractionLength(0))), VideoProject.timeLeft(fraction: f, elapsed: Date().timeIntervalSince(p.exportStart))].compactMap { $0 }.joined(separator: " · "))
            .monospacedDigit().foregroundStyle(.secondary).frame(width: 190, alignment: .leading)
    }
}

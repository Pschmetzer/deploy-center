// Deploy Center — the exports of all open cuts take turns, and wait while the Mac is very busy.

import SwiftUI

@MainActor final class ExportQueue: ObservableObject {
    static let shared = ExportQueue()
    struct Job: Identifiable { let id = UUID(); let name: String; var running = false; var cancel: () -> Void = {} }
    @Published private(set) var jobs: [Job] = []
    /// The next one waits for the Mac, not for another export.
    @Published private(set) var held = false
    /// Unknown or old figures count as free: an export must not wait for ever.
    var busy: @MainActor () -> Bool = { PerfMonitor.shared.level == .red }

    /// Asks before quitting (or restarting) ends exports; true when the app may go.
    func confirmQuit(restart: Bool = false) -> Bool {
        let planned = ScheduledExports.shared.planned
        guard !jobs.isEmpty || planned > 0 else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        if jobs.isEmpty {
            a.messageText = planned == 1 ? L("A video export is planned", "Ein Video-Export ist geplant") : L("\(planned) video exports are planned", "\(planned) Video-Exporte sind geplant")
            a.informativeText = L("They only run while Deploy Center is open. If it closes now, they are reported as missed.", "Sie laufen nur, solange Deploy Center offen ist. Wird es jetzt beendet, gelten sie als verpasst.")
            a.addButton(withTitle: L("Keep open", "Offen lassen"))
            a.addButton(withTitle: restart ? L("Restart anyway", "Trotzdem neu starten") : L("Quit anyway", "Trotzdem beenden"))
            return a.runModal() == .alertSecondButtonReturn
        }
        a.messageText = jobs.count == 1 ? L("A video export is not finished", "Ein Video-Export ist noch nicht fertig") : L("\(jobs.count) video exports are not finished", "\(jobs.count) Video-Exporte sind noch nicht fertig")
        a.informativeText = L("If Deploy Center closes now, their files are not written.", "Wird Deploy Center jetzt beendet, werden ihre Dateien nicht geschrieben.") + (planned == 0 ? "" : " " + (planned == 1 ? L("1 planned export would be missed too.", "1 geplanter Export würde auch verpasst.")
            : L("\(planned) planned exports would be missed too.", "\(planned) geplante Exporte würden auch verpasst.")))
        a.addButton(withTitle: L("Keep exporting", "Weiter exportieren"))
        a.addButton(withTitle: restart ? L("Restart anyway", "Trotzdem neu starten") : L("Quit anyway", "Trotzdem beenden"))
        return a.runModal() == .alertSecondButtonReturn
    }

    /// The waiting job the person wants now, however busy the Mac is.
    private var forced: UUID?
    func startAnyway(_ id: UUID) { forced = id }

    /// Runs `work` when its turn comes. It is called once even when cancelled before that, and told so.
    func add(_ name: String, _ work: @escaping @MainActor (_ cancelled: Bool) async -> Void) -> Task<Void, Never> {
        var job = Job(name: name)
        let id = job.id
        let task = Task {
            while !Task.isCancelled {
                if jobs.first?.id == id {
                    held = busy()
                    if !held || forced == id { break }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            if jobs.first?.id == id { held = false }
            if !Task.isCancelled, let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].running = true }
            await work(Task.isCancelled)
            jobs.removeAll { $0.id == id }
        }
        job.cancel = { task.cancel() }
        jobs.append(job)
        return task
    }
}

/// What waits or runs in other windows too, each with its Cancel.
struct ExportQueueList: View {
    /// This window already shows the running one with its progress.
    let ownRuns: Bool
    @ObservedObject private var q = ExportQueue.shared
    var body: some View {
        ForEach(q.jobs.filter { !($0.running && ownRuns) }) { j in
            HStack {
                Text(state(j) + " " + Demo.mask(j.name)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if q.held && !j.running && j.id == q.jobs.first?.id {
                    Button(L("Start anyway", "Trotzdem starten")) { q.startAnyway(j.id) }
                }
                Button(L("Cancel", "Abbrechen")) { j.cancel() }
                    .accessibilityLabel(L("Cancel the export of \(Demo.mask(j.name))", "Export von \(Demo.mask(j.name)) abbrechen"))
            }
            .font(.callout).padding(.horizontal, 8).padding(.vertical, 2)
        }
    }
    private func state(_ j: ExportQueue.Job) -> String {
        if j.running { return L("Exporting:", "Wird exportiert:") }
        return q.held && j.id == q.jobs.first?.id ? L("Waits, the Mac is very busy:", "Wartet, der Mac ist stark ausgelastet:") : L("Waits its turn:", "Wartet, bis er dran ist:")
    }
}

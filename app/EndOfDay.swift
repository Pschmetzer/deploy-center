// Deploy Center — "End of day": idle Docker stacks, dev servers and idle Claude sessions in one step, after a
// preview. Also: how much memory a relief really freed.

import AppKit
import Darwin

enum EndOfDay {
    static let idleMinutes = 60

    static func plan(runs: [CheckRun], docker: [DockerStack], sessions: [LocalClaudeSession]) -> [ReliefSuggestion] {
        var out: [ReliefSuggestion] = []
        for d in docker where d.running > 0 && !d.active && !d.always {
            out.append(ReliefSuggestion(kind: .docker, action: .stopDocker, target: d.stack, name: d.stack,
                                        detail: L("Docker, idle", "Docker, ungenutzt"), mb: d.memMB, cpu: 0))
        }
        for r in runs where r.kind == "devserver" {
            out.append(ReliefSuggestion(kind: .background, action: .stopRun, target: String(r.pid), name: r.key,
                                        detail: L("dev server", "Dev-Server"), mb: r.mb, cpu: 0))
        }
        for s in sessions where s.idle && (s.idleMin ?? 0) >= idleMinutes {
            out.append(ReliefSuggestion(kind: .session, action: .endSession, target: String(s.pid), name: LocalSessionsText.name(s),
                                        detail: L("Claude Code session", "Claude-Code-Sitzung"), mb: s.mb, cpu: s.cpu))
        }
        return out
    }
}

enum MemoryNow {
    /// Memory that can be used right now (free, inactive, speculative, purgeable), in MB.
    static func availableMB() -> Int? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let pages = Int(stats.free_count) + Int(stats.inactive_count) + Int(stats.purgeable_count)
        return pages * Int(getpagesize()) / 1_048_576
    }

    /// "2.1 GB of RAM became free", nil below 100 MB (noise).
    static func freedText(before: Int?, after: Int?) -> String? {
        guard let before, let after, after - before >= 100 else { return nil }
        return L("\(PerfText.gb(after - before)) of RAM became free", "\(PerfText.gb(after - before)) RAM sind frei geworden")
    }
}

extension ReliefCenter {
    /// The preview lists what goes; ending a session still asks on its own.
    func endOfDay() async {
        await PerfMonitor.shared.refreshDocker(force: true)
        await PerfMonitor.shared.refreshRuns(force: true)
        await LocalSessionsMonitor.shared.refresh()
        let list = EndOfDay.plan(runs: PerfMonitor.shared.runs, docker: PerfMonitor.shared.docker,
                                 sessions: LocalSessionsMonitor.shared.snapshot?.sessions ?? [])
        let a = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        guard !list.isEmpty else {
            a.messageText = L("Nothing to close", "Nichts zu schließen")
            a.informativeText = L("No idle Docker stack, dev server or idle session.", "Kein ungenutzter Docker-Stack, Dev-Server oder ruhende Sitzung.")
            a.runModal(); return
        }
        a.messageText = L("End of day", "Feierabend")
        a.informativeText = L("Untick what you still need.", "Was du noch brauchst, abwählen.")
        // One checkbox per line, all ticked: only those are closed.
        let boxes = list.map { s -> NSButton in
            let b = NSButton(checkboxWithTitle: "\(s.action.title.replacingOccurrences(of: " …", with: "")): \(Demo.mask(s.name)) – \(s.detail), \(PerfText.gb(s.mb))", target: nil, action: nil)
            b.state = .on
            return b
        }
        let stack = NSStackView(views: boxes)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: min(stack.frame.width + 20, 520), height: min(stack.frame.height, 320)))
        scroll.documentView = stack
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        stack.scroll(NSPoint(x: 0, y: stack.frame.height))
        a.accessoryView = scroll
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Close these", "Diese schließen"))
        guard a.runModal() == .alertSecondButtonReturn else { return }
        let chosen = zip(list, boxes).filter { $0.1.state == .on }.map(\.0)
        guard !chosen.isEmpty else { return }
        await measured { for s in chosen { await perform(s, s.action) } }
    }
}

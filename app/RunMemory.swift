// Deploy Center — "Repeat the last deploy run" and "Pause updating" (for talks and flights).
// Repeating asks first and then goes the usual way: deploy window, critical names, the undo time.

import AppKit

/// The jobs of the last finished run of this app session (deploys and previews, never rollbacks).
@MainActor enum RunMemory {
    static var last: [Store.Job] = []
    /// For the menu, which has no store of its own.
    static weak var store: Store?
}

/// Automatic reads rest until a time: the lists, scans and the other loops that rest while the screens are off.
/// Reload by hand, running deploys and the queue go on.
enum RefreshPause {
    static let key = "refreshPausedUntil"
    static var until: Date? {
        let t = UserDefaults.standard.double(forKey: key)
        return t > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: t) : nil
    }
    static var active: Bool { until != nil }
    static func pause(until: Date) { UserDefaults.standard.set(until.timeIntervalSince1970, forKey: key) }
    static func resume() { UserDefaults.standard.removeObject(forKey: key) }
    /// 7:00 on the next calendar day; before 7:00 "until tomorrow" means the 7:00 that is about to come.
    nonisolated static func tomorrow(after now: Date, calendar: Calendar = .current) -> Date {
        if let today = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: calendar.startOfDay(for: now)), now < today { return today }
        let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        return calendar.date(bySettingHour: 7, minute: 0, second: 0, of: day) ?? day
    }
}

extension Store {
    func pauseUpdating(untilTomorrow: Bool) {
        let end = untilTomorrow ? RefreshPause.tomorrow(after: Date()) : Date().addingTimeInterval(3600)
        RefreshPause.pause(until: end)
        show(Toast(text: L("Updating paused until \(uiTimeOrDay(end))", "Aktualisierung pausiert bis \(uiTimeOrDay(end))"), ok: true))
    }
    func resumeUpdating() {
        RefreshPause.resume()
        show(Toast(text: L("Updating again", "Aktualisierung läuft wieder"), ok: true))
        Task { await autoRefresh() }
    }

    /// The same projects as the last run, previews as previews, the build cache as then. The newest commit of
    /// the branch goes out: a chosen commit and an old reason for a closed window are not carried over.
    func repeatLastRun() {
        guard !refusedAsObserver() else { return }
        let jobs = RunMemory.last.compactMap { j -> Job? in
            guard let i = itemNow(j.item), i.deployable, !i.state.isActive, !isHidden(i) else { return nil }
            return Job(item: i, preview: j.preview, clearCache: j.clearCache)
        }
        guard !jobs.isEmpty else {
            show(Toast(text: L("Nothing to repeat: no earlier run, or its projects are busy", "Nichts zu wiederholen: kein früherer Lauf, oder die Projekte sind beschäftigt"), ok: false))
            return
        }
        let a = NSAlert()
        a.messageText = L("Repeat the last deploy run?", "Letzten Deploy-Lauf wiederholen?")
        let lines = jobs.prefix(12).map { DeployConfirm.line($0.item, platform: true) + ($0.preview ? " – " + L("preview", "Vorschau") : "") }
        let live = jobs.filter { !$0.preview }.map(\.item)
        let marks = confirmMarks(live)
        a.informativeText = lines.joined(separator: "\n")
            + (jobs.count > 12 ? "\n" + L("and \(jobs.count - 12) more", "und \(jobs.count - 12) weitere") : "")
            + "\n\n" + DeployConfirm.newest + marks
        let deploy = a.addButton(withTitle: L("Deploy", "Deployen"))
        let cancel = a.addButton(withTitle: L("Cancel", "Abbrechen"))
        // The same rule as the deploy question: then Return cancels and going live takes ⌘D.
        var esc: Any?
        if DeployConfirm.careful(live, marks: marks) {
            deploy.keyEquivalent = "d"; deploy.keyEquivalentModifierMask = .command
            cancel.keyEquivalent = "\r"
            // A button has one key, so Esc needs its own way to cancel: the same click.
            esc = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                guard e.keyCode == 53 else { return e }
                MainActor.assumeIsolated { cancel.performClick(nil) }
                return nil
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        let answer = a.runModal()
        if let esc { NSEvent.removeMonitor(esc) }
        guard answer == .alertFirstButtonReturn else { return }
        Task {
            guard await OwnerCheck.confirmLive(live.count, critical: live.contains(where: isCritical)) else { return }
            guard await preflightOK(live) else { return }
            var why: String?
            if !live.isEmpty, let w = await deployWindow(), w.denied {
                guard let reason = ReasonPrompt.force(w.reason ?? "") else { return }
                why = reason
            }
            guard namesTyped(live, preview: false) else { return }
            enqueue(jobs.map { j in var j = j; j.force = j.preview ? nil : why; return j })
        }
    }
}

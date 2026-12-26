// Deploy Center — exports of the video editor (VideoEditor.swift) at a later time, tonight for one. The saved cut is
// read and written then, taking its turn in the export queue. The app has to be open; a time it slept through is said.

import SwiftUI
import AppKit
import IOKit.pwr_mgt

struct ScheduledExport: Codable, Identifiable, Equatable {
    var id = UUID()
    let cut: String, out: String, quality: String, at: Date
}

@MainActor final class ScheduledExports: ObservableObject {
    static let shared = ScheduledExports()
    /// An export that late still runs; later it counts as missed (the app was closed or the Mac asleep).
    static let grace: TimeInterval = 600
    private static let key = "videoScheduledExports", saidKey = "videoScheduledReports", missedKey = "videoMissedExports", awakeKey = "videoScheduledKeepAwake"
    /// How long before the time the Mac is kept awake (so it does not sleep through it).
    static let awakeLead: TimeInterval = 900
    private let defaults: UserDefaults
    @Published private(set) var waiting: [ScheduledExport]
    /// What became of those whose time came, until it is dismissed.
    @Published private(set) var reports: [String]
    /// Those whose time passed while the app was closed or the Mac asleep: "Export now" starts one.
    @Published private(set) var missed: [ScheduledExport]
    /// Keeps the Mac awake shortly before a planned export; on unless switched off.
    var keepAwake: Bool {
        get { defaults.object(forKey: Self.awakeKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.awakeKey); updateAwake(Date()) }
    }
    private var loop: Task<Void, Never>?
    private var assertion = IOPMAssertionID(0)
    lazy var run: (ScheduledExport) -> Void = { [unowned self] in export($0) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        waiting = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([ScheduledExport].self, from: $0) } ?? []
        reports = defaults.stringArray(forKey: Self.saidKey) ?? []
        missed = defaults.data(forKey: Self.missedKey).flatMap { try? JSONDecoder().decode([ScheduledExport].self, from: $0) } ?? []
    }

    /// For the quit question: what is planned and would not run.
    var planned: Int { waiting.count }

    /// Holds a "no idle sleep" assertion from `awakeLead` before the next time until it has passed.
    func updateAwake(_ now: Date) {
        let soon = keepAwake && waiting.contains { $0.at.timeIntervalSince(now) <= Self.awakeLead && $0.at.timeIntervalSince(now) > -Self.grace }
        if soon, assertion == 0 {
            var id = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Deploy Center: a planned video export is due" as CFString, &id) == kIOReturnSuccess { assertion = id }
        } else if !soon, assertion != 0 {
            IOPMAssertionRelease(assertion); assertion = 0
        }
    }

    /// Starts a missed export now, as the saved cut stands.
    func exportNow(_ id: UUID) {
        guard let job = missed.first(where: { $0.id == id }) else { return }
        missed.removeAll { $0.id == id }; keep()
        run(job)
    }
    func dismissMissed(_ id: UUID) { missed.removeAll { $0.id == id }; keep() }

    private func keep() {
        defaults.set(try? JSONEncoder().encode(waiting), forKey: Self.key)
        defaults.set(reports, forKey: Self.saidKey)
        defaults.set(try? JSONEncoder().encode(missed), forKey: Self.missedKey)
    }
    func add(_ job: ScheduledExport) { waiting.append(job); keep(); watch() }
    func cancel(_ id: UUID) { waiting.removeAll { $0.id == id }; keep(); updateAwake(Date()) }
    func dismiss(_ i: Int) { if reports.indices.contains(i) { reports.remove(at: i); keep() } }
    private func report(_ text: String) { reports.append(text); keep() }

    /// Looks every few seconds rather than sleeping until then: a timer stands still while the Mac sleeps.
    func watch() {
        guard loop == nil, !waiting.isEmpty else { return }
        loop = Task {
            while !waiting.isEmpty {
                tick(Date())
                try? await Task.sleep(for: .seconds(20))
            }
            updateAwake(Date())
            loop = nil
        }
    }
    func tick(_ now: Date) {
        updateAwake(now)
        let due = waiting.filter { $0.at <= now }
        guard !due.isEmpty else { return }
        waiting.removeAll { $0.at <= now }; keep(); updateAwake(now)
        for job in due {
            if now.timeIntervalSince(job.at) <= Self.grace { run(job); continue }
            let name = URL(fileURLWithPath: job.out).lastPathComponent
            let text = L("Missed the scheduled export of \(name) (\(Self.when(job.at))): Deploy Center was not open or the Mac was asleep.",
                         "Geplanter Export von \(name) verpasst (\(Self.when(job.at))): Deploy Center war nicht offen oder der Mac schlief.")
            report(text)
            missed.append(job); keep()
            if Bundle.main.bundleIdentifier != nil { Notify.remind(L("Video export missed", "Video-Export verpasst"), name, id: "video-export", failed: true) }
        }
    }

    private func export(_ job: ScheduledExport) {
        let p = VideoProject(path: job.cut), out = URL(fileURLWithPath: job.out)
        guard p.readable else { report(L("Scheduled export: the cut of \(out.lastPathComponent) cannot be read.", "Geplanter Export: Der Schnitt zu \(out.lastPathComponent) ist nicht lesbar.")); return }
        Task {
            await p.rebuild()
            p.start(.video, [(out, nil)], at: 0, VideoQuality(rawValue: job.quality))
            await p.exportTask?.value
            let lost = p.missing.isEmpty ? "" : " " + L("Not found (black or silent): ", "Nicht gefunden (schwarz oder ohne Ton): ") + p.missing.joined(separator: ", ")
            report(out.lastPathComponent + " – " + p.note + lost)
        }
    }

    static func when(_ d: Date) -> String { uiDate(d, time: .shortened) }
    /// The next 22:00.
    nonisolated static func tonight(_ now: Date = Date(), _ calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: 22, minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
    }
}

extension VideoProject {
    /// Asks for the file and notes the export for `date`; it is the cut as saved by then, all of it.
    func scheduleExport(at date: Date) {
        if dirty { save() }
        guard readable, !dirty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.directoryURL = url.deletingLastPathComponent()
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ExportKind.video.suffix
        panel.message = L("Exports the cut as saved (it is saved now) at \(ScheduledExports.when(date)). Deploy Center has to be open then (the Mac is kept awake shortly before).",
                          "Exportiert den gesicherten Schnitt (er ist jetzt gesichert) am \(ScheduledExports.when(date)). Deploy Center muss dann offen sein; der Mac wird kurz vorher wachgehalten.")
        Task {
            let answer = if let w = window { await panel.beginSheetModal(for: w) } else { await panel.begin() }
            guard answer == .OK, let out = panel.url else { return }
            let quality = UserDefaults.standard.string(forKey: VideoQuality.key) ?? VideoQuality.best.rawValue
            ScheduledExports.shared.add(ScheduledExport(cut: url.path, out: out.path, quality: quality, at: date))
        }
    }

    func chooseExportTime() {
        let picker = NSDatePicker(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.minDate = Date(); picker.dateValue = Date().addingTimeInterval(3600)
        let a = NSAlert()
        a.messageText = L("When should it be exported?", "Wann soll exportiert werden?")
        a.informativeText = L("Deploy Center has to be open then and the Mac awake; otherwise the export is reported as missed.", "Deploy Center muss dann offen und der Mac wach sein, sonst wird der Export als verpasst gemeldet.")
        a.accessoryView = picker
        a.addButton(withTitle: L("Next", "Weiter")); a.addButton(withTitle: L("Cancel", "Abbrechen"))
        if a.runModal() == .alertFirstButtonReturn { scheduleExport(at: picker.dateValue) }
    }
}

/// In the Export menu.
struct LaterExportMenu: View {
    let p: VideoProject
    var body: some View {
        Menu(L("Video later", "Video später")) {
            Button(Calendar.current.isDateInToday(ScheduledExports.tonight()) ? L("Export tonight (22:00) …", "Heute Abend exportieren (22:00) …") : L("Export tomorrow at 22:00 …", "Morgen um 22:00 exportieren …")) {
                p.scheduleExport(at: ScheduledExports.tonight())
            }
            Button(L("At a chosen time …", "Zu gewählter Zeit …")) { p.chooseExportTime() }
        }
    }
}

/// Under the editor: what is planned, and what became of what was.
struct ScheduledExportList: View {
    @ObservedObject private var s = ScheduledExports.shared
    var body: some View {
        ForEach(s.waiting) { j in
            HStack {
                Text(L("Planned for \(ScheduledExports.when(j.at)) (keep Deploy Center open): ", "Geplant für \(ScheduledExports.when(j.at)) (Deploy Center offen lassen): ") + Demo.mask(URL(fileURLWithPath: j.out).lastPathComponent))
                    .foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button(L("Cancel", "Abbrechen")) { s.cancel(j.id) }
            }
            .font(.callout).padding(.horizontal, 8).padding(.vertical, 2)
        }
        ForEach(s.missed) { j in
            HStack {
                Text(Demo.mask(L("Missed: ", "Verpasst: ") + URL(fileURLWithPath: j.out).lastPathComponent + " (" + ScheduledExports.when(j.at) + ")")).lineLimit(2)
                Spacer()
                Button(L("Export now", "Jetzt exportieren")) { s.exportNow(j.id) }
                Button(L("OK", "OK")) { s.dismissMissed(j.id) }
            }
            .font(.callout).padding(.horizontal, 8).padding(.vertical, 2)
        }
        ForEach(Array(s.reports.enumerated()), id: \.offset) { i, text in
            HStack {
                Text(Demo.mask(text)).lineLimit(2)
                Spacer()
                Button(L("OK", "OK")) { s.dismiss(i) }
            }
            .font(.callout).padding(.horizontal, 8).padding(.vertical, 2)
        }
    }
}

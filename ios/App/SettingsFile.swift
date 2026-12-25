// Deploy Center for iPhone — Settings as a file, to keep them or to move them to another iPhone. No UI here:
// ios/Tests compiles this file. Only the fields below are ever written or read: no key and no token, and none
// of the switches that protect (lock, Face ID, hidden names, strict keys).

import Foundation

struct SettingsFile: Codable, Equatable {
    static let marker = "deploy-center-ios-settings", version = 1
    static let maxBytes = 1_000_000, maxEntries = 500, maxKey = 200, maxNote = 300
    /// Posted after an import: views that hold a copy read it again.
    static let imported = Notification.Name("settingsImported")

    var format = SettingsFile.marker
    var version = SettingsFile.version
    var pins: [String]?
    var mutedProjects: [String]?
    var projectNotes: [String: String]?
    var listSort: String?
    var failuresOnly: Bool?
    var badgeFailed: Bool?
    var badgeApprovals: Bool?
    var quietOn: Bool?
    var quietFrom: Int?
    var quietTo: Int?
    var summaryOn: Bool?
    var summaryTime: Int?
    var showTips: Bool?
    var noSpotlight: Bool?
    var liveForForeignBuilds: Bool?
    var eveningOn: Bool?
    var eveningTime: Int?
    /// The wait before a deploy. An import can only make it longer, never shorter or off.
    var undoSeconds: Int?
    /// Vibrate on deploy and rollback. An import can only switch it on.
    var vibrate: Bool?
    static let hapticsOffKey = "hapticsOff"

    enum Problem: Error, Equatable { case tooBig, notOurs, newer, invalid }

    static func current(_ d: UserDefaults = .standard) -> SettingsFile {
        func flag(_ k: String) -> Bool? { d.object(forKey: k) as? Bool }
        func minute(_ k: String) -> Int? { (d.object(forKey: k) as? Int).flatMap { (0..<1440).contains($0) ? $0 : nil } }
        func kept(_ all: [String]) -> [String] { Array(all.filter { !$0.isEmpty && $0.count <= maxKey }.prefix(maxEntries)) }
        func list(_ all: [String]) -> [String] { kept(all.sorted()) }
        let notes = ((d.dictionary(forKey: ProjectNotes.defaultsKey) as? [String: String]) ?? [:])
            .filter { $0.key.count <= maxKey && $0.value.count <= maxNote }
        // The pins keep the order the person gave them.
        return SettingsFile(pins: kept(Pins.ordered(d)),
                            mutedProjects: list(d.stringArray(forKey: NoteChoice.mutedKey) ?? []),
                            projectNotes: Dictionary(uniqueKeysWithValues: notes.sorted { $0.key < $1.key }.prefix(maxEntries).map { ($0.key, $0.value) }),
                            listSort: d.string(forKey: ListSort.defaultsKey).flatMap { ListSort(rawValue: $0)?.rawValue },
                            failuresOnly: flag(NoteChoice.failuresOnlyKey), badgeFailed: flag("badgeFailed"), badgeApprovals: flag(SettingsLogic.badgeApprovalsKey),
                            quietOn: flag(QuietHours.onKey), quietFrom: minute(QuietHours.fromKey), quietTo: minute(QuietHours.toKey),
                            summaryOn: flag(MorningSummary.onKey), summaryTime: minute(MorningSummary.timeKey),
                            showTips: flag("showTips"), noSpotlight: flag("noSpotlight"),
                            liveForForeignBuilds: flag("liveForForeignBuilds"),
                            eveningOn: flag(EveningSummary.onKey), eveningTime: minute(EveningSummary.timeKey),
                            undoSeconds: (d.object(forKey: UndoWindow.key) as? Int).flatMap { UndoWindow.choices.contains($0) ? $0 : nil },
                            vibrate: flag(hapticsOffKey).map { !$0 })
    }

    func data() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    /// The whole file is checked before anything of it is used.
    static func read(_ data: Data) throws -> SettingsFile {
        struct Head: Decodable { var format: String; var version: Int }
        guard data.count <= maxBytes else { throw Problem.tooBig }
        guard let head = try? JSONDecoder().decode(Head.self, from: data), head.format == marker else { throw Problem.notOurs }
        guard head.version == version else { throw head.version > version ? Problem.newer : Problem.invalid }
        guard let f = try? JSONDecoder().decode(SettingsFile.self, from: data) else { throw Problem.invalid }
        func keys(_ all: [String]) -> Bool { all.count <= maxEntries && all.allSatisfy { !$0.isEmpty && $0.count <= maxKey } }
        let notes = f.projectNotes ?? [:]
        guard keys(f.pins ?? []), keys(f.mutedProjects ?? []), keys(Array(notes.keys)),
              notes.values.allSatisfy({ $0.count <= maxNote }),
              [f.quietFrom, f.quietTo, f.summaryTime, f.eveningTime].allSatisfy({ $0.map { (0..<1440).contains($0) } ?? true }),
              f.listSort.map({ ListSort(rawValue: $0) != nil }) ?? true,
              f.undoSeconds.map({ UndoWindow.choices.contains($0) }) ?? true
        else { throw Problem.invalid }
        return f
    }

    /// Replaces what the file names; the rest stays. Spotlight can only be closed by a file, not opened again.
    func apply(_ d: UserDefaults = .standard) {
        func put(_ value: Any?, _ key: String) { if let value { d.set(value, forKey: key) } }
        put(pins, Pins.defaultsKey)
        put(mutedProjects, NoteChoice.mutedKey)
        put(projectNotes, ProjectNotes.defaultsKey)
        put(listSort, ListSort.defaultsKey)
        put(failuresOnly, NoteChoice.failuresOnlyKey)
        put(badgeFailed, "badgeFailed")
        put(badgeApprovals, SettingsLogic.badgeApprovalsKey)
        put(quietOn, QuietHours.onKey)
        put(quietFrom, QuietHours.fromKey)
        put(quietTo, QuietHours.toKey)
        put(summaryOn, MorningSummary.onKey)
        put(summaryTime, MorningSummary.timeKey)
        put(showTips, "showTips")
        if noSpotlight == true { d.set(true, forKey: "noSpotlight") }
        put(liveForForeignBuilds, "liveForForeignBuilds")
        put(eveningOn, EveningSummary.onKey)
        put(eveningTime, EveningSummary.timeKey)
        if let undoSeconds, undoSeconds > d.integer(forKey: UndoWindow.key) { d.set(undoSeconds, forKey: UndoWindow.key) }
        if vibrate == true { d.set(false, forKey: Self.hapticsOffKey) }
    }

    /// What the file holds, for the question before an import.
    struct Summary: Equatable {
        var pins = 0, muted = 0, notes = 0, settings = 0
        /// "2 pinned, 1 muted, 3 notes, 5 settings"; "No settings" for an empty file.
        var text: String {
            var parts: [String] = []
            if pins > 0 { parts.append(plural(pins, ("pinned project", "angeheftetes Projekt"), ("pinned projects", "angeheftete Projekte"))) }
            if muted > 0 { parts.append(plural(muted, ("muted project", "stummes Projekt"), ("muted projects", "stumme Projekte"))) }
            if notes > 0 { parts.append(plural(notes, ("note", "Notiz"), ("notes", "Notizen"))) }
            if settings > 0 { parts.append(plural(settings, ("setting", "Einstellung"), ("settings", "Einstellungen"))) }
            return parts.isEmpty ? L("No settings", "Keine Einstellungen") : parts.joined(separator: ", ")
        }
    }

    var summary: Summary {
        let values: [Any?] = [listSort, failuresOnly, badgeFailed, badgeApprovals, quietOn, quietFrom, quietTo, summaryOn, summaryTime, showTips,
                              noSpotlight, liveForForeignBuilds, eveningOn, eveningTime, undoSeconds, vibrate]
        return Summary(pins: pins?.count ?? 0, muted: mutedProjects?.count ?? 0, notes: projectNotes?.count ?? 0,
                       settings: values.filter { $0 != nil }.count)
    }
}

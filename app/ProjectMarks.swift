// Deploy Center — Notes, pins and colors of projects travel with the settings file to another Mac.

import Foundation

struct ProjectMarks: Equatable {
    static let field = "projectMarks"
    var notes: [String: String] = [:]
    var pinned: [String] = []
    var colors: [String: String] = [:]

    var isEmpty: Bool { notes.isEmpty && pinned.isEmpty && colors.isEmpty }

    static func saved(_ d: UserDefaults = .standard) -> ProjectMarks {
        ProjectMarks(notes: d.dictionary(forKey: "notes") as? [String: String] ?? [:],
                     pinned: d.stringArray(forKey: "pinned") ?? [],
                     colors: d.dictionary(forKey: "projectColors") as? [String: String] ?? [:])
    }

    var json: [String: Any] { ["notes": notes, "pinned": pinned, "projectColors": colors] }

    init(notes: [String: String] = [:], pinned: [String] = [], colors: [String: String] = [:]) {
        self.notes = notes; self.pinned = pinned; self.colors = colors
    }

    /// What a settings file carries; a part with the wrong shape is left out.
    init(json: Any?) {
        let o = json as? [String: Any]
        notes = (o?["notes"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
        pinned = (o?["pinned"] as? [Any])?.compactMap { $0 as? String } ?? []
        colors = (o?["projectColors"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
    }

    /// Nothing here is removed: the file adds, and its note or color wins for the same project.
    func adding(_ file: ProjectMarks) -> ProjectMarks {
        ProjectMarks(notes: notes.merging(file.notes) { _, new in new },
                     pinned: Set(pinned).union(file.pinned).sorted(),
                     colors: colors.merging(file.colors) { _, new in new })
    }

    func save(_ d: UserDefaults = .standard) {
        d.set(notes, forKey: "notes")
        d.set(pinned, forKey: "pinned")
        d.set(colors, forKey: "projectColors")
    }
}

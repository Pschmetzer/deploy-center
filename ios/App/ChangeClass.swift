// Deploy Center for iPhone — the change class of what waits to go live (ITIL): emergency, normal or standard, with why.
// The same rules as `deploys cab` (lib/x-cab.sh); both are checked against ios/Tests/fixtures/change-class/cases.json.
//   emergency  a waiting title says hotfix, emergency, urgent, incident, SEV-1/2 or P0 (whole words)
//   normal     the risk is not known, or the diff touches more than dependencies, or more than 50 files
//   standard   everything else
// Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum ChangeClass: String, CaseIterable {
    case emergency, normal, standard

    struct Verdict: Equatable {
        var changeClass: ChangeClass
        var why: [String]
    }

    static let maxFiles = 50

    /// The team's own limits ("changeClasses" of deploy-center.json), in place of the risk reason "size".
    struct Thresholds: Equatable {
        var maxFiles = 30
        var maxLines = 500

        /// The project's block replaces the top one. Nil: the file sets none (or cannot be read).
        static func read(_ data: Data, project: String) -> Thresholds? {
            guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            let entry = (top["projects"] as? [String: Any])?[project] as? [String: Any]
            guard let block = (entry?["changeClasses"] ?? top["changeClasses"]) as? [String: Any] else { return nil }
            var t = Thresholds()
            if let n = (block["maxFiles"] as? NSNumber)?.intValue, n >= 1 { t.maxFiles = n }
            if let n = (block["maxLines"] as? NSNumber)?.intValue, n >= 1 { t.maxLines = n }
            return t
        }

        /// Several projects of one repository: the smallest limits, one without a block counting with the defaults.
        /// Nil when none has a block.
        static func strictest(_ all: [Thresholds?]) -> Thresholds? {
            if all.allSatisfy({ $0 == nil }) { return nil }
            let list = all.map { $0 ?? Thresholds() }
            return Thresholds(maxFiles: list.map(\.maxFiles).min() ?? 30, maxLines: list.map(\.maxLines).min() ?? 500)
        }
    }
    private static let emergencyWords = try? NSRegularExpression(
        pattern: "(^|[^A-Za-z0-9])(hot-?fix|emergency|urgent|incident|sev[ -]?[12]|p0)([^A-Za-z0-9]|$)", options: [.caseInsensitive])

    static func isEmergency(_ title: String) -> Bool {
        guard let r = emergencyWords else { return false }
        return r.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
    }

    /// level: the risk level (green, yellow, red; nil or "unknown" when not known); kinds: the reasons' kinds
    /// (migrations, lockfile, config …); files: the files of the diff; titles: the waiting commit or PR titles.
    static func classify(level: String?, kinds: [String], files: Int, lines: Int = 0, titles: [String],
                         thresholds t: Thresholds? = nil) -> Verdict {
        let em = titles.filter(isEmergency).prefix(3)
        if !em.isEmpty { return Verdict(changeClass: .emergency, why: em.map { "title: " + String($0.prefix(120)) }) }
        guard let level, level != "unknown" else { return Verdict(changeClass: .normal, why: ["risk not known"]) }
        let unique = Array(Set(kinds)).sorted()
        let more = unique.filter { $0 != "lockfile" && (t == nil || $0 != "size") }
        let many = files > (t?.maxFiles ?? maxFiles)
        let long = t.map { lines > $0.maxLines } ?? false
        if !more.isEmpty || many || long {
            return Verdict(changeClass: .normal, why: more.map { "touches: " + $0 } + (many ? ["\(files) files"] : [])
                           + (long ? ["\(lines) changed lines"] : []))
        }
        return Verdict(changeClass: .standard, why: unique.contains("lockfile") ? ["dependencies only"] : ["low risk"])
    }

    /// A project as `deploys changed --json` (and the Mac's snapshot) writes it: risk {level, reasons [{kind}], files},
    /// pendingList [{title}].
    static func classify(project: [String: Any], thresholds: Thresholds? = nil) -> Verdict {
        let risk = project["risk"] as? [String: Any]
        let kinds = (risk?["reasons"] as? [[String: Any]] ?? []).compactMap { $0["kind"] as? String }
        let files = (risk?["files"] as? NSNumber)?.intValue ?? 0
        let titles = (project["pendingList"] as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
        let lines = ((risk?["sized"] ?? risk?["lines"]) as? NSNumber)?.intValue ?? 0
        return classify(level: risk?["level"] as? String, kinds: kinds, files: files, lines: lines, titles: titles,
                        thresholds: thresholds)
    }

    var label: String {
        switch self {
        case .emergency: return L("Emergency change", "Notfall-Change")
        case .normal: return L("Normal change", "Normaler Change")
        case .standard: return L("Standard change", "Standard-Change")
        }
    }

    var hint: String {
        switch self {
        case .emergency: return L("Goes out now; review it afterwards.", "Geht sofort raus; danach prüfen.")
        case .normal: return L("Needs a look before it goes out.", "Braucht vor dem Deploy einen Blick.")
        case .standard: return L("Low risk, pre-approved kind of change.", "Geringes Risiko, vorab freigegebene Art.")
        }
    }
}

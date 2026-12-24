// Deploy Center — "risky times": a soft hint in the deploy question ("Friday 16:40 – really?").
// Unlike the deploy window (DeployWindowConfig: a hard stop that asks for a reason) nothing is blocked here;
// the question only says that the moment is one the person marked. Kept on this Mac, empty by default.

import Foundation

enum RiskyTimes {
    static let key = "riskyTimes"

    /// One block per line: "fri 15:00-24:00", "mon,tue 22:00-06:00" (over midnight), "sat" (the whole day),
    /// "daily 18:00-24:00". Days are the codes of the deploy window (mon … sun) or their full names.
    static func rules(_ text: String) -> [DeployWindowConfig.Rule] {
        text.split(whereSeparator: \.isNewline).compactMap { parse(String($0)) }
    }

    /// The first line that is no block, as typed; nil when every non-empty line reads.
    static func problem(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).map(String.init)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty && parse($0) == nil }
    }

    static func parse(_ line: String) -> DeployWindowConfig.Rule? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first, parts.count <= 2 else { return nil }
        var days: [String] = []
        if !["daily", "*", "every", "täglich"].contains(first.lowercased()) {
            days = first.split(separator: ",").map { DeployWindowConfig.dayCode(String($0)) }
            guard !days.isEmpty, days.allSatisfy({ DeployWindowConfig.weekdays.contains($0) }) else { return nil }
        }
        var from: String?, to: String?
        if parts.count == 2 {
            let t = parts[1].split(separator: "-", omittingEmptySubsequences: false).map { DeployWindowConfig.padded(String($0)) }
            guard t.count == 2, DeployWindowConfig.validTime(t[0]), DeployWindowConfig.validTime(t[1]) else { return nil }
            from = t[0]; to = t[1]
        }
        return DeployWindowConfig.Rule(days: days, from: from, to: to)
    }

    /// Whether `at` falls in a marked block.
    static func isRisky(_ text: String, at: Date = Date(), local: TimeZone = .current) -> Bool {
        let r = rules(text)
        return !r.isEmpty && DeployWindowConfig(deny: r).closed(at: at, local: local)
    }

    /// The line for the deploy question, or nil outside the marked times (and for a preview, which is harmless).
    static func hint(_ text: String, at: Date = Date(), local: TimeZone = .current, locale: Locale = uiLocale) -> String? {
        guard isRisky(text, at: at, local: local) else { return nil }
        let f = DateFormatter(); f.locale = locale; f.timeZone = local; f.setLocalizedDateFormatFromTemplate("EEEE jmm")
        let when = f.string(from: at)
        return L("\(when) is a time you marked as risky – deploy anyway?", "\(when) ist eine Zeit, die du als heikel markiert hast – wirklich deployen?")
    }
}

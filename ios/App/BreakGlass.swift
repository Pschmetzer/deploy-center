// Deploy Center for iPhone — break glass (ideas 74 B132–B135): a production deploy through a freeze or a closed window,
// the phone's `--force`. It needs a real reason, counts against a daily limit from deploy-center.json ("iphone":
// {"breakGlassPerDay": n}; not set or 0: never), goes into the audit log as "deploy.breakglass" and leaves a text for the
// ticket afterwards. Pure: ios/Tests checks it. Nothing here starts a deploy.

import Foundation

enum BreakGlass {
    static let minLength = 10
    /// Words that are no reason on their own.
    static let placeholders: Set<String> = ["test", "testing", "asdf", "xxx", "todo", "tbd", "n/a", "na", "none", "nothing", "because",
                                            "urgent", "dringend", "egal", "fix", "hotfix", "deploy", "please", "bitte", "...", "-"]

    /// Why <reason> is no reason, or nil when it is one: at least 10 characters after trimming, at least two words, not
    /// only placeholder words or one character repeated.
    static func problem(_ reason: String) -> String? {
        let t = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count < minLength { return L("Give a reason of at least \(minLength) characters.", "Einen Grund mit mindestens \(minLength) Zeichen angeben.") }
        let words = t.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "/" }).map(String.init)
        if Set(t.lowercased().filter { !$0.isWhitespace }).count <= 2 || words.count < 2 || words.allSatisfy({ placeholders.contains($0) }) {
            return L("Say what breaks and why it cannot wait (for example: \"checkout down, fix for the payment timeout\").",
                     "Sagen, was kaputt ist und warum es nicht warten kann (zum Beispiel: „Checkout down, Fix für den Payment-Timeout“).")
        }
        return nil
    }

    /// Whether one more break glass is allowed today: <used> of today against the file's limit (nil or 0: never).
    static func allowed(usedToday: Int, perDay: Int?) -> Bool { (perDay ?? 0) > usedToday }

    /// How many break-glass entries <stamps> holds for the day of <now> in <zone>.
    static func usedToday(_ stamps: [Date], now: Date, zone: TimeZone = .current) -> Int {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        return stamps.filter { cal.isDate($0, inSameDayAs: now) }.count
    }

    /// Which team rules a break glass may step over: a freeze and a closed window. Never an observer, a broken file, the
    /// phone switched off or missing approvals.
    static let overridable: Set<String> = ["freeze", "window", "phone.hours"]
    static func canOverride(_ codes: [String]) -> Bool { !codes.isEmpty && codes.allSatisfy { overridable.contains($0) } }

    /// The text to paste into a ticket afterwards: what, when, who, why, which rule was stepped over.
    static func ticket(project: String, platform: String, commit: String?, reason: String, by: String?, at: Date, rules: [String]) -> String {
        let f = ISO8601DateFormatter()
        return [L("Break glass: production deploy from the iPhone app", "Break Glass: Produktions-Deploy aus der iPhone-App"),
                L("Project: ", "Projekt: ") + "\(project) (\(platform))",
                L("Commit: ", "Commit: ") + (commit.map { String($0.prefix(12)) } ?? "–"),
                L("When: ", "Wann: ") + f.string(from: at),
                L("Who: ", "Wer: ") + (by ?? "–"),
                L("Rule stepped over: ", "Übergangene Regel: ") + rules.joined(separator: ", "),
                L("Reason: ", "Grund: ") + String(reason.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)),
                L("Follow-up: review the change, and say in the team why the rule had to give way.",
                  "Nachbereitung: die Änderung prüfen und im Team sagen, warum die Regel weichen musste.")].joined(separator: "\n")
    }
}

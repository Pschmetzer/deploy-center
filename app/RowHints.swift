import Foundation

/// Small rules for the row (Row.swift): when the details button warns, and the "Live since" text.
enum RowHints {
    /// The (i) button is filled orange when the row has a warning to read there: a red risk, or a failed last deploy.
    static func infoWarns(_ i: Item) -> Bool {
        if i.hasNewCommits, i.risk?.isRed == true { return true }
        if case .failed = i.state { return true }
        // Also a failure from before this run of the app, which the row's line names.
        return i.anyFailure
    }

    /// The words in a row's state line that not everyone knows; empty: no "?".
    static func terms(state: RunState, preview: Bool, rolledBack: Bool) -> [GlossaryTerm] {
        switch state {
        case .done: return preview ? [.preview] : rolledBack ? [.rollback] : []
        case .skipped(let why): return why.contains("Ignored Build Step") ? [.ignoreCommand] : []
        default: return []
        }
    }

    /// "Live since 22:31"; plain "Live" without a time or when it is older than a day (the row may show an older deploy).
    static func liveText(since: Date?) -> String {
        guard let d = since, abs(d.timeIntervalSinceNow) < 86_400 else { return L("Live", "Live") }
        return L("Live since \(uiTime(d))", "Live seit \(uiTime(d))")
    }
}

/// A failed build that needs a person, not a code fix: the database itself (a failed Prisma migration such as P3009,
/// or a database the build cannot reach). The row shows "Needs you" with the fix instead of "Fix with Claude".
/// The same rule as `database-state` in lib/x-error-kind.sh; `deploys autofix` refuses these builds too.
enum NeedsYou {
    /// lib/x-error-kind.sh's `database-state` pattern, case-insensitive.
    static let pattern = #"P3009|P3018|migrate resolve|P100[0-9]|P1017|Can.t reach database server|(ECONNREFUSED|connection refused).*(5432|3306)|could not connect to (the )?database"#
    private static let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    /// The script's reason on an "unsupported" autofix fire it refused for this (deploys, autofix).
    static let reasonPrefix = "needs a person (database): "

    /// The first line of a log or error text that makes the build one for a person; nil when code may fix it.
    static func line(in text: String) -> String? {
        guard let regex else { return nil }
        for l in text.split(whereSeparator: \.isNewline) {
            let s = String(l)
            if regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil {
                return String(s.trimmingCharacters(in: .whitespaces).prefix(200))
            }
        }
        return nil
    }

    /// The line from an autofix reason the script wrote; nil for any other reason.
    static func line(reason: String?) -> String? {
        guard let r = reason, r.hasPrefix(reasonPrefix) else { return nil }
        return String(r.dropFirst(reasonPrefix.count))
    }

    /// The row's case: from the refused hand-over, else from the failure text. nil when the row is not failed that way.
    static func line(state: RunState, autofix: RowAutofix?) -> String? {
        if case .unsupported(let r)? = autofix, let l = line(reason: r) { return l }
        if case .failed(let m) = state { return line(in: m) }
        return nil
    }

    /// The chip's words.
    static var title: String { L("Needs you", "Braucht dich") }

    /// The fix, for the tooltip and VoiceOver: what to do, then the line it is about.
    static func hint(_ line: String) -> String {
        L("Code cannot fix this, the database needs you: a failed migration (npx prisma migrate resolve, see migrate status), or the database cannot be reached (address, network rules). Then deploy again.",
          "Code kann das nicht beheben, die Datenbank braucht dich: eine fehlgeschlagene Migration (npx prisma migrate resolve, siehe migrate status) oder die Datenbank ist nicht erreichbar (Adresse, Netzwerkregeln). Danach neu deployen.")
            + "\n" + line
    }
}

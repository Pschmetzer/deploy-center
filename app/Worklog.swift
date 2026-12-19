// Deploy Center — what the sessions checked on a pull request (`deploys worklog list --json`, lib/x-worklog.sh): rebased on
// origin/main, type check, tests, shown next to the pull request in the cloud sessions list. Information only: nothing
// waits for it and no merge is held up; a missing "type check green" entry is one quiet line, never a warning.

import Foundation

/// One pull request or branch of `deploys worklog list --json`.
struct WorklogSummary: Decodable, Equatable {
    struct Check: Decodable, Equatable {
        let check: String
        let ok: Bool?
        let text: String?
        let at: Double?
        let model: String?
    }
    struct Checks: Decodable, Equatable {
        let rebased: Check?
        let typecheck: Check?
        let tests: Check?
    }
    let repo: String
    let pr: Int?
    let branch: String?
    let entries: Int
    let checks: Checks
    let typecheckOk: Bool
}

enum WorklogText {
    /// The list the CLI prints; empty for anything else. Pure.
    static func parse(_ data: Data?) -> [WorklogSummary] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([WorklogSummary].self, from: data)) ?? []
    }

    /// The entry of one pull request (by its number) or, without one, of its branch; repositories match without case. Pure.
    static func match(_ all: [WorklogSummary], repo: String, pr: Int?, branch: String) -> WorklogSummary? {
        let r = repo.lowercased()
        let mine = all.filter { $0.repo.lowercased() == r }
        if let pr, let hit = mine.first(where: { $0.pr == pr }) { return hit }
        return mine.first { $0.pr == nil && $0.branch == branch }
    }

    private static func mark(_ c: WorklogSummary.Check?) -> String? {
        guard let c else { return nil }
        let sign = c.ok == true ? "✓" : (c.ok == false ? "✗" : "·")
        switch c.check {
        case "rebased": return sign + " " + L("rebased", "aufgesetzt")
        case "typecheck": return sign + " " + L("type check", "Typprüfung")
        case "tests": return sign + " " + L("tests", "Tests")
        default: return nil
        }
    }

    /// "✓ rebased · ✓ type check · ✓ tests": the newest entry of each of the three; nil when none is there. Pure.
    static func line(_ s: WorklogSummary?) -> String? {
        guard let s else { return nil }
        let parts = [s.checks.rebased, s.checks.typecheck, s.checks.tests].compactMap(mark)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The quiet note for an open pull request without a "type check green" entry; nil when there is one, or when the
    /// pull request is merged or closed (nothing to say any more). Pure.
    static func hint(_ s: WorklogSummary?, state: String) -> String? {
        guard state != "merged", state != "closed" else { return nil }
        if s?.typecheckOk == true { return nil }
        if s?.checks.typecheck?.ok == false { return L("newest type check: failed", "letzte Typprüfung: fehlgeschlagen") }
        return L("no “type check green” entry", "kein Eintrag „Typprüfung grün“")
    }

    /// The tooltip: each check with its text and model. Pure.
    static func help(_ s: WorklogSummary?) -> String {
        guard let s else {
            return L("No worklog yet. A session adds one: deploys worklog <pr> add typecheck ok \"…\"",
                     "Noch kein Arbeitsprotokoll. Eine Sitzung trägt ein: deploys worklog <pr> add typecheck ok \"…\"")
        }
        let rows = [s.checks.rebased, s.checks.typecheck, s.checks.tests].compactMap { c -> String? in
            guard let c, let m = mark(c) else { return nil }
            var t = m
            if let x = c.text, !x.isEmpty { t += ": " + x }
            if let model = c.model, !model.isEmpty { t += " (" + model + ")" }
            return t
        }
        let head = s.entries == 1 ? L("Worklog (deploys worklog), 1 entry:", "Arbeitsprotokoll (deploys worklog), 1 Eintrag:")
            : L("Worklog (deploys worklog), \(s.entries) entries:", "Arbeitsprotokoll (deploys worklog), \(s.entries) Einträge:")
        return ([head] + rows).joined(separator: "\n")
    }
}

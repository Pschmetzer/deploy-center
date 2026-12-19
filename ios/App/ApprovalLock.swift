// Why the deploy button stays locked while approvals are asked for, fail closed (ideas 74 items 202, 208, 212, 213, 240):
// no token, offline, GitHub's rate limit or an unreadable answer never count as "approved", changes requested lock with a
// hint, and each approval says where it came from. Pure logic (Foundation only, tested by ios/Tests/approvals-tests.swift).
// It decides nothing on GitHub and starts nothing: the button stays a click.

import Foundation

extension Approvals {
    /// What the phone knows when it is about to show the deploy button of a project that needs approvals.
    struct Check: Equatable {
        var need: Int
        var have = 0
        /// Logins whose newest review asks for changes.
        var changesRequestedBy: [String] = []
        /// deploy-center.json `blockOnChangesRequested`; the team file's default is on.
        var blockOnChangesRequested = true
        var hasToken = true
        var online = true
        /// GitHub said no more requests for now (see `isRateLimited`).
        var rateLimited = false
        var resetAt: Date? = nil
        /// GitHub answered, but not in a form that could be counted.
        var readable = true
    }

    /// The reason for the lock. Every case but `needMore` means "could not be checked": the button is locked all the same.
    enum Lock: Equatable {
        /// Item 212: the team file asks for approvals, but there is no GitHub token to read them with.
        case noToken
        /// Item 208.
        case offline
        /// Item 240.
        case rateLimited(resetAt: Date?)
        case unreadable
        /// Item 202.
        case changesRequested(by: [String])
        case needMore(have: Int, need: Int)
    }

    /// nil: approvals do not hold the button back (none needed, or enough and nothing blocks).
    /// The order is the order of the fixes: a token first, then the network, then GitHub, then the people.
    static func lock(_ c: Check) -> Lock? {
        if c.need < 1 { return nil }
        if !c.hasToken { return .noToken }
        if !c.online { return .offline }
        if c.rateLimited { return .rateLimited(resetAt: c.resetAt) }
        if !c.readable { return .unreadable }
        let by = Array(Set(c.changesRequestedBy.filter { !$0.isEmpty })).sorted { $0.lowercased() < $1.lowercased() }
        if c.blockOnChangesRequested && !by.isEmpty { return .changesRequested(by: by) }
        if c.have < c.need { return .needMore(have: max(0, c.have), need: c.need) }
        return nil
    }

    /// The hint under the locked button.
    static func lockText(_ l: Lock, now: Date) -> String {
        switch l {
        case .noToken:
            return L("Locked: the team file asks for approvals and there is no GitHub token to check them. Add one in Settings.",
                     "Gesperrt: Die Teamdatei verlangt Freigaben, und es gibt keinen GitHub-Token, um sie zu prüfen. In den Einstellungen hinzufügen.")
        case .offline:
            return L("Locked: approvals cannot be checked offline.", "Gesperrt: Freigaben sind offline nicht prüfbar.")
        case .rateLimited(let reset):
            if let r = reset, r > now {
                let m = max(1, Int((r.timeIntervalSince(now) / 60).rounded(.up)))
                return L("Locked, not approved: GitHub's rate limit. Try again in \(m) min.",
                         "Gesperrt, nicht freigegeben: GitHub-Ratenlimit. In \(m) Min. erneut versuchen.")
            }
            return L("Locked, not approved: GitHub's rate limit. Try again later.",
                     "Gesperrt, nicht freigegeben: GitHub-Ratenlimit. Später erneut versuchen.")
        case .unreadable:
            return L("Locked: GitHub's answer about approvals could not be read.",
                     "Gesperrt: GitHubs Antwort zu den Freigaben war nicht lesbar.")
        case .changesRequested(let by):
            return L("Locked: changes requested by \(by.joined(separator: ", ")).",
                     "Gesperrt: Änderungen verlangt von \(by.joined(separator: ", ")).")
        case .needMore(let have, let need):
            return L("Locked: \(have) of \(need) approvals.", "Gesperrt: \(have) von \(need) Freigaben.")
        }
    }

    /// Item 240: GitHub's way of saying "rate limit" (429, or 403 with no requests left). Header names in any case.
    static func isRateLimited(status: Int, headers: [String: String]) -> Bool {
        if status == 429 { return true }
        guard status == 403 else { return false }
        return header(headers, "x-ratelimit-remaining")?.trimmingCharacters(in: .whitespaces) == "0" || header(headers, "retry-after") != nil
    }

    /// When the limit lifts: `retry-after` (seconds) wins over `x-ratelimit-reset` (epoch seconds).
    static func resetAt(headers: [String: String], now: Date) -> Date? {
        if let s = header(headers, "retry-after").flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), s >= 0 {
            return now.addingTimeInterval(TimeInterval(s))
        }
        if let e = header(headers, "x-ratelimit-reset").flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), e > 0 {
            return Date(timeIntervalSince1970: TimeInterval(e))
        }
        return nil
    }

    private static func header(_ h: [String: String], _ name: String) -> String? {
        h.first { $0.key.lowercased() == name }?.value
    }

    /// Item 213: where an approval came from, one line: "dev-one · review on PR #12 · 3 h ago".
    static func sourceLine(_ a: TeamRules.Approval, now: Date) -> String {
        var parts = [a.user, via(a.via)]
        if let d = date(a.at) { parts.append(ago(now.timeIntervalSince(d))) }
        return parts.joined(separator: " · ")
    }

    /// TeamRules writes `via` in English (as lib/team.sh); the phone shows it in its language.
    static func via(_ v: String) -> String {
        for (en, de) in [("changes requested on PR #", "Änderungen verlangt in PR #"), ("review on PR #", "Review in PR #"), ("label on #", "Label an #")]
        where v.hasPrefix(en) {
            return L(en, de) + v.dropFirst(en.count)
        }
        return v
    }

    static func ago(_ s: TimeInterval) -> String {
        if s < 60 { return L("just now", "gerade eben") }
        if s < 3600 { let m = Int(s / 60); return L("\(m) min ago", "vor \(m) Min.") }
        if s < 86400 { let h = Int(s / 3600); return L("\(h) h ago", "vor \(h) Std.") }
        let d = Int(s / 86400)
        return d == 1 ? L("1 day ago", "vor 1 Tag") : L("\(d) days ago", "vor \(d) Tagen")
    }
}

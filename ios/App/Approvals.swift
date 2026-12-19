// What the approver sees on the phone, as pure logic (Foundation only, tested by ios/Tests/approvals-tests.swift):
// which pull requests wait for my approval, whether I may approve one myself, and how long an approval still counts.
// It reads what GitHub answered and writes nothing; approving stays a review on GitHub.

import Foundation

enum Approvals {
    /// A pull request as GitHub's pulls list answers it (only what this logic reads).
    struct PullRequest: Equatable {
        var repo: String
        var number: Int
        var title = ""
        var author: String
        var draft = false
        /// requested_reviewers[].login
        var reviewers: [String] = []
        /// requested_teams[].slug, read as "<org>/<slug>" with the repo's owner
        var teams: [String] = []
        var createdAt: String?
        var url: String?
    }

    /// Why a pull request waits for <login>: asked by name, or through a team they are in.
    enum Why: Equatable { case named, team(String) }

    struct Waiting: Equatable {
        var pull: PullRequest
        var why: Why
    }

    /// Item 174: the open pull requests that wait for <login>'s review: not a draft, not their own, and <login> is a requested
    /// reviewer or in a requested team (<myTeams> as "<org>/<slug>", case ignored). Asked by name wins over a team.
    /// Oldest first (a pull request without a time last), then by repo and number.
    static func waitingFor(_ login: String, myTeams: [String], in pulls: [PullRequest]) -> [Waiting] {
        let me = login.lowercased()
        guard !me.isEmpty else { return [] }
        let mine = Set(myTeams.map { $0.lowercased() })
        let out = pulls.compactMap { p -> Waiting? in
            guard !p.draft, p.author.lowercased() != me else { return nil }
            if p.reviewers.contains(where: { $0.lowercased() == me }) { return Waiting(pull: p, why: .named) }
            let owner = p.repo.split(separator: "/").first.map(String.init) ?? ""
            for t in p.teams {
                let full = t.contains("/") ? t : "\(owner)/\(t)"
                if mine.contains(full.lowercased()) { return Waiting(pull: p, why: .team(full)) }
            }
            return nil
        }
        return out.sorted { a, b in
            switch (a.pull.createdAt, b.pull.createdAt) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return (a.pull.repo.lowercased(), a.pull.number) < (b.pull.repo.lowercased(), b.pull.number)
            }
        }
    }

    /// Why the approve button is off, or nil when <login> may approve.
    enum Refusal: Equatable {
        /// The token's login is not known (no token, or GitHub could not be read).
        case loginUnknown
        /// Item 178: the author cannot approve their own pull request (four eyes; GitHub refuses it as well).
        case ownPull
        /// A draft is not ready for review.
        case draft

        var code: String {
            switch self {
            case .loginUnknown: return "login.unknown"
            case .ownPull: return "approve.own"
            case .draft: return "approve.draft"
            }
        }

        var text: String {
            switch self {
            case .loginUnknown: return L("Who you are on GitHub is not known, so you cannot approve here.",
                                         "Wer du auf GitHub bist, ist nicht bekannt, deshalb kannst du hier nicht freigeben.")
            case .ownPull: return L("This is your own pull request: someone else approves it.",
                                    "Das ist dein eigener Pull Request: Jemand anderes gibt ihn frei.")
            case .draft: return L("A draft cannot be approved yet.", "Ein Entwurf kann noch nicht freigegeben werden.")
            }
        }
    }

    /// Item 178: whether <login> may approve <pull>. The self-approval check ignores case, as GitHub logins do.
    static func refusal(_ pull: PullRequest, login: String?) -> Refusal? {
        guard let me = login?.trimmingCharacters(in: .whitespaces), !me.isEmpty else { return .loginUnknown }
        if pull.author.lowercased() == me.lowercased() { return .ownPull }
        if pull.draft { return .draft }
        return nil
    }

    /// GitHub's times, with or without fractions of a second.
    static func date(_ s: String?) -> Date? {
        guard let s = s, !s.isEmpty else { return nil }
        return ISO8601DateFormatter().date(from: s.replacingOccurrences(of: #"\.[0-9]+"#, with: "", options: .regularExpression))
    }

    /// Item 181: how many seconds an approval given at <at> still counts with approvalsValidHours <validHours>: nil when it
    /// counts without end (no limit, or no time known, as lib/team.sh counts it), 0 when it has run out.
    static func remaining(at: String?, validHours: Int?, now: Date) -> TimeInterval? {
        guard let h = validHours, h > 0, let given = date(at) else { return nil }
        return max(0, given.addingTimeInterval(Double(h) * 3600).timeIntervalSince(now))
    }

    /// The same as a short line: "Counts 5 h more", "Counts 40 min more", "Expired". Nil when it counts without end.
    /// Whole hours are rounded down, so the line never promises more than is left.
    static func remainingText(at: String?, validHours: Int?, now: Date) -> String? {
        guard let left = remaining(at: at, validHours: validHours, now: now) else { return nil }
        if left <= 0 { return L("Expired: ask again", "Abgelaufen: neu anfragen") }
        if left < 3600 {
            let m = max(1, Int(left / 60))
            return L("Counts \(m) min more", "Gilt noch \(m) Min.")
        }
        let h = Int(left / 3600)
        return L("Counts \(h) h more", "Gilt noch \(h) Std.")
    }
}

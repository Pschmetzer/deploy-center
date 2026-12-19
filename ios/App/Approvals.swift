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

    // MARK: Sharing an ask (items 192, 193)

    /// What `deploys team ask <project> --json` answers (only what the shared text reads).
    struct Ask: Equatable {
        var project: String
        var platform: String?
        var repo = ""
        var branch = ""
        var sha = ""
        var by = ""
        var need = 0
        var have = 0
        var pullNumber: Int?
        var approveUrl: String?
        var ready = false
        var changesRequested: [String] = []

        /// From the JSON object of `deploys team ask --json`; nil when it names no project.
        init?(json: [String: Any]) {
            guard let p = json["project"] as? String, !p.isEmpty else { return nil }
            project = p
            platform = json["platform"] as? String
            repo = json["repo"] as? String ?? ""
            branch = json["branch"] as? String ?? ""
            sha = json["sha"] as? String ?? ""
            by = json["by"] as? String ?? ""
            need = (json["need"] as? NSNumber)?.intValue ?? 0
            have = (json["have"] as? [Any])?.count ?? 0
            pullNumber = ((json["prs"] as? [[String: Any]])?.first?["number"] as? NSNumber)?.intValue
            approveUrl = json["approveUrl"] as? String
            ready = (json["ready"] as? NSNumber)?.boolValue ?? false
            changesRequested = (json["changesRequested"] as? [[String: Any]] ?? []).compactMap { $0["user"] as? String }
        }
    }

    enum Share: Equatable {
        /// The text to share and the page that approves it (the pull request, else the commit).
        case text(String, link: String?)
        /// Approved already: nothing to ask for.
        case ready
        /// Item 193: the text would carry something LogMask masks (a key in a name, a URL with a password), or masking is
        /// not available: nothing is shared.
        case refused
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    /// The link of the message: GitHub's own page, the pull request, else the commit (names checked, so no odd URL is built).
    static func link(_ a: Ask) -> String? {
        if let u = a.approveUrl, matches(u, "^https://github\\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[0-9]+$") { return u }
        if matches(a.repo, "^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"), matches(a.sha, "^[0-9a-f]{7,40}$") { return "https://github.com/\(a.repo)/commit/\(a.sha)" }
        return nil
    }

    /// Item 192: the same text as integrations/notify/notify.sh --ask (its tests compare both with
    /// ios/Tests/fixtures/team/ask-texts.json), unescaped as a share sheet wants it, with the link as its last line. It asks;
    /// a person approves on GitHub and a person deploys. Item 193: refused when LogMask would change a character of it.
    static func share(_ a: Ask, german: Bool) -> Share {
        if a.ready { return .ready }
        let s7 = String(a.sha.prefix(7)), s12 = String(a.sha.prefix(12)), pf = a.platform ?? "?"
        var t: String
        if german {
            t = "Deploy Center: Freigabe gesucht für \(a.project) (\(pf)), Commit \(s7) auf \(a.repo) \(a.branch). \(a.have) von \(a.need) Freigabe(n), angefragt von \(a.by).\n"
                + (a.pullNumber.map { "Freigeben: ein zustimmendes Review auf PR #\($0)" } ?? "Freigeben: das Label deploy-approved-by:dein-login auf einem offenen Issue, das \(s12) nennt")
                + " (eigene Reviews zählen nicht). Deployt wird danach von einer Person, nicht von dieser Nachricht."
            if !a.changesRequested.isEmpty { t += "\nÄnderungen angefordert von \(a.changesRequested.joined(separator: ", ")): erst klären, dann geht es live." }
        } else {
            t = "Deploy Center: approval wanted for \(a.project) (\(pf)), commit \(s7) on \(a.repo) \(a.branch). \(a.have) of \(a.need) approval(s), asked by \(a.by).\n"
                + (a.pullNumber.map { "Approve: an approving review on PR #\($0)" } ?? "Approve: the label deploy-approved-by:your-login on an open issue that names \(s12)")
                + " (your own reviews do not count). A person deploys it afterwards, not this message."
            if !a.changesRequested.isEmpty { t += "\nChanges requested by \(a.changesRequested.joined(separator: ", ")): resolve them first, then it goes live." }
        }
        let l = link(a)
        if let l { t += "\n\(german ? "Freigeben" : "Approve"): \(l)" }
        guard let masked = LogMask.mask(t), masked == t else { return .refused }
        return .text(t, link: l)
    }

    // MARK: The list filters is:approved and is:needs-approval (item 170)

    /// Where a project's production deploy stands with its approvals.
    enum Status: Equatable {
        /// approvals 0 (or no team file): nothing to approve.
        case notNeeded
        case approved
        case needed(have: Int, need: Int)
        /// Enough approvals, but changes requested hold it back (blockOnChangesRequested).
        case blocked
        /// GitHub could not be read: neither approved nor waiting.
        case unknown
    }

    /// The status from what `deploys team ask --json` (or the phone's own count) found.
    static func status(need: Int, have: Int, changesRequested: Int = 0, readable: Bool = true) -> Status {
        if need < 1 { return .notNeeded }
        if !readable { return .unknown }
        if have < need { return .needed(have: max(0, have), need: need) }
        return changesRequested > 0 ? .blocked : .approved
    }

    /// The `is:` words of the list (ListQuery.swift). Not known (nil) matches neither: the list does not guess.
    static let filterWords = ["approved", "needs-approval"]

    static func matches(_ word: String, _ s: Status?) -> Bool {
        switch (word, s) {
        case ("approved", .approved?): return true
        case ("needs-approval", .needed?), ("needs-approval", .blocked?): return true
        default: return false
        }
    }
}

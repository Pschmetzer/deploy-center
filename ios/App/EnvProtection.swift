// Deploy Center for iPhone — the protections the hosts keep themselves (ideas 74 B145, B148, B149, B153, B154): GitHub
// environments (required reviewers, wait timer, branch policy), Vercel's deployment protection of previews, and whether
// the branch deploy-center.json is read from is protected enough to trust its rules. Pure: answers are handed in.

import Foundation

enum EnvProtection {
    // MARK: GitHub environments

    struct Environment: Equatable {
        var name: String
        var reviewers: [String] = []
        var preventSelfReview = false
        var waitMinutes = 0
        var branchPolicy: String?    // "protected branches", "selected branches", nil: any branch
    }

    /// One environment of `GET /repos/<r>/environments` (`environments[]`).
    static func environment(_ d: [String: Any]) -> Environment? {
        guard let name = d["name"] as? String else { return nil }
        var e = Environment(name: name)
        for r in d["protection_rules"] as? [[String: Any]] ?? [] {
            switch r["type"] as? String {
            case "required_reviewers":
                e.preventSelfReview = r["prevent_self_review"] as? Bool ?? false
                for rv in r["reviewers"] as? [[String: Any]] ?? [] {
                    let who = rv["reviewer"] as? [String: Any]
                    if let l = (who?["login"] as? String) ?? (who?["slug"] as? String).map({ "team " + $0 }) { e.reviewers.append(l) }
                }
            case "wait_timer": e.waitMinutes = r["wait_timer"] as? Int ?? 0
            case "branch_policy": break
            default: break
            }
        }
        if let p = d["deployment_branch_policy"] as? [String: Any] {
            if p["protected_branches"] as? Bool == true { e.branchPolicy = L("protected branches", "geschützte Branches") }
            else if p["custom_branch_policies"] as? Bool == true { e.branchPolicy = L("selected branches", "ausgewählte Branches") }
        }
        return e
    }

    static func text(_ e: Environment) -> String {
        var parts: [String] = []
        if !e.reviewers.isEmpty {
            parts.append(L("needs a review by \(e.reviewers.joined(separator: ", "))", "braucht ein Review von \(e.reviewers.joined(separator: ", "))")
                         + (e.preventSelfReview ? L(" (not your own)", " (nicht das eigene)") : ""))
        }
        if e.waitMinutes > 0 { parts.append(L("waits \(e.waitMinutes) min", "wartet \(e.waitMinutes) Min.")) }
        if let b = e.branchPolicy { parts.append(L("only from \(b)", "nur aus \(b)")) }
        return "\(e.name): " + (parts.isEmpty ? L("no protection rules", "keine Schutzregeln") : parts.joined(separator: "; "))
    }

    /// A deployment that GitHub holds for a review (B146): its newest status is "waiting".
    static func waitingForReview(statuses: [[String: Any]]) -> Bool { (statuses.first?["state"] as? String) == "waiting" }

    // MARK: Vercel deployment protection (B148, B149)

    enum Preview: Equatable { case open, sso, password, both, unknown }

    /// From a project of `/v9/projects`: `ssoProtection` and `passwordProtection` (objects, or null when off).
    static func vercel(_ project: [String: Any]) -> Preview {
        guard project.keys.contains("ssoProtection") || project.keys.contains("passwordProtection") else { return .unknown }
        let sso = project["ssoProtection"] is [String: Any], pw = project["passwordProtection"] is [String: Any]
        return sso && pw ? .both : sso ? .sso : pw ? .password : .open
    }

    static func previewText(_ p: Preview) -> String? {
        switch p {
        case .sso: return L("Previews ask for a Vercel login.", "Previews fragen nach einem Vercel-Login.")
        case .password: return L("Previews ask for a password.", "Previews fragen nach einem Passwort.")
        case .both: return L("Previews ask for a Vercel login or a password.", "Previews fragen nach Vercel-Login oder Passwort.")
        case .open: return L("Previews are public: anyone with the link sees them.", "Previews sind öffentlich: jeder mit dem Link sieht sie.")
        case .unknown: return nil
        }
    }

    /// A risk hint for a public preview of a private repository.
    static func previewRisk(_ p: Preview, privateRepo: Bool) -> String? {
        guard p == .open, privateRepo else { return nil }
        return L("The code is private, but its previews are public. Turn on Vercel Authentication if they show unreleased work.",
                 "Der Code ist privat, die Previews aber öffentlich. Vercel Authentication einschalten, wenn sie Unveröffentlichtes zeigen.")
    }

    // MARK: Trust in deploy-center.json (B153, B154, B155)

    /// Required approving reviews of `GET /repos/<r>/branches/<b>/protection` (nil: no pull request rule, or not readable).
    static func requiredReviews(_ protection: [String: Any]?) -> Int? {
        (protection?["required_pull_request_reviews"] as? [String: Any])?["required_approving_review_count"] as? Int
    }

    /// Whether the rules of a file on <branch> are trusted: the default branch, protected with at least one review.
    /// A file from another branch or an unprotected one is read but flagged; with <strict> (from the MDM) it is not used.
    static func fileTrusted(branch: String, defaultBranch: String, reviews: Int?) -> Bool {
        branch == defaultBranch && (reviews ?? 0) >= 1
    }

    static func trustText(branch: String, defaultBranch: String, reviews: Int?) -> String? {
        if branch != defaultBranch { return L("deploy-center.json was read from \(branch), not from \(defaultBranch).", "deploy-center.json kam aus \(branch), nicht aus \(defaultBranch).") }
        if (reviews ?? 0) < 1 { return L("\(defaultBranch) needs no review, so anyone who can push can change the team rules.", "\(defaultBranch) braucht kein Review, also kann jeder mit Push-Recht die Teamregeln ändern.") }
        return nil
    }

    /// A change of the team file within 24 hours (B155), from the newest commit of `commits?path=deploy-center.json`.
    static func recentChange(_ commits: [[String: Any]], now: Date) -> String? {
        guard let c = commits.first, let d = (c["commit"] as? [String: Any])?["committer"] as? [String: Any],
              let s = d["date"] as? String, let at = ISO8601DateFormatter().date(from: s), now.timeIntervalSince(at) < 86_400 else { return nil }
        let who = (c["author"] as? [String: Any])?["login"] as? String ?? (d["name"] as? String) ?? "?"
        let h = max(0, Int(now.timeIntervalSince(at) / 3600))
        return L("deploy-center.json changed \(h) h ago, by \(who).", "deploy-center.json wurde vor \(h) Std. geändert, von \(who).")
    }
}

/// The team file as the phone keeps it between reads (idea B92): the bytes, the ETag, when it was read. Fresh for 10
/// minutes; after that it is still used, marked stale; after 7 days it is no proof of anything and a deploy waits
/// for a fresh read (fail closed).
struct TeamFileCache: Codable, Equatable {
    var data: Data
    var etag: String?
    var readAt: Date
    var source: String           // "owner/repo@branch"

    static let fresh: TimeInterval = 600, maxAge: TimeInterval = 7 * 86_400
    enum State: Equatable { case fresh, stale, expired }

    func state(now: Date) -> State {
        let age = now.timeIntervalSince(readAt)
        if age < 0 || age >= Self.maxAge { return .expired }
        return age < Self.fresh ? .fresh : .stale
    }

    func note(now: Date) -> String? {
        switch state(now: now) {
        case .fresh: return nil
        case .stale: return L("Team rules from \(source), read \(Int(now.timeIntervalSince(readAt) / 60)) min ago.", "Teamregeln aus \(source), vor \(Int(now.timeIntervalSince(readAt) / 60)) Min. gelesen.")
        case .expired: return L("The team rules of \(source) are too old to rely on; production deploys wait for a fresh read.", "Die Teamregeln aus \(source) sind zu alt; Produktions-Deploys warten auf ein frisches Lesen.")
        }
    }
}

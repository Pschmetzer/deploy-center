// Deploy Center for iPhone — the change records the phone keeps in step with `deploys change` on the Mac (IDEEN-74
// K855, K857, K862, K864, K869, K871): the ticket named in a text, how many of the commits going out are one's own,
// break-glass deploys still without a follow-up note, and the wait after the newest commit (cooldownMinutes).
// Pure: ios/Tests checks it. Nothing here starts a deploy.

import Foundation

enum Ticket {
    /// Words that look like a ticket key and are none (UTF-8, ISO-8601, SHA-256 …); Policy.hasTicket and `deploys` use the same.
    static let notTickets: Set<String> = ["UTF", "ISO", "SHA", "RFC", "TLS", "SSL", "HTTP", "IPV", "MD", "ES", "WCAG"]
    /// The first ticket named in the text: OPS-123 (not UTF-8, ISO-8601, SHA-256 …), else #42. As change_ticket_in.
    static func find(in text: String) -> String? {
        let text = withoutPRNumber(text)
        let ns = text as NSString
        if let re = try? NSRegularExpression(pattern: #"\b([A-Z][A-Z0-9]{1,9})-[0-9]+\b"#) {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            where !notTickets.contains(ns.substring(with: m.range(at: 1))) {
                return String(ns.substring(with: m.range).prefix(80))
            }
        }
        if let r = text.range(of: #"#[0-9]+\b"#, options: .regularExpression) { return String(text[r]) }
        return nil
    }
    /// Without the number of the pull request itself, as GitHub puts it in a squash or merge commit ("(#12)" at the end of
    /// a line, "Merge pull request #12"): that is no ticket. The same pattern as change_ticket_in and policy_has_ticket.
    static func withoutPRNumber(_ text: String) -> String {
        text.replacingOccurrences(of: #"\(#[0-9]+\)[ \t\r]*(?=\n|$)|Merge pull request #[0-9]+"#, with: "", options: .regularExpression)
    }
    /// The ticket of a deploy: the one typed in, else one in the commit message or pull request title.
    static func of(typed: String, commit: String) -> String? {
        find(in: typed.trimmingCharacters(in: .whitespacesAndNewlines)) ?? find(in: commit)
    }
}

enum OwnCommits {
    /// How many of the commits going out the person wrote (logins compared without case): K869.
    static func share(authors: [String], me: String) -> (own: Int, total: Int) {
        let m = me.lowercased()
        guard !m.isEmpty else { return (0, authors.count) }
        return (authors.filter { $0.lowercased() == m }.count, authors.count)
    }
    /// The line in the deploy question: "You wrote 3 of the 4 commits."; nil when none is the person's.
    static func note(authors: [String], me: String) -> String? {
        let s = share(authors: authors, me: me)
        guard s.own > 0 else { return nil }
        return s.total == 1 ? L("You wrote this commit.", "Diesen Commit hast du geschrieben.")
                            : L("You wrote \(s.own) of the \(s.total) commits.", "Du hast \(s.own) der \(s.total) Commits geschrieben.")
    }
    /// The line before a production deploy of one's own commits without a second person's approval (K868); nil otherwise.
    static func hint(authors: [String], me: String, approvedByOther: Bool) -> String? {
        let s = share(authors: authors, me: me)
        guard s.own > 0, !approvedByOther else { return nil }
        return L("You wrote \(s.own) of the \(s.total) commits. Nobody else has approved them.",
                 "Du hast \(s.own) der \(s.total) Commits geschrieben. Niemand sonst hat sie freigegeben.")
    }
}

enum Followup {
    struct Forced: Equatable { var id: String; var at: Date; var project: String }
    /// The id of a break-glass deploy, as `deploys change breakglass` shows it: "<epoch seconds>-<project>".
    static func id(at: Date, project: String) -> String { "\(Int(at.timeIntervalSince1970))-\(project)" }
    /// The break-glass deploys without a follow-up note (notes name the id they follow up).
    static func open(_ forced: [Forced], notedIDs: Set<String>) -> [Forced] { forced.filter { !notedIDs.contains($0.id) } }
    /// Those older than <hours> (the reminder after 24 hours; the policy's 48 hours are the limit): K862.
    static func due(_ forced: [Forced], notedIDs: Set<String>, now: Date, hours: Double = 24) -> [Forced] {
        open(forced, notedIDs: notedIDs).filter { now.timeIntervalSince($0.at) >= hours * 3600 }
    }
    static func reminder(_ due: [Forced]) -> String? {
        guard let first = due.first else { return nil }
        return due.count == 1
            ? L("The follow-up of the break-glass deploy of \(first.project) is open.", "Die Nachbereitung des Notfall-Deploys von \(first.project) ist offen.")
            : L("\(due.count) break-glass deploys have no follow-up yet.", "\(due.count) Notfall-Deploys haben noch keine Nachbereitung.")
    }
    /// The audit entry of a follow-up note (K864/K865); nil when the note is empty.
    static func entry(_ f: Forced, note: String, by: String, platform: String, at: Date, ticket: String? = nil) -> AuditLog.Entry? {
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        return AuditLog.Entry(at: at, event: .followup, platform: platform, name: f.project, detail: "\(f.id): \(n)", by: by, ticket: ticket)
    }
}

enum Cooldown {
    /// Minutes still to wait before a production deploy (cooldownMinutes of deploy-center.json): nil when there is no wait.
    static func minutesLeft(newestCommit: Date?, cooldown: Int?, now: Date) -> Int? {
        guard let c = cooldown, c > 0, let t = newestCommit else { return nil }
        let left = Double(c) * 60 - now.timeIntervalSince(t)
        return left > 0 ? Int((left / 60).rounded(.up)) : nil
    }
    static func text(_ minutes: Int) -> String {
        L("The newest commit is too new: \(minutes) min to wait (cooldownMinutes).", "Der neueste Commit ist zu neu: noch \(minutes) Min. warten (cooldownMinutes).")
    }
}

// Deploy Center for iPhone — more approval rules of deploy-center.json, the same ones `deploys deploy` checks in
// lib/teampolicy.sh (ideas 74 items 185, 186, 211, 235): hotfixApprovals (a pull request labelled hotfix or emergency
// needs fewer approvals), requireCodeOwner (only owners of a changed path count, by CODEOWNERS, the last matching line
// wins) and production (a Render service that is production). And the flow around an approval (166, 171, 200, 201,
// 215, 233, 239): GitHub's reviews as the CLI reads them, when to say "approved, ready", when to remind, whom to ask
// next, which preview to promote, how often GitHub is asked.
//
// Pure (Foundation only, tested by ios/Tests/approval-rules-tests.swift): the caller reads GitHub and hands in plain
// inputs. An input a rule needs but that is nil could not be read, and the rule does not let the approval count (fail
// closed). Nothing here starts, stops, writes a review or asks anybody.

import Foundation

extension TeamPolicy {
    /// The rules of this file, read from the project's entry over the top level (as `read`).
    struct ApprovalExtras: Equatable {
        /// How many approvals a hotfix needs; nil: no exception. Only ever fewer than the rule asks for.
        var hotfixApprovals: Int?
        var requireCodeOwner = false
        /// The project is production (Render has no such mark of its own).
        var production = false
        var problems: [String] = []
    }

    static let extraKeys = ["hotfixApprovals", "requireCodeOwner", "production"]

    static func readExtras(_ data: Data, project: String?) -> ApprovalExtras {
        var r = ApprovalExtras()
        guard let top = TeamFileText.object(data) else { r.problems.append("deploy-center.json is no JSON object."); return r }
        let entry = project.flatMap { (top["projects"] as? [String: Any])?[$0] as? [String: Any] } ?? [:]
        func v(_ k: String) -> Any? { entry[k] ?? top[k] }
        func isBool(_ x: Any) -> Bool { (x as? NSNumber).map { String(cString: $0.objCType) == "c" } ?? false }
        for k in ["requireCodeOwner", "production"] {
            guard let x = v(k) else { continue }
            if isBool(x), let b = (x as? NSNumber)?.boolValue { if k == "production" { r.production = b } else { r.requireCodeOwner = b } }
            else { r.problems.append("\(k): true or false") }
        }
        if let x = v("hotfixApprovals") {
            if let n = x as? NSNumber, !isBool(n), n.doubleValue == n.doubleValue.rounded(), (0...10).contains(n.intValue) { r.hotfixApprovals = n.intValue }
            else { r.problems.append("hotfixApprovals: a whole number from 0 to 10") }
        }
        return r
    }

    /// The labels that make a pull request a hotfix (any case), as lib/teampolicy.sh reads them.
    static let hotfixLabels: Set<String> = ["hotfix", "emergency"]

    /// Item 235: how many approvals a commit needs when its pull requests carry <labels>. Never more than <need>; nil
    /// labels (not readable) leave the rule as it is.
    static func hotfixNeed(_ x: ApprovalExtras, need: Int, labels: [String]?) -> (need: Int, hotfix: Bool) {
        guard let hf = x.hotfixApprovals, hf < need, let l = labels, l.contains(where: { hotfixLabels.contains($0.lowercased()) }) else { return (need, false) }
        return (hf, true)
    }

    // MARK: CODEOWNERS (items 185, 186)

    struct OwnerLine: Equatable { var pattern: String; var owners: [String] }

    /// The lines of a CODEOWNERS file: comments and empty lines left out, an owner is `@login`, `@org/team` or an e-mail
    /// (kept as written, lower case). A line with a pattern only takes the ownership away (no owner).
    static func codeOwners(_ text: String) -> [OwnerLine] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let l = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let parts = l.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let p = parts.first else { return nil }
            return OwnerLine(pattern: p, owners: parts.dropFirst().map { ($0.hasPrefix("@") ? String($0.dropFirst()) : $0).lowercased() })
        }
    }

    /// A CODEOWNERS pattern as a regex: as globPattern, except that a last part with * or ? (not "**") matches only
    /// files right there, as GitHub reads it: "docs/*" owns docs/a.md, not docs/a/b.md; "docs/" owns all below.
    static func ownerPattern(_ p: String) -> String {
        let re = globPattern(p), last = p.split(separator: "/").last.map(String.init) ?? p
        guard !p.hasSuffix("/"), !p.hasSuffix("**"), last.contains("*") || last.contains("?"), re.hasSuffix("(/.*)?$") else { return re }
        return String(re.dropLast(7)) + "$"
    }

    /// The owners of one path: the last line that matches wins, as on GitHub.
    static func owners(of path: String, _ lines: [OwnerLine]) -> [String] {
        for l in lines.reversed() {
            guard let re = try? NSRegularExpression(pattern: ownerPattern(l.pattern)) else { continue }
            if re.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil { return l.owners }
        }
        return []
    }

    struct OwnerCheck: Equatable {
        /// The approvers who own at least one changed path.
        var owners: [String] = []
        /// The approvers who own none: their approval does not count.
        var notOwner: [String] = []
    }

    /// Item 185: which of <approvers> own a changed path. <teams>: "org/team" → its active members (lower case); a team
    /// that is not there could not be read, and its members do not count. No CODEOWNERS (nil) or unknown paths (nil):
    /// no approval counts.
    static func codeOwnerCheck(approvers: [String], paths: [String]?, codeOwners text: String?, teams: [String: [String]]) -> OwnerCheck {
        guard let text, let paths, !paths.isEmpty else { return OwnerCheck(owners: [], notOwner: approvers) }
        let lines = codeOwners(text)
        let all = Set(paths.flatMap { owners(of: $0, lines) })
        var out = OwnerCheck()
        for a in approvers {
            let me = a.lowercased()
            let own = all.contains(me) || all.contains { $0.contains("/") && (teams[$0] ?? []).contains(me) }
            if own { out.owners.append(a) } else { out.notOwner.append(a) }
        }
        return out
    }

    /// The line the refusal adds, as lib/team.sh writes it.
    static func notOwnerLine(_ c: OwnerCheck) -> String? {
        c.notOwner.isEmpty ? nil : L("Not an owner of a changed path (requireCodeOwner): \(c.notOwner.joined(separator: ", ")).",
                                     "Kein Besitzer eines geänderten Pfads (requireCodeOwner): \(c.notOwner.joined(separator: ", ")).")
    }

    /// Item 201: who to ask next once an ask waited <escalateAfter>: owners of the changed paths not asked yet and not
    /// the author, people first, at most 3. Empty before that time.
    static func escalation(askedAt: Date, now: Date, escalateAfter: TimeInterval = 8 * 3600, paths: [String], codeOwners text: String?,
                           asked: [String], author: String) -> [String] {
        guard now.timeIntervalSince(askedAt) >= escalateAfter, let text else { return [] }
        let lines = codeOwners(text)
        let skip = Set((asked + [author]).map { $0.lowercased() })
        var seen = Set<String>(), out: [String] = []
        for o in paths.flatMap({ owners(of: $0, lines) }) where !skip.contains(o) && seen.insert(o).inserted { out.append(o) }
        return Array((out.filter { !$0.contains("/") } + out.filter { $0.contains("/") }).prefix(3))
    }
}

extension TeamRules {
    /// Item 166: GitHub's `pulls/<n>/reviews` answer as the CLI reads it, so the same fixtures (tests/fixtures/team/api)
    /// give the same count on the phone. A review without a login is left out; a Bot account is marked "[bot]".
    static func reviews(fromGitHub data: Data) -> [Review] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return list.compactMap { r in
            guard let user = r["user"] as? [String: Any], var login = user["login"] as? String, !login.isEmpty else { return nil }
            // GitHub marks an app account as type Bot even when its login has no "[bot]": as the CLI, it never approves.
            if (user["type"] as? String) == "Bot", !login.hasSuffix("[bot]") { login += "[bot]" }
            return Review(login: login, state: r["state"] as? String ?? "", commitID: r["commit_id"] as? String,
                          submittedAt: r["submitted_at"] as? String, url: r["html_url"] as? String,
                          association: r["author_association"] as? String)
        }
    }
}

extension Approvals {
    /// Item 171: say "approved, ready to deploy" when the count reaches what is needed, once: not before, not again.
    static func becameReady(before: (have: Int, need: Int)?, now: (have: Int, need: Int)) -> Bool {
        guard now.need > 0, now.have >= now.need else { return false }
        guard let b = before else { return false }
        return b.have < b.need
    }

    /// Item 200: when to remind of an ask nobody answered: <after> past the ask (4 h), moved out of quiet hours to their
    /// end. Nil once it was answered or the reminder time is more than a day gone (no stale reminders).
    static func reminder(askedAt: Date, answered: Bool, now: Date, after: TimeInterval = 4 * 3600,
                         quiet: (from: Int, to: Int)? = nil, zone: TimeZone = .current) -> Date? {
        guard !answered else { return nil }
        var at = askedAt.addingTimeInterval(after)
        if let q = quiet, q.from != q.to {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
            let h = cal.component(.hour, from: at)
            let inQuiet = q.from < q.to ? (h >= q.from && h < q.to) : (h >= q.from || h < q.to)
            if inQuiet, let end = cal.nextDate(after: at, matching: DateComponents(hour: q.to, minute: 0), matchingPolicy: .nextTime) { at = end }
        }
        return now.timeIntervalSince(at) > 86400 ? nil : at
    }

    struct MemberCheck: Equatable { var project: String; var allowed: Bool; var why: String }

    /// Item 215: a group deploy asks each member on its own; the ones that may not go are listed first, so nothing
    /// starts half: `ready` is true only when every member may go.
    static func group(_ members: [MemberCheck]) -> (ready: Bool, blocked: [MemberCheck], free: [String]) {
        let blocked = members.filter { !$0.allowed }
        return (blocked.isEmpty && !members.isEmpty, blocked, members.filter(\.allowed).map(\.project))
    }

    struct Preview: Equatable { var id: String; var sha: String?; var state: String; var target: String?; var createdAt: Date? }

    /// Item 233: what "promote" takes to production: the newest ready preview of exactly the approved commit. Nil when
    /// there is none (then nothing is promoted: a preview of another commit would carry code nobody approved).
    static func promoteTarget(approvedSHA: String, previews: [Preview]) -> Preview? {
        let want = approvedSHA.lowercased()
        guard want.count >= 7 else { return nil }
        return previews.filter { p in
            guard let s = p.sha?.lowercased(), s.count >= 7 else { return false }
            return (s.hasPrefix(want) || want.hasPrefix(s)) && p.state.uppercased() == "READY" && (p.target ?? "preview") != "production"
        }.max { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }

    /// Item 239: the approval check asks GitHub at most once per project and commit in <ttl> (2 min) and counts its calls.
    struct CheckCache {
        var ttl: TimeInterval = 120
        private(set) var calls = 0
        private var kept: [String: (at: Date, have: Int, need: Int)] = [:]

        init(ttl: TimeInterval = 120) { self.ttl = ttl }

        /// The kept answer, while it is fresh.
        func fresh(project: String, sha: String, now: Date) -> (have: Int, need: Int)? {
            guard let k = kept[project + "@" + sha], now.timeIntervalSince(k.at) < ttl, now >= k.at else { return nil }
            return (k.have, k.need)
        }

        /// Keeps an answer that cost <calls> requests. A failed read is not kept (it is asked again next time).
        mutating func keep(project: String, sha: String, have: Int, need: Int, calls n: Int, now: Date) {
            calls += max(0, n)
            kept[project + "@" + sha] = (now, have, need)
            if kept.count > 200, let oldest = kept.min(by: { $0.value.at < $1.value.at })?.key { kept[oldest] = nil }
        }

        mutating func failed(calls n: Int) { calls += max(0, n) }
    }

    /// Item 248: the line of the diagnostics: which rules apply and how the check came out, without a name or a login.
    static func diagnosticsLine(need: Int, have: Int, rules: [String], readable: Bool) -> String {
        let r = rules.isEmpty ? "approvals" : rules.sorted().joined(separator: ", ")
        let result = !readable ? "not readable (locked)" : (have >= need ? "enough" : "missing \(need - have)")
        return "Approvals: \(have) of \(need) (\(r)): \(result)"
    }
}

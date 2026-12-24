// Pure rules behind the commits and the waiting change of a project's detail (IDEEN-74 B, items 480-541).
// No UIKit: ios/test.sh compiles it. It reads what is loaded and asks nobody.

import Foundation

enum DetailCommits {
    /// The newest build that ended, when it went through: when it ended and how long it took (B480). Nil while the newest
    /// one failed or was canceled, or without times.
    static func lastFinished(_ records: [DeployRecord]) -> (at: Date, took: TimeInterval)? {
        let ended = records.filter { $0.at != nil && $0.finishedAt != nil }
        guard let r = ended.max(by: { $0.at! < $1.at! }), ["ready", "live", "deactivated"].contains(r.state.lowercased()),
              let a = r.at, let b = r.finishedAt, b >= a else { return nil }
        return (b, b.timeIntervalSince(a))
    }

    /// Build minutes since `since`, from the history read before (B495): every build that ran counts, failed ones too.
    /// Nil when none is known, so no "0 min" is guessed.
    static func buildMinutes(_ records: [DeployRecord], since: Date) -> Int? {
        let s = records.compactMap { r -> TimeInterval? in
            guard let a = r.at, let b = r.finishedAt, a >= since, b > a, r.state.lowercased() != "canceled" else { return nil }
            return b.timeIntervalSince(a)
        }
        guard !s.isEmpty else { return nil }
        return max(1, Int((s.reduce(0, +) / 60).rounded()))
    }

    /// The first day of this month: where "this month" begins.
    static func monthStart(_ now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
    }

    /// The Render footer under auto-deploy (B494, B495): without a branch the sentence names none, with known minutes it adds them.
    static func renderAutoText(branch: String?, minutes: Int?) -> String {
        let base: String
        if let b = branch, !b.isEmpty {
            base = L("Every push to \(b) builds and goes live, and each build can cost build minutes", "Jeder Push auf \(b) baut und geht live, und jeder Build kann Build-Minuten kosten")
        } else {
            base = L("Every push builds and goes live, and each build can cost build minutes", "Jeder Push baut und geht live, und jeder Build kann Build-Minuten kosten")
        }
        guard let m = minutes else { return base + "." }
        return base + L(" (~\(m) min this month in the history read).", " (~\(m) Min. diesen Monat im gelesenen Verlauf).")
    }

    /// "Vercel could not be reached just now. Showing the state last read at 14:05." (B496); the day too when it is not today.
    static func staleText(provider: String, readAt: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let d = readAt else {
            return L("\(provider) could not be reached just now. Showing the last state read.", "\(provider) war gerade nicht erreichbar. Gezeigt wird der zuletzt gelesene Stand.")
        }
        var st = calendar.isDate(d, inSameDayAs: now) ? Date.FormatStyle(date: .omitted, time: .shortened) : Date.FormatStyle(date: .abbreviated, time: .shortened)
        st = st.locale(appLocale); st.timeZone = calendar.timeZone
        let t = d.formatted(st)
        return L("\(provider) could not be reached just now. Showing the state last read at \(t).", "\(provider) war gerade nicht erreichbar. Gezeigt wird der Stand von \(t).")
    }

    /// The banner of an open detail without a network; with the day when the state is not from today.
    static func offlineText(readAt: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let d = readAt else { return L("Offline.", "Offline.") }
        var st = calendar.isDate(d, inSameDayAs: now) ? Date.FormatStyle(date: .omitted, time: .shortened) : Date.FormatStyle(date: .abbreviated, time: .shortened)
        st = st.locale(appLocale); st.timeZone = calendar.timeZone
        let t = d.formatted(st)
        return L("Offline – last state from \(t).", "Offline – Stand von \(t).")
    }

    /// The same commit, also when one side has only the short id (B502).
    static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, !a.isEmpty, !b.isEmpty else { return false }
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    /// "by Alex", "3 authors: a, b, c", "5 authors: a, b, c +2" (B511, B512); nil without authors.
    static func authorsLine(_ a: [String]) -> String? {
        switch a.count {
        case 0: return nil
        case 1: return L("by \(a[0])", "von \(a[0])")
        default:
            let rest = a.count - 3
            return L("\(a.count) authors", "\(a.count) Autoren") + ": " + a.prefix(3).joined(separator: ", ") + (rest > 0 ? " +\(rest)" : "")
        }
    }

    /// The commit's page on GitHub, nil unless the repository looks like `owner/name` (B518).
    static func commitURL(repo: String?, sha: String?) -> URL? {
        guard let s = sha, !s.isEmpty, s.allSatisfy({ $0.isHexDigit }), let u = repo.flatMap(DetailStatus.repoURL) else { return nil }
        return URL(string: u.absoluteString + "/commit/" + s)
    }

    /// GitHub's comparison of live and newest: every waiting commit, also the older ones the app leaves out (B540).
    static func compareURL(repo: String?, live: String?, head: String?) -> URL? {
        guard let l = live, let h = head, !same(l, h), (l + h).allSatisfy({ $0.isHexDigit }), let u = repo.flatMap(DetailStatus.repoURL) else { return nil }
        return URL(string: u.absoluteString + "/compare/\(l)...\(h)")
    }

    /// The Conventional Commits type of a title ("feat", "fix!", …) and the rest (B522); nil for any other title.
    static func conventional(_ title: String) -> (type: String, rest: String)? {
        let known = ["feat", "fix", "chore", "docs", "refactor", "perf", "test", "build", "ci", "style", "revert"]
        guard let m = title.range(of: #"^[A-Za-z]+(\([^)]*\))?!?:\s+"#, options: .regularExpression) else { return nil }
        let head = String(title[m])
        let type = String(head.prefix { $0.isLetter }).lowercased()
        guard known.contains(type) else { return nil }
        let rest = String(title[m.upperBound...])
        return rest.isEmpty ? nil : (type + (head.contains("!") ? "!" : ""), rest)
    }

    /// "3 commits go live with the next deploy" (B528).
    static func goesLiveHeader(_ n: Int, atLeast: Bool = false) -> String {
        let c = plural(n, ("commit", "Commit"), ("commits", "Commits"), atLeast: atLeast)
        return n == 1 && !atLeast ? L("\(c) goes live with the next deploy", "\(c) geht mit dem nächsten Deploy live")
                                  : L("\(c) go live with the next deploy", "\(c) gehen mit dem nächsten Deploy live")
    }

    /// "Newest first; 12 older commits not shown." with the right grammar in German too (B541).
    static func olderNotShown(_ n: Int) -> String {
        n == 1 ? L("Newest first; 1 older commit not shown.", "Neueste zuerst; 1 älterer Commit nicht gezeigt.")
               : L("Newest first; \(n) older commits not shown.", "Neueste zuerst; \(n) ältere Commits nicht gezeigt.")
    }
}

/// The waiting commits as release notes (B529, B530): plain text for a chat, Markdown for a pull request.
enum ReleaseNotes {
    private struct Line { let title: String; let author: String?; let sha: String? }
    private static func lines(titles: [String], info: PendingInfo?) -> [Line] {
        if let c = info?.commits, !c.isEmpty { return c.map { Line(title: $0.title, author: $0.author, sha: $0.sha) } }
        return titles.map { Line(title: $0, author: nil, sha: nil) }
    }
    private static func head(_ name: String, _ n: Int) -> String { name + " – " + plural(n, ("change", "Änderung"), ("changes", "Änderungen")) }

    /// "shop-web – 2 changes\n- feat: cart (Alex)\n- Fix login".
    static func text(name: String, titles: [String], info: PendingInfo?) -> String {
        let l = lines(titles: titles, info: info)
        return ([head(name, l.count)] + l.map { "- " + $0.title + ($0.author.map { " (\($0))" } ?? "") }).joined(separator: "\n")
    }

    /// "**shop-web** – 2 changes\n\n- feat: cart (`a1b2c3d`, Alex)".
    static func markdown(name: String, titles: [String], info: PendingInfo?) -> String {
        let l = lines(titles: titles, info: info)
        let items = l.map { x -> String in
            let extra = [x.sha.map { "`\($0.prefix(7))`" }, x.author].compactMap { $0 }
            return "- " + x.title + (extra.isEmpty ? "" : " (" + extra.joined(separator: ", ") + ")")
        }
        return (["**\(name)** – " + plural(l.count, ("change", "Änderung"), ("changes", "Änderungen")), ""] + items).joined(separator: "\n")
    }
}

extension PendingInfo.Commit {
    /// A row id that stays when the list is read again (B516): the commit id, or title and place.
    func rowId(_ index: Int) -> String { sha ?? "\(index)|\(title)" }
}

extension RiskHint {
    /// An icon per hint, so each one reads as its own line (B532).
    var symbol: String {
        switch self {
        case .migration: return "cylinder.split.1x2"
        case .env: return "key"
        case .bigQueue: return "square.stack.3d.up"
        case .revert: return "arrow.uturn.backward"
        case .bigDiff: return "doc.on.doc"
        case .dependencies: return "shippingbox"
        case .breaking: return "exclamationmark.triangle"
        }
    }
}

extension DetailCommits {
    /// The GitHub pages of a project for the "Open" section. They only open a page: nothing is sent from here.
    static func gitHubLinks(_ p: PhoneProject, name: String) -> [(String, URL)] {
        guard let r = p.repo, let base = URL(string: "https://github.com/" + r) else { return [] }
        var out: [(String, URL)] = []
        func add(_ title: String, _ path: String, _ query: [URLQueryItem] = []) {
            guard var c = URLComponents(string: base.absoluteString + path) else { return }
            if !query.isEmpty { c.queryItems = query }
            if let u = c.url { out.append((title, u)) }
        }
        // An idea on the go: GitHub's own form, with the project's name as the start of the title.
        if !p.foreignRepo { add(L("New GitHub issue", "Neues GitHub-Issue"), "/issues/new", [URLQueryItem(name: "title", value: name + ": ")]) }
        if let s = p.headSha { add(L("Newest commit on GitHub", "Neuester Commit auf GitHub"), "/commit/" + s) }
        if let l = p.liveSha, !same(l, p.headSha) { add(L("Live commit on GitHub", "Live-Commit auf GitHub"), "/commit/" + l) }
        if let l = p.liveSha, let h = p.headSha, !same(l, h) { add(L("Compare live with newest on GitHub", "Live mit neuestem Stand vergleichen (GitHub)"), "/compare/\(l)...\(h)") }
        if let b = p.branch, !b.isEmpty, !p.foreignRepo { add(L("Actions on GitHub", "Actions auf GitHub"), "/actions", [URLQueryItem(name: "query", value: "branch:" + b)]) }
        if (p.openPRs ?? 0) > 0 { add(L("Open pull requests on GitHub", "Offene Pull Requests auf GitHub"), "/pulls") }
        return out
    }
}

/// What "Why not live?" leads to (B509, B510): the next step and the icon of its reason.
enum WhyNotLiveStep: Equatable {
    case wait, log, resume, elsewhere, deploy
    var symbol: String {
        switch self {
        case .wait: return "hourglass"
        case .log: return "exclamationmark.triangle"
        case .resume: return "pause.circle"
        case .elsewhere: return "arrow.up.right.square"
        case .deploy: return "info.circle"
        }
    }
}

extension PhoneProject {
    /// The step that goes with `whyNotLive`, in the same order of reasons; nil when there is nothing to explain.
    var whyNotLiveStep: WhyNotLiveStep? {
        guard whyNotLive != nil else { return nil }
        if building { return .wait }
        if failed { return .log }
        if paused { return .resume }
        if otherHost != nil { return .elsewhere }
        return .deploy
    }
}

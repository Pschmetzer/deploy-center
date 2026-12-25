// Pure rules behind the status section of a project's detail (IDEEN-74 B, items 455-489). No UIKit: ios/test.sh compiles it.

import Foundation

enum DetailStatus {
    /// Share of the usual build time that has passed, 0...1 (nil without a usual time: then the spinner stays alone).
    static func progress(elapsed: TimeInterval, typical: TimeInterval?) -> Double? {
        guard let t = typical, t > 0, elapsed >= 0 else { return nil }
        return min(elapsed / t, 1)
    }

    /// Since when the run followed here builds; nil: not known, so no time left and no bar. `latestAt` belongs to the
    /// build before until the host shows the new one, and a rollback builds nothing.
    static func runStart(state: String, building: Bool, latestAt: Date?, followed: Date?) -> Date? {
        guard state != "rollback" else { return nil }
        return [followed, building ? latestAt : nil].compactMap { $0 }.min()
    }

    /// True once a build runs clearly longer than usual (the text then says "taking longer than usual").
    static func slow(elapsed: TimeInterval, typical: TimeInterval?) -> Bool {
        guard let t = typical, t > 0 else { return false }
        return elapsed > t * 1.5
    }

    /// "2 days", "3 hours" without "ago": the row's title already says "since".
    static func span(_ seconds: TimeInterval) -> String {
        let s = max(seconds, 0)
        if s < 60 { return L("under a minute", "unter einer Minute") }
        let m = Int(s / 60)
        if m < 60 { return m == 1 ? L("1 minute", "1 Minute") : L("\(m) minutes", "\(m) Minuten") }
        let h = m / 60
        if h < 48 { return h == 1 ? L("1 hour", "1 Stunde") : L("\(h) hours", "\(h) Stunden") }
        let d = h / 24
        return L("\(d) days", "\(d) Tagen")
    }

    /// The key the Mac writes a rating under: `platform/name`, where a Vercel project goes by its name, not by the API's id.
    static func riskKey(provider: ProviderKind, name: String, id: String) -> String {
        "\(provider.rawValue)/\(provider == .vercel ? name : id)"
    }

    /// The Mac's rating of a waiting change: (level "red" or another, reason). Nil when the note is older than `staleAfter` or the key is missing.
    static func risk(risks: [String: String]?, key: String, noteAt: Date, now: Date = Date(), staleAfter: TimeInterval = 86_400) -> (level: String, reason: String?)? {
        guard now.timeIntervalSince(noteAt) < staleAfter, let raw = risks?[key] else { return nil }
        let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
        guard let level = parts.first, !level.isEmpty else { return nil }
        return (level, parts.count > 1 ? parts[1] : nil)
    }

    /// Whether the Mac said an autofix is on this project; a note older than `staleAfter` says nothing.
    static func autofixing(_ keys: [String]?, key: String, noteAt: Date, now: Date = Date(), staleAfter: TimeInterval = 86_400) -> Bool {
        now.timeIntervalSince(noteAt) < staleAfter && keys?.contains(key) == true
    }

    /// SF Symbol that stands for the platform.
    /// A provider's domain as a link: https is added only when it names no scheme of its own. Nil for anything but a web address.
    static func domainURL(_ domain: String) -> URL? {
        guard let c = URLComponents(string: domain.contains("://") ? domain : "https://" + domain),
              ["https", "http"].contains(c.scheme?.lowercased() ?? ""), c.host?.isEmpty == false else { return nil }
        return c.url
    }

    /// What is left of a running build: the clock time when that is more than five minutes away.
    static func leftText(started: Date, records: [DeployRecord], typical: TimeInterval?, now: Date, calendar: Calendar = .current) -> String? {
        let elapsed = now.timeIntervalSince(started)
        if let typical, typical - elapsed > 300, let eta = DeployPlan.eta(records: records, started: started, now: now, calendar: calendar) { return eta }
        return HistoryInsight.remaining(elapsed: elapsed, typical: typical)
    }

    static func platformSymbol(_ p: ProviderKind) -> String { p == .vercel ? "triangle.fill" : "r.square.fill" }

    /// The platform with Render's service type, in Render's own words: "Render · Static Site".
    static func platformText(_ p: ProviderKind, kind: String?) -> String {
        let names = ["web_service": "Web Service", "static_site": "Static Site", "cron_job": "Cron Job",
                     "private_service": "Private Service", "background_worker": "Background Worker"]
        return names[kind ?? ""].map { p.rawValue + " · " + $0 } ?? p.rawValue
    }

    /// "acme/shop-web" and "main" apart, so a long name wraps in one place only.
    static func repoAndBranch(_ repo: String, _ branch: String?) -> (repo: String, branch: String?) {
        (repo, branch.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// The page of a repository, nil unless it looks like `owner/name`.
    static func repoURL(_ repo: String) -> URL? {
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && !$0.contains(" ") }) else { return nil }
        return URL(string: "https://github.com/" + repo)
    }

    /// The deploy button: it names the commit and says when there is nothing new.
    static func deployTitle(sha: String?, failed: Bool, changed: Bool) -> String {
        let s = sha.map { String($0.prefix(7)) }
        if failed { return s.map { L("Deploy \($0) again …", "\($0) erneut deployen …") } ?? L("Deploy the newest commit again …", "Neuesten Commit erneut deployen …") }
        if !changed { return L("Deploy again (nothing new) …", "Erneut deployen (nichts Neues) …") }
        return s.map { L("Deploy \($0) …", "\($0) deployen …") } ?? L("Deploy the newest commit …", "Neuesten Commit deployen …")
    }

    /// A build runs that "Cancel the build" can stop: a rollback, a service change and a deploy not yet started cannot.
    static func canCancel(buildId: String?, building: Bool, running: String?) -> Bool {
        buildId != nil && (building || isDeployRun(running))
    }
    /// `running` (the state of what is followed here) belongs to a build.
    static func isDeployRun(_ running: String?) -> Bool {
        running.map { !["rollback", "starting", "service"].contains($0) } == true
    }

    /// "a1b2c3d (2 days ago)" on the Roll back button; nil without a commit or a time.
    static func rollbackLabel(_ t: RollbackTarget) -> String? {
        let parts = [t.sha.map { String($0.prefix(7)) }, t.at.map { "(" + relative($0) + ")" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// "100+" read aloud as "more than 100".
    static func prCountSpoken(_ n: Int, capped: Bool) -> String {
        capped ? L("more than \(n)", "mehr als \(n)") : "\(n)"
    }
}

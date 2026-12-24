// Deploy Center for iPhone — What the API answers say about the keys: rate limits per host (IDEEN-72 C64), when a GitHub
// token ends (C65) and how old each saved key is (C67). Pure logic (no UIKit); it only notes and reports, never acts.

import Foundation

enum KeyHealth {
    struct Limit: Codable, Equatable {
        var remaining: Int
        var limit: Int
        var resetAt: Date?
        var seen: Date
    }

    nonisolated(unsafe) private static var limits: [String: Limit] = [:]
    nonisolated(unsafe) private static var expiries: [String: Date] = [:]
    nonisolated(unsafe) private static var scopeLists: [String: [String]] = [:]
    private static let lock = NSLock()

    /// The limits are kept in the defaults too (numbers and times only), so the page has something to say right after a start.
    nonisolated(unsafe) static var defaults: UserDefaults = .standard
    nonisolated(unsafe) private static var loaded = false
    private static let limitsKey = "keyHealth.limits"
    /// Lock held.
    private static func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let d = defaults.data(forKey: limitsKey), let saved = try? JSONDecoder().decode([String: Limit].self, from: d) {
            for (h, l) in saved where limits[h] == nil { limits[h] = l }
        }
    }

    /// Reads the headers of one answer: `x-ratelimit-remaining/limit/reset` (GitHub, Render), GitHub's token expiry and
    /// the names of the token's scopes (`x-oauth-scopes`, a classic token).
    static func note(host: String, headers: (String) -> String?, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        if let r = headers("x-ratelimit-remaining").flatMap(Int.init), let l = headers("x-ratelimit-limit").flatMap(Int.init) {
            let before = limits[host]
            let reset = headers("x-ratelimit-reset") ?? ""
            own[host] = (reset, own[host]?.reset == reset ? (own[host]?.calls ?? 0) + 1 : 1)
            limits[host] = Limit(remaining: r, limit: l, resetAt: headers("x-ratelimit-reset").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }, seen: now)
            // Written at most once a minute per host: answers come in bursts.
            if before.map({ now.timeIntervalSince($0.seen) >= 60 || $0.limit != l }) ?? true, let d = try? JSONEncoder().encode(limits) { defaults.set(d, forKey: limitsKey) }
        }
        if let e = headers("github-authentication-token-expiration"), let d = expiry(e) { expiries[host] = d }
        // Only answers that carry the header say something: a "required" one is not undone by a public request.
        if let s = GitHubSSO.parse(headers("x-github-sso")) { ssoState = s }
        if let s = headers("x-oauth-scopes") {
            scopeLists[host] = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }
    static func limit(host: String) -> Limit? { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return limits[host] }
    /// The answers this device got in the current window, since the app started (lock held in `note`).
    nonisolated(unsafe) private static var own: [String: (reset: String, calls: Int)] = [:]
    /// The key is often the team's: said when this device alone used more than 30 % of the window.
    static func shareNote(host: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let l = limits[host], l.limit > 0, let calls = own[host]?.calls, calls * 10 > l.limit * 3 else { return nil }
        let p = min(100, calls * 100 / l.limit)
        return L("This device alone used \(p) % of the limit: others with the same key get less.",
                 "Dieses Gerät allein hat \(p) % des Limits verbraucht: für andere mit demselben Schlüssel bleibt weniger.")
    }
    static func expires(host: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return expiries[host] ?? (defaults.object(forKey: "keyHealth.expiry." + host) as? Date)
    }
    /// An expiry a host says only when asked (Vercel): kept, so the background check can warn. nil forgets it.
    static func noteExpiry(host: String, _ end: Date?) {
        lock.lock(); defer { lock.unlock() }
        expiries[host] = end
        defaults.set(end, forKey: "keyHealth.expiry." + host)
    }
    /// GitHub's answer about single sign-on (X-GitHub-SSO), until the app restarts or the key changes.
    nonisolated(unsafe) private static var ssoState: GitHubSSO?
    static var sso: GitHubSSO? { lock.lock(); defer { lock.unlock() }; return ssoState }
    static func forgetSSO() { lock.lock(); defer { lock.unlock() }; ssoState = nil }
    /// The scopes of the token last used for a host ("repo", "read:org"); nil when the host did not say.
    static func scopes(host: String) -> [String]? { lock.lock(); defer { lock.unlock() }; return scopeLists[host] }
    /// The scopes of a classic GitHub token that can change repos: more than the phone needs, since it only reads (IDEEN-74 ui 1083).
    /// Every `write:`, `admin:` and `delete…` scope, plus the ones whose name does not say that they change things.
    static let writeScopeNames = ["repo", "public_repo", "repo:status", "repo_deployment", "repo:invite", "security_events", "workflow",
                                  "gist", "notifications", "user", "user:follow", "project", "codespace", "copilot"]
    static func writeScopes(_ scopes: [String]) -> [String] {
        scopes.filter { writeScopeNames.contains($0) || $0.hasPrefix("write:") || $0.hasPrefix("admin:") || $0.hasPrefix("delete") || $0.hasPrefix("manage_") }
    }
    /// A replaced token: what the host said about the old one's end and rights does not hold.
    static func forgetToken(host: String) {
        noteExpiry(host: host, nil)
        lock.lock(); defer { lock.unlock() }
        scopeLists[host] = nil
    }
    static func reset() {
        lock.lock(); limits = [:]; own = [:]; expiries = [:]; scopeLists = [:]; ssoState = nil; loaded = true; defaults.removeObject(forKey: limitsKey); lock.unlock()
    }
    /// Forgets what is in memory and keeps the saved copy: as after a new start of the app.
    static func dropMemory() { lock.lock(); limits = [:]; expiries = [:]; scopeLists = [:]; loaded = false; lock.unlock() }

    private static func grouped(_ n: Int) -> String {
        let digits = Array(String(abs(n)))
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out += appIsGerman ? "." : "," }
            out.append(c)
        }
        return (n < 0 ? "-" : "") + out
    }

    /// "4,500 of 5,000 left, resets in 12 min"; without the reset when it is unknown or past.
    static func limitText(_ l: Limit, now: Date = Date()) -> String {
        let base = L("\(grouped(l.remaining)) of \(grouped(l.limit)) left", "\(grouped(l.remaining)) von \(grouped(l.limit)) übrig")
        guard let r = l.resetAt, r > now else { return base }
        let m = Int((r.timeIntervalSince(now) / 60).rounded(.up))
        return base + L(", resets in \(m) min", ", wieder voll in \(m) Min.")
    }

    /// "2026-12-30 10:00:00 UTC", as GitHub writes it.
    static func expiry(_ s: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return f.date(from: s.trimmingCharacters(in: .whitespaces))
    }

    /// Warn when fewer than a tenth of the calls are left.
    static func low(_ l: Limit) -> Bool { l.limit > 0 && l.remaining * 10 < l.limit }

    enum Expiry: Equatable { case ok(days: Int), soon(days: Int), over }
    /// A token that ends within 14 days is "soon".
    static func expiry(of end: Date, now: Date = Date()) -> Expiry {
        let days = Int((end.timeIntervalSince(now) / 86_400).rounded(.down))
        return end <= now ? .over : days < 14 ? .soon(days: days) : .ok(days: days)
    }

    /// "ends today", "ends tomorrow", "ends in 5 days", "expired".
    static func expiryText(_ e: Expiry) -> String {
        switch e {
        case .over: return L("expired", "abgelaufen")
        case .soon(let d), .ok(let d):
            return d <= 0 ? L("ends today", "endet heute") : d == 1 ? L("ends tomorrow", "endet morgen") : L("ends in \(d) days", "endet in \(d) Tagen")
        }
    }

    /// "saved today", "yesterday", "95 days ago": never "0 days ago".
    static func ageText(days: Int) -> String {
        days <= 0 ? L("today", "heute") : days == 1 ? L("yesterday", "gestern") : L("\(days) days ago", "vor \(days) Tagen")
    }

    /// Age of a saved key in days; nil when the date is not known.
    static func ageDays(savedAt: Date?, now: Date = Date()) -> Int? { savedAt.map { max(0, Int(now.timeIntervalSince($0) / 86_400)) } }
    /// A key older than this is worth rotating.
    static let rotateAfterDays = 90

    private static func savedKey(_ k: String) -> String { "keySavedAt." + k }
    static func saved(_ k: String, now: Date = Date()) { UserDefaults.standard.set(now, forKey: savedKey(k)) }
    static func savedAt(_ k: String) -> Date? { UserDefaults.standard.object(forKey: savedKey(k)) as? Date }
    static func forget(_ k: String) { UserDefaults.standard.removeObject(forKey: savedKey(k)) }
}

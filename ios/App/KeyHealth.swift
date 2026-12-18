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
    private static let lock = NSLock()

    /// Reads the headers of one answer: `x-ratelimit-remaining/limit/reset` (GitHub, Render) and GitHub's token expiry.
    static func note(host: String, headers: (String) -> String?, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        if let r = headers("x-ratelimit-remaining").flatMap(Int.init), let l = headers("x-ratelimit-limit").flatMap(Int.init) {
            limits[host] = Limit(remaining: r, limit: l, resetAt: headers("x-ratelimit-reset").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }, seen: now)
        }
        if let e = headers("github-authentication-token-expiration"), let d = expiry(e) { expiries[host] = d }
    }
    static func limit(host: String) -> Limit? { lock.lock(); defer { lock.unlock() }; return limits[host] }
    static func expires(host: String) -> Date? { lock.lock(); defer { lock.unlock() }; return expiries[host] }
    static func reset() { lock.lock(); limits = [:]; expiries = [:]; lock.unlock() }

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

    /// Age of a saved key in days; nil when the date is not known.
    static func ageDays(savedAt: Date?, now: Date = Date()) -> Int? { savedAt.map { max(0, Int(now.timeIntervalSince($0) / 86_400)) } }
    /// A key older than this is worth rotating.
    static let rotateAfterDays = 90

    private static func savedKey(_ k: String) -> String { "keySavedAt." + k }
    static func saved(_ k: String, now: Date = Date()) { UserDefaults.standard.set(now, forKey: savedKey(k)) }
    static func savedAt(_ k: String) -> Date? { UserDefaults.standard.object(forKey: savedKey(k)) as? Date }
    static func forget(_ k: String) { UserDefaults.standard.removeObject(forKey: savedKey(k)) }
}

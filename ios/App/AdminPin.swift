// Deploy Center for iPhone — the admin PIN for policy changes on a shared iPhone (ideas 74 B113, B114): on top of Face ID,
// optional (per MDM). Stored only as a salted, stretched hash in the keychain ("adminPin": salt and hash, hex), never in
// clear. Five wrong tries lock it, and each further lock waits longer (1, 5, 15, 60 minutes, then 60). Pure: ios/Tests
// checks it.

import Foundation

enum AdminPin {
    static let digits = 4...8
    static let rounds = 20_000
    static let maxTries = 5
    static let waits: [TimeInterval] = [60, 300, 900, 3600]

    static func valid(_ pin: String) -> Bool { digits.contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber } }

    /// Iterated SHA-256 over salt and PIN: slow enough to make guessing from a stolen hash costly, quick on a phone.
    static func hash(_ pin: String, salt: [UInt8], rounds: Int = rounds) -> String {
        var h = SHA256.digest(Data(salt + Array(pin.utf8)))
        for _ in 1..<max(rounds, 1) { h = SHA256.digest(Data(h + salt)) }
        return h.map { String(format: "%02x", $0) }.joined()
    }

    /// What the keychain keeps: "<salt hex>:<hash hex>".
    static func stored(_ pin: String, salt: [UInt8]) -> String { salt.map { String(format: "%02x", $0) }.joined() + ":" + hash(pin, salt: salt) }

    static func matches(_ pin: String, stored: String) -> Bool {
        let p = stored.split(separator: ":")
        guard p.count == 2, p[0].count % 2 == 0 else { return false }
        var salt: [UInt8] = [], s = Substring(p[0])
        while !s.isEmpty { guard let b = UInt8(s.prefix(2), radix: 16) else { return false }; salt.append(b); s = s.dropFirst(2) }
        let want = String(p[1]), have = hash(pin, salt: salt)
        // The same time for every answer: compare all characters.
        guard want.count == have.count else { return false }
        return zip(want.utf8, have.utf8).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    struct Tries: Codable, Equatable {
        var failed = 0
        var locks = 0
        var lockedUntil: Date?

        func locked(now: Date) -> TimeInterval? { lockedUntil.flatMap { $0 > now ? $0.timeIntervalSince(now) : nil } }

        mutating func record(ok: Bool, now: Date) {
            if ok { self = Tries(); return }
            failed += 1
            if failed >= AdminPin.maxTries {
                lockedUntil = now.addingTimeInterval(AdminPin.waits[min(locks, AdminPin.waits.count - 1)])
                locks += 1; failed = 0
            }
        }
    }

    /// Checks <pin> unless locked; returns whether it matched and the new tries.
    static func check(_ pin: String, stored: String, tries: Tries, now: Date) -> (ok: Bool, tries: Tries, wait: TimeInterval?) {
        if let w = tries.locked(now: now) { return (false, tries, w) }
        var t = tries
        let ok = matches(pin, stored: stored)
        t.record(ok: ok, now: now)
        return (ok, t, t.locked(now: now))
    }
}

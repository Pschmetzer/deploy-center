// Deploy Center for iPhone — what a company wants to know about the keys on a phone (IDEEN-74 G): the kind of a token
// from its prefix only, expiry stages and when to warn, the age rule of the MDM, a guided rotation, a fingerprint that
// tells two devices apart without the value, a name to give a new token at the host, the scopes to tick, a short lock
// after wrong keys, and an inventory text for the IT. Pure logic (Foundation only), so ios/Tests checks it on any
// machine. Nothing here reads the keychain, sends a request or keeps a key: values are handed in and forgotten.

import Foundation

enum KeyPolicy {
    // MARK: Writing the keys again (the switch "Strict protection")

    /// Writes every key that is there once more: its protection is set at writing. Every one is tried, also after one
    /// that was refused; false when any was not written. A key that <read> does not give is left as it is.
    static func rewrite<K>(_ keys: [K], read: (K) -> String?, write: (K, String) -> Bool) -> Bool {
        keys.compactMap { k in read(k).map { write(k, $0) } }.allSatisfy { $0 }
    }

    // MARK: The kind of a token (501, 502, 525)

    /// What a token is, read from its prefix alone. Only the kind is kept, never the rest of the value.
    enum Kind: String, CaseIterable, Equatable {
        case githubClassic, githubFineGrained, githubOAuth, githubApp, render, vercel, unknown

        var provider: String? {
            switch self {
            case .githubClassic, .githubFineGrained, .githubOAuth, .githubApp: return "github"
            case .render: return "render"
            case .vercel: return "vercel"
            case .unknown: return nil
            }
        }

        var label: String {
            switch self {
            case .githubClassic: return L("GitHub classic token", "Klassisches GitHub-Token")
            case .githubFineGrained: return L("GitHub fine-grained token", "Fein granulares GitHub-Token")
            case .githubOAuth: return L("GitHub sign-in (OAuth)", "GitHub-Anmeldung (OAuth)")
            case .githubApp: return L("GitHub App token", "GitHub-App-Token")
            case .render: return L("Render API key", "Render-API-Schlüssel")
            case .vercel: return L("Vercel token", "Vercel-Token")
            case .unknown: return L("Unknown kind", "Unbekannte Art")
            }
        }
    }

    /// The kind from the first characters. A Vercel token has no prefix of its own: 24 letters and digits (older ones)
    /// or `vercel_`/`vcp_` (newer ones).
    static func kind(of value: String) -> Kind {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("github_pat_") { return .githubFineGrained }
        if v.hasPrefix("ghp_") { return .githubClassic }
        if v.hasPrefix("gho_") { return .githubOAuth }
        if v.hasPrefix("ghu_") || v.hasPrefix("ghs_") { return .githubApp }
        if v.hasPrefix("rnd_") { return .render }
        if v.hasPrefix("vercel_") || v.hasPrefix("vcp_") { return .vercel }
        if v.count == 24, v.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII }) { return .vercel }
        return .unknown
    }

    /// A key that looks like another host's, in the field of <provider> (vercel, render, github): the hint, else nil.
    static func wrongField(_ value: String, field provider: String) -> String? {
        let k = kind(of: value)
        guard let other = k.provider, other != provider.lowercased() else { return nil }
        let host = ["github": "GitHub", "render": "Render", "vercel": "Vercel"][other] ?? other
        return L("That looks like a \(host) key (\(k.label)). It belongs in the \(host) field.",
                 "Das sieht nach einem \(host)-Schlüssel aus (\(k.label)). Er gehört ins \(host)-Feld.")
    }

    /// The MDM asks for fine-grained GitHub tokens only (`githubFineGrainedOnly`): why this one is refused, else nil.
    static func kindProblem(_ k: Kind, fineGrainedOnly: Bool) -> String? {
        guard fineGrainedOnly, k.provider == "github", k != .githubFineGrained, k != .githubOAuth else { return nil }
        return L("Your organization allows only fine-grained GitHub tokens (they end and can be limited to read).",
                 "Deine Organisation erlaubt nur fein granulare GitHub-Tokens (sie laufen ab und lassen sich auf Lesen begrenzen).")
    }

    /// A classic token with a writing scope: the least-privilege hint (505).
    static func scopeHint(_ scopes: [String]) -> String? {
        let writing: Set<String> = ["repo", "public_repo", "workflow", "write:org", "admin:org", "delete_repo", "admin:repo_hook"]
        guard scopes.contains(where: { writing.contains($0) }) else { return nil }
        return L("This token can change every repository it reaches. A fine-grained token with read access is enough: see Keys in the docs.",
                 "Dieses Token kann jedes erreichbare Repository ändern. Ein fein granulares Token mit Lesezugriff reicht: siehe „Schlüssel“ in der Doku.")
    }

    // MARK: Expiry (503, 507, 508, 568)

    enum Stage: Int, Comparable, Equatable {
        case expired = 0, week = 1, month = 2, ok = 3
        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    static func daysLeft(_ end: Date, now: Date) -> Int { Int(floor(end.timeIntervalSince(now) / 86_400)) }

    /// Expired, less than 7 days, less than 30 days, or fine.
    static func stage(_ end: Date?, now: Date) -> Stage {
        guard let end else { return .ok }
        if end <= now { return .expired }
        let d = daysLeft(end, now: now)
        return d < 7 ? .week : d < 30 ? .month : .ok
    }

    /// The warning step a token is in: 14, 7 or 1 day(s) before it ends, 0 once it has ended, nil before 14 days.
    static func warnStep(_ end: Date, now: Date) -> Int? {
        if end <= now { return 0 }
        let d = daysLeft(end, now: now)
        return d < 1 ? 1 : [1, 7, 14].first { d <= $0 }
    }

    /// Notify once per step: only when the step is new (lower than the one last notified, which is kept per key).
    static func shouldNotify(step: Int?, lastNotified: Int?) -> Bool {
        guard let s = step else { return false }
        return lastNotified.map { s < $0 } ?? true
    }

    /// Vercel's `expiresAt` (milliseconds since 1970) of /v5/user/tokens/current; nil when the token does not end.
    static func vercelExpiry(_ ms: Double?) -> Date? {
        guard let ms, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    /// Vercel's token scopes of /v5/user/tokens/current: "team" when any scope is a team's, else "personal".
    static func vercelScope(_ scopes: [[String: Any]]) -> String {
        scopes.contains { ($0["type"] as? String) == "team" } ? "team" : "personal"
    }

    // MARK: Age (509)

    /// Rotate after the MDM's `keyMaxAgeDays` when it is set, else after 90 days.
    static func maxAge(policy: Int?) -> Int { policy ?? 90 }
    static func tooOld(ageDays: Int?, policy: Int?) -> Bool { (ageDays ?? 0) >= maxAge(policy: policy) }

    // MARK: Rotation (510, 511, 513, 512)

    /// A guided rotation: create the new key at the host, paste and test it, revoke the old one. Saved as it goes, so
    /// it survives leaving the app; it can be cancelled at any step (the old key stays until step 2 succeeded).
    struct Rotation: Codable, Equatable {
        enum Step: Int, Codable, CaseIterable { case create = 0, paste = 1, revoke = 2, done = 3 }
        var provider: String
        var step: Step = .create
        var started: Date
        var oldFingerprint: String?
        var newFingerprint: String?
        var cancelled = false

        var finished: Bool { step == .done }

        /// Step 1 done: the new key exists at the host.
        mutating func created() { if step == .create, !cancelled { step = .paste } }
        /// Step 2: only a key that passed the test replaces the old one (513).
        @discardableResult
        mutating func pasted(fingerprint: String, testPassed: Bool) -> Bool {
            guard step == .paste, !cancelled, testPassed, fingerprint != oldFingerprint else { return false }
            newFingerprint = fingerprint; step = .revoke; return true
        }
        mutating func revoked() { if step == .revoke, !cancelled { step = .done } }
        mutating func cancel() { if step != .done { cancelled = true } }

        /// The line for the audit log once done: the old fingerprint "replaced" by the new one (never a value).
        var auditDetail: String? {
            guard step == .done, let n = newFingerprint else { return nil }
            return "replaced \(oldFingerprint ?? "unknown") with \(n)"
        }

        func encoded() -> Data? { try? JSONEncoder().encode(self) }
        static func decoded(_ d: Data?) -> Rotation? { d.flatMap { try? JSONDecoder().decode(Rotation.self, from: $0) } }
    }

    /// Whether a pasted key may replace the saved one: only after the host said who it belongs to (HTTP 200).
    static func mayReplace(testStatus: Int?) -> Bool { testStatus == 200 }

    // MARK: Fingerprints (514, 528)

    /// 12 hex characters of the SHA-256 of the key: enough to tell keys apart, not enough to find one.
    static func fingerprint(_ value: String) -> String {
        String(SHA256.hex(value.trimmingCharacters(in: .whitespacesAndNewlines)).prefix(12))
    }

    /// Where the keys the person reported as leaked are noted: the host's key name and the fingerprint, never a key.
    static let leakedKey = "leakedKeys"
    static func leakedMark(_ name: String, _ value: String) -> String { name + ":" + fingerprint(value) }
    static func isLeaked(_ name: String, _ value: String, marks: [String]) -> Bool { marks.contains(leakedMark(name, value)) }

    /// The hosts where this phone uses the same key as the Mac (from the fingerprints of both): one key per device is
    /// better, so a lost phone is revoked without stopping the Mac.
    static func sharedWithMac(phone: [String: String], mac: [String: String]) -> [String] {
        phone.keys.filter { h in phone[h] != nil && phone[h] == mac[h] }.sorted()
    }

    // MARK: A name for a new token (515, 516)

    /// "deploy-center-iphone-2026-12": the kind of device and the month, never the device's or a person's name.
    static func suggestedName(model: String, now: Date) -> String {
        let m = model.lowercased()
        let kind = m.hasPrefix("ipad") ? "ipad" : m.hasPrefix("mac") ? "mac" : "iphone"
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? cal.timeZone
        let c = cal.dateComponents([.year, .month], from: now)
        let month = c.month ?? 0
        return "deploy-center-\(kind)-\(c.year ?? 0)-" + (month < 10 ? "0" : "") + "\(month)"
    }

    // MARK: Scopes to tick (517, 518: docs/KEYS.md lists the same, scripts/check-token-scopes.py compares)

    static let recommendedScopes: [(provider: String, scopes: [String])] = [
        ("github", ["Contents: read", "Pull requests: read", "Checks: read", "Commit statuses: read", "Metadata: read",
                    "Actions: read", "Deployments: read"]),
        ("vercel", ["Scope: the team (not Full Account)", "Expiration: 90 days"]),
        ("render", ["One key per device (Render keys have no scopes)"]),
    ]

    static func scopesText(provider: String) -> String {
        let list = recommendedScopes.first { $0.provider == provider }?.scopes ?? []
        return list.map { "- " + $0 }.joined(separator: "\n")
    }

    // MARK: Wrong keys in a row (544)

    /// Three keys refused in a row lock the field for a minute: little to gain, but no trying out keys on a phone.
    struct Attempts: Equatable {
        var failures = 0
        var lockedUntil: Date?
        static let limit = 3
        static let lockSeconds: TimeInterval = 60

        func locked(now: Date) -> Bool { lockedUntil.map { now < $0 } ?? false }
        func secondsLeft(now: Date) -> Int { lockedUntil.map { max(0, Int(ceil($0.timeIntervalSince(now)))) } ?? 0 }
        mutating func failed(now: Date) {
            failures += 1
            if failures >= Self.limit { lockedUntil = now.addingTimeInterval(Self.lockSeconds); failures = 0 }
        }
        mutating func passed() { failures = 0; lockedUntil = nil }
    }

    // MARK: 401 after success, response times (564, 569, 570)

    enum Refusal: Equatable { case firstTest, afterSuccess, none }

    /// A 401 for a key that worked before means it was revoked or expired; at the first test, it was mistyped.
    static func refusal(status: Int, lastSuccess: Date?) -> Refusal {
        guard status == 401 else { return .none }
        return lastSuccess == nil ? .firstTest : .afterSuccess
    }

    static func refusalText(_ r: Refusal, host: String) -> String? {
        switch r {
        case .none: return nil
        case .firstTest:
            return L("\(host) does not accept this key. Check that it is complete and in the right field.",
                     "\(host) nimmt diesen Schlüssel nicht an. Prüfe, ob er vollständig und im richtigen Feld ist.")
        case .afterSuccess:
            return L("\(host) no longer accepts a key that worked before: was it revoked or did it expire? Create a new one.",
                     "\(host) nimmt einen Schlüssel nicht mehr an, der vorher ging: widerrufen oder abgelaufen? Erstelle einen neuen.")
        }
    }

    /// Key test result per host: the time of the answer tells a slow network from a bad key.
    static func diagnosis(status: Int?, milliseconds: Int?) -> String {
        guard let s = status else { return L("No answer: check the network.", "Keine Antwort: Netzwerk prüfen.") }
        if s == 401 || s == 403 { return L("The key is refused.", "Der Schlüssel wird abgelehnt.") }
        if (200..<300).contains(s), let ms = milliseconds, ms >= 3000 { return L("Works, but slow (\(ms) ms): the network, not the key.", "Geht, aber langsam (\(ms) ms): das Netzwerk, nicht der Schlüssel.") }
        if (200..<300).contains(s) { return L("Works (\(milliseconds ?? 0) ms).", "Geht (\(milliseconds ?? 0) ms).") }
        return L("The host answered \(s).", "Der Host antwortete \(s).")
    }

    // MARK: Strict protection (576)

    /// A key written before strict protection was turned on is still readable after the first unlock: write it again.
    static func needsRewrite(strict: Bool, writtenStrict: Bool?) -> Bool { strict && writtenStrict != true }

    // MARK: Rate-limit use per hour (566)

    struct Sample: Equatable { var at: Date; var remaining: Int; var limit: Int }

    /// Calls used per hour (the hour's start → calls), from limit samples: the most used within each hour.
    static func usePerHour(_ samples: [Sample]) -> [(hour: Date, used: Int)] {
        var most: [Date: Int] = [:]
        for s in samples {
            let h = Date(timeIntervalSince1970: floor(s.at.timeIntervalSince1970 / 3600) * 3600)
            most[h] = max(most[h] ?? 0, max(0, s.limit - s.remaining))
        }
        return most.keys.sorted().map { (hour: $0, used: most[$0] ?? 0) }
    }

    // MARK: Inventory for the IT (528)

    struct Entry: Equatable {
        var host: String
        var kind: Kind
        var ageDays: Int?
        var expires: Date?
        var fingerprint: String?
        var origin: String        // typed, mac, qr, deviceFlow
    }

    static func originText(_ o: String) -> String {
        switch o {
        case "mac": return L("from the Mac link", "aus der Mac-Kopplung")
        case "qr": return L("from the Mac's QR code", "aus dem QR-Code des Macs")
        case "deviceFlow": return L("GitHub sign-in on this device", "GitHub-Anmeldung auf diesem Gerät")
        default: return L("typed on this device", "auf diesem Gerät eingegeben")
        }
    }

    static func inventory(_ entries: [Entry], now: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]
        var lines = [L("Keys on this device (\(f.string(from: now))), never a value:", "Schlüssel auf diesem Gerät (\(f.string(from: now))), nie ein Wert:")]
        if entries.isEmpty { lines.append(L("  none", "  keine")) }
        for e in entries.sorted(by: { $0.host < $1.host }) {
            var parts = [e.kind.label]
            parts.append(e.ageDays.map { L("\($0) days old", "\($0) Tage alt") } ?? L("age not known", "Alter unbekannt"))
            if let x = e.expires { parts.append(L("ends \(f.string(from: x))", "endet \(f.string(from: x))")) }
            parts.append(originText(e.origin))
            if let fp = e.fingerprint { parts.append(L("fingerprint \(fp)", "Fingerabdruck \(fp)")) }
            lines.append("  \(e.host): " + parts.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }
}

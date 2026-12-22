// Deploy Center — takes the person's own sign-in from Chrome into the built-in browser's cookie stores.
// Only cookies of claude.ai / anthropic.com (into the chosen Claude account's store), chatgpt.com / openai.com (into the
// ChatGPT store), claude.com (into the account of the credit card whose tab is open) or the person's own apps (Logins window)
// are read, and only after a click. Chrome's "Safe Storage" key comes from the
// login keychain, which asks the person first. Nothing is written to disk by Deploy Center and no password is typed.

import Foundation
import WebKit
import CommonCrypto
import SQLite3

struct ChromeProfile: Identifiable, Hashable {
    let id: String      // directory name, e.g. "Default", "Profile 1"
    let name: String
    let email: String
    var title: String { email.isEmpty ? name : "\(name) · \(email)" }
}

enum ChromeCookieImport {
    enum Target { case claude, chatgpt, console
        var domains: [String] {
            switch self {
            case .claude: return ["claude.ai", "anthropic.com"]
            case .chatgpt: return ["chatgpt.com", "openai.com"]
            case .console: return ["claude.com"]
            }
        }
    }
    struct Result { var imported = 0; var skipped = 0; var error: String?
        /// The earliest end of a sign-in (session) cookie that was taken over; nil when there is none or it has no end.
        var earliest: Date? }

    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome")

    static func profiles() -> [ChromeProfile] {
        guard let d = try? Data(contentsOf: root.appendingPathComponent("Local State")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let cache = (j["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [] }
        return cache.compactMap { k, v in
            guard let p = v as? [String: Any] else { return nil }
            return ChromeProfile(id: k, name: p["name"] as? String ?? k, email: p["user_name"] as? String ?? "")
        }.sorted { $0.id < $1.id }
    }

    /// Copies the matching cookies of `profile` into `store`. Runs the keychain lookup and the database read off the main thread.
    static func run(profile: ChromeProfile, target: Target, into store: WKWebsiteDataStore) async -> Result {
        let rows: [Row]
        do { rows = try await Task.detached { try read(profile: profile.id, domains: target.domains) }.value }
        catch { return Result(error: (error as? Failure)?.text ?? error.localizedDescription) }
        var r = Result()
        let jar = await store.httpCookieStore
        for row in rows {
            guard let c = row.cookie else { r.skipped += 1; continue }
            await jar.setCookie(c); r.imported += 1
            if let d = c.expiresDate, c.name.lowercased().contains("session") { r.earliest = min(r.earliest ?? d, d) }
        }
        if rows.isEmpty { r.error = L("No sign-in cookies for this site in that Chrome profile.", "Keine Anmelde-Cookies für diese Seite in diesem Chrome-Profil.") }
        return r
    }

    /// The person's own apps, from all Chrome profiles: each host gets the cookies of the one profile that is signed in there.
    static func takeOver(hosts: [String], into store: WKWebsiteDataStore) async -> (hosts: [String], error: String?) {
        let found: [[Row]], failed: String?
        (found, failed) = await withKeyCache {
            await Task.detached {
                var all: [[Row]] = [], failed: String?
                for p in profiles() {
                    do { all.append(try read(profile: p.id, domains: Array(Set(hosts.flatMap(parents))).sorted(), below: false)) }
                    catch {
                        failed = (error as? Failure)?.text ?? error.localizedDescription
                        if (error as? Failure)?.keychain == true { break }   // declined once: not asked again for every profile
                    }
                }
                return (all, failed)
            }.value
        }
        let jar = await store.httpCookieStore
        var done: [String] = []
        for h in hosts {
            let rows = pick(h, from: found)
            for c in rows.compactMap(\.cookie) { await jar.setCookie(c) }
            if !rows.isEmpty { done.append(h) }
        }
        return (done, done.isEmpty ? failed : nil)
    }

    /// The host and the domains above it that can hold its cookies: "a.b.example" → itself and "b.example". Pure.
    static func parents(_ host: String) -> [String] {
        let l = host.split(separator: ".")
        guard l.count >= 3 else { return [host] }
        var out = (0...(l.count - 2)).map { l[$0...].joined(separator: ".") }
        // A two-part public suffix (co.uk, com.au) is nobody's site: its cookies are not read.
        if let last = l.last, last.count == 2, ["co", "com", "org", "net", "gov", "edu", "ac", "or", "ne"].contains(String(l[l.count - 2])) { out.removeLast() }
        return out
    }

    /// The cookies for `host` of the profile that is signed in there, of several the one used last; none when no profile is. Pure.
    static func pick(_ host: String, from profiles: [[Row]]) -> [Row] {
        profiles.map { $0.filter { SessionAccess.covers($0.host, host) && $0.cookie != nil } }
            .filter { rows in SessionAccess.state(host: host, cookies: rows.compactMap(\.cookie).map { ($0.name, $0.domain, $0.expiresDate) }, seenBefore: false) != "missing" }
            .max { a, b in (a.map(\.used).max() ?? 0) < (b.map(\.used).max() ?? 0) } ?? []
    }

    struct Failure: Error { let text: String; var keychain = false }

    struct Row {
        let host: String, name: String, path: String, value: String?, secure: Bool, httpOnly: Bool, expires: Int64, used: Int64
        var cookie: HTTPCookie? {
            guard let value, !value.isEmpty else { return nil }
            var p: [HTTPCookiePropertyKey: Any] = [.domain: host, .path: path, .name: name, .value: value]
            if secure { p[.secure] = "TRUE" }
            if expires > 0 {
                // Chrome counts microseconds since 1601-01-01.
                let d = Date(timeIntervalSince1970: Double(expires) / 1_000_000 - 11_644_473_600)
                if d < Date() { return nil }
                p[.expires] = d
            }
            if httpOnly { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            return HTTPCookie(properties: p)
        }
    }

    /// Chrome's key for the length of one "all accounts" run: in memory only, dropped at the end, so the keychain asks once.
    private static let cache = NSLock()
    nonisolated(unsafe) private static var cachedKey: Data?
    nonisolated(unsafe) private static var caching = false
    static func withKeyCache<T>(_ body: () async -> T) async -> T {
        cache.withLock { caching = true; cachedKey = nil }
        defer { cache.withLock { caching = false; cachedKey = nil } }
        return await body()
    }

    private static func key() throws -> Data {
        cache.lock(); defer { cache.unlock() }
        if caching, let k = cachedKey { return k }
        let k = try deriveKey()
        if caching { cachedKey = k }
        return k
    }

    private static func deriveKey() throws -> Data {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-w", "-s", "Chrome Safe Storage", "-a", "Chrome"]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        try p.run(); p.waitUntilExit()
        let pw = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard p.terminationStatus == 0, !pw.isEmpty else {
            throw Failure(text: L("The keychain did not release Chrome's key (declined?).", "Der Schlüsselbund hat Chromes Schlüssel nicht herausgegeben (abgelehnt?)."), keychain: true)
        }
        var k = [UInt8](repeating: 0, count: 16)
        let salt = Array("saltysalt".utf8), pwb = Array(pw.utf8)
        CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pwb.map { Int8(bitPattern: $0) }, pwb.count, salt, salt.count,
                             CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &k, 16)
        return Data(k)
    }

    private static func decrypt(_ blob: Data, key: Data, hostBound: Bool) -> String? {
        guard blob.count > 3, blob.prefix(3) == Data("v10".utf8) else { return String(data: blob, encoding: .utf8) }
        let body = blob.dropFirst(3)
        var out = [UInt8](repeating: 0, count: body.count + 16), n = 0
        let iv = [UInt8](repeating: 0x20, count: 16)
        let st = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                         [UInt8](key), 16, iv, [UInt8](body), body.count, &out, out.count, &n)
        guard st == kCCSuccess else { return nil }
        // Chrome 130+ puts a SHA-256 of the host in front of the value.
        let bytes = Data(out.prefix(n))
        let v = hostBound && bytes.count > 32 ? bytes.dropFirst(32) : bytes
        return String(data: v, encoding: .utf8)
    }

    /// The cookies of these domains and everything under them. SQLite copies each value: Swift's text is gone after the call.
    /// `below: false` reads only the domain itself (host_key "d" or ".d"), never the hosts under it.
    static func query(_ db: OpaquePointer, _ domains: [String], below: Bool = true) -> OpaquePointer? {
        let like = domains.map { _ in below ? "host_key = ? OR host_key LIKE ?" : "host_key = ? OR host_key = ?" }.joined(separator: " OR ")
        let q = "SELECT host_key, name, path, value, encrypted_value, is_secure, is_httponly, expires_utc, last_access_utc FROM cookies WHERE \(like)"
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, q, -1, &s, nil) == SQLITE_OK else { return nil }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)   // SQLITE_TRANSIENT
        for (n, d) in domains.enumerated() {
            sqlite3_bind_text(s, Int32(2 * n + 1), d, -1, copy)
            sqlite3_bind_text(s, Int32(2 * n + 2), below ? "%." + d : "." + d, -1, copy)
        }
        return s
    }

    private static func read(profile: String, domains: [String], below: Bool = true) throws -> [Row] {
        let dir = root.appendingPathComponent(profile)
        let src = [dir.appendingPathComponent("Network/Cookies"), dir.appendingPathComponent("Cookies")]
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let src else { throw Failure(text: L("No cookie file in that Chrome profile.", "Keine Cookie-Datei in diesem Chrome-Profil.")) }
        // Chrome keeps the file locked while it runs: read a copy.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dc-chrome-\(UUID().uuidString).db")
        try FileManager.default.copyItem(at: src, to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { throw Failure(text: "sqlite") }
        defer { sqlite3_close(db) }
        let hostBound: Bool = {
            var s: OpaquePointer?; defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key='version'", -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW else { return false }
            return (Int(String(cString: sqlite3_column_text(s, 0))) ?? 0) >= 24
        }()
        let k = try key()
        guard let s = query(db, domains, below: below) else { throw Failure(text: "sqlite query") }
        defer { sqlite3_finalize(s) }
        func txt(_ c: Int32) -> String { sqlite3_column_text(s, c).map { String(cString: $0) } ?? "" }
        var rows: [Row] = []
        while sqlite3_step(s) == SQLITE_ROW {
            var value: String? = txt(3).isEmpty ? nil : txt(3)
            if value == nil, let p = sqlite3_column_blob(s, 4) {
                value = decrypt(Data(bytes: p, count: Int(sqlite3_column_bytes(s, 4))), key: k, hostBound: hostBound)
            }
            rows.append(Row(host: txt(0), name: txt(1), path: txt(2), value: value, secure: sqlite3_column_int(s, 5) != 0,
                            httpOnly: sqlite3_column_int(s, 6) != 0, expires: sqlite3_column_int64(s, 7), used: sqlite3_column_int64(s, 8)))
        }
        return rows
    }
}

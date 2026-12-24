// Deploy Center for iPhone — What happens around a key: a replaced key its host refuses is put back, repeated refused
// tests pause the Test button, a Vercel token's scope and expiry are read, and a key written without the strict
// protection that is on now is named.

import Foundation

extension Vercel {
    /// Whether the token is bound to a team or a personal one, and when it ends; nil when Vercel does not say.
    func tokenInfo() async -> (scope: String, expires: Date?)? {
        guard let r = (try? await http.get("/v5/user/tokens/current")) as? JSON, let token = r["token"] as? JSON else { return nil }
        return (KeyPolicy.vercelScope(token["scopes"] as? [JSON] ?? []), KeyPolicy.vercelExpiry((token["expiresAt"] as? NSNumber)?.doubleValue))
    }

    /// The team signs in through SAML and asks it of every token.
    func requiresSSO() async -> Bool {
        guard let team else { return false }
        let id = team.addingPercentEncoding(withAllowedCharacters: Vercel.idCharacters) ?? team
        let r = (try? await http.get("/v2/teams/\(id)")) as? JSON
        return (r?["saml"] as? JSON)?["enforced"] as? Bool ?? false
    }
}

/// Three refused tests in a row on one host: the next test waits a minute (`KeyPolicy.Attempts`). Kept in the
/// defaults, so closing Settings does not start over.
enum KeyTestLock {
    private static func key(_ host: String) -> String { "keyTestAttempts." + host }

    static func load(_ host: String, defaults: UserDefaults = .standard) -> KeyPolicy.Attempts {
        let saved = defaults.array(forKey: key(host)) as? [Double] ?? []
        guard saved.count == 2 else { return .init() }
        return .init(failures: Int(saved[0]), lockedUntil: saved[1] > 0 ? Date(timeIntervalSince1970: saved[1]) : nil)
    }

    static func note(_ host: String, refused: Bool, now: Date = Date(), defaults: UserDefaults = .standard) {
        var a = load(host, defaults: defaults)
        if refused { a.failed(now: now) } else { a.passed() }
        defaults.set([Double(a.failures), a.lockedUntil?.timeIntervalSince1970 ?? 0], forKey: key(host))
    }

    static func wait(_ host: String, now: Date = Date()) -> Int? {
        let a = load(host)
        return a.locked(now: now) ? a.secondsLeft(now: now) : nil
    }
}

/// Whether a key was written while strict protection was on, noted at every write.
enum KeyWritten {
    static func note(_ k: String, strict: Bool) { UserDefaults.standard.set(strict, forKey: "keyStrict." + k) }
    static func needsRewrite(_ k: String, strict: Bool) -> Bool {
        KeyPolicy.needsRewrite(strict: strict, writtenStrict: UserDefaults.standard.object(forKey: "keyStrict." + k) as? Bool)
    }
}

extension PhoneStore {
    /// A replaced key is asked who it is; one its host refuses (401, 403) gives way to the key before, so a typo locks
    /// nobody out. No answer (offline) keeps the new one.
    func keepOldIfRefused(_ replaced: [(key: TokenKey, old: String, new: String)]) async {
        for r in replaced {
            let new = r.new.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                switch r.key {
                case .vercel: _ = try await Vercel(token: new, team: nil).whoami()
                case .render: _ = try await Render(key: new).whoami()
                case .github: _ = try await GitHub(token: new).whoami()
                case .vercelTeam: continue
                }
            } catch let e where SettingsLogic.isRefused(e) {
                // The old key keeps its age: it is not new because it is back.
                let age = KeyHealth.savedAt(r.key.rawValue)
                guard ownToken(r.key) == new, setOwnToken(r.key, r.old) else { continue }
                if let age { KeyHealth.saved(r.key.rawValue, now: age) } else { KeyHealth.forget(r.key.rawValue) }
                let host = r.key == .github ? "GitHub" : r.key == .render ? "Render" : "Vercel"
                say(L("\(host) does not accept the new key. The key before is back.",
                      "\(host) nimmt den neuen Schlüssel nicht an. Der bisherige ist wieder da."), error: true)
                await reload()
            } catch {}
        }
    }
}

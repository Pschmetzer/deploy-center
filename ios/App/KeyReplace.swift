// Deploy Center for iPhone — A replaced key its host refuses is put back (the store's part of `KeyCheck.swift`).

import Foundation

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

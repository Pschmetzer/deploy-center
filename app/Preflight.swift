// Deploy Center — Check before a production deploy: a configured HTTP address (say staging `/health`) must answer 200,
// otherwise the app asks again before the deploy starts. HTTP(S) GET only, short time limit, never blocks the deploy by itself.
// The address: per project (the "Check after deploy" question), else the one for all (Settings → Deploy).

import Foundation

enum Preflight {
    enum Result: Equatable { case ok, status(Int), unreachable }

    /// Only a plain http or https address with a host counts; anything else is "no check configured".
    static func url(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = u.host, !host.isEmpty, u.user == nil, u.password == nil else { return nil }
        return u
    }

    /// UserDefaults: the address for all projects, and those of single projects by `Store.key`.
    static let globalKey = "preflightURL", projectsKey = "preflightURLs"

    /// What is checked before this project goes live: its own address, else the one for all. Nil: nothing to check. Pure.
    static func address(for key: String, own: [String: String], global: String) -> String? {
        [own[key] ?? "", global].first { url($0) != nil }?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func saved(_ d: UserDefaults = .standard) -> (own: [String: String], global: String) {
        (d.dictionary(forKey: projectsKey) as? [String: String] ?? [:], d.string(forKey: globalKey) ?? "")
    }
    static func save(_ text: String, for key: String, _ d: UserDefaults = .standard) {
        var own = saved(d).own
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        own[key] = t.isEmpty ? nil : t
        d.set(own, forKey: projectsKey)
    }

    /// The notes of the failed checks, each address asked once; empty when all passed.
    static func notes(_ addresses: [String], run: @Sendable (String) async -> Result? = { await Preflight.run($0) }) async -> String {
        var out = "", seen = Set<String>()
        for a in addresses where seen.insert(a).inserted {
            if let r = await run(a) { out += note(r, address: LogTools.maskSecrets(a)) }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func result(status: Int?) -> Result {
        guard let status else { return .unreachable }
        return status == 200 ? .ok : .status(status)
    }

    /// One line for the confirmation, empty when the check passed.
    static func note(_ r: Result, address: String) -> String {
        switch r {
        case .ok: return ""
        case .status(let c): return L("\n\nPre-check failed: \(address) answered \(c), not 200.", "\n\nVorab-Prüfung fehlgeschlagen: \(address) antwortete \(c) statt 200.")
        case .unreachable: return L("\n\nPre-check failed: \(address) did not answer.", "\n\nVorab-Prüfung fehlgeschlagen: \(address) hat nicht geantwortet.")
        }
    }

    /// Asks the address once (GET, no redirects followed to another scheme by the system default, 8 seconds).
    static func run(_ text: String) async -> Result? {
        guard let u = url(text) else { return nil }
        var req = URLRequest(url: u); req.timeoutInterval = 8; req.cachePolicy = .reloadIgnoringLocalCacheData
        let code = (try? await URLSession.shared.data(for: req).1 as? HTTPURLResponse)?.statusCode
        return result(status: code)
    }
}

extension Store {
    /// The addresses to ask before these go live.
    func preflightAddresses(_ items: [Item]) -> [String] {
        let s = Preflight.saved()
        return items.compactMap { Preflight.address(for: Self.key($0), own: s.own, global: s.global) }
    }

    /// True: an address is set, so this row waits for its answer; `then` deploys it if the check lets it through.
    func heldForPreflight(_ item: Item, then deploy: @escaping @MainActor () -> Void) -> Bool {
        guard !observer, !preflightAddresses([item]).isEmpty else { return false }
        // A second click while the address is still being asked does nothing.
        let key = Self.key(item)
        guard preflighting.insert(key).inserted else { return true }
        Task { [weak self] in
            let ok = await self?.preflightOK([item]) ?? false
            self?.preflighting.remove(key)
            if ok { deploy() }
        }
        return true
    }

    /// Before a live deploy: true when no check is set, every address answered 200, or the person goes on anyway.
    func preflightOK(_ items: [Item]) async -> Bool {
        let addresses = preflightAddresses(items)
        guard !addresses.isEmpty, !observer else { return true }
        let done = busy(L("Pre-check …", "Vorab-Prüfung …"))
        let notes = await Preflight.notes(addresses)
        done()
        guard !notes.isEmpty else { return true }
        return SafeAlert.confirm(L("Deploy although the pre-check failed?", "Trotz fehlgeschlagener Vorab-Prüfung deployen?"),
                                 Demo.on ? L("An address did not answer 200.", "Eine Adresse hat nicht mit 200 geantwortet.") : notes,
                                 action: L("Deploy anyway", "Trotzdem deployen"))
    }
}

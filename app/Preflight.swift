// Deploy Center — Check before a production deploy: a configured HTTP address (say staging `/health`) must answer 200,
// otherwise the confirmation asks again. HTTP(S) GET only, short time limit, never blocks the deploy by itself.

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

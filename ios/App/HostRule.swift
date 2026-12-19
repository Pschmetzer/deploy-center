// Deploy Center for iPhone — the one rule for an API host that does not come with the app (ideas 74 A67), such as a
// GitHub Enterprise Server named by the MDM: https only, the default port, a DNS name (no IP address, no user info,
// no path beyond "/api/v3"). Such a host is only ever read from the managed configuration (check-hosts.py), never
// typed in, so a key cannot be sent to a host someone else chose. Pure.

import Foundation

enum HostRule {
    /// The base URL for <string>, or why it is refused.
    static func validate(_ string: String) -> Result<URL, HostError> {
        let s = string.trimmingCharacters(in: .whitespaces)
        guard let c = URLComponents(string: s), let scheme = c.scheme?.lowercased() else { return .failure(.notURL) }
        guard scheme == "https" else { return .failure(.notHTTPS) }
        guard c.user == nil, c.password == nil else { return .failure(.userInfo) }
        guard c.port == nil || c.port == 443 else { return .failure(.port) }
        guard let host = c.host?.lowercased(), !host.isEmpty else { return .failure(.notURL) }
        if isIP(host) { return .failure(.ipAddress) }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ l in !l.isEmpty && l.count <= 63 && l.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } && l.first != "-" && l.last != "-" }),
              host.allSatisfy({ $0.isASCII }) else { return .failure(.notDNS) }
        guard c.path.isEmpty || c.path == "/" || c.path == "/api/v3" || c.path == "/api/v3/" else { return .failure(.path) }
        guard c.query == nil, c.fragment == nil else { return .failure(.path) }
        return .success(URL(string: "https://" + host + "/api/v3")!)
    }

    static func isIP(_ h: String) -> Bool {
        if h.contains(":") || h.hasPrefix("[") { return true }
        let p = h.split(separator: ".")
        return p.count == 4 && p.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
    }

    enum HostError: Error, Equatable {
        case notURL, notHTTPS, userInfo, port, ipAddress, notDNS, path
        var text: String {
            switch self {
            case .notURL: return L("Not a URL.", "Keine URL.")
            case .notHTTPS: return L("Only https.", "Nur https.")
            case .userInfo: return L("No user name or password in the URL.", "Kein Benutzername oder Passwort in der URL.")
            case .port: return L("Only the default port 443.", "Nur der Standard-Port 443.")
            case .ipAddress: return L("A DNS name, not an IP address.", "Ein DNS-Name, keine IP-Adresse.")
            case .notDNS: return L("Not a valid host name.", "Kein gültiger Hostname.")
            case .path: return L("Only the host (and /api/v3), no other path, query or fragment.", "Nur der Host (und /api/v3), kein anderer Pfad, keine Abfrage, kein Fragment.")
            }
        }
    }
}

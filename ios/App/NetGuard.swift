// Deploy Center for iPhone — the rules of each API call that do not need a network: how long to wait before a read is
// tried again, how large an answer may be, which redirect is followed, a Wi-Fi login page instead of JSON, and what kind
// of network error it was (IDEEN-74 I673, I675–I678, I704–I709, I732–I736). Foundation only: ios/Tests runs it on Linux.

import Foundation

enum NetGuard {
    // MARK: Waiting before a read is tried again

    /// Seconds before try number `attempt + 1` of a read: the service's own `Retry-After` when it gave one, else 1, 2, 4 …
    /// seconds with up to a quarter more at random (`jitter` 0…1), so many phones do not come back at the same moment.
    /// nil: longer than `longest`, so the call fails with the time instead of sleeping. Writes never come here.
    static func backoff(attempt: Int, retryAfter: Double?, longest: Double, jitter: Double) -> Double? {
        if let r = retryAfter { return r <= longest ? max(1, r) : nil }
        let base = pow(2, Double(max(0, min(attempt, 10) - 1)))
        let wait = base * (1 + 0.25 * min(max(jitter, 0), 1))
        return min(wait, longest)
    }

    /// Only a read is ever tried again: a POST, PATCH or DELETE may already have started a build.
    static func mayRetry(method: String) -> Bool { method.uppercased() == "GET" || method.uppercased() == "HEAD" }

    // MARK: Size of an answer

    /// The largest answer that is read (8 MB): the longest build logs of the three hosts stay below it, and a broken proxy
    /// or a hostile network cannot fill the phone's memory.
    static let maxBytes = 8 * 1024 * 1024
    static func tooLarge(bytes: Int, expected: Int64 = -1) -> Bool { bytes > maxBytes || expected > Int64(maxBytes) }
    static var tooLargeText: String {
        L("The answer is larger than 8 MB and was not read.", "Die Antwort ist größer als 8 MB und wurde nicht gelesen.")
    }

    // MARK: Redirects

    /// A redirect is followed only to the same host over HTTPS: a key must never be sent to another one.
    static func followRedirect(from: URL?, to: URL?) -> Bool {
        guard let a = from?.host?.lowercased(), let b = to?.host?.lowercased(), to?.scheme?.lowercased() == "https" else { return false }
        return a == b
    }
    /// The headers a followed redirect keeps: without Authorization when the host changed (should one ever be followed).
    static func redirectHeaders(_ headers: [String: String], from: URL?, to: URL?) -> [String: String] {
        guard from?.host?.lowercased() != to?.host?.lowercased() else { return headers }
        return headers.filter { $0.key.lowercased() != "authorization" }
    }

    // MARK: A login page instead of JSON

    /// A 200 with an HTML page where the APIs answer JSON: a Wi-Fi with a login page (hotel, train, guest network) or a
    /// proxy that wants a sign-in.
    static func captivePortal(status: Int, contentType: String?, body: Data) -> Bool {
        guard (200..<400).contains(status), !body.isEmpty else { return false }
        let type = (contentType ?? "").lowercased()
        if type.contains("json") { return false }
        let start = String(decoding: body.prefix(512), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return type.contains("text/html") || start.hasPrefix("<!doctype html") || start.hasPrefix("<html")
    }
    static var captiveText: String {
        L("This network shows a login page instead of the service. Sign in to the Wi-Fi in Safari, then try again.",
          "Dieses Netz zeigt eine Anmeldeseite statt des Dienstes. In Safari im WLAN anmelden, dann erneut versuchen.")
    }

    // MARK: What kind of network error

    enum Kind: String, CaseIterable { case offline, dns, tls, timeout, refused, http, other }

    /// The class of a URLError code (its raw value, so this needs no network framework): for the diagnosis and the hint.
    static func kind(urlErrorCode c: Int) -> Kind {
        switch c {
        case -1009, -1020, -1018, -1019: return .offline           // not connected, data not allowed, roaming off, call active
        case -1003, -1006: return .dns                             // cannot find host, DNS lookup failed
        case -1200, -1201, -1202, -1203, -1204, -1205, -1206: return .tls
        case -1001: return .timeout
        case -1004, -1005: return .refused                         // cannot connect, connection lost
        case -1011, -1017: return .http                            // bad server response, cannot parse
        default: return .other
        }
    }
    /// The class of an HTTP status the service answered with.
    static func kind(httpStatus s: Int) -> Kind { s == 0 ? .other : .http }

    /// -1202 (certificate not trusted) in a company network is nearly always TLS inspection: the proxy shows its own
    /// certificate, which the phone does not trust. The hint says so, and what the IT can do.
    static func tlsHint(urlErrorCode c: Int) -> String? {
        switch c {
        case -1202, -1204, -1205, -1206:
            return L("The certificate is not the service's: a company proxy that inspects TLS shows its own. Ask the IT to exempt api.vercel.com, api.render.com and api.github.com, or use another network.",
                     "Das Zertifikat ist nicht das des Dienstes: ein Firmen-Proxy mit TLS-Prüfung zeigt sein eigenes. Die IT bitten, api.vercel.com, api.render.com und api.github.com auszunehmen, oder ein anderes Netz nutzen.")
        case -1200, -1201, -1203:
            return L("The secure connection failed. A network with a login page or a proxy can cause this.",
                     "Die sichere Verbindung ist fehlgeschlagen. Ein Netz mit Anmeldeseite oder ein Proxy kann der Grund sein.")
        default: return nil
        }
    }

    // MARK: A proxy set on the device

    /// Whether the system settings (CFNetworkCopySystemProxySettings) route through a proxy: a manual HTTP(S) proxy or a
    /// proxy configuration file (PAC). For the diagnosis only: yes or no, never the host (IDEEN-74 I672).
    static func proxyOn(_ settings: [String: Any]?) -> Bool {
        guard let s = settings else { return false }
        func on(_ k: String) -> Bool { (s[k] as? NSNumber)?.intValue == 1 || (s[k] as? Bool) == true || (s[k] as? Int) == 1 }
        return on("HTTPEnable") || on("HTTPSEnable") || on("ProxyAutoConfigEnable") || on("ProxyAutoDiscoveryEnable")
    }

    // MARK: Background refresh on a costly network

    /// Whether the background refresh may run now (IDEEN-74 I670, I737): not in Low Data Mode (constrained), and not on
    /// a costly network (cellular, a personal hotspot) when the person or the company asked for Wi-Fi only.
    static func backgroundAllowed(expensive: Bool, constrained: Bool, wifiOnly: Bool) -> Bool {
        !constrained && !(wifiOnly && expensive)
    }

    // MARK: Limits a company sets (MDM)

    /// The timeout of one call: the company's (10–120 s) when it set one, for slow proxies; else the app's own.
    static func timeout(managed: Int?, own: Double) -> Double {
        guard let m = managed, m > 0 else { return own }
        return Double(min(max(m, 10), 120))
    }
    /// The interval of the automatic refresh in the foreground: never shorter than the company's minimum (in minutes).
    static func refreshInterval(own: Double, managedMinimumMinutes: Int?) -> Double {
        guard let m = managedMinimumMinutes, m > 0 else { return own }
        return max(own, Double(m) * 60)
    }
}

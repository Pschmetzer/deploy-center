// Deploy Center for iPhone — Which links the app opens: https only, no user or password in the link, and a host the app
// knows (the hosts' own pages, the status pages, deploycenter.app, the project's own domains). A link from a commit
// message or a log to any other host is not opened at a tap: the app shows the host and asks first. A javascript:,
// http: or data: link never opens. Pure logic; the hosts are those of ios/Tests/check-hosts.py (PAGES), which checks it.

import Foundation

enum SafeLink {
    /// The pages the app itself links to (check-hosts.py PAGES).
    static let hosts: Set<String> = ["deploycenter.app", "vercel.com", "dashboard.render.com", "github.com", "status.render.com", "www.vercel-status.com"]
    /// Deployments live under these (a preview URL from Vercel, a Render service).
    static let suffixes = [".vercel.app", ".onrender.com"]

    enum Verdict: Equatable {
        case open
        /// Another host: show it and ask ("Open example.org?").
        case ask(String)
        case refuse
    }

    /// <known>: the domains of the person's own projects, which open like the hosts' pages.
    static func verdict(_ url: URL, known: [String] = []) -> Verdict {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), !host.isEmpty,
              url.absoluteString.count <= 2048, !TextSafety.hadTricks(url.absoluteString.removingPercentEncoding ?? url.absoluteString) else { return .refuse }
        // An IP address or a host without a dot is never one of ours.
        guard host.contains("."), host.range(of: #"^[0-9.]+$"#, options: .regularExpression) == nil, !host.contains(":") else { return .ask(host) }
        if hosts.contains(host) || suffixes.contains(where: { host.hasSuffix($0) }) { return .open }
        let mine = known.compactMap { d -> String? in
            let t = d.lowercased()
            return (URL(string: t.contains("://") ? t : "https://" + t)?.host).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        }
        if mine.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return .open }
        return .ask(host)
    }

    static func allowed(_ url: URL, known: [String] = []) -> Bool { verdict(url, known: known) == .open }

    /// The question for .ask.
    static func question(_ host: String) -> String {
        L("Open \(host)? This link came from a commit or a log, not from Deploy Center.",
          "\(host) öffnen? Dieser Link stammt aus einem Commit oder Log, nicht von Deploy Center.")
    }
}

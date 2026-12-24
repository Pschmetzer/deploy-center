// Deploy Center — deploycenter:// links that only look: show a project, open its build log. A link never ticks,
// queues or starts anything, since any web page could open one.

import Foundation

enum DeepLink {
    enum Kind: Equatable { case select, log }
    /// `deploycenter://select?project=name` and `deploycenter://log?project=name&line=42` (`platform:name` works too); nil for anything else.
    /// `line` (from 1) is only read for a log link: that line is marked when the log opens, so an error line can be shared.
    static func action(_ url: URL) -> (kind: Kind, project: String, line: Int?)? {
        guard url.scheme?.lowercased() == "deploycenter" else { return nil }
        let kind: Kind
        switch url.host?.lowercased() { case "select"?: kind = .select; case "log"?: kind = .log; default: return nil }
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "project" })?.value,
              !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let line = kind == .log ? lineNumber(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "line" })?.value) : nil
        return (kind, value, line)
    }

    /// A line number from a link: a whole number from 1 to 1,000,000; anything else is dropped, never trusted.
    static func lineNumber(_ s: String?) -> Int? {
        guard let n = s?.trimmingCharacters(in: .whitespaces), let v = Int(n), (1...1_000_000).contains(v) else { return nil }
        return v
    }

    /// Links that open a panel, read only: `deploycenter://disk`, `waiting`, `speed`, `report?days=7`, `costs`, `sessions`,
    /// `control`, `hub`, `prs`, `journal?project=name`. Anything else (and a `days` that is not a number from 1 to 366) is nil or
    /// dropped: the link is never trusted further than "look here".
    enum Panel: Equatable { case disk, report(days: Int?), costs, sessions, journal(project: String?), waiting, speed, control, hub, prs }
    static func panel(_ url: URL) -> Panel? {
        guard url.scheme?.lowercased() == "deploycenter", let host = url.host?.lowercased() else { return nil }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ n: String) -> String? { q.first { $0.name == n }?.value?.trimmingCharacters(in: .whitespaces).nilIfEmpty }
        switch host {
        case "disk": return .disk
        case "waiting": return .waiting
        case "speed": return .speed
        case "costs": return .costs
        case "sessions": return .sessions
        case "control": return .control
        case "hub": return .hub
        case "prs": return .prs
        case "report":
            let d = value("days").flatMap { Int($0) }.flatMap { (1...366).contains($0) ? $0 : nil }
            return .report(days: d)
        case "journal": return .journal(project: value("project"))
        default: return nil
        }
    }

    /// `deploycenter://control?session=<id>`: the row the sessions window marks.
    static func session(_ url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "session" }?.value
    }

    /// `deploycenter://info`, `info?repo=owner/name`, `info?finding=<id>`: the Info Center, on that repo or finding; it only shows.
    struct Info: Equatable { let repo: String?; let finding: String? }
    static func info(_ url: URL) -> Info? {
        guard url.scheme?.lowercased() == "deploycenter", url.host?.lowercased() == "info" else { return nil }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let id = q.first { $0.name == "finding" }?.value.flatMap { $0.count <= 20 && !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } ? $0 : nil }
        return Info(repo: q.first { $0.name == "repo" }?.value?.nilIfEmpty, finding: id)
    }

    /// `deploycenter://video?path=/abs/edit_decisions.json`: the cut opens in the video editor, read only until
    /// Save is clicked. Only an absolute path to an existing `.json` file passes.
    static func videoPath(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "deploycenter", url.host?.lowercased() == "video",
              let p = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value,
              p.hasPrefix("/"), p.lowercased().hasSuffix(".json") else { return nil }
        return p
    }

    /// The report window's own setting for a span: 7, 30 and 90 are its tabs, anything else the free span.
    static func reportSettings(days: Int) -> (choice: Int, custom: Int) { [7, 30, 90].contains(days) ? (days, 14) : (0, days) }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

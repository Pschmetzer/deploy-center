// Deploy Center for iPhone — Texts for a chat (IDEEN-74 P 1081-1083): Slack writes mrkdwn, Teams Markdown. The app
// sends nothing itself: the text goes to the share sheet, and the person picks the chat. Foundation only (tested on Linux).
//
// The input is a small markup the app writes itself: **bold**, [label](https://…) and lines that start with "- ".

import Foundation

enum ChatFormat: String, CaseIterable, Identifiable {
    case plain, slack, teams
    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain: return L("Plain text", "Einfacher Text")
        case .slack: return "Slack"
        case .teams: return "Microsoft Teams"
        }
    }

    /// One text in this format. Slack needs &, < and > escaped (they start its links and mentions); Teams reads
    /// HTML in Markdown, so < and & are escaped there too. A link that is not https:// stays text.
    func render(_ markup: String) -> String {
        markup.components(separatedBy: "\n").map(line).joined(separator: "\n")
    }

    private func line(_ raw: String) -> String {
        var s = raw, bullet = false
        if s.hasPrefix("- ") { s.removeFirst(2); bullet = true }
        var out = ""
        var rest = Substring(s)
        while !rest.isEmpty {
            if rest.hasPrefix("**"), let end = rest.dropFirst(2).range(of: "**") {
                let inner = String(rest[rest.index(rest.startIndex, offsetBy: 2)..<end.lowerBound])
                out += bold(escape(inner))
                rest = rest[end.upperBound...]
            } else if rest.hasPrefix("["), let close = rest.range(of: "]("), let paren = rest[close.upperBound...].firstIndex(of: ")") {
                let label = String(rest[rest.index(after: rest.startIndex)..<close.lowerBound])
                let url = String(rest[close.upperBound..<paren])
                out += link(label, url)
                rest = rest[rest.index(after: paren)...]
            } else {
                out += escape(String(rest.first!))
                rest = rest.dropFirst()
            }
        }
        guard bullet else { return out }
        switch self {
        case .slack: return "• " + out
        case .plain, .teams: return "- " + out
        }
    }

    func escape(_ s: String) -> String {
        switch self {
        case .plain: return s
        case .slack: return s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        case .teams: return s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        }
    }

    private func bold(_ s: String) -> String {
        switch self {
        case .plain: return s
        case .slack: return "*" + s + "*"
        case .teams: return "**" + s + "**"
        }
    }

    private func link(_ label: String, _ url: String) -> String {
        guard Self.safeURL(url) else { return escape(label + " (" + url + ")") }
        switch self {
        case .plain: return label == url ? url : label + " (" + url + ")"
        // Slack: <url|label>; | and > would end the link early.
        case .slack: return "<" + url + "|" + escape(label.replacingOccurrences(of: "|", with: "/")) + ">"
        case .teams: return "[" + escape(label.replacingOccurrences(of: "]", with: ")")) + "](" + url + ")"
        }
    }

    /// https only, no spaces, no characters that would break out of a chat link.
    static func safeURL(_ s: String) -> Bool {
        guard s.hasPrefix("https://"), s.count <= 500, URL(string: s)?.host != nil else { return false }
        return !s.contains { $0 == " " || $0 == "<" || $0 == ">" || $0 == "|" || $0 == ")" || $0 == "\"" || $0.isNewline }
    }

    /// A plain text of the app (summary, status draft) as markup: the first line bold, the rest as it is.
    static func markup(fromPlain text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard let first = lines.first, !first.isEmpty else { return text }
        lines[0] = "**" + first.replacingOccurrences(of: "**", with: "") + "**"
        return lines.joined(separator: "\n")
    }
}

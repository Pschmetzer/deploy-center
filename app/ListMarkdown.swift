// Deploy Center — The rows the main list shows, as a Markdown list for a ticket or a chat (IDEEN-20 9):
// name, platform and the key figure. Masked in demo mode; only text goes to the clipboard.

import Foundation

@MainActor
enum ListMarkdown {
    static func figure(_ i: Item) -> String {
        switch Row.keyFigure(i) {
        case .failed: return L("failed", "fehlgeschlagen")
        case .waiting: return L("changes waiting", "Änderungen warten")
        case .unknown: return L("state unknown", "Stand unbekannt")
        case .lastDeploy: return L("live", "live")
        case .never: return L("never deployed", "nie deployt")
        }
    }

    /// The same lines with each waiting pull request below, linked: for a release message. In demo mode
    /// without links (they name the repo) and with stand-ins in the titles.
    static func textWithPRs(_ rows: [Item]) -> String {
        rows.map { i in
            let prs = (i.pendingList ?? []).map { p -> String in
                let title = Demo.on ? Demo.scrub(p.title, items: rows) : p.title
                let mark = i.repo.map { GitHost.prLabel($0, p.n) } ?? "#\(p.n)"
                if !Demo.on, let r = i.repo, let u = GitHost.prURL(r, p.n) { return "\n  - [\(mark)](\(u.absoluteString)) \(title)" }
                return "\n  - \(Demo.on ? "#\(p.n)" : mark) \(title)"
            }
            return text([i]) + prs.joined()
        }.joined(separator: "\n")
    }

    /// The rows shown as CSV, for a spreadsheet: quoted, and nothing that reads as a formula.
    static func csv(_ rows: [Item]) -> String {
        func q(_ s: String) -> String {
            let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return (["project,platform,state,waiting_commits"] + rows.map {
            [q(Demo.mask($0.name)), $0.platform.rawValue, q(figure($0)), String($0.pendingCommits ?? 0)].joined(separator: ",")
        }).joined(separator: "\n")
    }

    /// The owner of a project under owners.json's rules (lib/x-owners.sh): platform:name, the name, then the
    /// longest prefix with "*".
    static func owner(_ name: String, platform: String, in owners: [String: String]) -> String? {
        let full = platform.lowercased() + ":" + name
        if let o = owners[full] ?? owners[name] { return o }
        return owners.filter { e in e.key.hasSuffix("*") && (name.hasPrefix(e.key.dropLast()) || full.hasPrefix(e.key.dropLast())) }
            .min { a, b in a.key.count != b.key.count ? a.key.count > b.key.count : a.key < b.key }?.value
    }

    static func owners(file: URL = QuitApps.configDir.appendingPathComponent("owners.json")) -> [String: String] {
        let json = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return (json?["owners"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
    }

    /// The projects as a Markdown table for a wiki or a README: platform, repo, check path and owner.
    static func table(_ rows: [Item], checkPath: (Item) -> String, owners: [String: String]) -> String {
        func cell(_ s: String) -> String { s.isEmpty ? "–" : s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
        let head = L("| Project | Platform | Repo | Check path | Owner |", "| Projekt | Plattform | Repo | Prüfpfad | Verantwortlich |")
        return ([head, "| --- | --- | --- | --- | --- |"] + rows.map { i in
            let who = owner(i.name, platform: i.platform.cli, in: owners) ?? ""
            return "| " + [Demo.mask(i.name), i.platform.rawValue, Demo.mask(i.repo ?? ""), checkPath(i), Demo.on ? (who.isEmpty ? "" : "…") : who]
                .map(cell).joined(separator: " | ") + " |"
        }).joined(separator: "\n")
    }

    /// "- **web** · Vercel · failed", one line per row shown, in list order.
    static func text(_ rows: [Item]) -> String {
        rows.map { "- **\(Demo.mask($0.name))** · \($0.platform.rawValue) · " + figure($0) }.joined(separator: "\n")
    }
}

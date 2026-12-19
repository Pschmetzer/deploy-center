// Deploy Center for iPhone — Reading deploy-center.json as text: size limit, byte-order mark, where a JSON error is, which
// of the two names and which folder (a monorepo project's own folder first, then the repo root). Pure; the client fetches.

import Foundation

enum TeamFileText {
    /// A team file larger than this is not read (1380), as `lib/team.sh` does.
    static let maxBytes = 256 * 1024

    /// The bytes without a UTF-8 byte-order mark; CRLF is whitespace to JSON already (1381).
    static func clean(_ data: Data) -> Data { data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data }

    /// The top object, or nil (too large, not JSON, not an object).
    static func object(_ data: Data) -> [String: Any]? {
        guard data.count <= maxBytes else { return nil }
        return (try? JSONSerialization.jsonObject(with: clean(data))) as? [String: Any]
    }

    /// Why the file cannot be read, with line and column where JSON says (1378); nil when it reads.
    static func problem(_ data: Data) -> String? {
        if data.count > maxBytes {
            return L("deploy-center.json is larger than 256 KB.", "deploy-center.json ist größer als 256 KB.")
        }
        let d = clean(data)
        do {
            guard try JSONSerialization.jsonObject(with: d) is [String: Any] else {
                return L("deploy-center.json must be a JSON object ({ … }).", "deploy-center.json muss ein JSON-Objekt sein ({ … }).")
            }
            return nil
        } catch {
            let ns = error as NSError
            if let at = ns.userInfo["NSJSONSerializationErrorIndex"] as? Int {
                let (l, c) = position(d, at)
                return L("deploy-center.json is no valid JSON (line \(l), column \(c)).", "deploy-center.json ist kein gültiges JSON (Zeile \(l), Spalte \(c)).")
            }
            if let (l, c) = described(ns.userInfo["NSDebugDescription"] as? String ?? "", d) {
                return L("deploy-center.json is no valid JSON (line \(l), column \(c)).", "deploy-center.json ist kein gültiges JSON (Zeile \(l), Spalte \(c)).")
            }
            return L("deploy-center.json is no valid JSON.", "deploy-center.json ist kein gültiges JSON.")
        }
    }

    /// Line and column (from 1) of a byte offset.
    static func position(_ d: Data, _ offset: Int) -> (Int, Int) {
        var line = 1, col = 1
        for b in d.prefix(max(0, offset)) { if b == 0x0A { line += 1; col = 1 } else if b & 0xC0 != 0x80 { col += 1 } }
        return (line, col)
    }

    /// Line and column from the parser's text: "around line 3, column 7" (Apple) or "around character 16" (Linux).
    static func described(_ text: String, _ d: Data) -> (Int, Int)? {
        func num(_ re: String) -> Int? {
            guard let r = text.range(of: re, options: .regularExpression) else { return nil }
            return Int(text[r].filter(\.isNumber))
        }
        if let l = num(#"line [0-9]+"#), let c = num(#"column [0-9]+"#) { return (l, c) }
        if let i = num(#"character [0-9]+"#) { return position(d, i) }
        return nil
    }

    // MARK: Where the file is

    /// The paths to look at, in order: the project's folder (Vercel rootDirectory, Render rootDir), then the root (1383, 1384).
    static func searchPaths(rootDirectory: String?) -> [String] {
        let dir = (rootDirectory ?? "").split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }.joined(separator: "/")
        var out: [String] = []
        if !dir.isEmpty { out += TeamRules.fileNames.map { "\(dir)/\($0)" } }
        return out + TeamRules.fileNames
    }

    enum Pick: Equatable { case none, file(String), ambiguous(String, String) }

    /// The file to use from the paths that exist. Both names in the same folder is an error, fail closed (1439).
    static func pick(found: [String], rootDirectory: String?) -> Pick {
        let order = searchPaths(rootDirectory: rootDirectory)
        for i in stride(from: 0, to: order.count, by: 2) {
            let a = order[i], b = order[i + 1]
            switch (found.contains(a), found.contains(b)) {
            case (true, true): return .ambiguous(a, b)
            case (true, false): return .file(a)
            case (false, true): return .file(b)
            default: continue
            }
        }
        return .none
    }

    static func says(_ p: Pick) -> String {
        switch p {
        case .none: return L("No team file.", "Keine Teamdatei.")
        case .file(let f): return f
        case .ambiguous(let a, let b):
            return L("Both \(a) and \(b) exist: keep one. Until then the project counts as having broken rules.",
                     "Sowohl \(a) als auch \(b) gibt es: eine behalten. Bis dahin gelten die Regeln des Projekts als kaputt.")
        }
    }

    /// The commits that touch the project's folder; all of them without a folder (1387, 1388).
    static func touching<C>(_ commits: [C], folder: String?, files: (C) -> [String]?) -> [C] {
        let dir = (folder ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !dir.isEmpty else { return commits }
        return commits.filter { c in
            guard let f = files(c) else { return true }   // files not known: it counts (rather one too many)
            return f.contains { $0 == dir || $0.hasPrefix(dir + "/") }
        }
    }
}

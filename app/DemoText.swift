// Deploy Center — Demo mode in texts the app did not build itself (toasts, messages, logs, commit lines).

import Foundation

extension Demo {
    /// Every project name, repo and domain in `text` replaced by its stand-in, longest first so
    /// "shop-api" is not cut into "shop" + "-api". Without demo mode the text stays as it is.
    /// For the screen and, in demo mode, for what is copied too (release notes, the build log for
    /// Claude): a recording or a pasted text then shows the same stand-ins as the window.
    static func scrub(_ text: String, items: [Item]) -> String {
        guard on else { return text }
        return scrub(text, words: words(of: items))
    }

    /// The names of these projects: name, repo, its owner and short name, domain.
    static func words(of items: [Item]) -> Set<String> {
        // Asked for once per log line: built again only when a name, repo or domain differs.
        let key = items.flatMap { [$0.name, $0.repo ?? "", $0.domain ?? ""] }
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let c = cachedWords, c.key == key { return c.words }
        var words = Set<String>()
        for i in items {
            words.insert(i.name)
            if let r = i.repo { words.formUnion(self.words(repos: [r])) }
            if let d = i.domain { words.insert(d) }
        }
        cachedWords = (key, words)
        return words
    }

    /// "owner/name" gives the repo, its owner and its short name.
    static func words(repos: [String]) -> Set<String> {
        var words = Set<String>()
        for r in repos where !r.isEmpty {
            words.insert(r)
            let parts = r.split(separator: "/")
            if parts.count == 2 { words.insert(String(parts[0])); words.insert(String(parts[1])) }
        }
        return words
    }

    /// `scrub` with a list of names of its own (repos the store does not know, from a journal).
    static func scrub(_ text: String, words: Set<String>, demo: Bool = on) -> String {
        guard demo, !text.isEmpty else { return text }
        // One pass, so a stand-in is never replaced again.
        guard let p = pattern(for: words) else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for m in p.re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let hit = ns.substring(with: m.range)
            out += standIn(p.byLower[hit.lowercased()] ?? p.list.first { $0.caseInsensitiveCompare(hit) == .orderedSame } ?? hit)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// The pattern over all names is built once per list of names, not on every toast and widget row.
    private static let cacheLock = NSLock()
    private struct Pattern { let words: Set<String>; let list: [String]; let byLower: [String: String]; let re: NSRegularExpression }
    nonisolated(unsafe) private static var cached: Pattern?
    nonisolated(unsafe) private static var cachedWords: (key: [String], words: Set<String>)?
    private static func pattern(for words: Set<String>) -> Pattern? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let c = cached, c.words == words { return c }
        let list = words.filter { $0.count >= 2 }.sorted { $0.count > $1.count || ($0.count == $1.count && $0 < $1) }
        guard !list.isEmpty else { return nil }
        guard let re = try? NSRegularExpression(pattern: list.map { (w: String) -> String in
                                                    // A short name ("ui", "web") only as a whole word, or it would be cut out of every other word.
                                                    let e = NSRegularExpression.escapedPattern(for: w)
                                                    return w.count < 4 ? "(?<![\\p{L}\\p{N}])" + e + "(?![\\p{L}\\p{N}])" : e
                                                }.joined(separator: "|"),
                                                options: .caseInsensitive) else { return nil }
        let made = Pattern(words: words, list: list, byLower: Dictionary(list.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }), re: re)
        cached = made
        return made
    }

    /// Folder names that say nothing about a project; they stay readable in a masked path.
    private static let plainFolders: Set<String> = ["Users", "Documents", "Desktop", "Downloads", "Library", "Developer", "Projects",
                                                    "Applications", "src", "node_modules", ".git", ".claude", "worktrees", "usr", "bin",
                                                    "sbin", "local", "opt", "homebrew", "tmp", "private", "var", "etc", "System", "..", ".", "…"]

    /// A path in demo mode: the home folder as "~", every folder and file name but common ones as a stand-in, a file
    /// extension kept ("~/Documents/Atlas-123/Birch-456.swift"). For the screen only, never for what a click acts on.
    static func path(_ p: String, demo: Bool = on) -> String {
        guard demo, !p.isEmpty else { return p }
        var s = p
        if s.hasPrefix("/Users/") {
            let rest = s.dropFirst("/Users/".count)
            s = "~" + (rest.firstIndex(of: "/").map { String(rest[$0...]) } ?? "")
        }
        return s.split(separator: "/", omittingEmptySubsequences: false).map { c -> String in
            let c = String(c)
            if c.isEmpty || c == "~" || plainFolders.contains(c) { return c }
            return file(c, demo: true)
        }.joined(separator: "/")
    }

    /// A file name in demo mode: a stand-in with the extension kept ("Atlas-123.swift"); a path goes through `path`.
    static func file(_ name: String, demo: Bool = on) -> String {
        guard demo, !name.isEmpty else { return name }
        if name.contains("/") { return path(name, demo: true) }
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            let ext = name[name.index(after: dot)...]
            if (1...5).contains(ext.count), ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
                return standIn(String(name[..<dot])) + "." + ext
            }
        }
        return standIn(name)
    }

    /// A system error about a file in demo mode: paths masked, and the name it quotes (“notes.txt”) too.
    static func fileError(_ t: String, demo: Bool = on) -> String {
        guard demo else { return t }
        var s = text(t, demo: true)
        for m in quotedRE.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            if let r = Range(m.range(at: 1), in: s) { s.replaceSubrange(r, with: file(String(s[r]), demo: true)) }
        }
        return s
    }
    private static let quotedRE = try! NSRegularExpression(pattern: #"[“„]([^“”„]+)[”“]"#)

    private static let urlRE = try! NSRegularExpression(pattern: #"https?://[^\s)>\]"'`]+"#)
    private static let pathRE = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}._/~:-])(?:~|/Users|/Volumes|/private|/tmp|/opt|/var)?/[^\s,;:'"`()<>\[\]]+"#)
    private static let prRE = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}._/-])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([0-9]+)"#)

    /// Free text in demo mode (log lines, notes, messages): links become "[link]", paths are masked, "owner/repo#12"
    /// becomes a stand-in with its number, and the names in `words` become theirs.
    static func text(_ t: String, words: Set<String> = [], demo: Bool = on) -> String {
        guard demo, !t.isEmpty else { return t }
        return names(replace(pathRE, in: links(t)) { path($0, demo: true) }, words: words)
    }

    private static func links(_ s: String) -> String { replace(urlRE, in: s) { _ in L("[link]", "[Link]") } }

    private static func names(_ s: String, words: Set<String>) -> String {
        let t = replace(prRE, in: s) { m in
            guard let hash = m.lastIndex(of: "#") else { return m }
            return standIn(String(m[..<hash])) + m[hash...]
        }
        return scrub(t, words: words, demo: true)
    }

    private static let extRE = try! NSRegularExpression(pattern: #"^[^-=#]*\.[A-Za-z][A-Za-z0-9]{0,4}$"#)

    /// A command line in demo mode: like `text`, and every word with a slash or a file extension masked too
    /// ("swift test Sources/App.swift" → "swift test Atlas-123/Birch-456.swift"). The program itself stays readable.
    static func command(_ c: String, words: Set<String> = [], demo: Bool = on) -> String {
        guard demo, !c.isEmpty else { return c }
        let quotes = CharacterSet(charactersIn: "'\"")
        let toks = links(c).components(separatedBy: " ").enumerated().map { (i, tok) -> String in
            let core = tok.trimmingCharacters(in: quotes)
            guard i > 0, !core.isEmpty, !core.contains("["), !core.contains("#"), prRE.firstMatch(in: core, range: NSRange(core.startIndex..., in: core)) == nil,
                  let r = tok.range(of: core) else { return tok }
            var masked = core
            if let eq = core.firstIndex(of: "="), core.hasPrefix("-") {
                let value = String(core[core.index(after: eq)...])
                if value.contains("/") { masked = core[...eq] + path(value, demo: true) }
            } else if core.contains("/") {
                masked = path(core, demo: true)
            } else if extRE.firstMatch(in: core, range: NSRange(core.startIndex..., in: core)) != nil {
                masked = file(core, demo: true)
            }
            return tok.replacingCharacters(in: r, with: masked)
        }
        return names(toks.joined(separator: " "), words: words)
    }

    /// A Repo Upkeep note in demo mode: the untracked file names listed after "untracked:" are masked, the counts stay.
    static func repoNote(_ note: String, words: Set<String> = [], demo: Bool = on) -> String {
        guard demo, !note.isEmpty else { return note }
        let re = try! NSRegularExpression(pattern: #"(untracked: )([^)]*)\)"#)
        let s = replace(re, in: note, group: 2) { list in
            list.split(separator: " ").map { file(String($0).hasSuffix("/") ? String($0.dropLast()) : String($0), demo: true) + (String($0).hasSuffix("/") ? "/" : "") }
                .joined(separator: " ")
        }
        return text(s, words: words, demo: true)
    }

    /// Every match of `re` (or of its group) replaced by `f(match)`.
    private static func replace(_ re: NSRegularExpression, in s: String, group: Int = 0, _ f: (String) -> String) -> String {
        let ns = s as NSString
        var out = "", last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let r = m.range(at: group)
            guard r.location != NSNotFound else { continue }
            out += ns.substring(with: NSRange(location: last, length: r.location - last)) + f(ns.substring(with: r))
            last = r.location + r.length
        }
        return out + ns.substring(from: last)
    }

    /// A person's name in demo mode: a stand-in, like project names.
    static func person(_ s: String?) -> String? { s.map { on ? mask($0) : $0 } }
}

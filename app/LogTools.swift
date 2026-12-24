// Deploy Center — Reading a build log: where it went wrong, and a prompt to hand it to Claude.

import Foundation

enum LogTools {
    /// Words that mark a failing line in the logs of npm, pnpm, tsc, pip, Docker, Vercel and Render.
    /// Matched as whole words, so `ErrorBoundary.tsx` or `onError` is not a failure.
    private static let errorPattern = try! NSRegularExpression(
        pattern: #"(?<![\w/-])(error|errors|failed|failure|fatal|exception|traceback)(?![\w/-]|\.\w)|\berr!|cannot find|not found|exited with (?:code |status )?(?!0+\b)\d+"#,
        options: [.caseInsensitive])
    /// Good news and noise that contain those words.
    private static let harmless = try! NSRegularExpression(
        pattern: #"\b(0|no|zero) (errors?|failed|failures?)\b|\berrors?: 0\b|\bfailed: 0\b|cache not found|build cache|no cache found|\bif not found\b|deprecat|\bwarn(ing)?\b"#,
        options: [.caseInsensitive])

    static func isErrorLine(_ line: String) -> Bool {
        let r = NSRange(line.startIndex..., in: line)
        guard errorPattern.firstMatch(in: line, range: r) != nil else { return false }
        return harmless.firstMatch(in: line, range: r) == nil
    }

    /// Index of the first line that looks like the cause (the first error, not the cascade after it).
    static func firstErrorLine(_ lines: [String]) -> Int? { lines.firstIndex(where: isErrorLine) }

    /// Keys and tokens a build may print, replaced before a log leaves the app (clipboard, prompt).
    /// The same kinds as the script's masker (`af_mask` in deploys), so "Copy for Claude" lets none through that Autofix would hide.
    private static let secrets: [(NSRegularExpression, String)] = [
        // A private key over several lines, or one cut off before its END line.
        (#"(?s)-----BEGIN [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----.*?(-----END [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----|\z)"#, "[PRIVATE KEY]"),
        (#"\b(gh[pousr]_[A-Za-z0-9]{8,}|github_pat_[A-Za-z0-9_]{8,})"#, "[GITHUB TOKEN]"),
        (#"\bglpat-[A-Za-z0-9_-]{8,}"#, "[GITLAB TOKEN]"),
        (#"\b((sk|rk|pk)_(live|test)_[A-Za-z0-9]{8,}|whsec_[A-Za-z0-9]{8,})"#, "[STRIPE KEY]"),
        (#"\bAIza[A-Za-z0-9_-]{20,}"#, "[GOOGLE KEY]"),
        (#"\bnpm_[A-Za-z0-9]{20,}"#, "[NPM TOKEN]"),
        (#"\bASIA[0-9A-Z]{12,}"#, "[AWS KEY]"),
        (#"(--(?i:token|password|api-key|secret)(?:=|\s+))[^\s"']+"#, "$1[HIDDEN]"),
        (#"\bsk-[A-Za-z0-9_-]{16,}"#, "[API KEY]"),
        (#"\brnd_[A-Za-z0-9]{8,}"#, "[RENDER KEY]"),
        (#"\bAKIA[0-9A-Z]{16}\b"#, "[AWS KEY]"),
        (#"\bxox[abprs]-[A-Za-z0-9-]{10,}"#, "[SLACK TOKEN]"),
        (#"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_.-]+"#, "[JWT]"),
        (#"\b(sb_secret_|sbp_|dop_v1_|vercel_blob_rw_)[A-Za-z0-9_-]{8,}"#, "[API KEY]"),
        (#"\bSG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}"#, "[SENDGRID KEY]"),
        (#"\bre_[A-Za-z0-9]{16,}"#, "[RESEND KEY]"),
        // More key shapes (IDEEN-11 211): the script's list (vcp_, cfut_, fo1_, nfp_, hf_ …) plus Shopify, Groq, Replicate, Notion, PlanetScale, Neon.
        (#"\b((vcp|vck|cfut|cfat|fo1|nfp|ntn|gsk|r8|napi)_[A-Za-z0-9_-]{8,}|HRKU-[A-Za-z0-9_-]{8,}|hf_[A-Za-z0-9]{20,}|sntrys_[A-Za-z0-9+/=_-]{16,})"#, "[API KEY]"),
        (#"\b(shp(at|ss|ca|pa)_[A-Fa-f0-9]{16,}|pscale_(tkn|pw|oauth)_[A-Za-z0-9_-]{8,})"#, "[API KEY]"),
        (#"\bsecret_[A-Za-z0-9]{30,}"#, "[NOTION KEY]"),
        // Twilio (account and API key SIDs) and Mailgun; Datadog keys have no prefix, the NAME=value rule covers them.
        (#"\b(SK|AC)[0-9a-f]{32}\b"#, "[TWILIO KEY]"),
        (#"\bkey-[0-9a-f]{32}\b"#, "[MAILGUN KEY]"),
        (#"\b\d{8,10}:[A-Za-z0-9_-]{35}\b"#, "[TELEGRAM TOKEN]"),
        (#"(https?://hooks\.slack\.com/(?:services|workflows|triggers)/)[A-Za-z0-9/_-]+"#, "$1[HIDDEN]"),
        (#"(https?://(?:[a-z]+\.)?discord(?:app)?\.com/api/(?:v\d+/)?webhooks/)\d+/[A-Za-z0-9._-]+"#, "$1[HIDDEN]"),
        (#"\blin_(api|oauth)_[A-Za-z0-9]{16,}"#, "[LINEAR KEY]"),
        (#"\bdp\.(st|pt|sa|ct)\.[A-Za-z0-9._-]{16,}"#, "[DOPPLER TOKEN]"),
        (#"\bhttps?://[A-Fa-f0-9]{16,}@[A-Za-z0-9.-]*sentry[A-Za-z0-9./-]*"#, "[SENTRY DSN]"),
        // NAME=value, NAME: value, "name": "value", for names that say secret (VERCEL_TOKEN, x-api-key,
        // aws_secret_access_key, AccountKey=, ...): the script's rule, so "tokens: 12" stays as it is.
        (#"\b((?i:[A-Za-z0-9_.-]*?(?:token|secret|password|passwd|pwd|api[_-]?key|access[_-]?key|private[_-]?key|[_-]key|accountkey|authorization|auth|credentials?|dsn))["']?\s*[:=]\s*)((?i:bearer|basic|token|bot)\s+)?(?!(?:[1-5]\d\d|true|false|null|ok)(?:[\s,;]|$))("[^"]*"|'[^']*'|[^\s"',;]+)"#, "$1$2[HIDDEN]"),
        (#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{8,}"#, "$1 [HIDDEN]"),
        (#"(?i)\b((?:set-cookie|cookie)\s*:\s*).+"#, "$1[HIDDEN]"),
        // Signed URLs: the signature and credential parts of a query (S3, Azure SAS, GCS).
        (#"([?&](?i:sig|signature|x-amz-signature|x-amz-credential|x-amz-security-token|x-goog-signature|x-goog-credential)=)[^&\s"']+"#, "$1[HIDDEN]"),
        (#"(?i)(://[^/\s:@]+:)[^@\s/]+@"#, "$1[HIDDEN]@"),
        (#"\b(?!(?:git|noreply)@)(?![A-Za-z0-9._%+-]+@users\.noreply\.)[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#, "[EMAIL]"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func maskSecrets(_ text: String) -> String {
        secrets.reduce(text) { t, s in s.0.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: s.1) }
    }

    /// Who and where, for text that goes to Claude: the name of the home folder and IP addresses (loopback stays).
    /// Not part of `maskSecrets`, which also decides "looks like a secret" for messages a person types.
    private static let places: [(NSRegularExpression, String)] = [
        (#"(?<![\w.~-])(/(?:Users|home)/)(?!Shared\b)[^/\s"':;,()\[\]]+"#, "$1[USER]"),
        // Not after "name/": "Chrome/120.0.0.0" is a version.
        (#"(?<![\w.-])(?<![A-Za-z]/)(?!127\.0\.0\.1(?!\d))(?!0\.0\.0\.0(?!\d))(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\w-]|\.\d)"#, "[IP]"),
        // IPv6, written out or with "::"; a digit is required, so a "bad::face" symbol stays.
        (#"(?<![\w:.])(?=[0-9A-Fa-f:]*\d)(?:(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,6}:(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4}){0,5})?)(?![\w:])"#, "[IP]"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func maskPlaces(_ text: String) -> String {
        places.reduce(text) { t, s in s.0.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: s.1) }
    }

    /// Colour and cursor codes (CSI) and operating-system commands (OSC: hidden hyperlinks, window titles, IDEEN-11 212).
    private static let ansi = try! NSRegularExpression(pattern: #"\u001B\[[0-9;?]*[ -/]*[@-~]|\u001B\][^\u0007\u001B]*(?:\u0007|\u001B\\)?"#)
    /// Colour codes out, and a line of minified code cut to something a reader (or Claude) can use.
    static func clean(_ line: String, max: Int = 400) -> String {
        let l = ansi.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "")
        return l.count > max ? String(l.prefix(max)) + " …" : l
    }

    /// The text offered for "Remember as pattern": at most 200 characters, no " …", and cut before
    /// a masked key ("[HIDDEN]", "[GITHUB TOKEN]" ...) which no log contains.
    static func suggestion(_ line: String) -> String {
        var l = maskSecrets(line.trimmingCharacters(in: .whitespaces))
        if let r = l.range(of: #"\[[A-Z][A-Z ]*\]"#, options: .regularExpression) { l = String(l[..<r.lowerBound]) }
        return String(l.prefix(200)).trimmingCharacters(in: .whitespaces)
    }

    /// Whether the text stands in the log (colour codes ignored, case ignored, as the patterns match).
    static func occurs(_ needle: String, in log: String) -> Bool {
        let n = needle.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return true }
        return log.components(separatedBy: "\n").contains { clean($0, max: .max).range(of: n, options: .caseInsensitive) != nil }
    }

    /// A Markdown fence longer than any run of backticks in the text, so the log cannot close it.
    static func fence(for text: String) -> String {
        var longest = 0, run = 0
        for ch in text { if ch == "`" { run += 1; longest = Swift.max(longest, run) } else { run = 0 } }
        return String(repeating: "`", count: Swift.max(3, longest + 1))
    }

    /// The files changed since the last green deploy as a fenced list; "" without any.
    static func filesBlock(_ files: [String], limit: Int = 50) -> String {
        guard !files.isEmpty else { return "" }
        var list = files.prefix(limit).map { maskPlaces(clean(maskSecrets($0))) }.joined(separator: "\n")
        if files.count > limit { list += "\n… +\(files.count - limit)" }
        let f = fence(for: list)
        return "\(f)\n\(list)\n\(f)"
    }

    /// A ready prompt: what failed, where, and the log's tail around the first error. Secrets masked.
    /// `files`: what changed since the last green deploy (`SinceGreen.files`, read before the call).
    static func claudePrompt(name: String, repo: String?, ref: String?, sha: String?, message: String?, log: String,
                             files: [String] = []) -> String {
        // Mask first, cut after: a slice that starts inside a private key block would leave the key unmasked.
        let lines = maskSecrets(log).components(separatedBy: "\n").map { clean($0) }
        let from = Swift.max(0, (firstErrorLine(lines) ?? Swift.max(0, lines.count - 40)) - 10)
        let excerpt = maskPlaces(maskSecrets(lines[from..<Swift.min(lines.count, from + 80)].joined(separator: "\n")))
        var head = "The deploy of \"\(name)\" failed."
        if let repo { head += " Repo: \(repo)" + (ref.map { " (\($0))" } ?? "") + "." }
        if let sha { head += " Commit: \(sha)." }
        if let message, !message.isEmpty { head += " Status: \(maskPlaces(maskSecrets(message)))." }
        let f = fence(for: excerpt)
        let block = "\(f)\n\(excerpt)\n\(f)"
        let changed = filesBlock(files)
        // Settings → Claude: a prompt of the person's own (FEA-028); the log is always masked.
        if let t = UserDefaults.standard.string(forKey: promptTemplateKey), !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fill(t, ["name": name, "repo": repo ?? "", "ref": ref ?? "", "sha": sha ?? "",
                            "status": message.map { maskPlaces(maskSecrets($0)) } ?? "", "log": block, "files": changed])
        }
        if !changed.isEmpty { head += "\n\nFiles changed since the last green deploy:\n" + changed }
        return head + "\n\nBuild log (excerpt around the first error):\n" + block + "\n\nFind the cause and propose a fix."
    }
    static let promptTemplateKey = "claudePromptTemplate"
    /// "{name}", "{repo}", "{ref}", "{sha}", "{status}", "{log}", "{files}" replaced in one pass, so a value
    /// that holds "{log}" stays as it is. A placeholder it does not know stays too.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\{(name|repo|ref|sha|status|log|files)\}"#) else { return template }
        let ns = template as NSString
        var out = "", last = 0
        for m in re.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += values[ns.substring(with: m.range(at: 1))] ?? ""
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}

extension LogTools {
    /// What is about to go live, as Markdown for a release mail or a chat message: features, fixes,
    /// the rest, and bot commits last. A "feat:"/"fix(x):" prefix decides the group and is dropped.
    static func releaseNotes(name: String, commits: [Details.Commit], prMark: String = "#") -> String {
        let human = commits.filter { !($0.bot ?? false) }, bots = commits.filter { $0.bot ?? false }
        func split(_ msg: String) -> (kind: String?, text: String) {
            guard let m = conventional.firstMatch(in: msg, range: NSRange(msg.startIndex..., in: msg)),
                  let k = Range(m.range(at: 1), in: msg), let rest = Range(m.range(at: 2), in: msg) else { return (nil, msg) }
            return (msg[k].lowercased(), String(msg[rest]))
        }
        /// "#3", as a link to the pull request where the commit's own address tells the GitHub repo.
        func pr(_ c: Details.Commit, _ n: Int) -> String {
            guard let url = c.url, url.hasPrefix("https://github.com/"), let cut = url.range(of: "/commit/") else { return "\(prMark)\(n)" }
            return "[\(prMark)\(n)](\(url[..<cut.lowerBound])/pull/\(n))"
        }
        func line(_ c: Details.Commit, _ text: String) -> String {
            "- \(text)" + (c.pr.map { " (\(pr(c, $0)))" } ?? "") + (c.author.map { " – \($0)" } ?? "")
        }
        func breaking(_ msg: String) -> Bool {
            msg.contains("BREAKING CHANGE") || msg.range(of: #"^[A-Za-z]+(\([^)]*\))?!:"#, options: .regularExpression) != nil
        }
        let parsed = human.map { ($0, split($0.msg)) }
        // Without any prefix the list stays as it was: one plain list.
        guard parsed.contains(where: { $0.1.kind != nil }) else {
            var out = "## \(name)\n" + human.map { line($0, $0.msg) }.joined(separator: "\n")
            if !bots.isEmpty { out += "\n\n" + L("Dependency updates", "Abhängigkeits-Updates") + ":\n" + bots.map { line($0, $0.msg) }.joined(separator: "\n") }
            return out
        }
        var out = "## \(name)"
        func section(_ title: String, _ these: [(Details.Commit, (kind: String?, text: String))]) {
            if !these.isEmpty { out += "\n\n### \(title)\n" + these.map { line($0.0, $0.1.kind == nil ? $0.0.msg : $0.1.text) }.joined(separator: "\n") }
        }
        section(L("Breaking changes", "Inkompatible Änderungen"), parsed.filter { breaking($0.0.msg) })
        let others = parsed.filter { !breaking($0.0.msg) }
        let groups: [(String, [String])] = [(L("Features", "Neue Funktionen"), ["feat"]), (L("Fixes", "Fehlerbehebungen"), ["fix"]),
                                            (L("Performance", "Leistung"), ["perf"]), (L("Documentation", "Dokumentation"), ["docs"]),
                                            (L("Maintenance", "Wartung"), ["chore", "build", "ci", "style"])]
        for (title, kinds) in groups { section(title, others.filter { kinds.contains($0.1.kind ?? "") }) }
        let named = Set(groups.flatMap { $0.1 })
        section(L("Other", "Sonstiges"), others.filter { !named.contains($0.1.kind ?? "") })
        if !bots.isEmpty { out += "\n\n### " + L("Dependency updates", "Abhängigkeits-Updates") + "\n" + bots.map { line($0, $0.msg) }.joined(separator: "\n") }
        let authors = Set(human.compactMap(\.author)).sorted()
        if !authors.isEmpty { out += "\n\n" + L("Thanks to ", "Danke an ") + authors.joined(separator: ", ") }
        return out
    }
    private static let conventional = try! NSRegularExpression(pattern: #"^([A-Za-z]+)(?:\([^)]*\))?!?:\s*(.+)$"#)
}

/// Demo mode: names, repos and domains are replaced by stable stand-ins, so a screenshot or a
/// screen recording can be shared without showing real projects (the repo is public).
enum Demo {
    static var on: Bool { flag.value }
    private static let flag = Flag()
    /// "demoMode", read once and kept current by KVO: `mask` runs several times in every row's body.
    /// KVO calls back at once on the thread that writes, and also for a change from outside the app.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var cached = false
        private var watch: NSKeyValueObservation?
        init() {
            watch = UserDefaults.standard.observe(\.demoMode, options: [.initial, .new]) { [weak self] d, _ in
                self?.set(d.bool(forKey: "demoMode"))
            }
        }
        private func set(_ v: Bool) {
            lock.lock(); cached = v; lock.unlock()
            // Explanations of real logs do not stay in memory once names are to be hidden.
            if v { ClaudeAI.forgetAnswers() }
        }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return cached }
    }
    private static let words = ["Atlas", "Birch", "Cedar", "Delta", "Ember", "Fjord", "Garnet", "Harbor", "Iris", "Juno",
                                "Kite", "Lumen", "Maple", "Nova", "Onyx", "Pixel", "Quartz", "River", "Sage", "Tundra",
                                "Umber", "Vale", "Willow", "Xenon", "Yarrow", "Zephyr", "Alder", "Basalt", "Comet", "Dune",
                                "Elm", "Flint", "Glacier", "Heron", "Indigo", "Jade", "Kelp", "Lark", "Mesa", "Nimbus"]
    /// The same input always gives the same stand-in.
    static func mask(_ s: String) -> String {
        guard on, !s.isEmpty else { return s }
        return standIn(s)
    }

    /// The stand-in itself, whether demo mode is on or not (for helpers that take `demo:`).
    static func standIn(_ s: String) -> String {
        guard !s.isEmpty else { return s }
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        // 40 words × 900 numbers: two of 40 projects share a stand-in in about 2 % of cases (was 35 %).
        return "\(words[Int(h % UInt64(words.count))])-\(Int((h / UInt64(words.count)) % 900) + 100)"
    }
}

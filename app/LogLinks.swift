// Deploy Center — File paths in a build log ("src/app/page.tsx:42") as links to that line at the built commit.

import AppKit

enum LogLinks {
    /// The repo's files at a commit; nil without a repo or a commit.
    static func base(repo: String?, sha: String?) -> URL? {
        guard let repo, let sha, !sha.isEmpty, sha.allSatisfy(\.isHexDigit) else { return nil }
        return URL(string: GitHost.web(repo) + (GitHost(repo: repo) == .github ? "/blob/" : "/-/blob/") + sha + "/")
    }

    /// Where the build machines check the repo out.
    private static let roots = ["/vercel/path0/", "/opt/render/project/src/", "./"]
    private static let pattern = try? NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_@./\[\]()-])((?:\./|/vercel/path0/|/opt/render/project/src/)?(?:[A-Za-z0-9_@.\[\]()-]+/)+[A-Za-z0-9_@.\[\]()-]+\.[A-Za-z][A-Za-z0-9]{0,5})(?::|\()(\d{1,6})"#)

    /// The paths in one line with their line numbers. A path inside a web address or a dependency is none. Pure.
    static func find(_ line: String) -> [(range: NSRange, path: String, line: Int)] {
        let ns = line as NSString
        return (pattern?.matches(in: line, range: NSRange(location: 0, length: ns.length)) ?? []).compactMap { m in
            var path = ns.substring(with: m.range(at: 1))
            for r in roots where path.hasPrefix(r) { path.removeFirst(r.count) }
            guard !path.hasPrefix("/"), !path.contains("node_modules/"), !path.split(separator: "/").contains(".."),
                  let n = Int(ns.substring(with: m.range(at: 2))) else { return nil }
            return (m.range, path, n)
        }
    }

    static func url(base: URL, path: String, line: Int) -> URL? {
        guard let p = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: base.absoluteString + p + "#L\(line)")
    }

    static func mark(_ text: NSMutableAttributedString, base: URL) {
        for hit in find(text.string) {
            if let u = url(base: base, path: hit.path, line: hit.line) { text.addAttribute(.link, value: u, range: hit.range) }
        }
    }
}

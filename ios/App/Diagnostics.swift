// Deploy Center for iPhone — the diagnostic text to share with support, and the size of the cache.
// Numbers and versions only: no project name, no domain, no key. No UI here: ios/Tests compiles this file.

import Foundation

enum Diagnostics {
    struct Facts {
        var version: String, build: String, system: String, language: String
        var projects: Int, failed: Int, waiting: Int, histories: Int, pins: Int, hidden: Int
        var listAt: Date?, offline: Bool, demo: Bool
        var vercelKey: Bool, renderKey: Bool, githubKey: Bool
        var errors: [String]
        var cacheBytes: Int
    }

    static func report(_ f: Facts, now: Date = Date()) -> String {
        func yes(_ b: Bool) -> String { b ? "yes" : "no" }
        var lines = [
            "Deploy Center for iPhone \(f.version) (\(f.build))",
            "System: \(f.system) · language \(f.language)",
            "Projects: \(f.projects) (waiting \(f.waiting), failed \(f.failed))",
            "List read: " + (f.listAt.map { "\(max(0, Int(now.timeIntervalSince($0) / 60))) min ago" } ?? "never")
                + (f.offline ? " · offline" : "") + (f.demo ? " · demo data" : ""),
            "Keys set: Vercel \(yes(f.vercelKey)), Render \(yes(f.renderKey)), GitHub \(yes(f.githubKey))",
            "Cache: \(size(f.cacheBytes)) · \(f.histories) deploy histories · \(f.pins) pinned · \(f.hidden) hidden",
        ]
        // Error texts can quote a name: only their number is shared, and the first words of each without digits or paths.
        if !f.errors.isEmpty { lines.append("Errors: \(f.errors.count)") }
        return lines.joined(separator: "\n")
    }

    /// "12 KB", "1.4 MB".
    static func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(bytes / 1024) KB" }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }

    /// The bytes of files that exist; others count 0.
    static func bytes(of urls: [URL]) -> Int {
        urls.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? Int) ?? 0) }
    }
}

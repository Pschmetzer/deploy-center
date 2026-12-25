// Deploy Center — three small figures that make "which build", "how slow" and "how much of GitHub" concrete.

import Foundation

enum BuildStamp {
    /// "build 1a2b3c4, Apple Swift version 6.2 …" from what build.sh wrote into Info.plist; empty without either.
    static func line(commit: String?, compiler: String?) -> String {
        [commit.flatMap { $0.isEmpty ? nil : "build \($0)" }, compiler.flatMap { $0.isEmpty ? nil : $0 }]
            .compactMap { $0 }.joined(separator: ", ")
    }
    static var current: String {
        line(commit: Bundle.main.object(forInfoDictionaryKey: "DCCommit") as? String,
             compiler: Bundle.main.object(forInfoDictionaryKey: "DCCompiler") as? String)
    }
}

enum CommandTiming {
    /// The log line for the reads a reload waits on (`changed`, `<platform> json`); nil for every other command.
    static func line(_ args: [String], seconds: TimeInterval) -> String? {
        guard args.first == "changed" || (args.count > 1 && args[1] == "json") else { return nil }
        return "deploys \(args.prefix(2).joined(separator: " ")): \(String(format: "%.1f", seconds)) s"
    }
}

@MainActor
enum GitHubUse {
    private static var last: (remaining: Int, reset: Double)?
    /// Requests spent between the last two readings; nil for the first one.
    private(set) static var sinceReload: Int?
    static func note(remaining: Int, limit: Int, reset: Double) {
        sinceReload = used(before: last, remaining: remaining, limit: limit, reset: reset)
        last = (remaining, reset)
    }
    /// A new hour (another reset time) starts from the full limit again. Pure.
    nonisolated static func used(before: (remaining: Int, reset: Double)?, remaining: Int, limit: Int, reset: Double) -> Int? {
        guard let before else { return nil }
        return max(0, (before.reset == reset ? before.remaining : limit) - remaining)
    }
}

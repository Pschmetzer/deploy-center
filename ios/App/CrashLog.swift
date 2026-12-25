// Deploy Center for iPhone — the crash and hang reports iOS hands the app (MetricKit), kept on this iPhone for
// "Share reports" in Settings. No server and no third-party code. Only the fields named here are kept: what kind of
// stop it was, the versions and the stack of the thread that stopped; never free text (an exception's reason can
// name anything). Foundation only: ios/Tests runs it; CrashReports.swift subscribes.

import Foundation

enum CrashLog {
    struct Report: Codable, Equatable { var at: Date; var lines: [String] }

    static let limit = 10, keepDays = 30, frames = 20
    nonisolated(unsafe) static var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("crash-reports.json")
    private static let lock = NSLock()

    private static let kinds = [("crashDiagnostics", "crash"), ("hangDiagnostics", "hang"),
                                ("cpuExceptionDiagnostics", "cpu limit"), ("diskWriteExceptionDiagnostics", "disk writes")]
    private static let fields = ["appVersion", "appBuildVersion", "osVersion", "deviceType", "exceptionType",
                                 "exceptionCode", "signal", "hangDuration", "totalCPUTime", "writesCaused"]

    /// One text block per diagnostic of an `MXDiagnosticPayload.jsonRepresentation()`. Anything else gives nothing.
    static func blocks(fromDiagnostics json: Data) -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return [] }
        return kinds.flatMap { key, name in
            (root[key] as? [[String: Any]] ?? []).map { d in
                let meta = d["diagnosticMetaData"] as? [String: Any] ?? [:]
                let facts = fields.compactMap { f in meta[f].map { "\(f): \($0)" } }
                return ([name] + facts + stack(d["callStackTree"] as? [String: Any])).joined(separator: "\n")
            }
        }
    }

    /// "  <binary> +<offset>" from the thread that stopped (else the first one), at most `frames` deep.
    private static func stack(_ tree: [String: Any]?) -> [String] {
        let stacks = tree?["callStacks"] as? [[String: Any]] ?? []
        let one = stacks.first { $0["threadAttributed"] as? Bool == true } ?? stacks.first
        var next = (one?["callStackRootFrames"] as? [[String: Any]])?.first
        var out: [String] = []
        while let f = next, out.count < frames {
            out.append("  \(f["binaryName"] as? String ?? "?") +\((f["offsetIntoBinaryTextSegment"] as? NSNumber)?.int64Value ?? 0)")
            next = (f["subFrames"] as? [[String: Any]])?.first
        }
        return out
    }

    /// The saved reports, newest first; those older than `keepDays` are left out.
    static func load(now: Date = Date()) -> [Report] {
        lock.lock(); defer { lock.unlock() }
        return read(now: now)
    }

    private static func read(now: Date) -> [Report] {
        let all = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Report].self, from: $0) } ?? []
        return all.filter { now.timeIntervalSince($0.at) < Double(keepDays) * 86_400 }
    }

    static func add(_ blocks: [String], at: Date, now: Date = Date()) {
        guard !blocks.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let all = (read(now: now) + [Report(at: at, lines: blocks)]).sorted { $0.at > $1.at }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(Array(all.prefix(limit))) else { return }
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: [.atomic])
        #endif
        var u = url, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }

    static func clear() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url)
    }

    /// The text to share or copy.
    static func text(_ reports: [Report]) -> String {
        reports.map { ([$0.at.formatted(.iso8601)] + $0.lines).joined(separator: "\n") }.joined(separator: "\n\n")
    }
}

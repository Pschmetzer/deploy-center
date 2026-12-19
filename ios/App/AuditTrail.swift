// Deploy Center for iPhone — Where this iPhone keeps its audit log (AuditLog.swift writes the lines): one file in the app's
// Application Support folder, the last 5,000 lines. Foundation only. Lines are masked by AuditLog; nothing here sends them.

import Foundation

enum AuditTrail {
    static let keep = 5000
    static var url: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("audit.jsonl")
    }
    static let lock = NSLock()

    static func read(_ file: URL? = url) -> String { file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }

    /// Adds one entry (masked by AuditLog; a detail it cannot mask is not stored). False when nothing was written.
    @discardableResult
    static func record(_ e: AuditLog.Entry, to file: URL? = url) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let file, let t = AuditLog.appending(e, to: read(file)) else { return false }
        do {
            try AuditLog.trimmed(t, keep: keep).write(to: file, atomically: true, encoding: .utf8)
            // On this device only, as the rest of the app's data: an export is how it leaves.
            var f = file, rv = URLResourceValues(); rv.isExcludedFromBackup = true; try? f.setResourceValues(rv)
            #if os(iOS)
            try? (file as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)
            #endif
            return true
        } catch { return false }
    }
}

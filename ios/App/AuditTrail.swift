// Deploy Center for iPhone — Where this iPhone keeps its audit log (AuditLog.swift writes the lines): in the app's own
// Application Support folder (not the shared app group: widgets do not need it, IDEEN-74 322), one file per month and
// a new part past 5 MB (AuditRotation, 258–260). The chain goes on across files. Files past the retention period go
// whole (the person's choice of 90 or 365 days, never shorter than the managed configuration's; neither set: none). The older single file `audit.jsonl`
// stays the first part, capped at 5,000 lines as before. Foundation only. Lines are masked by AuditLog; nothing here
// sends them.

import Foundation

enum AuditTrail {
    static let keep = 5000
    static var dir: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }
    static let lock = NSLock()

    /// The log's files in their order.
    static func files(in dir: URL?) -> [URL] {
        guard let dir, let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return AuditRotation.ordered(names).map { dir.appendingPathComponent($0) }
    }

    static func texts(in dir: URL?) -> [(name: String, text: String)] {
        files(in: dir).map { ($0.lastPathComponent, (try? String(contentsOf: $0, encoding: .utf8)) ?? "") }
    }

    /// The whole log as one text, oldest file first (what AuditLog.verify, csv and the exports read).
    static func read(_ dir: URL? = dir) -> String { AuditRotation.joined(texts(in: dir)) }

    /// Whether a line could be written now: the newest file reads, and its size fits beside it once more (record
    /// writes the whole file anew). The deploy gate asks before a change (device.audit).
    static func writable(in dir: URL? = dir) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let dir else { return false }
        var size = 0
        if let last = files(in: dir).last {
            guard let text = try? String(contentsOf: last, encoding: .utf8) else { return false }
            size = text.utf8.count
        }
        let probe = dir.appendingPathComponent("audit.probe")
        defer { try? FileManager.default.removeItem(at: probe) }
        return write(String(repeating: " ", count: size + 1024), to: probe)
    }

    /// Adds one entry (masked by AuditLog; a detail it cannot mask is not stored). False when nothing was written.
    /// A line without a login names the device as the actor (283); the phone's offset from UTC goes along (280).
    @discardableResult
    static func record(_ e: AuditLog.Entry, in dir: URL? = dir, zone: TimeZone = .current,
                       keepDays: Int? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let dir else { return false }
        var e = e
        if e.by.isEmpty { e.by = AuditLog.actor(login: nil) }
        if e.utcOffset == nil { e.utcOffset = zone.secondsFromGMT(for: e.at) }
        let all = texts(in: dir)
        guard let line = AuditLog.line(e, prevLine: AuditRotation.prevLine(all)) else { return false }
        var sizes: [String: Int] = [:]
        for t in all { sizes[t.name] = t.text.utf8.count }
        let name = AuditRotation.target(sizes: sizes, at: e.at, adding: line.utf8.count + 1)
        var text = ""
        if sizes[name] != nil {
            // A file that cannot be read is not written over: its lines would be lost.
            guard let old = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) else { return false }
            text = old
        }
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += line + "\n"
        if name == AuditRotation.legacyName { text = AuditLog.trimmed(text, keep: keep) }
        guard write(text, to: dir.appendingPathComponent(name)) else { return false }
        let days = keepDays ?? AuditRotation.keepDays(user: UserDefaults.standard.object(forKey: AuditRotation.daysKey) as? Int,
                                                      managed: ManagedConfig.current)
        for old in AuditRotation.expired(Array(sizes.keys) + [name], keepDays: days, now: e.at) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(old))
        }
        return true
    }

    private static func write(_ text: String, to file: URL) -> Bool {
        do {
            let data = Data(text.utf8)
            #if os(iOS)
            // Protected from the first write on, as the rest of the app's files (not only set afterwards).
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: file, options: .atomic)
            #endif
            // On this device only, as the rest of the app's data: an export is how it leaves.
            var f = file, rv = URLResourceValues(); rv.isExcludedFromBackup = true; try? f.setResourceValues(rv)
            return true
        } catch { return false }
    }

    /// Clears the log, unless the managed configuration locks it (270). False when it was not cleared.
    @discardableResult
    static func clear(in dir: URL? = dir, managed: ManagedConfig = .current) -> Bool {
        guard AuditRotation.mayClear(managed) else { return false }
        lock.lock(); defer { lock.unlock() }
        for f in files(in: dir) { try? FileManager.default.removeItem(at: f) }
        return true
    }
}

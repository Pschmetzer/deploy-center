// Deploy Center — The journal: every deploy that ended, kept on this Mac, for the history and a CSV.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct JournalEntry: Codable, Identifiable {
    /// Stable across loads, so a list does not redraw every row when it is read again.
    /// The deploy id (or commit) is part of it: two entries of one project in the same second differ.
    var id: String { "\(at.timeIntervalSince1970)|\(platform)|\(name)|\(result)|\(deployId ?? "")|\(sha ?? "")|\(Journal.safeInt(seconds ?? -1, floor: -1))|\(detail ?? "")" }
    let at: Date
    let platform: String
    let name: String
    let result: String        // see Kind: live, preview, rollback, forced, failed, skipped, cancelled (other: older apps)
    let seconds: Double?
    let detail: String?
    /// The person's own comment, added later in the history (FEA-048). The script leaves it alone.
    var note: String? = nil
    /// Who did it, as the script wrote it (a teammate's name or this Mac's user). Kept when entries are rewritten.
    var by: String? = nil
    /// The commit and the platform's deploy id the entry is about, when the app knew them. Older
    /// entries have neither; the history keeps working without them.
    var sha: String? = nil
    var deployId: String? = nil
    /// The pull requests the deploy took live, and the repo and live commit they were counted from (Shipped.swift).
    var prs: [ShippedPR]? = nil
    var repo: String? = nil
    var fromSha: String? = nil
    /// Where the start came from (`DEPLOYS_SOURCE`: mcp, vscode, raycast, action …); older entries have none.
    var source: String? = nil
    /// What in the app started it (`DeployTrigger`: click, menubar, palette, shortcut); nil for the script's own
    /// entries, which say it in `source`, and for older ones.
    var trigger: String? = nil
    /// Started by Claude through the MCP server (source "mcp").
    var fromClaude: Bool { source == "mcp" }
    /// Vercel, however the platform was written (older entries kept "Vercel", the script writes "vercel").
    var isVercel: Bool { platform.lowercased() == "vercel" }
    /// Written by the script for its own work (a disk cleared, a session archived): "live" there is no deploy.
    var isHousekeeping: Bool { ["cli", "claude", "disk"].contains(platform) }
    init(at: Date = Date(), platform: String, name: String, result: String, seconds: Double?, detail: String?,
         sha: String? = nil, deployId: String? = nil) {
        self.at = at; self.platform = platform; self.name = name; self.result = result; self.seconds = seconds; self.detail = detail
        self.sha = sha; self.deployId = deployId
    }
}

enum Journal {
    /// In Application Support: macOS may empty the Caches folder at any time.
    static var dir: URL { AppDirs.support }
    static var url: URL { dir.appendingPathComponent("journal.jsonl") }
    private static var oldURL: URL { Store.cacheDir.appendingPathComponent("journal.jsonl") }
    static let maxEntries = 500
    /// Lines in the file, counted once; trimmed only past a margin, so an entry does not
    /// read and decode the whole file.
    private static var lines: Int?
    /// The file's modification time when `lines` was last known: another writer (the script) changed it otherwise.
    private static var linesStamp: Date?
    /// The file's size at that moment: after another writer only what was appended since is counted.
    private static var linesSize: UInt64 = 0
    static func fileStamp() -> Date? { stamp() }
    private static func stamp() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
    private static let lock = NSLock()

    /// The journal of older versions, moved once out of the Caches folder.
    static func migrate() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: oldURL.path), !fm.fileExists(atPath: url.path) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.moveItem(at: oldURL, to: url)
    }

    /// Posted after an entry was written, so an open history shows it.
    static let didAppend = Notification.Name("JournalDidAppend")

    /// Called on the main thread when a deploy ends; the file work (and the trim, which reads it
    /// all) runs on a queue of its own.
    private static let writer = DispatchQueue(label: "app.deploycenter.journal", qos: .utility)
    static func append(_ e: JournalEntry) {
        writer.async { appendNow(masked(e)) }
    }
    /// An error text may carry a token or a URL with a password: never written as it is.
    static func masked(_ e: JournalEntry) -> JournalEntry {
        let m = e.detail.map(LogTools.maskSecrets), note = e.note.map(LogTools.maskSecrets)
        guard m != e.detail || note != e.note else { return e }
        var out = JournalEntry(at: e.at, platform: e.platform, name: e.name, result: e.result, seconds: e.seconds, detail: m, sha: e.sha, deployId: e.deployId)
        out.note = note; out.prs = e.prs; out.repo = e.repo; out.fromSha = e.fromSha
        out.by = e.by; out.source = e.source; out.trigger = e.trigger
        return out
    }
    /// Waits for entries still being written (tests, and before reading right after a write).
    static func flush() { writer.sync {} }

    /// "<journal>.lock", a folder, as the script takes it (deploys journal_add): waited for two
    /// seconds at most, and a stale lock never costs a line.
    static func withFileLock<T>(_ body: () -> T) -> T { withFileLock { _ in body() } }

    /// Same lock; `body` is told whether it holds it. Without it (a stale lock) the caller decides:
    /// the appender parks its line in the `.pending` file instead of writing into a file a
    /// second writer may be rewriting.
    static func withFileLock<T>(_ body: (_ locked: Bool) -> T) -> T {
        let l = url.path + ".lock"
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A lock left behind (a crash, a killed run) is taken away first, as the script does: otherwise every line
        // would go to `.pending` for good.
        clearStaleLock(l)
        var locked = false
        for _ in 0..<20 {
            if mkdir(l, 0o700) == 0 { locked = true; break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        defer { if locked { rmdir(l) } }
        return body(locked)
    }

    /// After this many seconds a lock counts as left behind (the script's journal_add uses the same).
    static let staleSeconds: TimeInterval = 30

    /// Whether a lock of this age is left behind. The script's file lock names its holder: one that still lives is
    /// slow, not gone, and keeps it up to six times the limit (at least a minute), as in lib/locking.sh.
    static func isStale(age: TimeInterval, holderAlive: Bool?, stale: TimeInterval = staleSeconds) -> Bool {
        guard age >= stale else { return false }
        if holderAlive == true { return age >= max(stale * 6, 60) }
        return true
    }

    /// The pid in a lock file ("12345\n"); nil for a folder, an empty file or other text.
    static func holder(_ text: String?) -> pid_t? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.allSatisfy(\.isNumber) else { return nil }
        return pid_t(t)
    }

    /// Takes a stale lock (a folder of the app's, or the script's pid file) away, and only that one: it is renamed to a
    /// name of its own first (one rename wins), and given back when what was moved is not the lock that was judged.
    static func clearStaleLock(_ path: String, now: Date = Date()) {
        let fm = FileManager.default
        guard let a = try? fm.attributesOfItem(atPath: path), let m = a[.modificationDate] as? Date else { return }
        let isDir = (a[.type] as? FileAttributeType) == .typeDirectory
        let alive: Bool? = isDir ? nil : holder(try? String(contentsOfFile: path, encoding: .utf8)).map { kill($0, 0) == 0 || errno == EPERM }
        guard isStale(age: now.timeIntervalSince(m), holderAlive: alive) else { return }
        let t = path + ".stale.\(getpid()).\(UInt32.random(in: 0...UInt32.max))"
        guard rename(path, t) == 0 else { return }
        let moved = (try? fm.attributesOfItem(atPath: t))?[.modificationDate] as? Date
        if moved == m {
            try? fm.removeItem(atPath: t)
            Log.write("journal: a stale lock was taken away")
        } else if isDir {
            // A new holder's folder: given back (a new one made meanwhile wins).
            _ = mkdir(path, 0o700)
            rmdir(t)
        } else {
            _ = link(t, path)
            unlink(t)
        }
    }

    /// Lines that could not be written because the lock was not free; merged by the next append.
    static var pendingURL: URL { url.appendingPathExtension("pending") }

    private static func appendNow(_ e: JournalEntry) {
        lock.lock(); defer { lock.unlock() }
        withFileLock { (locked: Bool) in
            if locked {
                drainPending()
                appendLocked(e)
            } else {
                parkPending(e)
            }
        }
    }
    private static func parkPending(_ e: JournalEntry) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(e) else { return }
        let line = data + Data("\n".utf8)
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: pendingURL.path) {
                let h = try FileHandle(forWritingTo: pendingURL)
                defer { try? h.close() }
                try h.seekToEnd(); try h.write(contentsOf: line)
            } else {
                guard fm.createFile(atPath: pendingURL.path, contents: line, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            }
            Log.write("journal: lock busy, entry parked")
        } catch { Log.write("journal: could not park an entry (\(error.localizedDescription))") }
    }
    /// Moves the parked lines into the journal (the lock is held); the file goes only after they are in.
    static func drainPending() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pendingURL.path), let text = try? String(contentsOf: pendingURL, encoding: .utf8) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var bad: [Substring] = []
        for l in text.split(separator: "\n") {
            if let e = try? dec.decode(JournalEntry.self, from: Data(l.utf8)) { appendLocked(e) } else { bad.append(l) }
        }
        // A line that cannot be read is not thrown away with the file: it is kept beside it for a look by hand.
        if !bad.isEmpty {
            let badURL = pendingURL.appendingPathExtension("bad")
            let data = Data((bad.joined(separator: "\n") + "\n").utf8)
            if let h = try? FileHandle(forWritingTo: badURL) {
                defer { try? h.close() }
                try? h.seekToEnd(); try? h.write(contentsOf: data)
            } else { fm.createFile(atPath: badURL.path, contents: data, attributes: [.posixPermissions: 0o600]) }
            Log.write("journal: \(bad.count) unreadable parked line(s) kept in \(badURL.lastPathComponent)")
        }
        try? fm.removeItem(at: pendingURL)
    }
    private static func appendLocked(_ e: JournalEntry) {
        migrate()
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(e) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let line = data + Data("\n".utf8)
        // The throwing calls: the old seekToEndOfFile/write raise an Objective-C exception on a full
        // disk, which no catch stops.
        let priorStamp = stamp()
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let h = try FileHandle(forWritingTo: url)
                defer { try? h.close() }
                try h.seekToEnd(); try h.write(contentsOf: line)
            } else {
                // Created with 0600 at once, not chmod-ed after the write.
                guard FileManager.default.createFile(atPath: url.path, contents: line, attributes: [.posixPermissions: 0o600]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
        } catch {
            Log.write("journal: could not write (\(error.localizedDescription))")
            return
        }
        // The count is trusted only while the file is as this app left it; the script appends too.
        let known = lines != nil && linesStamp == priorStamp
        let n: Int
        if known { n = lines! + 1 }
        else if let have = lines, let more = newlines(in: url, from: linesSize) { n = have + more }
        else { n = countLines() }
        lines = n; linesStamp = stamp()
        // Kept small: past 500 lines (and a margin) the oldest move to the archive beside it.
        if n > maxEntries + 50 {
            lines = trim(url, keep: maxEntries) ?? countLines()
            linesStamp = stamp()
        }
        linesSize = size(of: url)
        DispatchQueue.main.async { NotificationCenter.default.post(name: didAppend, object: nil) }
    }


    private static func countLines() -> Int { newlines(in: url, from: 0) ?? 0 }

    private static func size(of file: URL) -> UInt64 {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0
    }

    /// The line ends from byte `offset` on; nil when the file cannot be read or is shorter (rewritten: count it whole).
    static func newlines(in file: URL, from offset: UInt64) -> Int? {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd(), end >= offset, (try? h.seek(toOffset: offset)) != nil,
              let data = try? h.readToEnd() ?? Data() else { return nil }
        return data.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
    }

    /// "journal-archive-2026-11.jsonl" next to the journal: the month the lines were moved, so each
    /// file holds one unbroken stretch and `deploys journal verify` can check it like the journal.
    static func archiveURL(beside file: URL, now: Date) -> URL {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: now)
        let name = String(format: "journal-archive-%04d-%02d.jsonl", c.year ?? 0, c.month ?? 0)
        return file.deletingLastPathComponent().appendingPathComponent(name)
    }

    /// Moves all but the newest `keep` lines into the archive (the file lock is held). Lines move
    /// byte for byte, so the hash chain stays. Nothing leaves the journal before it is in the archive.
    /// Returns the lines left; nil when nothing could be moved (the journal is then left as it is).
    @discardableResult
    static func trim(_ file: URL, keep: Int, now: Date = Date()) -> Int? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        // Bytes, not a String: a line that is no valid UTF-8 moves unchanged too.
        let all = data.split(separator: 10, omittingEmptySubsequences: true)
        guard all.count > keep else { return all.count }
        func joined(_ l: ArraySlice<Data.SubSequence>) -> Data { l.reduce(into: Data()) { $0.append(contentsOf: $1); $0.append(10) } }
        do {
            try appendPrivate(joined(all.dropLast(keep)), to: archiveURL(beside: file, now: now))
            try PrivateFile.write(joined(all.suffix(keep)), to: file)
        } catch {
            Log.write("journal: could not archive (\(error.localizedDescription))")
            return nil
        }
        return keep
    }

    /// Appends to a file only the person can read.
    private static func appendPrivate(_ data: Data, to file: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else {
            guard fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            return
        }
        let h = try FileHandle(forWritingTo: file)
        defer { try? h.close() }
        try h.seekToEnd(); try h.write(contentsOf: data)
        try h.synchronize()
    }

    /// Comments live beside the journal, by entry id: a line changed in the journal itself breaks the hash
    /// chain (`deploys journal verify`). An empty text takes a comment away, also one an older app wrote into the line.
    static var notesURL: URL { dir.appendingPathComponent("journal-notes.json") }

    /// Empty when there is no file yet, nil when it is there but cannot be read.
    private static func notes() -> [String: String]? {
        guard FileManager.default.fileExists(atPath: notesURL.path) else { return [:] }
        return (try? Data(contentsOf: notesURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }

    /// The entries with their comments.
    static func noted(_ list: [JournalEntry], _ notes: [String: String]) -> [JournalEntry] {
        guard !notes.isEmpty else { return list }
        return list.map { e in
            guard let t = notes[e.id] else { return e }
            var out = e; out.note = t.isEmpty ? nil : t
            return out
        }
    }

    /// Sets (or with an empty text removes) the comment of one entry, by its id.
    static func setNote(_ id: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        writer.async {
            // A file that cannot be read is left as it is: writing over it would lose every other comment.
            guard var all = notes() else { Log.write("journal: comment not saved, the comments file cannot be read"); return }
            all[id] = String(LogTools.maskSecrets(t).prefix(500))
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try PrivateFile.write(JSONEncoder().encode(all), to: notesURL)
            } catch { Log.write("journal: comment not saved (\(error.localizedDescription))"); return }
            DispatchQueue.main.async { NotificationCenter.default.post(name: didAppend, object: nil) }
        }
    }

    /// A whole number from seconds out of a journal line: NaN, infinity and huge values never trap `Int(_:)`.
    static func safeInt(_ d: Double, floor: Double = 0) -> Int { d.isFinite ? Int(max(floor, min(d, 1e12))) : Int(floor) }

    /// "2:05" under an hour (minutes:seconds), "2 h 05" from an hour on (IDEEN-11 392).
    static func duration(_ s: Double) -> String {
        let n = safeInt(s)
        return n >= 3600 ? "\(n / 3600) h \(String(format: "%02d", n % 3600 / 60))" : "\(n / 60):\(String(format: "%02d", n % 60))"
    }

    /// Whether the journal has any entry, without reading and decoding it all.
    static func hasEntries() -> Bool {
        migrate()
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        return (size?.intValue ?? 0) > 1
    }

    private static let cacheLock = NSLock()
    private static var loadCache: [Int: (key: String, list: [JournalEntry])] = [:]
    /// Path, time, size and file number of the journal, the parked lines, the comments and the archives.
    private static func filesKey() -> String {
        ([url, pendingURL, notesURL] + archives(beside: url)).map { file -> String in
            let a = try? FileManager.default.attributesOfItem(atPath: file.path)
            let time = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (a?[.size] as? NSNumber)?.int64Value ?? -1
            let node = (a?[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
            return "\(file.path)|\(time)|\(size)|\(node)"
        }.joined(separator: "\n")
    }

    /// Oldest first. Decoded again only when one of the files changed.
    static func load(limit: Int) -> [JournalEntry] {
        migrate()
        // Taken before the read: a line written meanwhile makes the next call read again.
        let key = filesKey()
        cacheLock.lock()
        let hit = loadCache[limit]
        cacheLock.unlock()
        if let hit, hit.key == key { return hit.list }
        let list = read(limit: limit)
        cacheLock.lock()
        // Lists of an older state of the files are of no use any more.
        loadCache = loadCache.filter { $0.value.key == key }
        loadCache[limit] = (key, list)
        cacheLock.unlock()
        return list
    }

    /// A byte that is no UTF-8 (a text cut in the middle of a character) costs that character, not the whole history.
    static func text(of file: URL) -> String? {
        (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Each file's entries in file order, decoded once per change; a line already decoded is not decoded again, so an
    /// append costs its own lines only. Every `limit` is cut from these.
    private static var decoded: [String: (key: String, list: [JournalEntry], byLine: [String: JournalEntry])] = [:]
    private static let decodeLock = NSLock()

    private static func entries(of file: URL) -> [JournalEntry]? {
        let a = try? FileManager.default.attributesOfItem(atPath: file.path)
        let key = "\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\((a?[.size] as? NSNumber)?.int64Value ?? -1)|\((a?[.systemFileNumber] as? NSNumber)?.int64Value ?? 0)"
        // Held while decoding: several callers at once would each decode the same archive.
        decodeLock.lock()
        defer { decodeLock.unlock() }
        let old = decoded[file.path]
        if let old, old.key == key { return old.list }
        guard let t = text(of: file) else { decoded[file.path] = nil; return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var list: [JournalEntry] = [], byLine: [String: JournalEntry] = [:]
        for line in t.split(separator: "\n") {
            let s = String(line)
            if let e = old?.byLine[s] ?? (try? dec.decode(JournalEntry.self, from: Data(s.utf8))) { list.append(e); byLine[s] = e }
        }
        decoded[file.path] = (key, list, byLine)
        return list
    }

    private static func read(limit: Int) -> [JournalEntry] {
        guard let journal = entries(of: url) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var all = Array(journal.suffix(max(0, limit)))
        // Lines parked while the lock was busy show up at once, before the next append merges them.
        if let p = Self.text(of: pendingURL) {
            all += p.split(separator: "\n").compactMap { try? dec.decode(JournalEntry.self, from: Data($0.utf8)) }
            all.sort { $0.at < $1.at }
        }
        // Older lines live in the monthly archives: read only when more is asked for than the journal holds.
        if all.count < limit {
            // A crash between the two writes of a trim leaves a line in both: taken once.
            var seen = Set(all.map(\.id))
            var older: [JournalEntry] = []
            // Newest month first, and no further back than asked for.
            for file in archives(beside: url).reversed() {
                if all.count + older.count >= limit { break }
                // An old archive does not change: decoded once, then cut from the end.
                for e in (entries(of: file) ?? []).reversed() {
                    if all.count + older.count >= limit { break }
                    if seen.insert(e.id).inserted { older.append(e) }
                }
            }
            if !older.isEmpty { all = (older.reversed() + all).sorted { $0.at < $1.at } }
        }
        return noted(limit == .max ? all : Array(all.suffix(limit)), notes() ?? [:])
    }

    /// The monthly archives beside the journal, oldest first.
    static func archives(beside file: URL) -> [URL] {
        let dir = file.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasPrefix("journal-archive-") && $0.hasSuffix(".jsonl") }.sorted().map { dir.appendingPathComponent($0) }
    }

    /// `perBuild`: an average Vercel build's price by project (Costs); a build that ran (live,
    /// failed, forced, preview, rollback) gets it in the last column as an estimate (FEA-014).
    /// `mask` stands in for project names (demo mode), `scrub` for names inside texts; a token in a
    /// detail or a comment never leaves (IDEEN-11 203, 224).
    /// `semicolon`: for a spreadsheet whose decimal separator is a comma (German Excel).
    static func csv(_ list: [JournalEntry], perBuild: ((String) -> Double?)? = nil,
                    mask: (String) -> String = { $0 }, scrub: (String) -> String = { $0 }, semicolon: Bool = false) -> String {
        let sep = semicolon ? ";" : ","
        // Quoted, and a cell that a spreadsheet would read as a formula starts with ' instead.
        func q(_ s: String) -> String {
            // By the first code point: "\r\n" and "=" with a combining mark are one Character and would slip through.
            let safe = s.unicodeScalars.first.map { "=+-@\t\r".unicodeScalars.contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func usd(_ e: JournalEntry) -> String {
            guard e.isVercel, ["live", "failed", "forced", "preview", "rollback"].contains(e.result),
                  let p = perBuild?(e.name) else { return "" }
            let n = String(format: "%.2f", p)
            return semicolon ? n.replacingOccurrences(of: ".", with: ",") : n
        }
        let head = ["time", "platform", "project", "result", "seconds", "detail", "note", "sha", "deploy_id", "source", "trigger", "usd_estimate"]
        return ([head.joined(separator: sep)] + list.map { e -> String in
            let cells: [String] = [e.at.formatted(.iso8601), e.platform, q(mask(e.name)), e.result, e.seconds.map { String(safeInt($0)) } ?? "",
                                   q(scrub(LogTools.maskSecrets(e.detail ?? ""))), q(scrub(LogTools.maskSecrets(e.note ?? ""))),
                                   e.sha.map(q) ?? "", e.deployId.map(q) ?? "", e.source.map(q) ?? "", e.trigger.map(q) ?? "", usd(e)]
            return cells.joined(separator: sep)
        }).joined(separator: "\n")
    }

    /// Of the last `window` ended deploys of a project: how many failed. A frontend and a backend
    /// of the same name are two projects.
    static func failures(of name: String, platform: String? = nil, in list: [JournalEntry], window: Int = 10) -> (failed: Int, total: Int) {
        let mine = list.filter { $0.name == name && (platform == nil || $0.platform == platform) && ["live", "failed"].contains($0.result) }.suffix(window)
        return (mine.filter { $0.result == "failed" }.count, mine.count)
    }

    /// The newest ended production deploy (live, forced, rollback or failed) of each project, keyed
    /// "platform/name": a failure counts only while nothing went live after it (IDEEN-17 3).
    static func lastEnded(_ list: [JournalEntry]) -> [String: JournalEntry] {
        var out: [String: JournalEntry] = [:]
        for e in list where ["live", "forced", "rollback", "failed"].contains(e.result) {
            let k = "\(e.platform)/\(e.name)"
            if let o = out[k], o.at > e.at { continue }
            out[k] = e
        }
        return out
    }

    /// `lastEnded` of the file, read again only when it changed (the app or the script wrote a line),
    /// and its date looked at no more than every five seconds: every row asks on each redraw.
    private static var endedCache: (checked: Date, stamp: Date?, table: [String: JournalEntry])?
    static func lastEndedNow(now: Date = Date()) -> [String: JournalEntry] {
        if let c = endedCache, now.timeIntervalSince(c.checked) < 5 { return c.table }
        let s = stamp()
        if let c = endedCache, c.stamp == s { endedCache = (now, s, c.table); return c.table }
        let t = lastEnded(load(limit: maxEntries))
        endedCache = (now, s, t)
        return t
    }

    /// The same count for every project at once, keyed "platform/name": one pass instead of one per row.
    static func failureTable(_ list: [JournalEntry], window: Int = 10) -> [String: (failed: Int, total: Int)] {
        var recent: [String: [Bool]] = [:]
        for e in list where ["live", "failed"].contains(e.result) { recent["\(e.platform)/\(e.name)", default: []].append(e.result == "failed") }
        return recent.mapValues { r in let w = r.suffix(window); return (w.filter { $0 }.count, w.count) }
    }

    /// Entries that match a search (project, platform or detail) and a kind; nil kind is all.
    static func filter(_ list: [JournalEntry], text: String, kind: JournalEntry.Kind?,
                       since: Date? = nil, platform: String? = nil, until: Date? = nil, by: String? = nil, fromClaude: Bool = false) -> [JournalEntry] {
        let t = text.trimmingCharacters(in: .whitespaces)
        return list.filter { e in
            (kind == nil || e.kind == kind)
                && (since == nil || e.at >= since!)
                && (platform == nil || e.platform == platform)
                && (until == nil || e.at < until!)
                && (by == nil || e.by == by)
                && (!fromClaude || e.fromClaude)
                && (t.isEmpty || e.name.localizedCaseInsensitiveContains(t) || e.platform.localizedCaseInsensitiveContains(t)
                    || (e.detail?.localizedCaseInsensitiveContains(t) ?? false) || (e.note?.localizedCaseInsensitiveContains(t) ?? false)
                    || (e.sha?.localizedCaseInsensitiveContains(t) ?? false) || (e.deployId?.localizedCaseInsensitiveContains(t) ?? false))
        }
    }

    /// Newest day first, each day's entries newest first.
    static func byDay(_ list: [JournalEntry]) -> [(day: String, entries: [JournalEntry])] {
        let groups = Dictionary(grouping: list) { localDay($0.at) }
        return groups.keys.sorted(by: >).map { k in (k, groups[k]!.sorted { $0.at > $1.at }) }
    }
}

extension JournalEntry {
    /// The result as a known kind; a word from a newer script or app is `.other`.
    enum Kind: String, CaseIterable {
        case live, preview, rollback, forced, failed, skipped, cancelled, other
        var title: String {
            switch self {
            case .live: return L("Live", "Live")
            case .preview: return L("Preview", "Vorschau")
            case .rollback: return L("Rolled back", "Zurückgerollt")
            case .forced: return L("Forced", "Erzwungen")
            case .failed: return L("Failed", "Fehlgeschlagen")
            case .skipped: return L("Skipped", "Übersprungen")
            case .cancelled: return L("Cancelled", "Abgebrochen")
            case .other: return L("Other", "Anderes")
            }
        }
        var symbol: String {
            switch self {
            case .live: return "checkmark.circle.fill"
            case .preview: return "eye.circle.fill"
            case .rollback: return "arrow.uturn.backward.circle.fill"
            case .forced: return "exclamationmark.shield.fill"
            case .failed: return "xmark.octagon.fill"
            case .skipped: return "forward.circle.fill"
            case .cancelled: return "stop.circle.fill"
            case .other: return "circle.fill"
            }
        }
        var color: Color {
            switch self {
            case .live: return Color.successText
            case .preview, .rollback: return .blue
            case .forced: return .orange
            case .failed: return .red
            case .skipped, .cancelled, .other: return .secondary
            }
        }
    }
    var kind: Kind { Kind(rawValue: result) ?? .other }
}

/// What a journal row's menu can do beyond copying. Every action is optional: a closure that is nil
/// leaves its entry out. Deploying and rolling back only ask for the usual confirmation (the store's
/// `pendingAskDeploy` / `pendingRollback`); nothing starts from here.
struct JournalRowActions {
    var redeploy: ((JournalEntry) -> Void)?
    var rollback: ((JournalEntry) -> Void)?
    var url: ((JournalEntry) -> URL?)?
    var diff: ((JournalEntry) -> URL?)?
    /// A `deploycenter://` link that shows the project in the main window or opens its build log.
    var inApp: ((JournalEntry, DeepLink.Kind) -> URL?)?

    /// Why deploy and rollback cannot happen for this entry's project now, nil when they can.
    var blocked: ((JournalEntry) -> String?)?

    /// The same conditions the main window asks before it opens its question (`ListKeys.canDeploy`). Pure.
    @MainActor static func blockedReason(_ i: Item?, observer: Bool) -> String? {
        if observer { return L("observer mode", "Beobachter-Modus") }
        guard let i else { return L("project is not in the list", "Projekt ist nicht in der Liste") }
        if !i.deployable { return L("cannot be deployed from here", "von hier nicht deploybar") }
        return i.state.isActive ? L("a deploy is running", "ein Deploy läuft") : nil
    }

    /// Set once by the app at start; the history picks it up without its callers passing a store.
    @MainActor static var shared = JournalRowActions()

    enum Kind: String, Equatable { case redeploy, rollback, openURL, diff, show, log }
    /// `blocked`: the line shows greyed out, with this reason.
    struct Entry: Equatable { let kind: Kind; let title: String; var blocked: String? = nil }

    /// The entry each project serves now, by entry id: the newest of live, forced and rollback per project,
    /// when that one is a deploy (after a rollback no older line is the current one). Pure.
    static func serving(_ list: [JournalEntry]) -> Set<String> {
        var newest: [String: JournalEntry] = [:]
        for e in list where [.live, .forced, .rollback].contains(e.kind) {
            let k = "\(e.platform.lowercased())/\(e.name)"
            if let o = newest[k], o.at > e.at { continue }
            newest[k] = e
        }
        return Set(newest.values.filter { $0.kind != .rollback }.map(\.id))
    }

    /// The menu lines for an entry, in order. Pure. A rollback always starts from what is live now, so it is
    /// offered on that entry only (`serving`); a deploy not for one that was skipped or cancelled.
    @MainActor func entries(for e: JournalEntry, serving: Set<String>) -> [Entry] {
        var out: [Entry] = []
        let why = blocked?(e)
        let ran: Bool = [.live, .forced, .failed, .preview, .rollback].contains(e.kind)
        if redeploy != nil, ran { out.append(Entry(kind: .redeploy, title: L("Deploy the newest state …", "Neuesten Stand deployen …"), blocked: why)) }
        if rollback != nil, serving.contains(e.id) { out.append(Entry(kind: .rollback, title: L("Roll back to before …", "Auf den Stand davor zurückrollen …"), blocked: why)) }
        if url?(e) != nil { out.append(Entry(kind: .openURL, title: L("Open the site", "Seite öffnen"))) }
        if diff?(e) != nil { out.append(Entry(kind: .diff, title: L("Show the changes on GitHub", "Änderungen auf GitHub zeigen"))) }
        if inApp?(e, .select) != nil { out.append(Entry(kind: .show, title: L("Show in the main window", "Im Hauptfenster zeigen"))) }
        if ran, inApp?(e, .log) != nil { out.append(Entry(kind: .log, title: L("Open the project's build log", "Build-Log des Projekts öffnen"))) }
        return out
    }

    @MainActor func run(_ k: Kind, _ e: JournalEntry) {
        switch k {
        case .redeploy: redeploy?(e)
        case .rollback: rollback?(e)
        case .openURL: if let u = url?(e) { SafeLink.open(u) }
        case .diff: if let u = diff?(e) { SafeLink.open(u) }
        case .show: if let u = inApp?(e, .select) { Notify.follow(u) }
        case .log: if let u = inApp?(e, .log) { Notify.follow(u) }
        }
    }

    /// The standard wiring on the app's store. The project is found by platform and name.
    @MainActor static func make(store: Store) -> JournalRowActions {
        func item(_ e: JournalEntry) -> Item? {
            store.items.values.flatMap { $0 }.first { $0.platform.cli == e.platform.lowercased() && $0.name == e.name }
        }
        var a = JournalRowActions()
        a.redeploy = { e in if let i = item(e), ListKeys.canDeploy(i, observer: store.observer) { store.pendingAskDeploy = i } }
        a.rollback = { e in if let i = item(e), i.deployable { store.pendingRollback = Store.key(i) } }
        a.blocked = { e in blockedReason(item(e), observer: store.observer) }
        a.url = { e in
            guard let i = item(e), let d = i.domain ?? i.link, let u = URL(string: d.contains("://") ? d : "https://" + d), u.scheme == "https" || u.scheme == "http" else { return nil }
            return u
        }
        a.diff = { e in
            guard let sha = e.sha, !sha.isEmpty, sha.allSatisfy(\.isHexDigit), let r = item(e)?.repo, r.split(separator: "/").count >= 2,
                  r.allSatisfy({ $0.isLetter || $0.isNumber || "-_./".contains($0) }) else { return nil }
            return URL(string: GitHost.web(r) + (GitHost(repo: r) == .github ? "/commit/" : "/-/commit/") + sha)
        }
        a.inApp = { e, kind in
            guard let i = item(e) else { return nil }
            var c = URLComponents()
            c.scheme = "deploycenter"; c.host = kind == .log ? "log" : "select"
            c.queryItems = [URLQueryItem(name: "project", value: "\(i.platform.cli):\(i.name)")]
            return c.url
        }
        return a
    }
}

struct JournalView: View {
    /// For "costliest failures" (an average build's price); nil leaves that part out.
    var costs: Costs? = nil
    /// The result filter the sheet opens with; nil: all.
    var initialKind: JournalEntry.Kind? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var stats = false
    /// The week digest (WeekDigest.swift); it and "Figures" replace the list, never both.
    @State private var week = false
    @State private var noteFor: JournalEntry?
    @State private var noteText = ""
    @State private var entries: [JournalEntry] = []
    @State private var failed: [String: (failed: Int, total: Int)] = [:]
    /// How often a project failed with the same cause, by entry id (JournalStats.recurrences).
    @State private var repeats: [String: Int] = [:]
    /// The entries a rollback is offered on (JournalRowActions.serving).
    @State private var serving: Set<String> = []
    @State private var search = ""
    @State private var kind: JournalEntry.Kind?
    /// How many matching rows the list draws. Figures, week, reports and CSV always count every entry.
    @State private var limit = 200
    /// How far back the list reaches: 0 is all of it.
    @State private var days = 0
    @State private var saveError: String?
    @State private var platform: String?
    /// Who deployed (the entry's "by"); nil is everyone.
    @State private var author: String?
    /// Only what Claude started through the MCP server.
    @State private var onlyClaude = false
    /// The own period (days == -1).
    @State private var from = Date().addingTimeInterval(-7 * 86400)
    @State private var to = Date()
    /// Counts the reads, so an older one that finishes late does not replace a newer one.
    @State private var reads = 0
    @State private var reading = true

    private var shown: [JournalEntry] {
        let cal = Calendar.current
        var since = days > 0 ? cal.date(byAdding: .day, value: -days, to: Date()) : nil
        var until: Date? = nil
        if days < 0 {
            since = cal.startOfDay(for: from)
            until = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: to))
        }
        return Journal.filter(entries, text: search, kind: kind, since: since, platform: platform, until: until, by: author, fromClaude: onlyClaude)
    }
    /// Names in the details are scrubbed in demo mode, like everywhere on screen.
    /// Built once per reload, not on every row's redraw (500 rows would build 250 000 items a pass).
    @State private var names: [Item] = []
    private static func makeNames(_ entries: [JournalEntry]) -> [Item] {
        Set(entries.map(\.name)).map { Item(id: $0, name: $0, detail: "", platform: .vercel, deployable: false, auto: false, note: nil, link: nil) }
    }

    /// Names inside detail texts, replaced in demo mode (the list's own rule), for what is copied.
    private func scrub(_ s: String) -> String { Demo.on ? Demo.scrub(s, items: names) : s }

    var body: some View {
        // `shown` filters every entry ever: once per redraw, not at each of the places that ask.
        let list = shown
        return VStack(alignment: .leading, spacing: 0) {
            if let e = saveError {
                Text(L("Not saved: ", "Nicht gespeichert: ") + e).font(.caption).foregroundStyle(Color.warningText).padding(.horizontal, 12)
            }
            HStack {
                Text(L("Deploy history", "Deploy-Verlauf")).font(.headline)
                Spacer()
                Button(L("Copy as CSV", "Als CSV kopieren")) {
                    Pasteboard.copy(Journal.csv(shown, perBuild: costs?.perBuild, mask: Demo.mask, scrub: scrub, semicolon: Locale.current.decimalSeparator == ","))
                }.disabled(list.isEmpty)
                Button(L("Save as CSV …", "Als CSV sichern …")) { save() }.disabled(list.isEmpty)
                // Not in demo mode: the CLI would show this Mac's real log.
                if !Demo.on { AuditImportsButton() }
                Menu(L("Markdown", "Markdown")) {
                    Button(L("Copy the list as a table", "Liste als Tabelle kopieren")) { copy(JournalStats.markdown(shown, mask: Demo.mask, scrub: scrub)) }
                    Button(L("Copy this month's report", "Bericht dieses Monats kopieren")) { copy(JournalStats.monthReport(entries, mask: Demo.mask)) }
                    Button(L("Copy the year in deploys", "Das Jahr in Deploys kopieren")) {
                        copy(Wrapped.markdown(Wrapped.compute(entries, year: Calendar.current.component(.year, from: Date())), mask: Demo.mask))
                    }
                }.fixedSize().disabled(entries.isEmpty)
                Toggle(L("Figures", "Zahlen"), isOn: Binding(get: { stats }, set: { stats = $0; if $0 { week = false } }))
                    .toggleStyle(.button).disabled(entries.isEmpty)
                Toggle(L("Week", "Woche"), isOn: Binding(get: { week }, set: { week = $0; if $0 { stats = false } }))
                    .toggleStyle(.button).disabled(entries.isEmpty)
                    .help(L("The last 7 days at a glance", "Die letzten 7 Tage auf einen Blick"))
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
            HStack {
                TextField(L("Search project or reason", "Projekt oder Grund suchen"), text: $search).textFieldStyle(.roundedBorder)
                Picker(L("Result", "Ergebnis"), selection: $kind) {
                    Text(L("All", "Alle")).tag(JournalEntry.Kind?.none)
                    ForEach(JournalEntry.Kind.allCases, id: \.self) { k in Text(k.title).tag(JournalEntry.Kind?.some(k)) }
                }.fixedSize()
                Picker(L("Period", "Zeitraum"), selection: $days) {
                    Text(L("All time", "Alles")).tag(0)
                    Text(L("7 days", "7 Tage")).tag(7)
                    Text(L("30 days", "30 Tage")).tag(30)
                    Text(L("90 days", "90 Tage")).tag(90)
                    Text(L("From – to", "Von – bis")).tag(-1)
                }.fixedSize()
                Picker(L("Platform", "Plattform"), selection: $platform) {
                    Text(L("All", "Alle")).tag(String?.none)
                    ForEach(Array(Set(entries.map(\.platform))).sorted(), id: \.self) { p in Text(p).tag(String?.some(p)) }
                }.fixedSize()
            }.padding(.horizontal, 12).padding(.bottom, 8)
            // Figures and week count everything: the filters are for the list.
            .disabled((week || stats) && !entries.isEmpty)
            if days < 0 || onlyClaude || entries.contains(where: { $0.fromClaude || !($0.by ?? "").isEmpty }) {
                HStack {
                    if days < 0 {
                        DatePicker(L("From", "Von"), selection: $from, displayedComponents: .date).fixedSize()
                        DatePicker(L("To", "Bis"), selection: $to, displayedComponents: .date).fixedSize()
                    }
                    if entries.contains(where: { !($0.by ?? "").isEmpty }) {
                        Picker(L("By", "Von wem"), selection: $author) {
                            Text(L("Everyone", "Alle")).tag(String?.none)
                            ForEach(Array(Set(entries.compactMap(\.by).filter { !$0.isEmpty })).sorted(), id: \.self) { a in
                                Text(Demo.mask(a)).tag(String?.some(a))
                            }
                        }.fixedSize()
                    }
                    if onlyClaude || entries.contains(where: \.fromClaude) {
                        Toggle(L("Started by Claude", "Von Claude gestartet"), isOn: $onlyClaude).toggleStyle(.checkbox)
                            .help(L("Only deploys and rollbacks Claude started through the MCP server.", "Nur Deploys und Rollbacks, die Claude über den MCP-Server gestartet hat."))
                    }
                    Spacer()
                }.padding(.horizontal, 12).padding(.bottom, 8)
                    .disabled((week || stats) && !entries.isEmpty)
            }
            Divider()
            if week && !entries.isEmpty {
                WeekDigestView(entries: entries, scrub: scrub)
            } else if stats && !entries.isEmpty {
                JournalStatsView(entries: entries, costs: costs)
            } else if entries.isEmpty && reading {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")).padding(16)
            } else if entries.isEmpty {
                Text(L("Nothing yet. Deploys that end are listed here.", "Noch nichts. Beendete Deploys stehen hier."))
                    .foregroundStyle(.secondary).padding(16)
            } else if list.isEmpty {
                Text(L("Nothing matches.", "Nichts gefunden.")).foregroundStyle(.secondary).padding(16)
            } else {
                List {
                    ForEach(Journal.byDay(Array(list.suffix(limit))), id: \.day) { group in
                        Section(SavingsFormat.day(group.day)) {
                            DayTimeline(entries: group.entries)
                            ForEach(group.entries) { e in row(e) }
                        }
                    }
                    if list.count > limit {
                        Button(L("Show older entries", "Ältere Einträge zeigen")) { limit += 500 }.buttonStyle(.link)
                    }
                }
            }
        }
        .frame(minWidth: 560, idealWidth: 680, minHeight: 360, idealHeight: 520)
        .task { kind = initialKind; reload() }
        .sheet(item: $noteFor) { e in noteSheet(e) }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in reload() }
    }

    /// The comment of one entry, with how much of the 500 characters that are kept is used.
    private func noteSheet(_ e: JournalEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Comment", "Kommentar")).font(.headline)
            TextField(L("Why it went out, what to watch", "Warum es raus ging, worauf achten"), text: $noteText)
                .textFieldStyle(.roundedBorder)
            HStack {
                Menu(L("Template", "Vorlage")) {
                    ForEach(JournalNotes.templates, id: \.en) { t in
                        Button(L(t.en, t.de).trimmingCharacters(in: .whitespaces)) {
                            noteText = JournalNotes.apply(t, to: noteText, german: L("en", "de") == "de")
                        }
                    }
                }.fixedSize()
                Text(L("A web address in the comment (ticket, pull request) becomes a link.", "Eine Webadresse im Kommentar (Ticket, Pull Request) wird zum Link."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text(L("Kept in this Mac's history.", "Bleibt im Verlauf dieses Macs.")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(noteText.count)/500").font(.caption.monospacedDigit())
                    .foregroundStyle(noteText.count > 500 ? Color.warningText : Color.secondary)
            }
            if noteText.count > 500 {
                Text(L("Only the first 500 characters are kept.", "Nur die ersten 500 Zeichen werden behalten.")).font(.caption).foregroundStyle(Color.warningText)
            }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen")) { noteFor = nil }.keyboardShortcut(.cancelAction)
                Button(L("Save", "Speichern")) { Journal.setNote(e.id, noteText); noteFor = nil }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 420)
    }

    private func row(_ e: JournalEntry) -> some View {
        let k = e.kind, detail = e.detail.map { Demo.on ? Demo.scrub($0, items: names) : $0 }
        let took = e.seconds.map { Journal.duration($0) }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: k.symbol).foregroundStyle(k.color).accessibilityHidden(true)
                Text(Demo.mask(e.name)).font(.body.weight(.medium))
                Text(k.title).font(.caption).foregroundStyle(k.color == .secondary ? Color.secondary : k.color)
                Text(e.platform).font(.caption).foregroundStyle(.secondary)
                if e.fromClaude {
                    Image(systemName: "sparkles").font(.caption).foregroundStyle(.secondary)
                        .help(L("Started by Claude through the MCP server", "Von Claude über den MCP-Server gestartet"))
                        .accessibilityLabel(L("Started by Claude", "Von Claude gestartet"))
                }
                if let by = e.by, !by.isEmpty, by != NSUserName() {
                    Text(L("by ", "von ") + Demo.mask(by)).font(.caption).foregroundStyle(.secondary)
                }
                if let sha = e.sha, !sha.isEmpty {
                    Text(String(sha.prefix(7))).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                if let t = e.trigger.flatMap(DeployTrigger.init(rawValue:)), t != .click {
                    Text(t.title).font(.caption).foregroundStyle(.secondary)
                }
                if let f = failed["\(e.platform)/\(e.name)"], f.failed > 0 {
                    Text(L("\(f.failed) of last \(f.total) failed", "\(f.failed) der letzten \(f.total) fehlgeschlagen"))
                        .font(.caption2).foregroundStyle(Color.warningText)
                }
                Spacer()
                if let took { Text(took).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                Text(uiTime(e.at)).font(.caption).foregroundStyle(.secondary)
                Menu { rowMenu(e) } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L("Comment, copy, deploy …", "Kommentieren, kopieren, deployen …"))
                    .accessibilityLabel(L("Actions for \(Demo.mask(e.name))", "Aktionen für \(Demo.mask(e.name))"))
            }
            if let detail, !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).padding(.leading, 26)
            }
            if let n = repeats[e.id], let t = JournalStats.recurrenceText(n) {
                Text(t).font(.caption).foregroundStyle(Color.warningText).padding(.leading, 26)
            }
            if let prs = e.prs, !prs.isEmpty {
                JournalPRList(prs: prs, repo: e.repo).padding(.leading, 26)
            }
            if let n = e.note {
                Label(n, systemImage: "text.bubble").font(.caption).lineLimit(2).padding(.leading, 26)
                if let u = JournalNotes.firstLink(in: n) {
                    Link(destination: u) { Label(u.host ?? u.absoluteString, systemImage: "link") }.font(.caption).padding(.leading, 26)
                }
            }
        }
        .help(detail ?? "")
        .accessibilityElement(children: (e.prs ?? []).isEmpty ? .combine : .contain)
        .accessibilityActions {
            Button(e.note == nil ? L("Add a comment", "Kommentar hinzufügen") : L("Edit the comment", "Kommentar ändern")) { noteText = e.note ?? ""; noteFor = e }
            Button(L("Copy as Markdown", "Als Markdown kopieren")) { copy(JournalStats.markdown([e], mask: Demo.mask, scrub: scrub) + JournalFoot.ids(e)) }
            if k == .failed || k == .rollback {
                Button(L("Copy a postmortem template", "Postmortem-Vorlage kopieren")) { copy(JournalStats.postmortem(e, mask: Demo.mask, scrub: scrub) + JournalFoot.ids(e)) }
            }
        }
        .contextMenu { rowMenu(e) }
    }

    /// The row's actions, for the "…" button and the right click.
    @ViewBuilder private func rowMenu(_ e: JournalEntry) -> some View {
        let k = e.kind
        if let sha = e.sha, !sha.isEmpty { Button(L("Copy the commit", "Commit kopieren")) { copy(sha) } }
        if let id = e.deployId, !id.isEmpty { Button(L("Copy the deploy id", "Deploy-ID kopieren")) { copy(id) } }
        if k == .failed || k == .rollback {
            Button(L("Copy a postmortem template", "Postmortem-Vorlage kopieren")) { copy(JournalStats.postmortem(e, mask: Demo.mask, scrub: scrub) + JournalFoot.ids(e)) }
        }
        Button(e.note == nil ? L("Add a comment …", "Kommentar hinzufügen …") : L("Edit the comment …", "Kommentar ändern …")) {
            noteText = e.note ?? ""; noteFor = e
        }
        Button(L("Copy as Markdown", "Als Markdown kopieren")) { copy(JournalStats.markdown([e], mask: Demo.mask, scrub: scrub) + JournalFoot.ids(e)) }
        let more = JournalRowActions.shared.entries(for: e, serving: serving)
        if !more.isEmpty {
            Divider()
            ForEach(more, id: \.kind) { m in
                Button(m.blocked.map { m.title + " (" + $0 + ")" } ?? m.title) { run(m.kind, e) }.disabled(m.blocked != nil)
            }
        }
    }

    /// The question comes from the window behind and cannot show over the open history: it closes first.
    private func run(_ k: JournalRowActions.Kind, _ e: JournalEntry) {
        // These four act in the main window: the history closes first.
        guard [.redeploy, .rollback, .show, .log].contains(k) else { JournalRowActions.shared.run(k, e); return }
        dismiss()
        Task { try? await Task.sleep(nanoseconds: 350_000_000); JournalRowActions.shared.run(k, e) }
    }

    private func copy(_ s: String) { Pasteboard.copy(s) }

    private func reload() {
        reads += 1; reading = true
        let read = reads
        Task {
            // Off the main thread: with the archives this is every deploy ever.
            let (list, table, again, now) = await Task.detached(priority: .userInitiated) {
                let list = Journal.load(limit: .max)
                return (list, Journal.failureTable(list), JournalStats.recurrences(list), JournalRowActions.serving(list))
            }.value
            guard read == reads else { return }
            entries = list; failed = table; repeats = again; serving = now; names = Self.makeNames(list); reading = false
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "deploy-history.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let u = panel.url else { return }
        do { try PrivateFile.write(Data(Journal.csv(shown, perBuild: costs?.perBuild, mask: Demo.mask, scrub: scrub, semicolon: Locale.current.decimalSeparator == ",").utf8), to: u) }
        catch {
            Log.write("journal: CSV not saved (\(error.localizedDescription))")
            saveError = error.localizedDescription
        }
    }
}

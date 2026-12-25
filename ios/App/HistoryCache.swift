// Deploy Center for iPhone — The last deploy history of each project, so the list reads offline.

import Foundation

/// The last history of each project, metadata only (no log text), so the list reads offline.
/// Kept in a file that is out of backups (it holds commit titles and who deployed); at most `limit` projects (more than an
/// account usually has), oldest dropped. Read once and then held in memory:
/// the health card asks for every project at every redraw, and each of those asks must not decode the whole dictionary.
/// Writes go to the file on a background queue, in order.
enum HistoryCache {
    /// Where versions before the file kept it (in the backup): read once, then removed.
    private static let key = "historyCache.v1"
    /// Set by the tests to a temporary file.
    nonisolated(unsafe) static var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("history-cache.json")
    static let limit = 300
    private struct Entry: Codable { var at: Date; var records: [DeployRecord] }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var memory: [String: Entry]?
    private static let writer = DispatchQueue(label: "deploycenter.historycache", qos: .utility)
    /// How often the whole cache was decoded from UserDefaults (a test holds this to 1).
    nonisolated(unsafe) private(set) static var decodeCount = 0

    private static func all() -> [String: Entry] {
        if let m = memory { return m }
        let file = try? Data(contentsOf: url)
        // There but not readable (a locked phone with strict protection): nothing is remembered, so nothing overwrites it.
        if file == nil && FileManager.default.fileExists(atPath: url.path) { return [:] }
        decodeCount += 1
        let m: [String: Entry]
        let old = UserDefaults.standard.data(forKey: key)
        if let d = file ?? old { m = (try? JSONDecoder().decode([String: Entry].self, from: d)) ?? [:] } else { m = [:] }
        memory = m
        if old != nil { write(m) }
        return m
    }
    private static func write(_ snapshot: [String: Entry]) {
        writer.async {
            guard let d = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Not written (a locked phone): the old copy stays for the next try.
            #if os(iOS)
            guard (try? d.write(to: url, options: [.atomic, FileProtect.option()])) != nil else { return }
            #else
            guard (try? d.write(to: url, options: [.atomic])) != nil else { return }
            #endif
            var file = url, v = URLResourceValues(); v.isExcludedFromBackup = true
            try? file.setResourceValues(v)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
    /// The bytes on this device, for "Data of this app".
    static var bytes: Int { writer.sync { (try? Data(contentsOf: url))?.count ?? 0 } }
    /// "Do not store commit texts": shown while they are read, never written to this device.
    static let noTitlesKey = "noCommitCache"
    static var keepsTitles: Bool { !UserDefaults.standard.bool(forKey: noTitlesKey) }

    static func save(_ r: [DeployRecord], for project: String) {
        lock.lock(); defer { lock.unlock() }
        var a = all()
        guard memory != nil else { return }
        a[project] = Entry(at: Date(), records: keepsTitles ? r : r.map { (d: DeployRecord) -> DeployRecord in var x = d; x.title = nil; return x })
        if a.count > limit { for k in a.sorted(by: { $0.value.at < $1.value.at }).prefix(a.count - limit).map(\.key) { a[k] = nil } }
        memory = a
        write(a)
    }
    /// The next read comes from the file again (tests).
    static func forget() { lock.lock(); defer { lock.unlock() }; memory = nil }
    static func load(_ project: String) -> [DeployRecord]? { lock.lock(); defer { lock.unlock() }; return all()[project]?.records }
    /// How many projects have a cached history, for "Data of this app".
    static var count: Int { lock.lock(); defer { lock.unlock() }; return all().count }
    /// The retention period (IDEEN-74 J724–J726, J761): histories not refreshed within it go. Returns how many went.
    @discardableResult static func prune(days: Int?, now: Date = Date()) -> Int {
        lock.lock(); defer { lock.unlock() }
        let a = all()
        let k = Retention.keep(Array(a), date: { $0.value.at }, days: days, now: now)
        guard k.removed > 0 else { return 0 }
        let kept = Dictionary(uniqueKeysWithValues: k.kept.map { ($0.key, $0.value) })
        memory = kept
        write(kept)
        return k.removed
    }
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        memory = [:]
        writer.async {
            try? FileManager.default.removeItem(at: url)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

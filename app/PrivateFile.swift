// Deploy Center — Files with names, notes and errors in them are written readable by this user only.

import Foundation

enum PrivateFile {
    /// One queue, in order, for writes that follow each other (the Store's cache files): an older answer
    /// can never land after a newer one, as it could with a detached task each.
    static let ordered = DispatchQueue(label: "app.deploycenter.private-file", qos: .utility)
    /// Writes `data` to `url` in one step with mode 0600: a temporary file is created with that mode,
    /// then moved over the target, so the file is never readable by others, not even briefly.
    static func write(_ data: Data, to link: URL) throws {
        let fm = FileManager.default
        // A symlink (a file kept in a dotfiles repo) stays a link: the file it points at is replaced.
        let url = linkTarget(link)
        // A new folder is 0700 too: its file names (projects) are private as well (IDEEN-11 221).
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: tmp) }
            else { try fm.moveItem(at: tmp, to: url) }
        } catch { try? fm.removeItem(at: tmp); throw error }
        // replaceItemAt may carry the old file's mode over: 0600 again, whatever it was.
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Reads a saved list; nil when there is none. A file that cannot be read as `T` (damaged, or another version's
    /// format) is moved aside first, so the next save does not write over it.
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(T.self, from: d) { return v }
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        }
        return nil
    }

    /// The file a chain of symlinks ends at (at most 20 hops); a path that is no link is returned as it is.
    static func linkTarget(_ url: URL) -> URL {
        let fm = FileManager.default
        var u = url
        for _ in 0..<20 {
            guard let dest = try? fm.destinationOfSymbolicLink(atPath: u.path) else { break }
            u = dest.hasPrefix("/") ? URL(fileURLWithPath: dest) : u.deletingLastPathComponent().appendingPathComponent(dest)
        }
        return u.standardizedFileURL
    }

    /// Temporary files an interrupted write left behind (`.name.UUID.tmp`, older than `age` seconds) in these folders.
    @discardableResult
    static func sweepTemp(in dirs: [URL], age: TimeInterval = 3600, now: Date = Date()) -> Int {
        let fm = FileManager.default
        var n = 0
        for dir in dirs {
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [])) ?? [] {
                let name = f.lastPathComponent
                guard name.hasPrefix("."), name.hasSuffix(".tmp"),
                      let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      now.timeIntervalSince(m) > age else { continue }
                if (try? fm.removeItem(at: f)) != nil { n += 1 }
            }
        }
        return n
    }
}

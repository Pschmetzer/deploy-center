// Deploy Center — the files around the video editor (VideoEditor.swift): finding a cut's sources, what the start page
// shows about a cut, and what is kept in UserDefaults about the list of cuts.

import Foundation
import UniformTypeIdentifiers
import AVFoundation
import ImageIO

extension VideoProject {
    /// Asset ids and their files, from the asset_manifest*.json beside the cut or one folder up.
    nonisolated static func manifest(beside url: URL) -> [String: String] {
        var assets: [String: String] = [:]
        for dir in [url.deletingLastPathComponent(), url.deletingLastPathComponent().deletingLastPathComponent()] {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for f in files where f.hasPrefix("asset_manifest") && f.hasSuffix(".json") {
                guard let d = try? Data(contentsOf: dir.appendingPathComponent(f)),
                      let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                for a in m["assets"] as? [[String: Any]] ?? [] {
                    if let id = a["id"] as? String, let p = a["path"] as? String { assets[id] = p }
                }
            }
        }
        return assets
    }
    /// An absolute path, or one next to the cut at `url` or one or two folders up.
    nonisolated static func file(_ p: String, beside url: URL) -> URL? {
        if p.hasPrefix("/") { return FileManager.default.fileExists(atPath: p) ? URL(fileURLWithPath: p) : nil }
        var base = url.deletingLastPathComponent()
        for _ in 0..<3 {
            let u = base.appendingPathComponent(p)
            if FileManager.default.fileExists(atPath: u.path) { return u }
            base = base.deletingLastPathComponent()
        }
        return nil
    }

    // MARK: What the start page shows

    struct CutSummary: Equatable { let first: URL?, at: Double, length: Double, date: Date? }

    /// Nil when the file is no cut.
    nonisolated static func summary(_ path: String) -> CutSummary? {
        let url = URL(fileURLWithPath: path)
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let cuts = o["cuts"] as? [[String: Any]] else { return nil }
        let played = cuts.map { VideoCut(raw: $0) }.filter { $0.primary && $0.outS > $0.inS }
        let assets = manifest(beside: url)
        return CutSummary(first: played.first.flatMap { file(assets[$0.source] ?? $0.source, beside: url) }, at: played.first?.inS ?? 0,
                          length: played.reduce(0) { $0 + $1.length },
                          date: (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date)
    }

    /// A small picture of a file: the picture itself, or the video's frame at `at` seconds.
    nonisolated static func thumbnail(_ u: URL, at: Double) async -> CGImage? {
        if isStill(u) {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 240]
            return CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
        }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 240, height: 240)
        return try? await g.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
    }

    // MARK: The list

    /// Cuts taken off the list, so a folder that is looked in does not bring them back.
    static let hiddenKey = "videoHidden"
    static var hidden: [String] { UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [] }
    static func forget(_ path: String) {
        let d = UserDefaults.standard
        d.set((d.stringArray(forKey: recentKey) ?? []).filter { $0 != path }, forKey: recentKey)
        if !hidden.contains(path) { d.set(hidden + [path], forKey: hiddenKey) }
        indexRecent()
    }
    static func unhide(_ path: String) {
        if hidden.contains(path) { UserDefaults.standard.set(hidden.filter { $0 != path }, forKey: hiddenKey) }
    }

    // MARK: Folders to look in

    static let foldersKey = "videoFolders"

    /// The cuts in `folder` and `depth` levels below it, newest first. Hidden and package folders are left out.
    nonisolated static func cuts(below folder: String, depth: Int = 4) -> [String] {
        let skip: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        guard let all = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: skip) else { return [] }
        var found: [(path: String, date: Date)] = []
        for case let u as URL in all {
            if all.level > depth || u.lastPathComponent == "node_modules" { all.skipDescendants(); continue }
            guard u.pathExtension.lowercased() == "json", let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  (v.fileSize ?? .max) < 2_000_000, let d = try? Data(contentsOf: u), d.range(of: Data("\"cuts\"".utf8)) != nil,
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  (o["cuts"] as? [[String: Any]])?.contains(where: { $0["source"] is String }) == true else { continue }
            found.append((u.path, v.contentModificationDate ?? .distantPast))
        }
        return found.sorted { $0.date > $1.date }.map(\.path)
    }

    /// The start page's list: the recent cuts, then what the folders hold and was not taken off.
    nonisolated static func listed(recent: [String], found: [String], hidden: [String]) -> [String] {
        var seen = Set(recent + hidden)
        return recent + found.filter { seen.insert($0).inserted }
    }
    /// Cuts from several folders together, the last changed first.
    nonisolated static func newestFirst(_ paths: [String]) -> [String] {
        paths.map { (path: $0, at: (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date ?? .distantPast) }
            .sorted { $0.at > $1.at }.map(\.path)
    }
    /// The start page's list: what matches the search, pinned ones first, else in the given order.
    nonisolated static func matching(_ paths: [String], search: String, pinned: [String]) -> [String] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let hits = paths.filter { q.isEmpty || $0.split(separator: "/").suffix(2).joined(separator: "/").localizedCaseInsensitiveContains(q) }
        return hits.filter(pinned.contains) + hits.filter { !pinned.contains($0) }
    }

    // MARK: Every file a cut names

    /// `o` with `change` applied to every string under a key that names a file, and to the file names that
    /// `covers` and `cards` are kept by: else a moved file is shown uncovered and its card cannot be edited.
    nonisolated static func mapRefs(_ o: Any, _ change: (String) -> String) -> Any {
        if let a = o as? [Any] { return a.map { mapRefs($0, change) } }
        guard let d = o as? [String: Any] else { return o }
        return d.reduce(into: [String: Any]()) { out, e in
            if let s = e.value as? String, !s.isEmpty, ["source", "asset_id", "path", "file", "picture"].contains(e.key) { out[e.key] = change(s) }
            else if ["covers", "cards"].contains(e.key), let byFile = e.value as? [String: Any] {
                out[e.key] = byFile.keys.sorted().reduce(into: [String: Any]()) { kept, name in
                    let new = change(name), value = mapRefs(byFile[name]!, change)
                    // Two names for one file: the areas of both count.
                    if let a = kept[new] as? [Any], let b = value as? [Any] { kept[new] = a + b } else { kept[new] = value }
                }
            }
            else { out[e.key] = mapRefs(e.value, change) }
        }
    }

    // MARK: Missing files

    /// File names below a folder and where each is; of two with the same name the one higher up.
    nonisolated static func files(below folder: URL) -> [String: String] {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [:] }
        var found: [String: (path: String, level: Int)] = [:]
        for case let u as URL in all where (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            if let has = found[u.lastPathComponent], (has.level, has.path) <= (all.level, u.path) { continue }
            found[u.lastPathComponent] = (u.path, all.level)
        }
        return found.mapValues(\.path)
    }

    /// Links every source that is not there to the file of the same name in `found`; one step to undo. How many.
    @discardableResult func relink(to found: [String: String]) -> Int {
        var linked: Set<String> = []
        let assets = Self.manifest(beside: url)
        func link(_ s: String) -> String {
            guard resolve(s) == nil, let new = found[((assets[s] ?? s) as NSString).lastPathComponent] else { return s }
            linked.insert(s)
            return new
        }
        let newDoc = Self.mapRefs(doc, link) as? [String: Any] ?? doc
        let raws = cuts.map { Self.mapRefs($0.raw, link) as? [String: Any] ?? $0.raw }
        if !linked.isEmpty { edit { doc = newDoc; for i in cuts.indices { cuts[i].raw = raws[i] } } }
        return linked.count
    }

    // MARK: Versions

    static let mostVersions = 50

    /// The hidden folder beside the cut that holds its earlier states.
    nonisolated static func versionsFolder(_ url: URL) -> URL { url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).versions") }

    /// Newest first.
    nonisolated static func versions(of url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: versionsFolder(url), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Keeps the file as it is now, before a save replaces it.
    nonisolated static func keepVersion(of url: URL, now: Date = Date()) {
        guard let d = try? Data(contentsOf: url) else { return }
        let old = versions(of: url)
        if let last = old.first, (try? Data(contentsOf: last)) == d { return }
        let folder = versionsFolder(url), stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.timeZone = TimeZone(identifier: "UTC"); stamp.dateFormat = "yyyyMMdd-HHmmss-SSS"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? d.write(to: folder.appendingPathComponent(stamp.string(from: now) + ".json"), options: .atomic)
        for gone in versions(of: url).dropFirst(mostVersions) { try? FileManager.default.removeItem(at: gone) }
    }

    /// Takes over a whole cut read from elsewhere (a version, a draft); one step to undo.
    func adopt(_ o: [String: Any]) {
        guard o["cuts"] is [[String: Any]] else { note = L("That state cannot be read.", "Dieser Stand ist nicht lesbar."); return }
        let before = snapshot
        doc = o
        cuts = LookStore.unpack(&doc)   // else the next save loses every clip's picture settings
        musicVolume = (music?["volume"] as? NSNumber)?.doubleValue ?? 1
        committed(from: before)
    }
    nonisolated static func read(_ u: URL) -> [String: Any]? {
        (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    // MARK: Collect

    nonisolated static func isFile(_ u: URL) -> Bool { var dir: ObjCBool = false; return FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) && !dir.boolValue }

    /// Copies `cut` (read from `url`) and every file it names into the new folder `folder`, with relative paths;
    /// files of the same name are numbered. What could not be found is listed and keeps its path.
    nonisolated static func collect(_ cut: [String: Any], at url: URL, into folder: URL) throws -> [String] {
        let assets = manifest(beside: url), media = folder.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var copied: [String: String] = [:], used: Set<String> = [], missing: Set<String> = [], failed: Error?
        let new = mapRefs(cut) { s in
            let p = assets[s] ?? s
            guard let u = file(p, beside: url), isFile(u) else {
                if !(p as NSString).pathExtension.isEmpty { missing.insert(s) }
                return s
            }
            let key = u.standardizedFileURL.path
            if let done = copied[key] { return done }
            let base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension.isEmpty ? "" : "." + u.pathExtension
            var name = base + ext, n = 2
            while used.contains(name.lowercased()) { name = "\(base)-\(n)\(ext)"; n += 1 }
            used.insert(name.lowercased())
            do { try FileManager.default.copyItem(at: u, to: media.appendingPathComponent(name)) } catch { failed = error }
            copied[key] = "media/" + name
            return "media/" + name
        }
        if let failed { throw failed }
        try JSONSerialization.data(withJSONObject: new, options: [.prettyPrinted, .withoutEscapingSlashes])
            .write(to: folder.appendingPathComponent(url.lastPathComponent), options: .atomic)
        return missing.sorted()
    }

    /// `name` in `folder`, numbered when something is there already.
    nonisolated static func freePlace(_ name: String, in folder: URL) -> URL {
        var u = folder.appendingPathComponent(name), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = folder.appendingPathComponent("\(name) \(n)"); n += 1 }
        return u
    }

    // MARK: Unused clips

    nonisolated static func isClip(_ u: URL) -> Bool { UTType(filenameExtension: u.pathExtension).map { $0.conforms(to: .movie) || $0.conforms(to: .image) } ?? false }

    /// Videos and pictures in the cut's folder that `cut` does not name, what the editor wrote left out:
    /// its exports (the cut's name, then a dash or ".mp4") and the folder `renders`.
    nonisolated static func unused(_ cut: [String: Any], at url: URL, depth: Int = 3) -> [URL] {
        let assets = manifest(beside: url)
        var named: Set<String> = []
        _ = mapRefs(cut) { s in
            if let u = file(assets[s] ?? s, beside: url) { named.insert(u.resolvingSymlinksInPath().path) }
            return s
        }
        let stem = url.deletingPathExtension().lastPathComponent
        guard let all = FileManager.default.enumerator(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [URL] = []
        for case let u as URL in all {
            if all.level > depth || ["node_modules", "renders"].contains(u.lastPathComponent) { all.skipDescendants(); continue }
            if isClip(u), isFile(u), !u.lastPathComponent.hasPrefix(stem + "-"), u.lastPathComponent != stem + ".mp4", !named.contains(u.resolvingSymlinksInPath().path) { found.append(u) }
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}

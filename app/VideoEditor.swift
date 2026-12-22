// Deploy Center — a small video editor for cuts made by OpenMontage. It reads the `edit_decisions.json`
// that OpenMontage writes (cuts with source, in, out, speed; narration; music; subtitles), plays the cut
// with AVFoundation and lets you add clips and stills, trim, split, reorder, duplicate, delete, pick the format
// and the music; every step can be undone. The timeline is in VideoTimeline.swift, the export in VideoExport.swift. Save writes the same file back (every other field kept, the first original kept as .bak), so Claude or OpenMontage can
// render it again; Export writes an MP4 of the preview. Opened by deploycenter://video?path=…, or by the
// “Video” button, the View menu and the menu bar, which show a start page: new cut, open, recent cuts.

import SwiftUI
import AVKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

struct VideoCut: Identifiable {
    let uid = UUID()
    var id: String { raw["id"] as? String ?? "" }
    var raw: [String: Any]
    var source: String { raw["source"] as? String ?? "" }
    var inS: Double { get { num(raw["in_seconds"]) } set { raw["in_seconds"] = (newValue * 100).rounded() / 100 } }
    var outS: Double { get { num(raw["out_seconds"]) } set { raw["out_seconds"] = (newValue * 100).rounded() / 100 } }
    var speed: Double { get { let s = num(raw["speed"]); return s > 0 ? s : 1 } set { raw["speed"] = newValue } }
    var primary: Bool { (raw["layer"] as? String ?? "primary") == "primary" }
    /// Seconds on the finished timeline.
    var length: Double { max(0, outS - inS) / speed }
}

private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
private func sec(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

@MainActor final class VideoProject: ObservableObject {
    let url: URL
    @Published var cuts: [VideoCut] = []
    @Published var musicVolume: Double = 1
    @Published var dirty = false
    @Published var note = "" { didSet { exported = [] } }
    /// Sources the preview shows black, kept apart from `note` so a new preview does not wipe a message.
    @Published private(set) var missing: [String] = []
    /// The file as last read or written; Save asks when Claude or OpenMontage changed it since.
    private var onDisk: Data?
    /// False while the file could not be read: saving would replace it with an empty cut.
    @Published private(set) var readable = false
    /// Counts up with every change of the cut; the window rebuilds the preview for it.
    @Published private(set) var version = 0
    /// The running export (VideoExport.swift): how far, since when, its task for Cancel; and the last files written.
    @Published var progress: Double?
    var exportStart = Date()
    /// Which file of several is being written.
    var exportPart = (done: 0, of: 1)
    var exportTask: Task<Void, Never>?
    var exported: [URL] = []
    /// I and O (VideoExportRange.swift).
    @Published var range = CutRange()
    /// The editor's window, for the export panel.
    weak var window: NSWindow?
    let player: AVPlayer
    let clock: PlayClock
    /// The file behind each source and how many seconds it has, noted while the preview is built.
    @Published private(set) var files: [String: URL] = [:]
    private(set) var seconds: [String: Double] = [:]
    var doc: [String: Any] = [:]
    /// The content of `onDisk`.
    private var saved: [String: Any] = [:]
    private var assets: [String: String] = [:]
    private(set) var built: (AVComposition, AVVideoComposition?, AVAudioMix?)?
    /// The version `built` shows; an export waits until it is the current one.
    @Published private var builtVersion = -1
    var ready: Bool { builtVersion == version }

    init(path: String) {
        url = URL(fileURLWithPath: path)
        player = AVPlayer(); clock = PlayClock(player)
        watching = clock.$now.sink { [weak self] t in MainActor.assumeIsolated { self?.playhead(at: t); self?.loopStep(at: t) } }
        if !path.isEmpty { load() }
    }

    // MARK: Changes, each one step for ⌘Z

    struct Snapshot { let cuts: [VideoCut], volume: Double, doc: [String: Any] }
    var snapshot: Snapshot { Snapshot(cuts: cuts, volume: musicVolume, doc: doc) }
    /// The window's undo manager, so Edit → Undo and Redo work.
    weak var undo: UndoManager?

    func edit(_ change: () -> Void) {
        let before = snapshot
        change()
        follow(before.cuts)
        committed(from: before)
    }
    /// Notes a change that is already made (the volume slider moves before it is let go).
    func committed(from before: Snapshot) {
        undo?.registerUndo(withTarget: self) { p in MainActor.assumeIsolated { p.restore(before) } }
        // Undone back to what is in the file, there is nothing to save.
        dirty = !NSDictionary(dictionary: whole).isEqual(to: saved)
        version += 1
    }
    private func restore(_ s: Snapshot) {
        let before = snapshot
        cuts = s.cuts; musicVolume = s.volume; doc = s.doc
        committed(from: before)
    }
    /// The file as Save writes it.
    private var whole: [String: Any] {
        var o = doc
        o["cuts"] = cuts.map(\.raw)
        guard var m = music, musicVolume != (m["volume"] as? NSNumber)?.doubleValue ?? 1 else { return o }
        m["volume"] = musicVolume
        if o["music"] != nil, (o["audio"] as? [String: Any])?["music"] == nil { o["music"] = m; return o }
        var audio = o["audio"] as? [String: Any] ?? [:]
        audio["music"] = m; o["audio"] = audio
        return o
    }

    /// Reads the file again; what was not saved comes back with ⌘Z.
    func reload() {
        let before = snapshot
        load()
        committed(from: before)
    }

    // MARK: Starting a cut

    static let stills: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tiff"]
    static func isStill(_ u: URL) -> Bool { stills.contains(u.pathExtension.lowercased()) }

    static func pickMedia(_ types: [UTType], message: String) -> [URL] {
        let p = NSOpenPanel()
        p.allowedContentTypes = types; p.allowsMultipleSelection = true; p.message = message
        return p.runModal() == .OK ? p.urls : []
    }
    static func pickClips() -> [URL] { pickMedia([.movie, .image], message: L("Choose videos and pictures, in any number", "Videos und Bilder wählen, beliebig viele")) }

    /// One cut per file: a video whole, a picture for three seconds. `taken` are ids already in use.
    static func newCuts(_ files: [URL], taken: Set<String> = []) async -> [VideoCut] {
        var used = taken, out: [VideoCut] = []
        for u in files {
            var len = 3.0
            if !isStill(u) {
                guard let d = try? await AVURLAsset(url: u).load(.duration), d.seconds.isFinite, d.seconds > 0 else { continue }
                len = (d.seconds * 100).rounded(.down) / 100
            }
            let id = freeID(u.deletingPathExtension().lastPathComponent, used)
            used.insert(id)
            out.append(VideoCut(raw: ["id": id, "source": u.path, "in_seconds": 0.0, "out_seconds": len]))
        }
        return out
    }
    static func freeID(_ base: String, _ used: Set<String>) -> String {
        guard used.contains(base) else { return base }
        var n = 2
        while used.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }

    /// Asks for clips and a place, writes a new edit_decisions.json there; its path, or nil.
    static func create() async -> String? {
        let files = pickClips()
        guard !files.isEmpty else { return nil }
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]; p.nameFieldStringValue = "edit_decisions.json"
        p.message = L("Where to keep the cut (your videos stay where they are)", "Wo der Schnitt liegen soll (deine Videos bleiben, wo sie sind)")
        guard p.runModal() == .OK, let u = p.url else { return nil }
        let doc: [String: Any] = ["version": "1.0", "render_runtime": "ffmpeg", "cuts": await newCuts(files).map(\.raw)]
        do { try write(doc, to: u); return u.path } catch { NSAlert(error: error).runModal(); return nil }
    }

    static func write(_ doc: [String: Any], to u: URL) throws {
        try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .withoutEscapingSlashes]).write(to: u, options: .atomic)
    }

    // MARK: Recent cuts

    static let recentKey = "videoRecent"
    static func remember(_ path: String) {
        let old = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        UserDefaults.standard.set(Array(([path] + old.filter { $0 != path }).prefix(12)), forKey: recentKey)
    }
    static func recent() -> [String] {
        (UserDefaults.standard.stringArray(forKey: recentKey) ?? []).filter { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: Editing

    /// Adds clips behind the selected cut, or at the end.
    func add(_ files: [URL], after uid: UUID?) async {
        let new = await Self.newCuts(files, taken: Set(cuts.map(\.id)))
        guard !new.isEmpty else { note = L("None of these files can be read.", "Keine dieser Dateien ist lesbar."); return }
        edit { insert(new, after: uid) }
    }
    func duplicate(_ uid: UUID) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }) else { return }
        var raw = cuts[i].raw
        raw["id"] = Self.freeID(cuts[i].id, Set(cuts.map(\.id)))
        edit { cuts.insert(VideoCut(raw: raw), at: i + 1) }
    }
    func remove(_ uid: UUID) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }) else { return }
        edit { cuts.remove(at: i) }
    }

    /// In and out of a cut with one end moved by `by` seconds of the timeline: inside its file, never shorter than a moment.
    func trimmed(_ c: VideoCut, start: Bool, by: Double) -> (inS: Double, outS: Double) {
        if start { return (min(max(0, c.inS + by * c.speed), max(c.inS, c.outS - 0.05)), c.outS) }
        // An out point already behind the end of the file may stay, but not move further.
        let most = seconds[c.source].map { max($0, c.outS) } ?? .infinity
        return (c.inS, max(min(c.inS + 0.05, c.outS), min(c.outS + by * c.speed, most)))
    }
    func trim(_ uid: UUID, start: Bool, by: Double) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }) else { return }
        let to = trimmed(cuts[i], start: start, by: by)
        guard abs(to.inS - cuts[i].inS) + abs(to.outS - cuts[i].outS) >= 0.005 else { return }
        edit { if start { cuts[i].inS = to.inS } else { cuts[i].outS = to.outS } }
    }
    /// Puts a primary cut at place `slot` among the primary ones.
    func move(_ uid: UUID, to slot: Int) {
        let order = cuts.filter(\.primary).map(\.uid)
        guard let c = cuts.first(where: { $0.uid == uid }), let own = order.firstIndex(of: uid), own != slot else { return }
        let others = order.filter { $0 != uid }
        edit {
            cuts.removeAll { $0.uid == uid }
            let at = slot < others.count ? cuts.firstIndex { $0.uid == others[max(0, slot)] } : cuts.lastIndex(where: \.primary).map { $0 + 1 }
            cuts.insert(c, at: at ?? cuts.count)
        }
    }

    struct SoundRow: Identifiable { let music: Bool, parts: [(name: String, start: Double, length: Double)]; var id: Bool { music } }
    /// Narration and music as the preview plays them.
    func soundRows() -> [SoundRow] {
        func name(_ s: String) -> String { (s as NSString).lastPathComponent }
        let said = ((doc["audio"] as? [String: Any])?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? []
        var rows: [SoundRow] = []
        let parts = said.compactMap { s -> (name: String, start: Double, length: Double)? in
            guard let id = s["asset_id"] as? String, let all = seconds[id] else { return nil }
            let start = num(s["start_seconds"])
            let len = s["end_seconds"] != nil ? min(all, num(s["end_seconds"]) - start) : all
            return len > 0 && start < total ? (name(id), start, min(len, total - start)) : nil
        }
        if !parts.isEmpty { rows.append(SoundRow(music: false, parts: parts)) }
        if let id = music?["asset_id"] as? String, let all = seconds[id] { rows.append(SoundRow(music: true, parts: [(name(id), 0, min(all, total))])) }
        return rows
    }

    /// The clip under the playhead; published only when it is another one.
    @Published private(set) var playing: UUID?
    private var watching: AnyCancellable?
    private func playhead(at t: Double) {
        var end = 0.0
        let now = cuts.first { c in guard c.primary else { return false }; end += c.length; return t < end }?.uid
        if now != playing { playing = now }
    }

    /// The keys of the timeline; true when `e` was one of them.
    func key(_ e: NSEvent, selected: UUID?) -> Bool {
        if e.modifierFlags.contains(.command) {
            switch e.charactersIgnoringModifiers {
            case "c": guard let selected else { return false }; copy(selected)
            case "x": guard let selected else { return false }; copy(selected); remove(selected)
            case "v": return paste(after: selected)
            case "d": guard let selected else { return false }; duplicate(selected)
            default: return false
            }
            return true
        }
        func jump(_ s: Double) { player.pause(); clock.scrub(to: min(max(0, s), total)) }
        switch e.keyCode {
        case 49 where !NSApp.isFullKeyboardAccessEnabled: toggle()   // space; with full keyboard access it presses the focused button
        case 123: jump(clock.now - 1 / 30)
        case 124: jump(clock.now + 1 / 30)
        case 115: jump(0)
        case 119: jump(total)
        case 51: guard let selected else { return false }; remove(selected)
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "j": player.rate = player.rate < 0 ? max(-4, player.rate * 2) : -1
            case "k": player.pause()
            case "m": addMarker(at: clock.now)
            case "i": mark(start: true)
            case "o": mark(start: false)
            case "l": player.rate = player.rate > 0 ? min(4, player.rate * 2) : 1
            default: return false
            }
        }
        return true
    }
    /// Plays or stops; at the end it begins again.
    func toggle() {
        if player.rate != 0 { player.pause(); return }
        if clock.now >= total - 0.05 { clock.scrub(to: 0) }
        if let s = loopSpan, !s.contains(clock.now) || clock.now >= s.upperBound - 0.05 { clock.scrub(to: s.lowerBound) }
        player.play()
    }

    /// The music track: where it is kept differs between OpenMontage versions, `audio.music` or `music`.
    var music: [String: Any]? { (doc["audio"] as? [String: Any])?["music"] as? [String: Any] ?? doc["music"] as? [String: Any] }
    private func setMusic(_ m: [String: Any]?) {
        if doc["music"] != nil, (doc["audio"] as? [String: Any])?["music"] == nil { doc["music"] = m; return }
        var audio = doc["audio"] as? [String: Any] ?? [:]
        audio["music"] = m
        doc["audio"] = audio.isEmpty ? nil : audio
    }
    func chooseMusic() {
        guard let u = Self.pickMedia([.audio], message: L("Choose the music", "Musik wählen")).first else { return }
        edit { var m = music ?? [:]; m["asset_id"] = u.path; m["volume"] = musicVolume; setMusic(m) }
    }
    func removeMusic() { edit { setMusic(nil) } }

    /// `metadata.resolution`; nil is the frame of the first clip.
    var resolution: String? {
        get { (doc["metadata"] as? [String: Any])?["resolution"] as? String }
        set {
            guard newValue != resolution else { return }
            edit { var m = doc["metadata"] as? [String: Any] ?? [:]; m["resolution"] = newValue
                // What OpenMontage's ffmpeg renderer reads; "cover" fills the frame as the preview does.
                let wh = newValue?.split(separator: "x").compactMap { Int($0) } ?? []
                m["compose_target"] = wh.count == 2 ? ["width": wh[0], "height": wh[1], "fit": "cover"] as [String: Any] : nil
                doc["metadata"] = m.isEmpty ? nil : m }
        }
    }

    static func pick() -> String? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.message = L("Choose an edit_decisions.json from OpenMontage", "edit_decisions.json aus OpenMontage wählen")
        return p.runModal() == .OK ? p.url?.path : nil
    }

    func load() {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["cuts"] is [[String: Any]] else {
            note = L("Could not read \(url.lastPathComponent).", "\(url.lastPathComponent) ließ sich nicht lesen."); readable = false; return
        }
        readable = true; onDisk = d; note = ""
        doc = o; saved = o
        cuts = (o["cuts"] as? [[String: Any]] ?? []).map { VideoCut(raw: $0) }
        musicVolume = (music?["volume"] as? NSNumber)?.doubleValue ?? 1
        assets = [:]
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
        dirty = false
    }

    /// A cut's source as a file: an absolute path, a path next to the JSON (or one or two folders up),
    /// or an asset id from asset_manifest.json, the same order OpenMontage resolves them in.
    func resolve(_ s: String) -> URL? {
        let p = assets[s] ?? s
        if p.hasPrefix("/") { return FileManager.default.fileExists(atPath: p) ? URL(fileURLWithPath: p) : nil }
        var base = url.deletingLastPathComponent()
        for _ in 0..<3 {
            let u = base.appendingPathComponent(p)
            if FileManager.default.fileExists(atPath: u.path) { return u }
            base = base.deletingLastPathComponent()
        }
        return nil
    }

    var total: Double { cuts.filter(\.primary).reduce(0) { $0 + $1.length } }

    /// Start of each primary cut on the finished timeline, by uid.
    func starts() -> [UUID: Double] {
        var t = 0.0, r: [UUID: Double] = [:]
        for c in cuts where c.primary { r[c.uid] = t; t += c.length }
        return r
    }

    /// The output frame from `metadata.resolution` ("1080x1920"); nil means the first video's frame.
    static func frame(_ doc: [String: Any]) -> CGSize? {
        let parts = ((doc["metadata"] as? [String: Any])?["resolution"] as? String)?.lowercased().split(separator: "x").compactMap { Double($0) } ?? []
        return parts.count == 2 && parts[0] > 0 && parts[1] > 0 ? CGSize(width: parts[0], height: parts[1]) : nil
    }

    /// The primary cut at a moment of the finished timeline, and the matching second of its source.
    private func cut(at now: Double) -> (index: Int, source: Double)? {
        let st = starts()
        guard let i = cuts.firstIndex(where: { c in c.primary && (st[c.uid] ?? 0) < now && now < (st[c.uid] ?? 0) + c.length }) else { return nil }
        let s = cuts[i].inS + (now - (st[cuts[i].uid] ?? 0)) * cuts[i].speed
        // Nothing shorter than a frame or so on either side.
        return s - cuts[i].inS >= 0.05 && cuts[i].outS - s >= 0.05 ? (i, s) : nil
    }
    var playhead: Double { player.currentTime().seconds }

    /// Splits the cut under the playhead in two at that point.
    func split(at now: Double) {
        guard let (i, at) = cut(at: now) else { return }
        var a = cuts[i], b = VideoCut(raw: cuts[i].raw)   // a uid of its own: the list and timeline tell cuts apart by it
        a.outS = at; b.inS = at
        b.raw["id"] = Self.freeID(a.id + "-b", Set(cuts.map(\.id)))
        edit { cuts.replaceSubrange(i...i, with: [a, b]) }
    }
    /// Drops what is before (`start`) or after the playhead from the cut under it.
    func trim(at now: Double, start: Bool) {
        guard let (i, at) = cut(at: now) else { return }
        let begin = starts()[cuts[i].uid] ?? 0
        edit { if start { cuts[i].inS = at } else { cuts[i].outS = at } }
        if start { player.seek(to: sec(begin), toleranceBefore: .zero, toleranceAfter: .zero) }
    }

    /// A picture as a one-second movie (AVFoundation's compositions take no pictures), kept while the app runs.
    private static var stillMovies: [String: URL] = {
        // Those of earlier runs go, a day old at least: another copy of the app may be open.
        let dir = FileManager.default.temporaryDirectory
        for u in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where u.lastPathComponent.hasPrefix("dc-still-") {
            if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d.timeIntervalSinceNow < -86_400 { try? FileManager.default.removeItem(at: u) }
        }
        return [:]
    }()
    static func stillMovie(_ u: URL) async -> URL? {
        let day = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(u.path)|\(day)"
        if let m = stillMovies[key], FileManager.default.fileExists(atPath: m.path) { return m }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("dc-still-\(UUID().uuidString).mov")
        guard await Task.detached(operation: { await writeStill(u, to: out) }).value else { return nil }
        stillMovies[key] = out
        return out
    }
    nonisolated private static func writeStill(_ u: URL, to out: URL) async -> Bool {
        // Turned as its EXIF says and at most 1920 on the long side.
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1920]
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              let w = try? AVAssetWriter(outputURL: out, fileType: .mov) else { return false }
        let width = max(2, img.width / 2 * 2), height = max(2, img.height / 2 * 2)   // H.264 wants even sides
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let px = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        w.add(input)
        guard w.startWriting() else { return false }
        w.startSession(atSourceTime: .zero)
        var buf: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buf)
        guard let buf else { return false }
        CVPixelBufferLockBaseAddress(buf, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        ctx?.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        CVPixelBufferUnlockBaseAddress(buf, [])
        for f in 0..<2 {
            while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(5)) }
            guard px.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 2)) else { return false }
        }
        input.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await w.finishWriting()
        return w.status == .completed
    }

    /// The preview: primary cuts one after another (missing files as black), narration and
    /// music laid under them. Every clip is scaled to fill the frame of the first video.
    func rebuild() async {
        let making = version
        let comp = AVMutableComposition()
        guard let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vt)
        var size = Self.frame(doc), rate: Float = 0, t = CMTime.zero, missing: [String] = []
        var files: [String: URL] = [:], seconds: [String: Double] = [:]
        // A track does not keep its asset: once that is let go, inserting fails and the sound is missing.
        var held: [AVURLAsset] = []
        defer { withExtendedLifetime(held) {} }
        func open(_ u: URL) -> AVURLAsset { let a = AVURLAsset(url: u); held.append(a); return a }
        for c in cuts where c.primary && c.outS > c.inS {
            if Task.isCancelled { return }   // a newer change is already being built
            let end = t + sec(c.length)
            // A cut that cannot be read leaves a gap as long as it is on the timeline: the next clip starts at `end`.
            guard let file = resolve(c.source) else { missing.append(c.source); t = end; continue }
            files[c.source] = file
            let still = Self.isStill(file)
            guard let u = still ? await Self.stillMovie(file) : file else { missing.append(c.source); t = end; continue }
            let asset = open(u)
            var range = still ? CMTimeRange(start: .zero, duration: sec(1)) : CMTimeRange(start: sec(c.inS), duration: sec(c.outS - c.inS))
            guard let v = try? await asset.loadTracks(withMediaType: .video).first, let has = try? await v.load(.timeRange) else {
                missing.append(c.source); t = end; continue
            }
            if !still { seconds[c.source] = has.end.seconds }
            if !still, rate == 0 { rate = (try? await v.load(.nominalFrameRate)) ?? 0 }
            // An out point behind the end of the clip: what is there plays at its speed, the rest stays black.
            range = range.intersection(has)
            let filled = still ? end : t + sec(range.duration.seconds / c.speed)
            guard !range.isEmpty, (try? vt.insertTimeRange(range, of: v, at: t)) != nil else {
                missing.append(c.source); t = end; continue
            }
            var sound = false
            if let a = try? await asset.loadTracks(withMediaType: .audio).first { sound = (try? at.insertTimeRange(range, of: a, at: t)) != nil }
            let natural = (try? await v.load(.naturalSize)) ?? .zero
            let pref = (try? await v.load(.preferredTransform)) ?? .identity
            let shown = CGRect(origin: .zero, size: natural).applying(pref)
            let box = shown.size
            if size == nil { size = box }
            if let size, box.width > 0, box.height > 0 {
                let k = max(size.width / box.width, size.height / box.height)
                let fix = pref.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
                let fill = fix.concatenating(CGAffineTransform(scaleX: k, y: k))
                    .concatenating(CGAffineTransform(translationX: (size.width - box.width * k) / 2, y: (size.height - box.height * k) / 2))
                layer.setTransform(fill, at: t)
            }
            if c.speed != 1 || still {
                let r = CMTimeRange(start: t, duration: range.duration)
                vt.scaleTimeRange(r, toDuration: filled - t)
                if sound { at.scaleTimeRange(r, toDuration: filled - t) }
            }
            t = end
        }
        // Narration and music under the cut.
        var mix: [AVMutableAudioMixInputParameters] = []
        let audio = doc["audio"] as? [String: Any]
        for s in (audio?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? [] {
            guard let id = s["asset_id"] as? String, let u = resolve(id), let tr = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
                  case let file = open(u), let a = try? await file.loadTracks(withMediaType: .audio).first,
                  let d = try? await file.load(.duration) else { continue }
            seconds[id] = d.seconds
            let start = sec(num(s["start_seconds"]))
            let len = s["end_seconds"] != nil ? min(d, sec(num(s["end_seconds"]) - num(s["start_seconds"]))) : d
            try? tr.insertTimeRange(CMTimeRange(start: .zero, duration: len), of: a, at: start)
        }
        let music = self.music
        if let id = music?["asset_id"] as? String, let u = resolve(id),
           case let file = open(u), let a = try? await file.loadTracks(withMediaType: .audio).first,
           let d = try? await file.load(.duration),
           let tr = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            seconds[id] = d.seconds
            try? tr.insertTimeRange(CMTimeRange(start: .zero, duration: min(d, t)), of: a, at: .zero)
            let p = AVMutableAudioMixInputParameters(track: tr)
            p.setVolume(Float(musicVolume), at: .zero)
            let len = min(d, t), fade = min(sec(num(music?["fade_out_seconds"])), len)
            if fade > .zero { p.setVolumeRamp(fromStartVolume: Float(musicVolume), toEndVolume: 0, timeRange: CMTimeRange(start: len - fade, duration: fade)) }
            mix.append(p)
        }
        // An empty track plays, but every export with one fails (clips without sound, a file that cannot be read).
        for tr in comp.tracks(withMediaType: .audio) where tr.segments.isEmpty { comp.removeTrack(tr) }
        var vc: AVMutableVideoComposition?
        if let size, t > .zero {
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = CMTimeRange(start: .zero, duration: t)
            ins.layerInstructions = [layer]
            let v = AVMutableVideoComposition()
            v.renderSize = size; v.frameDuration = Self.frameDuration(doc, first: rate); v.instructions = [ins]
            vc = v
        }
        let am: AVMutableAudioMix? = mix.isEmpty ? nil : { let m = AVMutableAudioMix(); m.inputParameters = mix; return m }()
        if Task.isCancelled { return }
        self.seconds = seconds; self.files = files
        built = (comp, vc, am); builtVersion = making
        let item = AVPlayerItem(asset: comp)
        item.videoComposition = vc
        item.audioMix = am
        let keep = player.currentTime()
        player.replaceCurrentItem(with: item)
        // Before the first item the player has no time at all, which sorts behind every other: start at 0.
        await player.seek(to: keep.isNumeric ? min(keep, t) : .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        self.missing = Set(missing).sorted()
    }

    /// Writes the cut back into the same file. The file as it was first is kept once as .bak.
    func save() {
        guard readable else { return }
        if let now = try? Data(contentsOf: url), now != onDisk {
            let a = NSAlert()
            a.messageText = L("\(url.lastPathComponent) was changed outside the editor", "\(url.lastPathComponent) wurde außerhalb des Editors geändert")
            a.informativeText = L("Saving replaces that version. Reload shows it; ⌘Z then brings your cut back.", "Sichern ersetzt diesen Stand. „Neu laden“ zeigt ihn; ⌘Z holt danach deinen Schnitt zurück.")
            a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Replace", "Ersetzen"))
            guard a.runModal() == .alertSecondButtonReturn else { return }
        }
        doc = whole
        let bak = url.appendingPathExtension("bak")
        if !FileManager.default.fileExists(atPath: bak.path) { try? FileManager.default.copyItem(at: url, to: bak) }
        do {
            try Self.write(doc, to: url)
            onDisk = try? Data(contentsOf: url); saved = doc
            dirty = false
            note = L("Saved. Ask Claude to render it again with OpenMontage.", "Gespeichert. Claude kann es jetzt mit OpenMontage neu rendern.")
        } catch { note = error.localizedDescription }
    }
}

struct VideoEditorView: View {
    let path: String
    @StateObject private var p: VideoProject
    @State private var selected: UUID?
    @State private var beforeSlide: VideoProject.Snapshot?
    @Environment(\.undoManager) private var undoManager

    init(path: String) { self.path = path; _p = StateObject(wrappedValue: VideoProject(path: path)) }

    var body: some View { if path.isEmpty { VideoStartView() } else { editor } }

    private var editor: some View {
        VStack(spacing: 0) {
            PlayerView(player: p.player).frame(minHeight: 320)
            tools.padding(.horizontal, 8).padding(.top, 6)
            VideoTimeline(p: p, selected: $selected).padding(.horizontal, 8).padding(.vertical, 6)
            List(selection: $selected) {
                ForEach(p.cuts) { c in
                    row(c).tag(c.uid).contextMenu {
                        ClipActions(p: p, clip: c)
                    }
                }
                .onMove { from, to in p.edit { p.cuts.move(fromOffsets: from, toOffset: to) } }
                .onDelete { gone in p.edit { p.cuts.remove(atOffsets: gone) } }
            }
            .frame(minHeight: 130)
            .onDeleteCommand { if let s = selected { p.remove(s) } }
            ForEach(p.remarks, id: \.self) { r in Label(r, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8) }
            if !p.missing.isEmpty { Text(L("Not found (shown black): ", "Nicht gefunden (schwarz): ") + p.missing.joined(separator: ", ")).font(.callout).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8) }
            ExportBar(p: p)
        }
        .frame(minWidth: 820, minHeight: 640)
        .navigationTitle(Demo.mask(p.url.deletingLastPathComponent().lastPathComponent) + " – " + p.url.lastPathComponent + (p.dirty ? " •" : ""))
        .toolbar {
            Button(L("Add clips …", "Clips hinzufügen …")) { let f = VideoProject.pickClips(); if !f.isEmpty { Task { await p.add(f, after: selected) } } }
            Button(L("Reload", "Neu laden")) { p.reload() }
            Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
            ExportMenu(p: p)
            Button(L("Save", "Sichern")) { p.save() }.keyboardShortcut("s").disabled(!p.dirty || !p.readable)
        }
        .dropDestination(for: URL.self) { files, _ in
            let clips = files.filter { u in UTType(filenameExtension: u.pathExtension).map { $0.conforms(to: .movie) || $0.conforms(to: .image) } ?? false }
            guard !clips.isEmpty else { return false }
            Task { await p.add(clips, after: selected) }
            return true
        }
        .background(EditorKeys(window: { p.window = $0 }) { p.key($0, selected: selected) })
        .task(id: p.version) { await p.rebuild() }
        .onAppear { p.undo = undoManager; VideoProject.remember(path) }
        .onChange(of: undoManager) { p.undo = undoManager }
        .onDisappear { p.player.pause() }
        .dismissalConfirmationDialog(L("Save the changes to this cut?", "Änderungen an diesem Schnitt sichern?"), shouldPresent: p.dirty) {
            Button(L("Save", "Sichern")) { p.save() }
            Button(L("Discard", "Verwerfen"), role: .destructive) {}
        }
    }

    private var tools: some View {
        HStack {
            Button { p.toggle() } label: { Image(systemName: "playpause.fill") }
                .accessibilityLabel(L("Play or pause", "Abspielen oder anhalten")).help(L("Plays or stops (space). ← → one picture, J K L back, stop, forward, Home and End.", "Spielt ab oder hält an (Leertaste). ← → ein Bild, J K L zurück, Halt, vor, Pos1 und Ende."))
            Button(L("Split", "Teilen")) { p.split(at: p.playhead) }.keyboardShortcut("b")
                .help(L("Splits the cut at the playhead (⌘B)", "Teilt den Schnitt am Abspielkopf (⌘B)"))
            Button(L("Start here", "Ab hier")) { p.trim(at: p.playhead, start: true) }.keyboardShortcut("[")
                .help(L("Drops what is before the playhead from this cut (⌘[)", "Entfernt aus diesem Schnitt, was vor dem Abspielkopf liegt (⌘[)"))
            Button(L("End here", "Bis hier")) { p.trim(at: p.playhead, start: false) }.keyboardShortcut("]")
                .help(L("Drops what is after the playhead from this cut (⌘])", "Entfernt aus diesem Schnitt, was nach dem Abspielkopf liegt (⌘])"))
            Picker(L("Format", "Format"), selection: Binding(get: { p.resolution ?? "" }, set: { p.resolution = $0.isEmpty ? nil : $0 })) {
                Text(L("Like the first clip", "Wie der erste Clip")).tag("")
                Text(L("Portrait 9:16", "Hochformat 9:16")).tag("1080x1920")
                Text(L("Landscape 16:9", "Querformat 16:9")).tag("1920x1080")
                Text(L("Square 1:1", "Quadrat 1:1")).tag("1080x1080")
                if let r = p.resolution, !["1080x1920", "1920x1080", "1080x1080"].contains(r) { Text(r).tag(r) }
            }.fixedSize()
            Menu(p.music == nil ? L("Music", "Musik") : ((p.music?["asset_id"] as? String ?? "") as NSString).lastPathComponent) {
                Button(L("Choose music …", "Musik wählen …")) { p.chooseMusic() }
                Button(L("Remove music", "Musik entfernen")) { p.removeMusic() }.disabled(p.music == nil)
            }.frame(maxWidth: 170)
            ShelfMenus(p: p, selected: selected)
            RangeControls(p: p)
            if p.music != nil {
                Slider(value: $p.musicVolume, in: 0...1) { sliding in
                    if sliding { beforeSlide = p.snapshot } else if let b = beforeSlide { p.committed(from: b); beforeSlide = nil }
                }
                .frame(width: 100).accessibilityLabel(L("Music volume", "Lautstärke der Musik"))
            }
            Spacer()
            PlayTime(clock: p.clock, total: p.total)
        }
    }

    private func row(_ c: VideoCut) -> some View {
        HStack {
            VStack(alignment: .leading) {
                HStack(spacing: 4) {
                    Text(c.id).bold()
                    if c.uid == p.playing { Image(systemName: "play.fill").font(.caption2).foregroundStyle(Color.accentColor).accessibilityLabel(L("At the playhead", "Am Abspielkopf")) }
                }
                Text(Demo.mask((c.source as NSString).lastPathComponent)).font(.caption).foregroundStyle(p.missing.contains(c.source) ? .red : .secondary)
                if let why = c.raw["reason"] as? String { Text(why).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            field(L("In", "Ein"), c, \.inS) { max(0, min($0, c.outS - 0.05)) }
            field(L("Out", "Aus"), c, \.outS) { min(max(c.inS + 0.05, $0), p.seconds[c.source].map { max($0, c.outS) } ?? .infinity) }
            Text(p.seconds[c.source].map { "/ " + $0.formatted(.number.precision(.fractionLength(1))) } ?? "").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                .frame(width: 48, alignment: .leading).help(L("Seconds the file has", "Sekunden, die die Datei hat"))
            field(L("Speed", "Tempo"), c, \.speed) { min(8, max(0.1, $0)) }
            Text(String(format: "%.2f s", c.length)).monospacedDigit().frame(width: 60, alignment: .trailing)
        }
    }

    /// A number of a cut; it counts on ⏎ and on leaving the field, kept within what makes sense.
    private func field(_ label: String, _ c: VideoCut, _ key: WritableKeyPath<VideoCut, Double>, _ fit: @escaping (Double) -> Double) -> some View {
        let v = Binding(get: { c[keyPath: key] }, set: { new in
            guard let i = p.cuts.firstIndex(where: { $0.uid == c.uid }), abs(fit(new) - p.cuts[i][keyPath: key]) > 0.001 else { return }
            p.edit { p.cuts[i][keyPath: key] = fit(new) }
        })
        return HStack(spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: v, format: .number.precision(.fractionLength(0...2))).frame(width: 56).multilineTextAlignment(.trailing)
        }
    }
}

/// "Video" in the header of the main window.
struct VideoEditorButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button { openWindow(id: "video") } label: {
            Label(L("Video", "Video"), systemImage: "film").lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .help(L("Opens the video editor: start a cut from your videos or go on with one from OpenMontage.", "Öffnet den Video-Editor: einen Schnitt aus deinen Videos beginnen oder einen aus OpenMontage weiterbearbeiten."))
        .accessibilityLabel(L("Video editor", "Video-Editor"))
    }
}

/// The editor without a cut: start one, open one, or go on with a recent one.
private struct VideoStartView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var recent = VideoProject.recent()

    private func show(_ path: String) { openWindow(id: "video", value: path); dismiss() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Video Editor", "Video-Editor")).font(.title2.bold())
            HStack {
                Button(L("New cut from videos …", "Neuer Schnitt aus Videos …")) { Task { if let path = await VideoProject.create() { show(path) } } }
                    .buttonStyle(.borderedProminent)
                Button(L("Open …", "Öffnen …")) { if let path = VideoProject.pick() { show(path) } }
            }
            Text(L("Recent cuts", "Zuletzt bearbeitet")).font(.headline)
            if recent.isEmpty {
                Text(L("None yet. Cuts that Claude makes with OpenMontage show up here once they were opened.", "Noch keine. Schnitte, die Claude mit OpenMontage macht, stehen hier, sobald sie einmal offen waren."))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(recent, id: \.self) { path in
                    Button { show(path) } label: {
                        VStack(alignment: .leading) {
                            Text(Demo.mask(((path as NSString).deletingLastPathComponent as NSString).lastPathComponent)).bold()
                            Text(Demo.on ? "…" : (path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(20).frame(minWidth: 520, minHeight: 360)
        .onAppear { recent = VideoProject.recent() }
    }
}

/// AppKit's player view. SwiftUI's VideoPlayer (the _AVKit_SwiftUI overlay) aborts at launch in this build.
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { let v = AVPlayerView(); v.player = player; v.controlsStyle = .floating; v.showsFullScreenToggleButton = true; return v }
    func updateNSView(_ v: AVPlayerView, context: Context) { v.player = player }
}
